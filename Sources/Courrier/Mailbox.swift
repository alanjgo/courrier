import Foundation
import Observation
import ServiceManagement

@MainActor
@Observable
private final class FolderContents {
    let folder: MailFolder
    var conversations: [Conversation]
    var nextPageToken: String?
    var historyID: String?
    var rebasePagination = false
    var needsLogoDomainRefresh = false
    var needsRecipientRefresh = false
    var paginationRequest: String? { rebasePagination ? "rebase" : nextPageToken }
    var nextPageTask: Task<Void, Never>?
    var nextPageError: String?
    var pendingActions: [(Conversation, ConversationAction)] = []
    var loading = false
    var error: String?

    init(_ folder: MailFolder, conversations: [Conversation] = []) {
        self.folder = folder
        self.conversations = conversations
    }

    func insertByDate(_ conversation: Conversation) {
        let position = conversations.firstIndex { Conversation.newestFirst(conversation, $0) }
        conversations.insert(conversation, at: position ?? conversations.endIndex)
    }
}

@MainActor
@Observable
private final class SearchResults {
    let query: MailSearch
    var conversations: [Conversation] = []
    var nextPageToken: String?
    var error: String?
    var task: Task<Void, Never>?

    init(_ query: MailSearch) {
        self.query = query
    }
}

@MainActor
@Observable
final class Mailbox {
    let demoOnly: Bool
    private let auth: any MailAuthorization
    private let cache: ConversationCache
    private let draftRoot: URL
    private let client: (String) -> GmailClient

    init(demoOnly: Bool = false, auth: (any MailAuthorization)? = nil, cache: ConversationCache = ConversationCache(),
         draftRoot: URL = DraftStore.defaultRoot,
         client: @escaping (String) -> GmailClient = { GmailClient(token: $0) }) {
        self.demoOnly = demoOnly
        self.auth = auth ?? GoogleAuth()
        self.cache = cache
        self.draftRoot = draftRoot
        self.drafts = DraftStore(account: "demo", root: draftRoot)
        self.client = client
    }

    private var inbox = FolderContents(.inbox, conversations: DemoMail.conversations)
    private var sent = FolderContents(.sent, conversations: DemoMail.sentConversations)
    private var archived = FolderContents(.archived, conversations: DemoMail.archivedConversations)
    private(set) var folder = MailFolder.inbox
    private var contents: FolderContents {
        switch folder {
        case .inbox: inbox
        case .sent: sent
        case .archived: archived
        }
    }

    private var searchResults: SearchResults?
    var searchQuery: String? { searchResults?.query.text }
    var searchError: String? { searchResults?.error }
    var searching: Bool { searchResults?.task != nil }
    var hasMoreSearchResults: Bool { searchResults?.nextPageToken != nil }
    var conversations: [Conversation] { searchResults?.conversations ?? contents.conversations }
    var nextPageError: String? { contents.nextPageError }
    var loading: Bool { contents.loading }
    var connected = false
    var canSend = false
    private(set) var canModify = false
    private(set) var drafts: DraftStore {
        willSet { drafts.flushAll() }
    }
    private var accountEmail: String?
    var replyAccount: String? { connected ? accountEmail : "alex@example.test" }
    private var recipientDirectory = DemoMail.recipientDirectory
    private var userProfile: GoogleUserProfile?
    private var userProfileTask: Task<Void, Never>?
    var accountName: String? { userProfile?.displayName ?? accountEmail }
    var profilePhotoURL: URL? { userProfile?.photoURL }
    var restoring = true
    var connecting = false
    private(set) var modifying = false
    private var accountNotice: String?
    var notice: String? { accountNotice ?? contents.error }
    var sessionNotice: String?
    private(set) var backgroundMailStatus: SMAppService.Status = .notRegistered
    private(set) var backgroundMailNotice: String?

    func updateBackgroundMailStatus() {
        guard !demoOnly, auth is GoogleAuth else { return }
        backgroundMailStatus = BackgroundMailService.status
    }

    func toggleBackgroundMail() {
        guard !demoOnly, let auth = auth as? GoogleAuth else { return }
        backgroundMailNotice = nil
        defer { updateBackgroundMailStatus() }
        do {
            if backgroundMailStatus == .enabled || backgroundMailStatus == .requiresApproval {
                try BackgroundMailService.disable()
            } else {
                try BackgroundMailService.enable(using: auth)
            }
        } catch {
            backgroundMailNotice = error.localizedDescription
        }
    }

