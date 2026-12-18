import Foundation
import UniformTypeIdentifiers

struct OutgoingAttachment: Identifiable, Codable, Equatable, Sendable {
    static let maximumTotalSize = 25_000_000

    var id = UUID()
    let filename: String
    let data: Data

    static func load(_ urls: [URL], existingSize: Int) async throws -> [Self] {
        var remaining = maximumTotalSize - existingSize
        var attachments: [Self] = []
        for url in urls {
            try Task.checkCancellation()
            let attachment = try read(url, limit: remaining)
            remaining -= attachment.data.count
            attachments.append(attachment)
        }
        return attachments
    }

    private static func read(_ url: URL, limit: Int) throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let filename = url.lastPathComponent
        do {
            let file = url.resolvingSymlinksInPath()
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true else { throw MailSendError.unreadableAttachment(filename) }
            guard (values.fileSize ?? 0) <= limit else { throw MailSendError.attachmentsTooLarge }

            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            var data = Data()
            while let chunk = try handle.read(upToCount: min(1_048_576, limit - data.count + 1)), !chunk.isEmpty {
                try Task.checkCancellation()
                guard chunk.count <= limit - data.count else { throw MailSendError.attachmentsTooLarge }
                data.append(chunk)
            }
            return Self(filename: filename, data: data)
        } catch let error as MailSendError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MailSendError.unreadableAttachment(filename)
        }
    }

    private var mimeType: String {
        let fileExtension = (filename as NSString).pathExtension
        if let type = UTType(filenameExtension: fileExtension)?.preferredMIMEType,
           type.range(of: #"\A[-A-Za-z0-9!#$&^_.+]+/[-A-Za-z0-9!#$&^_.+]+\z"#, options: .regularExpression) != nil,
           !type.lowercased().hasPrefix("message/"), !type.lowercased().hasPrefix("multipart/") {
            return type
        }
        return "application/octet-stream"
    }

    var mimePart: String {
        let body = data.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
        return "Content-Type: \(mimeType)\r\nContent-Disposition: attachment;\r\n \(filenameParameter)\r\n"
            + "Content-Transfer-Encoding: base64\r\n\r\n" + body
    }

    private var filenameParameter: String {
        let filename = filename.precomposedStringWithCanonicalMapping
        if filename.utf8.count <= 60, filename.utf8.allSatisfy({ (32...126).contains($0) && $0 != 34 && $0 != 92 }) {
            return "filename=\"\(filename)\""
        }

        // RFC 2231 keeps UTF-8 filenames in ASCII headers and allows folded parameters.
        var segments = ["UTF-8''"]
        for byte in filename.utf8 {
            let token: String
            switch byte {
            case 45, 46, 48...57, 65...90, 95, 97...122: token = String(UnicodeScalar(byte))
            default: token = String(format: "%%%02X", byte)
            }
            if segments[segments.count - 1].utf8.count + token.utf8.count > 60 { segments.append("") }
            segments[segments.count - 1].append(token)
        }
        if segments.count == 1 { return "filename*=\(segments[0])" }
        return segments.enumerated().map { "filename*\($0.offset)*=\($0.element)" }.joined(separator: ";\r\n ")
    }
}
