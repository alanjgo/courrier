import AppKit
import QuickLook
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

// The Command Line Tools SDK exposes a State macro without its compiler plugin.
private typealias ViewState<Value> = SwiftUI.State<Value>

@main
enum CourrierLaunch {
    @MainActor
    static func main() {
        if Bundle.main.bundleIdentifier == BackgroundMailService.identifier {
            BackgroundMailService.runHelper()
        } else {
            CourrierApp.main()
        }
    }
}

struct CourrierApp: App {
    @NSApplicationDelegateAdaptor(CourrierAppearanceDelegate.self) private var appearanceDelegate

    var body: some Scene {
        Window("", id: "courrier") {
            InboxView(demoOnly: CommandLine.arguments.contains("--demo"))
                .frame(minWidth: 700, minHeight: 490)
                .environment(\.locale, Locale(identifier: "en_US"))
                .font(CourrierFont.body)
        }
        .defaultSize(width: 1040, height: 700)
        .commands {
            MailboxCommands()
        }
    }
}

private enum MailDisplay: String, CaseIterable {
    static let preferenceKey = "mailDisplay"

    case compact
    case sidePeak
    case onePage

    private static let compactLight = Image.demoPreview(named: "compact-light")
    private static let compactDark = Image.demoPreview(named: "compact-dark")
    private static let sidePeakLight = Image.demoPreview(named: "side-peak-light")
    private static let sidePeakDark = Image.demoPreview(named: "side-peak-dark")

    private static let onePageLight = Image.demoPreview(named: "one-page-light")
    private static let onePageDark = Image.demoPreview(named: "one-page-dark")

    var title: String {
        switch self {
        case .compact: "Compact"
        case .sidePeak: "Side pane"
        case .onePage: "One page"
        }
    }

    func preview(for colorScheme: ColorScheme) -> Image {
        switch (self, colorScheme == .dark) {
        case (.compact, false): Self.compactLight
        case (.compact, true): Self.compactDark
        case (.sidePeak, false): Self.sidePeakLight
        case (.sidePeak, true): Self.sidePeakDark
        case (.onePage, false): Self.onePageLight
        case (.onePage, true): Self.onePageDark
        }
    }
}

private enum AccountPreference: CaseIterable, Identifiable {
    case display
    case appearance
    case logos
    case notifications
    case shortcuts
    case feedback

    var id: Self { self }

    var title: String {
        switch self {
        case .display: "Display"
        case .appearance: "Appearance"
        case .logos: "Logos"
        case .notifications: "Notifications"
        case .shortcuts: "Shortcuts"
        case .feedback: "Feedback"
        }
    }

    var icon: CourrierIcon {
        switch self {
        case .display: .layout
        case .appearance: .sun
        case .logos: .photo
        case .notifications: .bell
        case .shortcuts: .keyboard
        case .feedback: .envelope
        }
    }
}

private struct SidebarVisibilityKey: FocusedValueKey {
    typealias Value = Binding<Bool>
}

private struct NewMessageActionKey: FocusedValueKey {
    typealias Value = @MainActor () -> Void
}

private struct ShowDemoActionKey: FocusedValueKey {
    typealias Value = @MainActor () -> Void
}

private struct OpenSettingsActionKey: FocusedValueKey {
    typealias Value = @MainActor () -> Void
}

private struct RefreshMailboxActionKey: FocusedValueKey {
    typealias Value = @MainActor () -> Void
}

private extension FocusedValues {
    var showDemoAction: ShowDemoActionKey.Value? {
        get { self[ShowDemoActionKey.self] }
        set { self[ShowDemoActionKey.self] = newValue }
    }

    var openSettingsAction: OpenSettingsActionKey.Value? {
        get { self[OpenSettingsActionKey.self] }
        set { self[OpenSettingsActionKey.self] = newValue }
    }

    var sidebarVisible: Binding<Bool>? {
        get { self[SidebarVisibilityKey.self] }
        set { self[SidebarVisibilityKey.self] = newValue }
    }

    var newMessageAction: NewMessageActionKey.Value? {
        get { self[NewMessageActionKey.self] }
        set { self[NewMessageActionKey.self] = newValue }
    }

    var refreshMailboxAction: RefreshMailboxActionKey.Value? {
        get { self[RefreshMailboxActionKey.self] }
        set { self[RefreshMailboxActionKey.self] = newValue }
    }
}

private struct MailboxCommands: Commands {
    @FocusedValue(\.showDemoAction) private var showDemoAction
    @FocusedValue(\.openSettingsAction) private var openSettingsAction
    @FocusedBinding(\.sidebarVisible) private var sidebarVisible: Bool?
    @FocusedValue(\.newMessageAction) private var newMessageAction
    @FocusedValue(\.refreshMailboxAction) private var refreshMailboxAction

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { openSettingsAction?() }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(openSettingsAction == nil)
        }
        CommandGroup(after: .newItem) {
            if let showDemoAction {
                Button("Try the Demo", action: showDemoAction)
            }
            Button("New Message") { newMessageAction?() }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(newMessageAction == nil)
        }
        CommandGroup(after: .toolbar) {
            Button(sidebarVisible == true ? "Hide Sidebar" : "Show Sidebar") {
                if let visible = sidebarVisible { sidebarVisible = !visible }
            }
            .keyboardShortcut("b", modifiers: .command)
            .disabled(sidebarVisible == nil)

            Button("Refresh Mailbox") { refreshMailboxAction?() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(refreshMailboxAction == nil)
        }
    }
}

struct InboxView: View {
    @StateObject private var updates = AppUpdates()

    private struct ComposerDraft {
        let composition: MailComposition
        let displayMode: MailDisplay
        let onSent: (SentMail) -> Void
    }

    @AppStorage("sidebarVisible") private var sidebarVisible = true
    @AppStorage(MailDisplay.preferenceKey) private var displayMode = MailDisplay.compact
    @AppStorage(CourrierAppearance.preferenceKey) private var appearance = CourrierAppearance.system
    @AppStorage(DomainLogoService.keyPreference) private var logoKey = ""
    @ViewState private var showingDrafts = false
    @ViewState private var showingDemo = false
    @ViewState private var mailbox: Mailbox

    @MainActor init(mailbox: Mailbox? = nil, demoOnly: Bool = false) {
        _showingDemo = ViewState(initialValue: demoOnly)
        _mailbox = ViewState(initialValue: mailbox ?? Mailbox(demoOnly: demoOnly))
    }
    @ViewState private var destination: MailboxDestination = .inbox
    @ViewState private var path: [String] = []
    @ViewState private var openedFromUnread: Set<String> = []
    @ViewState private var connection: Task<Void, Never>?
    @ViewState private var accountMenuOpen = false
    @ViewState private var confirmsDisconnection = false
    @ViewState private var accountMenuHovered = false
    @ViewState private var accountSettingsPresented = false
    @ViewState private var accountPreference = AccountPreference.display
    @ViewState private var feedbackDraft = FeedbackSettings.Draft()
    @ViewState private var composerDraft: ComposerDraft?
    @ViewState private var sidePeakReadingWidth: CGFloat?
    @ViewState private var newMessageButtonHovered = false
    @ViewState private var composeDismissalRequested = false
    @ViewState private var headerHeight: CGFloat = 0
    @ViewState private var headerOffset: CGFloat = 0
    @ViewState private var scrollAnchor: CGFloat = 0
    @ViewState private var onePageSearchOpen = false
    @ViewState private var searchText = ""
    @ViewState private var focusSearchWhenShown = false
    @FocusState private var searchFocused: Bool
    @Environment(\.calendar) private var calendar
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accent: Color {
        colorScheme == .dark ? Color(red: 0.49, green: 0.79, blue: 0.72) : Color(red: 0.12, green: 0.41, blue: 0.35)
    }

    private var onePage: Bool { displayMode == .onePage }
    private var showsSidebar: Bool { !onePage && sidebarVisible }
    private var draftsVisible: Bool { showingDrafts && mailbox.searchQuery == nil }
    private var isComposing: Bool { composerDraft != nil }
    private var compactDraft: ComposerDraft? { composerDraft?.displayMode != .sidePeak ? composerDraft : nil }
    private var sidePeakDraft: ComposerDraft? { composerDraft?.displayMode == .sidePeak ? composerDraft : nil }
    private var blocksMailboxInput: Bool { compactDraft != nil || accountSettingsPresented }

    private var newMessageAction: NewMessageActionKey.Value? {
        guard !isComposing, !accountSettingsPresented, !mailbox.restoring, !mailbox.connecting else { return nil }
        return startNewMessage
    }

    private var refreshMailboxAction: RefreshMailboxActionKey.Value? {
        guard !isComposing, !accountSettingsPresented, !showingDrafts, mailbox.searchQuery == nil, mailbox.connected,
              !mailbox.loading, !mailbox.connecting, !mailbox.modifying else { return nil }
        return {
            Task { await mailbox.refresh() }
        }
    }

    private var canSearch: Bool {
        !isComposing && !mailbox.restoring && !mailbox.connecting
    }

    private func focusSearch() -> Bool {
        guard canSearch else { return false }
        closeConversation()
        accountMenuOpen = false
        if onePage { headerOffset = 0 }
        if onePage && !onePageSearchOpen {
            focusSearchWhenShown = true
            let expand = Animation.timingCurve(0.25, 0.8, 0.35, 1, duration: 0.24)
            withAnimation(CourrierMotion.pointer(expand, reduceMotion: reduceMotion)) {
                onePageSearchOpen = true
            }
        } else if onePage || sidebarVisible {
            searchFocused = true
        } else {
            focusSearchWhenShown = true
            sidebarVisible = true
        }
        return true
    }