    var hasMoreConversations: Bool { contents.paginationRequest != nil }
    var loadingMore: Bool { contents.nextPageTask != nil }

    var nextPageRequest: String? {
        guard connected, !restoring, !connecting, !loading, !modifying, nextPageError == nil else { return nil }
        return contents.paginationRequest
    }

    var canChangeConversation: Bool {
        (!connected || canModify) && !restoring && !connecting && !loading && !modifying && !loadingMore
    }

    var canArchive: Bool {
        folder == .inbox && canChangeConversation
    }

    func offersArchiving(_ conversation: Conversation) -> Bool {
        searchResults == nil ? folder == .inbox : conversation.isInInbox == true
    }

    func search(_ input: String) {
        guard let query = MailSearch(input) else {
            endSearch()
            return
        }
        guard query.text != searchQuery, !restoring, !connecting else { return }
        endSearch()
        let results = SearchResults(query)
        searchResults = results
        if connected {
            loadSearchPage(results, delay: .milliseconds(400))
        } else {
            var seen = Set<String>()
            let inboxIDs = Set(inbox.conversations.map(\.id))
            results.conversations = (inbox.conversations + sent.conversations + archived.conversations)
                .filter { seen.insert($0.id).inserted && DemoMail.matches(query, conversationID: $0.id) }
                .map { conversation in
                    var row = conversation
                    row.isInInbox = inboxIDs.contains(row.id)
                    return row
                }
                .sorted(by: Conversation.newestFirst)
        }
    }

    func endSearch() {
        searchResults?.task?.cancel()
        searchResults = nil
    }

    func loadMoreSearchResults() {
        guard let results = searchResults, results.task == nil, !connecting,
              results.nextPageToken != nil || results.error != nil else { return }
        loadSearchPage(results)
    }

    private func loadSearchPage(_ results: SearchResults, delay: Duration? = nil) {
        results.error = nil
        results.task = Task {
            defer { results.task = nil }
            do {
                if let delay { try await Task.sleep(for: delay) }
                let known = Set(results.conversations.map(\.id))
                let page = try await gmail {
                    try await $0.search(results.query, pageToken: results.nextPageToken, excluding: known)
                }
                try Task.checkCancellation()
                results.conversations.append(contentsOf: page.conversations)
                results.conversations.sort(by: Conversation.newestFirst)
                results.nextPageToken = page.nextPageToken
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { results.error = error.localizedDescription }
            }
        }
    }

    func start() async {
        guard restoring else { return }
        defer { restoring = false }
        guard !demoOnly else { return }
        do {
            guard try await auth.restore() else { return }
            connected = true
            canSend = auth.canSend
            canModify = auth.canModify
            try await openAccount()
        } catch {
            accountNotice = error.localizedDescription
        }
    }

    func connect(using file: URL? = nil) async {
        guard !demoOnly, !connecting, !restoring, !loading, !modifying else { return }
        connecting = true
        accountNotice = nil
        defer { connecting = false }
        do {
            let credentials = try file.map(GoogleCredentials.read(from:))
            let storageError = try await auth.connect(credentials: credentials)
            sessionNotice = storageError.map { "Temporary session. You’ll need to sign in again next time you open Courrier. \($0)" }
            // The OAuth chooser can switch accounts even when reusing the same client.
            connected = true
            canSend = auth.canSend
            canModify = auth.canModify
            try await openAccount()
            if notice == nil {
                if !canSend && !canModify {
                    accountNotice = "Google granted read-only access."
                } else if !canModify {
                    accountNotice = "Allow changes to archive conversations and mark them as read or unread."
                }
            }
        } catch is CancellationError {
            return
        } catch {
            accountNotice = error.localizedDescription
        }
    }

    func disconnect() -> Bool {
        guard connected, !restoring, !connecting, !loading, !modifying else { return false }
        do {
            if auth is GoogleAuth {
                try BackgroundMailService.disable()
            }
            try auth.disconnect()
        } catch {
            accountNotice = error.localizedDescription
            updateBackgroundMailStatus()
            return false
        }

        connected = false
        canSend = false
        canModify = false
        endSearch()
        userProfileTask?.cancel()
        userProfileTask = nil
        userProfile = nil
        drafts = DraftStore(account: "demo", root: draftRoot)
        accountEmail = nil
        recipientDirectory = DemoMail.recipientDirectory
        resetFolders(showingDemo: true)
        accountNotice = nil
        sessionNotice = nil
        backgroundMailNotice = nil
        updateBackgroundMailStatus()
        return true
    }

