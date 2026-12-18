import AppKit
import SwiftUI

enum CourrierMotion {
    static let sidebar = Animation.easeInOut(duration: 0.18)
    static let panelIn = Animation.easeOut(duration: 0.20)
    static let panelOut = Animation.easeOut(duration: 0.15)
    static let composerIn = Animation.easeOut(duration: 0.18)
    static let composerOut = Animation.easeOut(duration: 0.12)
    static let button = Animation.easeOut(duration: 0.12)

    // Check at activation time, before SwiftUI schedules a new body evaluation.
    @MainActor static func pointer(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        guard !reduceMotion, let event = NSApp.currentEvent else { return nil }
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp: return animation
        default: return nil
        }
    }
}
