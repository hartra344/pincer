import Foundation

/// One block of Pincer Settings (app-local preferences, never Gateway config).
public enum AppSettingsSection: String, CaseIterable, Hashable, Sendable {
    case gateways, you, launch, quickCapture, menuBar, appearance, avatars, colors, conversation, readAloud, dictation, location, webImages,
         sidebar, notifications, keyboardShortcuts, device, storage, spotlight, tips, help
    /// What Pincer reads from the Apple Health app, and for which Gateways (iPhone and iPad only; App Review 2.5.1).
    case appleHealth
}

/// Where Pincer Settings is shown: a tabbed window on the Mac, a list of pages on iPad and iPhone.
public enum AppSettingsPlatform: Hashable, Sendable, CaseIterable {
    case mac, pad, phone
}

/// A tab (macOS) or page (iOS) of Pincer Settings. Both platforms share these, in this order.
public enum AppSettingsPage: String, CaseIterable, Identifiable, Hashable, Sendable {
    case general, gateways, appearance, chats, notifications, privacy, appleHealth, shortcuts

    public var id: String { self.rawValue }

    public var title: String {
        switch self {
        case .general: L("General")
        case .gateways: L("Gateways")
        case .appearance: L("Appearance")
        case .chats: L("Chats")
        case .notifications: L("Notifications")
        case .privacy: L("Privacy")
        case .appleHealth: L("Apple Health")
        case .shortcuts: L("Keyboard Shortcuts")
        }
    }

    /// The macOS tab label: short enough that every tab fits the Settings window.
    public var tabTitle: String {
        self == .shortcuts ? L("Shortcuts") : self.title
    }

    public var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .gateways: "server.rack"
        case .appearance: "paintpalette"
        case .chats: "bubble.left.and.text.bubble.right"
        case .notifications: "bell.badge"
        case .privacy: "hand.raised"
        case .appleHealth: "heart"
        case .shortcuts: "keyboard"
        }
    }

    /// The pages on a platform. iPhone has no hardware-keyboard commands to rebind; the Mac app has no Apple Health.
    public static func pages(on platform: AppSettingsPlatform) -> [Self] {
        Self.allCases.filter { page in
            switch page {
            case .shortcuts: platform != .phone
            case .appleHealth: platform != .mac
            default: true
            }
        }
    }

    /// The page's sections on a platform, in order. Every section a platform has is on exactly one page.
    public func sections(on platform: AppSettingsPlatform) -> [AppSettingsSection] {
        let all: [AppSettingsSection] = switch self {
        case .general: [.you, .launch, .quickCapture, .menuBar, .storage, .spotlight, .tips, .help]
        case .gateways: [.gateways, .device]
        case .appearance: [.appearance, .avatars, .colors, .sidebar]
        case .chats: [.conversation, .readAloud, .dictation]
        case .notifications: [.notifications]
        case .privacy: [.location, .webImages]
        case .appleHealth: [.appleHealth]
        case .shortcuts: [.keyboardShortcuts]
        }
        return all.filter { Self.sections(on: platform).contains($0) }
    }

    /// Every section that exists on a platform. Launch at login, Quick Capture and the menu bar are Mac only;
    /// Apple Health is iPhone and iPad only.
    public static func sections(on platform: AppSettingsPlatform) -> Set<AppSettingsSection> {
        var sections = Set(AppSettingsSection.allCases)
        if platform != .mac { sections.subtract([.launch, .quickCapture, .menuBar]) }
        if platform == .mac { sections.remove(.appleHealth) }
        if platform == .phone { sections.remove(.keyboardShortcuts) }
        return sections
    }
}

/// A request to show Pincer Settings, optionally at a page (and, for Gateways, one Gateway).
/// Each request is new, so it never sticks.
public struct AppSettingsRoute: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let page: AppSettingsPage?
    public let gatewayId: UUID?

    public init(page: AppSettingsPage? = nil, gatewayId: UUID? = nil) {
        self.page = gatewayId == nil ? page : .gateways
        self.gatewayId = gatewayId
    }
}

extension AppModel {
    /// macOS: the Settings window reads this once to pick its tab, then clears it.
    public func takePendingAppSettingsPage() -> AppSettingsPage? {
        defer { self.pendingAppSettingsPage = nil }
        return self.pendingAppSettingsPage
    }

    /// Settings ▸ Gateways reads this once to pick the Gateway to edit, then clears it.
    public func takePendingAppSettingsGatewayId() -> UUID? {
        defer { self.pendingAppSettingsGatewayId = nil }
        return self.pendingAppSettingsGatewayId
    }
}

extension AppModel {
    /// The Gateway that Settings ▸ Gateways edits: the one picked there if it still exists, else the
    /// Gateway the window is on, else the first.
    public func gatewayForSettings(_ picked: UUID?) -> GatewayStore? {
        self.gateways.first { $0.id == picked }
            ?? self.gateways.first { $0.id == self.selectedGatewayId }
            ?? self.gateways.first
    }
}