    private var openSettingsAction: OpenSettingsActionKey.Value? {
        guard !blocksMailboxInput else { return nil }
        return openSettings
    }

    var body: some View {
        ZStack {
            if mailbox.connected || showingDemo {
                mailboxContent
                    .focusedSceneValue(\.sidebarVisible, blocksMailboxInput || onePage ? nil : $sidebarVisible)
                    .focusedSceneValue(\.newMessageAction, newMessageAction)
                    .focusedSceneValue(\.refreshMailboxAction, refreshMailboxAction)
            } else if mailbox.restoring {
                ProgressView("Opening Courrier…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GmailWelcomeView(accent: accent, connecting: mailbox.connecting, notice: mailbox.notice,
                                 connect: connectionAction, cancel: cancelAuthorization)
                    .overlay(alignment: .topTrailing) { updateButton.padding(12) }
                    .focusedSceneValue(\.showDemoAction, showDemoAction)
            }
        }
        .focusedSceneValue(\.openSettingsAction, openSettingsAction)
        .sheet(isPresented: $accountSettingsPresented) {
            accountSettingsSheet
                .background(SettingsSheetDismissal { accountSettingsPresented = false })
        }
        .onChange(of: appearance) { _, selection in
            selection.apply(to: NSApplication.shared)
        }
        .task { updates.start() }
        .task { await mailbox.start() }
        .onChange(of: ObjectIdentifier(mailbox.drafts)) {
            showingDrafts = false
            composerDraft = nil
            closeConversation()
        }
        .onChange(of: mailbox.searchQuery) { _, query in
            if query == nil { searchText = "" }
        }
        .onChange(of: mailbox.connected) { _, connected in
            showingDemo = false
            if !connected {
                destination = .inbox
                mailbox.select(.inbox)
                openedFromUnread = []
            }
        }
    }

    private var showDemoAction: ShowDemoActionKey.Value? {
        guard !mailbox.connecting, !accountSettingsPresented else { return nil }
        return { showingDemo = true }
    }

