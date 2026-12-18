import AppKit
import os
import ServiceManagement
import UserNotifications

@MainActor
enum BackgroundMailService {
    static let identifier = CourrierProfile.identifier + ".notifications"
    static let interval: TimeInterval = 30 * 60

    private enum Command: String { case status, register, unregister }

    private static let helper = Bundle.main.bundleURL
        .appending(path: "Contents/Library/LoginItems/Courrier Notifications.app")

    static var status: SMAppService.Status {
        guard let result = try? run(.status) else { return .notFound }
        return SMAppService.Status(rawValue: Int(result)) ?? .notFound
    }

    static func enable(using auth: GoogleAuth) throws {
        try updateKeychain(using: auth)
        do {
            _ = try run(.register)
        } catch {
            if status != .enabled && status != .requiresApproval {
                try GoogleAuth.removeNotificationAccess()
                throw error
            }
        }
        startIfEnabled()
    }

    static func updateAccess(using auth: GoogleAuth) throws {
        try updateKeychain(using: auth)
        startIfEnabled()
    }

    static func migrateLoginItem(using auth: GoogleAuth) throws {
        // The preview registered the nested helper. Its ad-hoc hash was pinned by launchd.
        let legacy = SMAppService.loginItem(identifier: identifier)
        guard legacy.status == .enabled else { return }
        try legacy.unregister()
        try enable(using: auth)
    }

    private static func updateKeychain(using auth: GoogleAuth) throws {
        guard let revision = Bundle.main.object(forInfoDictionaryKey: "CourrierNotificationRevision") as? String,
              FileManager.default.fileExists(atPath: helper.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        try auth.grantNotificationAccess(to: helper, revision: revision)
    }

    private static func startIfEnabled() {
        guard status == .enabled,
              NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = true
        NSWorkspace.shared.openApplication(at: helper, configuration: configuration)
    }

    private static func run(_ command: Command) throws -> Int32 {
        let executable = helper.appending(path: "Contents/MacOS/CourrierNotify")
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--notification-service", command.rawValue]
        try process.run()
        process.waitUntilExit()
        let result = process.terminationStatus
        guard process.terminationReason == .exit, result < 64 else {
            throw BackgroundMailError.registration
        }
        return result
    }

    static func runHelper() {
        let arguments = CommandLine.arguments
        guard arguments.count == 3, arguments[1] == "--notification-service" else {
            BackgroundMail.run()
            return
        }
        guard let command = Command(rawValue: arguments[2]) else { exit(64) }
        let service = SMAppService.mainApp
        do {
            switch command {
            case .status: exit(Int32(service.status.rawValue))
            case .register: try service.register()
            case .unregister: try service.unregister()
            }
        } catch {
            Logger(subsystem: identifier, category: "Service").error("Échec du réglage d’ouverture : \(error.localizedDescription, privacy: .public)")
            exit(64)
        }
    }

    static func disable() throws {
        if status == .enabled || status == .requiresApproval {
            _ = try run(.unregister)
        }
        try GoogleAuth.removeNotificationAccess()
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: identifier) {
            app.terminate()
        }
        try NotificationCheckpoint.remove()
    }

    static func openLoginItemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

private enum BackgroundMailError: LocalizedError {
    case registration

    var errorDescription: String? { "macOS n’a pas pu modifier l’ouverture automatique de Courrier Notifications." }
}

private struct NotificationCheckpoint: Codable {
    static let location = URL.applicationSupportDirectory
        .appending(path: CourrierProfile.identifier, directoryHint: .isDirectory)
        .appending(path: "notification-checkpoint.json")

    let account: String
    let cursor: String
    var processed: Set<String> = []

