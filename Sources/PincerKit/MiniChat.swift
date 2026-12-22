import Foundation

/// Which chat the menu bar's mini chat shows, and the chats its switcher offers.
public enum MiniChat {
    public struct Entry: Identifiable, Hashable, Sendable {
        public let target: Notifier.Target
        public let title: String
        public let agentName: String
        /// Set when more than one Gateway is saved.
        public let gatewayName: String?
        public let isUnread: Bool
        public let needsYou: Bool

        public var id: Notifier.Target { self.target }
        /// Gets the same dot as the menu bar icon.
        public var wantsAttention: Bool { self.isUnread || self.needsYou }
        /// "Trip planning · Claw — Home".
        public var label: String {
            let name = "\(self.title) · \(self.agentName)"
            return self.gatewayName.map { "\(name) — \($0)" } ?? name
        }
    }

    public static let limit = 12

    /// The `limit` most recent chats, most recent first, plus any older one that wants attention.
    /// Chats on a connected Gateway come before ones that can only be read, so the first entry is the
    /// chat to open. Helper runs, automations, slash commands, companion chats and archived chats are
    /// left out, as in Quick Capture.
    public static func entries(_ inputs: [MenuBarInbox.GatewayInput], now: Date, limit: Int = MiniChat.limit) -> [Entry] {
        struct Candidate {
            let index: Int
            let isConnected: Bool
            let activityMs: Double
            let row: SessionRow
        }
        let candidates = inputs.enumerated().flatMap { index, input in
            input.sessions.filter(QuickCapture.isEligible).map {
                Candidate(index: index, isConnected: input.state.isConnected, activityMs: $0.activityMs, row: $0)
            }
        }
        let recent = candidates.sorted { lhs, rhs in
            if lhs.isConnected != rhs.isConnected { return lhs.isConnected }
            if lhs.activityMs != rhs.activityMs { return lhs.activityMs > rhs.activityMs }
            if lhs.index != rhs.index { return lhs.index < rhs.index }
            return lhs.row.key < rhs.row.key
        }
        let waiting = inputs.map { input in
            guard input.state.isConnected else { return Set<String>() }
            return Set(input.approvals.filter { !$0.isExpired(at: now) }.compactMap(\.sessionKey)
                + input.questions.filter { $0.isAnswerable(at: now) }.compactMap(\.sessionKey))
        }
        return recent.enumerated().compactMap { position, candidate in
            let input = inputs[candidate.index]
            let row = candidate.row
            let isUnread = candidate.isConnected && row.isUnread
            let needsYou = waiting[candidate.index].contains(row.key)
            guard position < limit || isUnread || needsYou else { return nil }
            return Entry(target: Notifier.Target(gatewayId: input.id, sessionKey: row.key), title: row.title,
                         agentName: input.agent(row.agentId).name, gatewayName: inputs.count > 1 ? input.name : nil,
                         isUnread: isUnread, needsYou: needsYou)
        }
    }

    @MainActor
    public static func entries(app: AppModel, now: Date) -> [Entry] {
        self.entries(MenuBarInbox.inputs(app: app, now: now), now: now)
    }
}

extension AppModel {
    private static let miniChatWindowID = UUID()
    private static let miniChatViewer = "mini-chat"

    /// Records the chat the mini chat shows, or nil when it closes. While it's shown, new messages in
    /// it are marked read and aren't notified, even though Pincer isn't the active app.
    public func setMiniChat(_ ref: ChatWindowRef?) {
        guard self.miniChat != ref else { return }
        if let previous = self.miniChat {
            self.gateways.first { $0.id == previous.gatewayId }?.setVisibleChat(nil, viewer: Self.miniChatViewer)
            self.chatWindowClosed(previous, windowID: Self.miniChatWindowID)
        }
        self.miniChat = ref
        self.notifier.panelTarget = ref?.target
        guard let ref else { return }
        self.chatWindowOpened(ref, windowID: Self.miniChatWindowID)
        self.gateways.first { $0.id == ref.gatewayId }?.setVisibleChat(ref.sessionKey, viewer: Self.miniChatViewer)
        self.notifier.clear(target: ref.target)
    }
}
