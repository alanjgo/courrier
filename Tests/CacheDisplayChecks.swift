@testable import Courrier
import AppKit
import SwiftUI
import Vision

@MainActor
private final class CachedAuthorization: MailAuthorization {
    var cacheKey: String?
    var accountEmail: String?
    let canSend = true
    let canModify = true
    var tokenRequested = false
    var offline: Bool
    private var hasSession = true
    private(set) var accessAttempts = 0

    init(cached: Bool) {
        accountEmail = cached ? "courrier@example.test" : nil
        cacheKey = accountEmail.map(ConversationCache.accountKey)
        offline = cached
    }

    func restore() async throws -> Bool { accessAttempts += 1; return hasSession }
    func connect(credentials: GoogleCredentials?) async throws -> String? {
        accessAttempts += 1
        hasSession = true
        return nil
    }
    func disconnect() throws {
        hasSession = false
        accountEmail = nil
        cacheKey = nil
    }
    func remember(email: String) async throws {
        accountEmail = email
        cacheKey = ConversationCache.accountKey(email: email)
    }
    func token(forceRefresh: Bool) async throws -> String {
        tokenRequested = true
        while offline { try await Task.sleep(for: .milliseconds(5)) }
        return "bulk-test"
    }
}

extension PrototypeChecks {
    private static func fixtureSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GmailFixture.self]
        return URLSession(configuration: config)
    }

    @MainActor
    static func verifyLocalDemo() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let auth = CachedAuthorization(cached: true)
        let mailbox = Mailbox(demoOnly: true, auth: auth, cache: ConversationCache(directory: directory),
                              draftRoot: directory)
        await mailbox.start()
        await mailbox.connect()
        try check(!mailbox.connected && !mailbox.restoring && auth.accessAttempts == 0,
                  "La démo ignore la session existante et interdit la connexion")
        try check(mailbox.conversations.map(\.id) == DemoMail.conversations.map(\.id),
                  "La démo présente uniquement les messages fictifs")
        try check(MailComposition.feedbackRecipient == nil, "Aucun destinataire prédéfini")
    }

    @MainActor
    static func verifyDrafts() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appending(path: "Drafts")
        let auth = CachedAuthorization(cached: true)
        auth.offline = false
        let session = fixtureSession()
        defer { session.invalidateAndCancel() }
        let pacer = GmailRequestPacer(directory: directory)
        let mailbox = Mailbox(auth: auth, cache: ConversationCache(directory: directory), draftRoot: root) { _ in
            GmailClient(token: "test-token", session: session, pacer: pacer)
        }
        await mailbox.start()
        let store = mailbox.drafts
        func reload() -> DraftStore { DraftStore(account: store.account, root: root) }
        let message = MailComposition()
        var fields = DraftFields.initial(message)
        fields.note = "  \n"
        store.update(message, fields: fields)
        try check(store.items.isEmpty, "Un message vide ne crée pas de brouillon")
        fields.recipients = "nouveau@example.test"
        store.update(message, fields: fields)
        try check(store.items.count == 1, "Un destinataire suffit")
        fields.subject = "Rendez-vous à Paris"
        fields.note = "Bonjour,\nÀ bientôt !"
        fields.attachments = [OutgoingAttachment(filename: "image.bin", data: Data([0, 10, 255]))]
        store.update(message, fields: fields)
        store.flushAll()
        let restored = reload()
        try check(restored.items.count == 1 && restored.items.first?.id == message.id
                  && restored.items.first?.fields == fields, "Dernière frappe et fichier restaurés sans doublon")
        try check(DraftStore(account: "demo", root: root).items.isEmpty, "Brouillons séparés par compte")
        guard let letter = DemoMail.letters["demo-1"]?.last else { throw CheckFailure("Message de démo absent") }
        for action in [MailAction.reply, .forward] {
            guard let reply = MailComposition(action: action, threadID: "demo-1", letter: letter) else {
                throw CheckFailure("Enveloppe de démo absente")
            }
            var response = DraftFields.initial(reply)
            store.update(reply, fields: response)
            try check(store.items.count == 1, "Les champs préremplis ne créent pas de brouillon")
            if action == .reply {
                response.cc = "lou@example.test"
                response.bcc = "prive@example.test"
                store.update(reply, fields: response)
                store.flush(reply.id)
                try check(reload().items.first { $0.id == reply.id }?.fields == response,
                          "Les copies seules créent un brouillon et gardent leur visibilité à la reprise")
            }
            response.note = "À samedi"
            store.update(reply, fields: response)
            store.flush(reply.id)
            let saved = reload().items.first { $0.id == reply.id }
            let thread = saved?.composition.thread
            try check(thread?.action == action && thread?.id == "demo-1" && thread?.letter.id == letter.id
                      && thread?.letter.text == letter.text && saved?.fields == response, "Contexte du fil restauré")
            store.update(reply, fields: .initial(reply))
            try check(reload().items.count == 1, "Effacer le contenu supprime le brouillon")
        }
        fields.attachments = []
        store.update(message, fields: fields)
        for _ in 0..<40 {
            if reload().items.first?.fields == fields { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try check(reload().items.first?.fields == fields, "Enregistrement automatique pendant la rédaction")
        do {
            _ = try await mailbox.send(message, recipients: "adresse invalide", note: fields.note)
            throw CheckFailure("Le destinataire aurait dû être refusé")
        } catch MailSendError.recipients {}
        try check(reload().items.count == 1, "Un échec d’envoi conserve le brouillon")
        _ = try await mailbox.send(message, recipients: fields.recipients, subject: fields.subject, note: fields.note)
        try check(store.items.isEmpty && reload().items.isEmpty, "L’envoi retire le dernier brouillon")
        store.update(message, fields: fields)
        store.remove(message.id)
        store.flushAll()
        try check(reload().items.isEmpty, "Une sauvegarde en attente ne recrée pas un brouillon supprimé")
        _ = GmailFixture.takeCalls()
    }

    @MainActor
    static func verifyAccountDisconnection() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let auth = CachedAuthorization(cached: true)
        auth.offline = false
        let session = fixtureSession()
        defer { session.invalidateAndCancel() }
        let cache = ConversationCache(directory: directory)
        let pacer = GmailRequestPacer(directory: directory)
        let mailbox = Mailbox(auth: auth, cache: cache) {
            GmailClient(token: $0, session: session, pacer: pacer)
        }
        await mailbox.start()
        try check(mailbox.connected && mailbox.accountName != nil && mailbox.conversations.count == 50,
                  "La boîte du compte est chargée avant la déconnexion")
        mailbox.search("courrier")
        try check(mailbox.disconnect() && !mailbox.connected && !mailbox.canSend && !mailbox.canModify,
                  "La déconnexion retire les autorisations du compte")
        try check(mailbox.accountName == nil && mailbox.searchQuery == nil &&
                  mailbox.conversations.map(\.id) == DemoMail.conversations.map(\.id),
                  "La déconnexion efface la recherche et retire les messages du compte")

        try await verifyWelcomeScreen(mailbox)

        let restarted = Mailbox(auth: auth, cache: cache)
        await restarted.start()
        try check(!restarted.connected && restarted.conversations.map(\.id) == DemoMail.conversations.map(\.id),
                  "La session déconnectée n’est pas restaurée au lancement suivant")
        try await verifyWelcomeScreen(restarted)
        await mailbox.connect()
        try check(mailbox.connected && mailbox.conversations.count == 50,
                  "Une nouvelle connexion réaffiche la boîte du compte")
        _ = GmailFixture.takeCalls()
    }

    @MainActor
    static func verifyLogoDomainMigration() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let auth = CachedAuthorization(cached: true)
        auth.offline = false
        let account = ConversationCache.accountKey(email: "courrier@example.test")
        let folder = directory.appending(path: account)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let oldCache = #"""
        {"conversations":[{"id":"bulk-1","subject":"ALPHA MAIL 01","correspondent":"Camille Moreau",
          "snippet":"Extrait","unread":false,"messageIDs":["m1"]}],"historyID":"1000","rebasePagination":false}
        """#
        try Data(oldCache.utf8).write(to: folder.appending(path: "inbox.json"))

        let cache = ConversationCache(directory: directory)
        let session = fixtureSession()
        defer { session.invalidateAndCancel() }
        let pacer = GmailRequestPacer(directory: directory)
        let mailbox = Mailbox(auth: auth, cache: cache) {
            GmailClient(token: $0, session: session, pacer: pacer)
        }
        let legacy = cache.read(account: account, folder: .inbox)
        try check(legacy?.conversations.count == 1 && legacy?.logoDomainsResolved == nil,
                  "L’ancien cache reste lisible")
        _ = GmailFixture.takeCalls()
        await mailbox.start()
        let saved = cache.read(account: account, folder: .inbox)
        try check(mailbox.conversations.first?.logoDomain == "stripe.com" && saved?.logoDomainsResolved == true &&
                  saved?.conversations.first?.logoDomain == "stripe.com" && GmailFixture.takeCalls().first == "profile",
                  "Le premier chargement complète et conserve le domaine des fils inchangés")
        try check(saved?.conversations.first?.recipientContacts?.first?.address == "notification@stripe.com" &&
                  cache.readRecipients(account: account).contains { $0.address == "notification@stripe.com" },
                  "Le cache d’une ancienne version alimente le carnet après la synchronisation")
        await mailbox.refresh()
        try check(GmailFixture.takeCalls() == ["history"], "L’actualisation revient à la synchronisation incrémentale")
    }

    @MainActor
    static func verifyCachedDisplay() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ConversationCache(directory: directory)
        let account = ConversationCache.accountKey(email: "courrier@example.test")
        let session = fixtureSession()
        defer { session.invalidateAndCancel() }
        let pacer = GmailRequestPacer(directory: directory)
        let cold = Mailbox(auth: CachedAuthorization(cached: false), cache: cache) {
            GmailClient(token: $0, session: session, pacer: pacer)
        }
        await cold.start()
        let rows = cold.conversations
        try check(rows.count == 50 && cold.notice == nil && cache.read(account: account, folder: .inbox)?.historyID == "1000",
                  "Remplissage à froid depuis Gmail simulé et sauvegarde du curseur")
        try check(try quotaCharges(directory) == [1, 10, 400, 400, 400, 400, 400], "2 011 unités en cinq lots de dix")
        _ = GmailFixture.takeCalls()
        try check(cache.read(account: account, folder: .sent) == nil &&
                  cache.read(account: "another-account", folder: .inbox) == nil, "Isolation du cache")
        let extra = Courrier.Conversation(id: "extra", subject: "", correspondent: "", snippet: "", date: nil, unread: false)
        try cache.save(rows + [extra], account: account, folder: .sent, historyID: "1000", nextPageToken: nil, rebasePagination: false)
        let clipped = cache.read(account: account, folder: .sent)
        try check(clipped?.rebasePagination == true && clipped?.conversations.count == 50, "Pagination après troncature")

        var times: [Double] = []
        for _ in 0..<20 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            process.arguments = ["--cached-display", directory.path]
            let pipe = Pipe()
            process.standardOutput = pipe
            let start = ProcessInfo.processInfo.systemUptime
            try process.run()
            process.waitUntilExit()
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            guard process.terminationStatus == 0,
                  let timestamp = Double(output.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw CheckFailure("Échec du lancement de mesure: " + output)
            }
            times.append((timestamp - start) * 1000)
        }
        times.sort()
        print(String(format: "50 lignes SwiftUI depuis le disque, 20 processus neufs : médiane %.1f ms, p95 %.1f ms, maximum %.1f ms.",
                     (times[9] + times[10]) / 2, times[18], times[19]))
        try check(times[18] < 1000, "p95 d’affichage des 50 lignes inférieur à une seconde")
        let charges = try quotaCharges(directory)
        try check(charges.count == 27 && charges.suffix(20).allSatisfy { $0 == 2 }, "Deux unités par resynchronisation du cache")

        let limited = GmailClient(token: "retry-test", session: session, pacer: pacer)
        let start = ContinuousClock.now
        let result = try await limited.conversations(in: .inbox)
        let retryCharges = Array(try quotaCharges(directory).dropFirst(charges.count))
        try check(result.conversations.count == 50 && retryCharges == [10, 400, 40, 400, 400, 400, 400] &&
                  start.duration(to: .now) >= .seconds(1), "Retry-After interne, seule la lecture limitée est refacturée")
        _ = GmailFixture.takeCalls()
        let reserveDirectory = directory.appending(path: "reserve")
        let first = GmailRequestPacer(window: 0.3, directory: reserveDirectory)
        let restarted = GmailRequestPacer(window: 0.3, directory: reserveDirectory)
        let firstCharge = ContinuousClock.now
        try await first.wait(units: 5400)
        let waiting = Task { try await restarted.wait(units: 400) }
        try await restarted.wait(units: 600, priority: .reading)
        try check(try quotaCharges(reserveDirectory) == [5400, 600], "Réserve de lecture partagée entre instances")
        try await waiting.value
        try check(firstCharge.duration(to: .now) >= .milliseconds(300), "Nouvelle fenêtre avant admission du lot suivant")
        print("Quota vérifié : 2 011 unités à froid, 2 par actualisation inchangée, reprise sélective et réserve de 600 unités.")
    }

    private static func quotaCharges(_ directory: URL) throws -> [Int] {
        struct Entry: Decodable { let units: Int }
        struct Journal: Decodable { let charges: [Entry] }
        let data = try Data(contentsOf: directory.appending(path: "quota.json"))
        return try JSONDecoder().decode(Journal.self, from: data).charges.map(\.units)
    }

    @MainActor
    static func measureCachedLaunch(directory: URL) async throws {
        _ = NSApplication.shared
        let auth = CachedAuthorization(cached: true)
        let session = fixtureSession()
        defer { session.invalidateAndCancel() }
        let pacer = GmailRequestPacer(directory: directory)
        let mailbox = Mailbox(auth: auth, cache: ConversationCache(directory: directory)) {
            GmailClient(token: $0, session: session, pacer: pacer)
        }
        // A tall viewport exercises all 50 SwiftUI rows in the lazy stack.
        let window = mailboxWindow(mailbox, width: 1040, height: 2100)
        defer { window.orderOut(nil) }
        let deadline = ContinuousClock.now + .seconds(3)
        while !auth.tokenRequested {
            try await Task.sleep(for: .milliseconds(2))
            guard ContinuousClock.now < deadline else { throw CheckFailure("Ouverture du dossier bloquée") }
        }
        let image = try snapshot(window)
        let timestamp = ProcessInfo.processInfo.systemUptime
        try verifyRenderedSubjects(image)
        try check(mailbox.conversations.map(\.id) == (1...50).map { "bulk-" + String($0) },
                  "La liste affichée contient les 50 conversations du cache dans l’ordre")
        try check(GmailFixture.takeCalls().isEmpty, "Aucun appel Gmail avant affichage")
        auth.offline = false
        while mailbox.loading { try await Task.sleep(for: .milliseconds(2)) }
        try check(GmailFixture.takeCalls() == ["history"], "Une synchronisation incrémentale après affichage")
        print(timestamp)
    }

    @MainActor
    private static func mailboxWindow(_ mailbox: Mailbox, width: CGFloat, height: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: InboxView(mailbox: mailbox).font(CourrierFont.body))
        window.setFrameOrigin(NSPoint(x: -20000, y: 0))
        window.orderBack(nil)
        return window
    }

    @MainActor
    private static func snapshot(_ window: NSWindow) throws -> CGImage {
        guard let host = window.contentView else { throw CheckFailure("Fenêtre vide") }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CheckFailure("Bitmap indisponible") }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let image = bitmap.cgImage else { throw CheckFailure("Affichage indisponible") }
        return image
    }

    @MainActor
    private static func verifyWelcomeScreen(_ mailbox: Mailbox) async throws {
        let window = mailboxWindow(mailbox, width: 700, height: 490)
        defer { window.orderOut(nil) }
        await Task.yield()
        let labels = try renderedLabels(snapshot(window))
        try check(labels.contains { $0.contains("Connecter son compte Gmail") } &&
                  !labels.contains { $0.contains("Camille Moreau") || $0.contains("Rechercher") },
                  "L’accueil présente la connexion Gmail sans ouvrir la boîte de démo. Rendu obtenu " + labels.joined(separator: ", "))
    }

    private static func renderedLabels(_ image: CGImage) throws -> [String] {
        let ocr = VNRecognizeTextRequest()
        ocr.recognitionLevel = .fast
        ocr.usesLanguageCorrection = false
        ocr.minimumTextHeight = 0.002
        try VNImageRequestHandler(cgImage: image).perform([ocr])
        return (ocr.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }

    private static func verifyRenderedSubjects(_ image: CGImage) throws {
        let labels = try renderedLabels(image)
        let subjects = labels.filter { $0.replacingOccurrences(of: " ", with: "").uppercased().contains("ALPHAMAIL") }
        guard subjects.count == 50 else {
            throw CheckFailure("Rendu de " + String(subjects.count) + " objets sur 50, OCR: " + labels.prefix(20).joined(separator: ", "))
        }
    }
}
