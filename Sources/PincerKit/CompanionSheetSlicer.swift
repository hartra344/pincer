import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

// Slices a generated 4×2 companion sheet into normalized frames. Pure and `nonisolated`:
// callers run it off the main actor (decoding a 1536×1024 sheet and keying it takes tens of ms).

/// Something wrong with a generated sheet. Blocking issues make it unusable; the rest are shown
/// with the preview so the user can decide to regenerate.
public struct CompanionSheetIssue: Hashable, Sendable {
    public enum Kind: String, Sendable {
        case undecodable, tooSmall, tooLarge, aspect, emptyFrame, clipped, sizeMismatch, colorMismatch, noBackground
    }

    public let kind: Kind
    public let frame: CompanionFrame?
    public let blocking: Bool
    public let detail: String
}

/// A sliced sheet: one square, transparent, normalized frame per `CompanionFrame`, plus its issues.
public struct SlicedCompanionSheet: @unchecked Sendable {
    /// Lowercase hex SHA-256 of the source image bytes.
    public let digest: String
    /// In `CompanionFrame` order; empty when the sheet couldn't be decoded.
    public let frames: [CGImage]
    public let issues: [CompanionSheetIssue]
    public let sourceSize: CGSize
    /// How the background was removed.
    public let background: CompanionSheetSlicer.Background

    public var isUsable: Bool { self.frames.count == CompanionFrame.allCases.count && !self.issues.contains(where: \.blocking) }
}

public enum CompanionSheetSlicer {
    public enum Background: String, Sendable {
        /// The image had real alpha.
        case transparent
        /// One flat colour, keyed out from the edges inward.
        case flat
        /// Two alternating colours (a drawn "transparency" checkerboard), keyed out the same way.
        case checkerboard
        case none
    }

    /// Sheets bigger than this aren't decoded.
    public static let maxBytes = 25 * 1024 * 1024
    static let minSide = 256
    static let maxSide = 4096
    /// RGB distance under which a pixel counts as background.
    static let keyTolerance = 42.0

