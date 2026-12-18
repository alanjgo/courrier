import Foundation
import UniformTypeIdentifiers

enum MailFolder: String, Sendable {
    case inbox, sent, archived

    var listFilter: URLQueryItem {
        switch self {
        case .inbox: .init(name: "labelIds", value: "INBOX")
        case .sent: .init(name: "labelIds", value: "SENT")
        case .archived: .init(name: "q", value: "in:archive")
        }
    }

    func includes(_ labels: [String]) -> Bool {
        switch self {
        case .inbox: labels.contains("INBOX") && !labels.contains("SENT")
        case .sent: labels.contains("SENT") && !labels.contains("TRASH") && !labels.contains("SPAM")
        case .archived: !labels.contains(where: Self.archiveExclusions.contains)
        }
    }

    static let archiveExclusions: Set<String> = ["INBOX", "SENT", "DRAFT", "TRASH", "SPAM"]
}

struct Conversation: Identifiable, Codable, Sendable {
    let id: String
    let subject: String
    let correspondent: String
    let snippet: String
    let date: Date?
    var unread: Bool
    var messageIDs: [String] = []
    var logoDomain: String?
    var isInInbox: Bool?
    var recipientContacts: [RecipientContact]?

    static func newestFirst(_ lhs: Self, _ rhs: Self) -> Bool {
        (lhs.date ?? .distantPast, lhs.id) > (rhs.date ?? .distantPast, rhs.id)
    }
}

struct ConversationPage: Sendable {
    let conversations: [Conversation]
    let nextPageToken: String?
}

struct IncomingMail: Sendable {
    let id: String
    let sender: String
    let subject: String
}

enum ConversationAction: Sendable {
    case archive, markRead, markUnread
}

struct MailSender {
    let label: String
    let address: String?

    init(_ header: String?) {
        var name = MailEnvelope.headerLine(header ?? "")
        var address: String?
        if let mailbox = name.firstMatch(of: #/\s*<([^<>]*@[^<>]*)>(?:\s*\([^()]*\))*$/#) {
            address = mailbox.1.trimmingCharacters(in: .whitespaces)
            name.removeSubrange(mailbox.range)
        }
        if name.count >= 2, name.first == "\"", name.last == "\"" {
            name = String(name.dropFirst().dropLast())
                .replacingOccurrences(of: #"\\(.)"#, with: "$1", options: .regularExpression)
        }
        name = name.trimmingCharacters(in: .whitespaces)
        if let email = name.firstMatch(of: #/(?:"(?:[^"\\]|\\.)*"|[^\s<>@(),;:"]+)@[^\s<>@(),;:"]+/#) {
            label = address ?? String(email.output)
            self.address = label
            return
        }
        self.address = address
        label = name.isEmpty ? address ?? "Expéditeur inconnu" : name
    }
}

struct Letter: Identifiable, Sendable {
    let id: String
    let sender: String
    let date: Date?
    let text: String
    let previewOnly: Bool
    var sentTo: String?
    var formatted: MailHTML?
    var envelope: MailEnvelope?
    var attachments: [MailAttachment] = []
    var recipientLogoDomain: String?

    func logoDomain(in folder: MailFolder) -> String? {
        if folder == .sent, sentTo != nil { return recipientLogoDomain }
        return LogoDomain.fromHeader(sender)
    }
}

struct MailAttachment: Identifiable, Sendable {
    enum Source: Sendable {
        case inline(String)
        case gmail(String)
    }

    let id: Int
    let filename: String
    let source: Source
}

enum MailAttachmentError: LocalizedError {
    case unavailable

    var errorDescription: String? {
        "Le fichier est indisponible."
    }
}

enum GmailError: LocalizedError {
    case status(Int)
    case modificationPermission
    case rateLimited

