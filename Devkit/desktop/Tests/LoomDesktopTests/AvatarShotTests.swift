@testable import LoomDesktop
import LoomCompiler
import XCTest

final class AvatarShotTests: XCTestCase {
    private func shot(_ name: String, cover: Int) throws -> Data {
        let body = "ZStack { Image(\"\(name)\").frame(width: 100, height: 100)\nRectangle().fill(.red).frame(width: 100, height: \(cover)) }"
        let screen = try Screen(document: LoomCompiler.compile(body), title: "", size: CGSize(width: 100, height: 100), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["avatar.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testInitialsStandInTheMiddle() throws {
        let blank = "avatar:    "
        XCTAssertNotEqual(try shot("avatar:H", cover: 26), try shot(blank, cover: 26))
        XCTAssertEqual(try shot("avatar:H", cover: 32), try shot(blank, cover: 32))
    }
}
