import CoreGraphics
import Foundation
import Observation

/// Generates a companion through the agent's own `image_generate` tool, with no new Gateway methods:
/// a dedicated chat (`sessions.create` with a `key`), `chat.send`, then `artifacts.list`
/// (`messageRole: "assistant"`) until a new image appears, fetched with `artifacts.download`.
/// Upstream runs `image_generate` in the background and posts the image in a later completion turn,
/// so the run `chat.send` starts usually ends before the image exists.
///
/// The chat is only the way in: Use stores the companion itself in `users.prefs`
/// (`GatewayStore.saveCompanion`), so nothing later depends on the chat or its attachment.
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
    /// The sliced sheet (issues, background) of the current candidate.
    public private(set) var sheet: SlicedCompanionSheet?
    /// What Use stores: the encoded companion and its decoded frames, exactly as other devices will see it.
    public private(set) var encoded: Data?
    public private(set) var frames: [CGImage] = []
    /// The digest the preview draws with.
    public private(set) var previewDigest: String?
    /// Seconds from send to image.
    public private(set) var elapsed: TimeInterval?
    public private(set) var isSaving = false
    public private(set) var saveError: String?
    @ObservationIgnored public var timeout: TimeInterval = 300
    /// Fallback when no event arrives; events from the companion chat wake the wait at once.
    @ObservationIgnored public var pollInterval: Duration = .seconds(10)

    public var sessionKey: String { CompanionStore.sessionKey(for: self.agentId) }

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
        guard let gateway, gateway.state.isConnected else { return self.fail(L("Connect to the Gateway first.")) }
        self.phase = .sending
        self.sheet = nil
        self.encoded = nil
        self.frames = []
        self.previewDigest = nil
        self.elapsed = nil
        self.saveError = nil
        let started = Date()
        let key = self.sessionKey
        let wake = Wake()
        let tap = gateway.addEventTap { event in
            let payload = event.payload
            let eventKey = payload["sessionKey"]?.text ?? payload["key"]?.text ?? payload["session"]?["key"]?.text
            guard eventKey == key else { return }
            if event.name == "chat", let id = wake.runId, payload["runId"]?.text == id,
               let state = payload["state"]?.string, ["final", "error", "aborted"].contains(state) {
                wake.runEnd = (state, payload["errorMessage"]?.text)
            }
            wake.signal()
        }
        defer { gateway.removeEventTap(tap) }
        do {
            if gateway.sessions[key] == nil {
                // Upstream `sessions.create` takes an explicit `key`; an existing one is patched, not reset.
                _ = try? await gateway.connection.request(
                    "sessions.create", ["key": .string(key), "agentId": .string(self.agentId), "label": .string(L("Companion sheets"))],
                    timeout: 30)
            }
            let before = try await self.listImages(key)
            let params = ChatSendRequest.params(
                sessionKey: key, agentId: self.agentId,
                message: CompanionSheetPrompt.chatMessage(description: description, renderStyle: renderStyle),
                idempotencyKey: UUID().uuidString.lowercased(), attachments: [])
            let sent = try await gateway.connection.request("chat.send", .object(params), timeout: 60)
            wake.runId = sent["runId"]?.text
            self.phase = .waiting
            var found: String?
            var checkedRunEnd = false
            while found == nil {
                guard Date().timeIntervalSince(started) < self.timeout else {
                    return self.fail(L("No image arrived. Check the agent has an image generation model set up."))
                }
                await wake.wait(upTo: self.pollInterval)
                try Task.checkCancellation()
                found = try await self.listImages(key).first { !before.contains($0) }
                if found == nil, !checkedRunEnd, let end = wake.runEnd {
                    checkedRunEnd = true
                    if end.state != "final" {
                        return self.fail(end.message ?? L("The agent's run stopped before it made an image."))
                    }
                    if let problem = await self.toolProblem(key) { return self.fail(problem) }
                }
            }
            guard let artifactId = found else { return }
            self.phase = .slicing
            let ref = FileRef(name: "pincer-companion.png", artifactId: artifactId, mimeType: "image/png")
            guard let data = await gateway.images.data(for: ref, sessionKey: key) else {
                return self.fail(L("The image couldn't be downloaded."))
            }
            let result = await Task.detached(priority: .userInitiated) { () -> (SlicedCompanionSheet, (encoded: Data, frames: [CGImage])?) in
                let sliced = CompanionSheetSlicer.slice(data)
                return (sliced, sliced.isUsable ? CompanionSheetCodec.encode(sheet: data) : nil)
            }.value
            try Task.checkCancellation()
            self.elapsed = Date().timeIntervalSince(started)
            self.sheet = result.0
            guard result.0.isUsable else {
                return self.fail(result.0.issues.first(where: \.blocking)?.detail ?? L("The sheet couldn't be sliced."))
            }
            guard let packed = result.1 else { return self.fail(CompanionSaveError.tooLarge.localizedDescription) }
            let digest = CompanionSheetCodec.digest(of: packed.encoded)
            self.encoded = packed.encoded
            self.frames = packed.frames
            CompanionSheetLibrary.shared.preview(packed.frames, digest: digest)
            self.previewDigest = digest
            self.phase = .ready
        } catch is CancellationError {
            self.phase = .idle
        } catch {
            self.fail(error.localizedDescription)
        }
    }

    /// Saves the previewed companion as the agent's on every device.
    @discardableResult
    public func use() async -> Bool {
        guard let gateway, let encoded, !self.frames.isEmpty, !self.isSaving else { return false }
        self.isSaving = true
        defer { self.isSaving = false }
        do {
            try await gateway.saveCompanion(encoded, frames: self.frames, for: self.agentId)
            self.saveError = nil
            return true
        } catch {
            self.saveError = error.localizedDescription
            return false
        }
    }

    /// Image artifact ids the assistant has sent in the companion chat. `type: "image"` isn't passed:
    /// upstream then caps the page at 4.
    func listImages(_ key: String) async throws -> Set<String> {
        guard let gateway else { return [] }
        let value = try await gateway.connection.request(
            "artifacts.list", ["sessionKey": .string(key), "agentId": .string(self.agentId), "messageRole": "assistant"], timeout: 30)
        return Set(SessionFilesParser.artifacts(value).items.filter { $0.type == "image" }.map(\.id))
    }

    /// After the run ends without an image: why, if the agent never started `image_generate` or the
    /// tool failed. Nil when the tool was started (its image is still on the way).
    func toolProblem(_ key: String) async -> String? {
        guard let gateway,
              let history = try? await gateway.connection.request("chat.history", ["sessionKey": .string(key), "limit": 20], timeout: 30)
        else { return nil }
        return Self.toolProblem(in: history["messages"]?.array ?? [])
    }

    nonisolated static func toolProblem(in messages: [JSONValue]) -> String? {
        guard let lastUser = messages.lastIndex(where: { $0["role"]?.string == "user" }) else { return nil }
        let turn = messages[(lastUser + 1)...]
        var called = false, reply: String?
        for message in turn {
            let blocks = (message["content"]?.array ?? []).compactMap(ContentBlock.parse)
            for block in blocks {
                if case let .toolCall(_, name, _) = block, name == "image_generate" { called = true }
                if case let .text(text) = block, message["role"]?.string == "assistant" { reply = text }
            }
            if message["role"]?.string == "toolResult", message["toolName"]?.string == "image_generate",
               message["isError"]?.bool == true {
                let text = blocks.compactMap { if case let .text(text) = $0 { text } else { nil } }.joined(separator: " ")
                return L("Image generation failed: \(text.isEmpty ? L("no details") : String(text.prefix(300)))")
            }
        }
        if called { return nil }
        return reply.map { L("The agent didn't generate an image: \(String($0.prefix(300)))") }
            ?? L("The agent didn't generate an image.")
    }

    private func fail(_ message: String) {
        self.phase = .failed(message)
    }

    /// Wakes a waiting loop early (one pending signal is kept), and tracks the run it's waiting on.
    @MainActor
    final class Wake {
        var runId: String?
        var runEnd: (state: String, message: String?)?
        private var continuation: CheckedContinuation<Void, Never>?
        private var pending = false

        func signal() {
            if let continuation {
                self.continuation = nil
                continuation.resume()
            } else {
                self.pending = true
            }
        }

        func wait(upTo timeout: Duration) async {
            if self.pending {
                self.pending = false
                return
            }
            let timer = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.signal()
            }
            await withTaskCancellationHandler {
                await withCheckedContinuation { self.continuation = $0 }
            } onCancel: {
                Task { @MainActor [weak self] in self?.signal() }
            }
            self.pending = false
            timer.cancel()
        }
    }
}