    var errorDescription: String? {
        switch self {
        case .status(401): "Gmail a expiré la session. Reconnecte ton compte."
        case .status(403): "Accès refusé par Gmail. Vérifie que l’API Gmail est activée et que l’action est autorisée."
        case .status(404): "Cette conversation n’est plus disponible. Actualise la boîte."
        case .status(429), .rateLimited: "Gmail limite temporairement les requêtes. Réessaie dans un instant."
        case .status(let code): "Gmail est indisponible (HTTP \(code))."
        case .modificationPermission: "Clique sur « Autoriser les modifications » pour modifier cette conversation."
        }
    }
}

typealias ConversationUpdate = @MainActor @Sendable (_ id: String, _ conversation: Conversation?) -> Void

struct GmailClient: Sendable {
    let token: String
    var session: URLSession = .ephemeralMailSession
    var pacer = GmailRequestPacer.shared

    func conversations(in folder: MailFolder, pageToken: String? = nil, excluding knownIDs: Set<String> = [],
                       onUpdate: ConversationUpdate = { _, _ in }) async throws -> ConversationPage {
        try await listConversations(in: folder, filter: folder.listFilter, pageToken: pageToken,
                                    excluding: knownIDs, onUpdate: onUpdate)
    }

    func search(_ search: MailSearch, pageToken: String?, excluding knownIDs: Set<String>) async throws -> ConversationPage {
        let filter = URLQueryItem(name: "q", value: search.gmailQuery)
        var token = pageToken
        var visited = Set<String>()
        var canRebase = pageToken != nil
        while true {
            if let token, !visited.insert(token).inserted { throw URLError(.badServerResponse) }
            do {
                let page = try await listConversations(in: nil, filter: filter, pageToken: token, excluding: knownIDs)
                guard page.conversations.isEmpty, let next = page.nextPageToken else { return page }
                token = next
            } catch GmailError.status(400) where canRebase && token == pageToken {
                // Rebuild an expired cursor and skip results that are already displayed.
                canRebase = false
                token = nil
                visited.removeAll()
            }
        }
    }

    private func listConversations(in folder: MailFolder?, filter: URLQueryItem, pageToken: String?,
                                   excluding knownIDs: Set<String>,
                                   onUpdate: ConversationUpdate = { _, _ in }) async throws -> ConversationPage {
        var query = [filter, URLQueryItem(name: "maxResults", value: String(ConversationCache.pageSize))]
        if let pageToken {
            query.append(URLQueryItem(name: "pageToken", value: pageToken))
        }
        let page: GmailPage = try await get(["threads"], query, method: .listOrModifyThreads)

        var conversations: [Conversation] = []
        var seen = knownIDs
        let items = (page.threads ?? []).filter { seen.insert($0.id).inserted }
        try await summaries(items, in: folder) { item, row in
            if let row {
                conversations.append(row)
                await onUpdate(item.id, row)
            }
        }
        let nextPageToken = page.nextPageToken.flatMap { token in
            token.isEmpty || token == pageToken ? nil : token
        }
        return ConversationPage(conversations: conversations, nextPageToken: nextPageToken)
    }

    func moreConversations(in folder: MailFolder, pageToken: String?, excluding knownIDs: Set<String>,
                           onUpdate: ConversationUpdate = { _, _ in }) async throws -> ConversationPage {
        if let pageToken {
            do {
                return try await conversations(in: folder, pageToken: pageToken, excluding: knownIDs, onUpdate: onUpdate)
            } catch GmailError.status(400) {
                // A stale pagination token can be rebuilt from the list of IDs.
            }
        }
        var token: String?
        var visited = Set<String>()
        while true {
            let page = try await conversations(in: folder, pageToken: token, excluding: knownIDs, onUpdate: onUpdate)
            guard page.conversations.isEmpty, let next = page.nextPageToken else { return page }
            guard visited.insert(next).inserted else { throw URLError(.badServerResponse) }
            token = next
        }
    }

