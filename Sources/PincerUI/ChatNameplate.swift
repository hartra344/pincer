import PincerKit
import SwiftUI

extension ChatIdentity {
    @MainActor init(gateway: GatewayStore, key: String, row: SessionRow?) {
        let place = row?.server.map { gateway.displayName(for: $0) } ?? row?.originLabel.map { L("via \($0)") }
        self.init(agentName: gateway.chatAgent(key: key, row: row).name, chatTitle: chatTitle(gateway, key: key, row: row),
                  isMain: row?.isMain ?? SessionKey.isMain(key), place: place, model: row?.model)
    }
}

extension GatewayStore {
    /// The agent a chat is with, before the sessions list arrives too.
    func chatAgent(key: String, row: SessionRow?) -> AgentSummary {
        self.agent(row?.agentId ?? SessionKey.agentId(from: key) ?? "main")
    }
}

#if os(macOS)
import AppKit

extension EnvironmentValues {
    /// The room the window's toolbar leaves for the header's name. Set by `ChatChrome`.
    @Entry var nameplateRoom: NameplateRoom?
    /// Whether the chat below a header is scrolled up. One per window, and per split view side.
    @Entry var chatHeaderScroll: ChatHeaderScroll?
}

/// The Mac chat header: the agent's pet and name, then the chat's name. It draws into the title bar
/// strip, beside the toolbar's buttons, and shrinks to the strip while the reader is scrolled up.
///
/// The strip belongs to the toolbar: clicks there reach its buttons or move the window, so only
/// `controls`, a split view side's own buttons, are interactive and they sit below it.
struct ChatNameplate<Controls: View>: View {
    let gateway: GatewayStore
    let key: String
    let row: SessionRow?
    let placement: ChatNameplateLayout.Placement
    /// False for a split view's right side, so VoiceOver hears one side's news.
    var announces = true
    /// False for a split view's right side: the toolbar has no buttons over it.
    var besideToolbar = true
    var dimmed = false
    @ViewBuilder let controls: Controls
    @State private var controlsWidth: CGFloat = 0
    @Environment(\.nameplateRoom) private var room
    @Environment(\.chatHeaderScroll) private var scroll
    /// The title bar strip's height; 0 when there's none.
    @State private var strip = CGFloat(ChatNameplateLayout.fullStrip)
    @State private var width: CGFloat = 800

    private var chat: ChatStore { self.gateway.chat(for: self.key) }
    private var style: ChatNameplateLayout.Style {
        if self.chat.isBlank { return .greeting }
        let fits = self.placement == .window || ChatNameplateLayout.fitsPet(headerWidth: Double(self.width), controlsWidth: Double(self.controlsWidth))
        return self.scroll?.isUp == true || !fits ? .compact : .full
    }

