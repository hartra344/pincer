import Foundation

/// A top-level place in Gateway Settings (a sidebar row).
public enum SettingsDestination: Hashable, Codable, Sendable {
    case connection
    case overview
    /// Gateway health: status, channels, connected clients and restart.
    case health
    /// Approval History: past decisions on commands, plugins and system changes.
    case approvals
    /// Gateway Logs: a live tail of the Gateway's log file (`logs.tail`).
    case logs
    /// Command Policy: the exec approvals file (`exec.approvals.get/set`).
    case execPolicy
    /// Skills: discovered skills by state, ClawHub search and installs (`skills.*`).
    case skills
    /// Sessions: every session with previews, bulk archive/delete and branch tools (`sessions.*`).
    case sessions
    /// MCP Servers: the servers agents can call, with status, reconnect and OAuth sign-in (`mcp.*`).
    case mcpServers
    /// Usage & cost: tokens, spend and provider quotas.
    case usage
    /// Voice: the Gateway's text-to-speech provider and persona (`tts.*`).
    case voice
    /// Message Requests (was Pairing Requests): senders waiting to DM the agents on a pairing-policy channel.
    case pairing
    /// Channel Status: each channel account's connection, and start, stop, log out, reconnect and QR login.
    case channelStatus
    /// Operator Devices: operator devices paired with the Gateway and devices waiting to pair (`device.pair.*`).
    case devices
    /// Nodes: devices that run commands for agents (`node.list`).
    case nodes
    /// This Device: opt-in device mode, sharing only the data the user checks with this Gateway's agents (#1030).
    case deviceMode
    /// A curated page from `SettingsCatalog`, by id.
    case page(String)
    case plugins
    case allSettings
    case raw
}

/// A page pushed inside a destination.
public enum SettingsRoute: Hashable, Codable, Sendable {
    /// One object of the config, as a form.
    case object([String])
    /// A list of strings, edited row by row.
    case list([String])
    case plugin(String)
    /// One entry of Approval History, by approval id.
    case approval(String)
    /// One session's usage drill-down.
    case sessionUsage(key: String, agentId: String? = nil)
    /// One agent's command policy and allowlist, by agent id (`*` for all agents).
    case execAgent(String)
    /// One agent's identity, model, workspace, bindings and files (Agents & Models), by agent id.
    case agent(String)
    /// One workspace file of an agent (`agents.files.get/set`).
    case agentFile(agentId: String, name: String)
    /// One skill's detail on the Skills page, by skill key.
    case skill(String)
    /// ClawHub search on the Skills page.
    case clawHub
    /// One agent's tool catalog and effective policy (`tools.catalog/effective`), by agent id.
    case agentTools(String)
    /// One session's details and branch tools on the Sessions page, by session key.
    case sessionDetail(String)
    /// One MCP server's detail on the MCP Servers page, by server name.
    case mcpServer(String)
}

/// A sidebar page found by Gateway Settings search, shown above the matching settings.
public struct SettingsDestinationMatch: Identifiable, Hashable, Sendable {
    public let destination: SettingsDestination
    public let title: String
    public let symbol: String
    public let keywords: [String]

    public var id: String { self.title }
}

/// Where a setting lives in the UI: the sidebar row, the pages pushed on top, and the field.
public struct SettingsLocation: Hashable, Sendable {
    public let destination: SettingsDestination
    public let routes: [SettingsRoute]
    public let focus: [String]?

    public init(destination: SettingsDestination, routes: [SettingsRoute] = [], focus: [String]? = nil) {
        self.destination = destination
        self.routes = routes
        self.focus = focus
    }
}

/// A hand-arranged settings page. It only picks which parts of the config appear and how they
/// group: labels, help, validation and controls still come from the Gateway's schema, so a
/// setting behaves the same here as in All Settings.
public struct SettingsPage: Identifiable, Hashable, Sendable {
    public struct Section: Hashable, Sendable {
        public let title: String?
        public let footer: String?
        public let content: Content

        public init(_ title: String? = nil, footer: String? = nil, _ content: Content) {
            self.title = title
            self.footer = footer
            self.content = content
        }
    }

