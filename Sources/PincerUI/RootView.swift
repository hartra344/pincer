import PincerKit
import SwiftUI

/// The whole app: shared by the macOS and iOS targets.
public struct PincerScene: Scene {
    /// One for the app's lifetime, so launch work (connecting, the Quick Capture hotkey) doesn't
    /// wait for a main window, which may never be created.
    @State private var app = AppModel.shared

    public init() {
        // PincerKit's sentences are keys in this catalog.
        PincerStrings.bundle = .module
        SVGRasterizer.install()
        DeviceNodeController.platformHandler = PlatformDeviceNodeHandler()
        AppModel.shared.locationContext.configure(driver: DeviceLocationContext(model: AppModel.shared.locationContext))
        #if os(macOS)
        QuickCaptureController.shared.install(app: AppModel.shared)
        MenuBarController.shared.install(app: AppModel.shared)
        #endif
    }

    public var body: some Scene {
        WindowGroup("Pincer", id: "main") {
            RootView()
                .deepLinkRouting()
                .environment(self.app)
                .themed()
                .task {
                    self.app.start()
                    #if os(macOS)
                    QuickCaptureController.shared.launch()
                    #endif
                }
        }
        #if os(macOS)
        .defaultSize(width: 1180, height: 780)
        // Only this scene claims links, Handoff and Spotlight results; otherwise SwiftUI may pick a
        // Chat or settings scene (all default to allowing everything) and open a second window.
        .handlesExternalEvents(matching: ["*"])
        .commands {
            TranscriptFindCommands()
            ChatWindowCommands(app: self.app)
            ExportChatCommands()
            ReadAloudCommands()
            ComposerFormatCommands()
            CommandGroup(after: .newItem) {
                Button(L("Add Gateway…")) {
                    self.app.firstRun.present()
                    QuickCaptureController.shared.showMainWindow()
                }
                .shortcut(.addGateway)
                if self.app.demoGateway != nil {
                    Button(L("Leave Demo")) { self.app.leaveDemo() }
                }
            }
            CommandGroup(after: .sidebar) {
                Button(L("Next Unread Chat")) { self.app.selectNextUnread() }
                    .shortcut(.nextUnreadChat)
                Divider()
                Button(L("Reload Pincer")) { AppRelauncher.relaunch() }
                    .shortcut(.reloadPincer)
            }
        }
        #endif
        .commands { GoCommands(app: self.app) }
        .commands { GatewayCommands(app: self.app) }
        #if os(iOS)
        .commands { SidebarCommands() }
        #endif

        #if os(macOS)
        // Restored on relaunch, unlike the settings windows below (#48).
        WindowGroup(L("Chat"), id: ChatWindow.sceneId, for: ChatWindowRef.self) { $ref in
            ChatWindow(ref: ref)
                .environment(self.app)
                .themed()
        }
        .defaultSize(width: 720, height: 780)
        .handlesExternalEvents(matching: [])

        WindowGroup(L("Gateway Settings"), id: "gateway-settings", for: UUID.self) { $gatewayId in
            GatewaySettingsWindow(gatewayId: gatewayId)
                .modifier(AppSettingsPresenter())
                .environment(self.app)
                .themed()
        }
        .defaultSize(width: 860, height: 640)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])

        WindowGroup(L("Automations"), id: "automations", for: UUID.self) { $gatewayId in
            AutomationsWindow(gatewayId: gatewayId)
                .environment(self.app)
                .themed()
        }
        .defaultSize(width: 900, height: 640)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])

        Settings {
            SettingsView()
                .environment(self.app)
                .themed()
        }
        #endif
    }
}

extension AppModel {
    func selectNextUnread() {
        let ordered = self.gateways.sorted { lhs, _ in lhs.id == self.selectedGatewayId }
        for gateway in ordered {
            let unread = gateway.sections().flatMap { $0.allChannels.flatMap { [$0.row] + $0.threads } }.filter(\.isUnread)
            if let next = unread.first(where: { $0.key != gateway.selectedKey }) {
                self.open(Notifier.Target(gatewayId: gateway.id, sessionKey: next.key))
                gateway.revealInSidebar(next.key)
                return
            }
        }
    }
}

