#if os(iOS) && DEBUG
import Testing
import UIKit
@testable import PincerKit
@testable import PincerUI

/// The real iOS chat list in an offscreen window.
@MainActor
@Suite("Sidebar list on iOS", .serialized)
struct SidebarListUIKitTests {
    /// Nested groups used to keep the stock gray card (near-black in dark mode) between tinted chat rows.
    @Test(arguments: [ThemePreset.standard, .ocean, .grape, .midnight], [UIUserInterfaceStyle.light, .dark])
    func nestedGroupRowsMatchTheChatsAroundThem(preset: ThemePreset, style: UIUserInterfaceStyle) throws {
        let host = Host(style: style, theme: AppTheme(preset: preset))
        defer { host.close() }
        for collapsed in [false, true] {
            host.show(Self.model(groupCollapsed: collapsed))
            let title = try host.cell(Self.agentId), group = try host.cell(Self.groupId), chat = try host.cell(Self.chatId)
            for change in Self.states {
                #expect(host.fill(group, change.apply) == host.fill(chat, change.apply),
                        "\(change.name) group row, collapsed \(collapsed), matches a \(change.name) chat row")
            }
            #expect(host.fill(group) != host.fill(group) { $0.isHighlighted = true }, "a press still shows")
            #expect(host.fill(group) != host.fill(group) { $0.cellDropState = .targeted }, "a drop target still shows")
            #expect(host.fill(title) == host.stockTitleFill(), "the agent's title stays off the card")
        }
    }

    @Test func switchingThemesRecolorsNestedGroupsInPlace() throws {
        let host = Host(style: .dark, theme: AppTheme(preset: .ocean))
        defer { host.close() }
        host.show(Self.model())
        let group = try host.cell(Self.groupId), chat = try host.cell(Self.chatId)
        let ocean = host.fill(group)
        for preset in [ThemePreset.midnight, .standard] {
            host.theme = AppTheme(preset: preset)
            host.show(Self.model())
            #expect(host.fill(group) == host.fill(chat) && host.fill(group) != ocean)
        }
    }

    // MARK: Fixtures

    struct StateChange {
        let name: String
        let apply: (inout UICellConfigurationState) -> Void
    }

    static let states = [
        StateChange(name: "resting") { _ in },
        StateChange(name: "pressed") { $0.isHighlighted = true },
        StateChange(name: "selected") { $0.isSelected = true },
        StateChange(name: "swiped") { $0.isSwiped = true },
        StateChange(name: "drop target") { $0.cellDropState = .targeted },
    ]

    static let agentId = SidebarModel.headerId("agent:mochi")
    static let groupId = SidebarModel.headerId("agent:mochi/group:Trips")
    static let chatId = SidebarModel.entryId("agent:mochi:main")

    static func model(avatar: AvatarStyle? = nil, emoji: String? = nil, groupCollapsed: Bool = false) -> SidebarModel {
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
            subgroups: [.init(header: .init(id: self.groupId, section: trips, isCollapsed: groupCollapsed, newChatAgent: "mochi",
                                            agentName: "Mochi", chatCount: 2), entries: [])])])
    }

    @MainActor
    final class Host {
        let coordinator: SidebarList.Coordinator
        let view: UICollectionView
        let window: UIWindow
        var theme: AppTheme
        private let scratch = ScratchDefaults()

        init(style: UIUserInterfaceStyle, theme: AppTheme, width: CGFloat = 402, sizeClass: UIUserInterfaceSizeClass = .compact,
             textSize: UIContentSizeCategory = .large)
        {
            self.theme = theme
            let gateway = GatewayStore(profile: GatewayProfile(name: "List", url: "ws://127.0.0.1:1", authMode: .none),
                                       defaults: self.scratch.defaults, identity: UIFixtures.identity())
            self.coordinator = SidebarList.Coordinator(gateway: gateway, actions: Self.actions)
            self.window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 600))
            self.window.overrideUserInterfaceStyle = style
            self.window.traitOverrides.horizontalSizeClass = sizeClass
            self.window.traitOverrides.preferredContentSizeCategory = textSize
            self.view = self.coordinator.makeCollectionView()
            self.view.frame = self.window.bounds
            let controller = UIViewController()
            controller.view.addSubview(self.view)
            self.window.rootViewController = controller
            self.window.isHidden = false
        }

        func close() {
            self.coordinator.stop()
            self.window.isHidden = true
            self.scratch.remove()
        }

        func show(_ model: SidebarModel) {
            self.coordinator.update(model: model, selectedKey: nil, actions: Self.actions, theme: self.theme)
            self.window.layoutIfNeeded()
            self.view.layoutIfNeeded()
        }

        func cell(_ id: String) throws -> UICollectionViewListCell {
            let source = try #require(self.view.dataSource as? UICollectionViewDiffableDataSource<String, String>)
            let path = try #require(source.indexPath(for: id))
            return try #require(self.view.cellForItem(at: path) as? UICollectionViewListCell)
        }

        /// The color behind the cell in a given state.
        func fill(_ cell: UICollectionViewListCell, _ change: (inout UICellConfigurationState) -> Void = { _ in }) -> UIColor? {
            var state = cell.configurationState
            change(&state)
            let background = (cell as? SidebarCardListCell)?.background(for: state) ?? cell.defaultBackgroundConfiguration().updated(for: state)
            return background.resolvedBackgroundColor(for: cell.tintColor).resolvedColor(with: cell.traitCollection)
        }

        /// What UIKit gives a list title with no color of its own.
        func stockTitleFill() -> UIColor? {
            UIBackgroundConfiguration.listHeader().resolvedBackgroundColor(for: self.view.tintColor)
                .resolvedColor(with: self.view.traitCollection)
        }

        private static let actions = SidebarActions(
            select: { _ in }, newChat: { _ in }, newChatInGroup: { _, _ in }, rename: { _ in }, changeIcon: { _ in },
            changeGroupIcon: { _ in }, pickColor: { _ in }, prompt: { _ in }, confirm: { _ in }, toggleThreads: { _ in },
            setCollapsed: { _, _ in }, refresh: {}, openAutomations: {})
    }
}
#endif
