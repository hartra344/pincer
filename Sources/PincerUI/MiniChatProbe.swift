#if os(macOS)
import AppKit
import PincerKit
import SwiftUI

/// `PincerMacDev --mini-chat-probe`: turns the menu bar item on in the demo, clicks it to open and
/// close the mini chat, and times each open from the click to the chat's rows on screen. Also checks
/// that the status item appears, the panel sits under it, and the setting removes it. Run it with
/// `PINCER_DEV_NAMESPACE` and `PINCER_KEYCHAIN=memory` so it leaves your own gateways alone.
@MainActor public enum MiniChatProbe {
    public static func run(rounds: Int = 8) async -> Int32 {
        let env = ProcessInfo.processInfo.environment
        let budget = (env["PINCER_MINI_CHAT_BUDGET_MS"].flatMap(Double.init) ?? 150) / 1000
        let app = AppModel.shared
        let controller = MenuBarController.shared
        app.openDemo()
        controller.settings.setEnabled(true)
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print("Mini chat probe: \(ok ? "✓" : "✗ FAIL") \(what)")
            if !ok { failures += 1 }
        }

        for _ in 0..<150 {
            if (app.gateways.first { $0.profile.isDemo }?.sessions.count ?? 0) >= 3, controller.statusItem != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .seconds(2))
        guard let button = controller.statusItem?.button else {
            print("Mini chat probe: ✗ FAIL no status item")
            return 2
        }
        check(button.image?.isTemplate == true, "the icon is a template, so it follows the menu bar")
        check(button.attributedTitle.string == "●", "the demo's unread chats and approvals show the dot")
        print("Mini chat probe: label \"\(button.accessibilityLabel() ?? "")\"")

