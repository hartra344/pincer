#if os(macOS)
import AppKit
#endif
import Dispatch
import Foundation
@testable import PincerKit
import SwiftUI
import Testing
@testable import PincerUI

/// A transcript watches every defaults change. Its observer must not make a write on another thread
/// wait for main: that stalled CI's unit run for over a minute (#920).
@MainActor
@Suite("Transcript defaults observer")
struct TranscriptDefaultsObserverTests {
    @Test func backgroundDefaultsWriteDoesNotWaitForMain() {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        let gateway = GatewayStore(profile: GatewayProfile(name: "T", url: "ws://127.0.0.1:1", authMode: .none),
                                   defaults: scratch.defaults, identity: UIFixtures.identity())
        let key = "agent:t:main"
        let context = TranscriptContext(gateway: gateway, disclosure: TranscriptDisclosure(),
                                        agent: AgentSummary(id: "t", name: "T"), sessionKey: key,
                                        previewImage: { _ in }, saveFile: { _, _ in }, chat: gateway.chat(for: key))
        let renderer = TranscriptRenderer(context: context)
        #expect(defaultsWriteReturnsWhileMainIsBlocked(scratch.defaults))
        withExtendedLifetime(renderer) {}
    }
}

#if os(macOS)
/// The composer watches defaults for the live styling setting while any chat is open.
@MainActor
@Suite("Composer defaults observer")
struct ComposerDefaultsObserverTests {
    @Test func backgroundDefaultsWriteDoesNotWaitForMain() throws {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        let host = NSHostingView(rootView: ComposerTextView(
            placeholder: "Message", text: .constant(""), menuActive: false,
            onSubmit: {}, onMedia: { _ in }, onKey: { _ in false }, autoFocus: { false })
            .frame(width: 300, height: 120))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 120)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layout()
        func composer(in view: NSView) -> ComposerNSTextView? {
            (view as? ComposerNSTextView) ?? view.subviews.lazy.compactMap(composer).first
        }
        let textView = try #require(composer(in: host))
        #expect(textView.styler != nil)
        #expect(defaultsWriteReturnsWhileMainIsBlocked(scratch.defaults))
    }
}
#endif

/// Writes on another thread while main is blocked here, so it only returns if it doesn't wait for main.
@MainActor
private func defaultsWriteReturnsWhileMainIsBlocked(_ defaults: UserDefaults) -> Bool {
    let written = DispatchSemaphore(value: 0)
    let defaults = UncheckedSendableBox(defaults)
    DispatchQueue.global().async {
        defaults.value.set(UUID().uuidString, forKey: "defaults-observer-probe")
        written.signal()
    }
    return written.wait(timeout: .now() + 10) == .success
}

private final class UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}
