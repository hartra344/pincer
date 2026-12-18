import Foundation

// Generated companions: a companion drawn by the agent's own `image_generate` tool as one 4×2 sprite
// sheet, sliced locally into one frame per avatar state. Built-in critters stay the default.

/// One cell of a generated companion sheet, in sheet order (left to right, top to bottom).
public enum CompanionFrame: Int, CaseIterable, Sendable, Hashable, Codable {
    case idle, blink, thinking, talking, working, waiting, happy, error

    /// How the prompt describes the cell.
    var promptDescription: String {
        switch self {
        case .idle: "idle: standing relaxed, eyes open, neutral friendly face"
        case .blink: "blink: exactly the same pose and mouth as frame 1, eyes shut as two flat lines"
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
    /// Side of each frame the slicer makes by default, in pixels; `CompanionSheetCodec` re-slices
    /// smaller for storage.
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
        Every frame shows the same character with identical proportions, colors, outfit and size. Chibi proportions: a \
        big head and a compact body, so it reads in a small circle. Full body, facing the viewer, centered in its cell \
        with generous empty padding, feet on the same baseline in every cell.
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
