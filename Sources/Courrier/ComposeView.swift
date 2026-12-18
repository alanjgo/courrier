import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

struct ComposeView: View {
    enum Presentation {
        case compact, sheet, sidePeak
    }

    let composition: MailComposition
    let mailbox: Mailbox
    let presentation: Presentation
    let dismissalRequest: Bool
    let authorizeSending: () -> Void
    let cancelAuthorization: () -> Void
    let onForward: (MailComposition) -> Void
    let onClose: () -> Void
    let onSent: (SentMail) -> Void

    @ViewState private var resumingDraft: Bool
    @ViewState private var draft: DraftFields
    @ViewState private var store: DraftStore
    @ViewState private var importingAttachments = false
    @ViewState private var sending = false
    @ViewState private var error: String?
    @FocusState private var focus: Field?

    private enum Field { case subject, message }

    init(composition: MailComposition, mailbox: Mailbox, presentation: Presentation,
         dismissalRequest: Bool = false,
         authorizeSending: @escaping () -> Void, cancelAuthorization: @escaping () -> Void,
         onForward: @escaping (MailComposition) -> Void,
         onClose: @escaping () -> Void, onSent: @escaping (SentMail) -> Void) {
        self.composition = composition
        self.mailbox = mailbox
        self.presentation = presentation
        self.dismissalRequest = dismissalRequest
        self.authorizeSending = authorizeSending
        self.cancelAuthorization = cancelAuthorization
        self.onForward = onForward
        self.onClose = onClose
        self.onSent = onSent
        let saved = mailbox.drafts.items.first { $0.id == composition.id }
        _resumingDraft = ViewState(wrappedValue: saved != nil)
        _draft = ViewState(wrappedValue: saved?.fields ?? .initial(composition))
        _store = ViewState(wrappedValue: mailbox.drafts)
    }

    // Record edits immediately, including the last keystroke before a close or ⌘Q.
    private var editing: Binding<DraftFields> {
        Binding(get: { draft }, set: { value in
            guard value != draft else { return }
            draft = value
            store.update(composition, fields: value)
        })
    }

    var body: some View {
        Group {
            switch presentation {
            case .compact, .sidePeak: composerContent
            case .sheet: sheetContent
            }
        }
        .font(CourrierFont.body)
        .onAppear {
            if resumingDraft || (composition.thread?.action == .reply && !draft.recipients.isEmpty) {
                focus = .message
            }
        }
        .onChange(of: mailbox.canSend) { _, allowed in
            if allowed { error = nil }
        }
        .onDisappear { store.flush(composition.id) }
        .onChange(of: dismissalRequest) { cancel() }
    }

