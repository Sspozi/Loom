import LoomCore
import XCTest

final class MagnifyModelTests: XCTestCase {
    private let canvas = LoomMagnifyModel.Canvas(size: CGSize(width: 240, height: 160), scale: 2)
    private let fitted = CGRect(x: 40, y: 30, width: 160, height: 100)

    private func magnified(by delta: CGFloat, content: CGSize = CGSize(width: 160, height: 100)) -> (LoomMagnifyModel, CGRect) {
        var model = LoomMagnifyModel(contentSize: content)
        let frame = model.zoom(by: delta, at: CGPoint(x: 120, y: 80), from: model.centered(in: canvas), in: canvas)
        return (model, frame ?? .null)
    }

    private func wheel(dx: CGFloat = 0, dy: CGFloat = 0, momentum: LoomEventPhase = [], command: Bool = false, precise: Bool = true, inverted: Bool = false) -> InputEventStub {
        let event = InputEventStub(dx: dx, dy: dy, momentum: momentum)
        event.eventModifiers = command ? .command : []
        event.hasPreciseScrollingDeltas = precise
        event.isDirectionInvertedFromDevice = inverted
        return event
    }

    func testContentIsCenteredAtWholePixels() {
        let model = LoomMagnifyModel(contentSize: CGSize(width: 101.3, height: 79.7))
        XCTAssertEqual(model.magnifiedSize(scale: 2), CGSize(width: 101, height: 79.5))
        XCTAssertEqual(model.magnifiedSize(scale: 0), CGSize(width: 101, height: 79))
        XCTAssertEqual(model.centered(in: canvas), CGRect(x: 70, y: 40, width: 101, height: 79.5))
        XCTAssertEqual(LoomMagnifyModel(contentSize: .zero).centered(in: canvas), CGRect(x: 120, y: 80, width: 0, height: 0))
    }

    func testZoomKeepsThePointUnderThePointerAndStopsAtTheEdges() {
        var (model, frame) = magnified(by: 1)
        XCTAssertEqual(frame, CGRect(x: -40, y: -20, width: 320, height: 200))
        frame = model.zoom(by: 1, at: CGPoint(x: 120, y: 80), from: frame, in: canvas) ?? .null
        XCTAssertEqual(frame, CGRect(x: -120, y: -70, width: 480, height: 300))
        XCTAssertEqual(model.unmagnified(frame), CGRect(x: -40, y: -70.0 / 3, width: 160, height: 100))

        var corner = LoomMagnifyModel(contentSize: CGSize(width: 160, height: 100))
        XCTAssertEqual(corner.zoom(by: 1, at: CGPoint(x: 60, y: 50), from: fitted, in: canvas), CGRect(x: 0, y: 0, width: 320, height: 200))
        corner.reset()
        XCTAssertEqual(corner.zoom(by: 1, at: CGPoint(x: 199, y: 129), from: fitted, in: canvas), CGRect(x: -80, y: -40, width: 320, height: 200))
        corner.reset()
        XCTAssertEqual(corner.zoom(by: 1, at: CGPoint(x: 10, y: 50), from: fitted, in: canvas), CGRect(x: -40, y: -20, width: 320, height: 200))
    }

    func testAnAxisThatStillFitsStaysCentered() {
        let (model, frame) = magnified(by: 2, content: CGSize(width: 160, height: 20))
        XCTAssertEqual(frame, CGRect(x: -120, y: 50, width: 480, height: 60))
        XCTAssertEqual(model.scrolled(frame.origin, by: wheel(dx: 30, dy: 30), in: canvas), CGPoint(x: -90, y: 50))
    }

