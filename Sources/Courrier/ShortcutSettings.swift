import SwiftUI

struct ShortcutSettings: View {
    private struct Shortcut {
        let action: String
        let keys: String
        let spokenKeys: String

        init(_ action: String, _ keys: String, spokenKeys: String) {
            self.action = action
            self.keys = keys
            self.spokenKeys = spokenKeys
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            section("Mailbox and conversations", shortcuts: [
                Shortcut("Open settings", "⌘ ,", spokenKeys: "Command comma"),
                Shortcut("New Message", "⌘ N", spokenKeys: "Command N"),
                Shortcut("Refresh Mailbox", "⌘ R", spokenKeys: "Command R"),
                Shortcut("Toggle sidebar", "⌘ B", spokenKeys: "Command B"),
                Shortcut("Previous conversation", "↑", spokenKeys: "Up arrow"),
                Shortcut("Next conversation", "↓", spokenKeys: "Down arrow"),
                Shortcut("Archive the open conversation", "⌫", spokenKeys: "Delete"),
                Shortcut("Return to the list in compact view", "⌘ [", spokenKeys: "Command left bracket"),
                Shortcut("Close the conversation in the side pane", "Escape", spokenKeys: "Escape")
            ])

            section("Search", shortcuts: [
                Shortcut("Focus the search field", "/", spokenKeys: "Slash"),
                Shortcut("Leave the search field", "↩", spokenKeys: "Return"),
                Shortcut("Clear the search or leave an empty search field", "Escape", spokenKeys: "Escape")
            ])
        }
    }

    private func section(_ title: String, shortcuts: [Shortcut]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(CourrierFont.callout(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)

            ForEach(shortcuts, id: \.action) { shortcut in
                HStack(spacing: 12) {
                    Text(shortcut.action)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(verbatim: shortcut.keys)
                        .font(.system(.callout, design: .monospaced))
                        .fixedSize()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .frame(minWidth: 28)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(shortcut.action)
                .accessibilityValue(shortcut.spokenKeys)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
