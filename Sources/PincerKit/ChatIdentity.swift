import Foundation

/// Who and what a chat header names: the agent first, the chat second.
package struct ChatIdentity: Equatable, Sendable {
    package let agentName: String
    /// The chat's own name, or nil when it adds nothing: it repeats the agent's name, or it's the
    /// stock name of the agent's main chat.
    package let chatName: String?
    /// Where the chat lives when that isn't this Gateway: its chat server, or "via Discord".
    package let place: String?
    package let model: String?

    package init(agentName: String, chatTitle: String, isMain: Bool, place: String? = nil, model: String? = nil) {
        self.agentName = agentName
        let title = chatTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let repeatsAgent = Self.matches(title, agentName.trimmingCharacters(in: .whitespacesAndNewlines))
        let isStockMain = isMain && Self.matches(title, "main")
        self.chatName = title.isEmpty || repeatsAgent || isStockMain ? nil : title
        self.place = place
        self.model = model
    }

    /// The line under the agent's name. `compact` leaves only what tells one chat from another.
    package func detail(compact: Bool = false) -> String {
        let parts = compact ? [self.chatName ?? self.place] : [self.chatName, self.place, self.model]
        return parts.compactMap(\.self).joined(separator: " · ")
    }

    private static func matches(_ lhs: String, _ rhs: String) -> Bool {
        lhs.compare(rhs, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}
