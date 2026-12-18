import Foundation

// SPIKE (AI-generated companions): a companion drawn by the agent's own `image_generate` tool as one
// 4×2 sprite sheet, sliced locally into one frame per avatar state. Built-in critters stay the default.

/// One cell of a generated companion sheet, in sheet order (left to right, top to bottom).
public enum CompanionFrame: Int, CaseIterable, Sendable, Hashable, Codable {
    case idle, blink, thinking, talking, working, waiting, happy, error

    /// How the prompt describes the cell.
    var promptDescription: String {
        switch self {
        case .idle: "idle: standing relaxed, eyes open, neutral friendly face"
        case .blink: "blink: exactly the same pose as frame 1 but with the eyes closed"
        case .thinking: "thinking: looking up, one hand on the chin, curious"
        case .talking: "talking: mouth open mid-word, cheerful"
        case .working: "working: focused, determined look, leaning forward slightly"
        case .waiting: "waiting: one arm raised high, waving to get attention"
        case .happy: "happy: eyes closed in happy arcs, big smile, both arms up"
        case .error: "worried: frowning, eyes looking down, shoulders slumped"
        }
    }
}

/// The fixed sheet layout the prompt asks for and the slicer expects.
public enum CompanionSheetLayout {
    public static let columns = 4
    public static let rows = 2
    /// The size requested from `image_generate` (OpenAI's GPT Image sizes include it); cells come out 384×512.
    public static let requestedSize = "1536x1024"
    /// Side of each normalized frame Pincer keeps, in pixels. 128 covers a 64pt avatar at 2x.
    public static let frameSide = 128
}

/// Builds the request Pincer sends to the agent in the companion's dedicated chat.
public enum CompanionSheetPrompt {
    /// The longest description kept; the rest of the prompt is fixed.
    public static let maxDescriptionLength = 280

    /// The image prompt: the user's description inside a fixed layout and style contract.
    public static func imagePrompt(description: String, renderStyle: AvatarRenderStyle) -> String {
        let subject = self.clean(description)
        let style = switch renderStyle {
        case .pixel: "chunky retro pixel art with a small limited palette and crisp, unblurred edges"
        case .plush: "a soft, cute plush toy look with simple rounded shapes and gentle shading"
        }
        let frames = CompanionFrame.allCases.map { "\($0.rawValue + 1). \($0.promptDescription)" }.joined(separator: "\n")
        return """
        A sprite sheet of one original cute companion character: \(subject).
        Layout: exactly \(CompanionSheetLayout.columns) columns and \(CompanionSheetLayout.rows) rows of equal cells, \
        \(CompanionFrame.allCases.count) frames, read left to right then top to bottom:
        \(frames)
        Every frame shows the same character with identical proportions, colors, outfit and size. Full body, facing the \
        viewer, centered in its cell with generous empty padding, feet on the same baseline in every cell.
        Style: \(style). A simple, bold silhouette that still reads at 24 pixels.
        Background: transparent. If transparency isn't available, one flat, uniform pure white background everywhere.
        No grid lines, borders, frame numbers, labels, text, speech or thought bubbles, props, scenery or ground shadows.
        """
    }

    /// The chat message: asks the agent to run `image_generate` once with fixed arguments.
    public static func chatMessage(description: String, renderStyle: AvatarRenderStyle) -> String {
        let args: JSONValue = [
            "prompt": .string(self.imagePrompt(description: description, renderStyle: renderStyle)),
            "size": .string(CompanionSheetLayout.requestedSize),
            "background": "transparent",
            "outputFormat": "png",
            "count": 1,
            "filename": "pincer-companion.png",
        ]
        let json = ContentBlock.prettyJSON(args) ?? "{}"
        return """
        Pincer companion sheet request. Call the image_generate tool exactly once with these arguments and send me the \
        resulting image. Don't change the prompt and don't add any other text.

        \(json)
        """
    }

    static func clean(_ description: String) -> String {
        let flat = description.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let short = String(flat.prefix(self.maxDescriptionLength))
        return short.isEmpty ? "a small friendly round creature" : short
    }
}

/// What Pincer syncs for a generated companion: where its sheet lives on the Gateway and a digest of
/// the sheet's bytes, so another device fetches the same image, verifies it and caches its frames.
/// Stored in the agent's `users.prefs` avatar map (`pincer.avatars`) under `entry(for:)`.
public struct CompanionSheetReference: Hashable, Sendable {
    public static let version = "c1"
    /// Avatar map entries `sheet@<agentId>` hold a reference. Agent ids can't contain `@`.
    public static let entryPrefix = "sheet@"
    /// Upper bound on one encoded reference, so a few agents' references fit the Gateway's 4 KiB value cap.
    public static let maxEncodedBytes = 512
    /// Hex characters of SHA-256 kept: enough to tell sheets apart, short enough for the prefs budget.
    public static let digestLength = 32

    public var digest: String
    public var sessionKey: String
    public var artifactId: String

    public init?(digest: String, sessionKey: String, artifactId: String) {
        let digest = String(digest.lowercased().prefix(Self.digestLength))
        guard digest.count == Self.digestLength, digest.allSatisfy(\.isHexDigit),
              !sessionKey.isEmpty, !artifactId.isEmpty,
              !sessionKey.contains("|"), !artifactId.contains("|") else { return nil }
        self.digest = digest
        self.sessionKey = sessionKey
        self.artifactId = artifactId
        guard self.encoded.utf8.count <= Self.maxEncodedBytes else { return nil }
    }

    public init?(encoded: String) {
        let parts = encoded.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, parts[0] == Self.version, encoded.utf8.count <= Self.maxEncodedBytes else { return nil }
        self.init(digest: parts[1], sessionKey: parts[2], artifactId: parts[3])
    }

    public var encoded: String { [Self.version, self.digest, self.sessionKey, self.artifactId].joined(separator: "|") }

    public static func entry(for agentId: String) -> String { self.entryPrefix + agentId }

    public static func agentId(fromEntry entry: String) -> String? {
        entry.hasPrefix(self.entryPrefix) ? String(entry.dropFirst(self.entryPrefix.count)) : nil
    }

    /// The dedicated chat a companion is generated in: one per agent, so its sheets never land in
    /// a working chat and their artifact ids stay put.
    public static func sessionKey(for agentId: String) -> String { "agent:\(agentId):pincer-companion" }
}

extension CompanionFrame {
    /// The frame a pose shows on a generated sheet.
    public static func `for`(_ state: AvatarState, pose: AvatarPose) -> CompanionFrame {
        switch state {
        case .idle: pose.eyes == .closed ? .blink : .idle
        case .thinking: .thinking
        // Flaps between talking and idle with the tapping arm, so a reply looks like speech.
        case .streaming: pose.rightArm == .tap ? .talking : .idle
        case .tool: pose.eyes == .closed ? .blink : .working
        case .awaitingApproval: .waiting
        case .success: .happy
        case .error: .error
        case .compacting: .blink
        }
    }
}
