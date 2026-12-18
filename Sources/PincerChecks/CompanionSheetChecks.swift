import Foundation
#if DEBUG
@testable import PincerKit
#else
import PincerKit
#endif

/// Spike: slicing a generated companion sheet, offline.
@MainActor
func runCompanionSheetOfflineChecks() {
    let sheet = CompanionSheetSlicer.slice(DemoGateway.companionSheetPNG(seed: 42))
    check(sheet.isUsable && sheet.frames.count == CompanionFrame.allCases.count,
          "a 4×2 sheet on a flat background slices into 8 frames (\(sheet.issues.map(\.detail)))")
    check(sheet.background == .flat, "the flat background is keyed out")
    let ref = CompanionSheetReference(digest: sheet.digest, sessionKey: CompanionSheetReference.sessionKey(for: "main"), artifactId: "artifact_abc")
    check(ref.flatMap { CompanionSheetReference(encoded: $0.encoded) } == ref, "the synced reference round-trips")
    check(!CompanionSheetSlicer.slice(Data("nope".utf8)).isUsable, "a non-image reply is rejected")
}

#if DEBUG
/// Spike: the whole flow against the demo: the agent's `image_generate` posts the sheet in a later
/// completion message; Use syncs a reference; a device without the frames fetches and verifies them.
@MainActor
func runDemoCompanionSheetChecks() async {
    let (defaults, suite) = scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let gateway = GatewayStore(profile: .demo(), defaults: defaults)
    defer { gateway.stop() }
    gateway.start()
    let connected = await waitFor("demo connects for companions", timeout: 15) { gateway.state.isConnected }
    guard connected else {
        check(false, "demo connects for companions")
        return
    }

    let generator = CompanionGenerator(agentId: "main", gateway: gateway)
    generator.pollInterval = .milliseconds(150)
    generator.timeout = 20
    await generator.generate(description: "a sleepy teal octopus", renderStyle: .plush)
    check(generator.phase == .ready, "the demo agent's sheet arrives and slices (\(generator.phase))")
    guard let sheet = generator.sheet, generator.phase == .ready else { return }
    check(generator.artifactId?.hasPrefix("companion-") == true, "the sheet is the completion message's image artifact")

    let used = await generator.use()
    check(used, "Use saves the companion")
    let digest = String(sheet.digest.prefix(CompanionSheetReference.digestLength))
    check(gateway.companionSheet(for: "main")?.digest == digest, "the reference is in the avatar prefs")
    check(gateway.companionDigest(for: "main") == digest, "the companion draws right away on this device")
    var pushed = false
    for _ in 0..<50 where !pushed {
        let stored = try? await gateway.connection.request("users.prefs.get", ["keys": [.string(AvatarPreferences.prefKey)]])
        pushed = stored?["entries"]?[AvatarPreferences.prefKey]?[CompanionSheetReference.entry(for: "main")]?.text
            .flatMap(CompanionSheetReference.init(encoded:))?.digest == digest
        if !pushed { try? await Task.sleep(for: .milliseconds(100)) }
    }
    check(pushed, "the Gateway stores only the small reference")

    // Another device: no frames in memory or on disk, so it downloads, verifies and slices the sheet.
    CompanionSheetLibrary.shared.forget(digest)
    check(gateway.companionDigest(for: "main") == nil, "without frames the built-in creature shows")
    let fetched = await waitFor("companion fetched from the Gateway", timeout: 15) { gateway.companionDigest(for: "main") == digest }
    check(fetched, "a device without the frames fetches the sheet by its artifact and checks its digest")
    check(CompanionFrameCache.shared.frames(for: digest)?.count == CompanionFrame.allCases.count, "its frames are cached")

    gateway.setCompanionSheet(nil, for: "main")
    check(gateway.companionSheet(for: "main") == nil && gateway.companionDigest(for: "main") == nil,
          "Use built-in goes back to the critter")
    CompanionSheetLibrary.shared.forget(digest)
}
#else
@MainActor
func runDemoCompanionSheetChecks() async {}
#endif
