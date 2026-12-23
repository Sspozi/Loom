@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class MediaPlayerTests: XCTestCase {
    private func shot(_ body: String, steps: [String] = [], emitted: (([Value]) -> Void)? = nil, isActive: ((Double) -> Bool)? = nil, withManifest: Bool = true) throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var manifest: [String] = []
        if withManifest {
            let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../media/fixtures/sample.gif").standardizedFileURL
            try FileManager.default.copyItem(at: sample, to: folder.appendingPathComponent("wave.gif"))
            let media = folder.appendingPathComponent("media.json")
            try Data(#"{"gif:wave": "wave.gif"}"#.utf8).write(to: media)
            manifest = ["--media", media.path]
        }
        try Data(body.utf8).write(to: folder.appendingPathComponent("wave.loom"))
        let picture = folder.appendingPathComponent("out.png")
        let options = try Options([folder.appendingPathComponent("wave.loom").path] + manifest + ["--size", "100x80"] + steps + ["--shot", picture.path])
        let screen = try Screen(options)
        if let emitted { screen.emitted = { emitted($1); return true } }
        if let isActive { screen.painter.glass.keyWindow = { isActive(Desktop.ahead) } }
        defer { Desktop.ahead = 0 }
        XCTAssertTrue(try Desktop.run(screen, options))
        return try Data(contentsOf: picture)
    }

    private func wave(_ flags: String) -> String { "ZStack { Media(\"gif:wave\(flags)\").frame(width: 64, height: 48) }" }

    func testRegisteredLottieRendersWithoutAManifest() throws {
        let id = UUID().uuidString
        let source = LoomMediaData.source(id: id)
        let body = "ZStack { Media(\"\(source):still\").frame(width: 64, height: 48) }"
        defer { LoomMediaData.remove(id: id) }

        let missing = try shot(body, withManifest: false)
        LoomMediaData.register(lottie(color: "#FF0000"), id: id)
        let red = try shot(body, withManifest: false)
        XCTAssertNotEqual(red, missing)

        LoomMediaData.register(lottie(color: "#0000FF"), id: id)
        let blue = try shot(body, withManifest: false)
        XCTAssertNotEqual(blue, missing)
        XCTAssertNotEqual(blue, red)

        LoomMediaData.remove(id: id)
        XCTAssertEqual(try shot(body, withManifest: false), missing)
    }

    func testReplacingAndRemovingRegisteredLottieInvalidatesTheOpenImage() throws {
        let images = try Images(icons: nil, media: nil)
        let id = UUID().uuidString
        let source = try XCTUnwrap(LoomMediaSource(LoomMediaData.source(id: id)))
        defer { LoomMediaData.remove(id: id) }

        XCTAssertNil(images.registeredPicture(source))
        LoomMediaData.register(lottie(color: "#FF0000"), id: id)
        let first = try XCTUnwrap(images.registeredPicture(source))
        XCTAssertEqual(images.registeredPicture(source)?.revision, first.revision)

        LoomMediaData.register(lottie(color: "#0000FF"), id: id)
        let second = try XCTUnwrap(images.registeredPicture(source))
        XCTAssertGreaterThan(second.revision, first.revision)

        LoomMediaData.remove(id: id)
        XCTAssertNil(images.registeredPicture(source))
    }

    func testReplacingASampledLottieUpdatesAnOpenWindow() throws {
        let id = UUID().uuidString
        let source = LoomMediaData.source(id: id)
        let body = """
        ZStack {
            Media("\(source):still").sampling("nearest").contentMode("stretch").frame(width: 64, height: 64)
                .onTap { emit("tap", "replace") }
        }
        """
        let steps = ["--wait", "0.1", "--click", "50,40", "--wait", "0.1"]
        let red = lottie(color: "#FF0000", frames: 1), blue = lottie(color: "#0000FF", frames: 1)
        defer { LoomMediaData.remove(id: id) }

        LoomMediaData.register(red, id: id)
        let initial = try shot(body, steps: steps, withManifest: false)
        var replacements = 0
        let replaced = try shot(body, steps: steps, emitted: { values in
            guard values.first?.text == "replace" else { return }
            replacements += 1
            LoomMediaData.register(blue, id: id)
        }, withManifest: false)
        let expected = try shot(body, steps: steps, withManifest: false)
        XCTAssertEqual(replacements, 1)
        XCTAssertNotEqual(initial, expected)
        XCTAssertEqual(replaced, expected)
    }

    private func lottie(color: String, frames: Int = 4) -> Data {
        Data(#"""
        {"v":"5.7.4","fr":24,"ip":0,"op":\#(frames),"w":8,"h":8,"layers":[
            {"ty":1,"ind":1,"sw":8,"sh":8,"sc":"\#(color)","ip":0,"op":\#(frames),"st":0,"sr":1,
             "ks":{"o":{"k":100},"r":{"k":0},"p":{"k":[0,0,0]},"a":{"k":[0,0,0]},"s":{"k":[100,100,100]}}}
        ]}
        """#.utf8)
    }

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
