#if os(macOS)
import AppKit
@testable import PincerKit
import SwiftUI
import Testing
@testable import PincerUI

@MainActor
@Suite("Mini chat panel and menu bar icon")
struct MiniChatPanelTests {
    private let screen = NSRect(x: 0, y: 80, width: 1440, height: 795)
    private let size = NSSize(width: 380, height: 500)

    @Test func sitsCenteredUnderTheIcon() {
        let origin = MiniChatPanel.origin(anchor: NSRect(x: 900, y: 875, width: 40, height: 25), visible: self.screen, size: self.size)
        #expect(origin == NSPoint(x: 730, y: 369))
    }

    @Test func staysOnScreen() {
        let right = MiniChatPanel.origin(anchor: NSRect(x: 1410, y: 875, width: 30, height: 25), visible: self.screen, size: self.size)
        #expect(right.x + self.size.width == self.screen.maxX - 8)
        let secondDisplay = NSRect(x: -1920, y: 0, width: 1920, height: 400)
        let left = MiniChatPanel.origin(anchor: NSRect(x: -1915, y: 400, width: 30, height: 25), visible: secondDisplay, size: self.size)
        #expect(left == NSPoint(x: -1912, y: 8), "a short screen keeps the bottom, with the composer, in view")
    }

    @Test func dotFollowsTheInboxWhileTheIconStaysATemplate() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        guard let button = item.button else { return }
        var inbox = MenuBarInbox()
        inbox.unreadCount = 2
        MenuBarIcon(inbox).apply(to: button)
        let color = button.attributedTitle.length > 0
            ? button.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor : nil
        #expect(color == MenuBarIcon.dotColor && button.image?.isTemplate == true)
        #expect(button.accessibilityLabel() == "Pincer, 2 unread")

        MenuBarIcon(MenuBarInbox()).apply(to: button)
        #expect(button.attributedTitle.length == 0 && button.accessibilityLabel() == "Pincer")
    }

    #if DEBUG
    /// The mini chat's header always has the agent's pet, so an empty chat's greeting leaves it out.
    @Test func greetingRepeatsNoPetInTheMiniChat() async {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        let gateway = GatewayStore(profile: .demo(), defaults: scratch.defaults, identity: UIFixtures.identity())
        let agent = AgentSummary(id: "kiko", name: "Kiko")

        var normalPet = false, miniPet = false
        func greeting(mini: Bool, onPet: @escaping @MainActor @Sendable () -> Void) -> some View {
            let chat = ChatStore(sessionKey: "agent:kiko:blank", agentId: agent.id, gateway: gateway, headless: true)
            return ChatGreeting(chat: chat, agent: agent, bottomInset: 0)
                .environment(\.miniChat, mini ? MiniChatContext(dismiss: {}, permissionPrompt: { _ in }) : nil)
                .environment(\.avatarActivityProbe, AvatarActivityProbe(seed: agent.id) { _ in onPet() })
                .frame(width: self.size.width, height: self.size.height)
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: self.size.width * 2, height: self.size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // Side by side: by the time the normal greeting's pet appears, the mini chat's would have too.
        window.contentView = NSHostingView(rootView: HStack(spacing: 0) {
            greeting(mini: true) { miniPet = true }
            greeting(mini: false) { normalPet = true }
        }.environment(gateway))
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()

        #expect(await eventually { normalPet })
        #expect(!miniPet)
    }
    #endif
}
#endif
