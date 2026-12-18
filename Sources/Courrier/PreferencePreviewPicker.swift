import SwiftUI

struct PreferencePreviewPicker<Option: Hashable, Preview: View>: View {
    let title: String
    let options: [Option]
    @Binding var selection: Option
    let accent: Color
    let label: (Option) -> String
    @ViewBuilder let preview: (Option) -> Preview

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(options, id: \.self) { option in
                let selected = selection == option
                VStack(spacing: 5) {
                    Button {
                        selection = option
                    } label: {
                        thumbnail(for: option, selected: selected)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(label(option))
                    .accessibilityAddTraits(selected ? .isSelected : [])

                    Text(label(option))
                        .font(CourrierFont.callout(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? .primary : .secondary)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func thumbnail(for option: Option, selected: Bool) -> some View {
        let frame = RoundedRectangle(cornerRadius: 6)
        return preview(option)
            .aspectRatio(3.0 / 2.0, contentMode: .fit)
            .clipShape(frame)
            .overlay {
                frame.strokeBorder(Color(nsColor: .separatorColor))
            }
            .padding(3)
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(selected ? accent : .clear, lineWidth: 2)
            }
            .contentShape(Rectangle())
    }
}

extension Image {
    static func demoPreview(named name: String) -> Image {
        guard let url = Bundle.courrierResources.url(forResource: name, withExtension: "png",
                                                     subdirectory: "DemoPreviews"),
              let image = NSImage(contentsOf: url) else {
            preconditionFailure("Aperçu de la démo manquant : \(name)")
        }
        return Image(nsImage: image)
    }
}
