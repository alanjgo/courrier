import Foundation
import CryptoKit

struct ConversationCache {
    static let pageSize = 50
    static let directory = URL.cachesDirectory.appending(path: "local.courrier.community")
    let directory: URL
    init(directory: URL = Self.directory) { self.directory = directory }

    struct Snapshot: Codable {
        let conversations: [Conversation]
        let historyID: String
        let nextPageToken: String?
        let rebasePagination: Bool
        let logoDomainsResolved: Bool?
    }

    static func accountKey(email: String) -> String {
        SHA256.hash(data: Data(email.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func file(_ account: String, _ folder: MailFolder) -> URL {
        directory.appending(path: account).appending(path: folder.rawValue + ".json")
    }

    func read(account: String, folder: MailFolder) -> Snapshot? {
        guard let data = try? Data(contentsOf: file(account, folder)),
              let saved = try? JSONDecoder().decode(Snapshot.self, from: data),
              !saved.historyID.isEmpty, saved.conversations.count <= Self.pageSize,
              Set(saved.conversations.map(\.id)).count == saved.conversations.count else { return nil }
        return saved
    }

    func readRecipients(account: String) -> [RecipientContact] {
        guard let data = try? Data(contentsOf: recipientFile(account)) else { return [] }
        return (try? JSONDecoder().decode([RecipientContact].self, from: data)) ?? []
    }

    func saveRecipients(_ contacts: [RecipientContact], account: String) throws {
        let target = recipientFile(account)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(contacts).write(to: target, options: .atomic)
    }

    private func recipientFile(_ account: String) -> URL {
        directory.appending(path: account).appending(path: "recipients.json")
    }

    func save(_ conversations: [Conversation], account: String, folder: MailFolder, historyID: String,
              nextPageToken: String?, rebasePagination: Bool, logoDomainsResolved: Bool = true) throws {
        let target = file(account, folder)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let truncated = conversations.count > Self.pageSize
        // When truncating, resume from the head and skip cached IDs to avoid gaps.
        let saved = Snapshot(conversations: Array(conversations.prefix(Self.pageSize)), historyID: historyID,
                             nextPageToken: nextPageToken, rebasePagination: truncated || rebasePagination,
                             logoDomainsResolved: logoDomainsResolved)
        try JSONEncoder().encode(saved).write(to: target, options: .atomic)
    }
}
