@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ImageSamplingTests: XCTestCase {
    private func shot(_ view: String) throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAAD0lEQVR4nGNgYGD4//8/AAYBAv4CsjmuAAAAAElFTkSuQmCC")).write(to: folder.appendingPathComponent("two.png"))
        try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAfElEQVR4nO2PoQ0AMBCEfv+lr6o7QAIKCbftPkZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRg9gdj6/SmZrPn8AAAAABJRU5ErkJggg==")).write(to: folder.appendingPathComponent("stripes.png"))
        try Data(#"{"two": "two.png", "stripes": "stripes.png"}"#.utf8).write(to: folder.appendingPathComponent("media.json"))
        try Data("ZStack { \(view) }.fillWidth().fillHeight()".utf8).write(to: folder.appendingPathComponent("page.loom"))
        let picture = folder.appendingPathComponent("out.png")
        let options = try Options([folder.appendingPathComponent("page.loom").path, "--media", folder.appendingPathComponent("media.json").path,
                                   "--size", "64x32", "--scale", "1", "--wait", "0.1", "--shot", picture.path])
        XCTAssertTrue(try Desktop.run(Screen(options), options))
        return try Data(contentsOf: picture)
    }

    func testNearestKeepsTheEdgesOfAnEnlargedPicture() throws {
        for view in ["Image(\"two\")", "Media(\"two\")"] {
            let source = view + ".contentMode(\"stretch\").frame(width: 64, height: 32)"
            let nearest = try shot(source + ".sampling(\"nearest\")"), linear = try shot(source)
            XCTAssertNotEqual(nearest, linear)
            XCTAssertEqual(try shot(source + ".sampling(\"linear\")"), linear)
            XCTAssertEqual(try shot(source + ".sampling(\"trilinear\")"), linear)
            XCTAssertEqual(nearest, try shot("HStack(spacing: 0) { Rect().fill(\"#000000\").frame(width: 32, height: 32); Rect().fill(\"#ffffff\").frame(width: 32, height: 32) }"))
        }
    }

    func testTrilinearAveragesASmallPicture() throws {
        let source = "Image(\"stripes\").contentMode(\"stretch\").frame(width: 16, height: 16)"
        XCTAssertEqual(try shot(source + ".sampling(\"trilinear\")"), try shot("Rect().fill(\"#404040\").frame(width: 16, height: 16)"))
        XCTAssertNotEqual(try shot(source), try shot(source + ".sampling(\"trilinear\")"))
    }
}
