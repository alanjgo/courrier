import Observation
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

enum LogoDomain {
    private static let excludedDomains: Set<String> = [
        "aol.com", "free.fr", "gmail.com", "gmx.com", "gmx.de", "gmx.fr", "gmx.net", "googlemail.com",
        "hotmail.com", "hotmail.fr", "icloud.com", "laposte.net", "live.com", "live.fr", "mac.com", "mail.com",
        "me.com", "msn.com", "orange.fr", "outlook.com", "outlook.fr", "pm.me", "proton.me", "protonmail.com",
        "protonmail.ch", "sfr.fr", "tuta.com", "tutanota.com", "wanadoo.fr", "yahoo.com", "yahoo.co.uk", "yahoo.fr",
        "yandex.com", "yandex.ru", "ymail.com", "example.com", "example.net", "example.org"
    ]
    private static let excludedSuffixes: Set<String> = ["example", "internal", "invalid", "local", "localhost", "test"]

    static func fromHeader(_ header: String?) -> String? {
        let domains = Set(MailAddress.fromHeader(header).compactMap { address in
            address.split(separator: "@").last?.lowercased()
        })
        guard domains.count == 1, let domain = domains.first, isEligible(domain) else { return nil }
        return domain
    }

    fileprivate static func isEligible(_ domain: String) -> Bool {
        guard MailAddress.valid("a@\(domain)"), let suffix = domain.split(separator: ".").last,
              !suffix.allSatisfy(\.isNumber), !excludedSuffixes.contains(String(suffix)) else { return false }
        return !excludedDomains.contains { domain == $0 || domain.hasSuffix(".\($0)") }
    }
}

@MainActor
@Observable
final class DomainLogoService {
    static let keyPreference = "logoDevPublishableKey"
    static let shared = DomainLogoService(session: {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = URLCache(memoryCapacity: 4 * 1024 * 1024, diskCapacity: 0, directory: nil)
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        return URLSession(configuration: configuration)
    }())

    private let session: URLSession
    private let images = NSCache<NSURL, NSImage>()
    private var cacheRevision = 0
    @ObservationIgnored private var inFlight: [URL: Task<NSImage?, Never>] = [:]

    init(session: URLSession) {
        self.session = session
        images.countLimit = 512
    }

    nonisolated static func isPublishableKey(_ key: String) -> Bool {
        key.hasPrefix("pk_") && key.count > 3 && !key.contains(where: \.isWhitespace)
    }

    // An empty preference disables logos. Invalid input must leave the saved key untouched.
    nonisolated static func keyForSaving(_ draft: String) -> String? {
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty || isPublishableKey(key) ? key : nil
    }

    nonisolated static func imageURL(domain: String, key: String) -> URL? {
        guard !CommandLine.arguments.contains("--demo"), isPublishableKey(key), LogoDomain.isEligible(domain) else { return nil }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "img.logo.dev"
        url.path = "/\(domain)"
        url.queryItems = [
            URLQueryItem(name: "token", value: key),
            URLQueryItem(name: "size", value: "48"),
            URLQueryItem(name: "format", value: "png"),
            URLQueryItem(name: "fallback", value: "404")
        ]
        return url.url
    }

    func cachedImage(at url: URL) -> NSImage? {
        // SwiftUI observes insertions even though NSCache itself is not observable.
        _ = cacheRevision
        return images.object(forKey: url as NSURL)
    }

    func image(at url: URL) async -> NSImage? {
        if let image = cachedImage(at: url) { return image }
        if let request = inFlight[url] { return await request.value }
        let request = Task<NSImage?, Never> { [session] in
            guard let (data, response) = try? await session.data(from: url),
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.mimeType == "image/png" else { return nil }
            return NSImage(data: data)
        }
        inFlight[url] = request
        defer { inFlight[url] = nil }
        guard let image = await request.value else { return nil }
        images.setObject(image, forKey: url as NSURL)
        cacheRevision += 1
        return image
    }
}

struct DomainLogoImage: View {
    let url: URL
    @ViewState private var image: NSImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image { Image(nsImage: image).resizable().scaledToFit() }
            }
            .task {
                let logo = await DomainLogoService.shared.image(at: url)
                if !Task.isCancelled { image = logo }
            }
            .accessibilityHidden(true)
    }
}

struct DomainLogoSettings: View {
    @Binding var savedKey: String
    @ViewState private var draft = ""

    private var key: String? { DomainLogoService.keyForSaving(draft) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Pour afficher les logos, Courrier transmet uniquement le domaine des correspondants à Logo.dev.")
                .foregroundStyle(.secondary)
            keyEditor
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                Text("Comment activer les logos dans Courrier ?")
                    .font(CourrierFont.custom(.semibold, size: 16, relativeTo: .headline))
                    .accessibilityAddTraits(.isHeader)
                step(1, "Connecte-toi à [Logo.dev](https://www.logo.dev/dashboard/api-keys) ou crée un compte. Dans **API keys**, clique sur **Create API keys**.")
                step(2, "Laisse **Allowed domains only** désactivé. Copie la clé publique **Publishable key** (pk_…), jamais la clé secrète (sk_…).")
                step(3, "Colle la clé ci-dessus et clique sur **Enregistrer**.")
            }
        }
        .font(CourrierFont.custom(size: 14))
        .lineSpacing(2)
        .onAppear { draft = savedKey }
    }

    private var keyEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Clé API publique Logo.dev")
                    .font(CourrierFont.custom(.medium, size: 14))
                Spacer()
                if savedKey.isEmpty && key == savedKey {
                    Text("Logos désactivés").foregroundStyle(.secondary)
                }
            }
            .font(CourrierFont.body)

            HStack(spacing: 12) {
                TextField("Clé API publique Logo.dev", text: $draft, prompt: Text("pk_…"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                Button(key == "" && !savedKey.isEmpty ? "Désactiver" : "Enregistrer") {
                    guard let key else { return }
                    savedKey = key
                    draft = key
                }
                .keyboardShortcut(.defaultAction)
                .disabled(key == nil || key == savedKey)
            }
            .controlSize(.large)

            if key == nil {
                Text("Utilise une clé publique qui commence par pk_ et ne contient aucun espace.")
                    .font(CourrierFont.body)
                    .foregroundStyle(.red)
            } else if !savedKey.isEmpty {
                Text("Pour masquer les logos, vide le champ et clique sur « Désactiver ».")
                    .font(CourrierFont.body)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func step(_ number: Int, _ instruction: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number).")
                .font(CourrierFont.custom(.semibold, size: 14))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Text(instruction)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