private struct VisibleSidebarSplitPane: Equatable {
    let gatewayID: UUID
    let sessionKey: String
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.appTheme) private var theme
    /// iOS: Gateway Settings shown as a sheet.
    @State private var settingsRequest: GatewaySettingsRequest?
    /// iOS: runs once the Gateway Settings sheet is gone (#133).
    @State private var afterSettingsDismiss: AfterDismiss?
    /// iOS: Automations shown as a sheet.
    @State private var automationsRequest: AutomationsRequest?
    @State private var paletteRequest: PaletteRequest?
    @State private var dictationSceneID = UUID()
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    @State private var columns: NavigationSplitViewVisibility = .all
    /// The right-pane chat currently on screen, scoped to this window.
    @State private var visibleSidebarSplitPane: VisibleSidebarSplitPane?
    /// On iPhone the split view is a stack; picking a chat pushes it.
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    /// Unthemed on iPhone, the sidebar's inset-grouped cards need the grouped backdrop to show.
    private var sidebarBackground: Color? {
        if let color = self.theme.background(.sidebarBackground) { return color }
        #if os(iOS)
        if self.sizeClass == .compact { return Color(.systemGroupedBackground) }
        #endif
        return nil
    }

    private var windowIsCompactWidth: Bool {
        #if os(iOS)
        self.sizeClass == .compact
        #else
        false
        #endif
    }

    private func visibleSplitKey(for gateway: GatewayStore) -> String? {
        guard self.visibleSidebarSplitPane?.gatewayID == gateway.id else { return nil }
        return self.visibleSidebarSplitPane?.sessionKey
    }

    private func sidebarSplitKeyBinding(for gateway: GatewayStore) -> Binding<String?> {
        Binding(
            get: { self.visibleSplitKey(for: gateway) },
            set: { key in
                if let key {
                    self.visibleSidebarSplitPane = VisibleSidebarSplitPane(gatewayID: gateway.id, sessionKey: key)
                } else if self.visibleSidebarSplitPane?.gatewayID == gateway.id {
                    self.visibleSidebarSplitPane = nil
                }
            })
    }

    var body: some View {
        Group {
            if self.showsFirstRun {
                // Outside the split view: on iPhone it collapses to the (empty) sidebar column.
                FirstRunView()
                    .onAppear { self.compactColumn = .sidebar }
            } else if let gateway = self.app.selectedGateway {
                NavigationSplitView(columnVisibility: self.$columns, preferredCompactColumn: self.$compactColumn) {
                    ChannelList(openChat: { self.compactColumn = .detail },
                                windowIsCompactWidth: self.windowIsCompactWidth,
                                splitPaneKey: self.visibleSplitKey(for: gateway))
                        .environment(gateway)
                        .background { self.sidebarBackground?.ignoresSafeArea() }
                        .id(gateway.id)
                        #if os(macOS)
                        .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 400)
                        #endif
                } detail: {
                    GatewayDetail(gateway: gateway, sidebarSplitKey: self.sidebarSplitKeyBinding(for: gateway))
                        .background { self.theme.background(.chatBackground)?.ignoresSafeArea() }
                }
            }
        }
        .overlay {
            CommandPaletteOverlay(request: self.$paletteRequest)
        }
        .animation(.snappy(duration: 0.15), value: self.paletteRequest)
        .focusedSceneValue(\.commandPalette, self.showsCommandPalette)
        .focusedSceneValue(\.searchMessages, self.app.selectedGateway == nil ? nil : self.searchMessagesAction)
        .modifier(FirstRunCover())
        .modifier(SetupWizardPresenter())
        .modifier(TipsOverlay())
        .sheet(item: self.$settingsRequest, onDismiss: self.settingsDismissed) { request in
            GatewaySettingsWindow(gatewayId: request.id, close: { self.settingsRequest = nil },
                                  closeThen: { action in
                                      self.afterSettingsDismiss = AfterDismiss(run: action)
                                      self.settingsRequest = nil
                                  })
        }
        .sheet(item: self.$automationsRequest) { request in
            AutomationsWindow(gatewayId: request.id, close: { self.automationsRequest = nil })
        }
        .environment(\.openGatewaySettings, self.settingsOpener)
        .environment(\.openAutomations, self.automationsOpener)
        .environment(\.searchMessages, self.searchMessagesAction)
        .environment(\.dictationSceneID, self.dictationSceneID)
        .modifier(AppSettingsPresenter())
        #if os(macOS)
        .environment(\.openChatWindow, .window(self.openWindow))
        #endif
        .modifier(AppActivityTracking())
        .modifier(CompactColumnRouting(column: self.$compactColumn))
        #if os(iOS)
        .modifier(SidebarToggleProvider(columns: self.$columns, isSplitView: !self.showsFirstRun && self.app.selectedGateway != nil))
        #endif
        .modifier(MainChatVisibility(compactColumn: self.compactColumn))
        .background { UnreadBadgeSync() }
        .background { DemoRemovalOffer() }
        #if os(macOS)
        .modifier(MainWindowFronting())
        #endif
        .onAppear {
            self.app.firstRun.showIfNoGateways()
            #if os(macOS)
            QuickCaptureController.shared.openWindow = self.openWindow
            #endif
        }
    }

    /// The first-run wizard fills the window with no gateways; on macOS "Add Gateway…" shows it
    /// here too (iOS covers the chat list instead).
    private var showsFirstRun: Bool {
        let presentation = self.app.firstRun.presentation
        #if os(macOS)
        return presentation != nil || self.app.selectedGateway == nil
        #else
        return presentation == .window || self.app.selectedGateway == nil
        #endif
    }

    private func settingsDismissed() {
        let action = self.afterSettingsDismiss
        self.afterSettingsDismiss = nil
        action?.run()
    }

    /// ⌘K: the palette's root page.
    private var showsCommandPalette: Binding<Bool> {
        Binding(get: { self.paletteRequest != nil },
                set: { self.paletteRequest = $0 ? self.paletteRequest ?? PaletteRequest() : nil })
    }

    private var searchMessagesAction: SearchMessagesAction {
        SearchMessagesAction { query in
            self.paletteRequest = PaletteRequest(page: .messages, query: query)
        }
    }

    private var settingsOpener: GatewaySettingsOpener {
        GatewaySettingsOpener { gateway, destination, routes in
            gateway.settings.requestedRoutes = routes
            gateway.settings.requestedDestination = destination
            #if os(macOS)
            self.openWindow(id: "gateway-settings", value: gateway.id)
            #else
            self.settingsRequest = GatewaySettingsRequest(id: gateway.id)
            #endif
        }
    }

    private var automationsOpener: AutomationsOpener {
        AutomationsOpener { gateway in
            #if os(macOS)
            self.openWindow(id: "automations", value: gateway.id)
            #else
            self.automationsRequest = AutomationsRequest(id: gateway.id)
            #endif
        }
    }
}

