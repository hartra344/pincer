import Foundation
#if DEBUG
@testable import PincerKit
#else
import PincerKit
#endif

/// Generated companions, offline: slicing, the compact encoding that syncs, and spotting an agent
/// that never ran `image_generate`.
@MainActor
func runCompanionSheetOfflineChecks() {
    let sheet = DemoGateway.companionSheetPNG(seed: 42)
    let sliced = CompanionSheetSlicer.slice(sheet)
    check(sliced.isUsable && sliced.frames.count == CompanionFrame.allCases.count,
          "a 4×2 sheet on a flat background slices into 8 frames (\(sliced.issues.map(\.detail)))")
    check(sliced.background == .flat, "the flat background is keyed out")
    check(!CompanionSheetSlicer.slice(Data("nope".utf8)).isUsable, "a non-image reply is rejected")

    guard let packed = CompanionSheetCodec.encode(sheet: sheet), let manifest = CompanionManifest(for: packed.encoded) else {
        check(false, "a sheet encodes for users.prefs")
        return
    }
    let parts = CompanionStore.parts(of: packed.encoded)
    check(parts.count == manifest.parts && manifest.parts <= CompanionStore.maxParts
          && parts.allSatisfy { $0.utf8.count + 2 <= 4096 },
          "the encoded companion fits \(manifest.parts) users.prefs values under the 4 KiB cap")
    check(CompanionStore.join(parts, manifest: manifest) == packed.encoded, "the values join back to the same bytes")
    check(CompanionStore.join(Array(parts.dropLast()), manifest: manifest) == nil, "a missing value is caught")
    check(CompanionSheetCodec.decode(packed.encoded)?.count == CompanionFrame.allCases.count, "the encoding decodes to 8 frames")
    check(CompanionManifest(encoded: manifest.encoded) == manifest && CompanionManifest(encoded: "2:\(manifest.digest):1") == nil,
          "the manifest round-trips and unknown versions are ignored")

    let noTool: [JSONValue] = [["role": "user", "content": [["type": "text", "text": "draw"]]],
                               ["role": "assistant", "content": [["type": "text", "text": "I can't draw."]]]]
    check(CompanionGenerator.toolProblem(in: noTool)?.contains("I can't draw.") == true, "a reply without image_generate fails fast")
    let started: [JSONValue] = [["role": "user", "content": [["type": "text", "text": "draw"]]],
                                ["role": "assistant", "content": [["type": "toolCall", "id": "c", "name": "image_generate", "arguments": [:]]]]]
    check(CompanionGenerator.toolProblem(in: started) == nil, "a started image_generate keeps waiting for its image")
    let failed = started + [["role": "toolResult", "toolName": "image_generate", "isError": true,
                             "content": [["type": "text", "text": "No image provider configured"]]]]
    check(CompanionGenerator.toolProblem(in: failed)?.contains("No image provider configured") == true, "a failed image_generate says why")
    check(SessionRow(["key": .string(CompanionStore.sessionKey(for: "main"))])?.isCompanionChat == true
          && BackgroundRefreshFilter(showAutomations: true, showSlashCommands: true)
          .notifies(SessionRow(["key": .string(CompanionStore.sessionKey(for: "main"))])!) == false,
          "the companion chat is recognised and never notifies")
}

/// Deletes the companion chat with write scope: archived first, then `archivedOnly`.
@MainActor
func deleteCompanionChat(_ gateway: GatewayStore, agentId: String) async -> Bool {
    let key = CompanionStore.sessionKey(for: agentId)
    _ = try? await gateway.connection.request("sessions.patch", ["key": .string(key), "archived": true])
    let result = try? await gateway.connection.request("sessions.delete", ["key": .string(key), "archivedOnly": true])
    return result?["deleted"]?.bool == true
}

