import Foundation
import Observation

// Keep the plain text quote and Gmail message ID without caching the rendered HTML.
extension MailComposition.Thread: Codable {
    private struct Reference: Codable {
        let id: String
        let action: MailAction
        let envelope: MailEnvelope
        let message: String
        let sender: String
        let text: String
    }

    init(from decoder: Decoder) throws {
        let ref = try Reference(from: decoder)
        let letter = Letter(id: ref.message, sender: ref.sender, date: nil, text: ref.text,
                            previewOnly: false, envelope: ref.envelope)
        self.init(id: ref.id, action: ref.action, letter: letter, envelope: ref.envelope)
    }

    func encode(to encoder: Encoder) throws {
        try Reference(id: id, action: action, envelope: envelope, message: letter.id,
                      sender: letter.sender, text: letter.text).encode(to: encoder)
    }
}

struct DraftFields: Codable, Equatable {
    var recipients: String
    var cc: String?
    var bcc: String?
    var subject: String
    var note: String
    var attachments: [OutgoingAttachment]

    static func initial(_ composition: MailComposition) -> Self {
        let thread = composition.thread
        let addresses = thread?.action == .reply ? thread?.envelope.replyAddresses : nil
        return Self(recipients: addresses?.joined(separator: ", ") ?? "",
                    subject: thread?.envelope.subject ?? "", note: "", attachments: [])
    }

    mutating func includeRecipients(to: [String], cc: [String], replacing original: [String]) {
        if recipients == original.joined(separator: ", ") { recipients = "" }
        // Keep manual edits, including addresses the writer chose to keep blind.
        let current = [recipients, self.cc, bcc].compactMap { $0 }.joined(separator: ", ")
        var seen = Set(MailAddress.fromHeader(current).map { $0.lowercased() })
        func adding(_ addresses: [String], to value: String) -> String {
            let extra = addresses.filter { seen.insert($0.lowercased()).inserted }
            return ([value] + extra).filter { !$0.isEmpty }.joined(separator: ", ")
        }
        recipients = adding(to, to: recipients)
        let copies = adding(cc, to: self.cc ?? "")
        if !copies.isEmpty { self.cc = copies }
    }

    func hasContent(for composition: MailComposition) -> Bool {
        let original = Self.initial(composition)
        func changed(_ value: String, from initial: String = "") -> Bool {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && trimmed != initial
        }
        return !attachments.isEmpty || changed(note) || changed(cc ?? "") || changed(bcc ?? "")
            || changed(subject, from: original.subject)
            || changed(recipients, from: original.recipients)
    }
}

struct SavedDraft: Codable, Identifiable {
    let composition: MailComposition
    let fields: DraftFields
    let updated: Date
    var id: UUID { composition.id }
}

@MainActor @Observable
final class DraftStore {
    private(set) var items: [SavedDraft] = []
    nonisolated static let defaultRoot = URL.applicationSupportDirectory.appending(path: CourrierProfile.identifier + "/Drafts")
    let account: String
    private let directory: URL
    private var pending: [UUID: Task<Void, Never>] = [:]
    private(set) var failure: String?

    init(account: String, root: URL = DraftStore.defaultRoot) {
        self.account = account
        directory = root.appending(path: account)
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        do {
            for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                where file.pathExtension == "plist" {
                do {
                    let draft = try PropertyListDecoder().decode(SavedDraft.self, from: Data(contentsOf: file))
                    items.append(draft)
                } catch { failure = error.localizedDescription }
            }
            items.sort { $0.updated > $1.updated }
        } catch { failure = error.localizedDescription }
    }

    func update(_ composition: MailComposition, fields: DraftFields) {
        guard !composition.isFeedback else { return }
        let id = composition.id
        guard fields.hasContent(for: composition) else { remove(id); return }
        if let index = items.firstIndex(where: { $0.id == id }) {
            guard items[index].fields != fields else { return }
            items.remove(at: index)
        }
        items.insert(SavedDraft(composition: composition, fields: fields, updated: Date()), at: 0)
        pending[id]?.cancel()
        pending[id] = Task {
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            flush(id)
        }
    }

    func flushAll() {
        for id in Array(pending.keys) { flush(id) }
    }

    func flush(_ id: UUID) {
        guard let task = pending.removeValue(forKey: id),
              let draft = items.first(where: { $0.id == id }) else { return }
        task.cancel()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try PropertyListEncoder().encode(draft).write(to: file(id), options: .atomic)
            failure = nil
        } catch {
            pending[id] = task
            failure = error.localizedDescription
        }
    }

    func remove(_ id: UUID) {
        guard items.contains(where: { $0.id == id }) else { return }
        pending.removeValue(forKey: id)?.cancel()
        do {
            if FileManager.default.fileExists(atPath: file(id).path) {
                try FileManager.default.removeItem(at: file(id))
            }
            items.removeAll { $0.id == id }
            failure = nil
        } catch { failure = error.localizedDescription }
    }

    private func file(_ id: UUID) -> URL { directory.appending(path: id.uuidString + ".plist") }
}
