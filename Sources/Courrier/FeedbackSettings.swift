import SwiftUI

struct FeedbackSettings: View {
    struct Draft {
        enum Status: Equatable {
            case idle, sending, sent, failed(String)
        }

        var note = ""
        var status = Status.idle
    }

    @Binding var draft: Draft
    let mailbox: Mailbox
    let authorizeSending: () -> Void
    let cancelAuthorization: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var canSend: Bool {
        draft.status != .sending && mailbox.connected && mailbox.canSend && !mailbox.connecting
            && !draft.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let recipient = MailComposition.feedbackRecipient {
                Text("À : " + recipient).foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 8) {
                messageField

                Button(action: send) {
                    Group {
                        if draft.status == .sending {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(canSend ? (colorScheme == .dark ? .black : .white) : .secondary)
                        }
                    }
                    .frame(width: 32, height: 32)
                    .background {
                        if canSend { Circle().fill(.tint) }
                        else { Circle().fill(.quaternary) }
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel(draft.status == .sending ? "Envoi en cours" : "Envoyer le feedback")
                .help("Envoyer le feedback")
            }
            .padding(.leading, 14)
            .padding([.vertical, .trailing], 4)
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .circular)
                    .strokeBorder(.primary.opacity(0.18))
                    .allowsHitTesting(false)
            }

            deliveryStatus
                .font(CourrierFont.callout())
                .foregroundStyle(.secondary)
                .layoutPriority(1)
        }
        .onChange(of: draft.note) { _, note in
            if draft.status == .sent && !note.isEmpty { draft.status = .idle }
        }
        .onChange(of: mailbox.canSend) { _, allowed in
            if allowed, case .failed = draft.status { draft.status = .idle }
        }
    }

    private var messageField: some View {
        // Keep the trailing empty line in the measurement when the message ends with a newline.
        Text(verbatim: draft.note + "\u{200B}")
            .font(CourrierFont.messageBody)
            .lineLimit(3...)
            .hidden()
            .padding(.trailing, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                TextEditor(text: $draft.note)
                    .scrollIndicators(.never)
                    .modifier(ComposeMessageStyle(placeholder: "Écrire un commentaire…", isEmpty: draft.note.isEmpty))
                    .accessibilityLabel("Message de feedback")
                    .disabled(draft.status == .sending)
            }
            .padding(.vertical, 4)
    }

    @ViewBuilder private var deliveryStatus: some View {
        if case .failed(let message) = draft.status {
            CourrierIcon.warning.label(message)
        } else if draft.status == .sent {
            CourrierIcon.check.label("Feedback envoyé.")
        }

        if !mailbox.connected && !mailbox.restoring {
            Text("Mode démo · Envoi indisponible")
        } else if mailbox.connected && !mailbox.canSend {
            if mailbox.connecting {
                ProgressView("Autorisation dans le navigateur…").controlSize(.small)
                Button("Annuler l’autorisation", action: cancelAuthorization)
            } else {
                if let notice = mailbox.notice { Text(notice) }
                Button("Autoriser l’envoi", action: authorizeSending)
            }
        }
    }

    private func send() {
        let composition = MailComposition(isFeedback: true)
        guard canSend, let recipient = composition.fixedRecipient else { return }
        let note = draft.note
        draft.status = .sending
        Task {
            do {
                _ = try await mailbox.send(composition, recipients: recipient, subject: "Feedback", note: note)
                draft = Draft(status: .sent)
                await mailbox.refresh()
            } catch {
                draft.status = .failed(error.localizedDescription)
            }
        }
    }
}
