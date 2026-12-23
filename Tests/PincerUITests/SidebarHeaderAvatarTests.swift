#if os(macOS)
import AppKit
import Testing
@testable import PincerKit
@testable import PincerUI

/// The real Mac chat list in an offscreen window, for the companion beside an agent's name.
@MainActor
@Suite("Sidebar header companions on the Mac", .serialized)
struct SidebarHeaderAvatarTests {
    @Test func companionLinesUpWithTheChatsBelowIt() throws {
        let host = Host()
        defer { host.close() }
        host.show(Self.model(avatar: AvatarStyle(creature: .cat)))
        let header = try host.view(Self.agentId, as: SidebarHeaderCell.self)
        let chat = try host.view(Self.chatId, as: SidebarChatCell.self)
        let companion = try #require(Self.companion(in: header))
        let icon = try #require(chat.imageView), chatTitle = try #require(chat.textField), name = try #require(header.textField)

        let art = Self.frame(companion), row = header.convert(header.bounds, to: nil)
        #expect(art.width > Self.frame(icon).width * 1.4 && companion.image?.size == art.size, "clearly larger than a row icon")
        #expect(row.contains(art), "the companion isn't clipped by its row")
        #expect(abs(art.midX - Self.frame(icon).midX) <= 1, "centered on the icon column: \(art) \(Self.frame(icon))")
        #expect(abs(Self.frame(name).minX - Self.frame(chatTitle).minX) <= 1, "the name starts where chat titles do: \(Self.frame(name)) \(Self.frame(chatTitle))")
        for view in [companion, name] + Self.buttons(in: header) as [NSView] {
            #expect(abs(Self.frame(view).midY - row.midY) <= 1, "\(type(of: view)) is centered in the row")
        }
    }

    @Test func onlyHeadersWithACompanionAreTaller() throws {
        let host = Host()
        defer { host.close() }
        host.show(Self.model(emoji: "🍡"))
        let plain = try host.height(Self.agentId), group = try host.height(Self.groupId)
        #expect(plain == group)
        host.show(Self.model(avatar: AvatarStyle(creature: .cat), emoji: "🍡"))
        #expect(try host.height(Self.agentId) > plain, "turning companions on makes room in place")
        #expect(try host.height(Self.groupId) == group)
        host.show(Self.model(emoji: "🍡"))
        #expect(try host.height(Self.agentId) == plain, "turning them off gives the room back")
        #expect(Self.companion(in: try host.view(Self.agentId, as: SidebarHeaderCell.self)) == nil)
    }

    // MARK: Fixtures

    static let agentId = SidebarModel.headerId("agent:mochi")
    static let groupId = SidebarModel.headerId("agent:mochi/group:Trips")
    static let chatId = SidebarModel.entryId("agent:mochi:main")

    static func model(avatar: AvatarStyle? = nil, emoji: String? = nil) -> SidebarModel {
        let row = SessionRow(.object(["key": .string("agent:mochi:main"), "agentId": .string("mochi")]))!
        let entry = SidebarModel.Entry(id: self.chatId, row: row, icon: nil, color: nil, isThread: false, subagentCount: 0,
                                       runningSubagents: 0, hiddenUnreadThreads: 0, threadsExpanded: false,
                                       showSubagentRuns: false, preview: nil, working: nil, avatar: nil, avatarStyle: nil)
        let agent = SidebarSection(id: "agent:mochi", title: "Mochi", emoji: emoji, channels: [], kind: .agent("mochi"))
        let trips = SidebarSection(id: "agent:mochi/group:Trips", title: "Trips", emoji: nil, channels: [],
                                   kind: .agentGroup(agent: "mochi", group: "Trips"))
        return SidebarModel(groups: [.init(
            header: .init(id: self.agentId, section: agent, isCollapsed: false, newChatAgent: "mochi", avatar: avatar),
            entries: [entry],
            subgroups: [.init(header: .init(id: self.groupId, section: trips, isCollapsed: false, newChatAgent: "mochi",
                                            agentName: "Mochi", chatCount: 2), entries: [])])])
    }

    static func frame(_ view: NSView) -> NSRect { view.convert(view.bounds, to: nil) }

    static func descendants(of view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap { self.descendants(of: $0) } }

    static func buttons(in header: NSView) -> [NSButton] { self.descendants(of: header).compactMap { $0 as? NSButton } }

    static func companion(in header: NSView) -> NSImageView? {
        self.descendants(of: header).compactMap { $0 as? NSImageView }
            .first { !$0.isHiddenOrHasHiddenAncestor && $0.image != nil && $0.image?.isTemplate == false }
    }

    @MainActor
    final class Host {
        let coordinator: SidebarList.Coordinator
        let outline: NSOutlineView
        let window: NSWindow
        private let scratch = ScratchDefaults()
        private var ids: [String] = []

        init() {
            let gateway = GatewayStore(profile: GatewayProfile(name: "List", url: "ws://127.0.0.1:1", authMode: .none),
                                       defaults: self.scratch.defaults, identity: UIFixtures.identity())
            self.coordinator = SidebarList.Coordinator(gateway: gateway, actions: Self.actions)
            let scroll = self.coordinator.makeScrollView()
            self.outline = scroll.documentView as! NSOutlineView
            self.window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 400), styleMask: [.titled],
                                   backing: .buffered, defer: false)
            self.window.isReleasedWhenClosed = false
            scroll.frame = NSRect(x: 0, y: 0, width: 300, height: 400)
            self.window.contentView?.addSubview(scroll)
            self.window.orderBack(nil)
        }

        func close() {
            self.coordinator.stop()
            self.window.close()
            self.scratch.remove()
        }

        func show(_ model: SidebarModel) {
            self.coordinator.update(model: model, selectedKey: nil, actions: Self.actions, theme: AppTheme())
            self.window.contentView?.layoutSubtreeIfNeeded()
            self.ids = model.groups.flatMap { [$0.header.id] + $0.childIds }
        }

        func row(_ id: String) throws -> Int {
            try #require(self.ids.firstIndex(of: id))
        }

        func height(_ id: String) throws -> CGFloat { self.outline.rect(ofRow: try self.row(id)).height }

        func view<Cell: NSView>(_ id: String, as type: Cell.Type) throws -> Cell {
            try #require(self.outline.view(atColumn: 0, row: try self.row(id), makeIfNecessary: true) as? Cell)
        }

        private static let actions = SidebarActions(
            select: { _ in }, newChat: { _ in }, newChatInGroup: { _, _ in }, rename: { _ in }, changeIcon: { _ in },
            changeGroupIcon: { _ in }, pickColor: { _ in }, prompt: { _ in }, confirm: { _ in }, toggleThreads: { _ in },
            setCollapsed: { _, _ in }, refresh: {}, openAutomations: {})
    }
}
#endif