    func testZoomStaysBetweenTheLimits() {
        var (model, frame) = magnified(by: 20)
        XCTAssertEqual(model.magnify, 8)
        XCTAssertNil(model.zoom(by: 1, at: CGPoint(x: 120, y: 80), from: frame, in: canvas))
        frame = model.zoom(by: -20, at: CGPoint(x: 120, y: 80), from: frame, in: canvas) ?? .null
        XCTAssertEqual(model.magnify, 1)
        XCTAssertEqual(frame, fitted)
        XCTAssertNil(model.zoom(by: .nan, at: .zero, from: frame, in: canvas))
        model.minimum = 0.25
        XCTAssertEqual(model.zoom(by: -20, at: CGPoint(x: 120, y: 80), from: frame, in: canvas), CGRect(x: 100, y: 68, width: 40, height: 25))
    }

    func testSmartZoomFillsTheCanvasAndGoesBack() {
        XCTAssertEqual(LoomMagnifyModel(contentSize: CGSize(width: 160, height: 100)).smartStep(in: canvas), 1)
        XCTAssertEqual(LoomMagnifyModel(contentSize: CGSize(width: 20, height: 100)).smartStep(in: canvas), 2)
        XCTAssertEqual(LoomMagnifyModel(contentSize: CGSize(width: 480, height: 320)).smartStep(in: canvas), 0)
        XCTAssertEqual(magnified(by: 2.5).0.smartStep(in: canvas), -2.5)
    }

    func testOnlyARealContentResizeMovesTheContent() {
        var model = LoomMagnifyModel(contentSize: CGSize(width: 160, height: 100))
        XCTAssertFalse(model.resize(to: CGSize(width: 161, height: 99)))
        XCTAssertEqual(model.contentSize, CGSize(width: 161, height: 99))
        XCTAssertTrue(model.resize(to: CGSize(width: 161, height: 101)))
        XCTAssertEqual(model.centered(in: canvas), CGRect(x: 40, y: 30, width: 161, height: 101))
    }

    func testLayoutCentersInTheNewSizeOnceAndKeepsThePinchAnchor() {
        var model = LoomMagnifyModel(contentSize: CGSize(width: 160, height: 100))
        XCTAssertEqual(model.layout(canvas.size, content: model.contentSize), fitted)
        XCTAssertNil(model.layout(canvas.size, content: model.contentSize))
        let frame = model.zoom(by: 1, at: CGPoint(x: 60, y: 50), from: fitted, in: canvas) ?? .null
        XCTAssertNil(model.layout(canvas.size, content: frame.size))
        XCTAssertEqual(model.layout(CGSize(width: 400, height: 240), content: frame.size), CGRect(x: 40, y: 20, width: 320, height: 200))
    }

    func testDragMovesTheContentWithinItsEdges() {
        var (model, frame) = magnified(by: 2)
        XCTAssertEqual(model.dragged(frame.origin, to: CGPoint(x: 157, y: 51), in: canvas), frame.origin)
        model.press(at: CGPoint(x: 120, y: 80), content: frame.origin)
        XCTAssertEqual(model.dragged(frame.origin, to: CGPoint(x: 157, y: 51), in: canvas), CGPoint(x: -83, y: -99))
        XCTAssertEqual(model.dragged(CGPoint(x: -83, y: -99), to: CGPoint(x: 400, y: -200), in: canvas), CGPoint(x: 0, y: -140))
        model.release()
        XCTAssertEqual(model.dragged(frame.origin, to: CGPoint(x: 157, y: 51), in: canvas), frame.origin)
        frame = model.zoom(by: -2, at: CGPoint(x: 120, y: 80), from: frame, in: canvas) ?? .null
        model.press(at: CGPoint(x: 120, y: 80), content: frame.origin)
        XCTAssertEqual(model.dragged(frame.origin, to: CGPoint(x: 157, y: 51), in: canvas), frame.origin)
    }