    private func summaries(_ items: [GmailPage.Item], in folder: MailFolder?,
                           receive: (GmailPage.Item, Conversation?) async -> Void) async throws {
        let headers: [String]
        switch folder {
        case .sent: headers = ["To", "Cc", "Bcc", "Subject"]
        case .inbox, .archived: headers = ["From", "Subject"]
        case nil: headers = ["From", "To", "Cc", "Bcc", "Subject"]
        }
        let fields = "id,snippet,messages(id,internalDate,labelIds,snippet,payload/headers)"
        let query = [URLQueryItem(name: "format", value: "metadata"), URLQueryItem(name: "fields", value: fields)]
            + headers.map { URLQueryItem(name: "metadataHeaders", value: $0) }
        // Gmail lists newest first. Publish each small batch before requesting the next.
        for start in stride(from: 0, to: items.count, by: 10) {
            var pending = Array(items[start..<min(start + 10, items.count)])
            var delay = 1
            while !pending.isEmpty {
                let reads = pending.map { makeRequest(["threads", $0.id], query) }
                let request = reads.count == 1 ? reads[0] : try GmailBatch.request(for: reads, token: token)
                let (data, response) = try await perform(request, units: reads.count * GmailMethod.threadMetadata.rawValue)
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                let parts: [GmailBatch.Part]
                if reads.count == 1 {
                    parts = [.init(status: http.statusCode, headers: [:], body: data)]
                } else {
                    guard http.statusCode == 200 else { throw GmailError.status(http.statusCode) }
                    parts = try GmailBatch.decode(data, contentType: http.value(forHTTPHeaderField: "Content-Type"), count: reads.count)
                }
                var retry: [GmailPage.Item] = []
                var cooldown = Double(delay)
                for (item, part) in zip(pending, parts) where Self.isRateLimited(part.status, part.body) {
                    retry.append(item)
                    cooldown = max(cooldown, part.headers["retry-after"].flatMap(Self.retryDelay) ?? 0)
                }
                if !retry.isEmpty { try await pacer.pause(seconds: cooldown) }
                for (item, part) in zip(pending, parts) {
                    switch part.status {
                    case 200:
                        let thread = try JSONDecoder().decode(GmailThread.self, from: part.body)
                        guard thread.id == item.id else { throw URLError(.badServerResponse) }
                        await receive(item, thread.conversation(in: folder, fallbackSnippet: item.snippet))
                    case 404: await receive(item, nil)
                    default:
                        if !Self.isRateLimited(part.status, part.body) { throw GmailError.status(part.status) }
                    }
                }
                guard retry.isEmpty || delay < 4 else { throw GmailError.rateLimited }
                pending = retry
                delay *= 2
            }
        }
    }

    func synchronize(_ folder: MailFolder, since historyID: String?, cached: [Conversation],
                     nextPageToken: String?, initialCursor: String? = nil, onUpdate: ConversationUpdate = { _, _ in }) async throws -> (ConversationPage, String) {
        if let historyID {
            do {
                let changes = try await changedThreads(since: historyID, in: folder, known: Set(cached.map(\.id)))
                if changes.ids.isEmpty {
                    return (ConversationPage(conversations: cached, nextPageToken: nextPageToken), changes.cursor)
                }
                var rows = Dictionary(uniqueKeysWithValues: cached.map { ($0.id, $0) })
                let items = changes.ids.sorted().map { GmailPage.Item(id: $0, snippet: nil) }
                try await summaries(items, in: folder) { item, row in
                    rows[item.id] = row
                    await onUpdate(item.id, row)
                }
                return (ConversationPage(conversations: Array(rows.values), nextPageToken: nextPageToken), changes.cursor)
            } catch GmailError.status(404) {
                // A missing thread is handled separately above. A missing history cursor needs a new baseline.
            }
        }
        // Capture the cursor first so changes during the initial page load are replayed.
        let baseline: String
        if let initialCursor { baseline = initialCursor } else { baseline = try await mailboxProfile().historyId }
        return (try await conversations(in: folder, onUpdate: onUpdate), baseline)
    }

    private func changedThreads(since cursor: String, in folder: MailFolder, known: Set<String>) async throws -> (ids: Set<String>, cursor: String) {
        var ids = Set<String>()
        let fields = "history(messages/threadId,messagesAdded/message(threadId,labelIds),messagesDeleted/message/threadId,"
            + "labelsAdded(message/threadId,labelIds),labelsRemoved(message/threadId,labelIds)),nextPageToken,historyId"
        let next = try await readHistory(since: cursor, fields: fields) { record in
            ids.formUnion(record.changedThreads(in: folder, known: known))
        }
        return (ids, next)
    }