    private var composerContent: some View {
        let isSidePeak = presentation == .sidePeak
        let contentWidth: CGFloat = isSidePeak ? 625 : .infinity
        let inset: CGFloat = isSidePeak ? 30 : 24
        let leadingInset: CGFloat = isSidePeak ? 46 : inset
        let headerTitle = title.font(CourrierFont.callout(.semibold)).foregroundStyle(.secondary)
        return VStack(spacing: 0) {
            if isSidePeak {
                SidePeakHeader {
                    ZStack(alignment: .leading) {
                        headerTitle
                            .frame(maxWidth: contentWidth, alignment: .leading)
                            .padding(.leading, leadingInset)
                            .padding(.trailing, inset)
                            .frame(maxWidth: .infinity)
                        MailboxCloseButton(inSidePeak: true, action: cancel)
                            .keyboardShortcut(.cancelAction)
                            .disabled(sending)
                            .padding(.leading, 12)
                    }
                }
            } else {
                HStack {
                    headerTitle
                    Spacer()
                    Button(action: cancel) {
                        CourrierIcon.close.label("Fermer la rédaction", size: 12)
                            .labelStyle(.iconOnly)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(RowActionButtonStyle())
                    .help("Fermer la rédaction (Échap)")
                    .keyboardShortcut(.cancelAction)
                    .disabled(sending)
                }
                .padding(.horizontal, inset)
                .padding(.top, 14)
                .padding(.bottom, 12)
            }

            ScrollView {
                fields
                    .frame(maxWidth: contentWidth, alignment: .leading)
                    .padding(.leading, leadingInset)
                    .padding(.trailing, inset)
                    .padding(.top, isSidePeak ? 14 : 0)
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity)
            }

            Divider().opacity(0.55)
            HStack(spacing: 16) {
                attachmentAction
                deliveryStatus
                Spacer(minLength: 0)
                actions
                    .fixedSize(horizontal: true, vertical: false)
            }
            .frame(maxWidth: contentWidth)
            .padding(.leading, leadingInset)
            .padding(.trailing, inset)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sheetContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                title
                    .font(CourrierFont.custom(.semibold, size: 22, relativeTo: .title))
                if let thread = composition.thread, thread.action == .reply {
                    Text(verbatim: thread.envelope.subject.isEmpty ? "Sans objet" : thread.envelope.subject)
                        .font(CourrierFont.custom(.bold, size: 13))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            Divider()
            fields
            deliveryStatus
            Divider()
            HStack {
                attachmentAction
                Spacer(minLength: 0)
                actions
            }
        }
        .padding(24)
        .frame(width: 510)
        .interactiveDismissDisabled(sending || mailbox.connecting)
    }

    private var title: some View {
        Text(composition.thread?.action.title ?? "Nouveau message")
            .accessibilityAddTraits(.isHeader)
    }

    private var showsSenderAndSubject: Bool { composition.thread?.action != .reply }

    private var forwardedThread: MailComposition.Thread? {
        guard presentation == .sidePeak, let thread = composition.thread, thread.action == .forward else { return nil }
        return thread
    }

    private var fields: some View {
        let isSheet = presentation == .sheet
        let forwarded = forwardedThread
        let messageHeight: CGFloat = presentation == .sidePeak ? 212 : 145
        return VStack(alignment: .leading, spacing: 16) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                if showsSenderAndSubject {
                    let sender = mailbox.accountName
                        ?? (mailbox.connected ? "Identité indisponible" : "Aucun compte connecté")
                    GridRow(alignment: .firstTextBaseline) {
                        Text("De")
                            .font(CourrierFont.fieldLabel)
                            .accessibilityHidden(true)
                        HStack(spacing: 6) {
                            if let photoURL = mailbox.profilePhotoURL {
                                AsyncImage(url: photoURL) { phase in
                                    if let image = phase.image {
                                        image.resizable()
                                            .scaledToFill()
                                            .frame(width: 20, height: 20)
                                            .clipShape(Circle())
                                    }
                                }
                                .id(photoURL)
                                .accessibilityHidden(true)
                            }
                            Text(verbatim: sender)
                                .accessibilityLabel("Expéditeur")
                                .accessibilityValue(sender)
                        }
                    }
                }
                if let thread = composition.thread, thread.action == .reply {
                    ReplyRecipients(letter: thread.letter, mailbox: mailbox, draft: editing, focusMessage: { focus = .message }) {
                        guard let forward = MailComposition(action: .forward, threadID: thread.id, letter: thread.letter) else { return }
                        cancel()
                        onForward(forward)
                    }
                    .disabled(sending)
                } else {
                    GridRow(alignment: .top) {
                        Text("À")
                            .font(CourrierFont.recipientLabel)
                            .padding(.top, 3)
                            .accessibilityHidden(true)
                        RecipientField(mailbox: mailbox, text: editing.recipients, disabled: sending,
                                       isCompact: !isSheet, autofocus: !resumingDraft) {
                            focus = .subject
                        }
                    }
                }
                if showsSenderAndSubject, isSheet {
                    GridRow(alignment: .firstTextBaseline) {
                        Text("Objet")
                            .font(CourrierFont.fieldLabel)
                            .accessibilityHidden(true)
                        subjectField
                    }
                }
            }
            .textFieldStyle(.plain)
            .zIndex(1)
            if showsSenderAndSubject, !isSheet {
                subjectField
                    .font(CourrierFont.sectionTitle)
                    .textFieldStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 6) {
                if isSheet {
                    Text(messageLabel)
                        .font(CourrierFont.fieldLabel)
                }
                TextEditor(text: editing.note)
                    .background {
                        if resumingDraft { DraftInsertionPoint() }
                    }
                    .frame(minHeight: forwarded == nil ? messageHeight : 96)
                    .focused($focus, equals: .message)
                    .modifier(ComposeMessageStyle(
                        placeholder: messagePlaceholder,
                        isEmpty: draft.note.isEmpty
                    ))
                    .accessibilityLabel(composition.thread?.action == .forward
                                        ? "Texte du message (facultatif)" : "Texte du message")
                    .disabled(sending)
            }
            ComposeAttachmentList(attachments: editing.attachments)
                .disabled(sending || importingAttachments)
            if let forwarded {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Message transféré")
                        .font(CourrierFont.callout(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("De : \(forwarded.letter.sender)")
                        Text("Objet : \(forwarded.envelope.subject)")
                    }
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    LetterBody(letter: forwarded.letter)
                }
            }
        }
    }

    private var subjectField: some View {
        TextField("Objet", text: editing.subject,
                  prompt: presentation == .sheet
                      ? Text("Ajouter un objet")
                      : Text("Objet").foregroundStyle(.secondary))
            .accessibilityLabel("Objet")
            .focused($focus, equals: .subject)
            .disabled(sending)
    }

    @ViewBuilder private var deliveryStatus: some View {
        if error != nil || store.failure != nil || !mailbox.connected || !mailbox.canSend {
            VStack(alignment: .leading, spacing: 8) {
                if let error = error ?? store.failure {
                    CourrierIcon.warning.label(error)
                        .font(CourrierFont.callout())
                        .foregroundStyle(.secondary)
                }
                if !mailbox.connected {
                    Text("Mode démo · Envoi indisponible").font(CourrierFont.callout()).foregroundStyle(.secondary)
                } else if !mailbox.canSend {
                    authorization
                }
            }
        }
    }

    private var canSend: Bool {
        !sending && !importingAttachments && mailbox.canSend && !mailbox.connecting
            && !draft.recipients.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!composition.requiresBody(hasAttachments: !draft.attachments.isEmpty)
                || !draft.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    @ViewBuilder
    private var attachmentAction: some View {
        if composition.thread?.action != .forward {
            ComposeAttachmentButton(attachments: editing.attachments, importing: $importingAttachments)
                .disabled(sending)
        }
    }

    private var actions: some View {
        HStack {
            if sending { ProgressView().controlSize(.small) }
            if presentation == .sheet {
                Button("Fermer", action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .disabled(sending)
            }
            ComposeSendButton(canSend: canSend, action: send)
        }
    }

    private var messageLabel: String {
        switch composition.thread?.action {
        case .reply: "Réponse"
        case .forward: "Message facultatif"
        case nil: "Message"
        }
    }

    private var messagePlaceholder: String? {
        guard presentation != .sheet else { return nil }
        return composition.thread?.action == .forward ? "Ajouter un message (facultatif)…" : "Écrire un message…"
    }

    private var authorization: some View {
        VStack(alignment: .leading, spacing: 8) {
            if mailbox.connecting {
                ProgressView("Autorisation dans le navigateur…").controlSize(.small)
            } else {
                if let notice = mailbox.notice {
                    Text(notice).font(CourrierFont.callout()).foregroundStyle(.secondary)
                }
                Button("Autoriser l’envoi", action: authorizeSending)
            }
        }
    }

    private func cancel() {
        guard !sending else { return }
        store.flush(composition.id)
        if mailbox.connecting { cancelAuthorization() }
        onClose()
    }

    private func send() {
        guard canSend else { return }
        let fields = draft
        sending = true
        error = nil
        Task {
            defer { sending = false }
            do {
                let sent = try await mailbox.send(composition, recipients: fields.recipients, cc: fields.cc ?? "",
                                                  bcc: fields.bcc ?? "", subject: fields.subject,
                                                  note: fields.note, attachments: fields.attachments)
                onSent(sent)
                onClose()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

// TextEditor has no selection binding on macOS 14. Set the caret once, after SwiftUI applies focus.
private struct DraftInsertionPoint: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let marker = NSView()
        DispatchQueue.main.async { [weak marker] in
            guard let editor = marker?.window?.firstResponder as? NSTextView,
                  !editor.isFieldEditor else { return }
            let end = NSRange(location: editor.string.utf16.count, length: 0)
            editor.setSelectedRange(end)
            editor.scrollRangeToVisible(end)
        }
        return marker
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct ComposeMessageStyle: ViewModifier {
    let placeholder: String?
    let isEmpty: Bool

    func body(content: Content) -> some View {
        content
            .font(CourrierFont.messageBody)
            .scrollContentBackground(.hidden)
            // Align the editor's text with the placeholder and the surrounding fields.
            .padding(.leading, placeholder == nil ? 0 : -5)
            .overlay(alignment: .topLeading) {
                if isEmpty, let placeholder {
                    Text(placeholder)
                        .font(CourrierFont.messageBody)
                        .foregroundStyle(.tertiary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

struct ComposeSendButton: View {
    let canSend: Bool
    let action: () -> Void

    @ViewState private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let highlighted = hovered && canSend
        let shape = RoundedRectangle(cornerRadius: 10)
        let labelColor: Color = colorScheme == .dark ? .black : .white
        Button(action: action) {
            Text("Envoyer")
                .font(CourrierFont.body)
                .foregroundStyle(labelColor)
                .padding(8)
                .background(shape.fill(.tint))
                .overlay {
                    shape.fill(.white.opacity(highlighted ? 0.12 : 0))
                        .allowsHitTesting(false)
                }
                .contentShape(shape)
        }
        .buttonStyle(SendPressStyle(reduceMotion: reduceMotion))
        .animation(reduceMotion ? nil : CourrierMotion.button, value: highlighted)
        .onHover { hovered = $0 }
        .disabled(!canSend)
    }
}

private struct SendPressStyle: ButtonStyle {
    let reduceMotion: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(configuration.isPressed || reduceMotion ? nil : CourrierMotion.button,
                       value: configuration.isPressed)
    }
}
