import CoreGraphics
import Foundation

/// Why a generated companion couldn't be saved.
public enum CompanionSaveError: Error, LocalizedError, Equatable, Sendable {
    case notConnected
    case tooLarge
    /// The Gateway's per-user preference limit (128 values) is reached.
    case prefsFull
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notConnected: L("Connect to the Gateway first.")
        case .tooLarge: L("This sheet is too detailed to sync. Try Regenerate.")
        case .prefsFull: L("Your Gateway preferences are full. Remove a custom companion to make room.")
        case let .failed(message): message
        }
    }
}

extension GatewayStore {
    /// The agent's generated companion, if it has one (whether or not its frames have loaded).
    public func companion(for agentId: String) -> CompanionManifest? {
        self.companionChoices[agentId].flatMap(CompanionManifest.init(encoded:))
    }

    /// The digest to draw for the agent's companion: only once its frames are loaded, so the
    /// built-in creature shows until then. Reads only; loading starts when the choices change.
    public func companionDigest(for agentId: String) -> String? {
        guard let digest = self.companion(for: agentId)?.digest, CompanionSheetLibrary.shared.ready.contains(digest) else { return nil }
        return digest
    }

    /// Loads every companion this Gateway's agents use: from memory, disk or `users.prefs`.
    func loadCompanions() {
        let manifests = Set(self.companionChoices.values.compactMap(CompanionManifest.init(encoded:)))
        guard !manifests.isEmpty else { return }
        let library = CompanionSheetLibrary.shared
        Task {
            for manifest in manifests where !library.ready.contains(manifest.digest) {
                await library.ensure(manifest, gateway: self)
            }
        }
    }

    /// Saves an encoded companion as the agent's, on every device: its values first, then the
    /// manifest pointing at them, then the previous companion's values if nothing else uses them.
    public func saveCompanion(_ encoded: Data, frames: [CGImage], for agentId: String) async throws {
        guard self.state.isConnected else { throw CompanionSaveError.notConnected }
        guard let manifest = CompanionManifest(for: encoded) else { throw CompanionSaveError.tooLarge }
        let parts = CompanionStore.parts(of: encoded)
        var entries: [String: JSONValue] = [:]
        for (i, part) in parts.enumerated() { entries[CompanionStore.dataKey(digest: manifest.digest, part: i)] = .string(part) }
        do {
            let result = try await self.connection.request("users.prefs.set", ["entries": .object(entries)], timeout: 30)
            guard result["status"]?.string == "ok" else { throw CompanionSaveError.failed(L("The Gateway didn't store the companion.")) }
        } catch let error as GatewayError {
            if case let .rpc(_, message, details) = error,
               details?["code"]?.string == "USER_PREFS_LIMIT_EXCEEDED" || message.contains("profile limit") {
                throw CompanionSaveError.prefsFull
            }
            throw CompanionSaveError.failed(error.localizedDescription)
        }
        await CompanionSheetLibrary.shared.store(encoded, frames: frames, digest: manifest.digest)
        let previous = self.companionChoices
        self.companionChoices[agentId] = manifest.encoded
        await self.push(self.syncedMap(CompanionStore.manifestKey), agentId, manifest.encoded)
        await self.collectCompanionData(previous: previous)
    }

    /// Goes back to the built-in creature on every device.
    public func removeCompanion(for agentId: String) {
        guard self.companionChoices[agentId] != nil else { return }
        let previous = self.companionChoices
        self.companionChoices[agentId] = nil
        Task {
            await self.push(self.syncedMap(CompanionStore.manifestKey), agentId, nil)
            await self.collectCompanionData(previous: previous)
        }
    }

    /// Deletes the values of companions `previous` used that no agent uses now.
    func collectCompanionData(previous: [String: String]) async {
        let live = Set(self.companionChoices.values.compactMap { CompanionManifest(encoded: $0)?.digest })
        let gone = Set(previous.values.compactMap(CompanionManifest.init(encoded:))).filter { !live.contains($0.digest) }
        let keys = gone.flatMap(CompanionStore.dataKeys)
        guard !keys.isEmpty, self.state.isConnected else { return }
        var entries: [String: JSONValue] = [:]
        for key in keys { entries[key] = .null }
        _ = try? await self.connection.request("users.prefs.set", ["entries": .object(entries)], timeout: 30)
    }
}
