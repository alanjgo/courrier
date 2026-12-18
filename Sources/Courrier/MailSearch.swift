import Foundation

struct MailSearch: Sendable {
    let text: String
    private let terms: [Substring]

    init?(_ input: String) {
        let terms = input.split { $0.isWhitespace || $0 == "\"" }
        guard !terms.isEmpty else { return nil }
        self.terms = terms
        text = terms.joined(separator: " ")
    }

    var gmailQuery: String {
        let words = terms.map { term in
            let escaped = term.replacingOccurrences(of: "\\", with: "\\\\")
            return "\"\(escaped)\""
        }.joined(separator: " ")
        let fields = ["from", "to", "cc", "bcc", "subject"].map { "\($0):(\(words))" }
        return "{(\(words)) \(fields.joined(separator: " "))}"
    }

    func matches(_ fields: [String]) -> Bool {
        let text = fields.joined(separator: "\n")
        return terms.allSatisfy { term in
            text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}
