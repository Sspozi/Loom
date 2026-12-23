import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class FlatStylesTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: 10, height: 10) }
        func imageSize(_ element: Element) -> CGSize { CGSize(width: 10, height: 10) }
    }

    private func root<Result>(_ source: String, _ read: (Element) throws -> Result) throws -> Result {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source), trust: .app)
        return try withExtendedLifetime(runtime) { try read(XCTUnwrap(runtime.root)) }
    }

    private func isFlat(_ source: String, scope: Flattener.Scope = .row, drawsItself: (Element) -> Bool = { _ in false }) throws -> Bool {
        try root(source) { Flattener.hasFlatStyles($0, scope: scope, drawsItself: drawsItself) }
    }

    func testARowOfTextPicturesAndShapesIsOnePicture() throws {
        for source in [
            #"HStack { Text("Title"); VStack { Image("star"); Rect(); Circle(); Divider() } }.background(.card)"#,
            #"HStack { for n in [1, 2] { Text("a").opacity(0.5) } }"#,
            #"HStack { Image("star").contentMode("fill").opacity(0.5) }"#,
        ] {
            XCTAssertTrue(try isFlat(source), source)
        }
    }

    func testAViewThatChangesOrStandsAloneKeepsItsRowInLayers() throws {
        for part in [
            #"Text("1").counter()"#, #"Text("a").selectable()"#, #"Text("").secretText("phone")"#, #"Image("box").checkmark("check").selected(true)"#,
            #"Image("a").hoverImage("b")"#, #"Image("a").pressTint(.accent)"#, #"Image("a").crossfade(0.2)"#, "Rect().hardEdges()", "Rect().aboveNatives()", "Rect().belowNatives()",
            "Rect().blur(2)", "Rect().offset(x: 3)", "Toggle(value: false)",
        ] {
            XCTAssertFalse(try isFlat(part), part)
            XCTAssertFalse(try isFlat("HStack { VStack { " + part + #" }; Text("b") }"#), part)
        }
    }

    func testAGroupThatFadesAsOneNeedsALayerInsideARow() throws {
        let group = #"HStack { Text("a") }.opacity(0.5)"#
        XCTAssertTrue(try isFlat(group))
        XCTAssertFalse(try isFlat("HStack { " + group + " }"))
    }

    func testAMirroredPictureNeedsALayer() throws {
        for (picture, flat) in [(#"Image("back")"#, true), (#"Image("back").flipsForRightToLeft()"#, false)] {
            try root("HStack { " + picture + " }") { row in
                XCTAssertTrue(Flattener.hasFlatStyles(row, scope: .row) { _ in false })
                let engine = LayoutEngine(measurer: Measurer())
                engine.rightToLeft = true
                engine.layout(row, in: CGSize(width: 100, height: 40))
                XCTAssertEqual(Flattener.hasFlatStyles(row, scope: .row) { _ in false }, flat, picture)
            }
        }
    }

    func testOnlyTheRowLooksForLiveViewsInside() throws {
        let row = "HStack { VStack { Toggle(value: false) } }"
        XCTAssertFalse(try isFlat(row))
        XCTAssertFalse(try isFlat(row, scope: .drawnRoot))
        XCTAssertTrue(try isFlat(row, scope: .child))
    }

    func testADrawnShapeIsAllowedOnlyAtTheRoot() throws {
        let box = #"HStack { Text("Badge") }.background(.accent).cornerRadius(8, curve: "drawn")"#
        XCTAssertTrue(try isFlat(box, scope: .drawnRoot))
        XCTAssertFalse(try isFlat(box))
        XCTAssertFalse(try isFlat("HStack { " + box + " }", scope: .drawnRoot))
    }

    func testOnlyTextAndPicturesAreAskedWhetherTheyDrawThemselves() throws {
        let row = #"HStack { Text("a"); Rect(); VStack { Image("star"); Text("b") }; Text("c").counter(); Text("d") }"#
        var asked: [String] = []
        XCTAssertFalse(try isFlat(row) { e in
            asked.append(e.kind == .text ? e.style.text : e.style.image)
            return false
        })
        XCTAssertEqual(asked, ["a", "star", "b"])
        XCTAssertTrue(try isFlat(#"HStack { Text("a"); Image("star") }"#))
        XCTAssertFalse(try isFlat(#"HStack { Text("a"); Image("star") }"#) { $0.kind == .image })
        XCTAssertFalse(try isFlat(#"HStack { Text("a"); Image("star") }"#) { $0.kind == .text })
    }
}