    func inboxArrivals(since cursor: String) async throws -> (ids: [String], cursor: String) {
        var ids: [String] = []
        var seen = Set<String>()
        let next = try await readHistory(since: cursor, fields: "history/messagesAdded/message/id,nextPageToken,historyId",
                                         filters: [.init(name: "labelId", value: "INBOX"),
                                                   .init(name: "historyTypes", value: "messageAdded")]) { record in
            for event in record.messagesAdded ?? [] {
                if let id = event.message.id, seen.insert(id).inserted { ids.append(id) }
            }
        }
        return (ids, next)
    }

    func incomingMail(_ id: String) async throws -> IncomingMail? {
        let query = [URLQueryItem(name: "format", value: "metadata"),
                     .init(name: "fields", value: "id,labelIds,payload/headers"),
                     .init(name: "metadataHeaders", value: "From"),
                     .init(name: "metadataHeaders", value: "Subject")]
        do {
            let message: GmailThread.Message = try await get(["messages", id], query, method: .message)
            guard message.id == id else { throw URLError(.badServerResponse) }
            let labels = Set(message.labelIds ?? [])
            // Gmail can put a message sent to one's own address in both Inbox and Sent.
            guard labels.contains("INBOX"), labels.isDisjoint(with: ["SPAM", "TRASH", "DRAFT"]) else { return nil }
            let sender = MailSender(message.payload?.header("From")).label
            let subject = MailEnvelope.headerLine(message.payload?.header("Subject") ?? "")
            return IncomingMail(id: id, sender: sender, subject: subject.isEmpty ? "Sans objet" : subject)
        } catch GmailError.status(404) {
            return nil
        }
    }

    private func readHistory(since cursor: String, fields: String, filters: [URLQueryItem] = [],
                             receive: (HistoryPage.Record) -> Void) async throws -> String {
        var query = [URLQueryItem(name: "startHistoryId", value: cursor),
                     URLQueryItem(name: "fields", value: fields),
                     URLQueryItem(name: "maxResults", value: "500")] + filters
        var tokens = Set<String>()
        while true {
            let page: HistoryPage = try await get(["history"], query, method: .history)
            for record in page.history ?? [] {
                receive(record)
            }
            guard let token = page.nextPageToken, !token.isEmpty else { return page.historyId }
            guard tokens.insert(token).inserted else { throw URLError(.badServerResponse) }
            query.removeAll { $0.name == "pageToken" }
            query.append(.init(name: "pageToken", value: token))
        }
    }

    func letters(in id: String) async throws -> [Letter] {
        let thread: GmailThread = try await get(["threads", id], [
            URLQueryItem(name: "format", value: "full")
        ], method: .fullThread, priority: .reading)
        var letters: [Letter] = []
        for message in thread.messages ?? [] {
            let plainText: String?
            if let plainPart = message.payload?.bodyPart("text/plain"),
               let data = try await partData(plainPart, messageID: message.id) {
                plainText = plainPart.decodedText(data)
            } else {
                plainText = nil
            }
            var letter = message.letter(plainText: plainText)
            var embeddedIDs = Set<String>()
            if let payload = message.payload,
               let htmlPart = payload.bodyPart("text/html"),
               let data = try await partData(htmlPart, messageID: message.id),
               let html = htmlPart.decodedText(data),
               var formatted = MailHTML(html) {
                let inlineIDs = formatted.inlineIDs
                for (id, part) in payload.inlineImages where inlineIDs.contains(id) {
                    if let type = part.mimeType, let data = try await partData(part, messageID: message.id),
                       let image = MailImage(type: type, data: data) {
                        formatted.embed(image, for: id)
                        embeddedIDs.insert(id)
                    }
                }
                letter.formatted = formatted
            }
            letter.attachments = message.payload?.attachments(excludingInline: embeddedIDs) ?? []
            letters.append(letter)
        }
        return letters
    }

    func modify(_ id: String, action: ConversationAction) async throws {
        let labels: LabelChange
        switch action {
        case .archive: labels = LabelChange(removeLabelIds: ["INBOX"])
        case .markRead: labels = LabelChange(removeLabelIds: ["UNREAD"])
        case .markUnread: labels = LabelChange(addLabelIds: ["UNREAD"])
        }
        var request = makeRequest(["threads", id, "modify"], [.init(name: "fields", value: "id")])
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(labels)
        let (data, response) = try await perform(request, units: GmailMethod.listOrModifyThreads.rawValue)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 403, (try? JSONDecoder().decode(Forbidden.self, from: data))?.missingScope == true {
            throw GmailError.modificationPermission
        }
        guard http.statusCode == 200 else { throw GmailError.status(http.statusCode) }
    }