    public static func digest(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func slice(_ data: Data, frameSide: Int = CompanionSheetLayout.frameSide) -> SlicedCompanionSheet {
        let digest = self.digest(of: data)
        func failed(_ kind: CompanionSheetIssue.Kind, _ detail: String, size: CGSize = .zero) -> SlicedCompanionSheet {
            SlicedCompanionSheet(digest: digest, frames: [], issues: [.init(kind: kind, frame: nil, blocking: true, detail: detail)],
                                 sourceSize: size, background: .none)
        }
        guard data.count <= self.maxBytes else { return failed(.tooLarge, "The image is over 25 MB.") }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return failed(.undecodable, "The reply wasn't an image Pincer can read.")
        }
        let size = CGSize(width: image.width, height: image.height)
        guard image.width >= self.minSide, image.height >= self.minSide else {
            return failed(.tooSmall, "The image is only \(image.width)×\(image.height).", size: size)
        }
        guard image.width <= self.maxSide, image.height <= self.maxSide else {
            return failed(.tooLarge, "The image is \(image.width)×\(image.height).", size: size)
        }
        guard var bitmap = Bitmap(image) else { return failed(.undecodable, "The image couldn't be decoded.", size: size) }

        var issues: [CompanionSheetIssue] = []
        let aspect = size.width / size.height
        // The requested 1536×1024 is 3:2; accept anything between square and a little over 2:1.
        if aspect < 1.0 || aspect > 2.1 {
            issues.append(.init(kind: .aspect, frame: nil, blocking: true,
                                detail: "Expected a wide 4×2 sheet (about 3:2), got \(image.width)×\(image.height)."))
        }

        let background = bitmap.removeBackground(tolerance: self.keyTolerance)
        if background == .none {
            issues.append(.init(kind: .noBackground, frame: nil, blocking: false,
                                detail: "Couldn't find a plain background to remove; frames may keep a box behind them."))
        }

        let cols = CompanionSheetLayout.columns, rows = CompanionSheetLayout.rows
        let xs = (0...cols).map { i in i == 0 ? 0 : i == cols ? bitmap.width : bitmap.gutter(vertical: true, near: bitmap.width * i / cols, span: bitmap.width / cols / 8) }
        let ys = (0...rows).map { i in i == 0 ? 0 : i == rows ? bitmap.height : bitmap.gutter(vertical: false, near: bitmap.height * i / rows, span: bitmap.height / rows / 8) }

        struct Cell { let frame: CompanionFrame; let box: Box?; let touches: Bool; let color: (Double, Double, Double); let area: Int }
        var cells: [Cell] = []
        for frame in CompanionFrame.allCases {
            let col = frame.rawValue % cols, row = frame.rawValue / cols
            let region = Box(x0: xs[col], y0: ys[row], x1: xs[col + 1], y1: ys[row + 1])
            let found = bitmap.subject(in: region)
            cells.append(Cell(frame: frame, box: found?.box, touches: found?.touchesEdge ?? false,
                              color: found?.meanColor ?? (0, 0, 0), area: found?.area ?? 0))
        }

        for cell in cells {
            if cell.box == nil {
                issues.append(.init(kind: .emptyFrame, frame: cell.frame, blocking: true, detail: "Frame \(cell.frame.rawValue + 1) is empty."))
            } else if cell.touches {
                issues.append(.init(kind: .clipped, frame: cell.frame, blocking: false,
                                    detail: "Frame \(cell.frame.rawValue + 1) runs into its cell's edge, so it may be cut off or overlap a neighbour."))
            }
        }
        let boxes = cells.compactMap(\.box)
        if boxes.count == cells.count {
            let heights = boxes.map { Double($0.height) }.sorted()
            let median = heights[heights.count / 2]
            for cell in cells {
                guard let box = cell.box else { continue }
                let ratio = Double(box.height) / median
                if ratio < 0.7 || ratio > 1.3 {
                    issues.append(.init(kind: .sizeMismatch, frame: cell.frame, blocking: false,
                                        detail: "Frame \(cell.frame.rawValue + 1) is \(Int((ratio * 100).rounded()))% of the usual height."))
                }
            }
            let reds = cells.map(\.color.0).sorted(), greens = cells.map(\.color.1).sorted(), blues = cells.map(\.color.2).sorted()
            let mid = (reds[reds.count / 2], greens[greens.count / 2], blues[blues.count / 2])
            for cell in cells {
                let d = ((cell.color.0 - mid.0) * (cell.color.0 - mid.0) + (cell.color.1 - mid.1) * (cell.color.1 - mid.1)
                    + (cell.color.2 - mid.2) * (cell.color.2 - mid.2)).squareRoot()
                if d > 60 {
                    issues.append(.init(kind: .colorMismatch, frame: cell.frame, blocking: false,
                                        detail: "Frame \(cell.frame.rawValue + 1)'s colours differ from the rest; it may be a different character."))
                }
            }
        }

        var frames: [CGImage] = []
        if boxes.count == cells.count, let keyed = bitmap.makeImage() {
            // One scale for every frame, so the character doesn't grow or shrink between states.
            let side = Double(frameSide)
            let maxW = Double(boxes.map(\.width).max() ?? 1), maxH = Double(boxes.map(\.height).max() ?? 1)
            let scale = min(side * 0.94 / maxW, side * 0.94 / maxH)
            for cell in cells {
                guard let box = cell.box, let crop = keyed.cropping(to: CGRect(x: box.x0, y: box.y0, width: box.width, height: box.height)),
                      let context = CGContext(data: nil, width: frameSide, height: frameSide, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
                context.interpolationQuality = .high
                let w = Double(box.width) * scale, h = Double(box.height) * scale
                // Centered across, feet on a shared baseline (CG's origin is bottom-left).
                context.draw(crop, in: CGRect(x: (side - w) / 2, y: side * 0.03, width: w, height: h))
                if let frame = context.makeImage() { frames.append(frame) }
            }
        }
        return SlicedCompanionSheet(digest: digest, frames: frames, issues: issues, sourceSize: size, background: background)
    }

    // MARK: Strip encoding (disk cache)

    /// The frames side by side in one PNG, for the on-disk cache.
    public static func stripPNG(_ frames: [CGImage]) -> Data? {
        guard let first = frames.first else { return nil }
        let side = first.width
        guard let context = CGContext(data: nil, width: side * frames.count, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for (i, frame) in frames.enumerated() {
            context.draw(frame, in: CGRect(x: i * side, y: 0, width: side, height: side))
        }
        return context.makeImage().flatMap { ImageEncoding.data($0, type: .png) }
    }

    /// Splits a strip written by `stripPNG` back into frames.
    public static func frames(fromStrip data: Data) -> [CGImage]? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let strip = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let count = CompanionFrame.allCases.count, side = strip.height
        guard strip.width == side * count else { return nil }
        let frames = (0..<count).compactMap { strip.cropping(to: CGRect(x: $0 * side, y: 0, width: side, height: side)) }
        return frames.count == count ? frames : nil
    }
}

// MARK: - Bitmap

struct Box: Hashable {
    var x0, y0, x1, y1: Int
    var width: Int { self.x1 - self.x0 }
    var height: Int { self.y1 - self.y0 }
}

/// Straight (non-premultiplied) RGBA8, top row first.
struct Bitmap {
    let width: Int
    let height: Int
    var pixels: [UInt8]