    var body: some View {
        let style = self.style
        let layout = ChatNameplateLayout(placement: self.placement, style: style, strip: Double(self.strip))
        let drawn = CGFloat(layout.drawn) + self.strip
        Color.clear
            .frame(height: CGFloat(layout.reserved))
            .background(alignment: .top) {
                NameplateBackground(hasDivider: self.placement == .window)
                    .frame(height: drawn)
                    .offset(y: -self.strip)
                    // Nothing scrolls under an empty chat's header.
                    .opacity(style == .greeting ? 0 : 1)
            }
            .contentShape(Rectangle().size(width: self.width, height: CGFloat(layout.drawn)))
            .gesture(WindowDragGesture())
            .allowsWindowActivationEvents(true)
            .overlay(alignment: .topLeading) {
                self.identity(layout, style: style)
                    .frame(height: drawn, alignment: .top)
                    .offset(y: -self.strip)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomTrailing) {
                self.controls
                    .environment(\.chatHeaderIsTight, self.width < ChatNameplateLayout.roomyWidth)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { self.controlsWidth = $0 }
                    .padding(.trailing, ChatNameplateLayout.margin)
                    .frame(height: CGFloat(ChatNameplateLayout.controlsHeight))
            }
            .background { if self.besideToolbar, let room { NameplateHeaderReader(room: room) } }
            .animation(.snappy, value: style)
            // Another chat's header is shown as it is, not animated into.
            .transaction(value: self.key) {
                $0.animation = nil
                $0.disablesAnimations = true
            }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { self.strip = $0 }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                self.width = $0.width
                if self.besideToolbar { self.room?.setNeedsUpdate() }
            }
    }

    private func identity(_ layout: ChatNameplateLayout, style: ChatNameplateLayout.Style) -> some View {
        let names = ChatIdentity(gateway: self.gateway, key: self.key, row: self.row)
        let room = self.besideToolbar ? self.room?.range : nil
        let leading = ChatNameplateLayout.leading(room: room)
        let petWidth = style == .greeting ? 0 : layout.petSize + Double(Theme.Spacing.lg)
        let nameWidth = ChatNameplateLayout.nameWidth(headerWidth: Double(self.width), nameStart: leading + petWidth, room: room)
        let detail = names.detail(compact: style == .compact || self.placement == .side)
        return HStack(alignment: .top, spacing: Theme.Spacing.lg) {
            if style != .greeting {
                // The per-chat `.id` resets the pose state; the container outlives it.
                ZStack {
                    ChatHeaderAgent(chat: self.chat, agent: self.gateway.chatAgent(key: self.key, row: self.row),
                                    size: CGFloat(layout.petSize), announces: self.announces)
                        .id(self.key)
                }
                .padding(.top, CGFloat(layout.petTop))
                .transition(.scale(scale: 0.5, anchor: .bottom).combined(with: .opacity))
            }
            VStack(alignment: .leading, spacing: style != .full ? 1 : self.placement == .side ? 3 : 9) {
                ZStack(alignment: .leading) {
                    // A long name shrinks; its line doesn't, or the next would move up under the buttons.
                    Text(verbatim: " ").accessibilityHidden(true)
                    Text(names.agentName)
                        .foregroundStyle(self.dimmed ? .secondary : .primary)
                        .minimumScaleFactor(0.75)
                }
                .font(style == .full ? .title.bold() : .title3.bold())
                .frame(maxWidth: CGFloat(nameWidth), alignment: .leading)
                if !detail.isEmpty {
                    Text(detail)
                        .font(style == .full ? .body : .caption)
                        .foregroundStyle(.secondary)
                        // Full size, this line is just below the toolbar's buttons and has the header's width.
                        .frame(maxWidth: style == .full ? .infinity : CGFloat(nameWidth), alignment: .leading)
                }
            }
            .lineLimit(1)
            .padding(.top, style == .full ? 7 : 9)
            .frame(maxHeight: style == .full ? nil : max(self.strip, CGFloat(ChatNameplateLayout.fullStrip)),
                   alignment: detail.isEmpty ? .center : .top)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
        .padding(.leading, CGFloat(leading))
        .padding(.trailing, ChatNameplateLayout.margin)
    }
}

/// Enough of the chat's background over blurred messages to read the header against.
private struct NameplateBackground: View {
    let hasDivider: Bool
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let background = self.theme.color(.chatBackground)
        ZStack(alignment: .bottom) {
            if self.reduceTransparency {
                background
            } else {
                Rectangle().fill(.ultraThinMaterial)
                background.opacity(0.85)
            }
            if self.hasDivider { Divider() }
        }
    }
}

/// Whether a header's chat is scrolled up, reported by its `ChatView`.
@MainActor
@Observable
final class ChatHeaderScroll {
    fileprivate(set) var isUp = false
}

/// Reports a chat's scroll position to its header. Its own view, so `ChatView` doesn't observe it.
struct ChatHeaderScrollReport: View {
    let bottomState: TranscriptBottomState
    @Environment(\.chatHeaderScroll) private var scroll

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onChange(of: self.bottomState.isVisible, initial: true) { _, isUp in
                if let scroll, scroll.isUp != isUp { scroll.isUp = isUp }
            }
    }
}

// MARK: - The toolbar's room

/// Where the toolbar leaves room for the header's name, measured rather than guessed: two clear items
/// either side of the space its buttons don't use, compared with the header below them. It follows
/// the sidebar, the buttons and the window.
@MainActor
@Observable
final class NameplateRoom {
    enum Edge { case start, end }

