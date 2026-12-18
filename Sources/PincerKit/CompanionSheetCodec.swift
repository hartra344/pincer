import CoreGraphics
import CryptoKit
import Foundation

/// The compact, self-contained form of a companion that syncs through `users.prefs`: the sliced
/// frames palette-quantized to at most 255 colours (plus transparent), deflated. Pure; run it off-main.
///
/// Layout: `PCS1`, then LZMA of `side`, `frames`, `colors` (one byte each), `colors` × RGBA (straight
/// alpha), then `frames × side × side` palette indices (0 is transparent, k is palette entry k−1).
/// LZMA beat zlib by about 10% on real sheets; delta-coding frames against the first made them larger.
public enum CompanionSheetCodec {
    static let magic = Data("PCS1".utf8)
    public static let maxColors = 255
    /// The largest encoded companion: base64 fills at most `CompanionStore.maxParts` `users.prefs` values.
    public static var maxEncodedBytes: Int { CompanionStore.maxParts * CompanionStore.partLength / 4 * 3 }
    /// Decoding refuses anything larger than this, before inflating.
    static let maxSide = 256

    /// Size and palette tried in turn until the encoding fits `maxEncodedBytes`.
    static let attempts: [(side: Int, colors: Int)] = [(72, 128), (72, 64), (64, 48), (56, 32)]

    /// Slices are re-scaled from the sheet for each attempt, so the sheet's bytes come in, not frames.
    /// Returns nil when even the smallest attempt is too big (a very busy sheet).
    public static func encode(sheet data: Data) -> (encoded: Data, frames: [CGImage])? {
        for attempt in self.attempts {
            let sliced = CompanionSheetSlicer.slice(data, frameSide: attempt.side)
            guard sliced.isUsable else { return nil }
            if let encoded = self.encode(sliced.frames, maxColors: attempt.colors), encoded.count <= self.maxEncodedBytes,
               let frames = self.decode(encoded) {
                return (encoded, frames)
            }
        }
        return nil
    }

    public static func encode(_ frames: [CGImage], maxColors: Int = CompanionSheetCodec.maxColors) -> Data? {
        guard let first = frames.first, frames.count <= 255, first.width == first.height, first.width <= self.maxSide,
              frames.allSatisfy({ $0.width == first.width && $0.height == first.height }) else { return nil }
        let side = first.width
        var pixels: [UInt8] = []
        pixels.reserveCapacity(frames.count * side * side * 4)
        for frame in frames {
            guard let bitmap = Bitmap(frame) else { return nil }
            pixels += bitmap.pixels
        }
        let (palette, indices) = Quantizer.quantize(pixels, maxColors: max(1, min(maxColors, 255)))
        var body = Data([UInt8(side), UInt8(frames.count), UInt8(palette.count)])
        for color in palette { body.append(contentsOf: [color.r, color.g, color.b, color.a]) }
        body.append(contentsOf: indices)
        guard let compressed = try? (body as NSData).compressed(using: .lzma) as Data else { return nil }
        return self.magic + compressed
    }

    public static func decode(_ data: Data) -> [CGImage]? {
        guard data.count > self.magic.count, data.prefix(self.magic.count) == self.magic, data.count <= self.maxEncodedBytes * 2,
              let body = try? (Data(data.dropFirst(self.magic.count)) as NSData).decompressed(using: .lzma) as Data,
              body.count >= 3 else { return nil }
        let bytes = [UInt8](body)
        let side = Int(bytes[0]), count = Int(bytes[1]), colors = Int(bytes[2])
        let paletteEnd = 3 + colors * 4
        guard side > 0, side <= self.maxSide, count > 0, bytes.count == paletteEnd + count * side * side else { return nil }
        var frames: [CGImage] = []
        for f in 0..<count {
            var rgba = [UInt8](repeating: 0, count: side * side * 4)
            let base = paletteEnd + f * side * side
            for i in 0..<(side * side) {
                let index = Int(bytes[base + i])
                guard index > 0 else { continue }
                guard index <= colors else { return nil }
                let p = 3 + (index - 1) * 4, a = Int(bytes[p + 3])
                // Premultiplied for CGImage.
                rgba[i * 4] = UInt8(Int(bytes[p]) * a / 255)
                rgba[i * 4 + 1] = UInt8(Int(bytes[p + 1]) * a / 255)
                rgba[i * 4 + 2] = UInt8(Int(bytes[p + 2]) * a / 255)
                rgba[i * 4 + 3] = UInt8(a)
            }
            guard let provider = CGDataProvider(data: Data(rgba) as CFData),
                  let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            else { return nil }
            frames.append(image)
        }
        return frames
    }