    static func load(for account: String) throws -> Self? {
        do {
            let saved = try JSONDecoder().decode(Self.self, from: Data(contentsOf: location))
            return saved.account == account ? saved : nil
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    static func remove() throws {
        do { try FileManager.default.removeItem(at: location) }
        catch CocoaError.fileNoSuchFile {}
    }

    func save() throws {
        try FileManager.default.createDirectory(at: Self.location.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: Self.location, options: .atomic)
    }
}

@MainActor
final class BackgroundMail: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private let log = Logger(subsystem: BackgroundMailService.identifier, category: "Gmail")
    private var monitoring: Task<Void, Never>?

    static func run() {
        let app = NSApplication.shared
        let delegate = BackgroundMail()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        center.delegate = self
        monitoring = Task { await monitor() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitoring?.cancel()
    }

    private func monitor() async {
        let clock = ContinuousClock()
        let interval = Duration.seconds(BackgroundMailService.interval)
        while !Task.isCancelled {
            let nextCheck = clock.now + interval
            do {
                let settings = await center.notificationSettings()
                if settings.authorizationStatus == .notDetermined {
                    if try await center.requestAuthorization(options: [.alert, .sound]) { try await checkMail() }
                } else if settings.authorizationStatus == .authorized {
                    try await checkMail()
                }
            } catch is CancellationError {
                if Task.isCancelled { return }
            } catch {
                log.error("Échec de la vérification Gmail : \(error.localizedDescription, privacy: .private)")
            }
            let deadline = max(nextCheck, clock.now)
            do { try await clock.sleep(until: deadline, tolerance: .seconds(5)) }
            catch { return }
        }
    }

    private func checkMail() async throws {
        let auth = GoogleAuth()
        guard try auth.restoreForNotifications(), let account = auth.cacheKey else { return }
        do {
            try await checkMail(GmailClient(token: auth.token()), account: account)
        } catch GmailError.status(401) {
            try await checkMail(GmailClient(token: auth.token(forceRefresh: true)), account: account)
        }
    }

    private func checkMail(_ gmail: GmailClient, account: String) async throws {
        if var checkpoint = try NotificationCheckpoint.load(for: account) {
            let arrivals: (ids: [String], cursor: String)
            do {
                arrivals = try await gmail.inboxArrivals(since: checkpoint.cursor)
            } catch GmailError.status(404) {
                try await establishBaseline(using: gmail, account: account)
                return
            }
            for id in arrivals.ids where !checkpoint.processed.contains(id) {
                if let mail = try await gmail.incomingMail(id) {
                    try await deliver(mail, account: account)
                }
                checkpoint.processed.insert(id)
                try checkpoint.save()
            }
            try NotificationCheckpoint(account: account, cursor: arrivals.cursor).save()
            log.info("Vérification Gmail terminée")
        } else {
            try await establishBaseline(using: gmail, account: account)
        }
    }

    private func establishBaseline(using gmail: GmailClient, account: String) async throws {
        let profile = try await gmail.mailboxProfile()
        try Task.checkCancellation()
        guard ConversationCache.accountKey(email: profile.emailAddress) == account else { throw SignInError.expired }
        try NotificationCheckpoint(account: account, cursor: profile.historyId).save()
        log.info("Point de départ Gmail enregistré")
    }

    private func deliver(_ mail: IncomingMail, account: String) async throws {
        try Task.checkCancellation()
        let active = GoogleAuth()
        guard try active.restoreForNotifications(), active.cacheKey == account else { throw CancellationError() }

        let id = "\(account).\(mail.id)"
        // A crash between delivery and checkpointing must not repost a still-visible notification.
        guard !(await center.deliveredNotifications()).contains(where: { $0.request.identifier == id }) else { return }
        try Task.checkCancellation()
        let content = UNMutableNotificationContent()
        content.title = mail.sender
        content.body = mail.subject
        content.sound = .default
        try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        log.info("Notification acceptée par macOS")
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            let app = (0..<4).reduce(Bundle.main.bundleURL) { url, _ in url.deletingLastPathComponent() }
            NSWorkspace.shared.open(app)
            completionHandler()
        }
    }
}
