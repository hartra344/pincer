/// Layout rules the native chat lists share for their section headers.
public enum SidebarHeaderLayout {
    /// On iPhone a group nested under an agent is a row on that agent's card, so it takes the card's
    /// color like the chats around it. Agent and section titles sit above the card.
    public static func sitsOnCard(_ kind: SidebarSection.Kind) -> Bool {
        if case .agentGroup = kind { return true }
        return false
    }

    /// Cells along each edge of the pixel companions' canvas. A side that's a whole number of
    /// device pixels per cell keeps them crisp.
    public static let avatarCells = 18.0

    /// Side of the companion beside an agent's name, in points. iPhone and iPad draw it at two
    /// points per cell. The Mac's rows are tighter, so it gets one and a half: three pixels on Retina.
    #if os(macOS)
    public static let avatarSide = avatarCells * 1.5
    #else
    public static let avatarSide = avatarCells * 2
    #endif

    /// Height of a header row on the Mac, where rows don't size themselves.
    public static func rowHeight(showsAvatar: Bool) -> Double {
        showsAvatar ? max(self.plainRowHeight, self.avatarSide + 9) : self.plainRowHeight
    }

    private static let plainRowHeight = 30.0
}
