import SwiftUI
import UniformTypeIdentifiers

private typealias ViewState<Value> = SwiftUI.State<Value>

struct ComposeAttachmentButton: View {
    @Binding var attachments: [OutgoingAttachment]
    @Binding var importing: Bool

    @ViewState private var choosing = false
    @ViewState private var showingError = false
    @ViewState private var error = ""

    var body: some View {
        Button {
            importing = true
            choosing = true
        } label: {
            if importing {
                ProgressView().controlSize(.small)
            } else {
                CourrierIcon.paperclip.image(size: 16)
            }
        }
        .buttonStyle(RowActionButtonStyle())
        .disabled(importing)
        .accessibilityLabel("Joindre des fichiers")
        .help("Joindre des fichiers")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data], allowsMultipleSelection: true,
                      onCompletion: importFiles, onCancellation: { importing = false })
        .alert("Impossible d’ajouter les pièces jointes", isPresented: $showingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error)
        }
    }

    private func importFiles(_ result: Result<[URL], Error>) {
        let existingSize = attachments.reduce(0) { $0 + $1.data.count }
        Task {
            defer { importing = false }
            do {
                let selected = try await OutgoingAttachment.load(result.get(), existingSize: existingSize)
                attachments.append(contentsOf: selected)
            } catch {
                self.error = error.localizedDescription
                showingError = true
            }
        }
    }
}

struct ComposeAttachmentList: View {
    @Binding var attachments: [OutgoingAttachment]

    var body: some View {
        if !attachments.isEmpty {
            ViewThatFits(in: .vertical) {
                rows.fixedSize(horizontal: false, vertical: true)
                ScrollView { rows }
            }
            .frame(maxHeight: 112)
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(attachments) { attachment in
                HStack(spacing: 6) {
                    CourrierIcon.paperclip.image(size: 12).foregroundStyle(.secondary)
                    Text(verbatim: attachment.filename)
                        .font(CourrierFont.callout())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(attachment.filename)
                    Button {
                        attachments.removeAll { $0.id == attachment.id }
                    } label: {
                        CourrierIcon.close.image(size: 10)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(RowActionButtonStyle())
                    .accessibilityLabel("Retirer \(attachment.filename)")
                    .help("Retirer \(attachment.filename)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
