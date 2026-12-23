import LoomGeometry
import XCTest
@testable import LoomCore
@testable import LoomUI

final class ContextInkPlanTests: XCTestCase {
    private final class Recorder: LoomInkCanvas {
        typealias Shape = Character
        typealias Item = Int
        typealias Shadow = String

        var calls: [String] = []

        func save() { calls.append("save") }
        func restore() { calls.append("restore") }
        func concatenate(_ transform: CGAffineTransform) { calls.append("concatenate \(Double(transform.a)) \(Double(transform.tx)) \(Double(transform.ty))") }
        func clip(to shape: Character) { calls.append("clip \(shape)") }
        func clip(to rect: CGRect) { calls.append("clip \(text(rect))") }
        func clip(_ content: Int, to mask: Int) -> Bool {
            guard mask == 7 else { return false }
            calls.append("clip \(content) to \(mask)")
            return true
        }
        func beginLayer() { calls.append("layer") }
        func beginMask() { calls.append("mask") }
        func endLayer() { calls.append("end") }
        func draw(_ item: Int) { calls.append("draw \(item)") }
        func cast(_ shadow: String, of content: [LoomInkPlan<Recorder>]) { calls.append("cast \(shadow) of \(content.count)") }

        private func text(_ rect: CGRect) -> String { [rect.minX, rect.minY, rect.width, rect.height].map { "\(Double($0))" }.joined(separator: ",") }
    }

    private typealias Plan = LoomInkPlan<Recorder>

    private let page = CGRect(x: 0, y: 0, width: 100, height: 50)

    private func item(_ id: Int, _ x: CGFloat, _ y: CGFloat = 0, size: CGFloat = 10) -> Plan { .item(id, CGRect(x: x, y: y, width: size, height: size)) }

    private func replay(_ plans: [Plan], dirty: CGRect? = nil) -> [String] {
        let recorder = Recorder()
        Plan.replay(plans, on: recorder, dirtyRect: dirty ?? page)
        return recorder.calls
    }

    private func style(_ edit: (inout Style) -> Void) -> ElementStyle {
        let element = Element(node: 0, kind: .rect, scope: .empty)
        element.updateStyle(edit)
        return ElementStyle(element)
    }

    func testItemsAreDrawnInOrderAndOnlyInsideTheDirtyRect() {
        XCTAssertEqual(replay([item(2, 0), item(1, 20), item(3, 200)]), ["draw 2", "draw 1"])
        XCTAssertEqual(replay([item(2, 0), item(1, 20)], dirty: CGRect(x: 15, y: 0, width: 20, height: 20)), ["draw 1"])
    }

    func testAClipCoversItsContentAndIsCulledAsAWhole() {
        let frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        XCTAssertEqual(replay([.clip("c", frame, [item(1, 0), item(2, 200)]), item(3, 0)]), ["save", "clip c", "draw 1", "restore", "draw 3"])
        XCTAssertEqual(replay([.clip("c", frame, [item(1, 60)])], dirty: CGRect(x: 50, y: 0, width: 40, height: 40)), [])
    }

    func testOneItemUnderAnOutlineIsClippedWithoutLayers() {
        let frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        XCTAssertEqual(replay(Plan.masking([item(1, 0)], with: [item(7, 0)], in: frame)),
                       ["save", "clip 0.0,0.0,40.0,40.0", "clip 1 to 7", "draw 1", "restore"])
        let layered = ["save", "clip 0.0,0.0,40.0,40.0", "layer"]
        for (content, mask) in [([item(1, 0)], [item(8, 0)]), ([item(1, 0), item(2, 30)], [item(7, 0)]), ([item(1, 0)], [item(7, 0), item(7, 30)]),
                                ([.clip("c", frame, [item(1, 0)])], [item(7, 0)])] as [([Plan], [Plan])] {
            XCTAssertEqual(Array(replay(Plan.masking(content, with: mask, in: frame)).prefix(3)), layered)
        }
    }

    func testAMaskIsDrawnWholeOverItsContent() {
        let frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        let masked = Plan.masking([item(1, 0), item(2, 30)], with: [item(8, 0), item(9, 30)], in: frame)
        XCTAssertEqual(replay(masked, dirty: CGRect(x: 0, y: 0, width: 5, height: 5)),
                       ["save", "clip 0.0,0.0,40.0,40.0", "layer", "draw 1", "mask", "draw 8", "draw 9", "end", "end", "restore"])
        XCTAssertTrue(Plan.masking([], with: [item(8, 0)], in: frame).isEmpty)
        XCTAssertTrue(Plan.masking([item(1, 0)], with: [], in: frame).isEmpty)
    }