/// iPhone: opening a chat shows the detail column; a link to an unknown gateway shows the list.
/// Its own modifier to keep `RootView.body` within the type checker's limits.
private struct CompactColumnRouting: ViewModifier {
    @Binding var column: NavigationSplitViewColumn
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .onChange(of: self.app.openRequests) { self.column = .detail }
            .onChange(of: self.app.gatewayListRequests) { self.column = .sidebar }
    }
}

#if os(iOS)
/// iPad: the sidebar toggle for the chat's "Show Sidebar" button, ⌃⌘S and the command palette
/// (#564). None on iPhone, whose split view is a stack.
private struct SidebarToggleProvider: ViewModifier {
    @Binding var columns: NavigationSplitViewVisibility
    let isSplitView: Bool
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var toggle: SidebarToggle? {
        guard self.isSplitView, self.sizeClass == .regular else { return nil }
        return SidebarToggle(isCollapsed: self.columns == .detailOnly) {
            withAnimation { self.columns = SidebarToggle.toggled(self.columns) }
        }
    }

    func body(content: Content) -> some View {
        let toggle = self.toggle
        content
            .environment(\.sidebarToggle, toggle)
            .focusedSceneValue(\.sidebarToggle, toggle)
    }
}
#endif

/// Keeps the app badge in sync with unread chats. Its own view because the count reads every
/// session: watching it from `RootView` rebuilt the sidebar whenever a chat was read.
private struct UnreadBadgeSync: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Color.clear
            .onChange(of: self.app.totalUnread, initial: true) { _, count in
                self.app.notifier.setBadge(count)
                #if os(macOS)
                NSApplication.shared.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
                #endif
            }
    }
}

