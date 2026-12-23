import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TextMorphCommitTests: XCTestCase {
    func testTimeoutFinishesTheMorphInTheNextFrame() throws {
        let doc = try LoomCompiler.compile("""
        state t = "Alpha beta"
        Text(t).font(size: 13).frame(width: 220).contentTransition("textMorph").id("t")
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        view.updateNow()
        view.runtime.set("t", .string("Alpha gamma"))
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "t")?.renderObject as? TextLayer)
        let morph = try XCTUnwrap(layer.morph)
        morph.container.speed = 0
        LoomFrameCommit.beginFrames()
        defer { LoomFrameCommit.endFrames() }
        RunLoop.current.run(until: Date().addingTimeInterval(morph.total + 0.35))
        XCTAssertTrue(layer.morph === morph)
        LoomFrameCommit.frame(bracket: true) {}
        XCTAssertNil(layer.morph)
        XCTAssertNil(morph.container.superlayer)
    }
}
