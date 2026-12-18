import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

struct InlineReply: View {
    let conversationID: String
    let latest: Letter
    let mailbox: Mailbox
    let authorizeSending: () -> Void
    let cancelAuthorization: () -> Void
    let forward: (Letter) -> Void
    let onSent: (SentMail) -> Void

    @ViewState private var draft: DraftFields?
    @ViewState private var importingAttachments = false
    @ViewState private var draftTarget: Letter?
    @ViewState private var sending = false
    @ViewState private var error: String?

    @ViewState private var draftID = UUID()
    @FocusState private var messageFocused: Bool

    private var composition: MailComposition {
        // Preserve the text even when the original has no usable Message-ID.
        var reply = MailComposition(action: .reply, threadID: conversationID, letter: target) ?? MailComposition()
        reply.id = draftID
        return reply
    }

    private var fields: DraftFields {
        draft ?? .initial(composition)
    }

    private var editing: Binding<DraftFields> {
        Binding(get: { fields }, set: { value in
            guard value != fields else { return }
            draftTarget = target
            draft = value
            mailbox.drafts.update(composition, fields: value)
        })
    }

    private var target: Letter { draftTarget ?? latest }
    private var hasDraft: Bool {
        importingAttachments || fields != .initial(composition)
    }

    private var canSend: Bool {
        !sending && !importingAttachments && mailbox.canSend && !mailbox.connecting && target.envelope != nil
            && !fields.recipients.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!fields.attachments.isEmpty || !fields.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                ReplyRecipients(letter: target, mailbox: mailbox, draft: editing,
                                focusMessage: { messageFocused = true }, forward: { forward(target) })
                    .id(draftID)
                    .disabled(sending || target.envelope == nil)
                    .zIndex(1)
                TextEditor(text: editing.note)
                    .focused($messageFocused)
                    .frame(minHeight: 60, idealHeight: 72, maxHeight: 110)
                    .modifier(ComposeMessageStyle(placeholder: "Écrire une réponse…", isEmpty: fields.note.isEmpty))
                    .disabled(sending)
                    .accessibilityLabel("Texte de la réponse")
                ComposeAttachmentList(attachments: editing.attachments)
                    .disabled(sending || importingAttachments)
                if let error {
                    CourrierIcon.warning.label(error)
                        .font(CourrierFont.callout())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider().opacity(0.55)
            HStack(spacing: 8) {
                ComposeAttachmentButton(attachments: editing.attachments, importing: $importingAttachments)
                    .disabled(sending || target.envelope == nil)
                if mailbox.connected && !mailbox.canSend {
                    Button(mailbox.connecting ? "Annuler l’autorisation" : "Autoriser l’envoi",
                           action: mailbox.connecting ? cancelAuthorization : authorizeSending)
                        .buttonStyle(.link)
                }
                Spacer(minLength: 0)
                if sending { ProgressView().controlSize(.small) }
                ComposeSendButton(canSend: canSend, action: send)
                    .help(mailbox.connected ? "Envoyer la réponse" : "L’envoi est disponible avec un compte connecté.")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary).allowsHitTesting(false) }
        .onAppear {
            guard !hasDraft, let saved = mailbox.drafts.items.first(where: {
                $0.composition.thread?.action == .reply && $0.composition.thread?.id == conversationID
                    && $0.composition.thread?.letter.id == latest.id
            }) else { return }
            draftID = saved.id
            draftTarget = latest
            draft = saved.fields
        }
        .onDisappear { mailbox.drafts.flush(draftID) }
        .onChange(of: hasDraft) { _, hasDraft in
            if hasDraft { draftTarget = target }
            else if !sending { draft = nil; draftTarget = nil }
        }
        .onChange(of: mailbox.canSend) { _, allowed in
            if allowed { error = nil }
        }
    }

    private func send() {
        guard canSend else { return }
        let reply = composition
        let message = fields
        sending = true
        error = nil
        Task {
            defer { sending = false }
            do {
                let sent = try await mailbox.send(reply, recipients: message.recipients, cc: message.cc ?? "",
                                                  bcc: message.bcc ?? "", note: message.note, attachments: message.attachments)
                draftID = UUID()
                draft = nil
                draftTarget = nil
                onSent(sent)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
