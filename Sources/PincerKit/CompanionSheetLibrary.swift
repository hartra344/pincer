import CoreGraphics
import Foundation
import Observation

// SPIKE: where generated companion frames live once sliced. Drawing reads `CompanionFrameCache`
// (lock-protected, any thread); views observe `CompanionSheetLibrary.ready` to redraw when a sheet
// finishes loading.

/// Sliced frames by sheet digest, bounded (LRU). Each companion is 8 × 128² RGBA ≈ 512 KB.
public final class CompanionFrameCache: @unchecked Sendable {
    public static let shared = CompanionFrameCache()
    public static let maxSheets = 24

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

/// Loads companions from the disk cache or the Gateway and tells views when they're ready.
@MainActor
@Observable
public final class CompanionSheetLibrary {
    public static let shared = CompanionSheetLibrary()

    /// Digests whose frames are in `CompanionFrameCache`.
    public private(set) var ready: Set<String> = []
    /// Why a reference couldn't be loaded, by digest.
    public private(set) var failures: [String: String] = [:]
    @ObservationIgnored private var inFlight: Set<String> = []
    @ObservationIgnored let directory: URL

    public init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "PincerCompanions", directoryHint: .isDirectory)
    }

    func fileURL(_ digest: String) -> URL { self.directory.appending(path: "\(digest).png") }

    /// Keeps a sliced sheet: frames to memory now, a strip PNG to disk off-main.
    public func store(_ sheet: SlicedCompanionSheet, digest: String? = nil) async {
        let key = String((digest ?? sheet.digest).prefix(CompanionSheetReference.digestLength))
        CompanionFrameCache.shared.insert(sheet.frames, for: key)
        self.ready.insert(key)
        self.failures.removeValue(forKey: key)
        let url = self.fileURL(key), frames = sheet.frames, directory = self.directory
        await Task.detached(priority: .utility) {
            guard let data = CompanionSheetSlicer.stripPNG(frames) else { return }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }.value
    }

    /// Puts a candidate's frames in the drawing cache (not on disk) so the preview can animate it.
    /// Returns the digest to draw it with.
    public func preview(_ sheet: SlicedCompanionSheet) -> String? {
        guard sheet.isUsable else { return nil }
        let key = String(sheet.digest.prefix(CompanionSheetReference.digestLength))
        CompanionFrameCache.shared.insert(sheet.frames, for: key)
        return key
    }

    /// Makes `reference` ready: from memory, else the disk cache, else by downloading its sheet from
    /// the Gateway, checking its digest and slicing it. Safe to call repeatedly.
    public func ensure(_ reference: CompanionSheetReference, gateway: GatewayStore) async {
        let digest = reference.digest
        if CompanionFrameCache.shared.frames(for: digest) != nil {
            self.ready.insert(digest)
            return
        }
        guard self.inFlight.insert(digest).inserted else { return }
        defer { self.inFlight.remove(digest) }
        let url = self.fileURL(digest)
        let cached = await Task.detached(priority: .utility) { () -> [CGImage]? in
            (try? Data(contentsOf: url)).flatMap(CompanionSheetSlicer.frames(fromStrip:))
        }.value
        if let cached {
            CompanionFrameCache.shared.insert(cached, for: digest)
            self.ready.insert(digest)
            return
        }
        guard gateway.state.isConnected else { return }
        let ref = FileRef(name: "pincer-companion.png", artifactId: reference.artifactId, mimeType: "image/png")
        guard let data = await gateway.images.data(for: ref, sessionKey: reference.sessionKey) else {
            self.failures[digest] = "The sheet is no longer on the Gateway."
            return
        }
        let sliced = await Task.detached(priority: .utility) { CompanionSheetSlicer.slice(data) }.value
        guard sliced.digest.hasPrefix(digest) else {
            self.failures[digest] = "The Gateway's image doesn't match the synced companion."
            return
        }
        guard sliced.isUsable else {
            self.failures[digest] = "The synced sheet can't be sliced."
            return
        }
        await self.store(sliced, digest: digest)
    }

    #if DEBUG
    package func forget(_ digest: String) {
        CompanionFrameCache.shared.remove(digest)
        self.ready.remove(digest)
        try? FileManager.default.removeItem(at: self.fileURL(digest))
    }
    #endif
}