    private var mailboxContent: some View {
        mailboxLayout
        .overlay(alignment: .topLeading) {
            if !onePage && !sidebarVisible {
                sidebarToggle
            }
        }
        .overlayPreferenceValue(AccountButtonBounds.self) { anchor in
            if accountMenuOpen, let anchor {
                accountPopover(anchoredTo: anchor)
            }
        }
        .background {
            MailboxShortcuts(archive: {
                guard !isComposing, let conversation = openedConversation,
                      mailbox.canChangeConversation, mailbox.offersArchiving(conversation) else { return false }
                mailbox.modify(conversation.id, action: .archive)
                return true
            }, search: focusSearch, navigate: navigateConversation)
        }
        .background(alignment: .topLeading) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: SidebarLayout.separatorWidth)
                .padding(.leading, SidebarLayout.width)
                .ignoresSafeArea(.container, edges: .top)
                .opacity(showsSidebar ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .disabled(blocksMailboxInput)
        .allowsHitTesting(!blocksMailboxInput)
        .accessibilityHidden(blocksMailboxInput)
        .overlay { compactComposerOverlay }
        .tint(accent)
        .alert("Sign out of Gmail?", isPresented: $confirmsDisconnection) {
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
            Button("Sign Out", role: .destructive) {
                _ = mailbox.disconnect()
            }
        } message: {
            Text("Courrier will return to the sign-in screen. Your drafts will stay on this Mac.")
        }
        .onChange(of: mailbox.conversations.map(\.id)) { _, ids in
            if let id = path.last, !ids.contains(id) { closeConversation() }
        }
        .onChange(of: mailbox.drafts.items.isEmpty) { _, empty in
            if empty && !onePage { showingDrafts = false }
        }
        .onChange(of: displayMode) { _, mode in
            onePageSearchOpen = mode == .onePage && !searchText.isEmpty
            if mode != .onePage && mailbox.drafts.items.isEmpty { showingDrafts = false }
        }
        .onChange(of: searchText) { _, text in
            let previous = mailbox.searchQuery
            mailbox.search(text)
            if previous != mailbox.searchQuery && !path.isEmpty { closeConversation() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            mailbox.drafts.flushAll()
        }
        .onDisappear { mailbox.drafts.flushAll() }
        .onChange(of: sidebarVisible) { _, visible in
            if !visible {
                accountMenuOpen = false
                accountMenuHovered = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            accountMenuOpen = false
            mailbox.drafts.flushAll()
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            CourrierIcon.search.image(size: SidebarLayout.iconSize - 2)
                .frame(width: SidebarLayout.iconSize)
                .foregroundStyle(.secondary)
            searchEditor
        }
        .font(CourrierFont.custom(.medium, size: CourrierFont.controlPointSize))
        .padding(.horizontal, SidebarLayout.rowPadding)
        .frame(maxWidth: .infinity, minHeight: SidebarLayout.rowHeight)
        .background(.quaternary.opacity(0.65), in: RoundedRectangle(cornerRadius: 7))
        .help("Name, email address, subject, or message (/)")
        .disabled(!canSearch)
    }

    @ViewBuilder private var searchEditor: some View {
        TextField("Search mail", text: $searchText, prompt: onePage ? Text("") : Text("Search"))
            .textFieldStyle(.plain)
            .focused($searchFocused)
            .onAppear {
                guard focusSearchWhenShown else { return }
                focusSearchWhenShown = false
                searchFocused = true
            }
            .onSubmit { searchFocused = false }
            .onExitCommand {
                if onePage { closeOnePageSearch() }
                else if searchText.isEmpty { searchFocused = false }
                else { searchText = "" }
            }
        if onePage || !searchText.isEmpty {
            Button {
                if onePage {
                    closeOnePageSearch()
                } else {
                    searchText = ""
                    searchFocused = true
                }
            } label: {
                CourrierIcon.clearSearch.label(onePage ? "Close search" : "Clear search")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(onePage ? "Close search" : "Clear search")
        } else if !searchFocused {
            Text(verbatim: "/")
                .font(CourrierFont.callout(.medium).monospaced())
                .foregroundStyle(.secondary)
                .frame(width: 19, height: 20)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                .accessibilityHidden(true)
        }
    }

    private var mailboxLayout: some View {
        let sidePeakConversation = displayMode == .sidePeak ? openedConversation : nil
        let showsSidePeak = sidePeakConversation != nil || sidePeakDraft != nil
        return HStack(spacing: 0) {
            if showsSidebar {
                sidebar
                    .frame(width: SidebarLayout.width)
                    .transition(.offset(x: -24).combined(with: .opacity))
                Color.clear.frame(width: SidebarLayout.separatorWidth)
            }
            Group {
                if displayMode != .sidePeak {
                    NavigationStack(path: $path) {
                        inbox
                            .navigationDestination(for: String.self) { id in
                                if let conversation = mailbox.conversations.first(where: { $0.id == id }) {
                                    readingPage(conversation, inSidePeak: false)
                                }
                            }
                    }
                } else {
                    inbox
                }
            }
            .disabled(sidePeakDraft != nil)
        }
        .overlay {
            if onePage {
                GeometryReader { geometry in
                    // Keep both controls outside the scrollable text column.
                    let margin = path.isEmpty
                        ? max(64, (geometry.size.width - 800) / 2 + 10)
                        : max(64, (geometry.size.width - ReadingView.columnWidth) / 2 - 8)
                    onePageFooter(accountWidth: min(SidebarLayout.width, margin))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .accessibilityHidden(showsSidePeak)
        .overlay {
            GeometryReader { geometry in
                let maximumSidePeakWidth = min(geometry.size.width * 0.60, 760)
                let minimumSidePeakWidth = min(400, maximumSidePeakWidth)
                let resizesReadingPanel = sidePeakConversation != nil && sidePeakDraft == nil
                let readingWidth = max(minimumSidePeakWidth,
                                       min(sidePeakReadingWidth ?? maximumSidePeakWidth, maximumSidePeakWidth))
                ZStack(alignment: .trailing) {
                    if showsSidePeak {
                        Rectangle()
                            .fill(.black.opacity(0.10))
                            .onTapGesture {
                                if sidePeakDraft != nil {
                                    composeDismissalRequested.toggle()
                                } else {
                                    closeConversation()
                                }
                            }
                            .accessibilityHidden(true)
                            .transition(.opacity)
                    }
                    if showsSidePeak {
                        ZStack {
                            if let sidePeakConversation {
                                readingPage(sidePeakConversation, inSidePeak: true)
                                    .frame(width: readingWidth)
                                    .opacity(sidePeakDraft == nil ? 1 : 0)
                                    .disabled(sidePeakDraft != nil)
                                    .accessibilityHidden(sidePeakDraft != nil)
                            }
                            if let sidePeakDraft {
                                composer(sidePeakDraft, presentation: .sidePeak)
                            }
                        }
                        .frame(width: resizesReadingPanel ? readingWidth : maximumSidePeakWidth)
                        .frame(maxHeight: .infinity)
                        .background {
                            Color(nsColor: .textBackgroundColor)
                                .shadow(color: .black.opacity(0.14), radius: 16, x: -5)
                        }
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(Color(nsColor: .separatorColor))
                                .frame(width: 1)
                                .allowsHitTesting(false)
                        }
                        .overlay(alignment: .leading) {
                            if resizesReadingPanel {
                                SidePeakResizeHandle(width: readingWidth) { width in
                                    sidePeakReadingWidth = max(minimumSidePeakWidth, min(width, maximumSidePeakWidth))
                                }
                                .frame(width: 8)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("Reading pane width")
                                .accessibilityValue("\(Int(readingWidth)) points")
                                .accessibilityAdjustableAction { direction in
                                    switch direction {
                                    case .increment:
                                        sidePeakReadingWidth = min(readingWidth + 20, maximumSidePeakWidth)
                                    case .decrement:
                                        sidePeakReadingWidth = max(readingWidth - 20, minimumSidePeakWidth)
                                    @unknown default:
                                        break
                                    }
                                }
                            }
                        }
                        .transition(reduceMotion ? .identity : .move(edge: .trailing))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            }
            .allowsHitTesting(showsSidePeak)
        }
        .clipped()
    }

    private var compactComposerOverlay: some View {
        GeometryReader { geometry in
            let shape = RoundedRectangle(cornerRadius: 16)
            let isDark = colorScheme == .dark
            ZStack {
                if let compactDraft {
                    Button {
                        composeDismissalRequested.toggle()
                    } label: {
                        Color.black.opacity(isDark ? 0.28 : 0.16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
                    .transition(.opacity)

                    composer(compactDraft, presentation: .compact)
                        .frame(width: min(568, geometry.size.width - 48),
                               height: min(400, geometry.size.height - 64))
                        .background(Color(nsColor: .windowBackgroundColor), in: shape)
                        .clipShape(shape)
                        .overlay {
                            shape.strokeBorder(.primary.opacity(isDark ? 0.12 : 0.08))
                                .allowsHitTesting(false)
                        }
                        .shadow(color: .black.opacity(isDark ? 0.32 : 0.18), radius: 24, y: 8)
                        .offset(y: -20)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Compose")
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .allowsHitTesting(compactDraft != nil)
    }

    private func composer(_ draft: ComposerDraft, presentation: ComposeView.Presentation) -> some View {
        ComposeView(composition: draft.composition, mailbox: mailbox, presentation: presentation,
                    dismissalRequest: composeDismissalRequested,
                    authorizeSending: authorizeGmail, cancelAuthorization: cancelAuthorization,
                    onForward: { presentComposer($0, onSent: draft.onSent) },
                    onClose: {
                        withAnimation(composerMotion(draft.displayMode, opening: false)) {
                            composerDraft = nil
                        }
                    }, onSent: draft.onSent)
            .id(draft.composition.id)
    }

    private func startNewMessage() {
        presentComposer(MailComposition()) { _ in
            Task { await mailbox.refresh() }
        }
    }

    private func presentComposer(_ composition: MailComposition, onSent: @escaping (SentMail) -> Void) {
        guard !isComposing, !accountSettingsPresented else { return }
        accountMenuOpen = false
        focusSearchWhenShown = false
        searchFocused = false
        withAnimation(composerMotion(displayMode, opening: true)) {
            composerDraft = ComposerDraft(composition: composition, displayMode: displayMode, onSent: onSent)
        }
    }

    private func composerMotion(_ mode: MailDisplay, opening: Bool) -> Animation? {
        let animation = mode != .sidePeak
            ? (opening ? CourrierMotion.composerIn : CourrierMotion.composerOut)
            : (opening ? CourrierMotion.panelIn : CourrierMotion.panelOut)
        return CourrierMotion.pointer(animation, reduceMotion: reduceMotion)
    }

    private var sidebarToggle: some View {
        SidebarToggleButton(isVisible: sidebarVisible) {
            withAnimation(CourrierMotion.pointer(CourrierMotion.sidebar, reduceMotion: reduceMotion)) {
                sidebarVisible.toggle()
            }
        }
            .padding(.leading, SidebarLayout.horizontalPadding)
            .frame(height: SidebarLayout.headerHeight)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                sidebarToggle
                Spacer(minLength: 0)
                newMessageButton
                    .padding(.trailing, SidebarLayout.horizontalPadding)
            }

            VStack(alignment: .leading, spacing: 20) {
                sidebarNavigation
                    .padding(.horizontal, SidebarLayout.horizontalPadding)
                Spacer(minLength: 0)
                accountButton()
                    .padding(.horizontal, SidebarLayout.horizontalPadding)
                    .anchorPreference(key: AccountButtonBounds.self, value: .bounds) { $0 }
            }
            .padding(.top, SidebarLayout.navigationTopPadding)
            .padding(.bottom, 14)
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar")
    }

    private var sidebarNavigation: some View {
        VStack(alignment: .leading, spacing: SidebarLayout.navigationSpacing) {
            searchField
            VStack(alignment: .leading, spacing: 2) {
                ForEach(MailboxDestination.allCases) { item in
                    SidebarRow(title: item.title, icon: item.icon, accent: accent,
                               selected: !showingDrafts && destination == item && mailbox.searchQuery == nil) {
                        if showingDrafts || destination != item || !path.isEmpty || mailbox.searchQuery != nil {
                            selectMailbox(item)
                        }
                    }
                }
                if !mailbox.drafts.items.isEmpty {
                    SidebarRow(title: "Drafts", icon: .newMessage, accent: accent, selected: draftsVisible) {
                        selectMailbox(nil)
                    }
                }
            }
            .disabled(isComposing)
        }
    }

    private func selectMailbox(_ item: MailboxDestination?) {
        closeConversation()
        mailbox.endSearch()
        searchFocused = false
        onePageSearchOpen = false
        showingDrafts = item == nil
        if let item {
            destination = item
            mailbox.select(item.folder)
        }
    }

    private func onePageFooter(accountWidth: CGFloat) -> some View {
        HStack(alignment: .bottom) {
            accountButton(compact: accountWidth < 160)
                .padding(.horizontal, SidebarLayout.horizontalPadding)
                .frame(width: accountWidth, alignment: .leading)
                .frame(width: SidebarLayout.width, alignment: .leading)
                .anchorPreference(key: AccountButtonBounds.self, value: .bounds) { $0 }
                .padding(.bottom, 14)
            Spacer()
            Button(action: startNewMessage) {
                Image(systemName: "plus")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(Color(nsColor: .textBackgroundColor))
                    .frame(width: 54, height: 54)
                    .background(accent, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .brightness(newMessageButtonHovered ? 0.06 : 0)
            .shadow(color: accent.opacity(0.22), radius: 6, y: 3)
            .onHover { newMessageButtonHovered = $0 }
            .accessibilityLabel("New Message")
            .help("New Message (⌘N)")
            .disabled(newMessageAction == nil)
            .padding(.trailing, 22)
            .padding(.bottom, 20)
        }
        .padding(.top, 6)
    }

    private func closeOnePageSearch() {
        searchText = ""
        searchFocused = false
        withAnimation(CourrierMotion.pointer(.easeOut(duration: 0.16), reduceMotion: reduceMotion)) {
            onePageSearchOpen = false
        }
    }

    private var onePageFilters: some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: 7) {
                ForEach(MailboxDestination.allCases) { item in
                    filterButton(item == .inbox ? "All" : item.title,
                                 selected: !showingDrafts && destination == item, item: item)
                }
                filterButton("Drafts", selected: showingDrafts, item: nil)
                Spacer(minLength: 0)
            }
            .opacity(onePageSearchOpen ? 0 : 1)
            .allowsHitTesting(!onePageSearchOpen)
            .accessibilityHidden(onePageSearchOpen)

            onePageSearch
        }
        .frame(height: SidebarLayout.rowHeight)
    }

    private var onePageSearch: some View {
        // Keep the magnifier and background in place as the leading edge travels left.
        HStack(spacing: 6) {
            CourrierIcon.search.image(size: 15)
                .foregroundStyle(onePageSearchOpen ? Color.secondary : .primary)
            ZStack(alignment: .leading) {
                Text("Search")
                    .fixedSize()
                    .foregroundStyle(onePageSearchOpen ? Color.secondary : .primary)
                    .opacity(searchText.isEmpty ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                if onePageSearchOpen {
                    HStack(spacing: 8) { searchEditor }
                }
            }
        }
        .font(CourrierFont.custom(.medium, size: CourrierFont.controlPointSize))
        .padding(.horizontal, 12)
        .frame(height: onePageSearchOpen ? SidebarLayout.rowHeight : 30)
        .background(.quaternary.opacity(0.65), in: Capsule())
        .background(Color(nsColor: .textBackgroundColor), in: Capsule())
        .overlay {
            if !onePageSearchOpen {
                Button { _ = focusSearch() } label: {
                    Color.clear.contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search mail")
                .help("Search mail (/)")
            }
        }
        .disabled(!canSearch)
    }

    private func filterButton(_ title: String, selected: Bool, item: MailboxDestination?) -> some View {
        Button {
            if !selected { selectMailbox(item) }
        } label: {
            Text(title)
                .font(CourrierFont.custom(.medium, size: CourrierFont.controlPointSize))
                .foregroundStyle(selected ? Color(nsColor: .textBackgroundColor) : .primary)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(selected ? accent : Color.primary.opacity(0.06), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(item == .inbox ? "Inbox" : title)
    }

    private var newMessageButton: some View {
        Button(action: startNewMessage) {
            CourrierIcon.newMessage.image(size: 16)
        }
        .buttonStyle(ComposeButtonStyle(accent: accent, hovered: newMessageButtonHovered))
        .onHover { newMessageButtonHovered = $0 }
        .accessibilityLabel("New Message")
        .help("New Message (⌘N)")
        .disabled(newMessageAction == nil)
    }

    private func accountButton(compact: Bool = false) -> some View {
        let title = mailbox.accountName ?? (mailbox.connected ? "Gmail" : "Demo mode")
        return Button {
            searchFocused = false
            accountMenuOpen.toggle()
            if accountMenuOpen { mailbox.updateBackgroundMailStatus() }
        } label: {
            HStack(spacing: 8) {
                accountAvatar
                if !compact {
                    Text(title)
                        .font(CourrierFont.navigation)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    CourrierIcon.accountMenu.image(size: SidebarLayout.iconSize)
                        .foregroundStyle(accountMenuOpen ? accent : .secondary)
                }
            }
            .padding(.horizontal, SidebarLayout.rowPadding)
            .frame(minHeight: SidebarLayout.rowHeight)
            .background {
                if accountMenuOpen {
                    RoundedRectangle(cornerRadius: 7).fill(accent.opacity(accountMenuHovered ? 0.19 : 0.13))
                } else if accountMenuHovered {
                    RoundedRectangle(cornerRadius: 7).fill(.quaternary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { accountMenuHovered = $0 }
        .help(title)
        .accessibilityLabel(accountMenuOpen ? "Close account menu" : "Open account menu")
        .accessibilityValue(title)
    }

    private func accountPopover(anchoredTo anchor: Anchor<CGRect>) -> some View {
        GeometryReader { geometry in
            let account = geometry[anchor]
            let spacing: CGFloat = 6
            let cornerRadius: CGFloat = 7
            let outline = RoundedRectangle(cornerRadius: cornerRadius, style: .circular)
            let popover = account.insetBy(dx: spacing, dy: 0)
            let availableHeight = max(0, account.minY - 2 * spacing)

            ViewThatFits(in: .vertical) {
                accountPopoverContent.fixedSize(horizontal: false, vertical: true)
                ScrollView { accountPopoverContent }
            }
            .background {
                outline.fill(Color(nsColor: .textBackgroundColor))
                AccountPopoverDismissal(accountHeight: account.height, spacing: spacing, cornerRadius: cornerRadius) {
                    accountMenuOpen = false
                }
            }
            .clipShape(outline)
            .overlay {
                outline.strokeBorder(Color(nsColor: .separatorColor))
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            .frame(width: popover.width, height: availableHeight, alignment: .bottom)
            .offset(x: popover.minX, y: spacing)
        }
    }

    private var accountPopoverContent: some View {
        accountOptions
            .padding(.horizontal, SidebarLayout.rowPadding)
            .padding(.vertical, 8)
    }

    private func openSettings() {
        accountMenuOpen = false
        accountSettingsPresented = true
    }

    private var accountOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            SidebarRow(title: "Settings", icon: .gear, accent: accent, action: openSettings)

            Divider().padding(.horizontal, SidebarLayout.rowPadding)

            VStack(alignment: .leading, spacing: 2) {
                if mailbox.connected && !canCancelAuthorization && (!mailbox.canModify || !mailbox.canSend) {
                    SidebarRow(title: mailbox.canModify ? "Allow sending" : "Allow changes",
                               icon: .key, accent: accent, action: authorizeGmail)
                        .disabled(!canUseConnectionAction)
                }

                SidebarRow(title: connectionLabel, icon: connectionIcon, accent: accent,
                           action: connectionAction)
                    .disabled(!canUseConnectionAction)
            }
        }
    }

    private var notificationsActive: Bool {
        mailbox.backgroundMailStatus == .enabled || mailbox.backgroundMailStatus == .requiresApproval
    }

    private var canConfigureNotifications: Bool {
        (mailbox.connected || notificationsActive) && !mailbox.connecting && !mailbox.restoring
    }

    private var notificationSettings: some View {
        let title = "Notify me about new emails"
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text(title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)

                Toggle(title, isOn: Binding(
                    get: { notificationsActive },
                    set: { active in
                        if active != notificationsActive { mailbox.toggleBackgroundMail() }
                    }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }
            .disabled(!canConfigureNotifications)

            if mailbox.backgroundMailStatus == .requiresApproval {
                Button("Allow background activity…", action: BackgroundMailService.openLoginItemSettings)
            }
            if let notice = mailbox.backgroundMailNotice {
                Text(notice)
                    .font(CourrierFont.callout(.medium))
                    .foregroundStyle(.secondary)
            } else if !mailbox.connected && !notificationsActive && !mailbox.restoring && !mailbox.connecting {
                Text("Connect a Gmail account to enable notifications.")
                    .font(CourrierFont.callout())
                    .foregroundStyle(.secondary)
            }
        }
        .controlSize(.regular)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            mailbox.updateBackgroundMailStatus()
        }
    }

    private var accountSettingsSheet: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Settings")
                    .font(CourrierFont.custom(.semibold, size: 20, relativeTo: .title2))
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    accountSettingsPresented = false
                } label: {
                    CourrierIcon.close.label("Close settings", size: 12)
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(RowActionButtonStyle())
                .keyboardShortcut(.cancelAction)
                .help("Close settings")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider()

            HStack(spacing: 0) {
                VStack(spacing: 2) {
                    ForEach(AccountPreference.allCases.filter { $0 != .feedback || MailComposition.feedbackRecipient != nil }) { preference in
                        SidebarRow(title: preference.title, icon: preference.icon, accent: accent,
                                   selected: preference == accountPreference,
                                   titleFont: CourrierFont.body) {
                            accountPreference = preference
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(width: 170)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Color(nsColor: .controlBackgroundColor))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Settings sections")

                Divider()

                if accountPreference == .feedback {
                    accountPreferencePanel
                        .frame(maxHeight: .infinity, alignment: .topLeading)
                } else {
                    ScrollView {
                        accountPreferencePanel
                    }
                    .id(accountPreference)
                }
            }
        }
        .frame(width: 610, height: 330)
        .font(CourrierFont.body)
        .tint(accent)
    }

    private var accountPreferencePanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(accountPreference.title)
                .font(CourrierFont.custom(.semibold, size: 22, relativeTo: .title))
                .accessibilityAddTraits(.isHeader)
                .layoutPriority(1)

            accountPreferenceContent
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 8)
        .padding([.horizontal, .bottom], 24)
    }

    @ViewBuilder private var accountPreferenceContent: some View {
        switch accountPreference {
        case .display:
            PreferencePreviewPicker(title: "Layout", options: MailDisplay.allCases,
                                    selection: $displayMode, accent: accent, label: \.title) { mode in
                mode.preview(for: colorScheme).resizable()
            }
        case .appearance:
            CourrierAppearancePicker(selection: $appearance, accent: accent)
        case .logos:
            DomainLogoSettings(savedKey: $logoKey)
        case .notifications:
            notificationSettings
        case .shortcuts:
            ShortcutSettings()
        case .feedback:
            FeedbackSettings(draft: $feedbackDraft, mailbox: mailbox, authorizeSending: authorizeGmail,
                             cancelAuthorization: cancelAuthorization)
        }
    }

    private var accountAvatar: some View {
        let size: CGFloat = 24
        return AsyncImage(url: mailbox.profilePhotoURL) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                CourrierIcon.avatar.image(size: size)
                    .foregroundStyle(.secondary)
            }
        }
        .id(mailbox.profilePhotoURL)
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private var visibleConversations: [Conversation] {
        if mailbox.searchQuery != nil { return mailbox.conversations }
        return switch destination {
        case .inbox, .sent, .archived: mailbox.conversations
        case .unread: mailbox.conversations.filter(\.unread)
        }
    }

    private var emptyTitle: String? {
        guard !mailbox.hasMoreConversations else { return nil }
        if mailbox.notice != nil { return "Mailbox unavailable" }
        switch destination {
        case .inbox: return "No conversations"
        case .unread: return "No unread conversations"
        case .sent: return "No sent messages"
        case .archived: return "No archived conversations"
        }
    }

    private func datedRows<Item: Identifiable, Row: View>(
        _ items: [Item], date: @escaping (Item) -> Date?,
        @ViewBuilder row: @escaping (Item, Bool) -> Row
    ) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            let day = date(item).map { calendar.startOfDay(for: $0) }
            let previousDay = index == 0 ? nil : date(items[index - 1]).map { calendar.startOfDay(for: $0) }
            row(item, day != previousDay)
        }
    }

    private func draftRow(_ draft: SavedDraft, showsDate: Bool) -> some View {
        let fields = draft.fields
        let recipients = fields.recipients.trimmingCharacters(in: .whitespacesAndNewlines)
        let subject = fields.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let preview = fields.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = preview.isEmpty ? fields.attachments.first?.filename ?? "No subject" : preview
        return MailboxRow(date: draft.updated, showsDate: showsDate,
                          correspondent: recipients.isEmpty ? "No recipient" : recipients,
                          subject: subject.isEmpty ? fallback : subject, unread: nil,
                          accent: accent, logoKey: logoKey, logoDomain: nil,
                          hasAttachments: !fields.attachments.isEmpty, actionCount: 1) {
            presentComposer(draft.composition) { _ in Task { await mailbox.refresh() } }
        } actions: {
            Button(role: .destructive) {
                mailbox.drafts.remove(draft.id)
            } label: {
                Label("Delete draft", systemImage: "trash")
            }
            .help("Delete draft")
        }
    }

    private var inbox: some View {
        // Keep the search editor outside the list that resets for each query.
        ZStack(alignment: .top) {
            mailboxList
            if onePage {
                inboxHeader
                    .frame(maxWidth: 800, alignment: .leading)
                    .padding(.leading, 40)
                    .padding(.trailing, 84)
                    .padding(.top, SidebarLayout.mailboxHeaderTop)
                    .frame(maxWidth: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        headerHeight = height
                    }
                    .offset(y: -headerOffset)
            }
        }
        .clipped()
    }

    private func updateHeaderPosition(_ position: CGFloat) {
        // Measure from the last turning point so small trackpad reversals
        // don't repeatedly hide and reveal the header.
        let target: CGFloat
        if onePageSearchOpen || position == 0 || position <= scrollAnchor - 3 {
            scrollAnchor = position
            target = 0
        } else if headerOffset == 0 {
            scrollAnchor = min(scrollAnchor, position)
            guard position - scrollAnchor >= 8 else { return }
            scrollAnchor = position
            target = min(position, headerHeight)
        } else {
            guard position > scrollAnchor else { return }
            scrollAnchor = position
            target = min(position, headerHeight)
        }

        guard target != headerOffset else { return }
        let motion = Animation.smooth(duration: target == 0 ? 0.24 : 0.18)
        withAnimation(reduceMotion || onePageSearchOpen ? nil : motion) {
            headerOffset = target
        }
    }

    private var mailboxList: some View {
        let conversations = visibleConversations
        let isSearch = mailbox.searchQuery != nil
        let showsEmptyListProgress = conversations.isEmpty
            && (mailbox.loading || mailbox.modifying)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !onePage { inboxHeader }

                if onePage && draftsVisible && mailbox.drafts.items.isEmpty {
                    ContentUnavailableView("No drafts", systemImage: "square.and.pencil")
                        .frame(maxWidth: .infinity)
                }

                if draftsVisible {
                    datedRows(mailbox.drafts.items, date: { $0.updated }) { draft, showsDate in
                        draftRow(draft, showsDate: showsDate)
                    }
                } else {
                    if isSearch {
                        if conversations.isEmpty { searchStatus(isListEmpty: true) }
                    } else if conversations.isEmpty {
                        if showsEmptyListProgress {
                            ProgressView("Loading mailbox…")
                                .frame(maxWidth: .infinity, minHeight: 140)
                        } else if let emptyTitle {
                            ContentUnavailableView {
                                destination.icon.label(emptyTitle, size: 32)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }

                    datedRows(conversations, date: { $0.date }) { conversation, showsDate in
                        MailboxRow(date: conversation.date, showsDate: showsDate,
                                   correspondent: conversation.correspondent, subject: conversation.subject,
                                   unread: conversation.unread, accent: accent, logoKey: logoKey,
                                   logoDomain: conversation.logoDomain,
                                   actionCount: mailbox.offersArchiving(conversation) ? 2 : 1) {
                            openedFromUnread = []
                            openConversation(conversation.id)
                        } actions: {
                            ConversationActions(conversation: conversation, mailbox: mailbox)
                        }
                    }

                    if isSearch {
                        if !conversations.isEmpty { searchStatus(isListEmpty: false) }
                    } else if mailbox.hasMoreConversations && !showsEmptyListProgress {
                        paginationRow(isListEmpty: conversations.isEmpty)
                    }
                }
            }
            .frame(maxWidth: 800, alignment: .leading)
            .padding(.leading, 40)
            .padding(.trailing, onePage ? 84 : 40)
            .padding(.top, onePage ? headerHeight : SidebarLayout.mailboxHeaderTop)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { geometry in
                guard onePage, let viewport = geometry.bounds(of: .scrollView) else { return 0 }
                // Ignore elastic overscroll at either end of the list.
                return max(0, min(viewport.minY, geometry.size.height - viewport.height))
            } action: { position in
                updateHeaderPosition(position)
            }
        }
        .id(draftsVisible ? "drafts" : mailbox.searchQuery ?? "folder:\(destination)")
        .accessibilityLabel(draftsVisible ? "Drafts" : "Conversations")
    }

    @ViewBuilder
    private var updateButton: some View {
        if updates.available {
            Button(action: updates.install) { CourrierIcon.download.label("Update") }
                .labelStyle(.iconOnly)
                .buttonStyle(RowActionButtonStyle())
                .help("Update")
        } else if updates.installing {
            ProgressView().controlSize(.small).accessibilityLabel("Updating Courrier")
        }
    }

    private var inboxHeader: some View {
        VStack(alignment: .leading, spacing: 7) {
            inboxTitle
            if onePage { onePageFilters }
            if !mailbox.connected || (!mailbox.canSend && !mailbox.canModify) {
                Text(mailbox.connected ? "Read-only" : "Demo mode")
                    .font(CourrierFont.callout())
                    .foregroundStyle(accent)
            }
            mailboxNotices
        }
        .padding(.leading, MailboxRowLayout.senderInset)
        .padding(.bottom, 16)
    }

    private var inboxTitle: some View {
        HStack(spacing: 8) {
            Text(onePage ? "Your messages" : draftsVisible ? "Draft" : mailbox.searchQuery == nil ? destination.title : "Search results")
                .font(CourrierFont.sectionTitle)
                .accessibilityAddTraits(.isHeader)
            if !draftsVisible && mailbox.searchQuery == nil {
                MailboxRefreshButton(action: refreshMailboxAction, loading: mailbox.loading)
            }
            updateButton
            modificationProgress
            if !mailbox.connected {
                Spacer(minLength: 8)
                if canCancelAuthorization {
                    Button("Cancel authorization", action: cancelAuthorization)
                } else {
                    Button("Connect your Gmail account", action: connectionAction)
                        .disabled(!canUseConnectionAction)
                }
            }
        }
        .frame(minHeight: SidebarLayout.rowHeight)
    }

    @ViewBuilder private func searchStatus(isListEmpty: Bool) -> some View {
        if mailbox.searching {
            ProgressView(isListEmpty ? "Searching…" : "Loading more results…")
                .controlSize(.small)
                .frame(maxWidth: .infinity, minHeight: isListEmpty ? 140 : 42)
        } else if let error = mailbox.searchError {
            VStack(alignment: .leading, spacing: 6) {
                CourrierIcon.warning.label(error)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Button("Try again") { mailbox.loadMoreSearchResults() }
            }
            .font(CourrierFont.callout())
            .padding(.leading, MailboxRowLayout.senderInset)
            .padding(.top, 8)
        } else if mailbox.hasMoreSearchResults {
            Button("Show more results") { mailbox.loadMoreSearchResults() }
                .frame(maxWidth: .infinity, minHeight: 42)
        } else if isListEmpty {
            ContentUnavailableView {
                CourrierIcon.search.label("No emails found", size: 32)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func openConversation(_ id: String) {
        if destination == .unread && mailbox.searchQuery == nil { openedFromUnread.insert(id) }
        searchFocused = false
        if displayMode == .sidePeak && path.isEmpty {
            withAnimation(CourrierMotion.pointer(CourrierMotion.panelIn, reduceMotion: reduceMotion)) {
                path = [id]
            }
        } else {
            path = [id]
        }
    }

    private var openedConversation: Conversation? {
        guard let id = path.last else { return nil }
        return mailbox.conversations.first { $0.id == id }
    }

    private func closeConversation() {
        if displayMode == .sidePeak {
            withAnimation(CourrierMotion.pointer(CourrierMotion.panelOut, reduceMotion: reduceMotion)) {
                path.removeAll()
            }
        } else {
            path.removeAll()
        }
    }

    private func conversationNeighbors(of id: String) -> (previous: String?, next: String?) {
        // Keep opened items reachable after the reader marks them as read.
        let rows = destination == .unread && mailbox.searchQuery == nil
            ? mailbox.conversations.filter { $0.unread || openedFromUnread.contains($0.id) }
            : mailbox.conversations
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return (nil, nil) }
        return (rows[..<index].last?.id, rows[(index + 1)...].first?.id)
    }

    private func navigateConversation(_ direction: MailboxNavigationDirection) -> Bool {
        guard !isComposing, !accountMenuOpen, let id = path.last else { return false }
        let neighbors = conversationNeighbors(of: id)
        if let target = direction == .previous ? neighbors.previous : neighbors.next {
            openConversation(target)
        }
        return true
    }

    private func readingPage(_ conversation: Conversation, inSidePeak: Bool) -> some View {
        let neighbors = conversationNeighbors(of: conversation.id)
        let inset: CGFloat = onePage ? 84 : 38
        return VStack(spacing: 0) {
            if (mailbox.connecting && !mailbox.loading) || mailbox.notice != nil || mailbox.sessionNotice != nil {
                VStack(alignment: .leading, spacing: 7) { mailboxNotices }
                    .frame(maxWidth: ReadingView.columnWidth, alignment: .leading)
                    .padding(.horizontal, inset)
                    .padding(.top, 16)
            }
            ReadingView(conversation: conversation, mailbox: mailbox, logoKey: logoKey,
                        previousID: neighbors.previous, nextID: neighbors.next, openConversation: openConversation,
                        inSidePeak: inSidePeak, horizontalInset: inSidePeak ? 30 : inset,
                        closeConversation: closeConversation,
                        authorizeSending: authorizeGmail, cancelAuthorization: cancelAuthorization,
                        presentComposer: presentComposer)
                .id(conversation.id)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomTrailing) {
            modificationProgress
                .padding(12)
                .allowsHitTesting(false)
        }
        .navigationBarBackButtonHidden()
    }

    @ViewBuilder private var modificationProgress: some View {
        if mailbox.modifying {
            ProgressView()
                .progressViewStyle(.circular)
                .controlSize(.small)
                .accessibilityLabel("Refreshing mailbox")
        }
    }

    @ViewBuilder private var mailboxNotices: some View {
        if let failure = mailbox.drafts.failure {
            CourrierIcon.warning.label("Drafts · " + failure)
                .font(CourrierFont.callout())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        if mailbox.connecting && !mailbox.loading {
            ProgressView("Waiting for browser authorization…")
                .controlSize(.small)
        }
        if let notice = mailbox.notice {
            CourrierIcon.warning.label(notice)
                .font(CourrierFont.callout())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        if let sessionNotice = mailbox.sessionNotice {
            CourrierIcon.key.label(sessionNotice)
                .font(CourrierFont.callout())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private func paginationRow(isListEmpty: Bool) -> some View {
        let request = mailbox.loadingMore ? nil : mailbox.nextPageRequest
        return HStack {
            if let error = mailbox.nextPageError {
                VStack(alignment: .leading, spacing: 5) {
                    Text(error)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try again") {
                        mailbox.retryLoadingMore()
                    }
                }
                .padding(.leading, MailboxRowLayout.senderInset)
            } else if isListEmpty && (mailbox.loadingMore || request != nil) {
                ProgressView("Loading more conversations…")
                    .frame(maxWidth: .infinity, minHeight: 140)
            } else if mailbox.loadingMore {
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .accessibilityLabel("Loading more conversations")
                    .frame(maxWidth: .infinity)
            } else {
                Color.clear.accessibilityHidden(true)
            }
        }
        .font(CourrierFont.callout())
        .frame(minHeight: 26)
        .task(id: request) {
            if let request, !Task.isCancelled {
                mailbox.loadMore(pageToken: request)
            }
        }
    }

    private var connectionLabel: String {
        if canCancelAuthorization { return "Cancel authorization" }
        if mailbox.connected { return "Sign out" }
        if mailbox.demoOnly { return "Local demo" }
        return GoogleCredentials.packagedURL == nil ? "Sign in" : "Sign in with Google"
    }

    private var connectionIcon: CourrierIcon {
        if canCancelAuthorization { return .close }
        return mailbox.connected ? .signOut : .avatar
    }

    private var canCancelAuthorization: Bool { mailbox.connecting && !mailbox.loading }
    private var canUseConnectionAction: Bool {
        !mailbox.demoOnly && (canCancelAuthorization || (!mailbox.restoring && !mailbox.loading && !mailbox.connecting && !mailbox.modifying))
    }

    private func connectionAction() {
        if canCancelAuthorization {
            cancelAuthorization()
        } else if mailbox.connected {
            accountMenuOpen = false
            confirmsDisconnection = true
        } else if let credentials = GoogleCredentials.packagedURL {
            connectGmail(using: credentials)
        } else {
            selectCredentials()
        }
    }

    private func authorizeGmail() {
        connection = Task { await mailbox.connect() }
    }

    private func connectGmail(using credentials: URL) {
        accountMenuOpen = false
        searchFocused = false
        connection = Task { await mailbox.connect(using: credentials) }
    }

    private func cancelAuthorization() {
        connection?.cancel()
    }

    private func selectCredentials() {
        let panel = NSOpenPanel()
        panel.title = "Choose Google OAuth credentials"
        panel.prompt = "Connect"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        connectGmail(using: url)
    }
}

private struct AccountButtonBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

private struct SidePeakResizeHandle: NSViewRepresentable {
    let width: CGFloat
    let resize: (CGFloat) -> Void

    func makeNSView(context: Context) -> Handle {
        Handle()
    }

    func updateNSView(_ view: Handle, context: Context) {
        view.panelWidth = width
        view.resize = resize
    }

    final class Handle: NSView {
        var panelWidth: CGFloat = 0
        var resize: ((CGFloat) -> Void)?
        private var dragStart: (x: CGFloat, width: CGFloat)?

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        override func mouseDown(with event: NSEvent) {
            dragStart = (event.locationInWindow.x, panelWidth)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let dragStart else { return }
            resize?(dragStart.width + dragStart.x - event.locationInWindow.x)
        }

        override func mouseUp(with event: NSEvent) {
            dragStart = nil
        }
    }
}

private struct SettingsSheetDismissal: NSViewRepresentable {
    let dismiss: () -> Void

    func makeNSView(context: Context) -> NSView { NSView() }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.dismiss = dismiss
        guard context.coordinator.monitor == nil else { return }
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) {
            [weak view, weak coordinator = context.coordinator] event in
            guard let sheet = view?.window, let parent = sheet.sheetParent,
                  event.window === parent, sheet.attachedSheet == nil else { return event }
            coordinator?.dismiss?()
            // Consume the click so it cannot activate the mailbox underneath.
            return nil
        }
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
    }

    final class Coordinator {
        var monitor: Any?
        var dismiss: (() -> Void)?
    }
}

private struct AccountPopoverDismissal: NSViewRepresentable {
    let accountHeight: CGFloat
    let spacing: CGFloat
    let cornerRadius: CGFloat
    let dismiss: () -> Void

    func makeNSView(context: Context) -> ClickMonitor { ClickMonitor() }

    func updateNSView(_ view: ClickMonitor, context: Context) {
        view.accountHeight = accountHeight
        view.spacing = spacing
        view.cornerRadius = cornerRadius
        view.dismiss = dismiss
    }

    static func dismantleNSView(_ view: ClickMonitor, coordinator: ()) {
        view.stopMonitoring()
    }

    final class ClickMonitor: NSView {
        var accountHeight: CGFloat = 0
        var spacing: CGFloat = 0
        var cornerRadius: CGFloat = 0
        var dismiss: (() -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                self?.dismissIfOutside(event)
                return event
            }
        }

        func stopMonitoring() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private func dismissIfOutside(_ event: NSEvent) {
            if event.window === window {
                let point = convert(event.locationInWindow, from: nil)
                let account = CGRect(x: bounds.minX, y: bounds.minY - spacing - accountHeight,
                                     width: bounds.width, height: accountHeight)
                    .insetBy(dx: SidebarLayout.horizontalPadding - spacing, dy: 0)
                let outline = NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius)
                // Let the account button handle its own left click.
                if outline.contains(point) || (event.type == .leftMouseDown && account.contains(point)) { return }
            }
            dismiss?()
        }
    }
}

private struct MailboxRefreshButton: View {
    let action: RefreshMailboxActionKey.Value?
    let loading: Bool

    var body: some View {
        Button {
            action?()
        } label: {
            Label {
                Text(loading ? "Refreshing" : "Refresh Mailbox")
            } icon: {
                if loading {
                    ProgressView().controlSize(.small)
                } else {
                    CourrierIcon.refresh.image()
                }
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(RowActionButtonStyle())
        .disabled(action == nil)
        .help("Refresh Mailbox (⌘R)")
    }
}

private enum SidebarLayout {
    static let width: CGFloat = 212
    static let separatorWidth: CGFloat = 1
    static let headerHeight: CGFloat = 48
    static let navigationTopPadding: CGFloat = 12
    static let mailboxHeaderTop = headerHeight + navigationTopPadding
    static let navigationSpacing: CGFloat = 10
    static let horizontalPadding: CGFloat = 12
    static let rowPadding: CGFloat = 8
    static let rowHeight: CGFloat = 36
    static let iconSize: CGFloat = 18
    static let iconCenter = rowPadding + iconSize / 2
    static let selectionOpacity = 0.13
}

private struct ComposeButtonStyle: ButtonStyle {
    let accent: Color
    let hovered: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = Circle()
        let isPressed = isEnabled && configuration.isPressed
        let isHovered = isEnabled && hovered
        let compressed = isPressed && isHovered && !reduceMotion

        configuration.label
            .foregroundStyle(.secondary)
            .frame(width: 28, height: 28)
            .background {
                shape.fill(accent.opacity(isHovered ? SidebarLayout.selectionOpacity : 0))
                    .overlay {
                        shape.strokeBorder(Color(nsColor: .separatorColor))
                    }
            }
            .animation(CourrierMotion.button, value: isHovered)
            .scaleEffect(compressed ? 0.97 : 1)
            .animation(reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.12),
                       value: compressed)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(shape)
    }
}

struct MailboxCloseButton: View {
    let inSidePeak: Bool
    let action: () -> Void

    var body: some View {
        let title = inSidePeak ? "Close pane" : "Back"
        Button(action: action) {
            Label {
                Text(title)
            } icon: {
                if inSidePeak {
                    CourrierIcon.close.image(size: 13)
                        .frame(width: 16, height: 16)
                } else {
                    CourrierIcon.previous.image(size: 16)
                }
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(RowActionButtonStyle())
        .help(title)
    }
}

struct SidePeakHeader<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
                .padding(.vertical, 12)
            Divider()
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct SidebarToggleButton: View {
    let isVisible: Bool
    let action: () -> Void
    @ViewState private var isHovered = false

    var body: some View {
        let actionLabel = isVisible ? "Hide Sidebar" : "Show Sidebar"
        Button(action: action) {
            icon
                .frame(width: SidebarLayout.iconCenter * 2, height: 28)
                .background {
                    if isHovered {
                        RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(Style())
        .background {
            SidebarHoverArea { isHovered = $0 }
                .accessibilityHidden(true)
        }
        .help("\(actionLabel) (⌘B)")
        .accessibilityLabel(actionLabel)
        .accessibilityHint("Keyboard shortcut ⌘B")
    }

    private var icon: some View {
        CourrierIcon.sidebar.image(size: SidebarLayout.iconSize).foregroundStyle(.secondary)
    }

    private struct Style: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            // Keep the icon steady through the click and sidebar transition.
            configuration.label
        }
    }
}

private struct SidebarHoverArea: NSViewRepresentable {
    let hoverChanged: (Bool) -> Void

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.clipsToBounds = true
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.hoverChanged = hoverChanged
    }

    final class TrackingView: NSView {
        var hoverChanged: ((Bool) -> Void)?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            guard trackingAreas.isEmpty else { return }
            addTrackingArea(NSTrackingArea(rect: .zero,
                options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .enabledDuringMouseDrag],
                owner: self, userInfo: nil))
        }

        override func mouseEntered(with event: NSEvent) {
            hoverChanged?(true)
        }

        override func mouseExited(with event: NSEvent) {
            // Ignore tracking exits caused by clicking while the pointer is still over the button.
            if let window, window.isKeyWindow, event.window === window,
               visibleRect.contains(convert(event.locationInWindow, from: nil)) { return }
            hoverChanged?(false)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

private enum MailboxDestination: CaseIterable, Identifiable {
    case inbox, unread, sent, archived

    var id: Self { self }

    var folder: MailFolder {
        switch self {
        case .inbox, .unread: .inbox
        case .sent: .sent
        case .archived: .archived
        }
    }

    var title: String {
        switch self {
        case .inbox: "Inbox"
        case .unread: "Unread"
        case .sent: "Sent"
        case .archived: "Archive"
        }
    }

    var icon: CourrierIcon {
        switch self {
        case .inbox: .tray
        case .unread: .envelope
        case .sent: .sent
        case .archived: .archive
        }
    }
}

private struct SidebarRow: View {
    let title: String
    let icon: CourrierIcon
    let accent: Color
    var selected = false
    var titleFont = CourrierFont.navigation
    var titleLineLimit: Int? = 2
    let action: () -> Void
    @ViewState private var hovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                icon.image(size: SidebarLayout.iconSize)
                    .foregroundStyle(selected ? accent : .secondary)
                Text(title)
                    .font(titleFont)
                    .lineLimit(titleLineLimit)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(selected ? accent : .primary)
            .padding(.horizontal, SidebarLayout.rowPadding)
            .frame(maxWidth: .infinity, minHeight: SidebarLayout.rowHeight, alignment: .leading)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 7).fill(accent.opacity(hovered ? 0.19 : SidebarLayout.selectionOpacity))
                } else if hovered && isEnabled {
                    RoundedRectangle(cornerRadius: 7).fill(.quaternary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ConversationActions: View {
    let conversation: Conversation
    let mailbox: Mailbox

    private func label(_ title: String, icon: CourrierIcon) -> some View {
        Label {
            Text(title)
        } icon: {
            icon.templateImage
        }
    }

    var body: some View {
        let readTitle = conversation.unread ? "Mark as read" : "Mark as unread"
        Group {
            Button {
                mailbox.modify(conversation.id, action: conversation.unread ? .markRead : .markUnread)
            } label: {
                label(readTitle, icon: conversation.unread ? .openEnvelope : .envelope)
            }
            .help(readTitle)
            .disabled(!mailbox.canChangeConversation)

            if mailbox.offersArchiving(conversation) {
                Button {
                    mailbox.modify(conversation.id, action: .archive)
                } label: {
                    label("Archive", icon: .archive)
                }
                .help("Archive")
                .disabled(!mailbox.canChangeConversation)
            }
        }
    }
}

struct RowActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Icon(configuration: configuration)
    }

    private struct Icon: View {
        let configuration: ButtonStyle.Configuration
        @ViewState private var hovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(CourrierFont.rowIcon)
                .frame(width: 26, height: 24)
                .background {
                    if isEnabled && (hovered || configuration.isPressed) {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(.primary.opacity(configuration.isPressed ? 0.18 : 0.10))
                    }
                }
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Rectangle())
                .onHover { hovered = $0 }
        }
    }
}

extension Date.FormatStyle {
    func includingYearIfPast(for date: Date, relativeTo now: Date = .now) -> Self {
        var localCalendar = calendar
        localCalendar.timeZone = timeZone
        return localCalendar.compare(date, to: now, toGranularity: .year) == .orderedAscending ? year() : self
    }
}

private enum MailboxRowLayout {
    static let dateWidth: CGFloat = 104
    static let dotSize: CGFloat = 6
    static let spacing: CGFloat = 9
    static let unreadRowFont = CourrierFont.custom(.semibold, size: 14)
    static let readRowFont = CourrierFont.custom(.regular, size: 14)
    static let horizontalPadding: CGFloat = 12
    static let hoverInset: CGFloat = 3
    static let senderInset = horizontalPadding + dateWidth + dotSize + 2 * spacing
}

private struct MailboxRow<Actions: View>: View {
    private typealias Layout = MailboxRowLayout

    let date: Date?
    let showsDate: Bool
    let correspondent: String
    let subject: String
    let unread: Bool?
    let accent: Color
    let logoKey: String
    let logoDomain: String?
    var hasAttachments = false
    let actionCount: Int
    let open: () -> Void
    @ViewBuilder let actions: () -> Actions
    @ViewState private var hovered = false

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .trailing) {
                Color.clear
                if showsDate, let date {
                    Text(date, format: .dateTime.day().month(.abbreviated).includingYearIfPast(for: date))
                        .font(CourrierFont.date)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: Layout.dateWidth)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, Layout.horizontalPadding)
            .accessibilityHidden(true)

            Button(action: open) {
                HStack(spacing: Layout.spacing) {
                    Circle()
                        .fill(unread == true ? accent : .clear)
                        .frame(width: Layout.dotSize, height: Layout.dotSize)
                        .accessibilityHidden(true)

                    HStack(spacing: 6) {
                        if !logoKey.isEmpty {
                            Color.clear
                                .frame(width: 17, height: 17)
                                .overlay {
                                    if let domain = logoDomain,
                                       let url = DomainLogoService.imageURL(domain: domain, key: logoKey) {
                                        DomainLogoImage(url: url).id(url)
                                    }
                                }
                                .accessibilityHidden(true)
                        }
                        Text(verbatim: correspondent)
                        if hasAttachments {
                            CourrierIcon.paperclip.image(size: 12)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .containerRelativeFrame(.horizontal) { width, _ in
                        min(224, max(132, (width - 80) * 0.32))
                    }
                    .help(correspondent)

                    Text(verbatim: subject.split(whereSeparator: \.isNewline).joined(separator: " "))
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .mask {
                            if hovered {
                                HStack(spacing: 0) {
                                    Rectangle()
                                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                        .frame(width: 16)
                                    Color.clear.frame(width: CGFloat(actionCount) * 30)
                                }
                            } else {
                                Rectangle()
                            }
                        }
                }
                .padding(.leading, Layout.spacing)
                .padding(.trailing, Layout.horizontalPadding)
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(accessibilityStatus)

        }
        .overlay(alignment: .trailing) {
            if hovered {
                HStack(spacing: 4, content: actions)
                    .labelStyle(.iconOnly)
                    .buttonStyle(RowActionButtonStyle())
                    .padding(.trailing, Layout.horizontalPadding)
            }
        }
        .font(unread == true ? Layout.unreadRowFont : Layout.readRowFont)
        .background {
            if hovered {
                RoundedRectangle(cornerRadius: 6)
                    .fill(.quaternary)
                    .padding(.leading, Layout.horizontalPadding + Layout.dateWidth + Layout.hoverInset)
            }
        }
        .contentShape(Rectangle())
        .contextMenu(menuItems: actions)
        .onHover { hovered = $0 }
        .lineLimit(1)
    }

    private var accessibilityStatus: Text {
        let status = unread.map { $0 ? Text("Unread") : Text("Read") } ?? Text("Draft")
        guard let date else { return status }
        let format = Date.FormatStyle.dateTime.day().month(.wide).includingYearIfPast(for: date)
        return Text("\(status), \(date, format: format)")
    }
}

@Observable
final class ReadingHeaderScroll {
    static let rowHeight: CGFloat = 28
    static let topPadding: CGFloat = 45
    static let inset: CGFloat = 12
    static let height = topPadding + rowHeight + inset

    @ObservationIgnored private var anchor: CGFloat = 0
    private(set) var revealed = false

    private(set) var displacement: CGFloat = 0

    func update(_ offset: CGFloat) {
        // Accumulate small trackpad movements and ignore jitter at direction changes.
        if offset <= 0 {
            anchor = 0
            revealed = false
        } else if revealed {
            anchor = min(anchor, offset)
            if offset - anchor >= 8 {
                revealed = false
                anchor = offset
            }
        } else {
            anchor = max(anchor, offset)
            if anchor - offset >= 4 {
                revealed = true
                anchor = offset
            }
        }
        let limit = revealed ? Self.topPadding - Self.inset : Self.height
        displacement = min(max(0, offset), limit)
    }
}

private struct ReadingView: View {
    static let columnWidth: CGFloat = 625

    private struct Request: Equatable {
        let messageIDs: [String]
        let attempt: Int
    }

    private struct AttachmentRequest: Equatable {
        let messageID: String
        let attachment: MailAttachment

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.messageID == rhs.messageID && lhs.attachment.id == rhs.attachment.id
        }
    }

    let conversation: Conversation
    let mailbox: Mailbox
    let logoKey: String
    let previousID: String?
    let nextID: String?
    let openConversation: (String) -> Void
    let inSidePeak: Bool
    let horizontalInset: CGFloat
    let closeConversation: () -> Void
    let authorizeSending: () -> Void
    let cancelAuthorization: () -> Void
    let presentComposer: (MailComposition, @escaping (SentMail) -> Void) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var headerScroll = ReadingHeaderScroll()
    @ViewState private var letters: [Letter]?
    @ViewState private var error: String?
    @ViewState private var attempt = 0
    @ViewState private var pendingRead: Request?
    @ViewState private var replyDraft: MailComposition?
    @ViewState private var sendNotice: String?
    @ViewState private var attachmentRequest: AttachmentRequest?
    @ViewState private var previewURL: URL?
    @ViewState private var attachmentError: String?

    private var request: Request { Request(messageIDs: conversation.messageIDs, attempt: attempt) }
    private var readyToMarkRead: Bool {
        pendingRead == request && mailbox.canChangeConversation
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 24) {
                    // Reserve the action row even while the overlay is hidden.
                    if !inSidePeak { Color.clear.frame(height: ReadingHeaderScroll.rowHeight) }
                    Text(verbatim: conversation.subject)
                        .font(CourrierFont.custom(.bold, size: 30, relativeTo: .largeTitle))
                        .accessibilityAddTraits(.isHeader)
                        .textSelection(.enabled)
                }
                if let sendNotice {
                    CourrierIcon.sent.label(sendNotice)
                        .font(CourrierFont.callout())
                        .foregroundStyle(.secondary)
                }
                if let error {
                    Text(error).foregroundStyle(.secondary)
                    Button("Try again") { attempt += 1 }
                } else if let letters {
                    if letters.isEmpty {
                        Text("No messages in this conversation.").foregroundStyle(.secondary)
                    }
                    ForEach(letters) { letter in
                        message(letter)
                        if letter.id != letters.last?.id { Divider() }
                    }
                    if let latest = letters.last {
                        InlineReply(conversationID: conversation.id, latest: latest, mailbox: mailbox,
                                    authorizeSending: authorizeSending, cancelAuthorization: cancelAuthorization,
                                    forward: { compose(.forward, for: $0) }, onSent: didSend)
                            .padding(.top, 8)
                    }
                } else {
                    LetterSkeleton(showsHeader: true)
                }
            }
            .frame(maxWidth: Self.columnWidth, alignment: .leading)
            .padding(.horizontal, horizontalInset)
            .padding(.top, inSidePeak ? 26 : ReadingHeaderScroll.topPadding)
            .padding(.bottom, 45)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { geometry in
                guard !inSidePeak, let viewport = geometry.bounds(of: .scrollView) else { return 0 }
                // Clamp elastic overscroll so bouncing at the bottom cannot reveal the bar.
                return max(0, min(viewport.minY, geometry.size.height - viewport.height))
            } action: { offset in
                headerScroll.update(offset)
            }
        }
        .overlay(alignment: .top) {
            if !inSidePeak {
                readingActions
                    .frame(maxWidth: Self.columnWidth)
                    .padding(.horizontal, horizontalInset)
                    .frame(maxWidth: .infinity)
                    .padding(.top, ReadingHeaderScroll.topPadding)
                    .padding(.bottom, ReadingHeaderScroll.inset)
                    .background(Color(nsColor: .textBackgroundColor))
                    .allowsHitTesting(headerScroll.displacement < ReadingHeaderScroll.height)
                    .offset(y: -headerScroll.displacement)
                    .animation(reduceMotion ? nil : CourrierMotion.button, value: headerScroll.revealed)
            }
        }
        .clipped()
        .safeAreaInset(edge: .top, spacing: 0) {
            if inSidePeak {
                SidePeakHeader {
                    readingActions
                        .padding(.leading, 12)
                        .padding(.trailing, 30)
                }
            }
        }
        .onChange(of: readyToMarkRead) { _, ready in
            guard ready else { return }
            pendingRead = nil
            mailbox.markReadAfterOpening(conversation.id)
        }
        .task(id: request) { [request] in
            error = nil
            pendingRead = nil
            do {
                let result = try await mailbox.letters(in: conversation.id)
                try Task.checkCancellation()
                letters = result
                if conversation.unread, !result.isEmpty {
                    pendingRead = request
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
        }
        .task(id: attachmentRequest) { [attachmentRequest] in
            guard let attachmentRequest else { return }
            do {
                let attachment = attachmentRequest.attachment
                let data = try await mailbox.attachmentData(attachment, messageID: attachmentRequest.messageID)
                try Task.checkCancellation()
                previewURL = try AttachmentPreview.stage(data, filename: attachment.filename)
            } catch {
                guard !Task.isCancelled else { return }
                attachmentError = error.localizedDescription
            }
            self.attachmentRequest = nil
        }
        .quickLookPreview($previewURL)
        .onChange(of: previewURL) { previous, _ in
            if let previous { AttachmentPreview.remove(previous) }
        }
        .onDisappear {
            if let previewURL { AttachmentPreview.remove(previewURL) }
            previewURL = nil
            attachmentRequest = nil
        }
        .alert("Couldn’t open attachment", isPresented: Binding(
            get: { attachmentError != nil },
            set: { if !$0 { attachmentError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(attachmentError ?? "")
        }
        .sheet(item: $replyDraft) { draft in
            ComposeView(composition: draft, mailbox: mailbox, presentation: .sheet, authorizeSending: authorizeSending,
                        cancelAuthorization: cancelAuthorization, onForward: { presentComposer($0, didSend) },
                        onClose: { replyDraft = nil }, onSent: didSend)
        }
    }

    private var readingActions: some View {
        HStack {
            MailboxCloseButton(inSidePeak: inSidePeak, action: closeConversation)
                .keyboardShortcut(inSidePeak ? .cancelAction : KeyboardShortcut("[", modifiers: .command))

            Spacer()
            HStack(spacing: 4) {
                navigationButton("Previous conversation", icon: .up, target: previousID)
                navigationButton("Next conversation", icon: .down, target: nextID)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(RowActionButtonStyle())
            HStack(spacing: 4) {
                ConversationActions(conversation: conversation, mailbox: mailbox)
                Button {
                    if let latest = letters?.last { compose(.forward, for: latest) }
                } label: {
                    Label { Text(MailAction.forward.title) } icon: { CourrierIcon.forward.templateImage }
                }
                .help(MailAction.forward.title)
                .disabled(letters?.last?.envelope == nil)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(RowActionButtonStyle())
        }
    }

    private func didSend(_ sent: SentMail) {
        if sent.threadId == conversation.id {
            sendNotice = "Message sent in this conversation."
            attempt += 1
        } else {
            sendNotice = "Gmail sent the message in a different conversation."
        }
        Task { await mailbox.refresh() }
    }

    private func navigationButton(_ title: String, icon: CourrierIcon, target: String?) -> some View {
        Button {
            if let target { openConversation(target) }
        } label: {
            Label { Text(title) } icon: { icon.image(size: 16) }
        }
        .help(title)
        .disabled(target == nil)
    }

    private func message(_ letter: Letter) -> some View {
        let folder: MailFolder = mailbox.searchQuery == nil ? mailbox.folder : (letter.sentTo == nil ? .inbox : .sent)
        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                HStack(spacing: 8) {
                    if let domain = letter.logoDomain(in: folder),
                       let url = DomainLogoService.imageURL(domain: domain, key: logoKey),
                       let logo = DomainLogoService.shared.cachedImage(at: url) {
                        Image(nsImage: logo)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 20, height: 20)
                            .accessibilityHidden(true)
                    }
                    if folder == .sent, let recipient = letter.sentTo {
                        Text(verbatim: "To \(recipient)")
                    } else {
                        let sender = MailSender(letter.sender)
                        let label = Text(verbatim: sender.label)
                        if let address = sender.address {
                            label.help(address)
                        } else {
                            label
                        }
                    }
                }
                .font(CourrierFont.custom(.semibold, size: 14, relativeTo: .callout))
                Spacer(minLength: 0)
                if let date = letter.date {
                    Text(date, format: .dateTime.day().month(.wide).hour().minute().includingYearIfPast(for: date))
                        .font(CourrierFont.date)
                        .foregroundStyle(.secondary)
                        .layoutPriority(1)
                }
            }
            .lineLimit(1)
            .frame(minHeight: 20)
            .contextMenu {
                if mailbox.connected {
                    ForEach([MailAction.reply, .forward], id: \.self) { action in
                        Button(action.title) { compose(action, for: letter) }
                            .disabled(letter.envelope == nil)
                    }
                }
            }
            LetterBody(letter: letter)
            ForEach(letter.attachments) { attachment in
                let request = AttachmentRequest(messageID: letter.id, attachment: attachment)
                HStack(spacing: 8) {
                    Button {
                        attachmentRequest = request
                    } label: {
                        CourrierIcon.paperclip.label(attachment.filename)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .buttonStyle(.bordered)
                    .help("Open \(attachment.filename) in Quick Look")
                    .disabled(attachmentRequest != nil || previewURL != nil)
                    if attachmentRequest == request {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel("Loading attachment")
                    }
                }
            }
        }
    }

    private func compose(_ action: MailAction, for letter: Letter) {
        guard let draft = MailComposition(action: action, threadID: conversation.id, letter: letter) else { return }
        switch action {
        case .reply: replyDraft = draft
        case .forward: presentComposer(draft, didSend)
        }
    }
}
