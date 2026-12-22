import PincerKit
import SwiftUI

/// Opens a chat in a window of its own (#48). Does nothing where there are no chat windows (iOS).
struct ChatWindowOpener {
    var open: (@MainActor (ChatWindowRef) -> Void)?

    var isAvailable: Bool { self.open != nil }

    @MainActor
    func callAsFunction(_ gateway: GatewayStore, key: String) {
        self.open?(ChatWindowRef(gatewayId: gateway.id, sessionKey: key))
    }
}

extension EnvironmentValues {
    @Entry var openChatWindow = ChatWindowOpener()
    /// The chat a chat window shows. Chat chrome reads it instead of the gateway's selection, which
    /// belongs to the main window.
    @Entry var chatWindowKey: String?
    @Entry var isDetachedChatScene = false
}

/// Set for a chat in the menu bar's mini chat, which leaves out chrome that needs more room.
struct MiniChatContext {
    let dismiss: @MainActor () -> Void
    let permissionPrompt: @MainActor (_ shown: Bool) -> Void
}

extension EnvironmentValues {
    @Entry var miniChat: MiniChatContext?
}

extension ChatWindowOpener {
    #if os(macOS)
    static func window(_ openWindow: OpenWindowAction) -> ChatWindowOpener {
        ChatWindowOpener { openWindow(id: ChatWindow.sceneId, value: $0) }
    }
    #endif
}

/// Marks the detached scene without conflating the split pane's chatWindowKey override.
struct DetachedChatScene: ViewModifier {
    func body(content: Content) -> some View { content.environment(\.isDetachedChatScene, true) }
}

/// One chat, its title, toolbar and composer, sharing the app's gateway connection. While it's on
/// screen the chat stays loaded and live, and isn't notified (see `AppModel.chatWindowOpened`).
struct ChatWindow: View {
    static let sceneId = "chat"

    let ref: ChatWindowRef?
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let ref, let gateway = self.app.gateways.first(where: { $0.id == ref.gatewayId }) {
                if Self.isGone(ref.sessionKey, in: gateway) {
                    ContentUnavailableView(L("Chat unavailable"), systemImage: "bubble.left.and.bubble.right",
                                           description: Text("This chat was deleted.", bundle: .module))
                } else {
                    ChatWindowContent(ref: ref, gateway: gateway)
                }
            } else {
                ContentUnavailableView(L("Chat unavailable"), systemImage: "bubble.left.and.bubble.right",
                                       description: Text("This chat's Gateway was removed.", bundle: .module))
            }
        }
        .task { self.app.start() }
        .modifier(AppActivityTracking())
    }

    /// The same rule the main window uses to drop a selection: connected, sessions listed, and no
    /// row for the chat.
    static func isGone(_ key: String, in gateway: GatewayStore) -> Bool {
        gateway.state.isConnected && !gateway.sessions.isEmpty && gateway.sessions[key] == nil
    }
}

private struct ChatWindowContent: View {
    let ref: ChatWindowRef
    let gateway: GatewayStore
    @State private var dictationSceneID = UUID()
    @Environment(AppModel.self) private var app
    @Environment(\.appTheme) private var theme
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        NavigationStack {
            ZStack {
                ChatView(chat: self.gateway.chat(for: self.ref.sessionKey))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { self.theme.background(.chatBackground)?.ignoresSafeArea() }
            .modifier(ChatChrome())
        }
        .environment(self.gateway)
        .environment(\.chatWindowKey, self.ref.sessionKey)
        .modifier(DetachedChatScene())
        .environment(\.dictationSceneID, self.dictationSceneID)
        .environment(\.openGatewaySettings, GatewaySettingsOpener { gateway, destination, routes in
            gateway.settings.requestedRoutes = routes
            gateway.settings.requestedDestination = destination
            self.openWindow(id: "gateway-settings", value: gateway.id)
        })
        .environment(\.openAutomations, AutomationsOpener { gateway in
            self.openWindow(id: "automations", value: gateway.id)
        })
        #if os(macOS)
        .background(ChatWindowNotificationVisibility(app: self.app, ref: self.ref))
        #else
        .onAppear { self.app.chatWindowOpened(self.ref) }
        .onDisappear { self.app.chatWindowClosed(self.ref) }
        #endif
        .modifier(ChatWindowVisibility(gateway: self.gateway, key: self.ref.sessionKey))
        #if os(macOS)
        .modifier(MainWindowForLinks(gateway: self.gateway))
        #endif
    }
}

/// Reports the window's chat as visible (#374, #395) while its scene is active and focused, so
/// messages that land in it are marked read like in the main window.
struct ChatWindowVisibility: ViewModifier {
    let gateway: GatewayStore
    let key: String
    @State private var viewer = "window-" + UUID().uuidString
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @Environment(\.controlActiveState) private var controlActiveState
    #endif