/// Asks once, when a real Gateway first connects while the demo is still here, whether to remove
/// the demo. Its own view, so watching every Gateway's state doesn't re-render `RootView`.
private struct DemoRemovalOffer: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        // Not over the Add Gateway wizard or a Gateway's setup wizard: it asks once they're done.
        let busy = self.app.firstRun.presentation != nil || self.app.gateways.contains { $0.setup.isPresented }
        let offer = busy ? nil : self.app.demoRemovalOffer
        Color.clear
            .alert(L("Remove the Demo?"), isPresented: .constant(offer != nil), presenting: offer) { _ in
                Button(L("Remove Demo"), role: .destructive) { self.app.answerDemoRemovalOffer(remove: true) }
                Button(L("Keep Demo"), role: .cancel) { self.app.answerDemoRemovalOffer(remove: false) }
            } message: { gateway in
                Text("You're connected to \(gateway.profile.name). Remove the demo and its sample chats from this device? You can try it again any time from Add Gateway.", bundle: .module)
            }
    }
}

/// The split view's detail column. Its own view so only it, not `RootView` and the sidebar it
/// builds, re-renders when the selected chat changes.
private struct GatewayDetail: View {
    let gateway: GatewayStore
    let sidebarSplitKey: Binding<String?>
    @Environment(AppModel.self) private var app
    @Environment(\.openAppSettings) private var openAppSettings

    var body: some View {
        let gateway = self.gateway
        Group {
            switch gateway.state {
            case let .awaitingPairing(requestId, deviceId):
                PairingView(requestId: requestId, deviceId: deviceId)
            case let .failed(message) where gateway.sessions.isEmpty:
                FailedView(message: message) { self.openAppSettings(.gateways, gateway: gateway.id) }
            default:
                if let key = gateway.selectedKey {
                    let chat = gateway.chat(for: key)
                    // Keyed per gateway, not per chat: the chat view, its transcript table and their
                    // measured layouts are kept and only the chat swaps, so a switch doesn't rebuild
                    // the tree (#571). `ChatView` scopes its per-chat state itself. It stays inside a stable,
                    // full-size container, with the title and toolbar outside it: replacing the
                    // toolbar with it makes macOS redraw every toolbar button on each switch (#262);
                    // see CONTRIBUTING.md and `ToolbarStabilityCheck`.
                    ZStack {
                        ChatView(chat: chat)
                            .id(gateway.id)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .modifier(ChatSplitHost(gateway: gateway, sidebarSplitKey: self.sidebarSplitKey))
                    .modifier(ChatChrome())
                } else if gateway.state.isConnected {
                    ContentUnavailableView(L("Pick a chat"), systemImage: "bubble.left.and.bubble.right",
                                           description: Text("Choose a chat from the sidebar or start a new one.", bundle: .module))
                } else {
                    ProgressView(L("Connecting to \(gateway.profile.name)…"))
                }
            }
        }
        .environment(gateway)
        .onChange(of: gateway.selectedKey) { self.app.updateVisible() }
    }
}

#if os(macOS)
/// Brings the main window forward when a wizard opens on it, e.g. from Gateway Settings or the
/// menu bar, so it isn't left behind another window (#131).
private struct MainWindowFronting: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .onChange(of: self.app.firstRun.presentationCount) { QuickCaptureController.shared.showMainWindow() }
            .onChange(of: self.app.selectedGateway?.setup.isPresented ?? false) { _, presented in
                if presented { QuickCaptureController.shared.showMainWindow() }
            }
    }
}
#endif