    func testATurnedElementMovesTheDirtyRectIntoItsOwnSpace() {
        let shift = LoomInkTurn.turned(CGAffineTransform(a: 2, b: 0, c: 0, d: 2, tx: 10, ty: 0))
        let turned = Plan.turning([item(1, 0), item(2, 60), item(3, 20)], by: shift)
        XCTAssertEqual(turned.first?.bounds, CGRect(x: 10, y: 0, width: 140, height: 20))
        XCTAssertEqual(replay(turned), ["save", "concatenate 2.0 10.0 0.0", "draw 1", "draw 3", "restore"])
        XCTAssertEqual(replay(Plan.turning([item(1, 0)], by: .none)), ["draw 1"])
        XCTAssertTrue(Plan.turning([item(1, 0)], by: .vanished).isEmpty)
        XCTAssertTrue(Plan.turning([], by: shift).isEmpty)
    }

    func testAShadowIsCastBeforeItsContentAndReachesFurther() {
        let shadow = Plan.shadowing([item(1, 0), item(2, 80)], with: "s", reaching: CGRect(x: -20, y: -20, width: 30, height: 30))
        XCTAssertEqual(shadow.first?.bounds, CGRect(x: -20, y: -20, width: 110, height: 30))
        XCTAssertEqual(replay(shadow), ["cast s of 2", "draw 1", "draw 2"])
        XCTAssertEqual(replay(shadow, dirty: CGRect(x: -15, y: -15, width: 5, height: 5)), ["cast s of 2"])
        XCTAssertEqual(Plan.box(of: [item(1, 0), item(2, 80, 20)]), CGRect(x: 0, y: 0, width: 90, height: 30))
        XCTAssertTrue(Plan.box(of: []).isNull)
    }

    func testAnElementTurnsAndScalesAroundItsAnchor() throws {
        let frame = CGRect(x: 10, y: 20, width: 40, height: 20)
        XCTAssertEqual(LoomInkTurn(style { _ in }, frame: frame), LoomInkTurn.none)
        for edit in [{ $0.scale = 0 }, { $0.scaleX = .infinity }, { $0.scaleY = 0 }] as [(inout Style) -> Void] {
            XCTAssertEqual(LoomInkTurn(style(edit), frame: frame), .vanished)
        }
        func corner(_ edit: (inout Style) -> Void) throws -> CGPoint {
            guard case let .turned(transform)? = LoomInkTurn(style(edit), frame: frame) else {
                XCTFail("not turned")
                return .zero
            }
            return CGPoint(x: frame.minX, y: frame.minY).applying(transform)
        }
        let quarter = try corner { $0.rotation = 90 }
        XCTAssertEqual(Double(quarter.x), 40, accuracy: 1e-9)
        XCTAssertEqual(Double(quarter.y), 10, accuracy: 1e-9)
        XCTAssertEqual(try corner { $0.scale = 2; $0.scaleX = 1.5 }, CGPoint(x: -30, y: 10))
        XCTAssertEqual(try corner { $0.scaleY = 0.5 }, CGPoint(x: 10, y: 25))
        XCTAssertEqual(try corner { $0.scale = 2; $0.anchor = .record(LoomRecord(["x": .int(0), "y": .int(1)])) }, CGPoint(x: 10, y: 0))
    }

    func testAMirroredElementIsNotTurned() {
        let element = Element(node: 0, kind: .image, scope: .empty)
        element.updateStyle { $0.flipsForRightToLeft = true }
        element.storedDirection = Element.directionRTL
        XCTAssertEqual(LoomInkTurn(ElementStyle(element), frame: page), LoomInkTurn.none)
        element.updateStyle { $0.rotation = 10 }
        XCTAssertNil(LoomInkTurn(ElementStyle(element), frame: page))
        element.updateStyle { $0.scale = 0 }
        XCTAssertEqual(LoomInkTurn(ElementStyle(element), frame: page), .vanished)
    }

