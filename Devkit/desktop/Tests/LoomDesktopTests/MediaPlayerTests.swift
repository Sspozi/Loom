@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class MediaPlayerTests: XCTestCase {
    private func shot(_ body: String, steps: [String] = [], emitted: (([Value]) -> Void)? = nil, isActive: ((Double) -> Bool)? = nil) throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../media/fixtures/sample.gif").standardizedFileURL
        try FileManager.default.copyItem(at: sample, to: folder.appendingPathComponent("wave.gif"))
        try Data(#"{"gif:wave": "wave.gif"}"#.utf8).write(to: folder.appendingPathComponent("media.json"))
        try Data(body.utf8).write(to: folder.appendingPathComponent("wave.loom"))
        let picture = folder.appendingPathComponent("out.png")
        let options = try Options([folder.appendingPathComponent("wave.loom").path, "--media", folder.appendingPathComponent("media.json").path, "--size", "100x80"] + steps + ["--shot", picture.path])
        let screen = try Screen(options)
        if let emitted { screen.emitted = { emitted($1); return true } }
        if let isActive { screen.painter.glass.keyWindow = { isActive(Desktop.ahead) } }
        defer { Desktop.ahead = 0 }
        XCTAssertTrue(try Desktop.run(screen, options))
        return try Data(contentsOf: picture)
    }

    private func wave(_ flags: String) -> String { "ZStack { Media(\"gif:wave\(flags)\").frame(width: 64, height: 48) }" }

    func testFlagsPickTheFrameOfAnAnimation() throws {
        let first = try shot(wave(":still")), third = try shot(wave(":still:from=2"))
        XCTAssertNotEqual(first, third)
        XCTAssertNotEqual(first, try shot("ZStack { }"))
        XCTAssertEqual(try shot(wave(":manual"), steps: ["--wait", "0.4"]), first)
        XCTAssertEqual(try shot(wave(":from=0:to=2:play=1"), steps: ["--wait", "7.45"]), third)
        XCTAssertEqual(try shot(wave(":once"), steps: ["--wait", "7.05"]), try shot(wave(":still:from=3")))
    }

    func testTheElementHearsWhatThePlayerDoes() throws {
        var events: [String] = []
        let source = "ZStack { Media(\"gif:wave:from=1:to=2:at=2\").frame(width: 64, height: 48).onChange { emit(\"media\", newValue.event, newValue.frame) } }"
        _ = try shot(source, steps: ["--wait", "0.3", "--wait", "0.4", "--wait", "3"]) { events.append($0.map(\.text).joined(separator: " ")) }
        XCTAssertEqual(events.map { $0.split(separator: " ").first.map(String.init) ?? "" }, ["load", "frame", "end"])
        XCTAssertEqual(events.dropFirst(), ["frame 2", "end 2"])
    }

    func testMediaStandsStillInAnInactiveWindowAndGoesOnAfterIt() throws {
        for flags in ["", ":loop"] {
            let away = ["--wait", "3.4", "--wait", "0.01", "--wait", "100.5"], first = try shot(wave(flags)), later = try shot(wave(flags), steps: ["--wait", "3.4"])
            XCTAssertNotEqual(first, later)
            XCTAssertEqual(try shot(wave(flags), steps: away, isActive: { $0 < 3.405 }), later)
            XCTAssertEqual(try shot(wave(flags), steps: away + ["--wait", "0.02"], isActive: { $0 < 3.405 || $0 > 103.92 }), later)
            XCTAssertEqual(try shot(wave(flags), steps: ["--wait", "3.4"], isActive: { _ in false }), first)
        }
    }

    func testAPlainNameLoopsAsBefore() throws {
        XCTAssertNil(MediaPlayers().source("photo"))
        XCTAssertEqual(MediaPlayers().source("gif:wave:tint")?.controlsPlayback, false)
        XCTAssertNotEqual(try shot(wave("")), try shot("ZStack { }"))
    }
}
