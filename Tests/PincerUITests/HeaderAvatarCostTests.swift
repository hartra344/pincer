import CoreGraphics
import Foundation
import PincerKit
import Testing
@testable import PincerUI

/// The headers and an empty chat show the agent larger. Drawing a pose stays far inside a frame, and
/// a pose is drawn at most ten times a second while a reply streams.
@MainActor
@Suite("Header avatar cost", .serialized)
struct HeaderAvatarCostTests {
    /// The fastest of several rounds: the drawing's own cost rather than the machine's load.
    private func cost(_ style: AvatarStyle, points: CGFloat) throws -> Double {
        let side = Int(points * 2)
        let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        let poses = (0..<20).map { AvatarMotion.pose(for: .streaming, time: Double($0) * 0.125, elapsed: 1, animated: true, phase: 0) }
        return (0..<10).map { _ in
            let start = ContinuousClock.now
            for pose in poses { AvatarArt.draw(style, pose: pose, dark: true, in: context, rect: rect) }
            return (ContinuousClock.now - start) / .milliseconds(1) / Double(poses.count)
        }.min() ?? 0
    }

    @Test(arguments: [AvatarRenderStyle.pixel, .plush])
    func largePetDrawsFarInsideAFrame(_ render: AvatarRenderStyle) throws {
        let style = AvatarStyle.seeded(from: "Kiko", renderStyle: render)
        let costs = try [26, 64, 72, 144].map { ($0, try self.cost(style, points: CGFloat($0))) }
        print("Header avatar cost, \(render): " + costs.map { "\($0.0) pt \(String(format: "%.3f", $0.1)) ms" }.joined(separator: ", "))
        for (_, cost) in costs { #expect(cost < 2) }
    }
}
