import AppKit
import CryptoKit
import Foundation
import LocalAuthentication
import Network
import Security

enum SignInError: LocalizedError {
    case desktopCredentials, browser, timeout, refused, token, expired

    var errorDescription: String? {
        switch self {
        case .desktopCredentials: "Sélectionne le fichier JSON d’un client OAuth Google de type Application de bureau."
        case .browser: "Impossible d’ouvrir la page de connexion dans ton navigateur."
        case .timeout: "La connexion a expiré. Relance-la depuis Courrier."
        case .refused: "Google n’a pas autorisé la lecture des mails."
        case .token: "Google n’a pas accepté la connexion. Vérifie le client OAuth et réessaie."
        case .expired: "L’autorisation a expiré. Reconnecte ton compte Gmail."
        }
    }
}

enum KeychainFailure: LocalizedError {
    case access(action: String, status: OSStatus)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .access(let action, let status):
            "Le trousseau macOS a refusé \(action) (code \(status))."
        case .unreadable:
            "Les données de connexion dans le trousseau sont illisibles. Reconnecte Gmail."
        }
    }
}

struct GoogleCredentials: Codable, Sendable {
    let clientID: String
    let clientSecret: String?

    static var packagedURL: URL? {
        Bundle.main.url(forResource: "GoogleOAuthClient", withExtension: "json")
    }

    enum CodingKeys: String, CodingKey {
        case clientID = "client_id"
        case clientSecret = "client_secret"
    }

    static func read(from url: URL) throws -> Self {
        struct Download: Decodable { let installed: GoogleCredentials }
        guard let data = try? Data(contentsOf: url),
              let download = try? JSONDecoder().decode(Download.self, from: data),
              download.installed.clientID.hasSuffix(".apps.googleusercontent.com") else {
            throw SignInError.desktopCredentials
        }
        return download.installed
    }
}

struct GoogleUserProfile: Decodable {
    let name: String?
    let picture: String?

    var displayName: String? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return name
    }

    var photoURL: URL? {
        guard let picture, let url = URL(string: picture), url.scheme == "https", url.host != nil else { return nil }
        return url
    }
}

@MainActor
protocol MailAuthorization {
    var cacheKey: String? { get }
    var accountEmail: String? { get }
    var canModify: Bool { get }
    var canSend: Bool { get }
    func restore() async throws -> Bool
    func connect(credentials: GoogleCredentials?) async throws -> String?
    func disconnect() throws
    func remember(email: String) async throws
    func token(forceRefresh: Bool) async throws -> String
    func userProfile() async -> GoogleUserProfile?
}

extension MailAuthorization {
    var accountEmail: String? { nil }
    func userProfile() async -> GoogleUserProfile? { nil }
}

@MainActor
final class GoogleAuth: MailAuthorization {
    private static let readScope = "https://www.googleapis.com/auth/gmail.readonly"
    private static let sendScope = "https://www.googleapis.com/auth/gmail.send"
    private static let modifyScope = "https://www.googleapis.com/auth/gmail.modify"
    private static let profileScope = "https://www.googleapis.com/auth/userinfo.profile"
    private var access: (token: String, expires: Date)?
    private var account: Account?
    private var authorizationID = UUID()

    var cacheKey: String? { account?.cacheKey }
    var accountEmail: String? { account?.email }

    func remember(email: String) async throws {
        guard var current = account else { throw SignInError.expired }
        current.cacheKey = ConversationCache.accountKey(email: email)
        current.email = email
        account = current
        try await current.save()
    }

    var canModify: Bool { account?.modifyGranted == true }
    var canSend: Bool { canModify || account?.sendGranted == true }

    func restore() async throws -> Bool {
        account = try await Account.load()
        return account != nil
    }

    func disconnect() throws {
        try Account.remove()
        authorizationID = UUID()
        account = nil
        access = nil
    }

    func restoreForNotifications() throws -> Bool {
        account = try Account.loadForNotifications()
        return account?.cacheKey != nil
    }