    init?(_ image: CGImage) {
        self.width = image.width
        self.height = image.height
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard drawn else { return nil }
        // Un-premultiply so colour comparisons ignore alpha.
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = Int(pixels[i + 3])
            guard a > 0, a < 255 else { continue }
            for c in 0..<3 { pixels[i + c] = UInt8(min(255, Int(pixels[i + c]) * 255 / a)) }
        }
        self.pixels = pixels
    }

    func alpha(_ x: Int, _ y: Int) -> UInt8 { self.pixels[(y * self.width + x) * 4 + 3] }

    func rgb(_ x: Int, _ y: Int) -> (Double, Double, Double) {
        let i = (y * self.width + x) * 4
        return (Double(self.pixels[i]), Double(self.pixels[i + 1]), Double(self.pixels[i + 2]))
    }

    static func distance(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        ((a.0 - b.0) * (a.0 - b.0) + (a.1 - b.1) * (a.1 - b.1) + (a.2 - b.2) * (a.2 - b.2)).squareRoot()
    }

    var borderPoints: [(Int, Int)] {
        var points: [(Int, Int)] = []
        for x in 0..<self.width { points += [(x, 0), (x, self.height - 1)] }
        for y in 1..<(self.height - 1) { points += [(0, y), (self.width - 1, y)] }
        return points
    }

    /// Makes the background transparent and reports what it was. An image with mostly transparent
    /// edges keeps its alpha. Otherwise the edge colours (one, or two for a drawn checkerboard) are
    /// flood-filled from the image's edges and the cell gutters, so the same colour inside the
    /// character (white eyes, a cream belly) survives.
    mutating func removeBackground(tolerance: Double) -> CompanionSheetSlicer.Background {
        let border = self.borderPoints
        let clear = border.filter { self.alpha($0.0, $0.1) < 16 }.count
        if Double(clear) >= Double(border.count) * 0.9 {
            for i in stride(from: 3, to: self.pixels.count, by: 4) where self.pixels[i] < 32 { self.pixels[i] = 0 }
            return .transparent
        }
        let colors = border.map { self.rgb($0.0, $0.1) }
        let first = Self.median(colors)
        let others = colors.filter { Self.distance($0, first) > tolerance }
        var keys = [first]
        if Double(others.count) > Double(colors.count) * 0.2 {
            let second = Self.median(others)
            // Only a second near-neutral light colour reads as a checkerboard; anything else means
            // the character touches the edges, and keying it would eat the character.
            let neutral = abs(second.0 - second.1) < 18 && abs(second.1 - second.2) < 18 && second.0 > 150
            guard neutral, Double(colors.filter { Self.distance($0, first) <= tolerance || Self.distance($0, second) <= tolerance }.count)
                >= Double(colors.count) * 0.9 else { return .none }
            keys.append(second)
        } else if Double(colors.count - others.count) < Double(colors.count) * 0.8 {
            return .none
        }
        var seeds = border
        for i in 1..<CompanionSheetLayout.columns {
            let x = self.width * i / CompanionSheetLayout.columns
            seeds += (0..<self.height).map { (x, $0) }
        }
        let y = self.height / 2
        seeds += (0..<self.width).map { ($0, y) }
        var visited = [Bool](repeating: false, count: self.width * self.height)
        var stack: [Int] = []
        func isKey(_ x: Int, _ y: Int) -> Bool {
            let c = self.rgb(x, y)
            return keys.contains { Self.distance(c, $0) <= tolerance }
        }
        for (x, y) in seeds where isKey(x, y) {
            let i = y * self.width + x
            if !visited[i] { visited[i] = true; stack.append(i) }
        }
        let width = self.width, count = self.width * self.height
        func visit(_ n: Int) {
            guard !visited[n], isKey(n % width, n / width) else { return }
            visited[n] = true
            stack.append(n)
        }
        // Explicit neighbours, no per-pixel arrays: this loop runs over most of the sheet.
        while let i = stack.popLast() {
            self.pixels[i * 4 + 3] = 0
            let x = i % width
            if x > 0 { visit(i - 1) }
            if x + 1 < width { visit(i + 1) }
            if i >= width { visit(i - width) }
            if i + width < count { visit(i + width) }
        }
        // Soften the fringe: edge pixels that are a blend of background and character fade out
        // instead of leaving a light halo.
        var fringe: [(Int, UInt8)] = []
        for y in 0..<self.height {
            for x in 0..<self.width where self.pixels[(y * self.width + x) * 4 + 3] > 0 {
                let i = y * width + x
                let left = x > 0 && visited[i - 1], right = x + 1 < width && visited[i + 1]
                let up = y > 0 && visited[i - width], down = i + width < count && visited[i + width]
                guard left || right || up || down else { continue }
                let c = self.rgb(x, y)
                let d: Double = keys.map { Self.distance(c, $0) }.min() ?? 255
                guard d < tolerance * 3 else { continue }
                let alpha: Double = max(0, min(255, (d - tolerance) / (2 * tolerance) * 255))
                fringe.append((y * self.width + x, UInt8(alpha)))
            }
        }
        for (i, alpha) in fringe { self.pixels[i * 4 + 3] = min(self.pixels[i * 4 + 3], alpha) }
        return keys.count == 2 ? .checkerboard : .flat
    }