    private func openAccount() async throws {
        endSearch()
        userProfileTask?.cancel()
        userProfile = nil
        accountEmail = auth.accountEmail
        recipientDirectory = RecipientDirectory()
        resetFolders()
        let accountInbox = inbox
        var initialCursor: String?
        if auth.cacheKey == nil {
            // A new OAuth grant can represent a different user, even for the same client.
            let profile = try await gmail { try await $0.mailboxProfile() }
            guard inbox === accountInbox else { throw CancellationError() }
            accountEmail = profile.emailAddress
            do { try await auth.remember(email: profile.emailAddress) }
            catch {
                if inbox === accountInbox { sessionNotice = error.localizedDescription }
            }
            initialCursor = profile.historyId
        }
        guard inbox === accountInbox else { throw CancellationError() }
        if let key = auth.cacheKey {
            // A renewed sending permission may belong to the same account and open editor.
            if drafts.account != key { drafts = DraftStore(account: key, root: draftRoot) }
            recipientDirectory.record(cache.readRecipients(account: key))
            for list in [inbox, sent, archived] {
                guard let saved = cache.read(account: key, folder: list.folder) else { continue }
                list.conversations = saved.conversations
                list.historyID = saved.historyID
                list.nextPageToken = saved.nextPageToken
                list.rebasePagination = saved.rebasePagination
                list.needsLogoDomainRefresh = saved.logoDomainsResolved != true
                list.needsRecipientRefresh = saved.conversations.contains { $0.recipientContacts == nil }
                recipientDirectory.record(saved.conversations.flatMap { $0.recipientContacts ?? [] })
            }
        }
        if let auth = auth as? GoogleAuth {
            do {
                try BackgroundMailService.migrateLoginItem(using: auth)
                updateBackgroundMailStatus()
                if backgroundMailStatus == .enabled || backgroundMailStatus == .requiresApproval {
                    try BackgroundMailService.updateAccess(using: auth)
                }
            } catch {
                backgroundMailNotice = error.localizedDescription
            }
        }
        restoring = false
        await load(contents, initialCursor: initialCursor)
        guard inbox === accountInbox else { return }
        userProfileTask = Task { [weak self, auth] in
            let profile = await auth.userProfile()
            guard !Task.isCancelled, let self else { return }
            self.userProfile = profile
            // Older sessions may have a cache key but no saved address.
            guard self.accountEmail == nil,
                  let key = auth.cacheKey,
                  let mailboxProfile = try? await self.gmail({ try await $0.mailboxProfile() }),
                  !Task.isCancelled,
                  ConversationCache.accountKey(email: mailboxProfile.emailAddress) == key else { return }
            self.accountEmail = mailboxProfile.emailAddress
            try? await auth.remember(email: mailboxProfile.emailAddress)
        }
    }

    private func persist(_ list: FolderContents) {
        guard let account = auth.cacheKey, let cursor = list.historyID,
              [inbox, sent, archived].contains(where: { $0 === list }) else { return }
        recordRecipients(list.conversations.flatMap { $0.recipientContacts ?? [] }, account: account)
        do {
            try cache.save(list.conversations, account: account, folder: list.folder, historyID: cursor,
                           nextPageToken: list.nextPageToken, rebasePagination: list.rebasePagination,
                           logoDomainsResolved: !list.needsLogoDomainRefresh)
        } catch {
            sessionNotice = "Local cache unavailable. " + error.localizedDescription
        }
    }

    func select(_ folder: MailFolder) {
        guard self.folder != folder else { return }
        self.folder = folder
        let list = contents
        guard connected, !restoring, auth.cacheKey != nil else { return }
        Task { await load(list) }
    }

    func refresh() async {
        guard connected, !connecting, !modifying else { return }
        accountNotice = nil
        if auth.cacheKey == nil {
            do { try await openAccount() }
            catch is CancellationError { return }
            catch { if connected { accountNotice = error.localizedDescription } }
        } else {
            await load(contents)
        }
    }

