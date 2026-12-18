import Foundation
import Darwin

/// REST quota units from the Gmail per-method table, including the requested format.
enum GmailMethod: Int {
    case profile = 1, history = 2, message = 5, listOrModifyThreads = 10, attachment = 20
    case threadMetadata = 40, rawMessage = 60, send = 100, fullThread = 120
}

actor GmailRequestPacer {
    // All folders and accounts share this conservative budget. The journal also covers app restarts.
    static let shared = GmailRequestPacer(directory: ConversationCache.directory)
    enum Priority { case normal, reading }

    private struct Charge: Codable {
        let date: Date
        let units: Int
    }
    private struct Ledger: Codable {
        var charges: [Charge] = []
        var limitedUntil = Date.distantPast
    }

    private let limit: Int
    private let reserve: Int
    private let window: TimeInterval
    private let directory: URL?
    private var memory = Ledger()

    init(limit: Int = 6000, reserve: Int = 600, window: TimeInterval = 60, directory: URL? = nil) {
        self.limit = limit
        self.reserve = reserve
        self.window = window
        self.directory = directory
    }

    func wait(units: Int, priority: Priority = .normal) async throws {
        let capacity = priority == .reading ? limit : limit - reserve
        guard units > 0, units <= capacity else { throw GmailError.rateLimited }
        while true {
            try Task.checkCancellation()
            let delay: TimeInterval = try withLedger { ledger in
                let now = Date()
                let cooldown = ledger.limitedUntil.timeIntervalSince(now)
                if cooldown > 8 { throw GmailError.rateLimited }
                if cooldown > 0 { return cooldown }
                ledger.charges.removeAll { now.timeIntervalSince($0.date) >= window }
                var excess = units + ledger.charges.reduce(0) { $0 + $1.units } - capacity
                for charge in ledger.charges where excess > 0 {
                    excess -= charge.units
                    if excess <= 0 { return max(0.001, window + charge.date.timeIntervalSince(now)) }
                }
                ledger.charges.append(Charge(date: now, units: units))
                return 0
            }
            if delay == 0 { return }
            try await Task.sleep(for: .seconds(delay))
        }
    }

    func pause(seconds: TimeInterval) throws {
        try withLedger {
            $0.limitedUntil = max($0.limitedUntil, Date().addingTimeInterval(seconds))
        }
    }

    private func withLedger<T>(_ operation: (inout Ledger) throws -> T) throws -> T {
        guard let directory else { return try operation(&memory) }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(directory.appendingPathComponent("quota.lock").path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw POSIXError(.EIO) }
        let file = directory.appendingPathComponent("quota.json")
        var ledger: Ledger
        do {
            ledger = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            ledger = Ledger()
        }
        let result = try operation(&ledger)
        try JSONEncoder().encode(ledger).write(to: file, options: .atomic)
        return result
    }
}
