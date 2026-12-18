import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

struct ReplyRecipients: View {
    let letter: Letter
    let mailbox: Mailbox
    @Binding var draft: DraftFields
    let focusMessage: () -> Void
    let forward: () -> Void

    @AppStorage(DomainLogoService.keyPreference) private var logoKey = ""
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var focus: Field?
    private enum Field { case to, cc, bcc }

    private func name(for addresses: [String]) -> String {
        let sender = MailSender(letter.sender)
        guard letter.envelope != nil else { return sender.label }
        guard let first = addresses.first else { return draft.recipients }
        let matchesSender = sender.address?.caseInsensitiveCompare(first) == .orderedSame
            || (sender.address == nil && letter.sentTo == nil && letter.envelope?.replyAddresses.first == first)
        let primary = matchesSender ? sender.label : first
        return ([primary] + addresses.dropFirst()).joined(separator: ", ")
    }

    private func logoURL(for address: String?) -> URL? {
        guard let first = address, letter.envelope?.replyAddresses.first == first,
              let domain = LogoDomain.fromHeader(first) else { return nil }
        return DomainLogoService.imageURL(domain: domain, key: logoKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("À").font(CourrierFont.recipientLabel)
                    .padding(.trailing, 6)
                    .accessibilityHidden(true)
                let addresses = try? MailAddress.recipients(draft.recipients)
                if focus == .to || (letter.envelope != nil && addresses == nil) {
                    TextField("Adresses séparées par des virgules", text: $draft.recipients)
                        .accessibilityLabel("Destinataires")
                        .focused($focus, equals: .to)
                        .onSubmit(focusMessage)
                } else {
                    ReplyContact(name: name(for: addresses ?? []), addresses: addresses ?? [],
                                 logoURL: logoURL(for: addresses?.first))
                }
                options
            }
            .zIndex(2)
            if let cc = Binding($draft.cc) {
                copyField("Cc", label: "Copie", text: cc, field: .cc)
                    .zIndex(1)
            }
            if let bcc = Binding($draft.bcc) {
                copyField("Cci", label: "Copie cachée", text: bcc, field: .bcc)
            }
        }
        .font(CourrierFont.body)
        .textFieldStyle(.plain)
    }

    private var options: some View {
        Menu {
            if let envelope = letter.envelope, let all = envelope.replyAll(excluding: mailbox.replyAccount) {
                Button("Répondre à tous", systemImage: "arrowshape.turn.up.left.2") {
                    draft.includeRecipients(to: all.to, cc: all.cc, replacing: envelope.replyAddresses)
                }
            }
            Button("Transférer", systemImage: "arrowshape.turn.up.right", action: forward)
            Divider()
            Button("Ajouter en copie", systemImage: "person.badge.plus") {
                if draft.cc == nil { draft.cc = "" }
                focus = .cc
            }
            Button("Ajouter en copie cachée", systemImage: "eye.slash") {
                if draft.bcc == nil { draft.bcc = "" }
                focus = .bcc
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Options de réponse")
        .help("Options de réponse")
    }

    private func copyField(_ title: String, label: String, text: Binding<String>, field: Field) -> some View {
        let otherCopy = field == .cc ? draft.bcc : draft.cc
        let excluded = MailAddress.fromHeader(draft.recipients) + MailAddress.fromHeader(otherCopy)
        return HStack(spacing: 12) {
            Text(title).font(CourrierFont.recipientLabel).foregroundStyle(.secondary)
            RecipientField(mailbox: mailbox, text: text, disabled: !isEnabled, isCompact: true,
                           autofocus: focus == field, label: label, placeholder: "Nom ou adresse e-mail",
                           excludedAddresses: excluded) {
                if field == .cc && draft.bcc != nil { focus = .bcc }
                else { focusMessage() }
            }
            .focused($focus, equals: field)
            if text.wrappedValue.isEmpty {
                Button {
                    if field == .cc { draft.cc = nil } else { draft.bcc = nil }
                } label: {
                    CourrierIcon.close.image(size: 12)
                }
                .buttonStyle(RowActionButtonStyle())
                .accessibilityLabel("Masquer le champ \(title)")
            }
        }
        .frame(minHeight: 24)
    }
}

private struct ReplyContact: View {
    let name: String
    let addresses: [String]
    let logoURL: URL?

    @ViewState private var hoveringName = false
    @ViewState private var hoveringCard = false
    @ViewState private var showingCard = false
    @ViewState private var copied: String?

    var body: some View {
        HStack(spacing: 6) {
            if let logoURL, let logo = DomainLogoService.shared.cachedImage(at: logoURL) {
                Image(nsImage: logo).resizable().scaledToFit()
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
            }
            Text(verbatim: name).lineLimit(1).truncationMode(.middle)
        }
        .frame(minHeight: 24)
        .contentShape(Rectangle())
        .onHover { hoveringName = $0 }
        .task(id: logoURL) {
            if let logoURL { _ = await DomainLogoService.shared.image(at: logoURL) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(addresses.joined(separator: ", "))
        .accessibilityActions {
            ForEach(addresses, id: \.self) { address in
                Button("Copier \(address)") { copy(address) }
            }
        }
        .overlay(alignment: .topLeading) {
            if showingCard && !addresses.isEmpty {
                addressCard
                    .fixedSize()
                    .onHover { hoveringCard = $0 }
                    .offset(y: 24)
            }
        }
        .task(id: hoveringName || hoveringCard) {
            let show = hoveringName || hoveringCard
            guard show != showingCard else { return }
            // Leave time to cross from the name to the copy button.
            do { try await Task.sleep(for: .milliseconds(show ? 180 : 140)) } catch { return }
            showingCard = show
            if !show { copied = nil }
        }
    }

    private var addressCard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(addresses, id: \.self) { address in
                    Button { copy(address) } label: {
                        HStack(spacing: 6) {
                            Text(verbatim: address).lineLimit(1).truncationMode(.middle)
                            Image(systemName: copied == address ? "checkmark" : "doc.on.doc")
                                .foregroundStyle(.secondary)
                                .frame(width: 14)
                        }
                        .font(CourrierFont.callout())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(copied == address ? "Adresse copiée" : "Copier l’adresse e-mail")
                }
            }
        }
        .frame(maxWidth: 300)
        .frame(height: CGFloat(min(addresses.count, 4)) * 30)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary).allowsHitTesting(false) }
        .shadow(color: .black.opacity(0.13), radius: 5, y: 2)
    }

    private func copy(_ address: String) {
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(address, forType: .string) { copied = address }
    }
}
