#if os(macOS)
import AppKit
import PincerKit
import SwiftUI

/// The optional menu bar item: an icon with a dot while something is unread or needs the user. A
/// click opens the mini chat; a right-click opens `MenuBarContent` as a menu. Turned on in
/// Settings → General; ⌘-dragging it out of the menu bar turns the setting off.
///
/// AppKit rather than `MenuBarExtra`, which can't tell the two clicks apart.
@MainActor
final class MenuBarController: NSObject, NSWindowDelegate {
    static let shared = MenuBarController()

    let settings: MenuBarSettings
    private let center: NotificationCenter
    private let makeStatusItem: () -> NSStatusItem
    private var defaultsObserver: (any NSObjectProtocol)?
    private var app: AppModel?
    private var launched = false
    private(set) var statusItem: NSStatusItem?
    private var isInserting = false
    private var visibility: NSKeyValueObservation?
    /// What the button shows now, so an unchanged inbox writes nothing.
    private var shown: MenuBarIcon?

    private(set) var model: MiniChatModel?
    private(set) var panel: MiniChatPanel?
    private var keyMonitor: Any?
    private var mouseUpMonitor: Any?
    private var awaitingMouseUp = false
    /// Until when system permission prompts, which belong to another process, keep the panel open.
    private var permissionPromptUntil: TimeInterval = 0
    /// When losing focus closed the panel, so the click that caused it doesn't reopen it.
    private var closedByFocus: TimeInterval = 0

    init(settings: MenuBarSettings = MenuBarSettings(),
         center: NotificationCenter = .default,
         makeStatusItem: @escaping () -> NSStatusItem = {
             NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
         }) {
        self.settings = settings
        self.center = center
        self.makeStatusItem = makeStatusItem
        super.init()
    }

    isolated deinit {
        if let defaultsObserver { self.center.removeObserver(defaultsObserver) }
    }

    func install(app: AppModel) {
        guard self.app == nil else { return }
        self.app = app
        self.model = MiniChatModel(app: app)
    }

