import Foundation

enum CourrierProfile {
    // The main app and its login item must use the same storage and keychain service.
    static let identifier = Bundle.main.object(forInfoDictionaryKey: "CourrierDataIdentifier") as? String
        ?? "local.courrier.community"
}