    func grantNotificationAccess(to helper: URL, revision: String) throws {
        guard let account, account.cacheKey != nil else { throw SignInError.expired }
        try account.saveForNotifications(helper: helper, revision: revision)
    }

    static func removeNotificationAccess() throws {
        try Account.removeNotificationAccess()
    }

    func connect(credentials supplied: GoogleCredentials? = nil) async throws -> String? {
        guard let credentials = supplied ?? account?.credentials else { throw SignInError.expired }
        let requestedScopes = [Self.readScope, Self.sendScope, Self.modifyScope, "openid", Self.profileScope]
            .joined(separator: " ")
        let state = Self.randomToken()
        let verifier = Self.randomToken()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let callback = try OAuthCallback(state: state)
        let result = try await callback.authorize { redirect in
            var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
            url.queryItems = [
                .init(name: "client_id", value: credentials.clientID),
                .init(name: "redirect_uri", value: redirect),
                .init(name: "response_type", value: "code"),
                .init(name: "scope", value: requestedScopes),
                .init(name: "access_type", value: "offline"),
                .init(name: "prompt", value: "consent"),
                .init(name: "state", value: state),
                .init(name: "code_challenge", value: challenge),
                .init(name: "code_challenge_method", value: "S256")
            ]
            return NSWorkspace.shared.open(url.url!)
        }
        let tokens = try await exchange(credentials: credentials, fields: [
            "grant_type": "authorization_code",
            "code": result.code,
            "redirect_uri": result.redirect,
            "code_verifier": verifier
        ])
        guard let refreshToken = tokens.refresh_token else { throw SignInError.token }
        let scopes = (tokens.scope ?? requestedScopes).split(separator: " ")
        let modifyGranted = scopes.contains(Substring(Self.modifyScope))
        guard modifyGranted || scopes.contains(Substring(Self.readScope)) else {
            throw SignInError.refused
        }
        try Task.checkCancellation()
        let authorized = Account(
            credentials: credentials, refreshToken: refreshToken,
            sendGranted: scopes.contains(Substring(Self.sendScope)), modifyGranted: modifyGranted,
            profileGranted: scopes.contains(Substring(Self.profileScope)) || scopes.contains("profile")
        )
        authorizationID = UUID()
        account = authorized
        cache(tokens)
        NSApp.activate()
        do {
            try await authorized.save()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func userProfile() async -> GoogleUserProfile? {
        guard account?.profileGranted == true, let token = try? await token() else { return nil }
        var request = URLRequest(url: URL(string: "https://openidconnect.googleapis.com/v1/userinfo")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.ephemeralMailSession.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(GoogleUserProfile.self, from: data)
    }

    func token(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh, let access, access.expires.timeIntervalSinceNow > 60 {
            return access.token
        }
        guard let account else { throw SignInError.expired }
        let currentAuthorizationID = authorizationID
        do {
            let tokens = try await exchange(credentials: account.credentials, fields: [
                "grant_type": "refresh_token",
                "refresh_token": account.refreshToken
            ])
            guard currentAuthorizationID == authorizationID else { throw CancellationError() }
            cache(tokens)
            return tokens.access_token
        } catch SignInError.expired {
            guard currentAuthorizationID == authorizationID else { throw CancellationError() }
            access = nil
            throw SignInError.expired
        }
    }

    private func cache(_ tokens: Tokens) {
        access = (tokens.access_token, Date().addingTimeInterval(TimeInterval(tokens.expires_in)))
    }

    private func exchange(credentials: GoogleCredentials, fields: [String: String]) async throws -> Tokens {
        var parameters = fields
        parameters["client_id"] = credentials.clientID
        parameters["client_secret"] = credentials.clientSecret
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let form = parameters.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: unreserved)!)"
        }.joined(separator: "&")

        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(form.utf8)
        let (data, response) = try await URLSession.ephemeralMailSession.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            let error = try? JSONDecoder().decode(TokenFailure.self, from: data)
            if error?.error == "invalid_grant", fields["grant_type"] == "refresh_token" {
                throw SignInError.expired
            }
            throw SignInError.token
        }
        return try JSONDecoder().decode(Tokens.self, from: data)
    }

    private static func randomToken() -> String {
        var rng = SystemRandomNumberGenerator()
        return Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &rng) }).base64URL
    }

    private struct Tokens: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token: String?
        let scope: String?
    }

    private struct TokenFailure: Decodable {
        let error: String
    }

    private struct Account: Codable, Sendable {
        let credentials: GoogleCredentials
        let refreshToken: String
        // Older keychain entries may omit these permissions.
        let sendGranted: Bool?
        let modifyGranted: Bool?
        let profileGranted: Bool?
        var cacheKey: String?
        var email: String?

        private static var keychainQuery: [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: CourrierProfile.identifier,
                kSecAttrAccount as String: "gmail"
            ]
        }

        static func load() async throws -> Account? {
            var query = keychainQuery
            query[kSecReturnData as String] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess else {
                throw KeychainFailure.access(action: "la lecture de la connexion", status: status)
            }
            guard let data = result as? Data, let account = try? JSONDecoder().decode(Self.self, from: data) else {
                throw KeychainFailure.unreadable
            }
            return account
        }

        func save() async throws {
            let data = try JSONEncoder().encode(self)
            let values = [kSecValueData as String: data]
            var status = SecItemUpdate(Self.keychainQuery as CFDictionary, values as CFDictionary)
            if status == errSecItemNotFound {
                var query = Self.keychainQuery
                query[kSecValueData as String] = data
                status = SecItemAdd(query as CFDictionary, nil)
                if status == errSecDuplicateItem {
                    status = SecItemUpdate(Self.keychainQuery as CFDictionary, values as CFDictionary)
                }
            }
            guard status == errSecSuccess else {
                throw KeychainFailure.access(action: "l’enregistrement de la connexion", status: status)
            }
        }

        static func remove() throws {
            let status = SecItemDelete(keychainQuery as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw KeychainFailure.access(action: "la suppression de la connexion", status: status)
            }
        }

        private static var notificationQuery: [String: Any] {
            keychainQuery.merging([kSecAttrAccount as String: "gmail-notifications"]) { _, replacement in replacement }
        }

        static func loadForNotifications() throws -> Account? {
            var query = notificationQuery
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
            query[kSecReturnData as String] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            try checkNotificationAccess(status, action: "la lecture de la connexion en arrière-plan")
            guard let data = result as? Data, let account = try? JSONDecoder().decode(Self.self, from: data) else {
                throw KeychainFailure.unreadable
            }
            return account
        }

        func saveForNotifications(helper: URL, revision: String) throws {
            let revision = Data(revision.utf8)
            let data = try JSONEncoder().encode(self)
            var query = Self.notificationQuery
            query[kSecReturnAttributes as String] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            let action = "l’autorisation de Courrier Notifications"
            if status == errSecSuccess {
                let attributes = result as? [String: Any]
                if attributes?[kSecAttrGeneric as String] as? Data == revision {
                    try Self.checkNotificationAccess(
                        SecItemUpdate(Self.notificationQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary),
                        action: action
                    )
                    return
                }
                // Replace the access list if the helper's signing identity changes.
                try Self.removeNotificationAccess()
            } else if status != errSecItemNotFound {
                try Self.checkNotificationAccess(status, action: action)
            }

            var app: SecTrustedApplication?
            try Self.checkNotificationAccess(SecTrustedApplicationCreateFromPath(nil, &app), action: action)
            var agent: SecTrustedApplication?
            let trustStatus = helper.path.withCString { SecTrustedApplicationCreateFromPath($0, &agent) }
            try Self.checkNotificationAccess(trustStatus, action: action)
            guard let app, let agent else { throw KeychainFailure.unreadable }
            var access: SecAccess?
            try Self.checkNotificationAccess(
                SecAccessCreate("Courrier Notifications" as CFString, [app, agent] as CFArray, &access),
                action: action
            )
            guard let access else { throw KeychainFailure.unreadable }
            var item = Self.notificationQuery
            item[kSecValueData as String] = data
            item[kSecAttrGeneric as String] = revision
            item[kSecAttrLabel as String] = "Courrier Notifications"
            item[kSecAttrAccess as String] = access
            try Self.checkNotificationAccess(SecItemAdd(item as CFDictionary, nil), action: action)
        }

        static func removeNotificationAccess() throws {
            let status = SecItemDelete(notificationQuery as CFDictionary)
            if status != errSecItemNotFound {
                try checkNotificationAccess(status, action: "le retrait de l’accès de Courrier Notifications")
            }
        }

        private static func checkNotificationAccess(_ status: OSStatus, action: String) throws {
            guard status == errSecSuccess else { throw KeychainFailure.access(action: action, status: status) }
        }
    }
}

