import Foundation

enum MailAction: Codable, Sendable {
    case reply, forward

    var title: String { self == .reply ? "Répondre" : "Transférer" }
}

struct MailEnvelope: Codable, Sendable {
    let subject: String
    let messageID: String
    let references: [String]
    let replyAddresses: [String]
    // Older drafts only stored the direct reply address.
    private let toAddresses: [String]?
    private let ccAddresses: [String]?

    init?(subject: String?, messageID: String?, references: String?, previousReply: String?,
          sender: String?, replyTo: String?, to: String?, cc: String? = nil, sentByMe: Bool) {
        guard let parent = Self.messageIDs(in: messageID).first else { return nil }
        self.subject = Self.headerLine(subject ?? "")
        self.messageID = parent
        let chain = Self.messageIDs(in: references)
        let ancestors = chain.isEmpty ? Self.messageIDs(in: previousReply) : chain
        var seen: Set<String> = [parent]
        let unique = ancestors.filter { seen.insert($0).inserted }
        let kept = unique.count > 19 ? [unique[0]] + Array(unique.suffix(18)) : unique
        self.references = kept + [parent]

        let direct = MailAddress.fromHeader(to)
        toAddresses = direct
        ccAddresses = MailAddress.fromHeader(cc)
        if sentByMe {
            replyAddresses = direct
        } else {
            let preferred = MailAddress.fromHeader(replyTo)
            replyAddresses = preferred.isEmpty ? MailAddress.fromHeader(sender) : preferred
        }
    }

    func replyAll(excluding account: String?) -> (to: [String], cc: [String])? {
        guard let account else { return nil }
        var seen = Set([account.lowercased()])
        var to = (replyAddresses + (toAddresses ?? [])).filter { seen.insert($0.lowercased()).inserted }
        var cc = (ccAddresses ?? []).filter { seen.insert($0.lowercased()).inserted }
        guard to.count + cc.count > 1 else { return nil }
        if to.isEmpty { to.append(cc.removeFirst()) }
        return (to, cc)
    }

