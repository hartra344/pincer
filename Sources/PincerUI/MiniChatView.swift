#if os(macOS)
import PincerKit
import SwiftUI

/// The chat the mini chat shows. Set only while the panel is open, so a closed one renders nothing.
@MainActor
@Observable
final class MiniChatModel {
    @ObservationIgnored let app: AppModel
    private(set) var isOpen = false
    private(set) var target: Notifier.Target?

    init(app: AppModel) { self.app = app }

    var gateway: GatewayStore? {
        self.app.gateways.first { $0.id == self.target?.gatewayId }
    }

    func open() {
        self.isOpen = true
        self.showMostRecent()
    }

    func close() {
        guard self.isOpen else { return }
        self.isOpen = false
        self.target = nil
        self.app.setMiniChat(nil)
    }

    func showMostRecent() {
        self.show(MiniChat.entries(app: self.app, now: MenuBarClock.shared.now).first?.target)
    }

    func show(_ target: Notifier.Target?) {
        guard self.isOpen, self.target != target else { return }
        self.target = target
        self.app.setMiniChat(target.map { ChatWindowRef(gatewayId: $0.gatewayId, sessionKey: $0.sessionKey) })
    }
}

/// The panel under the menu bar icon: the agent, a chat switcher, and the chat itself.
struct MiniChatView: View {
    static let size = CGSize(width: 380, height: 500)
    static let corner: CGFloat = 22

    let model: MiniChatModel
    @Environment(AppModel.self) private var app
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            if self.model.isOpen {
                if let gateway = self.model.gateway, let key = self.model.target?.sessionKey {
                    MiniChatHeader(model: self.model, chat: gateway.chat(for: key))
                        .environment(gateway)
                    MiniChatContent(gateway: gateway, key: key)
                        .id(gateway.id)
                        .onChange(of: ChatWindow.isGone(key, in: gateway)) { _, gone in
                            if gone { self.model.showMostRecent() }
                        }
                } else {
                    MiniChatHeader(model: self.model, chat: nil)
                    self.empty
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: self.model.target != nil && self.model.gateway == nil) { _, removed in
            if removed { self.model.showMostRecent() }
        }
        // Tints the window's material enough to keep secondary text readable over any wallpaper.
        .background((self.theme.background(.chatBackground) ?? Color(nsColor: .windowBackgroundColor)).opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Self.corner, style: .continuous).strokeBorder(.separator, lineWidth: 0.5))
        // The panel isn't one of the app's scenes, so nothing else says it's active.
        .environment(\.scenePhase, .active)
        .environment(\.miniChat, MiniChatContext(
            dismiss: { MenuBarController.shared.close() },
            permissionPrompt: { MenuBarController.shared.permissionPrompt($0) }))
        .ignoresSafeArea()
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(L("No chats yet"), systemImage: "bubble.left.and.bubble.right")
        } description: {
            Text("Open Pincer to connect a Gateway or start a chat.", bundle: .module)
        } actions: {
            Button(L("Open Pincer")) { MenuBarController.shared.openInPincer() }
                .glassButton()
        }
        // The first chats to load open here.
        .onChange(of: MiniChat.entries(app: self.app, now: .distantPast).first?.target) { _, target in
            if self.model.target == nil { self.model.show(target) }
        }
    }
}

private struct MiniChatContent: View {
    let gateway: GatewayStore
    let key: String
    @State private var dictationSceneID = UUID()

    var body: some View {
        ChatView(chat: self.gateway.chat(for: self.key))
            .environment(self.gateway)
            .environment(\.chatWindowKey, self.key)
            .modifier(DetachedChatScene())
            .environment(\.dictationSceneID, self.dictationSceneID)
            .environment(\.openGatewaySettings, GatewaySettingsOpener { gateway, destination, routes in
                gateway.settings.requestedRoutes = routes
                gateway.settings.requestedDestination = destination
                Self.openWindow("gateway-settings", gateway)
            })
            .environment(\.openAutomations, AutomationsOpener { Self.openWindow("automations", $0) })
            // Links to a run, a subagent or another chat select it in the main window.
            .onChange(of: self.gateway.selectedKey) { old, _ in
                // A selected chat that's gone was replaced, not switched by a link.
                guard let old, self.gateway.sessions[old] != nil, MenuBarController.shared.panel?.isKeyWindow == true else { return }
                MenuBarController.shared.close()
                QuickCaptureController.shared.showMainWindow()
            }
    }