    func testADragCanStartOnTheLeftOrBottomEdge() {
        var (model, frame) = magnified(by: 2)
        model.press(at: CGPoint(x: 0, y: 80), content: frame.origin)
        XCTAssertEqual(model.dragged(frame.origin, to: CGPoint(x: 30, y: 80), in: canvas), CGPoint(x: -90, y: -70))
        frame.origin = CGPoint(x: -90, y: -70)
        model.press(at: .zero, content: frame.origin)
        XCTAssertEqual(model.dragged(frame.origin, to: CGPoint(x: 0, y: 25), in: canvas), CGPoint(x: -90, y: -45))
    }

    func testTheWheelScrollsTheMovedAxisOnly() {
        let (model, frame) = magnified(by: 2)
        XCTAssertEqual(model.scrolled(frame.origin, by: wheel(dx: -23, dy: 17), in: canvas), CGPoint(x: -143, y: -87))
        XCTAssertEqual(model.scrolled(frame.origin, by: wheel(dx: 5000), in: canvas), CGPoint(x: 0, y: -70))
        XCTAssertEqual(model.scrolled(CGPoint(x: -120.3, y: -50.3), by: wheel(dy: -10), in: canvas), CGPoint(x: -120.3, y: -40.5))
        XCTAssertEqual(model.scrolled(CGPoint(x: -120.3, y: -50.3), by: wheel(), in: canvas), CGPoint(x: -120.3, y: -50.3))
    }

    func testTheWheelZoomsWithCommandAndPassesScrollsOnAtTheSmallestSize() {
        var model = LoomMagnifyModel(contentSize: CGSize(width: 160, height: 100))
        XCTAssertEqual(model.wheel(wheel(dy: 10)), .scroll(forwards: true, pans: true))
        XCTAssertEqual(model.wheel(wheel(dy: 10, momentum: .changed, command: true)), .ignore)
        XCTAssertEqual(model.wheel(wheel(command: true)), .zoom(0))
        XCTAssertEqual(model.wheel(wheel(dy: 10, command: true)), .zoom(exp(0.1) - 1))
        XCTAssertEqual(model.wheel(wheel(dy: -10, command: true, inverted: true)), .zoom(exp(0.1) - 1))
        XCTAssertEqual(model.wheel(wheel(dy: 2, command: true, precise: false)), .zoom(exp(0.3) - 1))
        model = magnified(by: 0.5).0
        XCTAssertEqual(model.wheel(wheel(dy: 10)), .scroll(forwards: false, pans: true))
        XCTAssertEqual(model.wheel(wheel(dy: -100, command: true)), .zoom(-0.5))
        for kind in [LoomEventKind.magnify, .smartMagnify] {
            let event = wheel(dy: 10, command: true)
            event.eventKind = kind
            XCTAssertEqual(model.wheel(event), .scroll(forwards: false, pans: false))
        }
    }

    func testEachNewZoomAndSizeIsReportedOnce() {
        var (model, frame) = magnified(by: 1)
        XCTAssertEqual(model.takeMagnify(), 2)
        XCTAssertNil(model.takeMagnify())
        XCTAssertEqual(model.takeSize(frame.size), frame.size)
        XCTAssertNil(model.takeSize(frame.size))
        model.reset()
        XCTAssertNil(model.takeMagnify())
        XCTAssertNil(model.takeSize(CGSize(width: 160, height: 100)))
        frame = model.zoom(by: 1, at: CGPoint(x: 120, y: 80), from: fitted, in: canvas) ?? .null
        XCTAssertEqual(model.takeMagnify(), 2)
        XCTAssertEqual(model.takeSize(frame.size), frame.size)
    }

    func testAPinchReportsAtItsEndAndDropsTheLastSizeAtItsStart() {
        XCTAssertEqual(LoomMagnifyModel.pinchReport(.began), .cancelSize)
        XCTAssertEqual(LoomMagnifyModel.pinchReport(.ended), .schedule)
        XCTAssertEqual(LoomMagnifyModel.pinchReport(.cancelled), .schedule)
        XCTAssertEqual(LoomMagnifyModel.pinchReport(.changed), .none)
        XCTAssertEqual(LoomMagnifyModel.pinchReport([]), .none)
    }
}