    public enum Content: Hashable, Sendable {
        /// The settings of one object, inline. Nested objects become links.
        case object([String])
        /// One row per entry of an object (channels, agents…), each opening its own page.
        case entries([String])
    }

    public let id: String
    public let title: String
    public let symbol: String
    public let sections: [Section]

    public init(id: String, title: String, symbol: String, sections: [Section]) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.sections = sections
    }

    /// Paths shown inline as sections, which their parent section shouldn't also link to.
    public var inlinePaths: Set<[String]> {
        Set(self.sections.compactMap { if case let .object(path) = $0.content { path } else { nil } })
    }

    /// Top-level config keys this page covers.
    public var roots: Set<String> {
        Set(self.sections.compactMap {
            switch $0.content {
            case let .object(path), let .entries(path): path.first
            }
        })
    }
}

public enum SettingsCatalog {
    /// The curated pages, in sidebar order. Sections whose path isn't in the Gateway's schema or
    /// config are hidden, and so is a page left with none.
    /// Agents & Models, which also lists the agents themselves (`agents.list`).
    public static let agentsPageId = "agents"

    public static let pages: [SettingsPage] = [
        SettingsPage(id: "gateway", title: "Gateway", symbol: "server.rack", sections: [
            .init(nil, .object(["gateway"])),
            .init("Authentication", .object(["gateway", "auth"])),
            .init("Reload", footer: "Hybrid applies what it can live and restarts the Gateway only when a change needs it.",
                  .object(["gateway", "reload"])),
        ]),
        SettingsPage(id: agentsPageId, title: "Agents & Models", symbol: "person.2", sections: [
            .init("Defaults", footer: "Every agent uses these unless it overrides them.", .object(["agents", "defaults"])),
            .init("Agents", .entries(["agents", "entries"])),
            .init("Models", .object(["models"])),
        ]),
        SettingsPage(id: "channels", title: "Channels", symbol: "bubble.left.and.bubble.right", sections: [
            .init(nil, footer: "Where your agents can be reached, and who can message them.", .entries(["channels"])),
        ]),
        SettingsPage(id: "sessions", title: "Sessions & Messages", symbol: "text.bubble", sections: [
            .init("Sessions", .object(["session"])),
            .init("Messages", .object(["messages"])),
        ]),
        SettingsPage(id: "tools", title: "Tools & Skills", symbol: "wrench.and.screwdriver", sections: [
            .init("Tools", .object(["tools"])),
            .init("Skills", .object(["skills"])),
        ]),
        SettingsPage(id: "automation", title: "Automation", symbol: "clock", sections: [
            .init("Heartbeat", footer: "Periodic check-ins where the agent looks for work on its own.",
                  .object(["agents", "defaults", "heartbeat"])),
            .init("Cron", .object(["cron"])),
            .init("Hooks", .object(["hooks"])),
        ]),
    ]

    public static func page(_ id: String) -> SettingsPage? { self.pages.first { $0.id == id } }

