import Foundation
import LoomCore
import XCTest

final class GlassProgramDrawingTests: XCTestCase {
    func testCroppedDrawAndEncodeMatchAndDistinguishFallbacks() throws {
        let scene = MetalGlassRecipe().scene(elements: [([110, 125, 60, 32], 16)])
        let plan = try XCTUnwrap(MetalGlassPlan(scene: scene, pad: 8))
        let frame = GlassProgramFrame.crop(plan)
        let shape = try XCTUnwrap(GlassProgramDrawing.shape(path: Optional<Int>.none, rect: .zero, dark: false, group: [], smoothness: 0, clamp: 0) { _, _ in
            XCTFail("Analytic glass has no outline")
            return nil
        })
        let glass = GlassProgramGlass(plan: plan, shape: shape)
        let reference = GlassProgramBuilder(frame: frame)
        XCTAssertTrue(reference.glass(GlassProgramGlass(plan: plan)))
        let expected = try XCTUnwrap(reference.finish()?.encoded())
        var sent: [Data] = []
        var misses: [String] = []
        func draw(accept: Bool = true, _ build: (GlassProgramBuilder) -> Bool) -> Bool {
            GlassProgramDrawing.draw(frame: frame, build: build, encode: { sent.append($0); return accept },
                                     missed: { misses.append($0); return false })
        }
        XCTAssertEqual(GlassProgramDrawing.encode(frame: frame) { _ in true }, [])
        XCTAssertNil(GlassProgramDrawing.encode(frame: frame) { _ in false })
        XCTAssertNil(GlassProgramDrawing.encode(frame: frame) { builder in
            _ = builder.glass(glass, beforeRim: { _ in false })
            return true
        })
        XCTAssertEqual(GlassProgramDrawing.encode(frame: frame) { $0.glass(glass) }, expected)
        XCTAssertTrue(draw { _ in true })
        XCTAssertFalse(draw { _ in false })
        XCTAssertFalse(draw { builder in
            _ = builder.glass(glass, beforeRim: { _ in false })
            return true
        })
        XCTAssertTrue(sent.isEmpty)
        XCTAssertTrue(draw { $0.glass(glass) })
        XCTAssertFalse(draw(accept: false) { $0.glass(glass) })
        XCTAssertEqual(sent, [Data(expected), Data(expected)])
        XCTAssertEqual(misses, ["the glass has no program", "the program is not valid", "the renderer refused the program"])
    }

    func testMixedGroupPreservesOrderAndRejectsAnIncompleteOutline() throws {
        let rect = CGRect(x: -3, y: 7, width: 90, height: 40)
        let part = CGRect(x: 8, y: 12, width: 24, height: 18)
        let rounded = MetalGlassElement(frame: [40, 16, 20, 20], cornerRadius: 8)
        let group: [(path: Int, rect: CGRect, rounded: MetalGlassElement?)] = [(1, part, nil), (2, rect, rounded)]
        var requested = [Int]()
        func shape(path: Int? = nil, missing: Int? = nil) -> GlassProgramShape? {
            GlassProgramDrawing.shape(path: path, rect: rect, dark: true, group: group, smoothness: 6, clamp: 9) { id, bounds in
                requested.append(id)
                guard id != missing else { return nil }
                return GlassProgramOutline(steps: [], box: [], rect: bounds.glassBox)
            }
        }
        guard case let .group(members, box, smoothing, clamp) = try XCTUnwrap(shape()),
              members.count == 2, case let .path(outline) = members[0], case let .rounded(element, frame) = members[1] else { return XCTFail() }
        XCTAssertEqual(box, [-3, 7, 90, 40])
        XCTAssertEqual(CGRect(glassBox: box), rect)
        XCTAssertEqual(GlassProgramOutline.list(rect), rect.glassBox)
        XCTAssertEqual(smoothing, 6)
        XCTAssertEqual(clamp, 9)
        XCTAssertEqual(outline.rect, [8, 12, 24, 18])
        XCTAssertEqual(element, rounded)
        XCTAssertEqual(frame, box)
        XCTAssertNil(shape(missing: 1))
        guard case let .path(single, dark) = try XCTUnwrap(shape(path: 3)) else { return XCTFail() }
        XCTAssertTrue(dark)
        XCTAssertEqual(single.rect, box)
        XCTAssertNil(shape(path: 3, missing: 3))
        XCTAssertEqual(requested, [1, 1, 3, 3])
    }

    func testLensedContentUsesTheRowStrideAndKeepsAlpha() throws {
        let rect = CGRect(x: -0.5, y: 2, width: 1, height: 1)
        let bgra = Data([0, 3, 2, 1, 4, 7, 6, 5, 8, 99, 99, 99, 99, 11, 10, 9, 12, 15, 14, 13, 16]).dropFirst()
        let content = try XCTUnwrap(GlassProgramContent(bgra: bgra, width: 2, height: 2, bytesPerRow: 12, rect: rect))
        XCTAssertEqual(content.rgba, Array(1...16))
        XCTAssertEqual(content.rect, [-0.5, 2, 1, 1])
        let packed = try XCTUnwrap(GlassProgramContent(bgra: bgra, width: 2, height: 1, bytesPerRow: 8, rect: rect))
        XCTAssertEqual(packed.rgba, Array(1...8))
        for (width, height, stride) in [(0, 1, 8), (2, 0, 8), (2, 1, 7), (2, 2, 13), (2, Int.max, 8), (Int.max, 1, Int.max)] {
            XCTAssertNil(GlassProgramContent(bgra: bgra, width: width, height: height, bytesPerRow: stride, rect: rect))
        }
    }
}
