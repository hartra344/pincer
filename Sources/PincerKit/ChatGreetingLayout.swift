import Foundation

/// How large the agent greets in an empty chat: as large as its words leave room for.
package enum ChatGreetingLayout {
    package static let largestPet = 144.0
    /// Below this the greeting scrolls instead of shrinking the pet further.
    package static let smallestPet = 64.0
    package static let margin = 12.0
    /// Between the pet and its words.
    package static let spacing = 6.0

    package static func petSize(available: Double, text: Double) -> Double {
        guard available > 0 else { return self.largestPet }
        return min(self.largestPet, max(self.smallestPet, available - text - self.spacing - self.margin * 2)).rounded(.down)
    }
}