    private func load(_ list: FolderContents, initialCursor: String? = nil) async {
        guard connected, !list.loading, [inbox, sent, archived].contains(where: { $0 === list }) else { return }
        list.loading = true
        list.nextPageTask?.cancel()
        list.nextPageTask = nil
        list.error = nil
        let previous = list.conversations
        // History cannot fill in metadata for cached threads that have stayed unchanged.
        let refreshMetadata = list.needsLogoDomainRefresh || list.needsRecipientRefresh
        let cursor = refreshMetadata ? nil : list.historyID
        defer {
            list.loading = false
            list.pendingActions.removeAll()
        }
        do {
            let (page, historyID) = try await gmail {
                try await $0.synchronize(list.folder, since: cursor, cached: previous,
                                         nextPageToken: list.nextPageToken, initialCursor: initialCursor, onUpdate: publish(to: list))
            }
            try Task.checkCancellation()
            list.conversations = page.conversations.sorted(by: Conversation.newestFirst)
            for (conversation, action) in list.pendingActions {
                updateRow(conversation, for: action, in: list)
            }
            list.historyID = historyID
            list.nextPageToken = page.nextPageToken
            if refreshMetadata {
                list.needsLogoDomainRefresh = false
                list.needsRecipientRefresh = false
                list.rebasePagination = false
            }
            if cursor != nil && list.nextPageToken != nil && previous.map(\.id) != list.conversations.map(\.id) {
                list.rebasePagination = true
            }
            list.nextPageError = nil
            persist(list)
            // Filtering or a deletion can leave fewer than 50 summaries in the first page.
            var visited = Set<String>()
            while list.conversations.count < ConversationCache.pageSize, let token = list.paginationRequest {
                guard visited.insert(token).inserted else {
                    throw URLError(.badServerResponse)
                }
                try await appendPage(to: list)
            }
        } catch is CancellationError {
            return
        } catch {
            list.error = error.localizedDescription
        }
    }

    func loadMore(pageToken: String) {
        guard pageToken == nextPageRequest, !loadingMore else { return }
        let list = contents
        list.nextPageTask = Task {
            defer {
                if !Task.isCancelled { list.nextPageTask = nil }
            }
            do {
                try await appendPage(to: list)
            } catch {
                if !Task.isCancelled { list.nextPageError = error.localizedDescription }
            }
        }
    }

    private func appendPage(to list: FolderContents) async throws {
        guard [inbox, sent, archived].contains(where: { $0 === list }) else { throw CancellationError() }
        let known = Set(list.conversations.map(\.id))
        let page = try await gmail {
            try await $0.moreConversations(in: list.folder, pageToken: list.rebasePagination ? nil : list.nextPageToken,
                                           excluding: known, onUpdate: publish(to: list))
        }
        try Task.checkCancellation()
        list.rebasePagination = false
        list.nextPageToken = page.nextPageToken
        persist(list)
    }

    func retryLoadingMore() {
        contents.nextPageError = nil
    }

    private func resetFolders(showingDemo: Bool = false) {
        inbox.nextPageTask?.cancel()
        sent.nextPageTask?.cancel()
        archived.nextPageTask?.cancel()
        inbox = FolderContents(.inbox, conversations: showingDemo ? DemoMail.conversations : [])
        sent = FolderContents(.sent, conversations: showingDemo ? DemoMail.sentConversations : [])
        archived = FolderContents(.archived, conversations: showingDemo ? DemoMail.archivedConversations : [])
    }

    private func publish(to list: FolderContents) -> ConversationUpdate {
        { [self] id, row in
            guard !Task.isCancelled else { return }
            if let index = list.conversations.firstIndex(where: { $0.id == id }) {
                list.conversations.remove(at: index)
            }
            if let row { list.insertByDate(row) }
            for (conversation, action) in list.pendingActions where conversation.id == id {
                updateRow(conversation, for: action, in: list)
            }
        }
    }

    func markReadAfterOpening(_ id: String) {
        modify(id, action: .markRead)
    }

    func modify(_ id: String, action: ConversationAction) {
        guard canChangeConversation, let conversation = conversations.first(where: { $0.id == id }),
              action != .archive || offersArchiving(conversation) else { return }
        if action == .markRead && !conversation.unread { return }
        if !connected {
            apply(action, to: conversation)
            return
        }
        modifying = true
        accountNotice = nil
        Task {
            defer { modifying = false }
            do {
                try await gmail { try await $0.modify(id, action: action) }
                apply(action, to: conversation)
            } catch GmailError.modificationPermission {
                canModify = false
                accountNotice = GmailError.modificationPermission.localizedDescription
            } catch is CancellationError {
                return
            } catch {
                accountNotice = error.localizedDescription
            }
        }
    }

