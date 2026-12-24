#if os(macOS)
import AppKit
import PincerKit
import Testing
@testable import PincerUI

/// `MenuBarExtra` in earlier versions saved its item as hidden while the setting was off. Creating the
/// AppKit item restores that, which changes defaults before the item exists; reacting to the change
/// created another item, until the stack overflowed.
@MainActor
@Suite("Menu bar item creation", .serialized)
struct MenuBarItemInsertTests {
    private static let savedVisibility = "NSStatusItem VisibleCC Item-0"

    /// A controller on scratch settings that makes real status items.
    @MainActor
    private final class Harness {
        let settings: MenuBarSettings
        let app: AppModel
        let center: NotificationCenter
        var created = 0
        var whileCreating: (() -> Void)?
        private let suite = "pincer.tests.menubar.\(UUID().uuidString)"
        private let saved = UserDefaults.standard.object(forKey: MenuBarItemInsertTests.savedVisibility)

        private(set) lazy var controller = MenuBarController(settings: self.settings, center: self.center) { [unowned self] in
            self.created += 1
            // Ends a runaway, so it fails the test instead of crashing the run.
            if self.created == 3 { self.settings.setEnabled(false) }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            self.whileCreating?()
            return item
        }

        init(enabled: Bool, center: NotificationCenter = .default) {
            _ = NSApplication.shared
            self.center = center
            let defaults = UserDefaults(suiteName: self.suite)!
            self.settings = MenuBarSettings(defaults: defaults)
            self.app = AppModel(defaults: defaults)
            self.settings.setEnabled(enabled)
            UserDefaults.standard.set(false, forKey: MenuBarItemInsertTests.savedVisibility)
            self.controller.install(app: self.app)
        }

        func finish() {
            self.settings.setEnabled(false)
            // A private center doesn't hear that change, and the item must not outlive the test.
            if self.center !== NotificationCenter.default {
                self.center.post(name: UserDefaults.didChangeNotification, object: nil)
            }
            UserDefaults.standard.set(self.saved, forKey: MenuBarItemInsertTests.savedVisibility)
            UserDefaults.standard.removePersistentDomain(forName: self.suite)
        }
    }

    @Test func turningItOnCreatesOneItem() {
        let harness = Harness(enabled: false)
        defer { harness.finish() }
        harness.controller.launch()
        #expect(harness.created == 0 && harness.controller.statusItem == nil)
        harness.settings.setEnabled(true)
        #expect(harness.created == 1)
        #expect(harness.controller.statusItem?.isVisible == true)
        harness.settings.setEnabled(false)
        #expect(harness.controller.statusItem == nil)
    }

    @Test func launchingWithItOnCreatesOneItem() {
        let harness = Harness(enabled: true)
        defer { harness.finish() }
        harness.controller.launch()
        #expect(harness.created == 1)
        #expect(harness.controller.statusItem?.isVisible == true)
    }

    @Test func turningItOffWhileTheItemIsCreatedRemovesIt() {
        let harness = Harness(enabled: true)
        defer { harness.finish() }
        harness.whileCreating = { [settings = harness.settings] in settings.setEnabled(false) }
        harness.controller.launch()
        #expect(harness.created == 1 && harness.controller.statusItem == nil)
    }

    /// The controller watches every defaults change for as long as the app runs, even with the item
    /// off, so its observer must not make a write on another thread wait for main. A write posts its
    /// change on the thread that made it; posting to a private center keeps other suites' observers out.
    @Test func aChangeOnAnotherThreadIsAppliedWithoutWaitingForMain() async {
        let center = NotificationCenter()
        let harness = Harness(enabled: false, center: center)
        defer { harness.finish() }
        harness.controller.launch()
        harness.settings.setEnabled(true)
        #expect(harness.created == 0)

        #expect(Self.postReturnsWhileMainIsBlocked(center))

        // Queued behind the controller's own hop to main.
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(harness.created == 1 && harness.controller.statusItem?.isVisible == true)
    }

    private static func postReturnsWhileMainIsBlocked(_ center: NotificationCenter) -> Bool {
        let posted = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            center.post(name: UserDefaults.didChangeNotification, object: nil)
            posted.signal()
        }
        return posted.wait(timeout: .now() + 10) == .success
    }
}
#endif
