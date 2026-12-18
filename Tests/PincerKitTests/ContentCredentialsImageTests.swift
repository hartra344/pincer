import Foundation
import Testing
@testable import PincerKit

/// AI-generated PNGs (OpenAI's gpt-image) carry a C2PA manifest whose icon is an SVG, a few hundred bytes in.
/// Sniffing those as SVG sent them to iOS's web rasterizer, which drew WebKit's broken-image glyph.
@MainActor @Suite(.timeLimit(.minutes(1)))
struct ContentCredentialsImageTests {
    @Test func pngWithSVGIconIsNotSniffedAsSVG() {
        let png = DemoGateway.chartPNG()
        #expect(png.prefix(2048).range(of: Data("<svg".utf8)) != nil)
        #expect(!SVGSource.isSVG(png))
        #expect(SVGSource.isSVG(Data("\u{FEFF}<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!-- café --><svg viewBox=\"0 0 1 1\"/>".utf8)))
    }

    @Test func pngWithSVGIconDecodesAsRaster() async throws {
        let png = DemoGateway.chartPNG()
        let ref = ImageRef(artifactId: nil, base64: png.base64EncodedString(), url: nil, mimeType: "image/png", alt: nil, width: 640, height: 400)
        let loader = ArtifactImageLoader()
        loader.load(ref, sessionKey: "fixture")
        let deadline = ContinuousClock.now + .seconds(15)
        while loader.cached(ref) == nil, !loader.hasFailed(ref), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let image = try #require(loader.cached(ref))
        #expect(image.width == 640 && image.height == 400)
    }
}
