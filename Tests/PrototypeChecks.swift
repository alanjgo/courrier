@testable import Courrier
import Foundation
import os

@main
struct PrototypeChecks {
    @MainActor
    static func main() async throws {
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--cached-display" {
            try await measureCachedLaunch(directory: URL(fileURLWithPath: CommandLine.arguments[2]))
            return
        }
        try verifyAppUpdates()
        try await verifyLocalDemo()
        print("Démo locale vérifiée sans accès au compte.")
        try await verifyDrafts()
        print("Brouillons vérifiés après fermeture, reprise, suppression et envoi simulé.")
        try verifyReadingHeader()
        try verifyMailDateFormatting()
        try verifyRecipientSuggestions()
        try await verifyHTMLReader()
        try await verifyCachedDisplay()
        try await verifyAccountDisconnection()
        print("Compte Gmail simulé : déconnexion, écran d’accueil et reconnexion vérifiés.")
        try await verifyLogoDomainMigration()
        try await verifyDomainLogos()
        print("Logos de domaines : sélection, réutilisation dans le détail et migration du cache vérifiées.")
        try await gmailLoadsMetadataAndPlainTextSeparately()
        print("Gmail simulé : liste, métadonnées et lecture vérifiées.")
        try await gmailListsSentConversationsByRecipient()
        print("Boîte Envoyé : destinataires, fils mixtes et pagination vérifiés.")
        try await gmailListsArchivedConversations()
        print("Boîte Archivés : filtrage, pagination et synchronisation vérifiés.")
        try await gmailSynchronizesOnlyChangedThreads()
        try await gmailFindsInboxArrivals()
        print("Notifications Gmail : nouveaux messages, réponses et doublons vérifiés.")
        try await gmailBudgetsConcurrentRequests()
        try await gmailOpensAConversationDuringPageLoad()
        try await gmailCancelsQueuedReads()
        print("Affichage progressif, priorité au fil ouvert et annulation vérifiés.")
        print("Synchronisation Gmail : changements, quotas et espacement des requêtes vérifiés.")
        try await gmailFollowsInboxPageTokens()
        print("Pagination Gmail : jeton transmis, page vide traversée et dernière page détectée.")
        try await searchesGmailAndDemoMail()
        print("Recherche : quatre critères, archives, pagination et retour au dossier vérifiés.")
        print("Images intégrées et chargement des images HTTPS vérifiés.")
        try await previewsInlineAttachmentWithSafeFilename()
        print("Pièces jointes : fichiers Gmail, fichiers intégrés et aperçu temporaire vérifiés.")
        try await sendReplyAndForwardInThread()
        print("Envoi Gmail simulé : réponse, transfert, destinataires et fil vérifiés.")
        try await sendNewMessageWithoutThread()
        print("Nouveau message Gmail simulé : objet, contenu et création d’un fil vérifiés.")
        try await sendAttachments()
        print("Pièces jointes sortantes : contenu, taille et suivi du fil vérifiés avec Gmail simulé.")
        try await modifiesGmailThreadLabels()
        print("Modifications Gmail simulées : archivage, état lu/non lu et refus d’accès vérifiés.")
        try await openingMarksOnlyTheOpenedConversationAsRead()
        print("Lecture automatique : seul le fil ouvert passe à l’état lu.")
        try await oauthCallbackRejectsWrongStateAndAcceptsValidCode()
        print("Retour OAuth local : état invalide rejeté et code valide reçu.")
    }

    static func verifyReadingHeader() throws {
        let header = ReadingHeaderScroll()
        header.update(500)
        try check(header.displacement == ReadingHeaderScroll.height, "Bandeau masqué en descendant")
        for offset in [499, 498, 497, 496] { header.update(CGFloat(offset)) }
        try check(header.displacement == ReadingHeaderScroll.topPadding - ReadingHeaderScroll.inset,
                  "Actions visibles dès la remontée au milieu du message")
        header.update(498)
        try check(header.revealed, "Pas de clignotement sur un petit mouvement inverse")
        header.update(520)
        try check(!header.revealed, "Bandeau masqué à la reprise de la descente")
        header.update(0)
        try check(header.displacement == 0, "Position initiale en haut du message")
    }

    static func verifyMailDateFormatting() throws {
        let timeZone = TimeZone(identifier: "Europe/Paris")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let format = Date.FormatStyle(
            locale: Locale(identifier: "en_US"), calendar: calendar, timeZone: timeZone
        ).day().month(.abbreviated)
        let previousYear = calendar.date(from: DateComponents(year: 2025, month: 5, day: 25))!
        let currentYear = calendar.date(from: DateComponents(year: 2026, month: 5, day: 25))!
        let newYear = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        let beforeMidnight = newYear.addingTimeInterval(-60)

        try check(previousYear.formatted(format.includingYearIfPast(for: previousYear, relativeTo: currentYear))
                  == "May 25, 2025", "Année affichée pour un e-mail d’une année précédente")
        try check(currentYear.formatted(format.includingYearIfPast(for: currentYear, relativeTo: newYear))
                  == "May 25", "Année masquée pour un e-mail de l’année en cours")
        try check(beforeMidnight.formatted(format.includingYearIfPast(for: beforeMidnight, relativeTo: newYear))
                  == beforeMidnight.formatted(format.year()), "Changement d’année à minuit dans le fuseau d’affichage")
    }

    static func verifyRecipientSuggestions() throws {
        let header = #""Dubois, Élodie" <elodie@example.test>, =?UTF-8?B?SsOpcsO0bWU=?= <sam@example.test>"#
        let payload = GmailThread.Part(mimeType: nil, filename: nil, headers: [
            .init(name: "To", value: header),
            .init(name: "Cc", value: "Cc <copy@example.test>"),
            .init(name: "Bcc", value: "hidden@example.test")
        ], body: nil, parts: nil)
        let message = GmailThread.Message(id: "sent", labelIds: ["SENT"], snippet: nil,
                                         internalDate: "1000", payload: payload)
        let thread = GmailThread(id: "thread", snippet: nil, messages: [message])
        let contacts = thread.conversation(in: .sent, fallbackSnippet: nil)?.recipientContacts ?? []
        try check(contacts.map(\.address) == ["elodie@example.test", "sam@example.test", "copy@example.test"]
                  && contacts.map(\.name) == ["Dubois, Élodie", "Jérôme", "Cc"],
                  "Adresses et noms des champs À et Cc, sans le champ Cci")

        var directory = RecipientDirectory()
        directory.record(contacts)
        directory.record((0..<7).map {
            RecipientContact(address: "elodie\($0)@example.test", name: nil, date: Date(timeIntervalSince1970: Double($0 + 2)))
        })
        let text = "elodie6@example.test; ÉLODIE, autre@example.test"
        let input = RecipientInput(text, selection: (text as NSString).range(of: "ÉLODIE"))!
        let matches = directory.suggestions(for: input, excluding: "elodie5@example.test")
        try check(matches.map(\.address) == (0..<5).reversed().map { "elodie\($0)@example.test" },
                  "Cinq adresses au maximum, classées par date, sans doublon ni adresse du compte")
        let insertion = input.inserting(matches[0].address)
        try check(insertion.text == "elodie6@example.test; elodie4@example.test, autre@example.test",
                  "Remplacement du destinataire en cours au milieu de la liste")
        let lastQuery = "sam@example.test; ÉLODIE"
        let lastRecipient = RecipientInput(lastQuery, selection: NSRange(location: lastQuery.utf16.count, length: 0))!
        let compactInsertion = lastRecipient.inserting("elodie@example.test", appendsSeparator: false)
        try check(compactInsertion.text == "sam@example.test; elodie@example.test"
                  && compactInsertion.caret == NSRange(location: compactInsertion.text.utf16.count, length: 0),
                  "Insertion en fin de liste sans séparateur automatique en mode compact")
        let accented = RecipientInput("dubois, elodie", selection: NSRange(location: 2, length: 0))!
        try check(directory.suggestions(for: accented, excluding: nil).first?.address == "elodie@example.test",
                  "Recherche dans le nom d’affichage")
        let copy = RecipientInput("elodie", selection: NSRange(location: 6, length: 0),
                                  excluding: ["ELODIE6@example.test", "elodie5@example.test"])!
        try check(directory.suggestions(for: copy, excluding: nil).map(\.address) ==
                  (0..<5).reversed().map { "elodie\($0)@example.test" },
                  "Les suggestions Cc et Cci ignorent les autres champs avant de limiter les résultats")
        let blank = RecipientInput("", selection: NSRange(location: 0, length: 0))!
        try check(directory.suggestions(for: blank, excluding: nil).isEmpty, "Champ vide sans suggestions")

        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = ConversationCache(directory: folder)
        try cache.saveRecipients(directory.contacts, account: "first")
        try check(cache.readRecipients(account: "first") == directory.contacts && cache.readRecipients(account: "second").isEmpty,
                  "Carnet durable et isolé par compte")
    }

    @MainActor
    static func verifyDomainLogos() async throws {
        func message(_ folder: MailFolder, headers: [GmailThread.Part.Header]) -> GmailThread.Message {
            let payload = GmailThread.Part(mimeType: nil, filename: nil, headers: headers, body: nil, parts: nil)
            return GmailThread.Message(id: "message", labelIds: [folder == .sent ? "SENT" : "INBOX"],
                                       snippet: nil, internalDate: nil, payload: payload)
        }

        func summary(_ folder: MailFolder, _ message: GmailThread.Message) -> Conversation? {
            GmailThread(id: "thread", snippet: nil, messages: [message]).conversation(in: folder, fallbackSnippet: nil)
        }

        let received = message(.inbox, headers: [.init(name: "From", value: "\"Service, France\" <info@STRIPE.COM>")])
        let sent = message(.sent, headers: [.init(name: "From", value: "moi@apple.com"),
                                            .init(name: "To", value: "a@stripe.com, Service <b@STRIPE.COM>"),
                                            .init(name: "Cc", value: "c@apple.com")])
        let mixed = message(.sent, headers: [.init(name: "To", value: "a@stripe.com, b@apple.com")])
        let blind = message(.sent, headers: [.init(name: "Bcc", value: "a@stripe.com")])
        try check(summary(.inbox, received)?.logoDomain == "stripe.com" &&
                  summary(.inbox, received)?.correspondent == "Service, France",
                  "Domaine extrait de From sans modifier le nom affiché")
        try check(summary(.sent, sent)?.logoDomain == "stripe.com", "Logo commun à toutes les adresses de To")
        try check(summary(.sent, mixed)?.logoDomain == nil && summary(.sent, blind)?.logoDomain == nil &&
                  mixed.letter(plainText: nil).logoDomain(in: .sent) == nil &&
                  blind.letter(plainText: nil).logoDomain(in: .sent) == nil,
                  "Aucun logo pour des domaines distincts ou un destinataire uniquement en copie cachée")
        try check(received.letter(plainText: nil).logoDomain(in: .inbox) == "stripe.com" &&
                  received.letter(plainText: nil).logoDomain(in: .sent) == "stripe.com" &&
                  sent.letter(plainText: nil).logoDomain(in: .sent) == "stripe.com" &&
                  sent.letter(plainText: nil).logoDomain(in: .inbox) == "apple.com",
                  "Le détail utilise le domaine de l’expéditeur ou du destinataire affiché dans un fil mixte")
        try check(LogoDomain.fromHeader("a@mx.gmail.com") == nil && LogoDomain.fromHeader("a@office.internal") == nil,
                  "Les messageries grand public et suffixes internes restent exclus")
        try check(DomainLogoService.imageURL(domain: "stripe.com", key: "") == nil &&
                  DomainLogoService.imageURL(domain: "stripe.com", key: "sk_fixture") == nil,
                  "Seule une clé publique permet de créer une requête")
        try check(DomainLogoService.keyForSaving("  pk_fixture\n") == "pk_fixture" &&
                  DomainLogoService.keyForSaving("  \n") == "",
                  "La saisie est nettoyée et un champ vide désactive les logos")
        try check(["sk_fixture", "pk_", "pk_avec espace", "clé"].allSatisfy {
            DomainLogoService.keyForSaving($0) == nil
        }, "Une clé secrète ou mal formée ne peut pas remplacer la clé enregistrée")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LogoFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let logos = DomainLogoService(session: session)
        guard let found = DomainLogoService.imageURL(domain: "stripe.com", key: "pk_fixture"),
              let missing = DomainLogoService.imageURL(domain: "apple.com", key: "pk_fixture") else {
            throw CheckFailure("URL de logo invalide")
        }
        try check(logos.cachedImage(at: found) == nil && LogoFixture.calls.withLock { $0.isEmpty },
                  "Une image absente du cache du détail ne déclenche aucun appel")
        async let first = logos.image(at: found)
        async let second = logos.image(at: found)
        let (firstImage, secondImage) = await (first, second)
        let missingImage = await logos.image(at: missing)
        try check(firstImage != nil && secondImage != nil && missingImage == nil &&
                  LogoFixture.calls.withLock { $0 } == ["/stripe.com", "/apple.com"],
                  "Un téléchargement partagé et aucun logo affiché pour une réponse 404")
        try check(logos.cachedImage(at: found) === firstImage && logos.cachedImage(at: missing) == nil &&
                  LogoFixture.calls.withLock { $0 } == ["/stripe.com", "/apple.com"],
                  "Le détail réutilise l’image décorée par la liste sans relancer le chargement")
        guard let updated = DomainLogoService.imageURL(domain: "stripe.com", key: "pk_replacement") else {
            throw CheckFailure("URL de logo invalide après modification de la clé")
        }
        try check(updated != found && logos.cachedImage(at: updated) == nil,
                  "Une nouvelle clé utilise une URL distincte du logo déjà en cache")
    }

    @MainActor
    static func gmailFindsInboxArrivals() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GmailFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let gmail = GmailClient(token: "test-token", session: session, pacer: GmailRequestPacer())
        _ = GmailFixture.takeCalls()
        let arrivals = try await gmail.inboxArrivals(since: "notifications")
        try check(arrivals.ids == ["new-message", "reply", "archived-message", "deleted-message"] && arrivals.cursor == "22",
                  "Seuls les ajouts entrent dans le résultat, y compris les réponses et les ajouts sur une deuxième page")
        let message = try await gmail.incomingMail("new-message")
        let reply = try await gmail.incomingMail("reply")
        let archived = try await gmail.incomingMail("archived-message")
        let deleted = try await gmail.incomingMail("deleted-message")
        try check(message?.sender == "Camille" && message?.subject == "Bonjour"
                  && reply?.id == "reply" && archived == nil && deleted == nil,
                  "Une réception dans un fil existant est éligible, les messages sortis de la boîte sont ignorés")
        try check(GmailFixture.takeCalls() == ["history", "history", "new-message", "reply", "archived-message", "deleted-message"],
                  "Les événements dupliqués ne déclenchent qu’une lecture de métadonnées")
    }

    @MainActor
    static func gmailSynchronizesOnlyChangedThreads() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GmailFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let client = GmailClient(token: "test-token", session: session, pacer: GmailRequestPacer())
        _ = GmailFixture.takeCalls()
        let (first, cursor) = try await client.synchronize(.inbox, since: nil, cached: [], nextPageToken: nil)
        try check(GmailFixture.takeCalls() == ["profile", "threads", "thread", "deleted"] && cursor == "10",
                  "Le curseur précède le chargement initial")
        var published: [String] = []
        let (unchanged, next) = try await client.synchronize(.inbox, since: cursor, cached: first.conversations,
                                                             nextPageToken: first.nextPageToken) { id, _ in published.append(id) }
        try check(published.isEmpty && GmailFixture.takeCalls() == ["history"] && next == "11" && unchanged.nextPageToken == first.nextPageToken,
                  "Une seule requête quand rien n’a changé, pagination conservée")
        let removed = Conversation(id: "deleted", subject: "", correspondent: "", snippet: "", date: nil, unread: true)
        let archived = Conversation(id: "sent-only", subject: "", correspondent: "", snippet: "", date: nil, unread: true)
        let old = Conversation(id: "older", subject: "Périmé", correspondent: "", snippet: "", date: nil, unread: true)
        let cached = first.conversations + [removed, archived, old]
        let (updated, end) = try await client.synchronize(.inbox, since: next, cached: cached, nextPageToken: first.nextPageToken) { id, row in
            published.append(row?.id ?? "-\(id)")
        }
        try check(published.sorted() == ["-deleted", "-sent-only", "angle-address", "older"],
                  "L’historique publie uniquement les ajouts, changements et retraits")
        try check(GmailFixture.takeCalls().sorted() == ["history", "history", "older", "deleted", "sent-only", "angle-address"].sorted(),
                  "Un seul accès par fil modifié sur deux pages, aucun accès au fil inchangé ou hors dossier")
        try check(Set(updated.conversations.map(\.id)) == ["thread", "older", "angle-address"] &&
                  updated.conversations.first(where: { $0.id == "older" })?.unread == false && end == "13",
                  "Ajout, modification, archivage et suppression")
        let (reset, _) = try await client.synchronize(.inbox, since: "expired", cached: cached, nextPageToken: "obsolete")
        try check(GmailFixture.takeCalls() == ["history", "profile", "threads", "thread", "deleted"]
                  && reset.conversations.map(\.id) == first.conversations.map(\.id), "Reprise après expiration du curseur")
        let more = try await client.moreConversations(in: .inbox, pageToken: "obsolete", excluding: ["thread", "older"])
        let calls = GmailFixture.takeCalls()
        try check(more.conversations.map(\.id) == ["angle-address"] && !calls.contains("thread") && !calls.contains("older"),
                  "Reconstruction de la pagination sans relire les fils connus")
        for _ in 0..<2 {
            do {
                _ = try await client.synchronize(.inbox, since: "failure", cached: cached, nextPageToken: nil)
                throw CheckFailure("Une erreur intermédiaire doit préserver le curseur pour la reprise.")
            } catch GmailError.status(503) {}
            try check(GmailFixture.takeCalls() == ["history", "broken"], "Reprise du même historique")
        }
        do {
            _ = try await client.synchronize(.inbox, since: "limited", cached: cached, nextPageToken: nil)
            throw CheckFailure("Le quota doit être reconnu.")
        } catch GmailError.rateLimited {}
        do {
            _ = try await client.conversations(in: .sent)
            throw CheckFailure("Le délai Gmail doit être respecté pour les autres dossiers.")
        } catch GmailError.rateLimited {}
        try check(GmailFixture.takeCalls() == ["history"], "Aucun appel supplémentaire pendant Retry-After")
    }

    @MainActor
    static func gmailOpensAConversationDuringPageLoad() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GmailFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let pacer = GmailRequestPacer(limit: 1011, reserve: 600, window: 0.2)
        let client = GmailClient(token: "test-token", session: session, pacer: pacer)
        let bulk = GmailClient(token: "bulk-test", session: session, pacer: pacer)
        _ = GmailFixture.takeCalls()
        var atFirstRow: [String] = []
        var reading: Task<[Letter], Error>?
        let (_, cursor) = try await bulk.synchronize(.inbox, since: nil, cached: [], nextPageToken: nil) { _, row in
            guard row != nil, reading == nil else { return }
            atFirstRow = GmailFixture.takeCalls()
            reading = Task { try await client.letters(in: "thread") }
        }
        let letters = try await reading?.value
        try check(atFirstRow == ["profile", "threads"] + (1...10).map { "bulk-" + String($0) },
                  "Premières lignes disponibles dès le premier lot")
        let remaining = GmailFixture.takeCalls()
        try check(remaining.prefix(3) == ["thread", "html", "logo"] && remaining.dropFirst(3).first == "bulk-11" &&
                  letters?.count == 2 && cursor == "1000", "Lecture prioritaire pendant l’attente du lot suivant")

        var paginated: [String] = []
        let page = try await client.moreConversations(in: .inbox, pageToken: "final-page", excluding: []) { id, row in
            if row != nil { paginated.append(id) }
        }
        try check(paginated == ["older", "angle-address"] && paginated == page.conversations.map(\.id),
                  "Publication des conversations de la page suivante")
    }

    static func gmailCancelsQueuedReads() async throws {
        let pacer = GmailRequestPacer(limit: 100, reserve: 0, window: 0.06)
        try await pacer.wait(units: 100)
        let reading = Task { try await pacer.wait(units: 100, priority: .reading) }
        try await Task.sleep(for: .milliseconds(5))
        reading.cancel()
        do {
            try await reading.value
            throw CheckFailure("Une lecture abandonnée dans la file doit être annulée.")
        } catch is CancellationError {}
        try await pacer.wait(units: 100)
    }

    static func gmailBudgetsConcurrentRequests() async throws {
        let pacer = GmailRequestPacer(limit: 100, reserve: 0, window: 0.05)
        let start = ContinuousClock.now
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<4 { group.addTask { try await pacer.wait(units: 100) } }
            try await group.waitForAll()
        }
        try check(start.duration(to: .now) >= .milliseconds(150), "Les demandes simultanées respectent la fenêtre glissante")
    }

    @MainActor
    static func openingMarksOnlyTheOpenedConversationAsRead() async throws {
        let mailbox = Mailbox()
        mailbox.restoring = false
        let unread = mailbox.conversations.filter(\.unread).map(\.id)
        guard let opened = unread.first else { throw CheckFailure("Un fil non lu est requis.") }
        let letters = try await mailbox.letters(in: opened)
        try check(!letters.isEmpty, "Messages de la conversation chargés")
        try check(mailbox.conversations.filter(\.unread).map(\.id) == unread,
                  "Le chargement du contenu précède la confirmation d’ouverture")

        mailbox.markReadAfterOpening(opened)
        try check(mailbox.conversations.filter(\.unread).map(\.id) == Array(unread.dropFirst()),
                  "Seule la conversation ouverte est marquée comme lue")

        let ids = mailbox.conversations.map(\.id)
        mailbox.modify(opened, action: .markUnread)
        try check(mailbox.conversations.filter(\.unread).map(\.id) == unread && mailbox.conversations.map(\.id) == ids,
                  "Marquer comme non lu conserve la ligne et rétablit son état")
        mailbox.modify(opened, action: .archive)
        try check(mailbox.conversations.map(\.id) == ids.filter { $0 != opened },
                  "Archiver retire uniquement la ligne choisie")
        mailbox.select(.archived)
        try check(!mailbox.canArchive && mailbox.conversations.first?.id == opened && mailbox.conversations.first?.unread == true,
                  "Le fil archivé rejoint les archives par date avec son état de lecture")
        let archivedLetters = try await mailbox.letters(in: opened)
        try check(archivedLetters.map(\.id) == letters.map(\.id), "Le contenu archivé reste consultable")
        mailbox.markReadAfterOpening(opened)
        try check(mailbox.conversations.first?.unread == false, "Lecture depuis les archives")
    }

    static func modifiesGmailThreadLabels() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GmailFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = GmailClient(token: "test-token", session: session, pacer: GmailRequestPacer())

        try await client.modify("archive", action: .archive)
        try await client.modify("read", action: .markRead)
        try await client.modify("unread", action: .markUnread)

        do {
            try await client.modify("read-only", action: .archive)
            throw CheckFailure("Le refus de la permission de modification doit être signalé.")
        } catch GmailError.modificationPermission {}
        do {
            try await client.modify("deleted", action: .markRead)
            throw CheckFailure("La suppression préalable de la conversation doit être signalée.")
        } catch GmailError.status(404) {}
    }

    static func sendReplyAndForwardInThread() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GmailFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = GmailClient(token: "test-token", session: session, pacer: GmailRequestPacer())
        let letters = try await client.letters(in: "thread")
        guard let letter = letters.first,
              let reply = MailComposition(action: .reply, threadID: "thread", letter: letter),
              let forward = MailComposition(action: .forward, threadID: "thread", letter: letter) else {
            throw CheckFailure("Les références Gmail doivent permettre les deux envois.")
        }
        try check(reply.thread?.envelope.replyAddresses == ["atelier@example.test"], "Adresse Reply-To")
        try check(reply.thread?.envelope.references == ["<root@example.test>", "<previous@example.test>", "<chosen@example.test>"],
                  "Ordre et déduplication des références")
        let sentReply = try await client.send(reply, recipients: "atelier@example.test", note: "Réponse depuis Courrier")
        try check(DemoMail.letters["demo-1"]?.last?.envelope?.replyAll(excluding: "alex@example.test") == nil,
                  "Pas de réponse à tous pour un seul interlocuteur")
        guard let all = letter.envelope?.replyAll(excluding: "COURRIER@example.test") else {
            throw CheckFailure("Réponse à tous absente")
        }
        try check(all.to == ["atelier@example.test", "nora@example.test"] && all.cc == ["lou@example.test"],
                  "Reply-To et destinataires visibles sans soi, doublons ni Cci")
        var group = DraftFields.initial(reply)
        group.bcc = "prive@example.test"
        group.includeRecipients(to: all.to, cc: all.cc, replacing: ["atelier@example.test"])
        group.includeRecipients(to: all.to, cc: all.cc, replacing: ["atelier@example.test"])
        try check(group.recipients == "atelier@example.test, nora@example.test" && group.cc == "lou@example.test"
                  && group.bcc == "prive@example.test", "Répondre à tous deux fois conserve les copies sans doublons")
        let sentGroup = try await client.send(reply, recipients: group.recipients,
                                              cc: (group.cc ?? "") + ", NORA@example.test",
                                              bcc: (group.bcc ?? "") + ", LOU@example.test", note: "Bonjour")
        try check(sentGroup.id == "sent-group", "En-têtes À, Cc et Cci distincts")
        var edited = DraftFields.initial(reply)
        edited.bcc = "NORA@example.test"
        edited.cc = "manuel@example.test"
        edited.includeRecipients(to: all.to, cc: all.cc, replacing: ["atelier@example.test"])
        try check(edited.recipients == "atelier@example.test" && edited.cc == "manuel@example.test, lou@example.test"
                  && edited.bcc == "NORA@example.test", "Une copie cachée manuelle reste cachée")
        for (cc, bcc) in [("invalide", ""), ("", "ami@example.test\r\nTo: autre@example.test")] {
            do {
                _ = try await client.send(reply, recipients: "atelier@example.test", cc: cc, bcc: bcc, note: "Bonjour")
                throw CheckFailure("Adresse de copie invalide acceptée")
            } catch MailSendError.recipients {}
        }
        let sentForward = try await client.send(forward, recipients: "ami@example.test, autre@example.test", note: "")
        try check(sentReply.threadId == "thread" && sentForward.threadId == "thread", "Fil retourné par Gmail")
        let renamed = try await client.send(forward, recipients: "ami@example.test", subject: "À relire", note: "")
        try check(renamed.threadId == "forward-thread", "Un transfert dont l’objet est modifié ouvre un autre fil.")
        let untitled = try await client.send(forward, recipients: "sans-objet@example.test", subject: "", note: "")
        try check(untitled.threadId == "forward-thread", "Effacer l’objet du transfert envoie un objet vide.")

        do {
            _ = try await client.send(reply, recipients: "ami@example.test\r\nBcc: hidden@example.test", note: "Bonjour")
            throw CheckFailure("Un champ destinataire multiligne doit être refusé.")
        } catch MailSendError.recipients {}
        do {
            _ = try await client.send(reply, recipients: "incertain@example.test", note: "Réponse depuis Courrier")
            throw CheckFailure("Une réponse serveur ambiguë doit rester signalée comme telle.")
        } catch MailSendError.uncertain {}

        let ownMessage = MailEnvelope(subject: "Réunion", messageID: "<sent@example.test>", references: nil,
                                      previousReply: "<before@example.test>", sender: "moi@example.test", replyTo: nil,
                                      to: "\"Nom, Prénom\" <ami@example.test>, autre@example.test", sentByMe: true)
        try check(ownMessage?.replyAddresses == ["ami@example.test", "autre@example.test"], "Destinataires d’un message envoyé")
        try check(ownMessage?.references == ["<before@example.test>", "<sent@example.test>"], "Références sans chaîne préalable")
    }

    static func sendNewMessageWithoutThread() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GmailFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = GmailClient(token: "test-token", session: session, pacer: GmailRequestPacer())
        let draft = MailComposition()

        let sent = try await client.send(draft, recipients: "nouveau@example.test", subject: "Rendez-vous à Paris",
                                         note: "Bonjour,\nÀ bientôt !")
        try check(sent.id == "sent-new" && sent.threadId == "new-thread", "Nouveau fil retourné par Gmail")
    }

    static func sendAttachments() async throws {
        let files = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: files) }
        let binary = files.appendingPathComponent("Pièce \"jointe\".bin")
        let empty = files.appendingPathComponent("vide.txt")
        let bytes = Data(0...127)
        try bytes.write(to: binary)
        try Data().write(to: empty)
        let attachments = try await OutgoingAttachment.load([binary, empty], existingSize: 0)
        do {
            _ = try await OutgoingAttachment.load([binary], existingSize: OutgoingAttachment.maximumTotalSize - bytes.count + 1)
            throw CheckFailure("La taille totale des pièces jointes doit être vérifiée.")
        } catch MailSendError.attachmentsTooLarge {}
        try FileManager.default.removeItem(at: binary)
        do {
            _ = try await OutgoingAttachment.load([binary], existingSize: 0)
            throw CheckFailure("Un fichier inaccessible doit produire une erreur de lecture.")
        } catch MailSendError.unreadableAttachment {}

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GmailFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = GmailClient(token: "test-token", session: session, pacer: GmailRequestPacer())
        let letters = try await client.letters(in: "thread")
        guard let letter = letters.first, let reply = MailComposition(action: .reply, threadID: "thread", letter: letter) else {
            throw CheckFailure("Le message de test doit permettre une réponse.")
        }
        let newMail = try await client.send(MailComposition(), recipients: "fichiers@example.test", subject: "Documents",
                                           note: "Voici les documents.", attachments: attachments)
        let response = try await client.send(reply, recipients: "fichiers@example.test", note: "", attachments: attachments)
        try check(newMail.threadId == "new-thread" && response.threadId == "thread", "Fichiers joints aux deux types d’envoi")
    }

    static func gmailLoadsMetadataAndPlainTextSeparately() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GmailFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = GmailClient(token: "test-token", session: session, pacer: GmailRequestPacer())

        let conversations = try await client.conversations(in: .inbox).conversations
        guard conversations.count == 1, let conversation = conversations.first else {
            throw CheckFailure("La liste doit ignorer le fil supprimé.")
        }
        try check(conversation.subject == "Rendez-vous", "Objet de la conversation")
        try check(conversation.correspondent == "Moreau, Camille", "Nom seul dans la boîte de réception")
        try check(conversation.snippet == "Merci & à demain", "Aperçu Gmail décodé")
        try check(conversation.unread, "Indicateur de message non lu")
        try check(conversation.date?.timeIntervalSince1970 == 1_700_000_000, "Date de la conversation")

        let letters = try await client.letters(in: conversation.id)
        try check(letters.first?.sender == "Camille <camille@example.test>", "Expéditeur complet dans le message")
        let sender = MailSender(letters.first?.sender)
        try check(sender.label == "Camille" && sender.address == "camille@example.test",
                  "Nom en lecture et adresse de l’expéditeur en infobulle")
        try check(letters.map(\.id) == ["a", "b"], "La réponse envoyée reste dans le fil ouvert")
        try check(letters.map(\.text) == ["Café à 5 €", "Aperçu Gmail"], "Texte Windows-1252 et aperçu des messages")
        try check(letters.map(\.previewOnly) == [false, true], "Aperçu pour le message uniquement HTML")
        try check(letters.map { $0.attachments.map(\.filename) } == [["note.txt", "vide.txt"], ["separate.png"]],
                  "Pièces jointes associées à leur message, image intégrée exclue")
        let mailbox = await Mailbox()
        let inline = try await mailbox.attachmentData(letters[0].attachments[0], messageID: letters[0].id)
        try check(inline == Data("ignore".utf8), "Contenu intégré dans la réponse Gmail")
        let empty = try await mailbox.attachmentData(letters[0].attachments[1], messageID: letters[0].id)
        try check(empty.isEmpty, "Pièce jointe vide")
        guard case .gmail(let attachmentID) = letters[1].attachments[0].source else {
            throw CheckFailure("Le fichier séparé doit conserver son identifiant Gmail.")
        }
        let remote = try await client.attachmentData(messageID: letters[1].id, attachmentID: attachmentID)
        try check(remote == Data(base64Encoded: GmailFixture.image), "Contenu téléchargé depuis le message Gmail")
        do {
            _ = try await client.attachmentData(messageID: letters[1].id, attachmentID: "missing")
            throw CheckFailure("Gmail doit signaler le fichier introuvable.")
        } catch MailAttachmentError.unavailable {}
        guard let formatted = letters.last?.formatted else {
            throw CheckFailure("Le corps HTML séparé doit être récupéré.")
        }
        try check(formatted.inlineIDs == ["logo@example"], "Identifiant MIME décodé")
        let document = formatted.document()
        try check(document.contains("Confidentialité mise à jour le 15 décembre"),
                  "Accents préservés dans le HTML UTF-8 déclaré en Latin-1")
        try check(document.contains("data:image/png;base64,\(GmailFixture.image)"), "Image intégrée disponible")
        try check(document.contains("https://images.example.test/banniere.png?a=1&amp;b=2"), "Image HTTPS présente")
        try check(document.contains("img-src data: https:;"), "Sources d’images autorisées par le WebView")
        try check(document.contains("https://images.example.test/papier.png"), "Image de fond de la newsletter conservée")
        try check(document.contains("href=\"https://untrusted.example.test/link\""), "Lien HTTPS du mail conservé")
        try check(!document.contains("untrusted.example.test/script") && !document.contains("untrusted.example.test/other"),
                  "Scripts et srcset du mail supprimés")
        try check(!document.contains("onerror="), "Attribut événementiel supprimé")
        try check(document.contains("alt=\"Logo &amp; texte\""), "Texte alternatif échappé")
    }

    @MainActor
    static func gmailListsSentConversationsByRecipient() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GmailFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = GmailClient(token: "test-token", session: session, pacer: GmailRequestPacer())

        let page = try await client.conversations(in: .sent)
        guard page.conversations.count == 1, let row = page.conversations.first else {
            throw CheckFailure("Le dossier Envoyé doit contenir le fil avec un envoi.")
        }
        try check(row.correspondent == "camille@example.test, lou@example.test", "Adresses du dernier envoi")
        try check(row.subject == "Re: Rendez-vous" && row.snippet == "Réponse envoyée", "Aperçu de l’envoi")
        try check(row.date?.timeIntervalSince1970 == 1_700_000_100 && !row.unread, "Date et état de l’envoi")
        try check(page.nextPageToken == "suite-envois", "Jeton de la boîte Envoyé")
        let last = try await client.conversations(in: .sent, pageToken: page.nextPageToken)
        try check(last.conversations.isEmpty && last.nextPageToken == nil, "Fin de la boîte Envoyé")

        let mailbox = Mailbox()
        mailbox.restoring = false
        let inboxIDs = mailbox.conversations.map(\.id)
        mailbox.select(.sent)
        try check(mailbox.conversations.first?.correspondent == "camille@example.test", "Destinataire dans la démo")
        try check(!mailbox.canArchive, "Archivage réservé à la réception")
        mailbox.select(.inbox)
        try check(mailbox.canArchive && mailbox.conversations.map(\.id) == inboxIDs, "Retour à la réception")
    }

    static func gmailListsArchivedConversations() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GmailFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = GmailClient(token: "test-token", session: session, pacer: GmailRequestPacer())

        let first = try await client.conversations(in: .archived)
        try check(first.conversations.map(\.id) == ["past"] && first.nextPageToken == "suite-archives",
                  "Un fil revenu en réception est écarté")
        try check(first.conversations.first?.subject == "Le concert" && first.conversations.first?.unread == false,
                  "Seuls les messages reçus archivés déterminent le résumé")
        let last = try await client.conversations(in: .archived, pageToken: first.nextPageToken)
        try check(last.conversations.isEmpty && last.nextPageToken == nil, "Fin de la boîte Archivés")
        let (updated, _) = try await client.synchronize(.archived, since: "archive-change", cached: [
            Conversation(id: "thread", subject: "", correspondent: "", snippet: "", date: nil, unread: false)
        ], nextPageToken: nil)
        try check(updated.conversations.map(\.id) == ["past"], "Archivage et retour en réception depuis Gmail")
    }

    static func gmailFollowsInboxPageTokens() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GmailFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = GmailClient(token: "test-token", session: session, pacer: GmailRequestPacer())

        let first = try await client.conversations(in: .inbox)
        try check(first.conversations.map(\.id) == ["thread"], "Fil disponible de la première page")
        try check(first.nextPageToken == "page+/2=", "Jeton opaque fourni par Gmail")

        let middle = try await client.conversations(in: .inbox, pageToken: first.nextPageToken)
        try check(middle.conversations.isEmpty, "Les fils supprimés ou sans message reçu dans la boîte sont ignorés")
        try check(middle.nextPageToken == "final-page", "Jeton disponible même si la page est vide")

        let last = try await client.conversations(in: .inbox, pageToken: middle.nextPageToken)
        let conversations = last.conversations.sorted { $0.id < $1.id }
        try check(conversations.map(\.id) == ["angle-address", "older"], "Fils de la page suivante")
        try check(conversations.map(\.correspondent) == ["alerte@example.test", "notification@example.test"],
                  "Adresse affichée quand le nom manque, avec ou sans chevrons")
        try check(conversations.map(\.snippet) == ["", "Aperçu de la notification"],
                  "L’aperçu du fil est utilisé uniquement si tous ses messages sont dans la boîte de réception")
        try check(conversations.allSatisfy { !$0.unread }, "Un message envoyé non lu ne signale pas un message reçu non lu")
        try check(last.nextPageToken == nil, "Fin de la boîte de réception")
    }

    @MainActor
    static func searchesGmailAndDemoMail() async throws {
        let mailbox = Mailbox()
        mailbox.restoring = false
        mailbox.select(.sent)
        let sentIDs = mailbox.conversations.map(\.id)
        for (query, expected) in [
            ("NORA Benali", "demo-2"),
            ("alex martin", "demo-1"),
            ("julien@example.test", "demo-4"),
            ("decémber screenings", "demo-3"),
            ("bookstore on the corner", "demo-1"),
            ("your book is here", "demo-6")
        ] {
            mailbox.search(query)
            try check(mailbox.conversations.first?.id == expected, "Recherche en démo pour \(query)")
        }
        mailbox.search("introuvable")
        try check(mailbox.conversations.isEmpty, "Aucun résultat en démo")
        mailbox.search("   ")
        try check(mailbox.searchQuery == nil && mailbox.conversations.map(\.id) == sentIDs,
                  "Effacer la recherche restaure le dossier sélectionné")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GmailFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = GmailClient(token: "test-token", session: session, pacer: GmailRequestPacer())
        guard let query = MailSearch("  camille+équipe@example.test  ") else {
            throw CheckFailure("Requête de recherche manquante")
        }
        let first = try await client.search(query, pageToken: nil, excluding: [])
        try check(first.conversations.map(\.id) == ["thread"] &&
                  first.conversations.first?.isInInbox == true && first.nextPageToken == "search+/2=",
                  "Recherche Google sans restriction de dossier et jeton opaque préservé")
        let next = try await client.search(query, pageToken: first.nextPageToken, excluding: ["thread"])
        try check(next.conversations.map(\.id) == ["past"] &&
                  next.conversations.first?.isInInbox == false && next.nextPageToken == nil,
                  "Page de doublons traversée et résultat archivé récupéré")
        let recovered = try await client.search(query, pageToken: "expired", excluding: ["thread"])
        try check(recovered.conversations.map(\.id) == ["past"], "Reprise de la recherche après expiration du jeton")
    }

    @MainActor
    static func previewsInlineAttachmentWithSafeFilename() async throws {
        let mailbox = Mailbox()
        let letters = try await mailbox.letters(in: "demo-4")
        guard let letter = letters.first, let attachment = letter.attachments.first else {
            throw CheckFailure("Le fichier de démonstration doit être présent.")
        }
        let data = try await mailbox.attachmentData(attachment, messageID: letter.id)
        let file = try AttachmentPreview.stage(data, filename: "../dossier\\Recette.txt")
        defer { AttachmentPreview.remove(file) }
        try check(file.lastPathComponent == ".._dossier_Recette.txt", "Nom de fichier utilisable dans un dossier unique")
        let staged = try Data(contentsOf: file)
        try check(staged == data && !staged.isEmpty, "Contenu de l’aperçu conservé")
        AttachmentPreview.remove(file)
        try check(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path),
                  "Fichier temporaire supprimé après l’aperçu")
    }

    @MainActor
    static func oauthCallbackRejectsWrongStateAndAcceptsValidCode() async throws {
        let callback = try OAuthCallback(state: "expected-state")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 3
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let (redirects, browser) = AsyncStream<String>.makeStream()
        let grant = try await withThrowingTaskGroup(of: OAuthCallback.Grant?.self) { group in
            group.addTask {
                try await callback.authorize { redirect in
                    browser.yield(redirect)
                    browser.finish()
                    return true
                }
            }
            group.addTask {
                var iterator = redirects.makeAsyncIterator()
                guard let redirect = await iterator.next() else { throw CheckFailure("Retour OAuth manquant") }
                let invalid = URL(string: redirect + "?state=wrong&code=invalid")!
                let (_, rejected) = try await session.data(from: invalid)
                try check((rejected as? HTTPURLResponse)?.statusCode == 400, "État OAuth invalide")
                let valid = URL(string: redirect + "?state=expected-state&code=code%2Bvalide")!
                let (_, accepted) = try await session.data(from: valid)
                try check((accepted as? HTTPURLResponse)?.statusCode == 200, "État OAuth valide")
                return nil
            }
            group.addTask {
                try await Task.sleep(for: .seconds(5))
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            let first = try await group.next()
            let second = try await group.next()
            guard let grant = first.flatMap({ $0 }) ?? second.flatMap({ $0 }) else {
                throw CheckFailure("Code OAuth manquant")
            }
            return grant
        }
        try check(grant.code == "code+valide", "Décodage du code OAuth")
        try check(URL(string: grant.redirect)?.host == "127.0.0.1", "Adresse de retour locale")
    }

    @MainActor
    static func verifyAppUpdates() throws {
        let updates = AppUpdates()
        var installations = 0
        try check(!updates.available && !updates.installing, "Pas de bouton sans mise à jour")
        updates.offerUpdate { if $0 == .install { installations += 1 } }
        try check(updates.available && installations == 0, "Attente du clic Update")
        updates.install()
        updates.install()
        try check(installations == 1 && updates.installing && !updates.available, "Une seule installation")
        var relaunch = false
        updates.showReady(toInstallAndRelaunch: { relaunch = $0 == .install })
        try check(relaunch, "Relance après vérification")
        updates.dismissUpdateInstallation()
        try check(!updates.installing && !updates.available, "Fin de la mise à jour")
        updates.offerUpdate { _ in installations += 1 }
        updates.dismissUpdateInstallation()
        updates.install()
        try check(installations == 1, "Mise à jour annulée")
    }

    static func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw CheckFailure(message) }
    }
}

