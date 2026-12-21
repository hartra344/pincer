import CoreGraphics
import Foundation

// The demo's stand-in for an agent with `image_generate`. A send in a companion chat
// (`agent:<id>:pincer-companion`) runs the tool, ends the run, then posts the image in a later
// completion message, like upstream's background image tasks. A send asking for "no image" answers
// without the tool, as an agent without an image model would.
extension DemoGateway {
    static func isCompanionChat(_ key: String) -> Bool { CompanionStore.isCompanionChat(key) }

    /// The agent that shows off a generated companion in Try the Demo.
    static let showcaseCompanionAgent = "kiko"

    /// Kiko's companion, encoded the way Pincer stores one (a moon-yellow critter).
    static let showcaseCompanion: (manifest: CompanionManifest, parts: [String])? = {
        // Drawn straight at the stored size: slicing a full sheet here stalled the demo actor for seconds
        // in debug builds on CI, during the first preferences read.
        guard let encoded = CompanionSheetCodec.encode(DemoGateway.companionFrames(seed: 48, side: CompanionSheetCodec.attempts[0].side),
                                                       maxColors: CompanionSheetCodec.attempts[0].colors),
              let manifest = CompanionManifest(for: encoded) else { return nil }
        return (manifest, CompanionStore.parts(of: encoded))
    }()

    func seedShowcaseCompanion() {
        guard !self.showcaseCompanionSeeded else { return }
        self.showcaseCompanionSeeded = true
        guard self.prefs[CompanionStore.manifestKey] == nil, let companion = Self.showcaseCompanion else { return }
        self.prefs[CompanionStore.manifestKey] = [Self.showcaseCompanionAgent: .string(companion.manifest.encoded)]
        for (i, part) in companion.parts.enumerated() {
            self.prefs[CompanionStore.dataKey(digest: companion.manifest.digest, part: i)] = .string(part)
        }
    }

    /// Seconds between the run ending and the completion message, like a provider taking its time.
    static let companionCompletionDelay: Duration = .milliseconds(900)

    func simulateCompanion(runId: String, key: String, model: (provider: String, model: String), text: String) async {
        if text.lowercased().contains("no image") {
            await self.simulateCompanionWithoutTool(runId: runId, key: key, model: model)
            return
        }
        let callId = Self.shortId("call_")
        let args: JSONValue = ["prompt": "…", "size": .string(CompanionSheetLayout.requestedSize), "background": "transparent"]
        self.agentEvent(runId, stream: "tool", ["phase": "start", "name": "image_generate", "toolCallId": .string(callId), "args": args])
        guard await self.pause(runId, milliseconds: 300) else { return }
        let started = "Started a background image task. The image will arrive in a follow-up message."
        self.agentEvent(runId, stream: "tool", ["phase": "result", "name": "image_generate", "toolCallId": .string(callId),
                                                "isError": false, "result": .string(started)])
        self.append(key, Self.message("assistant", [Self.toolCall(callId, "image_generate", args)], runId: runId, model: model))
        self.append(key, Self.message("toolResult", [Self.text(started)], runId: runId,
                                      extra: ["toolCallId": .string(callId), "toolName": "image_generate", "isError": false]))
        self.finishCompanionRun(runId: runId, key: key, model: model, reply: "Generating your companion sheet now.")
        // Each request draws a different character, so Regenerate gives something new.
        let seed = AvatarStyle.fnv1a(text + runId)
        try? await Task.sleep(for: Self.companionCompletionDelay)
        let artifactId = "companion-\(Self.shortId())"
        self.artifacts[artifactId] = ("image/png", Self.companionSheetPNG(seed: seed))
        let image: JSONValue = ["type": "image", "artifactId": .string(artifactId), "mimeType": "image/png",
                                "alt": "pincer-companion.png", "width": 1536, "height": 1024]
        self.append(key, Self.message("assistant", [Self.text("Here's your companion sheet."), image], model: model))
        self.updateRow(key, reason: "message") { row in row["lastMessagePreview"] = "Here's your companion sheet." }
    }

    /// An agent without an image model: it answers in text and never calls the tool.
    func simulateCompanionWithoutTool(runId: String, key: String, model: (provider: String, model: String)) async {
        guard await self.pause(runId, milliseconds: 200) else { return }
        self.finishCompanionRun(runId: runId, key: key, model: model,
                                reply: "I don't have an image generation model set up, so I can't draw that.")
    }

    /// Ends a companion-chat run with `reply` as its final message.
    private func finishCompanionRun(runId: String, key: String, model: (provider: String, model: String), reply: String) {
        let finalMessage = Self.message("assistant", [Self.text(reply)], runId: runId, model: model)
        self.append(key, finalMessage)
        self.chat(runId, ["state": "final", "message": finalMessage])
        self.agentEvent(runId, stream: "lifecycle", ["phase": "end"])
        self.runs[runId] = nil
        self.updateRow(key, reason: "run-finished") { row in
            row["hasActiveRun"] = false
            row["activeRunIds"] = []
            row["status"] = "idle"
            row["lastMessagePreview"] = .string(reply)
        }
    }