    private func apply(_ action: ConversationAction, to conversation: Conversation) {
        let affected = action == .archive ? [inbox, archived] : [inbox, sent, archived]
        let folderRow = inbox.conversations.first { $0.id == conversation.id } ?? conversation
        for folder in affected {
            if folder.loading { folder.pendingActions.append((folderRow, action)) }
            updateRow(folderRow, for: action, in: folder)
            if !folder.loading { persist(folder) }
        }
        if let results = searchResults, let index = results.conversations.firstIndex(where: { $0.id == conversation.id }) {
            switch action {
            case .archive: results.conversations[index].isInInbox = false
            case .markRead, .markUnread: results.conversations[index].unread = action == .markUnread
            }
        }
    }

    private func updateRow(_ conversation: Conversation, for action: ConversationAction, in list: FolderContents) {
        let index = list.conversations.firstIndex { $0.id == conversation.id }
        switch action {
        case .archive:
            if let index { list.conversations.remove(at: index) }
            if list.folder == .archived {
                var row = conversation
                row.isInInbox = nil
                list.insertByDate(row)
            }
            list.rebasePagination = list.rebasePagination || list.nextPageToken != nil
        case .markRead, .markUnread:
            guard let index else { return }
            list.conversations[index].unread = action == .markUnread
        }
    }

    func letters(in id: String) async throws -> [Letter] {
        if !connected { return DemoMail.letters[id] ?? [] }
        return try await gmail { try await $0.letters(in: id) }
    }

    func attachmentData(_ attachment: MailAttachment, messageID: String) async throws -> Data {
        switch attachment.source {
        case .inline(let encoded):
            guard let data = Data(base64URL: encoded) else { throw MailAttachmentError.unavailable }
            return data
        case .gmail(let id):
            guard connected else { throw MailAttachmentError.unavailable }
            return try await gmail { try await $0.attachmentData(messageID: messageID, attachmentID: id) }
        }
    }

    func send(_ composition: MailComposition, recipients: String, cc: String = "", bcc: String = "",
              subject: String? = nil, note: String,
              attachments: [OutgoingAttachment] = []) async throws -> SentMail {
        guard connected, canSend, !connecting else { throw MailSendError.permission }
        let account = auth.cacheKey
        let store = drafts
        do {
            let sent = try await gmail {
                try await $0.send(composition, recipients: recipients, cc: cc, bcc: bcc, subject: subject,
                                  note: note, attachments: attachments)
            }
            store.remove(composition.id)
            if let account, account == auth.cacheKey, let addresses = try? MailAddress.recipients(recipients) {
                let date = Date()
                recordRecipients(addresses.map { RecipientContact(address: $0, name: nil, date: date) }, account: account)
            }
            return sent
        } catch MailSendError.permission {
            if account == auth.cacheKey { canSend = false }
            throw MailSendError.permission
        }
    }

    func prepareRecipientSuggestions() async {
        guard connected, !restoring, !connecting, auth.cacheKey != nil,
              sent.historyID == nil || sent.needsRecipientRefresh else { return }
        await load(sent)
    }

    func recipientSuggestions(for input: RecipientInput) -> [RecipientContact] {
        guard !connecting, !restoring else { return [] }
        return recipientDirectory.suggestions(for: input, excluding: accountEmail)
    }

    private func recordRecipients(_ contacts: [RecipientContact], account: String) {
        var updated = recipientDirectory
        updated.record(contacts)
        guard updated.contacts != recipientDirectory.contacts else { return }
        recipientDirectory = updated
        do {
            try cache.saveRecipients(updated.contacts, account: account)
        } catch {
            sessionNotice = "Local address book unavailable. " + error.localizedDescription
        }
    }

    private func gmail<T>(_ operation: (GmailClient) async throws -> T) async throws -> T {
        let key = auth.cacheKey
        do {
            return try await operation(client(auth.token(forceRefresh: false)))
        } catch GmailError.status(401) {
            guard key == auth.cacheKey else { throw CancellationError() }
            return try await operation(client(auth.token(forceRefresh: true)))
        }
    }
}

enum DemoMail {
    static var recipientDirectory: RecipientDirectory {
        var directory = RecipientDirectory()
        directory.record(letters.values.flatMap { $0 }.compactMap { letter in
            guard letter.sentTo == nil, let address = letter.envelope?.replyAddresses.first else { return nil }
            return RecipientContact(address: address, name: letter.sender, date: letter.date)
        })
        return directory
    }

