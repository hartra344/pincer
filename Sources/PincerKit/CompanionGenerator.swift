import Foundation
import Observation

// SPIKE: generates a companion sheet through the agent's own `image_generate` tool. No new Gateway
// methods: a dedicated chat (`sessions.create` with a `key`), `chat.send`, then `artifacts.list`
// (`messageRole: "assistant"`) until a new image appears, fetched with `artifacts.download`.
// Upstream runs `image_generate` in the background and posts the image in a later completion turn,
// so the run that `chat.send` starts usually ends before the image exists.

@MainActor
@Observable
public final class CompanionGenerator {
    public enum Phase: Equatable, Sendable {
        case idle, sending, waiting, slicing, ready
        case failed(String)
    }

    public let agentId: String
    @ObservationIgnored weak var gateway: GatewayStore?
    public private(set) var phase = Phase.idle
    public private(set) var sheet: SlicedCompanionSheet?
    /// Where the current sheet came from.
    public private(set) var artifactId: String?
    /// Seconds from send to image, for the findings.
    public private(set) var elapsed: TimeInterval?
    @ObservationIgnored public var timeout: TimeInterval = 300
    @ObservationIgnored public var pollInterval: Duration = .seconds(3)

    public var sessionKey: String { CompanionSheetReference.sessionKey(for: self.agentId) }

    public init(agentId: String, gateway: GatewayStore) {
        self.agentId = agentId
        self.gateway = gateway
    }

    public var isBusy: Bool {
        switch self.phase {
        case .sending, .waiting, .slicing: true
        default: false
        }
    }

    public func generate(description: String, renderStyle: AvatarRenderStyle) async {
        guard !self.isBusy else { return }
        guard let gateway, gateway.state.isConnected else { return self.fail("Connect to the Gateway first.") }
        self.phase = .sending
        self.sheet = nil
        self.artifactId = nil
        self.elapsed = nil
        let started = Date()
        let key = self.sessionKey
        do {
            if gateway.sessions[key] == nil {
                // Upstream `sessions.create` takes an explicit `key`; an existing one just answers again.
                _ = try? await gateway.connection.request(
                    "sessions.create", ["key": .string(key), "agentId": .string(self.agentId), "label": "Companion sheets"], timeout: 30)
            }
            let before = try await self.listImages(key)
            let params = ChatSendRequest.params(
                sessionKey: key, agentId: self.agentId,
                message: CompanionSheetPrompt.chatMessage(description: description, renderStyle: renderStyle),
                idempotencyKey: UUID().uuidString.lowercased(), attachments: [])
            _ = try await gateway.connection.request("chat.send", .object(params), timeout: 60)
            self.phase = .waiting
            var found: String?
            while found == nil {
                guard Date().timeIntervalSince(started) < self.timeout else {
                    return self.fail("No image arrived. Check the agent has an image generation model set up.")
                }
                try await Task.sleep(for: self.pollInterval)
                found = try await self.listImages(key).first { !before.contains($0) }
            }
            guard let artifactId = found else { return }
            self.phase = .slicing
            let ref = FileRef(name: "pincer-companion.png", artifactId: artifactId, mimeType: "image/png")
            guard let data = await gateway.images.data(for: ref, sessionKey: key) else {
                return self.fail("The image couldn't be downloaded.")
            }
            let sliced = await Task.detached(priority: .userInitiated) { CompanionSheetSlicer.slice(data) }.value
            self.elapsed = Date().timeIntervalSince(started)
            self.sheet = sliced
            self.artifactId = artifactId
            self.phase = sliced.isUsable ? .ready
                : .failed(sliced.issues.first(where: \.blocking)?.detail ?? "The sheet couldn't be sliced.")
        } catch is CancellationError {
            self.phase = .idle
        } catch {
            self.fail(error.localizedDescription)
        }
    }

    /// Saves the previewed sheet as the agent's companion on every device.
    @discardableResult
    public func use() async -> Bool {
        guard let gateway, let sheet, sheet.isUsable, let artifactId,
              let reference = CompanionSheetReference(digest: sheet.digest, sessionKey: self.sessionKey, artifactId: artifactId)
        else { return false }
        await CompanionSheetLibrary.shared.store(sheet)
        gateway.setCompanionSheet(reference, for: self.agentId)
        return true
    }

    /// Image artifact ids the assistant has sent in the companion chat (newest page first upstream).
    func listImages(_ key: String) async throws -> Set<String> {
        guard let gateway else { return [] }
        let value = try await gateway.connection.request(
            "artifacts.list", ["sessionKey": .string(key), "agentId": .string(self.agentId), "messageRole": "assistant"], timeout: 30)
        return Set(SessionFilesParser.artifacts(value).items.filter { $0.type == "image" }.map(\.id))
    }

    private func fail(_ message: String) {
        self.phase = .failed(message)
    }
}
