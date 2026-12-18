import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

struct GmailWelcomeView: View {
    let accent: Color
    let connecting: Bool
    let notice: String?
    let connect: () -> Void
    let cancel: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            WelcomeLetters(accent: accent)
                .frame(width: 256, height: 120)
                .accessibilityHidden(true)
                .padding(.bottom, 14)

            Text("Bienvenue dans Courrier")
                .font(.system(size: 30, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text("Une application email minimaliste, pour se concentrer sur le principal.")
                .font(CourrierFont.messageBody)
                .foregroundStyle(.secondary)
                .lineSpacing(3)
                .frame(maxWidth: 270)
                .padding(.top, 10)

            if connecting {
                ProgressView()
                    .accessibilityLabel("Connexion en cours")
                    .controlSize(.small)
                    .padding(.top, 26)
                Button("Annuler l’autorisation", action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .padding(.top, 12)
            } else {
                Button(action: connect) {
                    HStack(spacing: 10) {
                        if let mark = CourrierIcon.googleSignInMark {
                            Image(nsImage: mark)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 17, height: 17)
                                .padding(5)
                                .background(.white, in: Circle())
                                .accessibilityHidden(true)
                        }
                        Text("Connecter son compte Gmail")
                            .font(CourrierFont.custom(.semibold, size: 15))
                    }
                    .padding(.leading, CourrierIcon.googleSignInMark == nil ? 22 : 14)
                    .padding(.trailing, 22)
                    .frame(height: 48)
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                }
                .buttonStyle(GmailConnectButtonStyle(accent: accent))
                .keyboardShortcut(.defaultAction)
                .padding(.top, 28)

                if let notice {
                    CourrierIcon.warning.label(notice)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: 400)
                        .padding(.top, 16)
                }
            }
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(name: WelcomeLetters.screenSpace)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct GmailConnectButtonStyle: ButtonStyle {
    let accent: Color
    @ViewState private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let pressed = hovered && configuration.isPressed
        configuration.label
            .background(accent, in: shape)
            .overlay(shape.fill(.black.opacity(pressed ? 0.16 : hovered ? 0.07 : 0)))
            .shadow(color: accent.opacity(0.16), radius: 5, y: 2)
            .contentShape(shape)
            .onHover { hovered = $0 }
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
            .animation(CourrierMotion.button, value: hovered)
            .animation(CourrierMotion.button, value: pressed)
    }
}
