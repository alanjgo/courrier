import AppKit
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

struct RecipientField: View {
    let mailbox: Mailbox
    @Binding var text: String
    let disabled: Bool
    let isCompact: Bool
    let autofocus: Bool
    var label = "Destinataires"
    var placeholder: String? = nil
    var excludedAddresses: [String] = []
    let advanceFocus: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var selection: NSRange?
    @ViewState private var highlighted: RecipientContact.ID?
    @ViewState private var hovered: RecipientContact.ID?
    @ViewState private var dismissed = false

    private var input: RecipientInput? {
        selection.flatMap { RecipientInput(text, selection: $0, excluding: excludedAddresses) }
    }

    private func suggestions(for input: RecipientInput?) -> [RecipientContact] {
        guard !disabled, !dismissed, let input else { return [] }
        return mailbox.recipientSuggestions(for: input)
    }

    var body: some View {
        let matches = suggestions(for: input)
        VStack(alignment: .leading, spacing: 5) {
            RecipientTextField(text: text, selection: selection, disabled: disabled, isCompact: isCompact,
                               autofocus: autofocus, label: label, placeholder: placeholder,
                               edited: edit, keyDown: handleKey)
                .frame(minHeight: 18)
                .overlay(alignment: .topLeading) {
                    if isCompact, !matches.isEmpty {
                        suggestionList(matches)
                            .fixedSize(horizontal: false, vertical: true)
                            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                            .padding(.top, 23)
                    }
                }
            if !isCompact, !matches.isEmpty {
                suggestionList(matches)
            }
        }
        .task(id: mailbox.connected && !mailbox.restoring && !mailbox.connecting) {
            await mailbox.prepareRecipientSuggestions()
        }
    }

    private func suggestionList(_ matches: [RecipientContact]) -> some View {
        VStack(spacing: 0) {
            ForEach(matches) { contact in
                Button {
                    if let input { insert(contact, into: input) }
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        if let name = contact.name {
                            Text(verbatim: name).font(CourrierFont.callout(.medium))
                        }
                        Text(verbatim: contact.address)
                            .font(CourrierFont.callout())
                            .foregroundStyle(contact.name == nil ? .primary : .secondary)
                            .truncationMode(.middle)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(highlighted == contact.id ? 0.18 : hovered == contact.id ? 0.10 : 0))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .onHover { inside in
                    if inside { hovered = contact.id }
                    else if hovered == contact.id { hovered = nil }
                }
                .help(contact.address)
                .accessibilityAddTraits(highlighted == contact.id ? .isSelected : [])
            }
        }
        .padding(3)
        .background(colorScheme == .dark ? Color.black : Color.white, in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary)
                .allowsHitTesting(false)
        }
        .onDisappear { hovered = nil }
        .accessibilityLabel("Suggestions de destinataires")
    }

    private func edit(_ value: String, _ range: NSRange?) {
        guard value != text || range != selection else { return }
        text = value
        selection = range
        highlighted = nil
        dismissed = false
    }

    private func insert(_ contact: RecipientContact, into input: RecipientInput) {
        let insertion = input.inserting(contact.address, appendsSeparator: !isCompact)
        edit(insertion.text, insertion.caret)
        dismissed = true
    }

    private func handleKey(_ key: RecipientKey, _ value: String, _ range: NSRange) -> Bool {
        if key == .tab {
            advanceFocus()
            return true
        }
        let input = RecipientInput(value, selection: range, excluding: excludedAddresses)
        let matches = suggestions(for: input)
        let selected = matches.firstIndex { $0.id == highlighted }
        switch key {
        case .enter:
            if let selected, let input {
                insert(matches[selected], into: input)
            } else if (try? MailAddress.recipients(value)) != nil {
                advanceFocus()
            } else {
                return false
            }
            return true
        case .escape where !matches.isEmpty:
            highlighted = nil
            dismissed = true
            return true
        case .upArrow, .downArrow:
            guard !matches.isEmpty else { return false }
            let last = matches.count - 1
            let index = key == .downArrow ? min((selected ?? -1) + 1, last) : max((selected ?? matches.count) - 1, 0)
            highlighted = matches[index].id
            return true
        default:
            return false
        }
    }
}

private enum RecipientKey {
    case tab, enter, escape, upArrow, downArrow

    init?(_ event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case "\t": self = .tab
        case "\r", "\u{3}": self = .enter
        case "\u{1B}": self = .escape
        default:
            switch event.specialKey {
            case .upArrow: self = .upArrow
            case .downArrow: self = .downArrow
            default: return nil
            }
        }
    }
}

private struct RecipientTextField: NSViewRepresentable {
    let text: String
    let selection: NSRange?
    let disabled: Bool
    let isCompact: Bool
    let autofocus: Bool
    let label: String
    let placeholder: String?
    let edited: (String, NSRange?) -> Void
    let keyDown: (RecipientKey, String, NSRange) -> Bool

    func makeNSView(context: Context) -> RecipientEditor {
        let view = RecipientEditor()
        view.autofocus = autofocus
        view.stringValue = text
        view.placeholderString = placeholder ?? (isCompact ? nil : "Adresses séparées par des virgules")
        view.font = .systemFont(ofSize: CourrierFont.controlPointSize)
        view.focusRingType = isCompact ? .none : .default
        view.isBezeled = false
        view.drawsBackground = false
        view.cell?.usesSingleLineMode = true
        view.cell?.isScrollable = true
        view.setAccessibilityLabel(label)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateNSView(_ view: RecipientEditor, context: Context) {
        view.edited = edited
        view.handleKey = keyDown
        view.isEnabled = !disabled
        if let editor = view.currentEditor() {
            guard editor.string != text else { return }
            view.updating = true
            editor.string = text
            if let selection { editor.selectedRange = selection }
            view.updating = false
        } else if view.stringValue != text {
            view.stringValue = text
        }
    }
}

private final class RecipientEditor: NSTextField, NSTextFieldDelegate {
    var edited: ((String, NSRange?) -> Void)?
    var handleKey: ((RecipientKey, String, NSRange) -> Bool)?
    var updating = false
    private var keyMonitor: Any?
    var autofocus = true
    private var focusedOnAppearance = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        guard let window else { return }
        delegate = self
        // Catch Escape before the window's cancel shortcut can close the composer.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window,
                  let editor = currentEditor() as? NSTextView, !editor.hasMarkedText(),
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  let key = RecipientKey(event) else { return event }
            return handleKey?(key, editor.string, editor.selectedRange()) == true ? nil : event
        }
        guard autofocus, !focusedOnAppearance else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidBecomeKey),
                                               name: NSWindow.didBecomeKeyNotification, object: window)
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.window === window else { return }
            focusOnAppearance()
        }
    }

    @objc private func windowDidBecomeKey(_: Notification) {
        focusOnAppearance()
    }

    private func focusOnAppearance() {
        guard !focusedOnAppearance, let window, isEnabled else { return }
        if currentEditor() == nil { window.makeFirstResponder(self) }
        guard window.isKeyWindow, currentEditor() != nil else { return }
        focusedOnAppearance = true
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        guard let editor = currentEditor() else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(selectionChanged),
                                               name: NSTextView.didChangeSelectionNotification, object: editor)
        publishEdit()
    }

    func controlTextDidChange(_ notification: Notification) {
        publishEdit()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self, name: NSTextView.didChangeSelectionNotification, object: nil)
        edited?(stringValue, nil)
    }

    @objc private func selectionChanged() {
        publishEdit()
    }

    private func publishEdit() {
        guard !updating, let editor = currentEditor() else { return }
        edited?(editor.string, editor.selectedRange)
    }
}
