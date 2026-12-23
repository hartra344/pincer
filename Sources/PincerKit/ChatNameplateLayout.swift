import Foundation

/// The Mac chat header's measurements. It hangs from the top of the window: the title bar strip
/// holds the agent's name beside the toolbar's buttons, and `reserved` is what it takes below that.
package struct ChatNameplateLayout: Equatable, Sendable {
    /// Where a header sits. A split view side has its controls on a second row.
    package enum Placement: Sendable { case window, side }
    /// `greeting` is an empty chat, whose pet is in the greeting instead. `compact` is scrolled up.
    package enum Style: Sendable { case full, compact, greeting }

    /// Kept clear for messages below the title bar, and the same while scrolling, so they don't jump.
    package let reserved: Double
    /// How far below the title bar the header is drawn.
    package let drawn: Double
    package let petSize: Double
    package let petTop: Double

    package init(placement: Placement, style: Style, strip: Double) {
        let isSide = placement == .side
        // A shorter title bar, as before macOS 26, or none: the header takes the difference below it.
        let missing = max(0, Self.fullStrip - strip)
        self.reserved = (isSide ? Self.controlsHeight : style == .greeting ? 0 : 28) + missing
        self.drawn = (isSide ? Self.controlsHeight : style == .full ? 28 : 0) + missing
        self.petSize = style == .full ? Self.fullPet : 40
        self.petTop = style == .full ? 4 : 6
    }

    static let fullPet = 72.0
    /// The title bar strip these sizes are for.
    package static let fullStrip = 52.0
    package static let controlsHeight = 40.0
    package static let margin = 12.0
    /// What the toolbar keeps free for the pet and name, whatever the chat, so switching chats
    /// doesn't move its buttons. It gives more when it can.
    package static let toolbarMinimum = 176.0
    /// A split view side narrower than this shortens its buttons, to fit them beside the pet.
    package static let roomyWidth = 480.0
    /// Below this the name says nothing, so it runs under the buttons rather than vanish.
    package static let minimumName = 44.0

    /// Where the header's contents start, and how wide a name may be from there. `room` is what the
    /// toolbar leaves free, measured from the header's leading edge; nil before it's known, and for
    /// a split view's right side, which has no toolbar buttons above it.
    package static func leading(room: ClosedRange<Double>?) -> Double {
        max(self.margin, room?.lowerBound ?? 0)
    }

    /// Whether the full-size pet, which reaches into the row of controls, fits beside them.
    package static func fitsPet(headerWidth: Double, controlsWidth: Double) -> Bool {
        controlsWidth == 0 || headerWidth - controlsWidth - self.margin * 2 >= self.fullPet + 8
    }

    package static func nameWidth(headerWidth: Double, nameStart: Double, room: ClosedRange<Double>?) -> Double {
        let end = min(headerWidth - self.margin, room.map { $0.upperBound - 4 } ?? .infinity)
        return max(self.minimumName, end - nameStart)
    }
}
