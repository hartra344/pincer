@testable import PincerKit

/// The headers' and greeting's rules: who's named, where the pet goes, and how much room it takes.
@MainActor func runChatIdentityChecks() {
    let named = ChatIdentity(agentName: "Kiko", chatTitle: "Finances", isMain: false, model: "opus")
    check(named.agentName == "Kiko" && named.detail() == "Finances · opus" && named.detail(compact: true) == "Finances",
          "a header names the agent first, then the chat")
    check(ChatIdentity(agentName: "Kiko", chatTitle: "kiko", isMain: true).chatName == nil
        && ChatIdentity(agentName: "Kiko", chatTitle: "main", isMain: true).chatName == nil,
        "a main chat named after its agent shows one name")
    let strip = ChatNameplateLayout.fullStrip
    let full = ChatNameplateLayout(placement: .window, style: .full, strip: strip)
    let compact = ChatNameplateLayout(placement: .window, style: .compact, strip: strip)
    check(full.reserved == compact.reserved && compact.drawn == 0 && compact.petSize < full.petSize,
          "the Mac header shrinks to the title bar while scrolled up without moving messages")
    check(ChatNameplateLayout.nameWidth(headerWidth: 800, nameStart: 172, room: 90...400) <= 400 - 172,
          "the agent's name ends before the toolbar's measured buttons")
    let pet = ChatGreetingLayout.petSize(available: 240, text: 120)
    check(pet < ChatGreetingLayout.largestPet && pet + ChatGreetingLayout.spacing + 120 + ChatGreetingLayout.margin * 2 <= 240,
          "the greeting's pet shrinks to fit above a keyboard")
}

@MainActor func runDemoChatIdentityChecks() async {
    let (defaults, suite) = scratchDefaults()
    let gateway = GatewayStore(profile: .demo(), defaults: defaults)
    gateway.cacheRoot = nil; gateway.outboxRoot = nil; gateway.notifier = nil
    defer { gateway.stop(); defaults.removePersistentDomain(forName: suite) }
    gateway.start(); gateway.reconnectIfNeeded()
    let trip = DemoBookmarks.tripSessionKey
    guard await waitFor("chat identity demo", timeout: 25, {
        gateway.state.isConnected && gateway.bootstrapped && gateway.sessions[trip] != nil
    }), let row = gateway.sessions[trip] else { check(false, "the demo has its trip chat"); return }
    let names = ChatIdentity(agentName: gateway.agent(row.agentId).name, chatTitle: row.title, isMain: row.isMain, model: row.model)
    check(!names.agentName.isEmpty && names.chatName == row.title && names.agentName != names.chatName,
          "a demo chat's header has its agent's name and its own")
    let used = gateway.chat(for: trip)
    await used.load()
    check(used.hasLoaded && !used.isBlank, "a chat with messages keeps the pet in its header")

    guard let key = await gateway.createSession(agentId: "main", label: "Greeting check", select: false) else {
        check(false, "the demo makes a new chat"); return
    }
    let chat = gateway.chat(for: key)
    await chat.load()
    check(chat.isBlank, "a new chat greets")
    _ = await chat.sendMessage("Hello", includeLocation: false)
    check(!chat.isBlank, "the first message moves the pet to the header at once")
    let replied = await waitFor("greeting reply", timeout: 25) {
        chat.items.contains { $0.role == .assistant } && !chat.isRunning
    }
    check(replied && !chat.isBlank, "it stays there after the reply")
}