    static func matches(_ search: MailSearch, conversationID: String) -> Bool {
        (letters[conversationID] ?? []).contains { letter in
            let recipient = letter.sentTo.map { "Camille Moreau <\($0)>" } ?? "Alex Martin <alex@example.test>"
            return search.matches([letter.sender, recipient, letter.envelope?.subject ?? "", letter.text]
                                  + (letter.envelope?.replyAddresses ?? []))
        }
    }

    private struct Sample {
        let id: String
        let subject: String
        let sender: String
        let age: TimeInterval
        let unread: Bool
        let body: String

        var date: Date { anchor.addingTimeInterval(-age) }
        var conversation: Conversation {
            Conversation(id: id, subject: subject, correspondent: sender,
                         snippet: body.components(separatedBy: "\n").first ?? "", date: date, unread: unread)
        }
    }

    private static let anchor = Date()
    private static let samples = [
        Sample(id: "demo-1", subject: "Dinner on Saturday", sender: "Camille Moreau", age: 3_600, unread: true,
               body: "We have a table for four by the window on Saturday at 7:30 PM.\n\nIt’s under my name. If you get there early, I’ll be at the bookstore on the corner.\n\nSee you Saturday,\nCamille"),
        Sample(id: "demo-2", subject: "Photos from the coast", sender: "Nora Benali", age: 19_200, unread: true,
               body: "I found the photos from our walk. You can see the lighthouse through the mist in the last one. I’ll show it to you on Sunday."),
        Sample(id: "demo-3", subject: "December screenings", sender: "Neighborhood Cinema", age: 92_400, unread: false,
               body: "Sunday morning screenings return in December. You can pick up the full schedule at the box office starting Thursday."),
        Sample(id: "demo-4", subject: "Bread recipe", sender: "Julien Robert", age: 182_000, unread: false,
               body: "I leave the dough in the fridge overnight. If you want to try it, start with 500 g of flour and add the water a little at a time."),
        Sample(id: "demo-5", subject: "Open studio", sender: "Lou Bernard", age: 278_000, unread: false,
               body: "The studio will be open on Friday from noon to two. Drop by anytime. The courtyard entrance is the easiest to find.")
    ]

    private static let archivedSample = Sample(id: "demo-6", subject: "Your book is here", sender: "Passage Books",
                                               age: 432_000, unread: false, body: "The book you reserved is ready for pickup at the bookstore.")
    static let conversations = samples.map(\.conversation)
    static let archivedConversations = [archivedSample.conversation]

    private static let reservationRequest = Letter(
        id: "demo-earlier", sender: "Alex Martin", date: samples[0].date.addingTimeInterval(-3_600),
        text: "Hi Camille, did you manage to get a table for Saturday?", previewOnly: false,
        sentTo: "camille@example.test",
        envelope: MailEnvelope(subject: samples[0].subject, messageID: "<reservation@example.test>",
                               references: nil, previousReply: nil, sender: "alex@example.test",
                               replyTo: nil, to: "camille@example.test", sentByMe: true)
    )

    static let sentConversations = [
        Conversation(id: samples[0].id, subject: samples[0].subject,
                     correspondent: reservationRequest.sentTo ?? "", snippet: reservationRequest.text,
                     date: reservationRequest.date, unread: false)
    ]

    static let letters: [String: [Letter]] = Dictionary(uniqueKeysWithValues: (samples + [archivedSample]).map { sample in
        var latest = Letter(id: sample.id, sender: sample.sender, date: sample.date, text: sample.body, previewOnly: false)
        let firstName = sample.sender.components(separatedBy: " ")[0].folding(
            options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
        latest.envelope = MailEnvelope(subject: sample.subject, messageID: "<\(sample.id)@example.test>",
                                       references: nil, previousReply: nil, sender: "\(firstName)@example.test",
                                       replyTo: nil, to: "alex@example.test",
                                       cc: sample.id == "demo-2" ? "Camille Moreau <camille@example.test>" : nil,
                                       sentByMe: false)
        if sample.id == "demo-4" {
            let recipe = "Bread recipe\n\nMix 500 g of flour, 350 ml of water, 10 g of salt, and 2 g of dry yeast.\nRefrigerate the dough overnight.\nShape the loaf and bake for about 40 minutes at 230 °C.\n"
            latest.attachments = [MailAttachment(id: 0, filename: "Bread recipe.txt",
                                                 source: .inline(Data(recipe.utf8).base64URL))]
        }
        return (sample.id, sample.id == "demo-1" ? [reservationRequest, latest] : [latest])
    })
}
