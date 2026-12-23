import XCTest
@testable import LoomUI

final class ModalResizeMotionTests: XCTestCase {
    private final class Layer: ModalMotionLayer {
        enum Step: Equatable {
            case animate(ModalMotionTrack, Double)
            case stop(ModalMotionKey)
        }

        var bounds = CGRect(x: 0, y: 0, width: 100, height: 60)
        var presentedOrigin: CGPoint?
        var presentedSize: CGSize?
        var running: Set<ModalMotionKey> = []
        var steps: [Step] = []

        func isAnimating(_ key: ModalMotionKey) -> Bool { running.contains(key) }
        func animate(_ track: ModalMotionTrack, duration: Double) { steps.append(.animate(track, duration)) }
        func stop(_ key: ModalMotionKey) { steps.append(.stop(key)) }
    }

    private let current = CGRect(x: 10, y: 20, width: 100, height: 60)

    func testOnlyWhatChangesMoves() {
        let layer = Layer()
        layer.move(from: current, to: current, duration: 0.2)
        XCTAssertEqual(layer.steps, [])
        layer.move(from: current, to: current.offsetBy(dx: 5, dy: 0), duration: 0.2)
        XCTAssertEqual(layer.steps, [.animate(.position(from: current.origin, to: CGPoint(x: 15, y: 20)), 0.2)])
        layer.steps = []
        layer.move(from: current, to: CGRect(x: 10, y: 0, width: 100, height: 80), duration: 0.25)
        XCTAssertEqual(layer.steps, [.animate(.position(from: current.origin, to: CGPoint(x: 10, y: 0)), 0.25),
                                     .stop(.bounds), .animate(.height(from: 60, to: 80), 0.25)])
    }

    func testANewWidthAnimatesTheWholeBounds() {
        let layer = Layer()
        layer.bounds.origin.y = 3
        layer.resize(to: CGSize(width: 120, height: 60), duration: 0.2)
        XCTAssertEqual(layer.steps, [.stop(.height), .animate(.bounds(from: CGRect(x: 0, y: 3, width: 100, height: 60), to: CGRect(x: 0, y: 0, width: 120, height: 60)), 0.2)])
    }

    func testAnInterruptedMotionContinuesFromWhatIsOnScreen() {
        let layer = Layer()
        layer.presentedOrigin = CGPoint(x: 12, y: 24)
        layer.presentedSize = CGSize(width: 110, height: 70)
        let target = CGRect(x: 0, y: 0, width: 110, height: 90)
        layer.move(from: current, to: target, duration: 0.2)
        XCTAssertEqual(layer.steps, [.animate(.position(from: current.origin, to: .zero), 0.2), .stop(.height),
                                     .animate(.bounds(from: CGRect(x: 0, y: 0, width: 100, height: 60), to: CGRect(x: 0, y: 0, width: 110, height: 90)), 0.2)])
        for key in [ModalMotionKey.bounds, .height] {
            layer.steps = []
            layer.running = [.position, key]
            layer.move(from: current, to: target, duration: 0.2)
            XCTAssertEqual(layer.steps, [.animate(.position(from: CGPoint(x: 12, y: 24), to: .zero), 0.2), .stop(.bounds), .animate(.height(from: 70, to: 90), 0.2)])
        }
        layer.steps = []
        layer.presentedOrigin = nil
        layer.move(from: current, to: target.offsetBy(dx: 1, dy: 0), duration: 0.2)
        XCTAssertEqual(layer.steps.first, .animate(.position(from: current.origin, to: CGPoint(x: 1, y: 0)), 0.2))
    }

    func testAnImmediateChangeStopsEveryMotion() {
        let layer = Layer()
        layer.running = [.position]
        layer.move(from: current, to: .zero, duration: nil)
        XCTAssertEqual(layer.steps, [.stop(.position), .stop(.bounds), .stop(.height)])
        XCTAssertEqual(ModalMotionTrack.height(from: 0, to: 1).key.rawValue, "bounds.size.height")
        XCTAssertEqual(ModalMotionTrack.bounds(from: .zero, to: .zero).key.rawValue, "bounds")
        XCTAssertEqual(ModalMotionTrack.position(from: .zero, to: .zero).key.rawValue, "position")
    }

    func testATrackKeepsTheKeyAndTheValuesOfItsLayer() {
        let far = CGRect(x: 1, y: 2, width: 3, height: 4)
        XCTAssertEqual(ModalMotionTrack.position(from: .zero, to: far.origin).layerTrack, ModalLayerTrack(keyPath: "position", from: .point(.zero), to: .point(far.origin)))
        XCTAssertEqual(ModalMotionTrack.bounds(from: .zero, to: far).layerTrack, ModalLayerTrack(keyPath: "bounds", from: .rect(.zero), to: .rect(far)))
        XCTAssertEqual(ModalMotionTrack.height(from: 5, to: 9).layerTrack, ModalLayerTrack(keyPath: "bounds.size.height", from: .number(5), to: .number(9)))
    }
}