    /// Called once the app has finished launching.
    func launch() {
        guard !self.launched, self.app != nil else { return }
        self.launched = true
        // Not `queue: .main`: that makes every defaults write on another thread wait for main.
        self.defaultsObserver = self.center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
            let changed: @Sendable () -> Void = { MainActor.assumeIsolated { self?.applySetting() } }
            if Thread.isMainThread { changed() } else { DispatchQueue.main.async(execute: changed) }
        }
        self.applySetting()
    }

    // MARK: Status item

    /// Runs on every defaults change, so it does nothing unless this setting changed.
    ///
    /// Creating the item can change defaults before there is an item to store: AppKit restores the
    /// visibility saved for its default name, which `MenuBarExtra` in earlier versions left hidden.
    /// Handling that change would create another item, and so on until the stack overflows.
    private func applySetting() {
        guard !self.isInserting else { return }
        let enabled = self.settings.isEnabled
        guard enabled != (self.statusItem != nil) else { return }
        guard enabled else { return self.remove() }
        self.isInserting = true
        self.insert()
        self.isInserting = false
        // Turned off meanwhile.
        if !self.settings.isEnabled { self.remove() }
    }

    private func insert() {
        let item = self.makeStatusItem()
        self.statusItem = item
        item.autosaveName = "pincer.menuBar"
        item.behavior = .removalAllowed
        // Dragging it out is remembered; turning the setting back on brings it back.
        if !item.isVisible { item.isVisible = true }
        if let button = item.button {
            button.target = self
            button.action = #selector(self.clicked)
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.imagePosition = .imageLeading
            button.setAccessibilityCustomActions([
                NSAccessibilityCustomAction(name: L("Show Menu")) { [weak self] in
                    DispatchQueue.main.async { self?.showMenu() }
                    return true
                },
            ])
        }
        self.visibility = item.observe(\.isVisible, options: [.new]) { _, change in
            guard change.newValue == false else { return }
            DispatchQueue.main.async {
                let controller = MenuBarController.shared
                guard controller.statusItem?.isVisible == false else { return }
                controller.settings.setEnabled(false)
            }
        }
        self.shown = nil
        self.refresh()
    }

    private func remove() {
        self.close()
        self.visibility = nil
        guard let item = self.statusItem else { return }
        self.statusItem = nil
        NSStatusBar.system.removeStatusItem(item)
    }

    /// Reads the inbox, and again after anything it read changes. Building it writes nothing (#119).
    private func refresh() {
        guard let app, let button = self.statusItem?.button else { return }
        let icon = withObservationTracking {
            MenuBarIcon(MenuBarInbox(app: app, now: MenuBarClock.shared.now))
        } onChange: {
            DispatchQueue.main.async { MenuBarController.shared.refresh() }
        }
        guard icon != self.shown else { return }
        self.shown = icon
        icon.apply(to: button)
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true {
            self.showMenu()
        } else {
            self.toggle()
        }
    }

    func showMenu() {
        guard let statusItem, let menu = self.makeMenu() else { return }
        self.close()
        // With a menu set, a click opens it under the icon; without one, clicks reach `clicked`.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    func makeMenu() -> NSMenu? {
        self.app.map { NSHostingMenu(rootView: MenuBarContent(app: $0)) }
    }

    // MARK: Mini chat

    func toggle() {
        if self.panel?.isVisible == true {
            self.close()
        } else if ProcessInfo.processInfo.systemUptime - self.closedByFocus > 0.3 {
            self.open()
        }
    }

    /// Opens on the most recent chat.
    func open() {
        guard let model, let app else { return }
        let panel = self.panel ?? self.makePanel(model: model, app: app)
        model.open()
        panel.contentView?.layoutSubtreeIfNeeded()
        self.position(panel)
        panel.makeKeyAndOrderFront(nil)
        self.statusItem?.button?.highlight(true)
        self.installMonitors()
        self.focusComposer()
        // Pincer may have been in the background long enough to lose its connections.
        app.gateways.forEach { $0.reconnectIfNeeded() }
    }

    func close() {
        self.removeMonitors()
        self.statusItem?.button?.highlight(false)
        self.panel?.orderOut(nil)
        self.model?.close()
    }

    func focusComposer() {
        DispatchQueue.main.async {
            guard let panel = self.panel, panel.isVisible, let composer = panel.composer else { return }
            panel.makeFirstResponder(composer)
        }
    }

    func show(_ target: Notifier.Target) {
        self.model?.show(target)
        self.focusComposer()
    }

    /// Opens the mini chat's chat in Pincer's main window.
    func openInPincer() {
        guard let app else { return }
        if let target = self.model?.target { app.open(app.route(for: target), verifySession: false) }
        self.close()
        QuickCaptureController.shared.showMainWindow()
    }

    private func makePanel(model: MiniChatModel, app: AppModel) -> MiniChatPanel {
        let panel = MiniChatPanel()
        panel.delegate = self
        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: MiniChatView.size))
        background.material = .popover
        background.blendingMode = .behindWindow
        // Pincer usually isn't the active app, which would otherwise make it opaque.
        background.state = .active
        background.maskImage = Self.mask(radius: MiniChatView.corner)
        let hosting = NSHostingView(rootView: MiniChatView(model: model).environment(app).themed())
        hosting.sizingOptions = []
        hosting.frame = background.bounds
        hosting.autoresizingMask = [.width, .height]
        background.addSubview(hosting)
        panel.contentView = background
        panel.setContentSize(MiniChatView.size)
        self.panel = panel
        return panel
    }

    /// Rounds the material, and with it the window's shadow.
    private static func mask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    private var buttonFrame: NSRect? {
        guard let button = self.statusItem?.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let anchor = self.buttonFrame ?? NSRect(origin: mouse, size: .zero)
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
        guard let screen else { return }
        panel.setFrameOrigin(MiniChatPanel.origin(anchor: anchor, visible: screen.visibleFrame, size: panel.frame.size))
    }

    // MARK: Dismissal

    /// A sheet, file picker or Quick Look opened from the mini chat has the focus.
    private var isPresenting: Bool {
        guard let panel else { return false }
        if ProcessInfo.processInfo.systemUptime < self.permissionPromptUntil { return true }
        if panel.attachedSheet != nil || NSApp.modalWindow != nil { return true }
        guard let key = NSApp.keyWindow, key !== panel else { return false }
        return key is NSSavePanel || key.parent === panel || key.sheetParent === panel || key.className.hasPrefix("QLPreview")
    }

    nonisolated func windowDidResignKey(_ notification: Notification) {
        MainActor.assumeIsolated {
            // Dragging a file in from Finder also takes the focus, so while a button is down wait for
            // the release to decide. Either way, first let the next window become key.
            DispatchQueue.main.async {
                // One of Pincer's own windows took it: its tracking can swallow the release.
                let tookFocus = NSApp.keyWindow.map { $0 !== self.panel } ?? false
                if NSEvent.pressedMouseButtons != 0, !tookFocus {
                    self.awaitingMouseUp = true
                } else {
                    self.closeIfUnfocused()
                }
            }
        }
    }

    private func closeIfUnfocused() {
        guard let panel, panel.isVisible, !panel.isKeyWindow, !self.isPresenting else { return }
        self.closedByFocus = ProcessInfo.processInfo.systemUptime
        self.close()
    }

    /// Dictation started or stopped waiting for the microphone and speech permission prompts.
    func permissionPrompt(_ shown: Bool) {
        guard let panel, panel.isVisible else { return }
        // The click that answers the prompt can arrive after its answer.
        self.permissionPromptUntil = shown ? .infinity : ProcessInfo.processInfo.systemUptime + 0.5
        if !shown, !panel.isKeyWindow {
            panel.makeKeyAndOrderFront(nil)
            self.focusComposer()
        }
    }

    /// A click in another app ended, or one that took the focus from the panel.
    private func mouseReleased() {
        self.awaitingMouseUp = false
        guard let panel, panel.isVisible, !self.isPresenting else { return }
        let mouse = NSEvent.mouseLocation
        if NSMouseInRect(mouse, panel.frame, false) {
            // E.g. a file dropped in.
            if !panel.isKeyWindow {
                panel.makeKeyAndOrderFront(nil)
                self.focusComposer()
            }
        } else if self.buttonFrame.map({ !NSMouseInRect(mouse, $0, false) }) ?? true {
            self.close()
        }
    }

    private func installMonitors() {
        if self.keyMonitor == nil {
            self.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseUp, .rightMouseUp]) { event in
                let controller = MenuBarController.shared
                if event.type != .keyDown {
                    if controller.awaitingMouseUp { DispatchQueue.main.async { controller.mouseReleased() } }
                    return event
                }
                guard let panel = controller.panel, event.window === panel, controller.handle(event) else { return event }
                return nil
            }
        }
        if self.mouseUpMonitor == nil {
            self.mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp]) { _ in
                // After the event is handled, so a drop has landed.
                DispatchQueue.main.async { MenuBarController.shared.mouseReleased() }
            }
        }
    }

    private func removeMonitors() {
        for monitor in [self.keyMonitor, self.mouseUpMonitor].compactMap({ $0 }) { NSEvent.removeMonitor(monitor) }
        self.keyMonitor = nil
        self.mouseUpMonitor = nil
        self.awaitingMouseUp = false
        self.permissionPromptUntil = 0
    }

    // MARK: Keyboard

    /// ⌘-keys that mean something here: text editing, formatting (B, I, K, E), Stop (.), Return,
    /// Settings and Quit. Others would act on the main window behind the user's back.
    private static let passThroughCommandKeys: Set<UInt16> = [0, 8, 9, 7, 6, 11, 34, 40, 14, 47, 36, 76, 12, 43, 123, 124, 125, 126, 51]

    private func handle(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers.contains(.command) else { return false }
        switch (event.keyCode, modifiers) {
        case (31, [.command]): self.openInPincer()
        case (13, [.command]): self.close()
        default: return !Self.passThroughCommandKeys.contains(event.keyCode)
        }
        return true
    }
}