    /// Pages outside the config that search can find, with the words that find them.
    public static let searchableDestinations: [SettingsDestinationMatch] = [
        SettingsDestinationMatch(destination: .approvals, title: "Approval History", symbol: "checkmark.shield",
                                 keywords: ["approval history", "approvals", "audit", "log", "decisions"]),
        SettingsDestinationMatch(destination: .channelStatus, title: "Channel Status", symbol: "antenna.radiowaves.left.and.right",
                                 keywords: ["channel status", "channels", "reconnect", "log out", "logout", "log in",
                                            "login", "qr", "link", "whatsapp", "start", "stop", "probe", "connection"]),
        SettingsDestinationMatch(destination: .execPolicy, title: "Command Policy", symbol: "lock.shield",
                                 keywords: ["command policy", "exec", "allowlist", "always allow", "approval policy",
                                            "ask", "security"]),
        SettingsDestinationMatch(destination: .devices, title: "Operator Devices", symbol: "laptopcomputer.and.iphone",
                                 keywords: ["operator devices", "devices", "device pairing", "pair", "approve", "reject", "revoke", "remove",
                                            "fingerprint", "paired", "operators", "access"]),
        SettingsDestinationMatch(destination: .pairing, title: "Message Requests", symbol: "person.badge.key",
                                 keywords: ["message requests", "pairing requests", "pairing", "senders", "dm",
                                            "approve", "dismiss", "people"]),
        SettingsDestinationMatch(destination: .nodes, title: "Nodes", symbol: "cpu",
                                 keywords: ["nodes", "node", "paired nodes", "companion", "rename", "unpair"]),
        SettingsDestinationMatch(destination: .deviceMode, title: "This Device", symbol: "iphone.gen3.radiowaves.left.and.right",
                                 keywords: ["this device", "device mode", "share", "location", "calendar", "contacts",
                                            "reminders", "motion", "steps", "pedometer", "battery", "node"]
                                     + (DeviceCapability.health.isSupported
                                         ? ["apple health", "health", "sleep", "heart rate", "workouts"] : [])),
        SettingsDestinationMatch(destination: .skills, title: "Skills", symbol: "wand.and.stars",
                                 keywords: ["skills", "clawhub", "install skill", "skill", "tools", "api key"]),
        SettingsDestinationMatch(destination: .mcpServers, title: "MCP Servers", symbol: "point.3.connected.trianglepath.dotted",
                                 keywords: ["mcp", "model context protocol", "servers", "oauth", "sign in", "tools", "stdio",
                                            "http", "sse"]),
        SettingsDestinationMatch(destination: .voice, title: "Voice", symbol: "speaker.wave.2",
                                 keywords: ["voice", "read aloud", "tts", "text to speech", "speech", "speak", "elevenlabs",
                                            "openai", "persona", "provider", "listen"]),
        SettingsDestinationMatch(destination: .sessions, title: "Sessions", symbol: "rectangle.stack",
                                 keywords: ["sessions", "manage sessions", "archive", "archived", "delete session",
                                            "branches", "branch", "rewind", "recover", "chats"]),
    ]

    /// The pages whose title or keywords contain every word of `query`.
    public static func destinations(matching query: String) -> [SettingsDestinationMatch] {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return [] }
        return self.searchableDestinations.filter { match in
            let haystack = ([match.title] + match.keywords).joined(separator: " ").lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }
    }

    /// Where a setting (or an issue about it) is shown: on a curated page when one covers it,
    /// then under Plugins, otherwise in All Settings.
    public static func location(for path: [String], pages: [SettingsPage] = SettingsCatalog.pages) -> SettingsLocation {
        // Values inside lists are edited with their list.
        let path = path.firstIndex { Int($0) != nil }.map { Array(path.prefix($0)) } ?? path
        guard !path.isEmpty else { return SettingsLocation(destination: .overview) }
        let parent = Array(path.dropLast())
        var best: (length: Int, location: SettingsLocation)?
        for page in pages {
            for section in page.sections {
                let location: SettingsLocation
                let length: Int
                switch section.content {
                case let .object(root):
                    guard parent.starts(with: root) else { continue }
                    location = SettingsLocation(destination: .page(page.id),
                                                routes: self.objectRoutes(from: root, to: parent), focus: path)
                    length = root.count
                case let .entries(root):
                    guard parent.count >= root.count, parent.starts(with: root) else { continue }
                    location = SettingsLocation(destination: .page(page.id),
                                                routes: self.objectRoutes(from: root, to: parent), focus: path)
                    length = root.count
                }
                // A section inlined on its own page beats a link to it from its parent.
                if length > (best?.length ?? -1) { best = (length, location) }
            }
        }
        if let best { return best.location }
        if path.count >= 3, path[0] == "plugins", path[1] == "entries" {
            let config = ["plugins", "entries", path[2], "config"]
            let routes = [SettingsRoute.plugin(path[2])]
                + (parent.count > config.count && parent.starts(with: config) ? self.objectRoutes(from: config, to: parent) : [])
            return SettingsLocation(destination: .plugins, routes: routes, focus: path)
        }
        return SettingsLocation(destination: .allSettings, routes: self.objectRoutes(from: [], to: parent), focus: path)
    }

    /// One pushed page per object between `root` (shown already) and `target`.
    static func objectRoutes(from root: [String], to target: [String]) -> [SettingsRoute] {
        guard target.count > root.count else { return [] }
        return (root.count + 1...target.count).map { .object(Array(target.prefix($0))) }
    }
}
