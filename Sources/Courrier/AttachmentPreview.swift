import Foundation

enum AttachmentPreview {
    static func stage(_ data: Data, filename: String) throws -> URL {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("courrier-\(UUID())", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent(safeFilename(filename), isDirectory: false)
        do {
            try data.write(to: file, options: .atomic)
            return file
        } catch {
            try? manager.removeItem(at: directory)
            throw error
        }
    }

    static func remove(_ file: URL) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    private static func safeFilename(_ filename: String) -> String {
        let separators = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        let safe = filename.components(separatedBy: separators).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if safe.isEmpty || safe == "." || safe == ".." { return "Pièce jointe" }
        if safe.utf8.count <= 240 { return safe }
        let ext = (safe as NSString).pathExtension
        return ext.isEmpty || ext.utf8.count > 32 ? "Pièce jointe" : "Pièce jointe.\(ext)"
    }
}