struct CheckFailure: Error {
    let message: String

    init(_ message: String) {
        self.message = message
    }
}

private final class LogoFixture: URLProtocol {
    static let calls = OSAllocatedUnfairLock(initialState: [String]())

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.host == "img.logo.dev", url.scheme == "https",
              URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [
                .init(name: "token", value: "pk_fixture"), .init(name: "size", value: "48"),
                .init(name: "format", value: "png"), .init(name: "fallback", value: "404")
              ] else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        Self.calls.withLock { $0.append(url.path) }
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(50)) { [self] in
            let exists = url.path == "/stripe.com"
            let response = HTTPURLResponse(url: url, statusCode: exists ? 200 : 404, httpVersion: nil,
                                           headerFields: ["Content-Type": "image/png"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(base64Encoded: GmailFixture.image)!)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

final class GmailFixture: URLProtocol {
    private static let calls = OSAllocatedUnfairLock(initialState: [String]())

    static func takeCalls() -> [String] {
        calls.withLock { calls in
            defer { calls.removeAll() }
            return calls
        }
    }

    static let image = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aF7sAAAAASUVORK5CYII="

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              url.host == "gmail.googleapis.com",
              let auth = request.value(forHTTPHeaderField: "Authorization"),
              ["Bearer test-token", "Bearer bulk-test", "Bearer retry-test"].contains(auth),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let query = components.queryItems ?? []
        let path = url.path
        if path == "/batch" {
            handleBatch()
            return
        }
        Self.calls.withLock { $0.append(url.lastPathComponent) }
        if auth == "Bearer bulk-test" || auth == "Bearer retry-test" {
            bulkMailbox(path: path, query: query, limitOneRead: auth == "Bearer retry-test")
            return
        }
        let payload: String
        switch path {
        case "/gmail/v1/users/me/history":
            switch query.first(where: { $0.name == "startHistoryId" })?.value {
            case "notifications" where query.contains(.init(name: "labelId", value: "INBOX"))
                && query.contains(.init(name: "historyTypes", value: "messageAdded")):
                if query.contains(.init(name: "pageToken", value: "notifications-next")) {
                    payload = #"{"historyId":"22","history":[{"messagesAdded":[{"message":{"id":"new-message"}},{"message":{"id":"reply"}},{"message":{"id":"archived-message"}},{"message":{"id":"deleted-message"}}]}]}"#
                } else {
                    payload = #"{"historyId":"21","nextPageToken":"notifications-next","history":[{"messagesAdded":[{"message":{"id":"new-message"}}]},{"labelsAdded":[{"message":{"id":"old-message"},"labelIds":["UNREAD"]}]}]}"#
                }
            case "10":
                payload = #"{"historyId":"11"}"#
            case "11" where !query.contains(where: { $0.name == "pageToken" }):
                payload = #"""
                {"historyId":"12","nextPageToken":"continue","history":[
                  {"messagesDeleted":[{"message":{"threadId":"deleted"}}],"labelsRemoved":[{"message":{"threadId":"sent-only"},"labelIds":["INBOX"]}]},
                  {"messagesAdded":[{"message":{"threadId":"angle-address","labelIds":["INBOX"]}},{"message":{"threadId":"unrelated","labelIds":["DRAFT"]}}]}]}
                """#
            case "11" where query.contains(.init(name: "pageToken", value: "continue")):
                payload = #"{"historyId":"13","history":[{"messages":[{"threadId":"older"},{"threadId":"angle-address"}]}]}"#
            case "archive-change":
                payload = #"""
                {"historyId":"14","history":[
                  {"labelsRemoved":[{"message":{"threadId":"past"},"labelIds":["INBOX"]}]},
                  {"messagesAdded":[{"message":{"threadId":"thread","labelIds":["INBOX"]}}]}]}
                """#
            case "failure":
                payload = #"{"historyId":"99","history":[{"messages":[{"threadId":"broken"}]}]}"#
            case "limited":
                respond(status: 403, payload: #"{"error":{"errors":[{"reason":"userRateLimitExceeded"}]}}"#, headers: ["Retry-After": "60"])
                return
            default:
                respond(status: 404, payload: "{}")
                return
            }
        case "/gmail/v1/users/me/messages/new-message" where query.contains(.init(name: "format", value: "metadata")):
            payload = #"{"id":"new-message","labelIds":["INBOX"],"payload":{"headers":[{"name":"From","value":"Camille <camille@example.test>"},{"name":"Subject","value":"Bonjour"}]}}"#
        case "/gmail/v1/users/me/messages/reply":
            payload = #"{"id":"reply","labelIds":["INBOX","SENT"]}"#
        case "/gmail/v1/users/me/messages/archived-message":
            payload = #"{"id":"archived-message","labelIds":["UNREAD"]}"#
        case "/gmail/v1/users/me/messages/deleted-message":
            respond(status: 404, payload: "{}")
            return
        case "/gmail/v1/users/me/threads/broken":
            respond(status: 503, payload: "{}")
            return
        case "/gmail/v1/users/me/threads" where query.contains(.init(name: "q", value: "in:archive")):
            switch query.first(where: { $0.name == "pageToken" })?.value {
            case nil: payload = #"{"threads":[{"id":"thread"},{"id":"past"}],"nextPageToken":"suite-archives"}"#
            case "suite-archives": payload = "{}"
            default:
                respond(status: 400, payload: "{}")
                return
            }
        case "/gmail/v1/users/me/threads" where query.contains(.init(
            name: "q",
            value: #"{("camille+équipe@example.test") from:("camille+équipe@example.test") to:("camille+équipe@example.test") cc:("camille+équipe@example.test") bcc:("camille+équipe@example.test") subject:("camille+équipe@example.test")}"#
        )) && !query.contains(where: { $0.name == "labelIds" }) && url.absoluteString.contains("%2B"):
            switch query.first(where: { $0.name == "pageToken" })?.value {
            case nil: payload = #"{"threads":[{"id":"thread"}],"nextPageToken":"search+/2="}"#
            case "search+/2=": payload = #"{"threads":[{"id":"thread"}],"nextPageToken":"search-final"}"#
            case "search-final": payload = #"{"threads":[{"id":"past"}]}"#
            default:
                respond(status: 400, payload: "{}")
                return
            }
        case "/gmail/v1/users/me/threads/past":
            payload = #"""
            {"id":"past","messages":[
              {"id":"received","payload":{"headers":[{"name":"Subject","value":"Le concert"}]}},
              {"id":"reply","labelIds":["SENT","UNREAD"]},{"id":"draft","labelIds":["DRAFT"]},
              {"id":"discarded","labelIds":["TRASH"]},{"id":"junk","labelIds":["SPAM","UNREAD"]}]}
            """#
        case "/gmail/v1/users/me/threads" where query.contains(.init(name: "labelIds", value: "SENT")):
            switch query.first(where: { $0.name == "pageToken" })?.value {
            case nil:
                payload = #"{"threads":[{"id":"thread"},{"id":"older"}],"nextPageToken":"suite-envois"}"#
            case "suite-envois":
                payload = "{}"
            default:
                respond(status: 400, payload: "{}")
                return
            }
        case "/gmail/v1/users/me/threads" where query.contains(.init(name: "labelIds", value: "INBOX"))
            && query.contains(.init(name: "maxResults", value: "50")):
            switch query.first(where: { $0.name == "pageToken" })?.value {
            case nil:
                payload = #"{"threads":[{"id":"thread","snippet":"Merci &amp; à demain"},{"id":"deleted"}],"nextPageToken":"page+/2="}"#
            case "page+/2=":
                payload = #"{"threads":[{"id":"deleted"},{"id":"sent-only"}],"nextPageToken":"final-page"}"#
            case "final-page":
                payload = #"{"threads":[{"id":"older","snippet":"Aperçu de la notification"},{"id":"angle-address","snippet":"Réponse envoyée"}]}"#
            default:
                respond(status: 400, payload: "{}")
                return
            }
        case "/gmail/v1/users/me/threads/older" where query.contains(.init(name: "format", value: "metadata")):
            payload = #"{"id":"older","messages":[{"id":"older-message","labelIds":["INBOX"],"internalDate":"1600000000000","payload":{"headers":[{"name":"From","value":"notification@example.test"}]}}]}"#
        case "/gmail/v1/users/me/threads/angle-address" where query.contains(.init(name: "format", value: "metadata")):
            payload = #"""
            {"id":"angle-address","snippet":"Réponse envoyée","messages":[
              {"id":"angle-message","labelIds":["INBOX"],"internalDate":"1500000000000",
               "payload":{"headers":[{"name":"From","value":"<alerte@example.test>"}]}},
              {"id":"angle-reply","labelIds":["SENT","UNREAD"],"snippet":"Réponse envoyée","internalDate":"1500000100000"}
            ]}
            """#
        case "/gmail/v1/users/me/threads/sent-only" where query.contains(.init(name: "format", value: "metadata")):
            payload = #"{"id":"sent-only","messages":[{"id":"archived","labelIds":["UNREAD"]},{"id":"sent","labelIds":["INBOX","SENT"]}]}"#
        case "/gmail/v1/users/me/threads/thread" where query.contains(.init(name: "format", value: "metadata")):
            let to = query.contains(.init(name: "metadataHeaders", value: "To"))
                ? #",{"name":"To","value":"Camille <camille@example.test>, lou@example.test"}"# : ""
            payload = #"""
            {"id":"thread","messages":[
              {"id":"a","labelIds":["INBOX","UNREAD"],"snippet":"Merci &amp; à demain","internalDate":"1700000000000",
               "payload":{"headers":[{"name":"From","value":"\"Moreau, Camille\" <camille@example.test>"},{"name":"Subject","value":"Rendez-vous"}]}},
              {"id":"b","labelIds":["SENT"],"snippet":"Réponse envoyée","internalDate":"1700000100000",
               "payload":{"headers":[{"name":"From","value":"courrier@example.test"},{"name":"Subject","value":"Re: Rendez-vous"}\#(to)]}},
              {"id":"c","labelIds":[],"snippet":"Réponse reçue plus tard","internalDate":"1700000200000"}
            ]}
            """#
        case "/gmail/v1/users/me/threads/thread" where query.contains(.init(name: "format", value: "full")):
            let plain = "Café à 5 €".data(using: .windowsCP1252)!.base64URL
            payload = """
            {"id":"thread","messages":[
              {"id":"a","labelIds":["INBOX","UNREAD"],"payload":{"mimeType":"multipart/mixed","headers":[
                {"name":"Subject","value":"Réunion de novembre"},
                {"name":"From","value":"Camille <camille@example.test>"},
                {"name":"To","value":"courrier@example.test, Nora <nora@example.test>"},
                {"name":"Cc","value":"Lou <lou@example.test>, NORA@example.test, ATELIER@example.test"},
                {"name":"Bcc","value":"blind@example.test"},
                {"name":"Reply-To","value":"\\"Atelier <leurre@example.test>\\" <atelier@example.test>"},
                {"name":"Message-ID","value":"<chosen@example.test>"},
                {"name":"References","value":"<root@example.test><previous@example.test> <root@example.test>"}
              ],"parts":[
                {"mimeType":"text/plain","filename":"note.txt","body":{"data":"aWdub3Jl"}},
                {"mimeType":"text/plain","filename":"vide.txt","body":{"size":0}},
                {"mimeType":"multipart/alternative","parts":[
                  {"mimeType":"text/plain","headers":[{"name":"Content-Type","value":"text/plain; charset=windows-1252"}],
                   "body":{"data":"\(plain)"}},
                  {"mimeType":"text/html","body":{"data":"aWdub3Jl"}}
                ]}
              ]}},
              {"id":"b","labelIds":["SENT"],"snippet":"Aperçu Gmail","payload":{"mimeType":"multipart/related","parts":[
                {"mimeType":"text/html","headers":[{"name":"Content-Type","value":"text/html; charset=iso-8859-1"}],
                 "body":{"attachmentId":"html"}},
                {"mimeType":"image/png","filename":"logo.png","headers":[{"name":"Content-ID","value":"<logo@example>"}],
                 "body":{"attachmentId":"logo"}},
                {"mimeType":"image/png","filename":"separate.png","body":{"attachmentId":"unreferenced"}}
              ]}}
            ]}
            """
        case "/gmail/v1/users/me/messages/b/attachments/html":
            let html = """
            <html><head>
            <script src="https://untrusted.example.test/script"></script>
            <style>p { background-image: url(https://images.example.test/papier.png) }</style>
            </head><body>
            <p>Bonjour <a href="https://untrusted.example.test/link">Camille</a></p>
            <p>Confidentialité mise à jour le 15 décembre</p>
            <img src="cid:LOGO%40EXAMPLE" alt="Logo &amp; texte" onerror="alert(1)">
            <img src="https://images.example.test/banniere.png?a=1&amp;b=2"
                 srcset="https://untrusted.example.test/other 2x" alt="Bannière">
            </body></html>
            """
            payload = #"{"data":"\#(Data(html.utf8).base64URL)"}"#
        case "/gmail/v1/users/me/messages/b/attachments/logo":
            let image = Data(base64Encoded: Self.image)!.base64URL
            payload = #"{"data":"\#(image)"}"#
        case "/gmail/v1/users/me/messages/b/attachments/unreferenced":
            let image = Data(base64Encoded: Self.image)!.base64URL
            payload = #"{"data":"\#(image)"}"#
        case "/gmail/v1/users/me/messages/b/attachments/missing":
            respond(status: 404, payload: "{}")
            return
        case "/gmail/v1/users/me/profile":
            payload = #"{"emailAddress":"courrier@example.test","historyId":"10"}"#
        case "/gmail/v1/users/me/messages/a" where query.contains(.init(name: "format", value: "raw")):
            let original = "From: camille@example.test\r\nBcc: blind@example.test,\r\n silent@example.test\r\n"
                + "Subject: Original\r\nMIME-Version: 1.0\r\n\r\nContenu original.\r\n"
            payload = #"{"raw":"\#(Data(original.utf8).base64URL)"}"#
        case "/gmail/v1/users/me/messages/send":
            handleSubmission()
            return
        case let path where path.hasPrefix("/gmail/v1/users/me/threads/") && path.hasSuffix("/modify"):
            handleLabelChange(threadID: url.deletingLastPathComponent().lastPathComponent)
            return
        case "/gmail/v1/users/me/threads/deleted":
            respond(status: 404, payload: "{}")
            return
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        respond(status: 200, payload: payload)
    }

    private static let shouldThrottle = OSAllocatedUnfairLock(initialState: true)

    private func bulkMailbox(path: String, query: [URLQueryItem], limitOneRead: Bool) {
        let payload: String
        switch path {
        case "/gmail/v1/users/me/profile":
            payload = #"{"emailAddress":"courrier@example.test","historyId":"1000"}"#
        case "/gmail/v1/users/me/history" where query.contains(.init(name: "startHistoryId", value: "1000")):
            payload = #"{"historyId":"1000"}"#
        case "/gmail/v1/users/me/threads" where query.contains(.init(name: "maxResults", value: "50")):
            let ids = (1...50).map { #"{"id":"bulk-\#($0)"}"# }
            payload = #"{"threads":[\#(ids.joined(separator: ","))]}"#
        default:
            let id = request.url!.lastPathComponent
            guard id.hasPrefix("bulk-"), let index = Int(id.dropFirst(5)),
                  query.contains(.init(name: "format", value: "metadata")) else {
                respond(status: 400, payload: "{}")
                return
            }
            if limitOneRead && index == 3 && Self.shouldThrottle.withLock({ pending in
                defer { pending = false }
                return pending
            }) {
                respond(status: 429, payload: "{}", headers: ["Retry-After": "1"])
                return
            }
            let subject = String(format: "ALPHA MAIL %02d", index)
            payload = #"""
            {"id":"\#(id)","messages":[{"id":"m\#(index)","internalDate":"\#(1800000000000 - index)",
            "labelIds":["INBOX"],"snippet":"Extrait du message","payload":{"headers":[
            {"name":"From","value":"Camille Moreau <notification@stripe.com>"},{"name":"Subject","value":"\#(subject)"}]}}]}
            """#
        }
        respond(status: 200, payload: payload)
    }

    override func stopLoading() {}

    private var capture: ((Int, String, [String: String]) -> Void)?

    private func handleBatch() {
        let lines = String(decoding: requestBody ?? Data(), as: UTF8.self).components(separatedBy: "\r\n")
        let requests = lines.filter { $0.hasPrefix("GET ") }
        guard request.httpMethod == "POST", (2...10).contains(requests.count) else {
            respond(status: 400, payload: "{}")
            return
        }
        var body = ""
        for line in requests {
            let path = line.split(separator: " ")[1]
            var inner = URLRequest(url: URL(string: "https://gmail.googleapis.com" + path)!)
            inner.setValue(request.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
            let fixture = GmailFixture(request: inner, cachedResponse: nil, client: nil)
            fixture.capture = { status, payload, headers in
                body += "--fixture\r\nContent-Type: application/http\r\n\r\nHTTP/1.1 \(status) Response\r\n"
                for (key, value) in headers { body += "\(key): \(value)\r\n" }
                body += "Content-Type: application/json\r\n\r\n" + payload + "\r\n"
            }
            fixture.startLoading()
        }
        respond(status: 200, payload: body + "--fixture--\r\n", headers: ["Content-Type": "multipart/mixed; boundary=\"fixture\""])
    }

    private func handleLabelChange(threadID: String) {
        let expected: [String: [String]]
        switch threadID {
        case "archive", "read-only": expected = ["removeLabelIds": ["INBOX"]]
        case "read", "deleted": expected = ["removeLabelIds": ["UNREAD"]]
        case "unread": expected = ["addLabelIds": ["UNREAD"]]
        default: expected = [:]
        }
        guard request.httpMethod == "POST", request.value(forHTTPHeaderField: "Content-Type") == "application/json",
              let body = requestBody, let change = try? JSONDecoder().decode([String: [String]].self, from: body),
              !expected.isEmpty, change == expected else {
            respond(status: 400, payload: #"{"error":"Invalid label change"}"#)
            return
        }
        switch threadID {
        case "read-only":
            respond(status: 403, payload: #"{"error":{"details":[{"reason":"ACCESS_TOKEN_SCOPE_INSUFFICIENT"}]}}"#)
        case "deleted":
            respond(status: 404, payload: "{}")
        default:
            respond(status: 200, payload: #"{"id":"\#(threadID)"}"#)
        }
    }

    private func handleSubmission() {
        struct Submission: Decodable { let threadId: String?; let raw: String }
        guard request.httpMethod == "POST", let body = requestBody,
              let submission = try? JSONDecoder().decode(Submission.self, from: body),
              let raw = Data(base64URL: submission.raw),
              let mime = String(data: raw, encoding: .utf8),
              mime.contains("From: courrier@example.test\r\n") else {
            respond(status: 400, payload: #"{"error":"Invalid submission fixture"}"#)
            return
        }
        if mime.contains("To: fichiers@example.test\r\n") {
            handleAttachmentSubmission(mime, threadID: submission.threadId)
            return
        }
        if submission.threadId == nil, mime.contains("Content-Type: message/rfc822") {
            let untitled = mime.contains("To: sans-objet@example.test\r\n")
            let recipient = untitled ? "sans-objet@example.test" : "ami@example.test"
            let subject = untitled ? "" : "=?UTF-8?B?\(Data("À relire".utf8).base64EncodedString())?="
            let quote = "Forwarded message\r\nFrom: Camille <camille@example.test>\r\nSubject: Réunion de novembre\r\n\r\nCafé à 5 €"
            let encodedQuote = Data(quote.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
            guard mime.contains("To: \(recipient)\r\n"),
                  mime.contains("\r\nSubject: \(subject)\r\n"),
                  !mime.contains("\r\nIn-Reply-To:"),
                  !mime.contains("\r\nReferences:"),
                  mime.contains("\r\n\r\n\(encodedQuote)\r\n"),
                  mime.contains("Contenu original.") else {
                respond(status: 400, payload: #"{"error":"Invalid forward with changed subject"}"#)
                return
            }
            respond(status: 200, payload: #"{"id":"sent-forward-edited","threadId":"forward-thread"}"#)
            return
        }
        if submission.threadId == nil {
            let subject = Data("Rendez-vous à Paris".utf8).base64EncodedString()
            let note = Data("Bonjour,\r\nÀ bientôt !".utf8).base64EncodedString()
            guard (try? JSONDecoder().decode([String: String].self, from: body)) == ["raw": submission.raw],
                  mime.contains("To: nouveau@example.test\r\n"),
                  mime.contains("Subject: =?UTF-8?B?\(subject)?=\r\n"),
                  !mime.contains("\r\nIn-Reply-To:"),
                  !mime.contains("\r\nReferences:"),
                  mime.hasSuffix("\r\n\r\n\(note)\r\n") else {
                respond(status: 400, payload: #"{"error":"Invalid new message fixture"}"#)
                return
            }
            respond(status: 200, payload: #"{"id":"sent-new","threadId":"new-thread"}"#)
            return
        }
        guard submission.threadId == "thread",
              mime.contains("Subject: =?UTF-8?B?\(Data("Réunion de novembre".utf8).base64EncodedString())?=\r\n"),
              mime.contains("In-Reply-To: <chosen@example.test>\r\n"),
              mime.contains("References: <root@example.test>\r\n <previous@example.test>\r\n <chosen@example.test>\r\n")
        else {
            respond(status: 400, payload: #"{"error":"Invalid submission fixture"}"#)
            return
        }
        if mime.contains("To: incertain@example.test\r\n") {
            respond(status: 503, payload: "{}")
        } else if mime.contains("To: atelier@example.test,\r\n nora@example.test\r\nCc: lou@example.test\r\nBcc: prive@example.test\r\n"),
                  !mime.contains("blind@example.test") {
            respond(status: 200, payload: #"{"id":"sent-group","threadId":"thread"}"#)
        } else if mime.contains("To: atelier@example.test\r\n"),
                  mime.hasSuffix(Data("Réponse depuis Courrier".utf8).base64EncodedString() + "\r\n") {
            respond(status: 200, payload: #"{"id":"sent-reply","threadId":"thread"}"#)
        } else if mime.contains("To: ami@example.test,\r\n autre@example.test\r\n"),
                  mime.contains("Content-Type: message/rfc822"),
                  mime.contains("Contenu original."),
                  !mime.contains("Bcc:"),
                  !mime.contains("silent@example.test") {
            respond(status: 200, payload: #"{"id":"sent-forward","threadId":"thread"}"#)
        } else {
            respond(status: 400, payload: #"{"error":"Unexpected MIME content"}"#)
        }
    }

    private func handleAttachmentSubmission(_ mime: String, threadID: String?) {
        let boundaryHeader = "Content-Type: multipart/mixed; boundary=\""
        let boundary = mime.range(of: boundaryHeader).map { mime[$0.upperBound...].prefix { $0 != "\"" } }
        let parts = boundary.map { mime.components(separatedBy: "--\($0)") } ?? []
        let note = threadID == nil ? Data("Voici les documents.".utf8).base64EncodedString() : ""
        let base64 = Data(0...127).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
        let validThread = threadID == nil
            ? !mime.contains("\r\nIn-Reply-To:") && mime.contains("Subject: Documents\r\n")
            : threadID == "thread" && mime.contains("In-Reply-To: <chosen@example.test>\r\n")
                && mime.contains("References: <root@example.test>\r\n <previous@example.test>\r\n <chosen@example.test>\r\n")
        guard validThread, parts.count == 5,
              parts[1].contains("Content-Type: text/plain; charset=UTF-8"), parts[1].hasSuffix("\r\n\r\n\(note)\r\n"),
              parts[2].contains("filename*=UTF-8''Pi%C3%A8ce%20%22jointe%22.bin\r\n"), parts[2].hasSuffix("\r\n\r\n\(base64)\r\n"),
              parts[3].contains("Content-Type: text/plain\r\n"), parts[3].contains("filename=\"vide.txt\"\r\n"),
              parts[3].hasSuffix("\r\n\r\n\r\n"), parts[4] == "--\r\n" else {
            respond(status: 400, payload: #"{"error":"Invalid attachment submission fixture"}"#)
            return
        }
        respond(status: 200, payload: #"{"id":"sent-attachments","threadId":"\#(threadID ?? "new-thread")"}"#)
    }

    private var requestBody: Data? {
        request.httpBody ?? request.httpBodyStream.flatMap { stream -> Data? in
            stream.open()
            defer { stream.close() }
            var content = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                content.append(contentsOf: buffer.prefix(count))
            }
            return content
        }
    }

    private func respond(status: Int, payload: String, headers: [String: String]? = nil) {
        if let capture {
            capture(status, payload, headers ?? [:])
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
