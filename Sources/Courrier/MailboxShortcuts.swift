import AppKit
import SwiftUI

enum MailboxNavigationDirection {
    case previous, next
}

struct MailboxShortcuts: NSViewRepresentable {
    let archive: () -> Bool
    let search: () -> Bool
    let navigate: (MailboxNavigationDirection) -> Bool

    func makeNSView(context: Context) -> MailboxShortcutView { MailboxShortcutView() }

    func updateNSView(_ view: MailboxShortcutView, context: Context) {
        view.archive = archive
        view.search = search
        view.navigate = navigate
    }
}

final class MailboxShortcutView: NSView {
    var archive: (() -> Bool)?
    var search: (() -> Bool)?
    var navigate: ((MailboxNavigationDirection) -> Bool)?
    private var keyMonitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        guard window != nil else { return }

        // The list and the message's web view can both take keyboard focus.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window, event.window === window,
                  window.attachedSheet == nil, NSApp.modalWindow == nil,
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
                return event
            }
            guard (window.firstResponder as? NSText)?.isEditable != true,
                  (window.firstResponder as? NSTextField)?.isEditable != true else {
                return event
            }
            if event.characters == "/", !event.isARepeat, search?() == true { return nil }
            guard !event.modifierFlags.contains(.shift) else { return event }
            switch event.specialKey {
            case .delete, .backspace:
                guard !event.isARepeat else { return nil }
                return archive?() == true ? nil : event
            case .upArrow:
                return navigate?(.previous) == true ? nil : event
            case .downArrow:
                return navigate?(.next) == true ? nil : event
            default:
                return event
            }
        }
    }
}