    static func median(_ colors: [(Double, Double, Double)]) -> (Double, Double, Double) {
        guard !colors.isEmpty else { return (255, 255, 255) }
        func mid(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        return (mid(colors.map(\.0)), mid(colors.map(\.1)), mid(colors.map(\.2)))
    }

    /// The column (or row) near `near` with the fewest opaque pixels: the gap between two frames,
    /// which models rarely put exactly on the nominal grid line.
    func gutter(vertical: Bool, near: Int, span: Int) -> Int {
        let limit = vertical ? self.width : self.height
        var best = near, bestCount = Int.max
        for line in max(1, near - span)...min(limit - 2, near + span) {
            var count = 0
            if vertical {
                for y in 0..<self.height where self.alpha(line, y) > 32 { count += 1 }
            } else {
                for x in 0..<self.width where self.alpha(x, line) > 32 { count += 1 }
            }
            if count < bestCount || (count == bestCount && abs(line - near) < abs(best - near)) {
                best = line
                bestCount = count
            }
        }
        return best
    }

    /// The character in `region`: the largest opaque blob plus any blob at least 3% of its size
    /// (an ear, a tail, a raised hand drawn apart), ignoring specks.
    func subject(in region: Box) -> (box: Box, touchesEdge: Bool, meanColor: (Double, Double, Double), area: Int)? {
        let w = region.width, h = region.height
        guard w > 2, h > 2 else { return nil }
        var label = [Int32](repeating: -1, count: w * h)
        var blobs: [(box: Box, area: Int, sum: (Double, Double, Double))] = []
        var stack: [Int] = []
        for start in 0..<(w * h) where label[start] < 0 {
            let sx = region.x0 + start % w, sy = region.y0 + start / w
            guard self.alpha(sx, sy) > 32 else { label[start] = -2; continue }
            let id = Int32(blobs.count)
            var box = Box(x0: sx, y0: sy, x1: sx + 1, y1: sy + 1), area = 0, sum = (0.0, 0.0, 0.0)
            label[start] = id
            stack.append(start)
            while let i = stack.popLast() {
                let lx = i % w, ly = i / w, x = region.x0 + lx, y = region.y0 + ly
                area += 1
                let c = self.rgb(x, y)
                sum = (sum.0 + c.0, sum.1 + c.1, sum.2 + c.2)
                box = Box(x0: min(box.x0, x), y0: min(box.y0, y), x1: max(box.x1, x + 1), y1: max(box.y1, y + 1))
                func visit(_ nx: Int, _ ny: Int) {
                    let n = ny * w + nx
                    guard label[n] == -1 else { return }
                    if self.alpha(region.x0 + nx, region.y0 + ny) > 32 {
                        label[n] = id
                        stack.append(n)
                    } else {
                        label[n] = -2
                    }
                }
                if lx > 0 { visit(lx - 1, ly) }
                if lx + 1 < w { visit(lx + 1, ly) }
                if ly > 0 { visit(lx, ly - 1) }
                if ly + 1 < h { visit(lx, ly + 1) }
            }
            blobs.append((box, area, sum))
        }
        guard let largest = blobs.map(\.area).max(), largest >= (w * h) / 400 else { return nil }
        let kept = blobs.filter { $0.area * 100 >= largest * 3 }
        var box = kept[0].box, area = 0, sum = (0.0, 0.0, 0.0)
        for blob in kept {
            box = Box(x0: min(box.x0, blob.box.x0), y0: min(box.y0, blob.box.y0), x1: max(box.x1, blob.box.x1), y1: max(box.y1, blob.box.y1))
            area += blob.area
            sum = (sum.0 + blob.sum.0, sum.1 + blob.sum.1, sum.2 + blob.sum.2)
        }
        let touches = box.x0 <= region.x0 || box.y0 <= region.y0 || box.x1 >= region.x1 || box.y1 >= region.y1
        let n = Double(max(area, 1))
        return (box, touches, (sum.0 / n, sum.1 / n, sum.2 / n), area)
    }

    /// The keyed bitmap as an image (premultiplied again).
    func makeImage() -> CGImage? {
        var premultiplied = self.pixels
        for i in stride(from: 0, to: premultiplied.count, by: 4) {
            let a = Int(premultiplied[i + 3])
            guard a < 255 else { continue }
            for c in 0..<3 { premultiplied[i + c] = UInt8(Int(premultiplied[i + c]) * a / 255) }
        }
        let data = Data(premultiplied) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: self.width, height: self.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: self.width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
