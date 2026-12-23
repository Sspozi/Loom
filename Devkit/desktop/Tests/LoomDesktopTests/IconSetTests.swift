@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class IconSetTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let square = try LoomSVG.compile(##"<svg width="20" height="10"><rect width="20" height="10" fill="#ff0000"/></svg>"##).vector
        try Data(LoomVectorTable.encode([("card", square)])).write(to: folder.appendingPathComponent("icons.lvt"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func shot(_ body: String, _ arguments: [String] = []) throws -> Data {
        let page = folder.appendingPathComponent("page.loom"), file = folder.appendingPathComponent("shot.png")
        try "ZStack { \(body) }".write(to: page, atomically: true, encoding: .utf8)
        let options = try Options([page.path, "--size", "60x60", "--shot", file.path] + arguments)
        XCTAssertTrue(try Desktop.run(Screen(options), options))
        return try Data(contentsOf: file)
    }

    func testAnIconOfASetHasItsSizeAndTheInkOfTheView() throws {
        let set = ["--icons", folder.appendingPathComponent("icons.lvt").path]
        func rect(_ color: String) throws -> Data { try shot("Rect().fill(\(color)).frame(width: 20, height: 10)") }
        XCTAssertEqual(try shot("Image(\"card\")", set), try rect(".accent"))
        XCTAssertEqual(try shot("Image(\"card\").color(\"#00ff00\")", set), try rect("\"#00ff00\""))
        XCTAssertEqual(try shot("Image(\"card\").tint(\"#0000ff\")", set), try rect("\"#0000ff\""))
        XCTAssertEqual(try shot("Image(\"card\").renderingMode(\"original\")", set), try rect("\"#ff0000\""))
    }

    func testASetLeavesOtherNamesMissing() throws {
        let images = try Images(icons: folder.appendingPathComponent("icons.lvt"), media: nil)
        XCTAssertEqual(images.size("card"), CGSize(width: 20, height: 10))
        XCTAssertTrue(images.takesInk("card"))
        XCTAssertNil(images.art("bell"))
        XCTAssertNil(images.art("theme:card:red"))
        XCTAssertFalse(images.takesInk("bell"))
    }

    func testADamagedSetIsReported() throws {
        let file = folder.appendingPathComponent("broken.lvt")
        try Data("nothing".utf8).write(to: file)
        XCTAssertThrowsError(try Images(icons: file, media: nil)) { XCTAssertTrue($0 is LoomVectorTable.FormatError) }
    }
}
