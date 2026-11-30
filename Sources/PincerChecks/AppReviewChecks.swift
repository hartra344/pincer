import Foundation
import PincerKit

@MainActor private final class BackgroundingSpeaker: ReadAloudLocalSpeaking {
    var spoken: [String] = []
    private var waiting: CheckedContinuation<Bool, Never>?
    func speak(_ text: String, voice: String?, rate: Float) async -> Bool {
        self.spoken.append(text)
        return await withCheckedContinuation { self.waiting = $0 }
    }
    func stop() { self.waiting?.resume(returning: false); self.waiting = nil }
}

/// The 1.4 App Review rejection: no `audio` background mode (2.5.4) and Apple Health clearly named in the UI (2.5.1).
@MainActor
func runAppReviewChecks() async {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let plist = (try? Data(contentsOf: root.appendingPathComponent("Apps/Shared/Info.plist")))
        .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
    check(plist?["UIBackgroundModes"] as? [String] == ["fetch", "remote-notification"],
          "2.5.4: UIBackgroundModes is fetch and remote-notification only, no audio")

    // Read Aloud is foreground-only: going to the background ends the read and nothing resumes on return.
    let (defaults, suite) = scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(ReadAloudSettings.sourceDevice, forKey: ReadAloudSettings.sourceKey)
    let speaker = BackgroundingSpeaker()
    let controller = ReadAloudController(localSpeaker: speaker, defaults: defaults)
    controller.start(messageId: "m1", text: "A reply to read.", gateway: nil)
    let speaking = await waitFor("device voice speaking") { controller.phase == .speaking("m1") }
    controller.handle(.appEnteredBackground)
    try? await Task.sleep(for: .milliseconds(50))
    check(speaking && controller.phase == .idle && speaker.spoken == ["A reply to read."],
          "2.5.4: backgrounding stops Read Aloud and it doesn't resume")
    controller.start(messageId: "m2", text: "Another reply.", gateway: nil)
    let again = await waitFor("read after return") { controller.phase == .speaking("m2") }
    controller.stop()
    check(again, "2.5.4: Listen works normally after returning from the background")

    for platform in [AppSettingsPlatform.phone, .pad] {
        check(AppSettingsPage.pages(on: platform).contains(.appleHealth)
              && AppSettingsPage.appleHealth.sections(on: platform) == [.appleHealth],
              "2.5.1: Settings has an Apple Health page on \(platform)")
    }
    check(AppSettingsPage.appleHealth.title == "Apple Health" && !AppSettingsPage.pages(on: .mac).contains(.appleHealth),
          "2.5.1: the page is titled Apple Health and the Mac app has none")
    let rows = GatewaySettingsSidebar.sections(.all).flatMap(\.rows)
    check(rows.first { $0.destination == .health }?.title == "Gateway Health" && !rows.contains { $0.title == "Health" },
          "2.5.1: Gateway Health is never labeled just Health")
    check(DeviceModeSettings(enabled: true, capabilities: [.health]).appleHealthSharing == .summaries
          && DeviceModeSettings(enabled: false, capabilities: [.health, .healthData]).appleHealthSharing == .off,
          "2.5.1: Apple Health status per Gateway follows device mode")
}
