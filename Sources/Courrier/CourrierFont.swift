import SwiftUI

enum CourrierFont {
    enum Face: String {
        case regular = "SFProText-Regular"
        case medium = "SFProText-Medium"
        case semibold = "SFProText-Semibold"
        case bold = "SFProText-Bold"
    }

    static let controlPointSize: CGFloat = 13
    static let body = custom(size: controlPointSize)
    static let messageBody = custom(size: 15)
    static let fieldLabel = callout(.medium)
    static let recipientLabel = custom(.medium, size: 14)
    static let date = callout().monospacedDigit()
    static let navigation = custom(.regular, size: 14, relativeTo: .callout)
    static let sectionTitle = custom(.semibold, size: 17, relativeTo: .title2)
    static let caption = custom(size: 10, relativeTo: .caption)
    static let rowIcon = Font.system(size: 12, weight: .medium)

    static func callout(_ face: Face = .regular) -> Font {
        custom(face, size: 12, relativeTo: .callout)
    }

    static func custom(_ face: Face = .regular, size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(face.rawValue, size: size, relativeTo: style)
    }
}