    /// A 1536×1024, 4×2 sheet of one round critter on a flat white background, a frame per state.
    /// White eyes on a white background check that keying only removes the background.
    static func companionSheetPNG(seed: UInt64) -> Data {
        let (width, height) = (1536, 1024)
        guard let context = ImageEncoding.bitmapContext(width: width, height: height, alpha: .premultipliedLast) else { return Data() }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cellW = Double(width) / 4, cellH = Double(height) / 2
        for frame in CompanionFrame.allCases {
            let col = Double(frame.rawValue % 4), row = Double(frame.rawValue / 4)
            // CG's origin is bottom-left: row 0 is the top half.
            self.drawCompanionCritter(frame, seed: seed, in: context, cx: cellW * (col + 0.5), base: cellH * (1 - row) + 70)
        }
        guard let image = context.makeImage(), let data = ImageEncoding.data(image, type: .png) else { return Data() }
        return data
    }

    /// The same critter drawn straight into `side`-pixel transparent frames, with no sheet to slice:
    /// cheap enough to make on the demo actor (the showcase companion).
    static func companionFrames(seed: UInt64, side: Int) -> [CGImage] {
        CompanionFrame.allCases.compactMap { frame in
            guard let context = ImageEncoding.bitmapContext(width: side, height: side, alpha: .premultipliedLast) else { return nil }
            // The critter spans about 345 × 290 sheet pixels (arms out, feet up); fit it like the slicer does.
            let scale = Double(side) * 0.94 / 345
            context.translateBy(x: Double(side) / 2, y: Double(side) * 0.03)
            context.scaleBy(x: scale, y: scale)
            self.drawCompanionCritter(frame, seed: seed, in: context, cx: 0, base: 0)
            return context.makeImage()
        }
    }

    /// One pose of the demo critter, centred on `cx` with its feet at `base` (CG coordinates, y up).
    private static func drawCompanionCritter(_ frame: CompanionFrame, seed: UInt64, in context: CGContext, cx: Double, base: Double) {
        let hue = Double(seed % 360) / 360
        func color(_ h: Double, _ s: Double, _ b: Double) -> CGColor {
            let i = Int(h * 6) % 6, f = h * 6 - Double(Int(h * 6)), p = b * (1 - s), q = b * (1 - f * s), t = b * (1 - (1 - f) * s)
            let (r, g, bl): (Double, Double, Double) = [(b, t, p), (q, b, p), (p, b, t), (p, q, b), (t, p, b), (b, p, q)][i]
            return CGColor(red: r, green: g, blue: bl, alpha: 1)
        }
        let body = color(hue, 0.45, 0.92), outline = color(hue, 0.6, 0.45), ink = CGColor(red: 0.15, green: 0.12, blue: 0.12, alpha: 1)
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        let bodyRect = CGRect(x: cx - 120, y: base, width: 240, height: 220)
        context.setLineWidth(10)
        // Arms: up for waiting (left) and happy (both).
        func arm(_ side: Double, up: Bool) {
            context.setFillColor(body)
            context.setStrokeColor(outline)
            let rect = up ? CGRect(x: cx + side * 125 - 22, y: base + 170, width: 44, height: 110)
                : CGRect(x: cx + side * 125 - 22, y: base + 40, width: 44, height: 90)
            context.addEllipse(in: rect)
            context.drawPath(using: .fillStroke)
        }
        arm(-1, up: frame == .waiting || frame == .happy)
        arm(1, up: frame == .happy)
        context.setFillColor(body)
        context.setStrokeColor(outline)
        context.addEllipse(in: bodyRect)
        context.drawPath(using: .fillStroke)
        let eyeY = base + 130 + (frame == .thinking ? 14 : 0) - (frame == .error ? 12 : 0)
        for side in [-1.0, 1.0] {
            let ex = cx + side * 48
            switch frame {
            case .blink:
                context.setStrokeColor(ink)
                context.move(to: CGPoint(x: ex - 20, y: eyeY + 16))
                context.addLine(to: CGPoint(x: ex + 20, y: eyeY + 16))
                context.strokePath()
            case .happy:
                context.setStrokeColor(ink)
                context.move(to: CGPoint(x: ex - 20, y: eyeY + 8))
                context.addLine(to: CGPoint(x: ex, y: eyeY + 28))
                context.addLine(to: CGPoint(x: ex + 20, y: eyeY + 8))
                context.strokePath()
            default:
                let squint = frame == .working ? 14.0 : 0
                context.setFillColor(white)
                context.fillEllipse(in: CGRect(x: ex - 22, y: eyeY + squint / 2, width: 44, height: 40 - squint))
                context.setFillColor(ink)
                context.fillEllipse(in: CGRect(x: ex - 9, y: eyeY + 8 + (frame == .thinking ? 8 : 0), width: 18, height: 18))
            }
        }
        context.setStrokeColor(ink)
        context.setFillColor(ink)
        let mouthY = base + 80
        switch frame {
        case .talking:
            context.fillEllipse(in: CGRect(x: cx - 18, y: mouthY - 14, width: 36, height: 30))
        case .happy:
            context.addArc(center: CGPoint(x: cx, y: mouthY + 10), radius: 28, startAngle: .pi * 1.1, endAngle: .pi * 1.9, clockwise: false)
            context.strokePath()
        case .error:
            context.addArc(center: CGPoint(x: cx, y: mouthY - 20), radius: 26, startAngle: .pi * 0.2, endAngle: .pi * 0.8, clockwise: false)
            context.strokePath()
        default:
            context.move(to: CGPoint(x: cx - 14, y: mouthY))
            context.addLine(to: CGPoint(x: cx + 14, y: mouthY))
            context.strokePath()
        }
    }
}
