import LoomCompiler
import LoomCore
import XCTest
@testable import LoomDesktop

final class ElementTextTests: XCTestCase {
    private var type: Typesetter!
    private var runtime: LoomRuntime!
    private let size = CGSize(width: 80, height: 60)

    override func setUpWithError() throws {
        prepareDesktopText()
        type = try Typesetter(palette: Palette(file: nil, name: "light"), images: Images(icons: nil, media: nil))
    }

    private func open(_ source: String) throws -> Element {
        runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        _ = runtime.flush()
        return try label()
    }

    private func label() throws -> Element {
        var found: Element?
        runtime.root.forEachDescendant { if $0.kind == .text { found = $0 } }
        return try XCTUnwrap(found)
    }

    private func set(_ name: String, _ value: Value) {
        runtime.set(name, value)
        _ = runtime.flush()
    }

    private func words(_ e: Element) -> String { type.content(e).spans.map(\.text).joined() }

    func testTextIsBuiltOnceForMeasuringAndDrawing() throws {
        let e = try open("VStack { Text(\"A **bold** word\").markdown() }")
        _ = type.measureText(e, maxWidth: 200)
        let kept = type.text(e)
        XCTAssertGreaterThan(kept.content.spans.count, 1)
        _ = type.measureText(e, maxWidth: 40)
        XCTAssertTrue(type.text(e, drawing: true) === kept)
        XCTAssertTrue(type.block(e, width: 200) === type.block(e, width: 200))
        XCTAssertFalse(type.block(e, width: 200) === type.block(e, width: 40))
    }

    func testChangedTextFontAndColorAreBuiltAgain() throws {
        let e = try open("""
        state word = "one"
        state side = 14
        state red = false
        VStack { VStack { Text(word) } }.font(size: side).foreground(red ? "#ff0000" : "#0000ff")
        """)
        _ = type.measureText(e, maxWidth: 200)
        XCTAssertEqual(words(e), "one")
        set("word", .string("two"))
        XCTAssertEqual(words(e), "two")
        set("side", .double(28))
        XCTAssertEqual(type.content(e).spans.first?.face.size, 28)
        XCTAssertEqual(type.content(e).tint, Ink(0, 0, 1))
        set("red", .bool(true))
        XCTAssertEqual(type.content(e).tint, Ink(1, 0, 0))
    }

    func testANewPaletteBuildsTheTextAgain() throws {
        let e = try open("VStack { Text(\"word\") }")
        _ = type.measureText(e, maxWidth: 200)
        let kept = type.text(e)
        type.palette = try Palette(file: nil, name: "Night")
        XCTAssertFalse(type.text(e) === kept)
    }

    func testAnInkForTheMomentIsNotKept() throws {
        let e = try open("VStack { Text(\"word\") }")
        _ = type.measureText(e, maxWidth: 200)
        let own = type.content(e).tint
        XCTAssertEqual(type.content(e, drawing: true, ink: Ink(1, 0, 0)).tint, Ink(1, 0, 0))
        XCTAssertEqual(type.content(e, drawing: true).tint, own)
    }

    func testRepaintingKeepsTheMeasuredLines() throws {
        let e = try open("""
        state red = false
        VStack { Text("one two three").foreground(red ? "#ff0000" : "#0000ff") }
        """)
        _ = type.measureText(e, maxWidth: 30)
        let baseline = try XCTUnwrap(type.firstBaseline(e))
        XCTAssertEqual(type.textBrokeLines(e), true)
        set("red", .bool(true))
        _ = type.content(e, drawing: true)
        XCTAssertEqual(type.firstBaseline(e), baseline)
        XCTAssertEqual(type.textBrokeLines(e), true)
    }

    func testAPictureTakesItsSizeWhenItArrives() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let media = folder.appendingPathComponent("media.json")
        try JSONEncoder().encode(["photo": "photo.png"]).write(to: media)
        let images = try Images(icons: nil, media: media)
        var state: UInt32 = 0, picture = CGSize(width: 40, height: 20)
        images.probe = { _ in (state, picture) }
        type = try Typesetter(palette: Palette(file: nil, name: "light"), images: images)
        let e = try open("VStack { Text { Span(\"x\").image(\"photo\") } }")
        let empty = type.measureText(e, maxWidth: 200)
        XCTAssertNil(type.content(e).marks.first?.height)
        state = 1
        XCTAssertEqual(type.content(e).marks.first?.height, 20)
        XCTAssertGreaterThan(type.measureText(e, maxWidth: 200).width, empty.width)
        XCTAssertTrue(type.text(e) === type.text(e))
        picture = CGSize(width: 60, height: 30)
        XCTAssertEqual(type.content(e).marks.first?.height, 30)
    }

    func testSpoilersAreBuiltForEveryFrame() throws {
        let e = try open("VStack { Text(\"||MMMM||\").markdown(.rich) }")
        _ = type.measureText(e, maxWidth: 200)
        XCTAssertEqual(type.content(e, drawing: true).marks.map(\.shown), [0])
        type.spoilers.reveal(e)
        type.spoilers.time = Spoilers.duration / 2
        XCTAssertEqual(type.content(e, drawing: true).marks.map(\.shown), [0.5])
        type.spoilers.time = Spoilers.duration
        XCTAssertEqual(type.content(e, drawing: true).marks.map(\.shown), [1])
    }

    func testPlainTextThatWasDrawnConcealsTheSpoilerAgain() throws {
        let e = try open("""
        state message = "||MMMM||"
        VStack { Text(message).markdown(.rich) }
        """)
        type.spoilers.reveal(e)
        type.spoilers.time = Spoilers.duration
        XCTAssertEqual(type.content(e, drawing: true).marks.map(\.shown), [1])
        set("message", .string("NNNN"))
        _ = type.measureText(e, maxWidth: 200)
        let kept = type.text(e)
        XCTAssertTrue(type.text(e, drawing: true) === kept)
        set("message", .string("||MMMM||"))
        XCTAssertEqual(type.content(e, drawing: true).marks.map(\.shown), [0])
    }

    func testASecretStaysOutOfTheElement() throws {
        let e = try open("VStack { Text(\"\").secretText(\"phrase\") }")
        _ = type.setSecret("abandon", for: "phrase")
        _ = type.measureText(e, maxWidth: 200)
        XCTAssertEqual(words(e), "abandon")
        XCTAssertFalse(e.textLayout is ElementText)
        XCTAssertNotNil(type.firstBaseline(e))
    }

    func testAFewWidthsAreKept() throws {
        let e = try open("VStack { Text(\"one two three four\") }")
        _ = type.measureText(e, maxWidth: 200)
        let text = type.text(e)
        var made = 0
        func lay(_ width: CGFloat) { _ = text.block(width: width) { made += 1; return type.block(e, content: text.content, width: width) } }
        for width in [200, 30, 40, 200, 30, 40] { lay(CGFloat(width)) }
        XCTAssertEqual(made, 2)
        lay(50)
        lay(200)
        XCTAssertEqual(made, 4)
    }
}
