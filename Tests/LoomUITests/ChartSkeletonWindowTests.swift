import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ChartSkeletonWindowTests: XCTestCase {
    private func spin(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    private func mount(_ source: String) throws -> (view: LoomView, host: NSView) {
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        let host = NSView(frame: view.frame)
        host.wantsLayer = true
        window.contentView = host
        host.addSubview(view)
        view.updateNow()
        return (view, host)
    }

    private func leaveAndReturn(_ view: LoomView, to host: NSView, after seconds: Double) {
        view.removeFromSuperview()
        CATransaction.flush()
        spin(seconds)
        host.addSubview(view)
        CATransaction.flush()
        spin(0.3)
    }

    func testChartSkeletonKeepsShimmeringAfterReturningToAWindow() throws {
        try XCTSkipIf(ChartLayer.reduceMotion(), "Reduce Motion turns the shimmer off")
        let (view, host) = try mount("Chart(type: .line, series: [], x: [], loading: true, animated: true).id(\"chart\")")
        let layer = try XCTUnwrap(view.element(id: "chart")?.renderObject as? ChartLayer)
        let skeleton = try XCTUnwrap(layer.sublayers?.compactMap { $0 as? ChartSkeletonLayer }.first)
        let shimmer = try XCTUnwrap(skeleton.sublayers?.first)
        XCTAssertNotNil(shimmer.animation(forKey: "chartShimmer"))
        leaveAndReturn(view, to: host, after: 0.3)
        XCTAssertNotNil(shimmer.animation(forKey: "chartShimmer"))
    }
}
