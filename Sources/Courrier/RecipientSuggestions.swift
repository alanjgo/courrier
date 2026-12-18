import Foundation
import CoreFoundation

struct RecipientContact: Codable, Equatable, Sendable, Identifiable {
    let address: String
    let name: String?
    let date: Date?

    var id: String { address.lowercased() }

    static func displayName(_ name: String?) -> String? {
        guard let name, name.contains("=?") else { return name }
        let value = name.replacingOccurrences(of: #"(?<=\?=)[ \t]+(?==\?)"#, with: "", options: .regularExpression)
        let words = value.matches(of: #/=\?([^?]+)\?([bBqQ])\?([^?]+)\?=/#)
        guard !words.isEmpty else { return nil }
        var decoded = ""
        var end = value.startIndex
        for word in words {
            let charset = CFStringConvertIANACharSetNameToEncoding(String(word.1) as CFString)
            guard charset != kCFStringEncodingInvalidId else { return nil }
            let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(charset))
            let data = word.2.lowercased() == "b" ? Data(base64Encoded: String(word.3)) : quotedPrintableName(word.3)
            guard let data, let replacement = String(data: data, encoding: encoding) else { return nil }
            decoded += value[end..<word.range.lowerBound]
            decoded += replacement
            end = word.range.upperBound
        }
        decoded += value[end...]
        let clean = MailEnvelope.headerLine(decoded)
        return clean.isEmpty ? nil : clean
    }

    private static func quotedPrintableName(_ value: Substring) -> Data? {
        let bytes = Array(value.utf8)
        var decoded = Data()
        var index = 0
        while index < bytes.count {
            switch bytes[index] {
            case 61: // =
                guard index + 2 < bytes.count,
                      let byte = UInt8(String(decoding: bytes[(index + 1)...(index + 2)], as: UTF8.self), radix: 16) else { return nil }
                decoded.append(byte)
                index += 3
            case 95: // _
                decoded.append(32)
                index += 1
            default:
                decoded.append(bytes[index])
                index += 1
            }
        }
        return decoded
    }
}

struct RecipientDirectory {
    private(set) var contacts: [RecipientContact] = []

    mutating func record(_ additions: [RecipientContact]) {
        guard !additions.isEmpty else { return }
        var byAddress = Dictionary(uniqueKeysWithValues: contacts.map { ($0.id, $0) })
        for contact in additions where MailAddress.valid(contact.address) {
            let previous = byAddress[contact.id]
            let isNewer = (contact.date ?? .distantPast) >= (previous?.date ?? .distantPast)
            let name = isNewer ? contact.name ?? previous?.name : previous?.name ?? contact.name
            let address = isNewer ? contact.address : previous?.address ?? contact.address
            byAddress[contact.id] = RecipientContact(address: address, name: name,
                                                     date: isNewer ? contact.date : previous?.date)
        }
        contacts = Array(byAddress.values.sorted(by: Self.recentFirst).prefix(2_000))
    }

    func suggestions(for input: RecipientInput, excluding ownAddress: String?) -> [RecipientContact] {
        let query = Self.fold(input.query)
        guard !query.isEmpty else { return [] }
        let excluded = input.otherAddresses.union([ownAddress?.lowercased() ?? ""])
        var prefixes: [RecipientContact] = []
        var substrings: [RecipientContact] = []
        for contact in contacts where !excluded.contains(contact.id) {
            let address = Self.fold(contact.address)
            let name = Self.fold(contact.name ?? "")
            if address.hasPrefix(query) || name.hasPrefix(query) {
                prefixes.append(contact)
                if prefixes.count == 5 { break }
            } else if substrings.count < 5, address.contains(query) || name.contains(query) {
                substrings.append(contact)
            }
        }
        return Array((prefixes + substrings).prefix(5))
    }

    private static func recentFirst(_ lhs: RecipientContact, _ rhs: RecipientContact) -> Bool {
        let left = lhs.date ?? .distantPast
        let right = rhs.date ?? .distantPast
        return left == right ? lhs.id < rhs.id : left > right
    }

    private static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

struct RecipientInput {
    private let text: String
    private let token: NSRange
    let query: String
    let otherAddresses: Set<String>

    init?(_ text: String, selection: NSRange, excluding addresses: [String] = []) {
        let value = text as NSString
        guard selection.location >= 0, selection.location <= value.length,
              selection.length >= 0, selection.length <= value.length - selection.location else { return nil }
        let separators = CharacterSet(charactersIn: ",;")
        guard value.rangeOfCharacter(from: separators, options: [], range: selection).location == NSNotFound else { return nil }
        let before = value.rangeOfCharacter(from: separators, options: .backwards,
                                            range: NSRange(location: 0, length: selection.location))
        let after = value.rangeOfCharacter(from: separators, options: [],
                                           range: NSRange(location: NSMaxRange(selection),
                                                          length: value.length - NSMaxRange(selection)))
        let start = before.location == NSNotFound ? 0 : NSMaxRange(before)
        let end = after.location == NSNotFound ? value.length : after.location
        self.text = text
        token = NSRange(location: start, length: end - start)
        query = value.substring(with: token).trimmingCharacters(in: .whitespaces)
        let others = value.replacingCharacters(in: token, with: "")
        otherAddresses = Set((others.components(separatedBy: separators) + addresses).map {
            $0.trimmingCharacters(in: .whitespaces).lowercased()
        })
    }

    func inserting(_ address: String, appendsSeparator: Bool = true) -> (text: String, caret: NSRange) {
        let value = text as NSString
        let trailingSeparator = appendsSeparator && NSMaxRange(token) == value.length ? ", " : ""
        let replacement = (token.location == 0 ? "" : " ") + address + trailingSeparator
        return (value.replacingCharacters(in: token, with: replacement),
                NSRange(location: token.location + replacement.utf16.count, length: 0))
    }
}
