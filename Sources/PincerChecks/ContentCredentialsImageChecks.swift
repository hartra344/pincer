import Foundation
@testable import PincerKit

/// AI-generated PNGs (OpenAI's gpt-image) carry a C2PA manifest whose icon is an SVG, a few hundred bytes in.
/// They must decode as raster images, not go to the SVG rasterizer, which on iOS drew a broken image.
@MainActor func runContentCredentialsImageChecks() async {
    let png = DemoGateway.chartPNG()
    check(png.prefix(2048).range(of: Data("<svg".utf8)) != nil && !SVGSource.isSVG(png),
          "a PNG whose C2PA icon is an SVG isn't sniffed as SVG")
    check(SVGSource.isSVG(Data("\u{FEFF}<?xml version=\"1.0\"?><!-- é --><svg/>".utf8)), "SVG with BOM, prolog and comment still sniffed")
    let ref = ImageRef(artifactId: nil, base64: png.base64EncodedString(), url: nil, mimeType: "image/png", alt: nil, width: 640, height: 400)
    let loader = ArtifactImageLoader()
    loader.load(ref, sessionKey: "content-credentials")
    let settled = await waitFor("credentialed PNG") { loader.cached(ref) != nil || loader.hasFailed(ref) }
    let image = loader.cached(ref)
    check(settled && image?.width == 640 && image?.height == 400, "a PNG whose C2PA icon is an SVG decodes as a raster")
}
