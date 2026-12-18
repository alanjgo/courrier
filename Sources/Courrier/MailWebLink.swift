import Foundation

enum MailWebLink {
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func destination(_ address: String) -> URL? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed.hasPrefix("//") ? "https:" + trimmed : trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    static func linkedText(_ text: String) -> AttributedString {
        let matches = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        var result = AttributedString()
        var end = text.startIndex
        for match in matches {
            guard let url = match.url.flatMap({ destination($0.absoluteString) }),
                  let range = Range(match.range, in: text) else { continue }
            result += AttributedString(text[end..<range.lowerBound])
            var link = AttributedString(text[range])
            link.link = url
            result += link
            end = range.upperBound
        }
        result += AttributedString(text[end...])
        return result
    }
}
