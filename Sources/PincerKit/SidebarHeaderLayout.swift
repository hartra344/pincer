/// Layout rules the native chat lists share for their section headers.
public enum SidebarHeaderLayout {
    /// On iPhone a group nested under an agent is a row on that agent's card, so it takes the card's
    /// color like the chats around it. Agent and section titles sit above the card.
    public static func sitsOnCard(_ kind: SidebarSection.Kind) -> Bool {
        if case .agentGroup = kind { return true }
        return false
    }
}