    func body(content: Content) -> some View {
        content
            .onChange(of: self.visible ? self.key : nil, initial: true) { _, shown in
                self.gateway.setVisibleChat(shown, viewer: self.viewer)
            }
            .onDisappear { self.gateway.setVisibleChat(nil, viewer: self.viewer) }
    }

    private var visible: Bool {
        #if os(macOS)
        return self.scenePhase == .active && self.controlActiveState == .key
        #else
        return self.scenePhase == .active
        #endif
    }
}

#if os(macOS)
/// Links in a chat window (a run, a subagent, another chat) open in the main window, which comes
/// forward. The selection only changes from here while this window is key.
private struct MainWindowForLinks: ViewModifier {
    let gateway: GatewayStore
    @Environment(\.controlActiveState) private var activeState

    func body(content: Content) -> some View {
        content.onChange(of: self.gateway.selectedKey) {
            if self.activeState == .key { QuickCaptureController.shared.showMainWindow() }
        }
    }
}
#endif

#if os(macOS)
private struct ChatWindowCommandTargetKey: FocusedValueKey { typealias Value = ChatWindowCommandTarget }
extension FocusedValues {
    var chatWindowCommandTarget: ChatWindowCommandTarget? {
        get { self[ChatWindowCommandTargetKey.self] }
        set { self[ChatWindowCommandTargetKey.self] = newValue }
    }
}
/// File ▸ Open Chat in New Window (⌥⌘N) for the main window's focused chat.
struct ChatWindowCommands: Commands {
    let app: AppModel
    @FocusedValue(\.chatWindowCommandTarget) private var focusedTarget
    @Environment(\.openWindow) private var openWindow

    private var resolvedTarget: ChatWindowCommandTarget? {
        let main = self.app.selectedGateway.flatMap { gateway in
            gateway.focusedKey.map { ChatWindowCommandTarget(ref: .init(gatewayId: gateway.id, sessionKey: $0), isDetached: false) }
        }
        return ChatWindowCommandTarget.resolve(main: main, focused: self.focusedTarget) { ref in
            guard let gateway = self.app.gateways.first(where: { $0.id == ref.gatewayId }) else { return false }
            return !ChatWindow.isGone(ref.sessionKey, in: gateway)
        }
    }

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button(L("Open Chat in New Window")) {
                // The focused side of the split view (#404); opening it in a window closes the split.
                guard let target = self.resolvedTarget,
                      let gateway = self.app.gateways.first(where: { $0.id == target.ref.gatewayId }) else { return }
                let key = target.ref.sessionKey
                ChatWindowOpener.window(self.openWindow)(gateway, key: key)
                if !target.isDetached && key == gateway.visibleSplitKey { gateway.closeSplit() }
            }
            .shortcut(.openChatInNewWindow)
            .disabled(self.resolvedTarget == nil)
        }
        CommandGroup(after: .sidebar) {
            if let gateway = self.app.selectedGateway, gateway.visibleSplitKey != nil {
                Button(L("Close Split View")) { gateway.closeSplit() }
                    .shortcut(.toggleSplitView)
                Button(L("Swap Chats")) { gateway.swapSplit() }
                    .shortcut(.swapSplitChats)
            } else {
                Button(L("Split Right")) {
                    guard let gateway = self.app.selectedGateway, gateway.selectedKey != nil,
                          let key = self.app.splitCandidate(for: gateway) else { return }
                    gateway.openInSplit(key)
                }
                .shortcut(.toggleSplitView)
                .disabled(self.app.selectedGateway.flatMap { $0.selectedKey == nil ? nil : self.app.splitCandidate(for: $0) } == nil)
            }
        }
    }
}
#endif

/// Keeps `AppModel.appIsActive` current. On macOS it follows the app, not one window's scene phase:
/// with the main window minimized, a chat window in front still counts as active, so the chats on
/// screen aren't notified (#48). On iOS the scene phase is the app's.
struct AppActivityTracking: ViewModifier {
    @Environment(AppModel.self) private var app
    #if os(iOS)
    @Environment(\.scenePhase) private var scenePhase
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .onAppear { self.app.appIsActive = NSApplication.shared.isActive }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                self.app.appIsActive = true
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                self.app.appIsActive = false
            }
        #else
        content
            .onChange(of: self.scenePhase, initial: true) { _, phase in
                self.app.appIsActive = phase == .active
                if phase != .inactive { self.app.appIsInBackground = phase == .background }
                if phase == .background { Task { await self.app.flushOutboxWrites() } }
            }
        #endif
    }
}
