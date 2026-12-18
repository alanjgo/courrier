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
            section("Boîte et conversations", shortcuts: [
                Shortcut("Ouvrir les réglages", "⌘ ,", spokenKeys: "Commande virgule"),
                Shortcut("Nouveau message", "⌘ N", spokenKeys: "Commande N"),
                Shortcut("Actualiser la boîte", "⌘ R", spokenKeys: "Commande R"),
                Shortcut("Afficher ou masquer la barre latérale", "⌘ B", spokenKeys: "Commande B"),
                Shortcut("Conversation précédente", "↑", spokenKeys: "Flèche vers le haut"),
                Shortcut("Conversation suivante", "↓", spokenKeys: "Flèche vers le bas"),
                Shortcut("Archiver la conversation ouverte", "⌫", spokenKeys: "Effacement arrière"),
                Shortcut("Revenir à la liste en vue compacte", "⌘ [", spokenKeys: "Commande crochet ouvrant"),
                Shortcut("Fermer la conversation en Side peak", "Échap", spokenKeys: "Échap")
            ])

            section("Recherche", shortcuts: [
                Shortcut("Accéder au champ de recherche", "/", spokenKeys: "Barre oblique"),
                Shortcut("Quitter le champ de recherche", "↩", spokenKeys: "Retour"),
                Shortcut("Effacer la recherche ou quitter le champ vide", "Échap", spokenKeys: "Échap")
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
