#if os(macOS)
import AppKit
import PincerKit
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
}
#endif
