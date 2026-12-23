import Foundation
import Observation
@testable import PincerKit
import Testing

@Suite("Chat header names and layout")
struct ChatHeaderIdentityTests {
    @Test func agentLeadsAndTheChatsNameFollows() {
        let names = ChatIdentity(agentName: "Kiko", chatTitle: "Finances", isMain: false, place: "via Discord", model: "opus")
        #expect(names.agentName == "Kiko" && names.chatName == "Finances")
        #expect(names.detail() == "Finances · via Discord · opus")
        #expect(names.detail(compact: true) == "Finances")
    }

    @Test(arguments: ["Kiko", "kiko", "KÍKO", "  Kiko ", "", "  "])
    func chatNameThatAddsNothingIsDropped(_ title: String) {
        let names = ChatIdentity(agentName: "Kiko", chatTitle: title, isMain: true, place: "Home server", model: "opus")
        #expect(names.chatName == nil)
        #expect(names.detail() == "Home server · opus")
        #expect(names.detail(compact: true) == "Home server")
        #expect(ChatIdentity(agentName: "Kiko", chatTitle: title, isMain: false).detail().isEmpty)
    }

    @Test func onlyAMainChatsStockNameIsDropped() {
        #expect(ChatIdentity(agentName: "Kiko", chatTitle: "Main", isMain: true).chatName == nil)
        #expect(ChatIdentity(agentName: "Kiko", chatTitle: "Main", isMain: false).chatName == "Main")
        #expect(ChatIdentity(agentName: "Kiko", chatTitle: "Kiko's budget", isMain: true).chatName == "Kiko's budget")
    }

    @Test(arguments: [52.0, 38, 0]) func nameplateShrinksWithoutMovingTheMessages(strip: Double) {
        for placement in [ChatNameplateLayout.Placement.window, .side] {
            let full = ChatNameplateLayout(placement: placement, style: .full, strip: strip)
            let compact = ChatNameplateLayout(placement: placement, style: .compact, strip: strip)
            #expect(full.reserved == compact.reserved, "Scrolling up must not resize the transcript")
            #expect(compact.drawn <= full.drawn && compact.petSize < full.petSize)
            for layout in [full, compact] {
                #expect(layout.petTop + layout.petSize <= strip + layout.drawn, "The pet stays above the messages, however tall the title bar")
            }
        }
    }

    @Test func scrolledUpHeaderIsOnlyTheTitleBar() {
        let strip = ChatNameplateLayout.fullStrip
        #expect(ChatNameplateLayout(placement: .window, style: .compact, strip: strip).drawn == 0)
        #expect(ChatNameplateLayout(placement: .window, style: .greeting, strip: strip).reserved == 0)
        #expect(ChatNameplateLayout(placement: .side, style: .greeting, strip: strip).reserved == ChatNameplateLayout.controlsHeight)
    }

    @Test func nameStaysClearOfTheToolbarsButtons() {
        // The sidebar's buttons end at 90 and the chat's start at 400.
        let room = 90.0...400.0
        #expect(ChatNameplateLayout.leading(room: room) == 90)
        #expect(ChatNameplateLayout.nameWidth(headerWidth: 800, nameStart: 172, room: room) == 224)
        // Unmeasured, or a side with no toolbar over it: the header's own width.
        #expect(ChatNameplateLayout.leading(room: nil) == ChatNameplateLayout.margin)
        #expect(ChatNameplateLayout.nameWidth(headerWidth: 400, nameStart: 94, room: nil) == 294)
        // The header can be narrower than the room above it, and never gives a name nothing.
        #expect(ChatNameplateLayout.nameWidth(headerWidth: 300, nameStart: 172, room: room) == 116)
        #expect(ChatNameplateLayout.nameWidth(headerWidth: 100, nameStart: 172, room: room) == ChatNameplateLayout.minimumName)
    }

    @Test func narrowSideDropsTheLargePetForItsButtons() {
        #expect(ChatNameplateLayout.fitsPet(headerWidth: 400, controlsWidth: 280))
        #expect(!ChatNameplateLayout.fitsPet(headerWidth: 340, controlsWidth: 280))
        #expect(ChatNameplateLayout.fitsPet(headerWidth: 340, controlsWidth: 0), "Not measured yet")
    }

    @Test func greetingPetTakesWhatTheWordsLeave() {
        #expect(ChatGreetingLayout.petSize(available: 600, text: 120) == ChatGreetingLayout.largestPet)
        let squeezed = ChatGreetingLayout.petSize(available: 240, text: 120)
        #expect(squeezed == 90)
        #expect(squeezed + ChatGreetingLayout.spacing + 120 + ChatGreetingLayout.margin * 2 <= 240, "It fits without scrolling")
        #expect(ChatGreetingLayout.petSize(available: 150, text: 120) == ChatGreetingLayout.smallestPet)
        #expect(ChatGreetingLayout.petSize(available: 0, text: 0) == ChatGreetingLayout.largestPet, "Not measured yet")
    }

    @MainActor
    @Test func emptyChatIsBlankOnlyOnceKnownAndMessagesDontReinvalidateIt() {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        let gateway = GatewayStore(profile: .demo(), defaults: scratch.defaults, identity: Fixtures.identity())
        let chat = ChatStore(sessionKey: "blank", agentId: nil, gateway: gateway, headless: true)
        #expect(!chat.isBlank, "A chat still loading must not flash the greeting")
        chat.hasLoaded = true
        #expect(chat.isBlank)
        chat.isLoading = true
        #expect(!chat.isBlank)
        chat.isLoading = false

        chat.entries = [.marker(id: "a", label: "Compacted")]
        #expect(!chat.isBlank)
        let changes = Counter()
        withObservationTracking { _ = chat.isBlank } onChange: { changes.value += 1 }
        chat.entries.append(.marker(id: "b", label: "Compacted"))
        #expect(changes.value == 0, "The header must not re-render for every streamed entry")
        chat.entries = []
        #expect(changes.value == 1 && chat.isBlank)
    }

    private final class Counter: @unchecked Sendable { var value = 0 }
}
