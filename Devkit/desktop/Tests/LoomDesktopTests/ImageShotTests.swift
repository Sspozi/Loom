@testable import LoomDesktop
import XCTest

final class ImageShotTests: XCTestCase {
    private func shot(_ body: String, scrolledBy offset: CGFloat = 0, steps: [String] = []) throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, color, ratio) in [("red", "#ff0000", "xMidYMid"), ("blue", "#0000ff", "xMidYMid"), ("loose", "#ff0000", "none")] {
            let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\" preserveAspectRatio=\"\(ratio)\"><rect width=\"10\" height=\"10\" fill=\"\(color)\"/></svg>"
            try svg.write(to: folder.appendingPathComponent(name + ".svg"), atomically: true, encoding: .utf8)
        }
        for (name, size, middle) in [("tile", (10, 10), (4, 3)), ("wide", (40, 20), (34, 13))] {
            let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(size.0)\" height=\"\(size.1)\"><rect width=\"\(size.0)\" height=\"\(size.1)\" fill=\"#ff0000\"/><rect x=\"2\" y=\"3\" width=\"\(middle.0)\" height=\"\(middle.1)\" fill=\"#0000ff\"/></svg>"
            try svg.write(to: folder.appendingPathComponent(name + ".svg"), atomically: true, encoding: .utf8)
        }
        let devkit = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { path, _ in path.deletingLastPathComponent() }
        try FileManager.default.copyItem(at: devkit.appendingPathComponent("media/fixtures/sample.png"), to: folder.appendingPathComponent("photo.png"))
        try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAIAAABvFaqvAAAAIklEQVR42mP4z8BAFcQwatAAGYRf8ahBowaN5rVRg0aYQQBlWz3fSQnAggAAAABJRU5ErkJggg==")).write(to: folder.appendingPathComponent("plate.png"))
        try "{\"photo\": {\"file\": \"photo.png\"}, \"plate\": {\"file\": \"plate.png\"}}".write(to: folder.appendingPathComponent("icons.json"), atomically: true, encoding: .utf8)
        let media = folder.appendingPathComponent("media.json")
        try "{\"stencil\": \"photo.png\"}".write(to: media, atomically: true, encoding: .utf8)
        let page = folder.appendingPathComponent("page.loom"), file = folder.appendingPathComponent("shot.png")
        try "ZStack { \(body) }".write(to: page, atomically: true, encoding: .utf8)
        let options = try Options([page.path, "--icons", folder.path, "--media", media.path, "--size", "60x60", "--shot", file.path] + steps)
        let screen = try Screen(options)
        if offset > 0 {
            screen.frame(CGSize(width: 60, height: 60), scale: 1, time: 0)
            screen.runtime.root.forEachDescendant { if $0.kind.isScroll { $0.scrollOffset.y = offset } }
        }
        XCTAssertTrue(try Desktop.run(screen, options))
        return try Data(contentsOf: file)
    }

    func testLegacyStrikeIsVisibleAndDiffersFromTheOrdinaryStrike() throws {
        let text = "Text(\"HHH\")"
        let plain = try shot(text)
        let ordinary = try shot(text + ".strikethrough()")
        let legacy = try shot(text + ".strikethrough().strikeStyle(\"legacy\")")
        XCTAssertNotEqual(legacy, plain)
        XCTAssertNotEqual(legacy, ordinary)
        XCTAssertEqual(try shot(text + ".strikeStyle(\"legacy\")"), plain)
    }

    func testAnSVGIconIsCutToItsFrame() throws {
        for (mode, side) in [("fill", 40), ("center", 6)] {
            let image = "Image(\"red\").contentMode(\"\(mode)\").frame(width: \(side), height: \(side / 2))"
            XCTAssertEqual(try shot(image), try shot("ZStack { \(image) }.frame(width: \(side), height: \(side / 2)).clip()"), mode)
        }
    }

    func testAnSVGIconStretchesToItsFrame() throws {
        func drawn(_ name: String, _ mode: String) throws -> Data {
            try shot("Image(\"\(name)\").contentMode(\"\(mode)\").frame(width: 40, height: 20)")
        }
        XCTAssertNotEqual(try drawn("red", "stretch"), try drawn("red", "fit"))
        XCTAssertEqual(try drawn("red", "stretch"), try drawn("loose", "stretch"))
    }

    func testAnImageTakesEveryNameOfAMode() throws {
        for name in ["red", "plate"] {
            func drawn(_ mode: String) throws -> Data { try shot("Image(\"\(name)\").contentMode(\"\(mode)\").frame(width: 40, height: 20)") }
            for (other, mode) in [("aspect", "fit"), ("aspectFill", "fill"), ("resize", "stretch"), ("original", ""), ("aspectFit", "")] {
                XCTAssertEqual(try drawn(other), try drawn(mode), "\(name) \(other)")
            }
        }
    }

    func testASliceTakesNoNegativeOrMissingInsets() throws {
        func drawn(_ mode: String) throws -> Data { try shot("Image(\"plate\").contentMode(\"\(mode)\").frame(width: 50, height: 40)") }
        XCTAssertNotEqual(try drawn("slice 0 3 0 3"), try drawn("stretch"))
        for (mode, same) in [("slice -2 3", "slice 0 3 0 3"), ("nine 4 -3 4 3", "nine 4 0 4 3"), ("slice -8", "stretch"), ("slice 4 6 8", "stretch")] {
            XCTAssertEqual(try drawn(mode), try drawn(same), mode)
        }
    }

    func testAnSVGIconIsSliced() throws {
        let wide = try shot("Image(\"wide\").frame(width: 40, height: 20)")
        for mode in ["slice 3 2 4 4", "nine 3,2,4,4"] {
            XCTAssertEqual(try shot("Image(\"tile\").contentMode(\"\(mode)\").frame(width: 40, height: 20)"), wide, mode)
        }
    }

    func testASlicedImageIsCutToItsFrame() throws {
        for name in ["tile", "plate"] {
            let small = "Image(\"\(name)\").contentMode(\"slice 4\").frame(width: 3, height: 3)"
            XCTAssertEqual(try shot(small), try shot("ZStack { \(small) }.frame(width: 3, height: 3).clip()"), name)
        }
    }

    func testASlicedBitmapIsCutToItsCorners() throws {
        func image(_ mode: String, _ side: Int) -> String { "Image(\"plate\").contentMode(\"\(mode)\").frame(width: \(side), height: \(side))" }
        let round = ".cornerRadius(2).clip()"
        XCTAssertEqual(try shot(image("slice 4", 12) + round), try shot(image("stretch", 12) + round))
        XCTAssertNotEqual(try shot(image("slice 4", 40) + round), try shot(image("slice 4", 40)))
    }

    func testAStripOfASlicedBitmapTakesOnlyTheCornersOfItsFrame() throws {
        let frame = ".frame(width: 40, height: 12).cornerRadius(6).clip()", strip = "Image(\"plate\").contentMode(\"stretch\").frame(width: 12, height: 12)"
        XCTAssertEqual(try shot("Image(\"plate\").contentMode(\"slice 0 12 0 12\")" + frame), try shot("ZStack(alignment: .leading) { \(strip) }" + frame))
    }

    func testASlicedBitmapInOnePartIsBlurredOnce() throws {
        func image(_ blur: String) -> String { "Image(\"photo\").contentMode(\"slice 0\")\(blur).frame(width: 40, height: 40)" }
        XCTAssertEqual(try shot(image(".blur(8)")), try shot("ZStack { \(image("")) }.blur(8)"))
    }

    func testAViewportImageKeepsItsPlaceInTheScrollView() throws {
        for name in ["tile", "plate"] {
            func image(_ mode: String, _ height: Int) -> String { "Image(\"\(name)\").contentMode(\"\(mode)\").frame(width: 60, height: \(height))" }
            func scroll(_ rows: String...) -> String { "ScrollView { VStack(spacing: 0) { \(rows.joined(separator: "\n")) } }.fillWidth().fillHeight()" }
            let whole = try shot(scroll(image("stretch", 60))), part = image("viewport 0 0 60 60", 20), space = "Spacer().frame(width: 60, height: 20)"
            XCTAssertEqual(try shot(scroll(part, part, part)), whole, name)
            XCTAssertEqual(try shot(scroll(space, part, part, part, space), scrolledBy: 20), whole, name)
            XCTAssertNotEqual(try shot(scroll(space, part, part, part, space)), whole, name)
            XCTAssertEqual(try shot("\(scroll(part, part, part)).rotation(90)"), try shot("\(scroll(image("stretch", 60))).rotation(90)"), name)
            XCTAssertEqual(try shot(image("viewport 0 0 90 90", 30)), try shot(image("stretch", 30)), name)
        }
    }

    func testAMirroredViewportImageShowsTheSamePart() throws {
        for name in ["tile", "plate"] {
            func scroll(_ image: String) -> String { "ScrollView { VStack(spacing: 0, alignment: .leading) { \(image) } }.fillWidth().fillHeight()" }
            let part = "Image(\"\(name)\").contentMode(\"viewport 0 0 60 60\").frame(width: 30, height: 60)"
            let whole = "ZStack(alignment: .leading) { Image(\"\(name)\").contentMode(\"stretch\").frame(width: 60, height: 60) }.frame(width: 30, height: 60).clip()"
            for turn in ["", ".scale(x: -1, y: 1)", ".scale(x: 1, y: -1)"] { XCTAssertEqual(try shot(scroll(part + turn)), try shot(scroll(whole + turn)), name + turn) }
        }
    }

    func testAViewportImageKeepsItsPlaceInADraggedRow() throws {
        let steps = ["--mouse-down", "30,5", "--mouse-drag", "30,25", "--wait", "1"]
        for name in ["tile", "plate"] {
            func scroll(_ rows: String) -> String { "ScrollView { VStack(spacing: 0) { \(rows) } }.fillWidth().fillHeight()" }
            let row = "Image(\"\(name)\").contentMode(\"viewport 0 0 60 60\").frame(width: 60, height: 20)"
            let rows = scroll("for row in range(3) key row { \(row) }.onMove { emit(\"move\", from, to) }")
            XCTAssertEqual(try shot(rows, steps: steps), try shot(scroll("Image(\"\(name)\").contentMode(\"stretch\").frame(width: 60, height: 60)")), name)
        }
    }

    func testAMaskImageWithoutASliceKeepsItsShape() throws {
        let mask = try shot("Rect().fill(\"#ff0000\").frame(width: 40, height: 40).mask(image: \"stencil\")")
        XCTAssertEqual(mask, try shot("Image(\"stencil\").tint(\"#ff0000\").frame(width: 40, height: 40)"))
        XCTAssertNotEqual(mask, try shot("Image(\"stencil\").tint(\"#ff0000\").contentMode(\"stretch\").frame(width: 40, height: 40)"))
    }

    func testATransparentTintHidesABitmap() throws {
        func drawn(_ modifier: String) throws -> Data { try shot("Image(\"photo\")\(modifier).frame(width: 40, height: 40)") }
        let empty = try drawn(".hidden(true)")
        XCTAssertNotEqual(try drawn(""), empty)
        for blur in ["", ".blur(4)"] {
            XCTAssertNotEqual(try drawn(".tint(.red)" + blur), empty, blur)
            XCTAssertEqual(try drawn(".tint(.red, opacity: 0)" + blur), empty, blur)
        }
    }

    func testAParticleKeepsTheColoursOfItsImage() throws {
        func drawn(_ arguments: String) throws -> Data {
            try shot("Particles(birthRate: 1, lifetime: 100, velocity: 0, \(arguments)).frame(width: 40, height: 40)")
        }
        XCTAssertEqual(try drawn("image: \"red\""), try shot("Image(\"red\").frame(width: 10, height: 10)"))
        XCTAssertEqual(try drawn("image: \"photo\""), try shot("Image(\"photo\").frame(width: 32, height: 24)"))
        XCTAssertEqual(try drawn("image: \"theme:red:green\""), try shot("Image(\"theme:blue:green\").frame(width: 10, height: 10)"))
        for color in ["color: \"#00ff00\"", "colors: [\"#ffffff\", \"#00ff00\"]"] {
            XCTAssertEqual(try drawn("image: \"red\", \(color)"), try drawn("image: \"blue\", \(color)"), color)
        }
        XCTAssertNotEqual(try drawn("image: \"theme:red:white\", colorRange: 0.9"), try drawn("image: \"theme:red:white\""))
    }
}