    private static func openWindow(_ id: String, _ gateway: GatewayStore) {
        MenuBarController.shared.close()
        NSApp.activate()
        QuickCaptureController.shared.openWindow?(id: id, value: gateway.id)
    }
}

private struct MiniChatHeader: View {
    let model: MiniChatModel
    let chat: ChatStore?
    @Environment(AppModel.self) private var app
    @Environment(GatewayStore.self) private var gateway: GatewayStore?

    private static let avatar: CGFloat = 52

    var body: some View {
        ZStack(alignment: .top) {
            HStack {
                Menu {
                    MenuBarContent(app: self.app)
                } label: {
                    MiniChatButtonLabel(systemImage: "ellipsis")
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .help(Text("Menu", bundle: .module))
                .accessibilityLabel(Text("Menu", bundle: .module))
                Spacer()
                Button { MenuBarController.shared.openInPincer() } label: {
                    MiniChatButtonLabel(systemImage: "macwindow")
                }
                .buttonStyle(.plain)
                .help(Text("Open in Pincer (⌘O)", bundle: .module))
                .accessibilityLabel(Text("Open in Pincer", bundle: .module))
            }
            if let chat, let gateway {
                VStack(spacing: Theme.Spacing.xs) {
                    let agent = gateway.agent(chat.sessionRow?.agentId ?? SessionKey.agentId(from: chat.sessionKey) ?? "main")
                    ChatAgentAvatar(chat: chat, agent: agent, size: Self.avatar)
                        .id(agent.id)
                    MiniChatSwitcher(model: self.model, title: Self.title(chat.sessionRow, agent: agent.name))
                }
            }
        }
        .padding(Theme.Spacing.lg)
    }

    /// The agent's name in its main chat, since every agent has a "Main".
    static func title(_ row: SessionRow?, agent: String) -> String {
        guard let row, !row.isMain else { return agent }
        return row.title
    }
}

private struct MiniChatButtonLabel: View {
    let systemImage: String

    var body: some View {
        Image(systemName: self.systemImage)
            .font(.system(size: 13, weight: .semibold))
            .frame(width: 30, height: 30)
            .contentShape(Circle())
            .glassSurface(in: Circle(), interactive: true)
    }
}

/// The chat's name; click it to switch chats. Has the icon's dot while another chat wants attention.
private struct MiniChatSwitcher: View {
    let model: MiniChatModel
    let title: String
    @Environment(AppModel.self) private var app

    var body: some View {
        let entries = MiniChat.entries(app: self.app, now: MenuBarClock.shared.now)
        let othersWaiting = entries.contains { $0.target != self.model.target && $0.wantsAttention }
        Menu {
            ForEach(entries) { entry in
                Toggle(isOn: Binding(get: { entry.target == self.model.target },
                                     set: { _ in MenuBarController.shared.show(entry.target) })) {
                    if entry.needsYou {
                        Label(entry.label, systemImage: "exclamationmark.bubble")
                    } else if entry.isUnread {
                        Label(entry.label, systemImage: "circle.fill")
                    } else {
                        Text(entry.label)
                    }
                }
                .accessibilityValue(entry.needsYou ? L("Needs you") : entry.isUnread ? L("Unread") : "")
            }
        } label: {
            HStack(spacing: Theme.Spacing.xs) {
                Text(self.title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                if othersWaiting {
                    Circle()
                        .fill(Color(nsColor: MenuBarIcon.dotColor))
                        .frame(width: 7, height: 7)
                }
            }
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.vertical, Theme.Spacing.xs)
            .contentShape(Capsule())
            .glassSurface(in: Capsule(), interactive: true)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(maxWidth: 240)
        .fixedSize(horizontal: false, vertical: true)
        .help(Text("Switch chats", bundle: .module))
        .accessibilityLabel(Text("Switch chats", bundle: .module))
        .accessibilityValue(othersWaiting ? L("\(self.title), other chats want attention") : self.title)
    }
}
#endif