/// Pincer Settings: a tabbed window on macOS, like the system's own apps; a list of pages on iOS.
/// Both use `AppSettingsPage`, so the structure is the same everywhere.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    #if os(macOS)
    @State private var tab = AppSettingsPage.general
    #endif

    var body: some View {
        #if os(macOS)
        TabView(selection: self.$tab) {
            ForEach(AppSettingsPage.pages(on: .mac)) { page in
                Tab(page.tabTitle, systemImage: page.systemImage, value: page) {
                    SettingsForm(page: page)
                }
            }
        }
        .frame(width: 580)
        .onAppear { self.takePendingPage() }
        .onChange(of: self.app.pendingAppSettingsPage) { self.takePendingPage() }
        #else
        List(AppSettingsPage.pages(on: .current)) { page in
            NavigationLink(value: page) {
                Label(page.title, systemImage: page.systemImage)
            }
        }
        .navigationTitle(L("Settings"))
        .toolbar { self.doneButton }
        .navigationDestination(for: AppSettingsPage.self) { page in
            SettingsForm(page: page)
                .navigationTitle(page.title)
                .toolbar { self.doneButton }
        }
        #endif
    }

    #if os(iOS)
    /// Every page has Done, so a sheet opened straight at a page closes in one tap.
    var close: () -> Void = {}

    private var doneButton: some ToolbarContent {
        SheetDoneToolbarItem(action: self.close)
    }
    #endif

    #if os(macOS)
    private func takePendingPage() {
        if let page = self.app.takePendingAppSettingsPage() { self.tab = page }
    }
    #endif
}

#if os(macOS)
/// Sizes a settings tab to its content's height, capped so the window always fits the screen.
/// Applied to every tab by `SettingsForm`, so adding sections can't push the window off screen.
struct SettingsHeightCap: ViewModifier {
    /// Room for the title bar and tab toolbar, plus a margin so the window never touches the Dock.
    static let windowChrome = CGFloat(SettingsContentHeight.windowChrome)
    /// Tall enough for any tab on a large display, without a towering window.
    static let comfortableMax = CGFloat(SettingsContentHeight.comfortableMax)
    static let minimum = CGFloat(SettingsContentHeight.minimum)

    let maxHeight: CGFloat

    static func limit(visibleScreenHeight: CGFloat?) -> CGFloat {
        CGFloat(SettingsContentHeight.limit(visibleScreenHeight: visibleScreenHeight.map(Double.init)))
    }

    func body(content: Content) -> some View {
        CappedHeightLayout(maxHeight: self.maxHeight) { content }
    }
}

/// Reads the display of this form's native window, rather than whichever app window is key.
private struct SettingsScreenHeightReader: NSViewRepresentable {
    let provider: @MainActor (NSScreen?) -> CGFloat?
    let onHeight: @MainActor (CGFloat?) -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.provider = self.provider
        view.onHeight = self.onHeight
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.provider = self.provider
        view.onHeight = self.onHeight
    }

    static func dismantleNSView(_ view: ObserverView, coordinator: ()) {
        NotificationCenter.default.removeObserver(view)
        view.onHeight = nil
    }

    final class ObserverView: NSView {
        var provider: (@MainActor (NSScreen?) -> CGFloat?)?
        var onHeight: (@MainActor (CGFloat?) -> Void)?
        private var refreshPending = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window = self.window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(self.displayChanged),
                name: NSWindow.didChangeScreenNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(self.displayChanged),
                name: NSApplication.didChangeScreenParametersNotification, object: nil)
            self.refreshSoon()
        }

        @objc private func displayChanged(_ notification: Notification) { self.refreshSoon() }

        private func refreshSoon() {
            guard !self.refreshPending else { return }
            self.refreshPending = true
            // Native attachment can occur during a SwiftUI update. Apply the finished scalar on
            // the next turn, coalescing multiple display notifications without mutating that update.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.refreshPending = false
                guard let window = self.window, let provider = self.provider else { return }
                self.onHeight?(provider(window.screen))
            }
        }
    }
}

/// Reports `min(ideal height, maxHeight)`, so short content stays compact and tall content scrolls.
private struct CappedHeightLayout: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let ideal = subview.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, self.maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
#endif

enum ReactionFeature {
    static let enabledKey = "pincer.reactions.enabled"
    static let defaultEnabled = false

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: self.enabledKey) as? Bool ?? self.defaultEnabled
    }
}

struct SettingsForm: View {
    typealias Section = AppSettingsSection

