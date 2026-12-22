import Foundation
import Testing
@testable import PincerKit

@MainActor
@Suite("Mini chat")
struct MiniChatTests {
    private typealias Inbox = MenuBarInboxTests

    @Test func newestConnectedChatComesFirst() {
        let offline = Inbox.gateway("Work", state: .failed("x"), sessions: [Inbox.row("agent:main:newest", #""unread":true"#)])
        let home = Inbox.gateway(sessions: [
            Inbox.row("agent:main:main", age: 20),
            Inbox.row("agent:main:recent", age: 10),
            Inbox.row("agent:main:archived", #""archived":true"#),
            Inbox.row("agent:main:subagent:helper"),
        ])
        let entries = MiniChat.entries([offline, home], now: Inbox.now)
        #expect(entries.map(\.target.sessionKey) == ["agent:main:recent", "agent:main:main", "agent:main:newest"])
        #expect(entries.map(\.gatewayName) == ["Home", "Home", "Work"])
        #expect(entries.last?.wantsAttention == false, "an offline Gateway's unread chats don't show the dot")
    }

    @Test func olderChatsStayOnlyWhileTheyWantAttention() {
        let home = Inbox.gateway(
            sessions: [
                Inbox.row("agent:main:a", age: 1), Inbox.row("agent:main:b", age: 2), Inbox.row("agent:main:quiet", age: 3),
                Inbox.row("agent:main:unread", #""unread":true"#, age: 4), Inbox.row("agent:main:asked", age: 5),
                Inbox.row("agent:main:expired", age: 6),
            ],
            approvals: [Inbox.approval("old", session: "agent:main:expired", expiresAtMs: Inbox.nowMs - 1)],
            questions: [Inbox.question("q", session: "agent:main:asked")])
        let entries = MiniChat.entries([home], now: Inbox.now, limit: 2)
        #expect(entries.map(\.target.sessionKey) == ["agent:main:a", "agent:main:b", "agent:main:unread", "agent:main:asked"])
        #expect(entries.map(\.needsYou) == [false, false, false, true])
        #expect(entries.allSatisfy { $0.gatewayName == nil })
    }

    @Test func shownChatIsHeldAndNotNotifiedUntilItCloses() {
        let scratch = ScratchDefaults()
        let app = AppModel(defaults: scratch.defaults)
        let gateway = app.add(GatewayProfile(name: "Mini chat", url: "ws://127.0.0.1:1", authMode: .none), secret: nil)
        defer { app.remove(gateway.id); scratch.remove() }
        let first = ChatWindowRef(gatewayId: gateway.id, sessionKey: "agent:main:main")
        let second = ChatWindowRef(gatewayId: gateway.id, sessionKey: "agent:main:trip")

        app.setMiniChat(first)
        #expect(app.notifier.isWatching(first.target) && !app.notifier.isWatching(second.target))
        #expect(gateway.openWindowKeys == [first.sessionKey])
        app.setMiniChat(second)
        #expect(!app.notifier.isWatching(first.target) && app.notifier.isWatching(second.target))
        #expect(gateway.openWindowKeys == [second.sessionKey])
        app.setMiniChat(nil)
        #expect(!app.notifier.isWatching(second.target) && gateway.openWindowKeys.isEmpty)
    }
}
