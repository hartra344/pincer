import CoreGraphics
import Foundation
import Observation

// Drawing reads `CompanionFrameCache` (lock-protected, any thread); views observe
// `CompanionSheetLibrary.ready` to redraw when a companion finishes loading.

/// Decoded frames by companion digest, bounded (LRU). Each companion is 8 × 72² RGBA ≈ 166 KB.
public final class CompanionFrameCache: @unchecked Sendable {
    public static let shared = CompanionFrameCache()
    public static let maxSheets = 32

    private let lock = NSLock()
    private var frames: [String: [CGImage]] = [:]
    private var order: [String] = []

    public func frames(for digest: String) -> [CGImage]? {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let found = self.frames[digest] else { return nil }
        if self.order.last != digest {
            self.order.removeAll { $0 == digest }
            self.order.append(digest)
        }
        return found
    }

    func insert(_ frames: [CGImage], for digest: String) {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.frames[digest] = frames
        self.order.removeAll { $0 == digest }
        self.order.append(digest)
        while self.order.count > Self.maxSheets {
            self.frames.removeValue(forKey: self.order.removeFirst())
        }
    }

    func remove(_ digest: String) {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.frames.removeValue(forKey: digest)
        self.order.removeAll { $0 == digest }
    }
}

/// Makes companions drawable: decoded frames in `CompanionFrameCache`, the encoded companion on
/// disk (Caches) so later launches don't wait for the Gateway, and `users.prefs` as the source.
@MainActor
@Observable
public final class CompanionSheetLibrary {
    public static let shared = CompanionSheetLibrary()

    /// Digests whose frames are in `CompanionFrameCache`.
    public private(set) var ready: Set<String> = []
    /// Why a companion couldn't be loaded, by digest.
    public private(set) var failures: [String: String] = [:]
    @ObservationIgnored private var inFlight: Set<String> = []
    @ObservationIgnored let directory: URL

    public init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "PincerCompanions", directoryHint: .isDirectory)
    }

    func fileURL(_ digest: String) -> URL { self.directory.appending(path: "\(digest).pcs") }

    /// Shows frames under `digest` without keeping them on disk, for the generator's preview.
    public func preview(_ frames: [CGImage], digest: String) {
        CompanionFrameCache.shared.insert(frames, for: digest)
    }

    /// Keeps an encoded companion: frames in memory now, the encoding on disk off-main.
    public func store(_ encoded: Data, frames: [CGImage], digest: String) async {
        CompanionFrameCache.shared.insert(frames, for: digest)
        self.ready.insert(digest)
        self.failures.removeValue(forKey: digest)
        let url = self.fileURL(digest), directory = self.directory
        await Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? encoded.write(to: url, options: .atomic)
        }.value
    }

    /// Makes `manifest` ready: from memory, else the disk cache, else `users.prefs` (joined, digest
    /// checked, decoded off-main). Safe to call repeatedly; concurrent calls for one digest share the work.
    public func ensure(_ manifest: CompanionManifest, gateway: GatewayStore) async {
        let digest = manifest.digest
        if CompanionFrameCache.shared.frames(for: digest) != nil {
            self.ready.insert(digest)
            return
        }
        guard self.inFlight.insert(digest).inserted else { return }
        defer { self.inFlight.remove(digest) }
        let url = self.fileURL(digest)
        let cached = await Task.detached(priority: .utility) { () -> [CGImage]? in
            guard let data = try? Data(contentsOf: url), CompanionSheetCodec.digest(of: data) == digest else { return nil }
            return CompanionSheetCodec.decode(data)
        }.value
        if let cached {
            CompanionFrameCache.shared.insert(cached, for: digest)
            self.ready.insert(digest)
            self.failures.removeValue(forKey: digest)
            return
        }
        guard gateway.state.isConnected else { return }
        let keys = CompanionStore.dataKeys(manifest)
        guard let result = try? await gateway.connection.request("users.prefs.get", ["keys": .array(keys.map(JSONValue.string))], timeout: 30),
              result["status"]?.string == "ok" else { return }
        let parts = keys.compactMap { result["entries"]?[$0]?.string }
        let decoded = await Task.detached(priority: .utility) { () -> (Data, [CGImage])? in
            guard let data = CompanionStore.join(parts, manifest: manifest), let frames = CompanionSheetCodec.decode(data) else { return nil }
            return (data, frames)
        }.value
        guard let (data, frames) = decoded else {
            self.failures[digest] = L("This companion's image is missing or damaged on the Gateway.")
            return
        }
        await self.store(data, frames: frames, digest: digest)
    }

    #if DEBUG
    package func forget(_ digest: String) {
        CompanionFrameCache.shared.remove(digest)
        self.ready.remove(digest)
        self.failures.removeValue(forKey: digest)
        try? FileManager.default.removeItem(at: self.fileURL(digest))
    }
    #endif
}
