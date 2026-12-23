import LoomCore
import XCTest
@testable import LoomUI

final class MagnifyInteractionTests: XCTestCase {
    private let canvas = LoomMagnifyModel.Canvas(size: CGSize(width: 240, height: 160), scale: 2)
    private let content = CGSize(width: 160, height: 100)
    private var queue: [(delay: Double, item: DispatchWorkItem)] = []

    private func make() -> LoomMagnifyInteraction {
        LoomMagnifyInteraction(contentSize: content) { [unowned self] in queue.append(($0, $1)) }
    }

    private func deliver() {
        let scheduled = queue.sorted { $0.delay < $1.delay }
        queue.removeAll()
        for entry in scheduled { entry.item.perform() }
    }

    func testCenterZoomPlacesBeforeReportingAndCoalescesRepeatedSteps() {
        let interaction = make()
        var frame = interaction.model.centered(in: canvas)
        var reports: [CGFloat] = []
        interaction.onMagnify = { reports.append($0) }
        for _ in 0..<2 {
            interaction.zoomAroundCenter(by: 0.5, from: frame, in: canvas) { next, animated in
                XCTAssertTrue(animated)
                frame = next
            }
        }
        XCTAssertEqual(frame, CGRect(x: -40, y: -20, width: 320, height: 200))
        XCTAssertEqual(queue.map { $0.delay }, [0.2, 0.2])
        XCTAssertTrue(queue.first?.item.isCancelled == true)
        XCTAssertTrue(reports.isEmpty)
        deliver()
        XCTAssertEqual(reports, [2])
        interaction.model.maximum = 2
        interaction.zoomAroundCenter(by: 1, from: frame, in: canvas) { _, _ in XCTFail() }
        deliver()
        XCTAssertEqual(reports, [2])
    }

    func testPinchCapturesTheSizeButReadsTheLatestZoomWhenDelivered() {
        let interaction = make()
        var sizes: [CGSize] = []
        var reports: [CGFloat] = []
        interaction.onSmartSize = { sizes.append($0) }
        interaction.onMagnify = { reports.append($0) }
        var frame = interaction.model.centered(in: canvas)
        frame = interaction.model.zoom(by: 1, at: .zero, from: frame, in: canvas) ?? .null
        interaction.pinch(.cancelled, scale: canvas.scale)
        XCTAssertEqual(queue.map { $0.delay }, [0.3, 0.2])
        _ = interaction.model.zoom(by: 1, at: .zero, from: frame, in: canvas)
        deliver()
        XCTAssertEqual(sizes, [CGSize(width: 320, height: 200)])
        XCTAssertEqual(reports, [3])
    }

    func testNewPinchOnlyCancelsPendingSizeAndDoesNotReadTheScale() {
        let interaction = make()
        _ = interaction.model.zoom(by: 1, at: .zero, from: interaction.model.centered(in: canvas), in: canvas)
        var sizes: [CGSize] = []
        var reports: [CGFloat] = []
        interaction.onSmartSize = { sizes.append($0) }
        interaction.onMagnify = { reports.append($0) }
        interaction.smartMagnify(scale: 2)
        XCTAssertEqual(queue.map { $0.delay }, [0.2, 0.2])
        func unexpectedScale() -> CGFloat { XCTFail(); return 2 }
        interaction.pinch(.began, scale: unexpectedScale())
        interaction.pinch(.changed, scale: unexpectedScale())
        deliver()
        XCTAssertTrue(sizes.isEmpty)
        XCTAssertEqual(reports, [2])
        interaction.pinch(.ended, scale: 2)
        deliver()
        XCTAssertEqual(sizes, [CGSize(width: 320, height: 200)])
        XCTAssertEqual(reports, [2])
    }

    func testMagnifyCallbackCanDetachBeforeThePinchSizeArrives() {
        let interaction = make()
        let fitted = interaction.model.centered(in: canvas)
        _ = interaction.model.zoom(by: 1, at: .zero, from: fitted, in: canvas)
        var zoom: CGFloat?
        interaction.onMagnify = { [weak interaction] value in
            zoom = value
            interaction?.detach()
        }
        interaction.onSmartSize = { _ in XCTFail() }
        interaction.pinch(.ended, scale: 2)
        deliver()
        XCTAssertEqual(zoom, 2)
    }

    func testResetAndDetachDropStaleSizesAndAllowNewReports() {
        let interaction = make()
        var sizes: [CGSize] = []
        var reports: [CGFloat] = []
        interaction.onSmartSize = { sizes.append($0) }
        interaction.onMagnify = { reports.append($0) }
        let fitted = interaction.model.centered(in: canvas)
        _ = interaction.model.zoom(by: 1, at: .zero, from: fitted, in: canvas)
        interaction.smartMagnify(scale: 2)
        XCTAssertEqual(interaction.reset(in: canvas), fitted)
        deliver()
        XCTAssertTrue(sizes.isEmpty)
        XCTAssertTrue(reports.isEmpty)
        _ = interaction.model.zoom(by: 1, at: .zero, from: fitted, in: canvas)
        interaction.smartMagnify(scale: 2)
        interaction.detach()
        XCTAssertTrue(queue.allSatisfy { $0.item.isCancelled })
        deliver()
        XCTAssertTrue(sizes.isEmpty)
        XCTAssertTrue(reports.isEmpty)
        interaction.smartMagnify(scale: 2)
        deliver()
        XCTAssertEqual(sizes, [CGSize(width: 320, height: 200)])
        XCTAssertEqual(reports, [2])
    }

    func testScheduledReportsDoNotRetainTheInteraction() {
        weak var held: LoomMagnifyInteraction?
        do {
            let interaction = make()
            held = interaction
            interaction.smartMagnify(scale: 2)
        }
        XCTAssertNil(held)
        deliver()
    }
}