    /// Lowercase hex SHA-256, cut to `CompanionStore.digestLength`, naming an encoded companion.
    public static func digest(of data: Data) -> String {
        String(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().prefix(CompanionStore.digestLength))
    }
}

/// Median-cut colour quantization over straight-alpha RGBA. Nearly transparent pixels become index 0.
enum Quantizer {
    struct Color: Hashable { var r, g, b, a: UInt8 }

    static func quantize(_ pixels: [UInt8], maxColors: Int) -> (palette: [Color], indices: [UInt8]) {
        let count = pixels.count / 4
        var counts: [Color: Int] = [:]
        for i in 0..<count where pixels[i * 4 + 3] >= 16 {
            counts[self.color(pixels, i), default: 0] += 1
        }
        var palette: [Color]
        var lookup: [Color: UInt8] = [:]
        if counts.count <= maxColors {
            palette = Array(counts.keys).sorted { ($0.r, $0.g, $0.b, $0.a) < ($1.r, $1.g, $1.b, $1.a) }
            for (i, color) in palette.enumerated() { lookup[color] = UInt8(i + 1) }
        } else {
            var boxes = [Box(counts.map { (color: $0.key, count: $0.value) })]
            while boxes.count < maxColors {
                guard let index = boxes.indices.max(by: { boxes[$0].score < boxes[$1].score }), boxes[index].score > 0 else { break }
                let (a, b) = boxes.remove(at: index).split()
                boxes += [a, b]
            }
            palette = boxes.map { self.mean($0.entries) }
            for (b, box) in boxes.enumerated() {
                for entry in box.entries { lookup[entry.color] = UInt8(b + 1) }
            }
        }
        var indices = [UInt8](repeating: 0, count: count)
        for i in 0..<count where pixels[i * 4 + 3] >= 16 {
            indices[i] = lookup[self.color(pixels, i)] ?? 0
        }
        return (palette, indices)
    }

    static func color(_ pixels: [UInt8], _ i: Int) -> Color {
        // Alpha rounds to 16 levels and colour to 7 bits: invisible differences, fewer unique colours.
        Color(r: pixels[i * 4] & 0xFE, g: pixels[i * 4 + 1] & 0xFE, b: pixels[i * 4 + 2] & 0xFE,
              a: pixels[i * 4 + 3] >= 240 ? 255 : pixels[i * 4 + 3] & 0xF0)
    }

    static func channel(_ c: Color, _ k: Int) -> Int {
        switch k {
        case 0: Int(c.r)
        case 1: Int(c.g)
        case 2: Int(c.b)
        default: Int(c.a)
        }
    }

    /// A median-cut box with its split channel and priority worked out once.
    struct Box {
        let entries: [(color: Color, count: Int)]
        let channel: Int
        let score: Int

        init(_ entries: [(color: Color, count: Int)]) {
            self.entries = entries
            var best = (channel: 0, range: 0)
            for k in 0..<4 {
                var lo = 255, hi = 0
                for entry in entries {
                    let v = Quantizer.channel(entry.color, k)
                    lo = min(lo, v)
                    hi = max(hi, v)
                }
                if hi - lo > best.range { best = (k, hi - lo) }
            }
            let total = entries.reduce(0) { $0 + $1.count }
            self.channel = best.channel
            self.score = entries.count > 1 ? best.range * Int(Double(total).squareRoot() * 16) : 0
        }

        /// Splits at the weighted median of the widest channel.
        func split() -> (Box, Box) {
            let sorted = self.entries.sorted { Quantizer.channel($0.color, self.channel) < Quantizer.channel($1.color, self.channel) }
            let total = sorted.reduce(0) { $0 + $1.count }
            var running = 0, cut = 1
            for (i, entry) in sorted.enumerated() {
                running += entry.count
                if running * 2 >= total { cut = max(1, min(sorted.count - 1, i + 1)); break }
            }
            return (Box(Array(sorted[..<cut])), Box(Array(sorted[cut...])))
        }
    }

    static func mean(_ box: [(color: Color, count: Int)]) -> Color {
        var r = 0, g = 0, b = 0, a = 0, n = 0
        for entry in box {
            r += Int(entry.color.r) * entry.count; g += Int(entry.color.g) * entry.count
            b += Int(entry.color.b) * entry.count; a += Int(entry.color.a) * entry.count; n += entry.count
        }
        n = max(n, 1)
        return Color(r: UInt8(r / n), g: UInt8(g / n), b: UInt8(b / n), a: UInt8(a / n))
    }
}