    let sections: [Section]
    var speechCatalog: AppleDeviceSpeechCatalog = .shared
    #if os(macOS)
    /// Every tab hugs its content but never grows taller than this; longer tabs scroll.
    @State private var screenMaxHeight: CGFloat
    var maxHeight: CGFloat { self.maxHeightOverride ?? self.screenMaxHeight }
    let maxHeightOverride: CGFloat?
    let visibleScreenHeightProvider: @MainActor (NSScreen?) -> CGFloat?

    @MainActor init(
        sections: [Section], speechCatalog: AppleDeviceSpeechCatalog = .shared, maxHeight: CGFloat? = nil,
        visibleScreenHeightProvider: @escaping @MainActor (NSScreen?) -> CGFloat? = { screen in
            (screen ?? NSScreen.main)?.visibleFrame.height
        }
    ) {
        self.sections = sections
        self.speechCatalog = speechCatalog
        self.maxHeightOverride = maxHeight
        self.visibleScreenHeightProvider = visibleScreenHeightProvider
        self._screenMaxHeight = State(initialValue: maxHeight ?? SettingsHeightCap.limit(visibleScreenHeight: visibleScreenHeightProvider(nil)))
    }
    #else
    init(sections: [Section], speechCatalog: AppleDeviceSpeechCatalog = .shared) {
        self.sections = sections
        self.speechCatalog = speechCatalog
    }
    #endif
    @Environment(AppModel.self) private var app
    @AppStorage(ThinkingDisplay.storageKey) private var thinkingDisplay = ThinkingDisplay.defaultValue
    @AppStorage(ReactionFeature.enabledKey) private var reactionsEnabled = ReactionFeature.defaultEnabled
    @AppStorage("pincer.loadWebImages") private var loadWebImages = true
    @AppStorage("pincer.showSubagentRuns") private var showSubagentRuns = false
    @AppStorage("pincer.showMessagePreviews") private var showMessagePreviews = true
    @AppStorage(SessionFilesModel.showInPanelKey) private var showFilesInPanel = true
    @AppStorage(AppTheme.presetKey) private var preset = ThemePreset.standard
    @AppStorage(AppTheme.modeKey) private var mode = AppearanceMode.system
    @Environment(\.appTheme) private var theme

    var body: some View {
        Form {
            ForEach(self.sections, id: \.self) { self.section($0) }
        }
        .formStyle(.grouped)
        #if os(macOS)
        .modifier(SettingsHeightCap(maxHeight: self.maxHeight))
        .background {
            if self.maxHeightOverride == nil {
                SettingsScreenHeightReader(provider: self.visibleScreenHeightProvider) { height in
                    let cap = SettingsHeightCap.limit(visibleScreenHeight: height)
                    if self.screenMaxHeight != cap { self.screenMaxHeight = cap }
                }
            }
        }
        #endif
    }

