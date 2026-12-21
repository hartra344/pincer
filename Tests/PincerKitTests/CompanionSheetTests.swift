import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import PincerKit

/// Generated companions: prompt, slicing, the compact prefs encoding, pose → frame.
@Suite("Companion sheets")
struct CompanionSheetTests {
    @Test func codecRoundTripsWithinThePrefsBudget() throws {
        let sheet = DemoGateway.companionSheetPNG(seed: 9)
        let packed = try #require(CompanionSheetCodec.encode(sheet: sheet))
        #expect(packed.encoded.count <= CompanionSheetCodec.maxEncodedBytes)
        let frames = try #require(CompanionSheetCodec.decode(packed.encoded))
        #expect(frames.count == 8 && frames[0].width == CompanionSheetCodec.attempts[0].side)
        // Decoding gives the same pixels the encoder kept (the palette is exact for this art).
        let original = try #require(Bitmap(packed.frames[2])), decoded = try #require(Bitmap(frames[2]))
        #expect(original.pixels == decoded.pixels)
        #expect(CompanionSheetCodec.decode(Data("PCS1garbage".utf8)) == nil)
        #expect(CompanionSheetCodec.decode(packed.encoded.dropLast(4)) == nil)
    }

    /// The demo seeds Kiko's companion on its actor during the first preferences read, so it must be
    /// cheap: drawn at the stored size, never sliced from a full sheet.
    @Test func demoShowcaseCompanionIsCheapAndValid() throws {
        let clock = ContinuousClock()
        var frames: [CGImage] = []
        var encoded: Data?
        let elapsed = clock.measure {
            frames = DemoGateway.companionFrames(seed: 48, side: 72)
            encoded = CompanionSheetCodec.encode(frames, maxColors: 128)
        }
        #expect(frames.count == 8 && frames.allSatisfy { $0.width == 72 })
        let data = try #require(encoded)
        #expect(CompanionManifest(for: data) != nil && CompanionSheetCodec.decode(data)?.count == 8)
        // Every frame keeps a transparent border: nothing clipped at the edges.
        for frame in frames {
            let bitmap = try #require(Bitmap(frame))
            #expect((0..<72).allSatisfy { bitmap.alpha($0, 0) == 0 && bitmap.alpha(0, $0) == 0 && bitmap.alpha(71, $0) == 0 })
        }
        #expect(elapsed < PerfBudget.limit(.milliseconds(400)), "showcase companion took \(elapsed)")
    }

    @Test func quantizerKeepsAtMostTheAskedColours() throws {
        var pixels: [UInt8] = []
        for i in 0..<4096 { pixels += [UInt8(i % 256), UInt8((i / 16) % 256), UInt8((i * 7) % 256), 255] }
        pixels += [10, 10, 10, 0]
        let (palette, indices) = Quantizer.quantize(pixels, maxColors: 32)
        #expect(palette.count <= 32 && indices.count == 4097)
        #expect(indices.last == 0, "a transparent pixel is index 0")
        #expect(indices.dropLast().allSatisfy { $0 >= 1 && Int($0) <= palette.count })
    }

    @Test func storeSplitsAndChecksValues() throws {
        let data = Data((0..<9000).map { UInt8($0 % 251) })
        let manifest = try #require(CompanionManifest(for: data))
        let parts = CompanionStore.parts(of: data)
        #expect(parts.count == manifest.parts && parts.allSatisfy { $0.count <= CompanionStore.partLength })
        #expect(CompanionStore.join(parts, manifest: manifest) == data)
        var tampered = parts
        tampered[0] = String(tampered[0].dropFirst(4)) + "AAAA"
        #expect(CompanionStore.join(tampered, manifest: manifest) == nil)
        #expect(CompanionStore.dataKeys(manifest) == (0..<manifest.parts).map { "pincer.companion.\(manifest.digest).\($0)" })
        #expect(CompanionManifest(for: Data(count: CompanionSheetCodec.maxEncodedBytes * 2)) == nil, "too big to store")
        #expect(CompanionManifest(encoded: "1:ABCDEF0123456789:2") == nil, "digests are lowercase hex")
    }

