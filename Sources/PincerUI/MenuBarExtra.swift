#if os(macOS)
import AppKit
import PincerKit
import SwiftUI

/// The menu bar item's menu, shown by right-clicking the icon and from the mini chat's menu button.
/// Everything it lists comes from `MenuBarInbox`; rows only open things.
struct MenuBarContent: View {
    let app: AppModel
    var clock = MenuBarClock.shared
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AvatarSettings.animatedKey) private var petsOn = true

    var body: some View {
        let inbox = MenuBarInbox(app: self.app, now: self.clock.now)
        Button(QuickCaptureController.shared.menuTitle) { QuickCaptureController.shared.show() }
        Button(L("Open Pincer")) { self.showMainWindow() }
        Divider()
        self.section("Needs You", inbox.needsYou, overflow: inbox.needsYouOverflow)
        self.section("Running", inbox.running, overflow: inbox.runningOverflow)
        self.section("Unread", inbox.unread, overflow: inbox.unreadOverflow)
        if inbox.isCaughtUp {
            Button(L("You're all caught up")) {}
                .disabled(true)
        }
        Divider()
        Section(L("Gateways")) {
            if inbox.gateways.isEmpty {
                Button(L("No Gateways yet")) {}
                    .disabled(true)
            }
            ForEach(inbox.gateways) { status in
                Button {
                    self.open(Notifier.Target(gatewayId: status.id, sessionKey: ""))
                } label: {
                    Label(status.title, systemImage: status.symbol)
                }
            }
            // #134: finish setting up the selected gateway from here too.
            if let gateway = self.app.selectedGateway, !gateway.profile.isDemo, !gateway.setup.progress.completed {
                Button(L("Setup Assistant…")) {
                    gateway.setup.present()
                    self.showMainWindow()
                }
                .disabled(!gateway.state.isConnected)
            }
            Button("Add Gateway…") {
                self.app.firstRun.present()
                self.showMainWindow()
            }
        }
        Divider()
        Button(L("Settings…")) {
            QuickCaptureController.shared.showSettings()
        }
        .keyboardShortcut(",", modifiers: .command)
        Button(L("Quit Pincer")) { NSApp.terminate(nil) }
            .keyboardShortcut("q", modifiers: .command)
    }

    @ViewBuilder private func section(_ title: String, _ items: [MenuBarInbox.Item], overflow: Int) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { item in
                    Button { self.open(item.target) } label: { self.rowLabel(item) }
                }
                if overflow > 0 {
                    Button(L("\(overflow) more…")) { self.showMainWindow() }
                }
            }
        }
    }

    /// Text-only unless pets are on and the row's agent is known; a still pose, never animated.
    private func rowLabel(_ item: MenuBarInbox.Item) -> some View {
        let image = self.petImage(for: item)
        return MenuBarRowLabel(title: item.displayTitle(showingPet: image != nil), petImage: image)
    }

    private func petImage(for item: MenuBarInbox.Item) -> NSImage? {
        guard self.petsOn, let agentId = item.agentId,
              let gateway = self.app.gateways.first(where: { $0.id == item.target.gatewayId })
        else { return nil }
        let agent = gateway.agents.first { $0.id == agentId } ?? AgentSummary(id: agentId, name: agentId.capitalized)
        let style = AvatarSettings.style(for: agent, in: gateway)
        return Self.petImage(style: style, state: item.pose, colorScheme: self.colorScheme,
                             accent: TranscriptColors.tint.cgColor, side: MenuBarRowLabel.iconSide,
                             scale: NSScreen.main?.backingScaleFactor ?? 2)
    }

    /// Renders the menu's still pet. The color-scheme input is the presentation appearance; kept
    /// explicit so the bitmap result can be checked against both light and dark artwork.
    @MainActor
    static func petImage(style: AvatarStyle, state: AvatarState, colorScheme: ColorScheme,
                         accent: CGColor, side: CGFloat, scale: CGFloat) -> NSImage?
    {
        let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        var image: NSImage?
        appearance?.performAsCurrentDrawingAppearance {
            image = AvatarArt.still(style, state: state, dark: colorScheme == .dark, accent: accent, side: side, scale: scale)
                .map { NSImage(cgImage: $0, size: NSSize(width: side, height: side)) }
        }
        return image
    }

    /// Selects the chat first, so a window created by `showMainWindow` starts on it.
    private func open(_ target: Notifier.Target) {
        self.app.open(self.app.route(for: target), verifySession: false)
        self.showMainWindow()
    }

    private func showMainWindow() {
        QuickCaptureController.shared.showMainWindow()
    }
}

/// One menu row's icon and text. Kept separate so its real rendered column can be checked.
struct MenuBarRowLabel: View {
    static let iconSide: CGFloat = 16

    let title: String
    let petImage: NSImage?

    var body: some View {
        Label { Text(self.title) } icon: {
            if let image = self.petImage {
                Image(nsImage: image)
            } else {
                Color.clear
                    .frame(width: Self.iconSide, height: Self.iconSide)
                    .accessibilityHidden(true)
            }
        }
    }
}
#endif