    @ViewBuilder private func section(_ section: Section) -> some View {
        switch section {
        case .you:
            OwnerNameSettingsSection()
        case .tips:
            TipsSettingsSection()
        case .help:
            PrivacySupportSettingsSection()
        case .readAloud:
            ReadAloudSettingsSection(catalog: self.speechCatalog)
        case .dictation:
            DictationSettingsSection(catalog: self.speechCatalog)
        case .location:
            LocationSettingsSection()
        case .appleHealth:
            #if os(iOS)
            AppleHealthSettingsSection()
            #endif
        case .launch:
            #if os(macOS)
            LaunchAtLoginSettingsSection()
            #endif
        case .quickCapture:
            #if os(macOS)
            QuickCaptureSettingsSection()
            #endif
        case .menuBar:
            #if os(macOS)
            MenuBarSettingsSection()
            #endif
        case .appearance:
            SwiftUI.Section {
                Picker(L("Appearance"), selection: self.$mode) {
                    ForEach(AppearanceMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                ThemePresetGrid(selection: self.$preset)
            } header: {
                Text("Theme", bundle: .module)
            } footer: {
                Text("Themes set the accent, links, avatars and backgrounds. Default follows your system accent color.", bundle: .module)
            }
        case .avatars:
            AvatarSettingsSection()
        case .colors:
            SwiftUI.Section {
                ForEach(ThemeRole.allCases) { role in
                    ThemeColorRow(role: role, theme: self.theme)
                }
            } header: {
                HStack {
                    Text("Colors", bundle: .module)
                    Spacer()
                    if !self.theme.overrides.isEmpty {
                        Button(L("Reset All")) { AppTheme.resetOverrides() }
                            .buttonStyle(.borderless)
                            .font(.callout)
                    }
                }
            } footer: {
                Text("Pick a color to override the theme for just that part.", bundle: .module)
            }
        case .conversation:
            SwiftUI.Section(L("Conversation")) {
                Picker(selection: self.$thinkingDisplay) {
                    ForEach(ThinkingDisplay.allCases) { Text($0.label).tag($0) }
                } label: {
                    Text("Thinking steps", bundle: .module)
                    Text(self.thinkingDisplay.detail + " Includes reasoning and tool calls.")
                }
                Toggle(isOn: self.$reactionsEnabled) {
                    Text("Enable experimental reactions", bundle: .module)
                    Text("Off by default. Reactions may not interoperate across channels or Gateways.", bundle: .module)
                }
            }
            ComposerFormattingSettingsSection()
        case .webImages:
            SwiftUI.Section(L("Web Content")) {
                Toggle(isOn: self.$loadWebImages) {
                    Text("Load images the agent links from the web", bundle: .module)
                    Text("Like OpenClaw's web UI. The image's website can see your IP address.", bundle: .module)
                }
            }
        case .sidebar:
            SwiftUI.Section(L("Sidebar")) {
                Toggle(isOn: self.$showMessagePreviews) {
                    Text("Show last message under each chat", bundle: .module)
                    Text("A one-line preview of the latest message in the chat list.", bundle: .module)
                }
                Toggle(isOn: self.$showSubagentRuns) {
                    Text("List subagent runs under their chat", bundle: .module)
                    Text("Off keeps one thread per chat. Open a run from its tool call instead.", bundle: .module)
                }
            }
            SwiftUI.Section(L("Workspace panel")) {
                Toggle(isOn: self.$showFilesInPanel) {
                    Text("Show Files in the workspace panel", bundle: .module)
                    Text("The files the agent changed, read and produced in this chat. Editing needs Full Management.", bundle: .module)
                }
            }
        case .notifications:
            NotificationSettingsSection()
        case .keyboardShortcuts:
            KeyboardShortcutsSettingsSections()
        case .gateways:
            GatewaysSettingsSection()
        case .device:
            SwiftUI.Section(L("This device")) {
                LabeledContent(L("Device ID")) {
                    if let deviceId = self.app.deviceIdForDisplay {
                        Text(deviceId.prefix(16) + "…")
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    } else {
                        Text("—")
                            .font(.caption.monospaced())
                    }
                }
                LabeledContent(L("Role"), value: "operator (read, write, approvals, questions)")
            }
        case .storage:
            TranscriptCacheSettingsSection()
        case .spotlight:
            SpotlightSettingsSection()
        }
    }
}

/// How much room cached transcripts take, and a way to clear them (e.g. after a bad cache).
private struct TranscriptCacheSettingsSection: View {
    @Environment(AppModel.self) private var app
    @State private var usage: Int64?
    @State private var confirming = false
    @State private var confirmingUnsent = false
    private let enabled = TranscriptCache.root != nil

    var body: some View {
        SwiftUI.Section {
            LabeledContent(L("Cached transcripts")) {
                if !self.enabled {
                    Text("Off", bundle: .module)
                } else if let usage {
                    Text(usage.formatted(.byteCount(style: .file)))
                        .monospacedDigit()
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            Button(L("Clear Cache…"), role: .destructive) { self.confirming = true }
                .disabled(!self.enabled || self.usage == 0)
                .confirmationDialog(L("Clear cached transcripts?"), isPresented: self.$confirming, titleVisibility: .visible) {
                    Button(L("Clear Cache"), role: .destructive) {
                        Task {
                            await self.app.clearTranscriptCache()
                            await self.measure()
                        }
                    }
                } message: {
                    Text("Chats are downloaded again from your Gateways when you open them, and message search is rebuilt. Nothing on your Gateways is deleted.", bundle: .module)
                }
            LabeledContent(L("Outbox")) {
                Text(self.outboxSummary)
                    .monospacedDigit()
            }
            Button(L("Clear Outbox…"), role: .destructive) { self.confirmingUnsent = true }
                .disabled(self.app.unsentCount == 0)
                .confirmationDialog(L("Clear the outbox?"), isPresented: self.$confirmingUnsent, titleVisibility: .visible) {
                    Button(L("Clear Outbox"), role: .destructive) { self.app.discardUnsentMessages() }
                } message: {
                    Text("Queued and failed messages, and their attachments, are deleted from this device without being sent. Chats and cached transcripts aren’t affected.", bundle: .module)
                }
        } header: {
            Text("Storage", bundle: .module)
        } footer: {
            Text("Chat history is kept on this device so chats open instantly, even offline, and so you can search your messages. Messages you write offline, with their attachments, wait here until they send.", bundle: .module)
        }
        .task { await self.measure() }
    }

    private var outboxSummary: String {
        let count = self.app.unsentCount
        let messages = count == 1 ? L("1 message") : L("\(count.formatted()) messages")
        let bytes = self.app.outboxAttachmentBytes
        guard bytes > 0 else { return messages }
        return "\(messages) · \(bytes.formatted(.byteCount(style: .file)))"
    }

    private func measure() async {
        guard self.enabled else { return }
        self.usage = await TranscriptCache.diskUsage()
    }
}

/// Swatches for the built-in themes.
private struct ThemePresetGrid: View {
    @Binding var selection: ThemePreset

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: Theme.Spacing.lg)], spacing: Theme.Spacing.lg) {
            ForEach(ThemePreset.allCases) { preset in
                Button { self.selection = preset } label: { self.swatch(preset) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("\(preset.label) theme"))
                    .accessibilityAddTraits(preset == self.selection ? .isSelected : [])
            }
        }
        .padding(.vertical, Theme.Spacing.xs)
    }

