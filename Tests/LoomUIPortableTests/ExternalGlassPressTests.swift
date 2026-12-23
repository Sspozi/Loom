import XCTest
import LoomCompiler
import LoomCore
@testable import LoomUI

final class ExternalGlassPressTests: XCTestCase {
    func testMatchingRootIsTheFallbackWhenNoGlassMatches() throws {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(#"""
        ZStack {
            Rect().id("send")
            Rect().glass(radius: 6, interactive: true).id("other")
        }.id("send")
        """#))
        var visited: [Element] = []
        let target = LoomExternalGlassPress.element(id: "send", in: runtime.root) {
            visited.append($0)
            return false
        }
        XCTAssertTrue(target === runtime.root)
        XCTAssertEqual(visited.count, 2)
        XCTAssertTrue(visited.first === runtime.root)
        XCTAssertNil(LoomExternalGlassPress.element(id: "absent", in: runtime.root) { _ in
            XCTFail("A different ID should not need a layer lookup")
            return true
        })
    }

    func testFirstInteractiveOrHostedMatchWinsInTreeOrder() throws {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(#"""
        ZStack {
            Rect().id("send")
            ZStack {
                Rect().id("send")
                Rect().glass(radius: 8, interactive: true).id("send")
            }
            Rect().id("send")
        }
        """#))
        let root = try XCTUnwrap(runtime.root)
        let nested = try XCTUnwrap(root.children.dropFirst().first)
        let hosted = try XCTUnwrap(nested.children.first)
        let interactive = try XCTUnwrap(nested.children.last)
        var probes = 0
        let first = LoomExternalGlassPress.element(id: "send", in: root) {
            probes += 1
            return $0 === hosted
        }
        XCTAssertTrue(first === hosted)
        XCTAssertEqual(probes, 2)
        probes = 0
        let second = LoomExternalGlassPress.element(id: "send", in: root) {
            probes += 1
            return $0 === root.children.last
        }
        XCTAssertTrue(second === interactive)
        XCTAssertEqual(probes, 3)
    }

    func testReleasingAButtonStillRestoresItsScaleWhenPressesAreDisabled() {
        var applied: [Bool] = []
        func press(_ on: Bool, allowed: Bool, scale: CGFloat = 0.95, layer: Int? = 7) -> Bool {
            LoomExternalGlassPress.scale(scale, on: on, layer: layer, allowed: allowed) {
                XCTAssertEqual($0, 7)
                applied.append(on)
            }
        }
        XCTAssertFalse(press(true, allowed: true, scale: 1))
        XCTAssertFalse(press(true, allowed: false, layer: nil))
        XCTAssertTrue(press(true, allowed: true))
        XCTAssertTrue(press(false, allowed: false))
        XCTAssertTrue(press(true, allowed: false))
        XCTAssertEqual(applied, [true, false])
    }

    func testOnlyGroupedGlassUsesAPlacedLayer() {
        XCTAssertEqual(LoomExternalGlassPress.target(grouped: true, placed: 3, own: 1), 3)
        XCTAssertEqual(LoomExternalGlassPress.target(grouped: true, placed: nil, own: 1), 1)
        XCTAssertEqual(LoomExternalGlassPress.target(grouped: false, placed: 3, own: 1), 1)
    }

    func testUnneededPlatformReadsAreSkipped() {
        func unused<T>(_ value: T) -> T {
            XCTFail("Unexpected platform query")
            return value
        }
        XCTAssertFalse(LoomExternalGlassPress.scale(1, on: true, layer: unused(1), allowed: unused(true)) { _ in XCTFail() })
        XCTAssertTrue(LoomExternalGlassPress.scale(0.9, on: false, layer: 1, allowed: unused(true)) { _ in })
        XCTAssertEqual(LoomExternalGlassPress.target(grouped: false, placed: unused(2), own: 1), 1)
        XCTAssertEqual(LoomExternalGlassPress.frame(animated: true, presentation: .zero, model: unused(.null)), .zero)
    }

    func testTheFrameFollowsOnlyAnActivePresentation() {
        let model = CGRect(x: 4, y: 6, width: 12, height: 20)
        let shown = model.offsetBy(dx: 5, dy: 7)
        var reads = 0
        func presentation() -> CGRect? {
            reads += 1
            return shown
        }
        XCTAssertEqual(LoomExternalGlassPress.frame(animated: false, presentation: presentation(), model: model), model)
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(LoomExternalGlassPress.frame(animated: true, presentation: nil, model: model), model)
        XCTAssertEqual(LoomExternalGlassPress.frame(animated: true, presentation: presentation(), model: model), shown)
        XCTAssertEqual(reads, 1)
    }
}