#if DEBUG
/// Generated companions against the demo: the agent's `image_generate` posts the sheet in a later
/// completion message; Use stores it in `users.prefs`; deleting the chat changes nothing, and with
/// its caches wiped it loads from prefs alone. (Two devices: `runLiveCompanionSync`.)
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

    let showcase = await waitFor("Kiko's showcase companion loads", timeout: 15) {
        gateway.companionDigest(for: DemoGateway.showcaseCompanionAgent) != nil
    }
    check(showcase, "the demo shows off Kiko's generated companion")

    let noImage = CompanionGenerator(agentId: "main", gateway: gateway)
    await noImage.generate(description: "no image please", renderStyle: .pixel)
    if case let .failed(message) = noImage.phase {
        check(message.contains("image generation model"), "an agent without an image model fails fast with its reply (\(message))")
    } else {
        check(false, "an agent without an image model fails fast (\(noImage.phase))")
    }

    // The fallback poll is longer than the timeout, so only the completion message's events can
    // wake the wait in time: this passes on event wake-ups, not wall-clock speed.
    let generator = CompanionGenerator(agentId: "main", gateway: gateway)
    generator.pollInterval = .seconds(120)
    generator.timeout = 60
    await generator.generate(description: "a sleepy teal octopus", renderStyle: .plush)
    check(generator.phase == .ready, "the completion message's events wake the wait; the sheet arrives and slices (\(generator.phase))")
    let used = await generator.use()
    check(used, "Use saves the companion (\(generator.saveError ?? ""))")
    guard used, let manifest = gateway.companion(for: "main") else { return }
    check(gateway.companionDigest(for: "main") == manifest.digest, "the companion draws right away on this device")
    let stored = try? await gateway.connection.request(
        "users.prefs.get", ["keys": .array(([CompanionStore.manifestKey] + CompanionStore.dataKeys(manifest)).map(JSONValue.string))])
    check(stored?["entries"]?[CompanionStore.manifestKey]?["main"]?.string == manifest.encoded
          && CompanionStore.dataKeys(manifest).allSatisfy { stored?["entries"]?[$0]?.string != nil },
          "the Gateway holds the manifest and every value of the companion")

    // Deleting the chat it came from can't break it: a fresh device loads it from prefs alone.
    let deleted = await deleteCompanionChat(gateway, agentId: "main")
    check(deleted, "the companion chat is deleted")
    // Like a fresh install: nothing in memory or on disk, so it can only come from users.prefs.
    CompanionSheetLibrary.shared.forget(manifest.digest)
    check(gateway.companionDigest(for: "main") == nil, "without its frames the built-in creature shows")
    gateway.loadCompanions()
    let fetched = await waitFor("the companion reloads from prefs", timeout: 20) { gateway.companionDigest(for: "main") == manifest.digest }
    check(fetched, "after the chat is deleted the companion still loads from users.prefs alone")
    check(FileManager.default.fileExists(atPath: CompanionSheetLibrary.shared.fileURL(manifest.digest).path),
          "the loaded companion is cached on disk for later launches")

    // Replacing it deletes the old values; Use built-in deletes the rest.
    let again = CompanionGenerator(agentId: "main", gateway: gateway)
    again.timeout = 20
    await again.generate(description: "a round orange fox", renderStyle: .pixel)
    let replaced = await again.use()
    check(replaced && gateway.companion(for: "main") != manifest, "a new companion replaces the old one")
    let oldGone = await waitForPrefs(gateway, CompanionStore.dataKeys(manifest)) { $0.isEmpty }
    check(oldGone, "the replaced companion's values are deleted")
    guard let current = gateway.companion(for: "main") else { return }
    gateway.removeCompanion(for: "main")
    check(gateway.companion(for: "main") == nil && gateway.companionDigest(for: "main") == nil, "Use built-in goes back to the critter")
    let currentGone = await waitForPrefs(gateway, CompanionStore.dataKeys(current)) { $0.isEmpty }
    check(currentGone, "Use built-in deletes the companion's values")
    CompanionSheetLibrary.shared.forget(current.digest)
    CompanionSheetLibrary.shared.forget(manifest.digest)
}

/// Polls `users.prefs.get` for `keys` until `condition` holds on the values present.
@MainActor
func waitForPrefs(_ gateway: GatewayStore, _ keys: [String], _ condition: ([String: JSONValue]) -> Bool) async -> Bool {
    for _ in 0..<50 {
        let result = try? await gateway.connection.request("users.prefs.get", ["keys": .array(keys.map(JSONValue.string))])
        let present = (result?["entries"]?.object ?? [:]).filter { !$0.value.isNull }
        if condition(present) { return true }
        try? await Task.sleep(for: .milliseconds(100))
    }
    return false
}
#else
@MainActor
func runDemoCompanionSheetChecks() async {}
#endif

/// Generated companions across two devices on the mock: one generates and uses a companion, the other
/// draws it from `users.prefs` even after the generating chat is deleted, and Use built-in reaches both.
@MainActor
func runLiveCompanionSync(url: String, token: String) async {
    func connect(_ name: String) async -> GatewayStore? {
        let profile = GatewayProfile(name: name, url: url, authMode: .token)
        profile.secret = token
        let (gateway, connected) = await startStore(profile, waiting: name, timeout: 25)
        check(connected, "\(name) connected")
        return connected ? gateway : nil
    }
    guard let device = await connect("Companion device 1"), let other = await connect("Companion device 2") else { return }
    defer {
        device.stop()
        other.stop()
        for store in [device, other] {
            for prefix in ["companions", "companionsSynced"] { UserDefaults.standard.removeObject(forKey: "pincer.\(prefix).\(store.id.uuidString)") }
        }
    }
    let generator = CompanionGenerator(agentId: "main", gateway: device)
    generator.timeout = 30
    await generator.generate(description: "a teal octopus", renderStyle: .pixel)
    check(generator.phase == .ready, "the mock agent's image_generate sheet arrives (\(generator.phase))")
    guard await generator.use(), let manifest = device.companion(for: "main") else {
        check(false, "Use saves the companion on the mock (\(generator.saveError ?? ""))")
        return
    }
    check(device.sessions[CompanionStore.sessionKey(for: "main")].map(device.isHiddenInSidebar) ?? true,
          "the companion chat stays out of the sidebar")
    let manifestSynced = await waitFor("the manifest reaches the other device", timeout: 20) { other.companion(for: "main") == manifest }
    check(manifestSynced, "the other device gets the companion's manifest through users.prefs.changed")
    // Both stores share this process's frame cache, so wipe it to make the other device fetch for itself.
    let deleted = await deleteCompanionChat(device, agentId: "main")
    check(deleted, "the companion chat is deleted on the mock")
    CompanionSheetLibrary.shared.forget(manifest.digest)
    other.loadCompanions()
    let synced = await waitFor("the other device draws the companion", timeout: 20) { other.companionDigest(for: "main") == manifest.digest }
    check(synced, "the other device draws the companion from users.prefs, with the chat deleted")
    device.removeCompanion(for: "main")
    let cleared = await waitFor("Use built-in reaches the other device", timeout: 20) { other.companion(for: "main") == nil }
    check(cleared && other.companionDigest(for: "main") == nil, "Use built-in reaches the other device")
    CompanionSheetLibrary.shared.forget(manifest.digest)
}