    private func swatch(_ preset: ThemePreset) -> some View {
        let selected = preset == self.selection
        let colors = preset.swatch
        return VStack(spacing: Theme.Spacing.sm) {
            HStack(spacing: -6) {
                ForEach(colors.indices, id: \.self) { index in
                    Circle()
                        .fill(colors[index].gradient)
                        .overlay(Circle().stroke(.background, lineWidth: 2))
                        .frame(width: 22, height: 22)
                }
            }
            Text(preset.label)
                .font(.caption)
                .foregroundStyle(selected ? .primary : .secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.md)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
            .fill(selected ? AnyShapeStyle(colors[0].opacity(0.15)) : AnyShapeStyle(.quinary)))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
            .strokeBorder(selected ? colors[0] : .clear, lineWidth: 2))
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
    }
}

/// One themeable color: a picker, and a reset button once the user has overridden it. The picker
/// edits local state, so the color panel isn't reset to the old color while the save round-trips
/// through UserDefaults.
private struct ThemeColorRow: View {
    let role: ThemeRole
    let theme: AppTheme
    @State private var picked: Color?

    var body: some View {
        let overridden = self.theme.overrides[self.role] != nil
        HStack {
            ColorPicker(selection: Binding(
                get: { self.picked ?? self.theme.color(self.role) },
                set: { color in
                    self.picked = color
                    AppTheme.setOverride(color, for: self.role)
                }
            ), supportsOpacity: false) {
                HStack(spacing: Theme.Spacing.sm) {
                    Text(self.role.label)
                    if overridden {
                        Text("Custom", bundle: .module).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if overridden {
                Button {
                    AppTheme.setOverride(nil, for: self.role)
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.borderless)
                .help(L("Use the theme's color"))
                .accessibilityLabel(L("Reset \(self.role.label)"))
            }
        }
        // Reset or Reset All: follow the theme again.
        .onChange(of: overridden) { _, overridden in
            if !overridden { self.picked = nil }
        }
    }
}

extension SettingsForm {
    /// One Settings page (a macOS tab or an iOS page), with this platform's sections.
    @MainActor init(page: AppSettingsPage) {
        self.init(sections: page.sections(on: .current))
    }
}

extension AppSettingsSection {
    /// Sections that exist on this platform.
    @MainActor static var available: [Self] {
        let here = AppSettingsPage.sections(on: .current)
        return Self.allCases.filter(here.contains)
    }
}
