import AppKit
import SwiftUI

enum CourrierAppearance: String, CaseIterable {
    static let preferenceKey = "courrierAppearance"

    case light
    case dark
    case system

    var title: String {
        switch self {
        case .light: "Clair"
        case .dark: "Sombre"
        case .system: "Automatique"
        }
    }

    @MainActor
    func apply(to application: NSApplication) {
        application.appearance = switch self {
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        case .system: nil
        }
    }
}

final class CourrierAppearanceDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        guard let application = notification.object as? NSApplication else { return }
        let saved = UserDefaults.standard.string(forKey: CourrierAppearance.preferenceKey)
        let appearance = saved.flatMap(CourrierAppearance.init(rawValue:)) ?? .system
        appearance.apply(to: application)
    }
}

struct CourrierAppearancePicker: View {
    @Binding var selection: CourrierAppearance
    let accent: Color

    private static let light = Image.demoPreview(named: "light")
    private static let dark = Image.demoPreview(named: "dark")

    var body: some View {
        PreferencePreviewPicker(title: "Thème", options: CourrierAppearance.allCases,
                                selection: $selection, accent: accent, label: \.title) { option in
            preview(for: option)
        }
    }

    @ViewBuilder private func preview(for option: CourrierAppearance) -> some View {
        switch option {
        case .light:
            Self.light.resizable()
        case .dark:
            Self.dark.resizable()
        case .system:
            Self.dark.resizable()
                .overlay {
                    Self.light.resizable()
                        .mask(alignment: .leading) {
                            Rectangle().scaleEffect(x: 0.5, y: 1, anchor: .leading)
                        }
                }
        }
    }
}
