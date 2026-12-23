@testable import LoomUI
import XCTest

final class MetalGlassLossyTextureTests: XCTestCase {
    func testCapturesGrowToWholeCompressionBlocks() {
        XCTAssertEqual(MetalGlassLossyTexture.capture(width: 64, height: 128), MetalGlassLossyTexture(width: 64, height: 128, mips: 1))
        XCTAssertEqual(MetalGlassLossyTexture.capture(width: 65, height: 1), MetalGlassLossyTexture(width: 128, height: 64, mips: 1))
        XCTAssertEqual(MetalGlassLossyTexture.capture(width: 300, height: 191), MetalGlassLossyTexture(width: 320, height: 192, mips: 1))
    }

    func testCapturesInOneBlockShareATextureAndPyramidsDoNot() {
        XCTAssertEqual(MetalGlassLossyTexture.capture(width: 257, height: 10).key, MetalGlassLossyTexture.capture(width: 320, height: 64).key)
        XCTAssertEqual(MetalGlassLossyTexture(width: 320, height: 64, mips: 4).key, "lossy/320x64/4")
        XCTAssertNotEqual(MetalGlassLossyTexture(width: 320, height: 64, mips: 4).key, MetalGlassLossyTexture.capture(width: 320, height: 64).key)
        XCTAssertNotEqual(MetalGlassLossyTexture(width: 64, height: 320, mips: 1).key, MetalGlassLossyTexture(width: 320, height: 64, mips: 1).key)
    }
}
