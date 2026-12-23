import XCTest
@testable import LoomUI

final class GlassWaveLayoutTests: XCTestCase {
    func testAtlasLayoutPacksAcrossThreePhasesAndComputesSlotRects() {
        let sizes = [(width: 10, height: 8), (width: 10, height: 12), (width: 6, height: 4)]
        let layout = LoomGlassWaveLayout.atlasLayout(sizes)
        XCTAssertEqual(layout.width, 14)
        XCTAssertEqual(layout.slots.count, LoomGlassWaveLayout.phases)
        XCTAssertEqual(layout.slots[0].count, 3)
        XCTAssertEqual(layout.slots[0][0], LoomGlassWaveSlot(x: 1, y: 1, width: 10, height: 8))
        XCTAssertEqual(layout.slots[0][1], LoomGlassWaveSlot(x: 1, y: 11, width: 10, height: 12))
        XCTAssertEqual(layout.slots[0][2], LoomGlassWaveSlot(x: 1, y: 25, width: 6, height: 4))
        XCTAssertEqual(layout.slots[1][0].y, 31)
        XCTAssertEqual(layout.height, 90)

        let rect = LoomGlassWaveLayout.slotRect(layout.slots[0][0], textureWidth: 100, textureHeight: 200)
        XCTAssertEqual(rect.origin.x, 0.01, accuracy: 0.0001)
        XCTAssertEqual(rect.origin.y, 0.005, accuracy: 0.0001)
        XCTAssertEqual(rect.size.width, 0.1, accuracy: 0.0001)
        XCTAssertEqual(rect.size.height, 0.04, accuracy: 0.0001)
        XCTAssertTrue(LoomGlassWaveLayout.sizesMatch(sizes, sizes))
        XCTAssertFalse(LoomGlassWaveLayout.sizesMatch(sizes, [(width: 10, height: 8)]))
    }

    func testUniformsLayoutForPlainAndDiscModes() {
        let colors: [Float] = [1, 0, 0, 1]
        let slot = LoomGlassWaveSlot(x: 2, y: 4, width: 40, height: 20)
        let plain = LoomGlassWaveLayout.uniforms(colors: colors, size: CGSize(width: 40, height: 20), slot: slot, mode: .glass, dark: false, crests: 2, disc: false)
        XCTAssertEqual(plain.count, 4 + 12 + 12 + 20)
        XCTAssertEqual(plain[15], 0.3, accuracy: 0.0001)
        XCTAssertEqual(plain[42], 1.0, accuracy: 0.0001)
        XCTAssertEqual(plain[43], 1.0, accuracy: 0.0001)
        XCTAssertEqual(plain[46], 0.0, accuracy: 0.0001)

        let disc = LoomGlassWaveLayout.uniforms(colors: colors, size: CGSize(width: 40, height: 20), slot: slot, mode: .flat, dark: true, crests: 1, disc: true)
        XCTAssertEqual(disc.count, 4 + 12 + 12 + 20)
        XCTAssertEqual(disc[15], 0.82, accuracy: 0.0001)
        XCTAssertEqual(disc[34], 0.0, accuracy: 0.0001)
        XCTAssertEqual(disc[42], 2.0, accuracy: 0.0001)
        XCTAssertEqual(disc[43], 2.0, accuracy: 0.0001)
        XCTAssertEqual(disc[46], 1.0, accuracy: 0.0001)
    }

    func testSlotsNeverOverlapAndMapsShareARow() {
        for sizes in [[(1952, 160), (1952, 160), (976, 160), (976, 160)], [(300, 80), (300, 80), (300, 80), (300, 80)], [(601, 83)]] as [[(width: Int, height: Int)]] {
            let layout = LoomGlassWaveLayout.atlasLayout(sizes)
            let cells = layout.slots.flatMap { $0 }.map { CGRect(x: $0.x - 1, y: $0.y - 1, width: $0.width + 2, height: $0.height + 2) }
            XCTAssertEqual(cells.count, sizes.count * LoomGlassWaveLayout.phases)
            for (i, a) in cells.enumerated() {
                XCTAssertTrue(CGRect(x: 0, y: 0, width: layout.width, height: layout.height).contains(a))
                for b in cells[(i + 1)...] { XCTAssertTrue(a.intersection(b).isEmpty) }
            }
        }
        XCTAssertEqual(LoomGlassWaveLayout.atlasLayout([(1952, 160), (1952, 160), (976, 160), (976, 160)]).height, 3 * 3 * 162)
    }
}
