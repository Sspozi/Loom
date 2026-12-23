@testable import LoomDesktop
import XCTest

final class SymbolFallbackTests: XCTestCase {
    func testAMissingSymbolDrawsItsFallbackInTheSymbolColor() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, path) in [("optionLock", "M2 2H22V12H2Z"), ("star", "M2 2H12V22H2Z")] {
            try Data("<svg width=\"24\" height=\"24\" viewBox=\"0 0 24 24\"><path d=\"\(path)\" fill=\"#00aa44\"/></svg>".utf8).write(to: folder.appendingPathComponent("\(name).svg"))
        }
        func shot(_ image: String) throws -> Data {
            let page = folder.appendingPathComponent("page.loom"), file = folder.appendingPathComponent("shot.png")
            try Data("ZStack { \(image).frame(width: 24, height: 24) }".utf8).write(to: page)
            let options = try Options([page.path, "--icons", folder.path, "--size", "40,40", "--shot", file.path])
            XCTAssertTrue(try Desktop.run(Screen(options), options))
            return try Data(contentsOf: file)
        }
        let missing = "Image(\"no.such.symbol\").symbol(fallback: \"icon.optionLock\")", lock = "Image(\"icon.optionLock\")", blank = try shot("Rect()")
        let red = try shot("\(lock).tint(\"#FF0000\")")
        XCTAssertNotEqual(red, blank)
        XCTAssertNotEqual(red, try shot(lock))
        XCTAssertEqual(try shot("\(missing).color(\"#FF0000\")"), red)
        XCTAssertEqual(try shot("\(missing).color(\"#0000FF\").tint(\"#FF0000\")"), red)
        XCTAssertEqual(try shot(missing), try shot("\(lock).tint(.accent)"))
        XCTAssertEqual(try shot("Image(\"star\").symbol(fallback: \"icon.optionLock\")"), try shot("Image(\"star\")"))
        XCTAssertEqual(try shot("Image(\"no.such.symbol\").symbol(size: 12)"), blank)
        XCTAssertNotEqual(try shot("Image(\"no.such.symbol\")"), blank)
    }

    private func star(_ view: String) throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("<svg width=\"24\" height=\"12\" viewBox=\"0 0 24 12\"><path d=\"M0 0H24V12H0Z\" fill=\"#00aa44\"/></svg>".utf8).write(to: folder.appendingPathComponent("star.svg"))
        let page = folder.appendingPathComponent("page.loom"), file = folder.appendingPathComponent("shot.png")
        try Data("ZStack { \(view) }".utf8).write(to: page)
        let options = try Options([page.path, "--icons", folder.path, "--size", "60,60", "--shot", file.path])
        XCTAssertTrue(try Desktop.run(Screen(options), options))
        return try Data(contentsOf: file)
    }

    private func bar(_ width: Int, _ height: Int) -> String { "Rect().fill(\"#00aa44\").frame(width: \(width), height: \(height))" }

    func testASymbolHasItsSizeAndNotThatOfTheFrame() throws {
        let frame = ".frame(width: 40, height: 40)"
        XCTAssertEqual(try star("Image(\"star\")\(frame)"), try star(bar(40, 20)))
        XCTAssertEqual(try star("Image(\"star\").symbol(size: 12)\(frame)"), try star(bar(12, 6)))
        XCTAssertEqual(try star("Image(\"star\").symbol(size: 90)\(frame)"), try star(bar(40, 20)))
        XCTAssertEqual(try star("Image(\"star\").symbol(weight: .semibold)\(frame)"), try star(bar(40, 20)))
    }

    func testAContentModePlacesTheSymbolAsAPictureOfItsSize() throws {
        let frame = ".symbol(size: 12).frame(width: 40, height: 40)"
        XCTAssertEqual(try star("Image(\"star\").contentMode(\"center\")\(frame)"), try star(bar(12, 6)))
        XCTAssertEqual(try star("Image(\"star\").contentMode(\"fit\")\(frame)"), try star(bar(40, 20)))
        XCTAssertEqual(try star("Image(\"star\").contentMode(\"center\").symbol(size: 48).frame(width: 20, height: 40)"), try star(bar(20, 24)))
    }

    func testADocumentCanAskForASymbolOfTheIconSet() throws {
        let choice = { (name: String) in "if symbolAvailable(\"\(name)\") { \(self.bar(40, 20)) } else { \(self.bar(12, 6)) }" }
        XCTAssertEqual(try star(choice("star")), try star(bar(40, 20)))
        XCTAssertEqual(try star(choice("no.such.symbol")), try star(bar(12, 6)))
        XCTAssertEqual(try star(choice("Star/..")), try star(bar(12, 6)))
    }

    func testASymbolWithoutAFrameTakesItsOwnRoom() throws {
        XCTAssertEqual(try star("HStack { Image(\"star\").symbol(size: 12) \(bar(4, 4)) }"), try star("HStack { \(bar(12, 6)) \(bar(4, 4)) }"))
    }
}