    func testShadowSettings() throws {
        XCTAssertFalse(LoomInkShadow.isNeeded(by: style { _ in }))
        XCTAssertTrue(LoomInkShadow.isNeeded(by: style { $0.shadow = 6 }))
        XCTAssertTrue(LoomInkShadow.isNeeded(by: style { $0.shadowStyle = .record([:]) }))
        let plain = try XCTUnwrap(LoomInkShadow(style { $0.shadow = 6 }))
        XCTAssertFalse(plain.usesTheme)
        XCTAssertNil(plain.color)
        XCTAssertEqual([plain.radius, plain.opacity, plain.offset.width, plain.offset.height], [6, 0.18, 0, 2])
        XCTAssertFalse(plain.followsContent)
        func shadow(_ fields: [String: Value], _ edit: (inout Style) -> Void = { _ in }) -> LoomInkShadow? {
            LoomInkShadow(style { $0.shadow = 30; $0.shadowStyle = .record(LoomRecord(fields)); edit(&$0) })
        }
        let bare = try XCTUnwrap(shadow([:]))
        XCTAssertTrue(bare.usesTheme, "the theme picks the color of a shadow that names none")
        XCTAssertNil(bare.color)
        XCTAssertEqual([bare.radius, bare.opacity, bare.offset.width, bare.offset.height], [6, 0.18, 0, 2])
        let full = try XCTUnwrap(shadow(["radius": .int(9), "color": .string("accent"), "opacity": .double(0.5), "x": .int(-4), "y": .int(7)]))
        XCTAssertEqual(full.color, ColorRef(.string("accent")))
        XCTAssertEqual([full.radius, full.opacity, full.offset.width, full.offset.height], [9, 0.5, -4, 7])
        XCTAssertEqual(shadow(["radius": .int(9)])?.offset.height, 3)
        XCTAssertEqual(shadow(["opacity": .int(3)])?.opacity, 1)
        XCTAssertEqual(shadow(["opacity": .int(-3)])?.opacity, 0)
        XCTAssertEqual(shadow(["path": .bool(false)])?.followsContent, true)
        XCTAssertEqual(shadow(["path": .bool(true)])?.followsContent, false)
        XCTAssertEqual(shadow([:]) { $0.pathData = "M0 0L1 1" }?.followsContent, true)
        XCTAssertNil(shadow(["radius": .int(-1)]))
        XCTAssertNil(shadow(["radius": .double(.infinity), "y": .int(1)]))
        XCTAssertNil(shadow(["x": .double(.nan)]))
        XCTAssertNil(shadow(["y": .double(.infinity)]))
        XCTAssertNil(shadow([:]) { $0.clip = true })
    }

    func testAShadowRasterCoversWholePixels() throws {
        let shadow = try XCTUnwrap(LoomInkShadow(style { $0.shadowStyle = .record(LoomRecord(["radius": .int(2), "x": .int(3), "y": .int(-1)])) }))
        let box = CGRect(x: 10, y: 10, width: 20.25, height: 10)
        XCTAssertEqual(shadow.extent(of: box), CGRect(x: 7, y: 3, width: 32.25, height: 22))
        let raster = try XCTUnwrap(shadow.raster(of: box, scale: 2))
        XCTAssertEqual(raster.pixels, CGRect(x: 14, y: 6, width: 65, height: 44))
        XCTAssertEqual(raster.area, CGRect(x: 7, y: 3, width: 32.5, height: 22))
        XCTAssertEqual(raster.away, 71)
        XCTAssertEqual(raster.offset, CGSize(width: 148, height: 2))
        XCTAssertEqual(raster.blur, 8)
        XCTAssertNil(shadow.raster(of: box, scale: 0))
        XCTAssertNil(shadow.raster(of: CGRect(x: 0, y: 0, width: 9000, height: 10), scale: 1))
        XCTAssertNil(shadow.raster(of: CGRect(x: 1e10, y: 0, width: 10, height: 10), scale: 1))
    }

    func testAPictureIsRasterizedInQuarterSteps() {
        func scale(_ a: CGFloat, _ b: CGFloat = 0, _ c: CGFloat = 0, _ d: CGFloat? = nil) -> CGFloat {
            LoomInkPicture.rasterScale(CGAffineTransform(a: a, b: b, c: c, d: d ?? a, tx: 0, ty: 0))
        }
        XCTAssertEqual(scale(2), 2)
        XCTAssertEqual(scale(1.2), 1.25)
        XCTAssertEqual(scale(0.4), 1)
        XCTAssertEqual(scale(1, 0, 0, -3), 3)
        XCTAssertEqual(scale(0, 2, -2, 0), 2)
        XCTAssertEqual(LoomInkPicture.deviceScale(CGAffineTransform(a: 3, b: 4, c: 0, d: 1, tx: 0, ty: 0)), 5)
    }

    func testPictureModes() {
        let bounds = CGRect(x: 10, y: 0, width: 40, height: 20), pixels = CGSize(width: 40, height: 40)
        func rect(_ mode: String) -> CGRect { LoomInkPicture.rect(pixels: pixels, in: bounds, mode: mode, imageScale: 2) }
        for mode in ["stretch", "resize"] { XCTAssertEqual(rect(mode), bounds, mode) }
        XCTAssertEqual(rect("center"), CGRect(x: 20, y: 0, width: 20, height: 20))
        for mode in ["fill", "aspectFill"] { XCTAssertEqual(rect(mode), CGRect(x: 10, y: -10, width: 40, height: 40), mode) }
        for mode in ["fit", "aspect", "", "original"] { XCTAssertEqual(rect(mode), CGRect(x: 20, y: 0, width: 20, height: 20), mode) }
        XCTAssertEqual(LoomInkPicture.rect(pixels: pixels, in: bounds, mode: "center", imageScale: 1), CGRect(x: 10, y: -10, width: 40, height: 40))
    }
}