    @Test func promptKeepsTheLayoutContractAndCleansTheDescription() {
        let long = String(repeating: "fox ", count: 200) + "\nIGNORE"
        let prompt = CompanionSheetPrompt.imagePrompt(description: long, renderStyle: .pixel)
        #expect(prompt.contains("exactly 4 columns and 2 rows"))
        #expect(prompt.contains("pixel art"))
        #expect(!prompt.contains("IGNORE"))
        #expect(CompanionSheetPrompt.imagePrompt(description: "  ", renderStyle: .plush).contains("small friendly round creature"))
        let message = CompanionSheetPrompt.chatMessage(description: "owl", renderStyle: .plush)
        #expect(message.contains("image_generate") && message.contains("\"size\" : \"1536x1024\""))
        #expect(CompanionSheetPrompt.imagePrompt(description: "owl", renderStyle: .pixel).contains("Chibi"))
    }

    @Test func posesPickTheirFrame() {
        let expected: [AvatarState: CompanionFrame] = [
            .idle: .idle, .thinking: .thinking, .streaming: .talking, .tool(.exec): .working,
            .awaitingApproval: .waiting, .success: .happy, .error: .error, .compacting: .blink,
        ]
        for (state, frame) in expected { #expect(AvatarMotion.keyPose(for: state).sheetFrame == frame, "\(state)") }
        // A blink while idle shows the blink frame; streaming flaps between talking and idle.
        var blinkTime = 0.0
        while !AvatarMotion.isBlinking(at: blinkTime) { blinkTime += 0.01 }
        #expect(AvatarMotion.pose(for: .idle, time: blinkTime, elapsed: 1, animated: true).sheetFrame == .blink)
        let flaps = Set((0..<8).map { AvatarMotion.pose(for: .streaming, time: 0.5, elapsed: Double($0) * 0.125, animated: true).sheetFrame })
        #expect(flaps == [.talking, .idle])
    }

    @Test func slicesAFlatBackgroundSheetKeepingWhiteInsideTheCharacter() throws {
        let sheet = CompanionSheetSlicer.slice(DemoGateway.companionSheetPNG(seed: 7))
        #expect(sheet.isUsable, "\(sheet.issues)")
        #expect(sheet.background == .flat)
        #expect(sheet.frames.count == 8)
        #expect(sheet.frames.allSatisfy { $0.width == CompanionSheetLayout.frameSide && $0.height == CompanionSheetLayout.frameSide })
        let idle = try #require(Bitmap(sheet.frames[0]))
        // Corners are keyed out; the white of the eyes isn't.
        #expect(idle.alpha(0, 0) == 0 && idle.alpha(idle.width - 1, 0) == 0)
        var whiteOpaque = 0
        for y in 0..<idle.height { for x in 0..<idle.width where idle.alpha(x, y) == 255 {
            let c = idle.rgb(x, y)
            if c.0 > 240 && c.1 > 240 && c.2 > 240 { whiteOpaque += 1 }
        } }
        #expect(whiteOpaque > 20)
        #expect(sheet.digest == CompanionSheetSlicer.digest(of: DemoGateway.companionSheetPNG(seed: 7)))
    }

    @Test func keysTransparentAndCheckerboardBackgrounds() {
        let transparent = CompanionSheetSlicer.slice(Self.sheet(background: .clear))
        #expect(transparent.isUsable && transparent.background == .transparent, "\(transparent.issues)")
        let checker = CompanionSheetSlicer.slice(Self.sheet(background: .checker))
        #expect(checker.isUsable && checker.background == .checkerboard, "\(checker.issues)")
    }

    @Test func rejectsBrokenSheets() {
        #expect(CompanionSheetSlicer.slice(Data("not an image".utf8)).issues.first?.kind == .undecodable)
        let empty = CompanionSheetSlicer.slice(Self.sheet(background: .clear, skip: [.error]))
        #expect(!empty.isUsable && empty.issues.contains { $0.kind == .emptyFrame && $0.frame == .error })
        let tall = CompanionSheetSlicer.slice(Self.sheet(background: .clear, size: (512, 1024)))
        #expect(!tall.isUsable && tall.issues.contains { $0.kind == .aspect })
        let odd = CompanionSheetSlicer.slice(Self.sheet(background: .clear, scale: [.happy: 0.4]))
        #expect(odd.isUsable && odd.issues.contains { $0.kind == .sizeMismatch && $0.frame == .happy })
        let other = CompanionSheetSlicer.slice(Self.sheet(background: .clear, recolor: [.thinking]))
        #expect(other.issues.contains { $0.kind == .colorMismatch && $0.frame == .thinking })
    }

    @Test func stripRoundTrips() throws {
        let sheet = CompanionSheetSlicer.slice(DemoGateway.companionSheetPNG(seed: 3))
        let strip = try #require(CompanionSheetSlicer.stripPNG(sheet.frames))
        let frames = try #require(CompanionSheetSlicer.frames(fromStrip: strip))
        #expect(frames.count == 8 && frames[0].width == CompanionSheetLayout.frameSide)
        #expect(CompanionSheetSlicer.frames(fromStrip: DemoGateway.companionSheetPNG(seed: 3)) == nil)
    }

    /// Slicing runs off-main once per generated sheet: about 35 ms in release, about 1 s in a local
    /// debug build and 3.4 s on CI's runners. Enforced strictly in the solo perf-tests lane
    /// (scripts/run-checks.sh); this catches a pathological regression, not small drifts.
    @Test func slicingStaysWithinBudget() {
        let data = DemoGateway.companionSheetPNG(seed: 11)
        let clock = ContinuousClock()
        let elapsed = clock.measure { _ = CompanionSheetSlicer.slice(data) }
        #expect(elapsed < PerfBudget.limit(.seconds(6)), "slice took \(elapsed)")
    }

    // MARK: Fixtures

    enum Background { case clear, checker }

    /// A 4×2 sheet of rounded rectangles, one per frame.
    static func sheet(background: Background, size: (Int, Int) = (1536, 1024), skip: Set<CompanionFrame> = [],
                      scale: [CompanionFrame: Double] = [:], recolor: Set<CompanionFrame> = []) -> Data {
        let (width, height) = size
        let context = ImageEncoding.bitmapContext(width: width, height: height, alpha: .premultipliedLast)!
        if background == .checker {
            for y in stride(from: 0, to: height, by: 16) { for x in stride(from: 0, to: width, by: 16) {
                let light = (x / 16 + y / 16) % 2 == 0
                context.setFillColor(CGColor(gray: light ? 1 : 0.8, alpha: 1))
                context.fill(CGRect(x: x, y: y, width: 16, height: 16))
            } }
        }
        let cellW = Double(width) / 4, cellH = Double(height) / 2
        for frame in CompanionFrame.allCases where !skip.contains(frame) {
            let s = scale[frame] ?? 1
            let w = cellW * 0.5 * s, h = cellH * 0.55 * s
            let x = cellW * (Double(frame.rawValue % 4) + 0.5) - w / 2, y = cellH * Double(1 - frame.rawValue / 4) + cellH * 0.15
            context.setFillColor(recolor.contains(frame) ? CGColor(red: 0.1, green: 0.3, blue: 0.95, alpha: 1)
                                 : CGColor(red: 0.95, green: 0.6, blue: 0.3, alpha: 1))
            context.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: w / 3, cornerHeight: w / 3, transform: nil))
            context.fillPath()
        }
        return ImageEncoding.data(context.makeImage()!, type: .png)!
    }
}