    /// From the header's leading edge; nil while the items aren't in the toolbar.
    private(set) var range: ClosedRange<Double>?
    @ObservationIgnored fileprivate weak var header: NSView?
    @ObservationIgnored fileprivate weak var start: NSView?
    @ObservationIgnored fileprivate weak var end: NSView?
    @ObservationIgnored private var isScheduled = false

    /// Measures on the next main-queue turn: calls arrive from inside layout.
    func setNeedsUpdate() {
        guard !self.isScheduled else { return }
        self.isScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isScheduled = false
            self.update()
        }
    }

    private func update() {
        let range = self.measured()
        if range != self.range { self.range = range }
    }

    private func measured() -> ClosedRange<Double>? {
        guard let header = Self.screenFrame(self.header), let start = Self.screenFrame(self.start),
              start.maxX > header.minX, start.minX < header.maxX else { return nil }
        // A window too narrow for the end item still has the start one.
        let end = max(Self.screenFrame(self.end)?.minX ?? 0, start.maxX)
        let lower = max(0, start.minX - header.minX)
        return Double(lower)...Double(max(lower, end - header.minX))
    }

    /// On screen, since a full-screen window's toolbar is in a window of its own.
    private static func screenFrame(_ view: NSView?) -> CGRect? {
        guard let view, let window = view.window, view.bounds.width > 0 else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
}

/// The room the toolbar's buttons leave: a clear item where the pet and name start, a flexible space
/// that keeps the buttons on the right, where the title would have, and a clear item that ends it.
/// Always present and never per chat, so a chat switch leaves the toolbar alone (#262).
struct NameplateToolbarItems: ToolbarContent {
    let room: NameplateRoom

    var body: some ToolbarContent {
        if #available(macOS 26, *) {
            self.edge(.start).sharedBackgroundVisibility(.hidden)
            ToolbarSpacer(.flexible, placement: .primaryAction)
            self.edge(.end).sharedBackgroundVisibility(.hidden)
        } else {
            self.edge(.start)
            // AppKit's flexible space.
            ToolbarItem(placement: .primaryAction) { Spacer() }
            self.edge(.end)
        }
    }

    private func edge(_ edge: NameplateRoom.Edge) -> ToolbarItem<(), some View> {
        ToolbarItem(placement: edge == .start ? .navigation : .primaryAction) {
            NameplateItemReader(room: self.room, edge: edge)
                .frame(width: edge == .start ? ChatNameplateLayout.toolbarMinimum : 1, height: 1)
                .accessibilityHidden(true)
        }
    }
}

private struct NameplateHeaderReader: NSViewRepresentable {
    let room: NameplateRoom

    func makeNSView(context: Context) -> NSView { PassthroughView() }

    func updateNSView(_ view: NSView, context: Context) {
        self.room.header = view
        self.room.setNeedsUpdate()
    }
}

private struct NameplateItemReader: NSViewRepresentable {
    let room: NameplateRoom
    let edge: NameplateRoom.Edge

    func makeNSView(context: Context) -> FollowingView {
        let view = FollowingView()
        view.onMove = { [weak room = self.room] in room?.setNeedsUpdate() }
        return view
    }

    func updateNSView(_ view: FollowingView, context: Context) {
        switch self.edge {
        case .start: self.room.start = view
        case .end: self.room.end = view
        }
        self.room.setNeedsUpdate()
    }
}

private class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Reports when it moves or resizes in its window. The toolbar moves an item by moving the views
/// around it, so those are watched too.
private final class FollowingView: PassthroughView {
    var onMove: (() -> Void)?
    private var observers: [NSObjectProtocol] = []

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.stop()
        var view: NSView? = self
        while let current = view, self.window != nil {
            current.postsFrameChangedNotifications = true
            self.observers.append(NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: current, queue: nil) { [weak self] _ in
                    MainActor.assumeIsolated { self?.onMove?() }
                })
            view = current.superview
        }
        self.onMove?()
    }

    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        if window == nil { self.stop() }
    }

    private func stop() {
        self.observers.forEach(NotificationCenter.default.removeObserver)
        self.observers = []
    }
}
#endif
