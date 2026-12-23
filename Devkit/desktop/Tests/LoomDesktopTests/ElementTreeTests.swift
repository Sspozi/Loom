@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ElementTreeTests: XCTestCase {
    private func tree(_ source: String, _ arguments: [String] = []) throws -> [[String: Any]] {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 200, height: 100), state: [:])
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let shot = base.appendingPathExtension("png"), file = base.appendingPathExtension("json")
        defer { for url in [shot, file] { try? FileManager.default.removeItem(at: url) } }
        XCTAssertTrue(try Desktop.run(screen, Options(["tree.loom"] + arguments + ["--shot", shot.path, "--tree", file.path])))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
    }

    private let source = """
    state open = false
    VStack(spacing: 0, alignment: .leading) {
        Text("Open").color("#ff0000").frame(width: 60, height: 20).onTap { open = true }.id("open")
        if open { Rect().frame(width: 50, height: 90).id("panel") }
        TextField("Code").secure().accessibility(label: "private").id("code")
    }.frame(width: 200, height: 100, alignment: .topLeading).id("page")
    """

    func testTheTreeShowsTheScreenAfterTheLastStep() throws {
        let closed = try tree(source), open = try tree(source, ["--tap", "open"])
        XCTAssertEqual(closed.compactMap { $0["id"] as? String }, ["page", "open", "code"])
        XCTAssertEqual(open.compactMap { $0["id"] as? String }, ["page", "open", "panel", "code"])
        XCTAssertEqual(closed.map { $0["depth"] as? Int }, [0, 1, 1])
    }

    func testARowTellsWhereAnElementIsAndHowItLooks() throws {
        let rows = try tree(source, ["--tap", "open"])
        XCTAssertEqual(rows[1]["frame"] as? [Int], [0, 0, 60, 20])
        XCTAssertEqual(rows[1]["tappable"] as? Bool, true)
        XCTAssertEqual(rows[1]["hovered"] as? Bool, true)
        let style = try XCTUnwrap(rows[1]["style"] as? [String: Any])
        XCTAssertEqual(style["foreground"] as? String, "#FF0000FF")
        XCTAssertTrue((style["font"] as? String)?.contains(" ") == true)
        XCTAssertEqual(rows[2]["clippedBy"] as? [String], ["viewport"])
        XCTAssertEqual(rows[2]["visible"] as? Bool, true)
        XCTAssertEqual(rows[3]["offscreen"] as? Bool, true)
        XCTAssertEqual(rows[3]["secure"] as? Bool, true)
        XCTAssertNil(rows[3]["label"])
    }

    func testALineThatDoesNotFitIsReported() throws {
        let rows = try tree(#"VStack { Text("A long caption that cannot fit").frame(width: 20, height: 18).lineLimit(1).id("caption") }"#)
        let measured = try XCTUnwrap(rows.last?["measurement"] as? [String: Any])
        XCTAssertEqual(measured["truncated"] as? Bool, true)
        XCTAssertGreaterThan(try XCTUnwrap(measured["fullWidth"] as? Double), 100)
    }

    func testTheTreeNeedsAShotAndAPlaceToWriteTo() throws {
        XCTAssertThrowsError(try Options(["tree.loom", "--tree", "out.json"]))
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 20, height: 20), state: [:])
        let shot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: shot) }
        XCTAssertThrowsError(try Desktop.run(screen, Options(["tree.loom", "--shot", shot.path, "--tree", "/no/such/folder/out.json"])))
    }
}