    func send(_ composition: MailComposition, recipients: String, cc: String = "", bcc: String = "",
              subject: String? = nil, note: String,
              attachments: [OutgoingAttachment] = []) async throws -> SentMail {
        let addresses = try MailRecipients(to: recipients, cc: cc, bcc: bcc)
        try composition.validateBody(note, hasAttachments: !attachments.isEmpty)
        let profile: Profile = try await get(["profile"], [], method: .profile)
        let original: Data?
        if let thread = composition.thread, thread.action == .forward {
            let message: RawMessage = try await get(["messages", thread.letter.id], [
                URLQueryItem(name: "format", value: "raw")
            ], method: .rawMessage)
            guard let data = Data(base64URL: message.raw) else { throw MailSendError.missingOriginal }
            original = data
        } else {
            original = nil
        }
        try Task.checkCancellation()
        let raw = try composition.mime(from: profile.emailAddress, recipients: addresses, subject: subject, note: note,
                                       original: original, attachments: attachments)
        var request = makeRequest(["messages", "send"], [])
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Submission(threadId: composition.threadID(forSubject: subject), raw: raw.base64URL))

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await perform(request, units: GmailMethod.send.rawValue)
        } catch GmailError.rateLimited {
            throw GmailError.rateLimited
        } catch {
            throw MailSendError.uncertain
        }
        guard let http = response as? HTTPURLResponse else { throw MailSendError.uncertain }
        switch http.statusCode {
        case 200..<300:
            // A malformed success response must never cause another send.
            guard let sent = try? JSONDecoder().decode(SentMail.self, from: data) else { throw MailSendError.uncertain }
            return sent
        case 401:
            throw GmailError.status(401)
        case 403 where (try? JSONDecoder().decode(Forbidden.self, from: data))?.missingScope == true:
            throw MailSendError.permission
        case 413:
            throw MailSendError.tooLarge
        case 408, 500...599:
            throw MailSendError.uncertain
        default:
            throw MailSendError.rejected(http.statusCode)
        }
    }

    func attachmentData(messageID: String, attachmentID: String) async throws -> Data {
        do {
            let body: GmailThread.Part.Body = try await get(["messages", messageID, "attachments", attachmentID], [], method: .attachment, priority: .reading)
            if let data = body.data.flatMap(Data.init(base64URL:)) { return data }
            if body.data == nil, body.size == 0 { return Data() }
            throw MailAttachmentError.unavailable
        } catch GmailError.status(404) {
            throw MailAttachmentError.unavailable
        }
    }

    private func partData(_ part: GmailThread.Part, messageID: String) async throws -> Data? {
        if let inline = part.body?.data, !inline.isEmpty {
            return Data(base64URL: inline)
        }
        guard let id = part.body?.attachmentId else {
            return part.body?.data.flatMap(Data.init(base64URL:))
        }
        do {
            return try await attachmentData(messageID: messageID, attachmentID: id)
        } catch GmailError.status(401) {
            throw GmailError.status(401)
        } catch {
            try Task.checkCancellation()
            return nil
        }
    }

    private func get<T: Decodable>(_ path: [String], _ query: [URLQueryItem], method: GmailMethod,
                                   priority: GmailRequestPacer.Priority = .normal) async throws -> T {
        let (data, response) = try await perform(makeRequest(path, query), units: method.rawValue, priority: priority)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else { throw GmailError.status(http.statusCode) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func perform(_ request: URLRequest, units: Int, priority: GmailRequestPacer.Priority = .normal) async throws -> (Data, URLResponse) {
        var delay = 1
        while true {
            try await pacer.wait(units: units, priority: priority)
            let result = try await session.data(for: request)
            guard let http = result.1 as? HTTPURLResponse else { return result }
            guard Self.isRateLimited(http.statusCode, result.0) else { return result }
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Self.retryDelay)
            try await pacer.pause(seconds: max(Double(delay), retryAfter ?? 0))
            guard request.httpMethod == "GET" || request.url?.path == "/batch", delay < 4 else { throw GmailError.rateLimited }
            delay *= 2
        }
    }

    private static func isRateLimited(_ status: Int, _ data: Data) -> Bool {
        status == 429 || (status == 403 && (try? JSONDecoder().decode(Forbidden.self, from: data))?.rateLimited == true)
    }

    private static func retryDelay(_ value: String) -> TimeInterval? {
        if let seconds = TimeInterval(value), seconds.isFinite, seconds >= 0 {
            return min(seconds, 365 * 24 * 3600)
        }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return parser.date(from: value)?.timeIntervalSinceNow
    }

    private func makeRequest(_ path: [String], _ query: [URLQueryItem]) -> URLRequest {
        var url = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me")!
        for component in path {
            url.appendPathComponent(component)
        }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    struct MailboxProfile: Decodable {
        let historyId: String
        let emailAddress: String
    }

    func mailboxProfile() async throws -> MailboxProfile {
        try await get(["profile"], [.init(name: "fields", value: "emailAddress,historyId")], method: .profile)
    }
    private struct HistoryPage: Decodable {
        struct Record: Decodable {
            struct Message: Decodable {
                let id: String?
                let threadId: String?
                let labelIds: [String]?
            }
            struct Event: Decodable {
                let message: Message
                let labelIds: [String]?
            }
            let messages: [Message]?
            let messagesAdded: [Event]?
            let messagesDeleted: [Event]?
            let labelsAdded: [Event]?
            let labelsRemoved: [Event]?

            func changedThreads(in folder: MailFolder, known: Set<String>) -> Set<String> {
                // An unfiltered history is required to see threads leaving a folder.
                var ids = Set<String>()
                for event in messagesAdded ?? [] where event.message.labelIds.map(folder.includes) != false {
                    if let id = event.message.threadId { ids.insert(id) }
                }
                for event in labelsAdded ?? [] where event.labelIds.map(folder.includes) == true && folder != .archived {
                    if let id = event.message.threadId { ids.insert(id) }
                }
                // Restoring a sent message from Spam or Trash can make it visible again.
                if folder == .sent {
                    for event in labelsRemoved ?? [] where (event.labelIds ?? []).contains(where: { $0 == "SPAM" || $0 == "TRASH" }) {
                        if let id = event.message.threadId { ids.insert(id) }
                    }
                }
                if folder == .archived {
                    for event in labelsRemoved ?? [] where !MailFolder.archiveExclusions.isDisjoint(with: event.labelIds ?? []) {
                        if let id = event.message.threadId { ids.insert(id) }
                    }
                    // Removing the last inbox message can leave an archived conversation.
                    ids.formUnion((messagesDeleted ?? []).compactMap(\.message.threadId))
                }
                if messagesAdded == nil && messagesDeleted == nil && labelsAdded == nil && labelsRemoved == nil {
                    ids.formUnion((messages ?? []).compactMap(\.threadId))
                }
                for event in (messagesDeleted ?? []) + (labelsAdded ?? []) + (labelsRemoved ?? []) + (messagesAdded ?? []) {
                    if let id = event.message.threadId, known.contains(id) { ids.insert(id) }
                }
                return ids
            }
        }
        let history: [Record]?
        let nextPageToken: String?
        let historyId: String
    }

    private struct Profile: Decodable { let emailAddress: String }
    private struct RawMessage: Decodable { let raw: String }
    private struct LabelChange: Encodable {
        var addLabelIds: [String]? = nil
        var removeLabelIds: [String]? = nil
    }
    private struct Submission: Encodable {
        let threadId: String?
        let raw: String
    }

    private struct Forbidden: Decodable {
        struct Reason: Decodable { let reason: String? }
        struct APIError: Decodable {
            let errors: [Reason]?
            let details: [Reason]?
        }
        let error: APIError

        var rateLimited: Bool {
            ((error.errors ?? []) + (error.details ?? [])).contains {
                ["rateLimitExceeded", "userRateLimitExceeded", "RATE_LIMIT_EXCEEDED"].contains($0.reason)
            }
        }

        var missingScope: Bool {
            ((error.errors ?? []) + (error.details ?? [])).contains {
                $0.reason == "insufficientPermissions" || $0.reason == "ACCESS_TOKEN_SCOPE_INSUFFICIENT"
            }
        }
    }
}

private struct GmailPage: Decodable {
    let threads: [Item]?
    let nextPageToken: String?

    struct Item: Decodable {
        let id: String
        let snippet: String?
    }
}

struct GmailThread: Decodable {
    let id: String
    let snippet: String?
    let messages: [Message]?

    func conversation(in folder: MailFolder?, fallbackSnippet: String?) -> Conversation? {
        let messages = messages ?? []
        if folder == .archived && messages.contains(where: { MailFolder.inbox.includes($0.labelIds ?? []) }) { return nil }
        let matching = messages.filter { message in
            let labels = message.labelIds ?? []
            if let folder { return folder.includes(labels) }
            return !labels.contains("TRASH") && !labels.contains("SPAM") && !labels.contains("DRAFT")
        }
        let latestInInbox = folder == nil ? matching.last { MailFolder.inbox.includes($0.labelIds ?? []) } : nil
        guard let latest = latestInInbox ?? matching.last else { return nil }
        let showsRecipients = folder == .sent || (folder == nil && latest.labelIds?.contains("SENT") == true)
        let threadSnippet = matching.count == messages.count ? snippet ?? fallbackSnippet : nil
        return Conversation(
            id: id,
            subject: latest.payload?.header("Subject") ?? matching.first?.payload?.header("Subject") ?? "Sans objet",
            correspondent: showsRecipients ? latest.recipientLabel : MailSender(latest.payload?.header("From")).label,
            snippet: (latest.snippet ?? threadSnippet ?? "").mailSnippet,
            date: latest.date,
            unread: matching.contains { $0.labelIds?.contains("UNREAD") == true },
            messageIDs: messages.map(\.id),
            logoDomain: LogoDomain.fromHeader(latest.payload?.header(showsRecipients ? "To" : "From")),
            isInInbox: folder == nil ? latestInInbox != nil : nil,
            recipientContacts: matching.flatMap(\.recipientContacts)
        )
    }

    struct Message: Decodable {
        let id: String
        let labelIds: [String]?
        let snippet: String?
        let internalDate: String?
        let payload: Part?

        var date: Date? {
            guard let internalDate, let milliseconds = Double(internalDate) else { return nil }
            return Date(timeIntervalSince1970: milliseconds / 1000)
        }

        var recipientLabel: String {
            for field in ["To", "Cc", "Bcc"] {
                let addresses = MailAddress.fromHeader(payload?.header(field))
                if !addresses.isEmpty { return addresses.joined(separator: ", ") }
            }
            return "Destinataire inconnu"
        }

        var recipientContacts: [RecipientContact] {
            let labels = labelIds ?? []
            guard !labels.contains("TRASH"), !labels.contains("SPAM"), !labels.contains("DRAFT") else { return [] }
            let fields = labels.contains("SENT") ? ["To", "Cc"] : ["From"]
            return fields.flatMap { field in
                MailAddress.mailboxes(from: payload?.header(field)).map {
                    RecipientContact(address: $0.address, name: RecipientContact.displayName($0.name), date: date)
                }
            }
        }

        func letter(plainText: String?) -> Letter {
            let sentByMe = labelIds?.contains("SENT") == true
            let to = payload?.header("To")
            let envelope = MailEnvelope(subject: payload?.header("Subject"), messageID: payload?.header("Message-ID"),
                                        references: payload?.header("References"), previousReply: payload?.header("In-Reply-To"),
                                        sender: payload?.header("From"), replyTo: payload?.header("Reply-To"),
                                        to: to, cc: payload?.header("Cc"), sentByMe: sentByMe)
            return Letter(id: id, sender: payload?.header("From") ?? "Expéditeur inconnu",
                          date: date, text: plainText ?? snippet?.mailSnippet ?? "", previewOnly: plainText == nil,
                          sentTo: sentByMe ? recipientLabel : nil, envelope: envelope,
                          recipientLogoDomain: sentByMe ? LogoDomain.fromHeader(to) : nil)
        }
    }

    struct Part: Decodable {
        let mimeType: String?
        let filename: String?
        let headers: [Header]?
        let body: Body?
        let parts: [Part]?

        struct Header: Decodable {
            let name: String
            let value: String
        }

        struct Body: Decodable {
            let data: String?
            let attachmentId: String?
            let size: Int?

            var attachmentSource: MailAttachment.Source? {
                if let data, !data.isEmpty { return .inline(data) }
                if let attachmentId, !attachmentId.isEmpty { return .gmail(attachmentId) }
                if let data { return .inline(data) }
                return size == 0 ? .inline("") : nil
            }
        }

        func header(_ name: String) -> String? {
            headers?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
        }

        func bodyPart(_ expected: String) -> Part? {
            guard (filename ?? "").isEmpty, !isExplicitAttachment else { return nil }
            if mimeType?.hasPrefix("multipart/") == true {
                return parts?.lazy.compactMap { $0.bodyPart(expected) }.first
            }
            guard mimeType?.lowercased() == expected, body?.data != nil || body?.attachmentId != nil else {
                return nil
            }
            return self
        }

        func attachments(excludingInline inlineIDs: Set<String>) -> [MailAttachment] {
            var attachments: [MailAttachment] = []
            collectAttachments(excludingInline: inlineIDs, into: &attachments)
            return attachments
        }

        private func collectAttachments(excludingInline inlineIDs: Set<String>, into attachments: inout [MailAttachment]) {
            let filename = filename?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if isExplicitAttachment || !filename.isEmpty {
                if !isExplicitAttachment, let mimeType, MailImage.supports(mimeType),
                   let identifier = header("Content-ID"), inlineIDs.contains(MailHTML.contentID(identifier)) { return }
                if let source = body?.attachmentSource {
                    attachments.append(MailAttachment(id: attachments.count,
                                                      filename: filename.isEmpty ? unnamedAttachmentFilename : filename,
                                                      source: source))
                }
            } else if mimeType?.lowercased().hasPrefix("multipart/") == true {
                for part in parts ?? [] {
                    part.collectAttachments(excludingInline: inlineIDs, into: &attachments)
                }
            }
        }

        private var unnamedAttachmentFilename: String {
            guard let mimeType, let ext = UTType(mimeType: mimeType)?.preferredFilenameExtension else {
                return "Pièce jointe"
            }
            return "Pièce jointe.\(ext)"
        }

        private var isExplicitAttachment: Bool {
            header("Content-Disposition")?.split(separator: ";", maxSplits: 1).first?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "attachment"
        }

        var inlineImages: [(String, Part)] {
            if mimeType?.hasPrefix("multipart/") == true {
                return parts?.flatMap(\.inlineImages) ?? []
            }
            guard let mimeType, MailImage.supports(mimeType), let identifier = header("Content-ID") else { return [] }
            return [(MailHTML.contentID(identifier), self)]
        }

        func decodedText(_ data: Data) -> String? {
            // Some messages declare a legacy MIME charset even though their bytes are valid UTF-8.
            if let text = String(data: data, encoding: .utf8) {
                return text
            }

            let charset = header("Content-Type")?.split(separator: ";")
                .dropFirst()
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .first { $0.hasPrefix("charset=") }?
                .dropFirst("charset=".count)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            switch charset {
            case "iso-8859-1", "latin1":
                return String(data: data, encoding: .isoLatin1)
            case "windows-1252":
                return String(data: data, encoding: .windowsCP1252)
            default:
                return nil
            }
        }
    }
}

extension Data {
    init?(base64URL: String) {
        let standard = base64URL.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: standard + String(repeating: "=", count: (4 - standard.count % 4) % 4))
    }

    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

private extension String {
    var mailSnippet: String {
        let entities = ["&quot;": "\"", "&#39;": "'", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " "]
        let decoded = entities.reduce(self) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
        return decoded.replacingOccurrences(of: "&amp;", with: "&")
    }
}

extension URLSession {
    static let ephemeralMailSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 40
        return URLSession(configuration: configuration)
    }()
}
