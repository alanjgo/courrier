import AppKit
import SwiftUI

enum CourrierIcon: String, CaseIterable {
    case sidebar = "sidebar-simple"
    case search = "magnifying-glass"
    case clearSearch = "x-circle-fill"
    case newMessage = "note-pencil"
    case tray, archive, download
    case envelope = "envelope-simple"
    case openEnvelope = "envelope-simple-open"
    case sent = "paper-plane-tilt"
    case previous = "caret-left"
    case up = "caret-up"
    case down = "caret-down"
    case accountMenu = "caret-up-down"
    case signOut = "sign-out"
    case reply = "arrow-bend-up-left"
    case forward = "arrow-bend-up-right"
    case send = "paper-plane-right"
    case avatar = "user-circle-fill"
    case rectangle, columns, bell, gear, check
    case layout, sun, photo
    case warning = "warning-circle"
    case key, paperclip, keyboard
    case refresh = "arrow-clockwise"
    case close = "x"

    static let googleSignInMark = Bundle.main
        .url(forResource: "google-sign-in", withExtension: "png")
        .flatMap(NSImage.init(contentsOf:))

    private static let images: [Self: NSImage] = {
        Dictionary(uniqueKeysWithValues: allCases.map { icon in
            if icon == .keyboard || icon == .photo,
               let image = NSImage(systemSymbolName: icon.rawValue, accessibilityDescription: nil) {
                return (icon, image)
            }
            guard let url = Bundle.courrierResources.url(forResource: icon.rawValue, withExtension: "svg",
                                                         subdirectory: "Icons"),
                  let image = NSImage(contentsOf: url) else {
                preconditionFailure("Missing icon: \(icon.rawValue)")
            }
            image.size = NSSize(width: 16, height: 16)
            image.isTemplate = true
            return (icon, image)
        })
    }()

    var templateImage: Image {
        Image(nsImage: Self.images[self]!)
            .renderingMode(.template)
    }

    func image(size: CGFloat = 14) -> some View {
        templateImage
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    func label(_ title: String, size: CGFloat = 14) -> some View {
        Label {
            Text(title)
        } icon: {
            image(size: size)
        }
    }
}

extension Bundle {
    // The launcher embeds SwiftPM resources inside the macOS app.
    static let courrierResources = Bundle.main.url(forResource: "Courrier_Courrier", withExtension: "bundle")
        .flatMap(Bundle.init(url:)) ?? Bundle.module
}