        var times: [Double] = []
        var stall = 0.0
        for round in 0...rounds {
            let expected = MiniChat.entries(app: app, now: Date()).first?.target
            let start = ProcessInfo.processInfo.systemUptime
            // What a click sends; `performClick` would add its own 0.1 s of highlighting.
            button.sendAction(button.action, to: button.target)
            let ordered = ProcessInfo.processInfo.systemUptime
            var last = ordered, hang = ordered - start
            var shown = false
            while ProcessInfo.processInfo.systemUptime - start < 10 {
                if let panel = controller.panel, panel.isVisible, let key = controller.model?.target?.sessionKey,
                   ChatSwitchProbe.isShown(key, in: panel) { shown = true; break }
                try? await Task.sleep(for: .milliseconds(2))
                let now = ProcessInfo.processInfo.systemUptime
                hang = max(hang, now - last)
                last = now
            }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            print(String(format: "Mini chat probe: open %d: %.0f ms (click handler %.0f ms, longest stall %.0f ms)",
                         round, elapsed * 1000, (ordered - start) * 1000, hang * 1000))
            if round == 0 {
                check(shown, "a click opens the chat")
                check(controller.model?.target == expected, "it opens the most recent chat")
                if let panel = controller.panel, let frame = button.window?.frame {
                    check(panel.frame.maxY <= frame.minY, "the panel is below the icon (\(panel.frame), icon \(frame))")
                    check(!NSApp.isActive || panel.isKeyWindow, "the panel takes the keyboard")
                }
            } else {
                times.append(elapsed)
                stall = max(stall, hang)
            }
            try? await Task.sleep(for: .milliseconds(500))
            if controller.panel?.isVisible == true { button.performClick(nil) }
            if round == 0 {
                check(controller.panel?.isVisible == false && controller.model?.target == nil, "a second click closes it")
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        let sorted = times.sorted()
        let median = sorted[sorted.count / 2]
        check(median <= budget, String(format: "opens in %.0f ms (median of %d, max %.0f ms, longest stall %.0f ms, budget %.0f ms)",
                                       median * 1000, times.count, (sorted.last ?? 0) * 1000, stall * 1000, budget * 1000))

        self.snapshot(button)
        await self.interact(app: app, controller: controller, button: button, check: check)

        controller.settings.setEnabled(false)
        try? await Task.sleep(for: .milliseconds(500))
        check(controller.statusItem == nil, "turning the setting off removes the item")
        return failures == 0 ? 0 : 1
    }

    /// Switches chats, sends a message, presses the keys that close the panel, and builds the menu.
    private static func interact(app: AppModel, controller: MenuBarController, button: NSStatusBarButton,
                                 check: (Bool, String) -> Void) async
    {
        let menu = controller.makeMenu()
        menu?.update()
        let titles: [String] = menu?.items.map(\.title) ?? []
        check([L("Quick Capture…"), L("Open Pincer"), L("Settings…"), L("Quit Pincer")].allSatisfy { item in titles.contains { $0.hasPrefix(item) } },
              "the right-click menu has everything (\(titles.filter { !$0.isEmpty }))")

        button.performClick(nil)
        guard let panel = controller.panel, let gateway = app.gateways.first(where: { $0.profile.isDemo }),
              let first = controller.model?.target,
              let other = MiniChat.entries(app: app, now: Date()).first(where: { $0.target != first && !$0.needsYou })?.target
        else { return check(false, "the demo has a chat to switch to") }
        controller.show(other)
        check(await self.wait { ChatSwitchProbe.isShown(other.sessionKey, in: panel) }, "switching shows the other chat")
        check(app.notifier.panelTarget == other && panel.isVisible, "the switched chat counts as being read")
        check(await self.wait { gateway.sessions[other.sessionKey]?.isUnread == false }, "showing a chat marks it read")

        let text = "Hello from the menu bar"
        if await self.wait({ panel.composer != nil }), let composer = panel.composer {
            panel.makeFirstResponder(composer)
            composer.insertText(text, replacementRange: composer.selectedRange())
            try? await Task.sleep(for: .milliseconds(200))
            self.press("\r", keyCode: 36, in: panel)
            let chat = gateway.chat(for: other.sessionKey)
            let sent = await self.wait { composer.string.isEmpty && chat.items.contains { (item: ChatItem) in item.role == .user && item.plainText.contains(text) } }
            check(sent,
                  "Return sends the message")
        } else {
            check(false, "the mini chat has a composer")
        }

        let second = app.add(GatewayProfile(name: "Mini chat probe", url: "ws://127.0.0.1:1", authMode: .none), secret: nil)
        second.selectedKey = "agent:main:elsewhere"
        let away = Notifier.Target(gatewayId: second.id, sessionKey: "agent:main:main")
        panel.makeKey()
        controller.show(away)
        try? await Task.sleep(for: .milliseconds(300))
        check(panel.isVisible && controller.model?.target == away, "switching to another Gateway's chat stays in the mini chat")
        app.remove(second.id)
        check(await self.wait { controller.model?.target?.gatewayId == gateway.id }, "removing that Gateway returns to the most recent chat")

        self.press("\u{1b}", keyCode: 53, in: panel)
        check(await self.wait { !panel.isVisible }, "Escape closes it")
        button.performClick(nil)
        try? await Task.sleep(for: .milliseconds(200))
        self.press("w", keyCode: 13, modifiers: .command, in: panel)
        check(await self.wait { !panel.isVisible }, "⌘W closes it")
        check(app.notifier.panelTarget == nil, "a closed mini chat is no longer being read")
    }

    private static func press(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [], in panel: NSPanel) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                           context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                           isARepeat: false, keyCode: keyCode) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    private static func wait(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<300 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    /// With `PINCER_MINI_CHAT_SNAPSHOTS=<folder>`, saves the icon as it looks on a light and a dark menu
    /// bar. The panel's glass and layers only exist on screen, so it isn't captured.
    private static func snapshot(_ button: NSStatusBarButton) {
        guard let folder = ProcessInfo.processInfo.environment["PINCER_MINI_CHAT_SNAPSHOTS"] else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { button.appearance = nil }
        for (name, appearance, bar) in [("light", NSAppearance.Name.aqua, NSColor(white: 0.93, alpha: 1)),
                                        ("dark", .darkAqua, NSColor(white: 0.13, alpha: 1))] {
            button.appearance = NSAppearance(named: appearance)
            guard let icon = button.bitmapImageRepForCachingDisplay(in: button.bounds) else { continue }
            button.cacheDisplay(in: button.bounds, to: icon)
            let image = NSImage(size: button.bounds.size, flipped: false) { rect in
                bar.setFill()
                rect.fill()
                return icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: 4)]) else { continue }
            try? NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("icon-\(name).png"))
        }
    }
}
#endif
