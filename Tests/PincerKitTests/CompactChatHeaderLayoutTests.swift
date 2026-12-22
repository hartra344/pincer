@testable import PincerKit
import Testing

@Suite("Compact graduated chat header layout")
struct CompactChatHeaderLayoutTests {
    @Test func devicePreferenceDefaultsNormalizesWithoutWritingAndPersistsChoice() {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        #expect(ChatHeaderAvatarSize.load(from: scratch.defaults) == .large)
        #expect(scratch.defaults.object(forKey: ChatHeaderAvatarSize.defaultsKey) == nil)
        scratch.defaults.set("future-size", forKey: ChatHeaderAvatarSize.defaultsKey)
        #expect(ChatHeaderAvatarSize.load(from: scratch.defaults) == .large)
        #expect(scratch.defaults.string(forKey: ChatHeaderAvatarSize.defaultsKey) == "future-size")
        for size in ChatHeaderAvatarSize.allCases {
            scratch.defaults.set(size.rawValue, forKey: ChatHeaderAvatarSize.defaultsKey)
            #expect(ChatHeaderAvatarSize.load(from: scratch.defaults) == size)
            let base = CompactChatHeaderLayout.reservation(measuredTitleHeight: 32, scaledTitleAllowance: 22, size: size)
            let grown = CompactChatHeaderLayout.reservation(measuredTitleHeight: 100, scaledTitleAllowance: 48, size: size)
            #expect(base == size.minimumReservation && grown > base)
            #expect(CompactChatHeaderLayout.titleTop(size: size) + 100 - CompactChatHeaderLayout.navigationOverlap <= grown)
        }
    }
    @Test func defaultGeometryPerchesALargePetAndFinishedTitleCanGrowThenShrink() {
        #expect(CompactChatHeaderLayout.avatarSize == 64)
        #expect(CompactChatHeaderLayout.titleTop(size: .large) == 54, "The pet sits on the pill rather than above it")
        let ordinary = CompactChatHeaderLayout.reservation(measuredTitleHeight: 32, scaledTitleAllowance: 22)
        let accessible = CompactChatHeaderLayout.reservation(measuredTitleHeight: 76, scaledTitleAllowance: 48)
        #expect(ordinary == 46 && accessible > ordinary)
        #expect(CompactChatHeaderLayout.minimumReservation == ordinary)
        #expect(CompactChatHeaderLayout.titleTop(size: .large) + 76 - CompactChatHeaderLayout.navigationOverlap <= accessible)
        #expect(CompactChatHeaderLayout.reservation(measuredTitleHeight: 32, scaledTitleAllowance: 22) == ordinary)
        #expect(CompactChatHeaderLayout.reservation(measuredTitleHeight: .nan, scaledTitleAllowance: .infinity).isFinite)
    }
    @Test func emptyChatReservesOnlyWhatItsPillNeeds() {
        let one = CompactChatHeaderLayout.reservation(measuredTitleHeight: 49, scaledTitleAllowance: 22, isGreeting: true)
        #expect(one == CompactChatHeaderLayout.greetingReservation && one < CompactChatHeaderLayout.minimumReservation)
        #expect(CompactChatHeaderLayout.reservation(measuredTitleHeight: 100, scaledTitleAllowance: 48, isGreeting: true) == 56)
    }
    @Test func longNamesShareTheLineAndTheAgentsGivesWayFirst() {
        #expect(CompactChatHeaderLayout.nameWidths(available: 280, agent: 40, chat: 60) == (40, 60))
        // The agent's name shrinks and the chat's stays whole while it fits its share.
        #expect(CompactChatHeaderLayout.nameWidths(available: 280, agent: 260, chat: 60) == (220, 60))
        // A long chat's name takes what a short agent's leaves, and two long ones split the line.
        #expect(CompactChatHeaderLayout.nameWidths(available: 280, agent: 40, chat: 400) == (40, 240))
        #expect(CompactChatHeaderLayout.nameWidths(available: 280, agent: 260, chat: 400) == (168, 112))
        #expect(CompactChatHeaderLayout.nameWidths(available: 0, agent: 40, chat: 40) == (0, 0))
    }
    @Test func reduceTransparencyUsesOpaqueBackdropWithoutFade() {
        #expect(CompactChatHeaderLayout.backdrop(reduceTransparency: false) == .graduatedMaterial)
        #expect(CompactChatHeaderLayout.backdrop(reduceTransparency: true) == .opaque)
        #expect(CompactChatHeaderLayout.reservation(measuredTitleHeight: 32, scaledTitleAllowance: 22) == 46)
        #expect(CompactChatHeaderLayout.navigationOverlap == 44)
    }
    @Test func graduatedFadeIsEasedMonotonicAndReachesPastTheOldBand() {
        let stops = CompactChatHeaderLayout.defaultFadeStops
        #expect(stops.count == CompactChatHeaderLayout.fadeStopCount && stops.count >= 12)
        #expect(stops.first == .init(location: 0, opacity: 1) && stops.last == .init(location: 1, opacity: 0))
        for (a, b) in zip(stops, stops.dropFirst()) {
            #expect(b.location > a.location && b.opacity <= a.opacity)
        }
        let drops = zip(stops, stops.dropFirst()).map { $0.opacity - $1.opacity }
        let middle = drops[drops.count / 2]
        #expect(drops.first! < middle / 3 && drops.last! < middle / 3)
        #expect(drops.max()! < 0.2)
        #expect(CompactChatHeaderLayout.fadeOpacity(at: 0.5) == 0.5)
        #expect(CompactChatHeaderLayout.fadeOpacity(at: -1) == 1 && CompactChatHeaderLayout.fadeOpacity(at: .nan) == 0)
        #expect(CompactChatHeaderLayout.fadeStops(count: 0).count == 2)
        // The base blur's tail reaches past the old 32 pt band and below the reservation, and its
        // ramp starts above the title pill, so text beside the pill hands off gradually.
        #expect(CompactChatHeaderLayout.fadeHeight == 88 && CompactChatHeaderLayout.fadeExtension == 40)
        #expect(CompactChatHeaderLayout.fadeMaterial == .ultraThin && CompactChatHeaderLayout.progressiveMaterial == .regular)
        for size in ChatHeaderAvatarSize.allCases {
            let reservation = size.minimumReservation
            let depth = CompactChatHeaderLayout.backdropDepth(reservation: reservation)
            let blur = CompactChatHeaderLayout.blurRamp(reservation: reservation)
            let wash = CompactChatHeaderLayout.washRamp(size: size)
            let pillTop = CompactChatHeaderLayout.titleTop(size: size)
            #expect(depth == CompactChatHeaderLayout.navigationOverlap + reservation + 40 && blur.end == depth)
            #expect(blur.start < pillTop && blur.length == 88)
            // The wash holds to the avatar's bottom, then fades out across the pill, before the blur does.
            #expect(wash.start == size.avatarSize && wash.end > pillTop && wash.end <= blur.end)
            // By the pill's text, which starts half a line down.
            let progressiveAtPill = (pillTop + 16 - CompactChatHeaderLayout.progressiveRamp.start) / CompactChatHeaderLayout.progressiveRamp.length
            #expect(CompactChatHeaderLayout.fadeOpacity(at: progressiveAtPill) < 0.01 && CompactChatHeaderLayout.progressiveRamp.end < wash.end)
        }
        let progressive = CompactChatHeaderLayout.progressiveRamp
        #expect(progressive.start >= 0 && progressive.length > 0)
        #expect(CompactChatHeaderLayout.progressiveWashOpacity == 0.5 && CompactChatHeaderLayout.fadeMaterialWashOpacity == 0.6)
        #expect(CompactChatHeaderLayout.washOpacity(dark: false) == 0.8 && CompactChatHeaderLayout.washOpacity(dark: true) == 0.85)
    }
}