/// How the menu bar item looks for an inbox.
struct MenuBarIcon: Equatable {
    var symbol: String
    var showsDot: Bool
    var accessibilityLabel: String

    private static let hasAlertSymbol = NSImage(systemSymbolName: MenuBarInbox.alertSymbol, accessibilityDescription: nil) != nil
    static let dotColor = NSColor.systemTeal

    init(_ inbox: MenuBarInbox) {
        self.symbol = inbox.needsYouCount > 0 && Self.hasAlertSymbol ? MenuBarInbox.alertSymbol : MenuBarInbox.symbol
        self.showsDot = inbox.showsDot
        self.accessibilityLabel = inbox.accessibilityLabel
    }

    /// The icon stays a template, so it follows the menu bar. The dot is the button's title, which
    /// keeps its color where a template image can't.
    @MainActor
    func apply(to button: NSStatusBarButton) {
        let image = NSImage(systemSymbolName: self.symbol, accessibilityDescription: nil)
        image?.isTemplate = true
        button.image = image
        button.attributedTitle = self.title
        button.imagePosition = self.showsDot ? .imageLeading : .imageOnly
        button.toolTip = self.accessibilityLabel
        button.setAccessibilityLabel(self.accessibilityLabel)
    }

    var title: NSAttributedString {
        guard self.showsDot else { return NSAttributedString() }
        return NSAttributedString(string: "●", attributes: [
            .foregroundColor: Self.dotColor, .font: NSFont.systemFont(ofSize: 9), .baselineOffset: 1.5,
        ])
    }
}

/// The mini chat's panel. It doesn't activate Pincer, so the app the user is in stays in front.
final class MiniChatPanel: QuickCapturePanel {
    override init() {
        super.init()
        self.isMovableByWindowBackground = false
        self.level = .statusBar
        self.animationBehavior = .none
        self.title = L("Mini Chat")
    }

    /// Escape, when nothing in the chat used it.
    override func cancelOperation(_ sender: Any?) {
        MenuBarController.shared.close()
    }

    /// Centered under the icon, kept inside the screen.
    static func origin(anchor: NSRect, visible: NSRect, size: NSSize, gap: CGFloat = 6, margin: CGFloat = 8) -> NSPoint {
        let x = min(max(anchor.midX - size.width / 2, visible.minX + margin), visible.maxX - size.width - margin)
        let top = min(anchor.minY, visible.maxY) - gap
        return NSPoint(x: x.rounded(), y: max(top - size.height, visible.minY + margin).rounded())
    }
}
#endif