@MainActor
final class OAuthCallback {
    typealias Grant = (code: String, redirect: String)

    private let listener: NWListener
    private let state: String
    private var continuation: CheckedContinuation<Grant, Error>?
    private var acceptedCallback = false

    init(state: String) throws {
        self.state = state
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func authorize(openBrowser: @escaping (String) -> Bool) async throws -> Grant {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                listener.stateUpdateHandler = { [weak self] status in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        switch status {
                        case .ready:
                            if let redirect = self.redirect, !openBrowser(redirect) {
                                self.finish(.failure(SignInError.browser))
                            }
                        case .failed(let error):
                            self.finish(.failure(error))
                        default:
                            break
                        }
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    MainActor.assumeIsolated {
                        guard let self else { connection.cancel(); return }
                        connection.start(queue: .main)
                        self.receive(connection, buffer: Data())
                    }
                }
                listener.start(queue: .main)
                DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self] in
                    self?.finish(.failure(SignInError.timeout))
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private var redirect: String? { listener.port.map { "http://127.0.0.1:\($0.rawValue)/" } }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, ended, error in
            MainActor.assumeIsolated {
                guard let self, self.continuation != nil, error == nil else { connection.cancel(); return }
                let received = buffer + (data ?? Data())
                if received.count > 16_384 {
                    self.respond(connection, status: "400 Bad Request", message: "Requête invalide.")
                } else if received.range(of: Data("\r\n\r\n".utf8)) != nil {
                    self.handle(connection, request: String(decoding: received, as: UTF8.self))
                } else if ended {
                    connection.cancel()
                } else {
                    self.receive(connection, buffer: received)
                }
            }
        }
    }

    private func handle(_ connection: NWConnection, request: String) {
        let line = request.components(separatedBy: "\r\n").first?.split(separator: " ") ?? []
        guard !acceptedCallback, line.count == 3, line[0] == "GET",
              line[1].hasPrefix("/?"),
              let query = URLComponents(string: String(line[1]))?.queryItems,
              query.filter({ $0.name == "state" }).map(\.value) == [state],
              let redirect else {
            respond(connection, status: "400 Bad Request", message: "Retour de connexion invalide.")
            return
        }
        let code = query.first { $0.name == "code" }?.value
        guard let code, !code.isEmpty else {
            if query.contains(where: { $0.name == "error" }) {
                acceptedCallback = true
                respond(connection, status: "200 OK", message: "Connexion annulée. Tu peux revenir dans Courrier.")
                finish(.failure(SignInError.refused))
            } else {
                respond(connection, status: "400 Bad Request", message: "Code de connexion manquant.")
            }
            return
        }
        acceptedCallback = true
        respond(connection, status: "200 OK", message: "Tu peux revenir dans Courrier.")
        finish(.success((code, redirect)))
    }

    private func respond(_ connection: NWConnection, status: String, message: String) {
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\n"
            + "Content-Length: \(message.utf8.count)\r\nConnection: close\r\nCache-Control: no-store\r\n"
            + "Referrer-Policy: no-referrer\r\n\r\n\(message)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }

    private func finish(_ result: Result<Grant, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        listener.cancel()
        continuation.resume(with: result)
    }
}
