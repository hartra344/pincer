import Foundation

/// Where generated companions live: entirely in the user's `users.prefs`, so nothing depends on the
/// chat that generated them (compacting, resetting or deleting it can't break a companion).
///
/// - `pincer.companions` (a synced map): agent id → `CompanionManifest`.
/// - `pincer.companion.<digest>.<n>`: the encoded companion (`CompanionSheetCodec`), base64, split in
///   up to `maxParts` values under the Gateway's 4 KiB value cap. Content-addressed and never edited:
///   written before the manifest points at them, deleted once no agent does.
public enum CompanionStore {
    public static let manifestKey = "pincer.companions"
    static let dataPrefix = "pincer.companion."
    /// Hex characters of SHA-256 naming an encoded companion.
    public static let digestLength = 16
    /// Base64 characters per value; with its quotes, well under the 4 KiB cap.
    public static let partLength = 4000
    /// Values per companion. The Gateway keeps at most 128 values per user, so this keeps several
    /// companions affordable next to Pincer's other preferences.
    public static let maxParts = 6

    public static func dataKey(digest: String, part: Int) -> String { "\(self.dataPrefix)\(digest).\(part)" }

    public static func dataKeys(_ manifest: CompanionManifest) -> [String] {
        (0..<manifest.parts).map { self.dataKey(digest: manifest.digest, part: $0) }
    }

    /// The encoded companion as `users.prefs` values.
    public static func parts(of encoded: Data) -> [String] {
        let base64 = Array(encoded.base64EncodedString())
        return stride(from: 0, to: base64.count, by: self.partLength).map {
            String(base64[$0..<min($0 + self.partLength, base64.count)])
        }
    }

    /// Joins the values back and checks them against the manifest's digest.
    public static func join(_ parts: [String], manifest: CompanionManifest) -> Data? {
        guard parts.count == manifest.parts, let data = Data(base64Encoded: parts.joined()),
              CompanionSheetCodec.digest(of: data) == manifest.digest else { return nil }
        return data
    }

    /// The dedicated chat a companion is generated in: one per agent, so sheets never land in a
    /// working chat. Only used while generating; hidden from the sidebar.
    public static func sessionKey(for agentId: String) -> String { "agent:\(agentId):\(self.sessionSuffix)" }
    static let sessionSuffix = "pincer-companion"

    public static func isCompanionChat(_ key: String) -> Bool { key.hasSuffix(":" + self.sessionSuffix) }
}

/// One agent's entry in `pincer.companions`: `1:<digest>:<parts>`.
public struct CompanionManifest: Hashable, Sendable {
    public static let version = "1"
    public let digest: String
    public let parts: Int

    public init?(digest: String, parts: Int) {
        guard digest.count == CompanionStore.digestLength, digest.allSatisfy({ $0.isHexDigit && !$0.isUppercase }),
              (1...CompanionStore.maxParts).contains(parts) else { return nil }
        self.digest = digest
        self.parts = parts
    }

    public init?(encoded: String) {
        let fields = encoded.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 3, fields[0] == Self.version, let parts = Int(fields[2]) else { return nil }
        self.init(digest: String(fields[1]), parts: parts)
    }

    /// The manifest for an encoded companion; nil when it's too big to store.
    public init?(for data: Data) {
        let parts = (data.base64EncodedString().count + CompanionStore.partLength - 1) / CompanionStore.partLength
        self.init(digest: CompanionSheetCodec.digest(of: data), parts: parts)
    }

    public var encoded: String { "\(Self.version):\(self.digest):\(self.parts)" }
}