    private static let idPattern = try! NSRegularExpression(pattern: #"<[^\s<>@]+@[^\s<>@]+>"#)

    private static func messageIDs(in value: String?) -> [String] {
        guard let value else { return [] }
        return idPattern.matches(in: value, range: NSRange(value.startIndex..., in: value)).compactMap { match in
            guard let range = Range(match.range, in: value) else { return nil }
            let id = value[range]
            let core = id.dropFirst().dropLast()
            guard core.utf8.count <= 500, core.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
            return String(id)
        }
    }

    static func headerLine(_ value: String) -> String {
        value.replacingOccurrences(of: #"[\r\n]+[ \t]*"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\t", with: " ")
            .unicodeScalars.filter { $0.value >= 32 && !(127...159).contains($0.value) }
            .reduce(into: "") { $0.unicodeScalars.append($1) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum MailAddress {
    private static let pattern = #"^[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+(?:\.[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+)*@[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)+$"#

    static func valid(_ value: String) -> Bool {
        value.utf8.count <= 254 && value.range(of: pattern, options: .regularExpression) == value.startIndex..<value.endIndex
    }

    static func recipients(_ value: String) throws -> [String] {
        let addresses = value.split(whereSeparator: { $0 == "," || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !value.contains(where: \.isNewline), !addresses.isEmpty, addresses.allSatisfy(valid) else {
            throw MailSendError.recipients
        }
        return unique(addresses)
    }

    static func fromHeader(_ value: String?) -> [String] {
        mailboxes(from: value).map(\.address)
    }

    static func mailboxes(from value: String?) -> [(address: String, name: String?)] {
        guard let value else { return [] }
        var addresses: [(address: String, name: String?)] = []
        var seen: Set<String> = []
        var token = ""
        var angleAddress: String?
        var displayName: String?
        var inAngle = false
        var quoted = false
        var escaped = false
        var commentDepth = 0

        func appendAddress() {
            let candidate = (angleAddress ?? token).trimmingCharacters(in: .whitespaces)
            if valid(candidate), seen.insert(candidate.lowercased()).inserted {
                addresses.append((candidate, displayName))
            }
            token = ""
            angleAddress = nil
            displayName = nil
        }

        for character in MailEnvelope.headerLine(value) {
            if escaped {
                escaped = false
                continue
            }
            if character == "\\" && (quoted || commentDepth > 0) {
                escaped = true
            } else if !quoted && character == "(" {
                commentDepth += 1
            } else if commentDepth > 0 {
                if character == ")" { commentDepth -= 1 }
            } else if character == "\"" {
                quoted.toggle()
            } else if !quoted && character == "<" {
                let name = token.trimmingCharacters(in: .whitespaces)
                displayName = name.isEmpty ? nil : name
                inAngle = true
                angleAddress = ""
            } else if !quoted && character == ">" {
                inAngle = false
            } else if !quoted && !inAngle && (character == "," || character == ";" || character == ":") {
                appendAddress()
            } else if inAngle {
                angleAddress?.append(character)
            } else {
                token.append(character)
            }
        }
        appendAddress()
        return addresses
    }

    private static func unique(_ addresses: [String]) -> [String] {
        var seen: Set<String> = []
        return addresses.filter { seen.insert($0.lowercased()).inserted }
    }
}

struct MailRecipients {
    let to: [String]
    let cc: [String]
    let bcc: [String]

    init(to: String, cc: String, bcc: String) throws {
        self.to = try MailAddress.recipients(to)
        var seen = Set(self.to.map { $0.lowercased() })
        func copies(_ value: String) throws -> [String] {
            guard !value.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
            return try MailAddress.recipients(value).filter { seen.insert($0.lowercased()).inserted }
        }
        self.cc = try copies(cc)
        self.bcc = try copies(bcc)
    }
}

enum MailSendError: LocalizedError {
    case recipients, sender, emptyReply, emptyFeedback, missingThread, missingOriginal, permission, tooLarge, uncertain, rejected(Int)
    case attachmentsTooLarge, unreadableAttachment(String)

    var errorDescription: String? {
        switch self {
        case .recipients: "Saisis une adresse valide par destinataire, séparée par une virgule."
        case .sender: "Impossible de déterminer une adresse d’expéditeur Gmail valide."
        case .emptyReply: "Écris une réponse avant de l’envoyer."
        case .emptyFeedback: "Écris un message avant de l’envoyer."
        case .missingThread: "Ce message n’a pas de référence utilisable pour un envoi dans le même fil."
        case .missingOriginal: "Impossible de récupérer le message d’origine pour le joindre au transfert."
        case .permission: "Gmail demande une autorisation d’envoi. Clique sur Autoriser l’envoi."
        case .tooLarge: "Le message à envoyer dépasse la taille acceptée par Gmail."
        case .attachmentsTooLarge: "La taille totale des pièces jointes dépasse 25 Mo."
        case .unreadableAttachment(let filename): "Impossible de lire le fichier « \(filename) »."
        case .uncertain: "Gmail n’a pas confirmé l’envoi. Vérifie les messages envoyés avant de réessayer."
        case .rejected(let status): "Gmail a refusé l’envoi (HTTP \(status))."
        }
    }
}

struct SentMail: Decodable, Sendable {
    let id: String
    let threadId: String
}

struct MailComposition: Identifiable, Codable, Sendable {
    struct Thread: Sendable {
        let id: String
        let action: MailAction
        let letter: Letter
        let envelope: MailEnvelope
    }

    var id = UUID()
    let thread: Thread?
    let isFeedback: Bool

    init(isFeedback: Bool = false) {
        thread = nil
        self.isFeedback = isFeedback
    }

    init?(action: MailAction, threadID: String, letter: Letter) {
        guard let envelope = letter.envelope else { return nil }
        thread = Thread(id: threadID, action: action, letter: letter, envelope: envelope)
        isFeedback = false
    }

    static var feedbackRecipient: String? {
        Bundle.main.object(forInfoDictionaryKey: "CourrierFeedbackRecipient") as? String
    }

    var fixedRecipient: String? { isFeedback ? Self.feedbackRecipient : nil }

    func requiresBody(hasAttachments: Bool) -> Bool {
        isFeedback || (thread?.action == .reply && !hasAttachments)
    }

    func validateBody(_ note: String, hasAttachments: Bool) throws {
        if requiresBody(hasAttachments: hasAttachments) && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw isFeedback ? MailSendError.emptyFeedback : MailSendError.emptyReply
        }
    }

    func threadID(forSubject subject: String?) -> String? {
        guard let thread, messageSubject(subject) == thread.envelope.subject else { return nil }
        return thread.id
    }

    private func messageSubject(_ subject: String?) -> String {
        if let thread, thread.action == .reply { return thread.envelope.subject }
        return subject.map(MailEnvelope.headerLine) ?? thread?.envelope.subject ?? ""
    }

    func mime(from: String, recipients: MailRecipients, subject: String?, note: String, original: Data?,
              attachments: [OutgoingAttachment] = []) throws -> Data {
        guard MailAddress.valid(from) else { throw MailSendError.sender }
        try validateBody(note, hasAttachments: !attachments.isEmpty)
        guard attachments.reduce(0, { $0 + $1.data.count }) <= OutgoingAttachment.maximumTotalSize else {
            throw MailSendError.attachmentsTooLarge
        }
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.timeZone = TimeZone(secondsFromGMT: 0)
        date.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        let messageDomain = from.split(separator: "@").last!
        var fields = [
            "From: \(from)",
            "To: \(recipients.to.joined(separator: ",\r\n "))"
        ]
        if !recipients.cc.isEmpty { fields.append("Cc: \(recipients.cc.joined(separator: ",\r\n "))") }
        if !recipients.bcc.isEmpty { fields.append("Bcc: \(recipients.bcc.joined(separator: ",\r\n "))") }
        fields += [
            "Subject: \(Self.mimeSubject(messageSubject(subject)))",
            "Date: \(date.string(from: .now))",
            "Message-ID: <\(id.uuidString.lowercased()).courrier@\(messageDomain)>"
        ]
        if let thread, threadID(forSubject: subject) != nil {
            fields.append("In-Reply-To: \(thread.envelope.messageID)")
            fields.append("References: \(thread.envelope.references.joined(separator: "\r\n "))")
        }
        fields.append("MIME-Version: 1.0")
        let headers = fields.joined(separator: "\r\n")

        let forwarded: Data?
        let text: String
        if let thread, thread.action == .forward {
            guard let original, let message = Self.withoutBlindRecipients(original) else {
                throw MailSendError.missingOriginal
            }
            forwarded = message
            let quote = "Message transféré\nDe : \(thread.letter.sender)\nObjet : \(thread.envelope.subject)\n\n\(thread.letter.text)"
            text = note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? quote : note + "\n\n" + quote
        } else {
            forwarded = nil
            text = note
        }

        if forwarded == nil && attachments.isEmpty {
            return Data((headers + "\r\n" + Self.textPart(note) + "\r\n").utf8)
        }
        let boundary = "courrier-\(id.uuidString)"
        let delimiter = "\r\n--\(boundary)"
        let beginning = headers + "\r\nContent-Type: multipart/mixed; boundary=\"\(boundary)\"\r\n"
            + delimiter + "\r\n" + Self.textPart(text)
        var data = Data(beginning.utf8)
        if let forwarded {
            let originalHeaders = "Content-Type: message/rfc822; name=\"message-original.eml\"\r\n"
                + "Content-Disposition: attachment; filename=\"message-original.eml\"\r\n"
                + "Content-Transfer-Encoding: 8bit\r\n\r\n"
            data.append(contentsOf: (delimiter + "\r\n" + originalHeaders).utf8)
            data.append(forwarded)
        }
        for attachment in attachments {
            try Task.checkCancellation()
            data.append(contentsOf: (delimiter + "\r\n" + attachment.mimePart).utf8)
        }
        data.append(contentsOf: (delimiter + "--\r\n").utf8)
        return data
    }

    private static func textPart(_ body: String) -> String {
        let canonical = body.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: "\r\n")
        let encoded = Data(canonical.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
        return "Content-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n" + encoded
    }

    private static func mimeSubject(_ value: String) -> String {
        let ascii = value.utf8.allSatisfy { (32...126).contains($0) }
        if ascii && value.utf8.count <= 900 { return value }
        if ascii && value.contains("=?") {
            return value.split(separator: " ").joined(separator: "\r\n ")
        }
        var words: [String] = []
        var bytes = Data()
        for scalar in value.unicodeScalars {
            let next = String(scalar).utf8
            if bytes.count + next.count > 45 {
                words.append("=?UTF-8?B?\(bytes.base64EncodedString())?=")
                bytes.removeAll(keepingCapacity: true)
            }
            bytes.append(contentsOf: next)
        }
        if !bytes.isEmpty { words.append("=?UTF-8?B?\(bytes.base64EncodedString())?=") }
        return words.joined(separator: "\r\n ")
    }

    private static func withoutBlindRecipients(_ raw: Data) -> Data? {
        let crlf = Data("\r\n\r\n".utf8)
        let lf = Data("\n\n".utf8)
        let range = [raw.range(of: crlf), raw.range(of: lf)].compactMap { $0 }.min { $0.lowerBound < $1.lowerBound }
        guard let range else { return nil }
        let separator = Data((range.count == 4 ? "\r\n" : "\n").utf8)
        var headers = Data()
        var skip = false
        for line in raw[..<range.lowerBound].split(separator: 10) {
            let field = line.last == 13 ? line.dropLast() : line
            if field.first != 32 && field.first != 9 {
                let name = String(decoding: field.prefix { $0 != 58 }, as: UTF8.self).lowercased()
                skip = name == "bcc" || name == "resent-bcc"
            }
            if !skip {
                if !headers.isEmpty { headers.append(separator) }
                headers.append(contentsOf: field)
            }
        }
        headers.append(raw[range.lowerBound...])
        return headers
    }
}
