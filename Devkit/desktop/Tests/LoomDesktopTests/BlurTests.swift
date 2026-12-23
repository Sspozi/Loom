@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class BlurTests: XCTestCase {
    private func shot(_ modifiers: String, around parent: String = "") throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../media/fixtures/sample.jpg").standardizedFileURL
        try FileManager.default.copyItem(at: sample, to: folder.appendingPathComponent("cover.jpg"))
        try Data(#"{"cover": "cover.jpg"}"#.utf8).write(to: folder.appendingPathComponent("media.json"))
        let source = "ZStack { ZStack { Image(\"cover\").contentMode(.fill).frame(width: 60, height: 60)\(modifiers) }\(parent) }.fillWidth().fillHeight()"
        try Data(source.utf8).write(to: folder.appendingPathComponent("cover.loom"))
        let picture = folder.appendingPathComponent("out.png")
        let options = try Options([folder.appendingPathComponent("cover.loom").path, "--media", folder.appendingPathComponent("media.json").path, "--size", "160x160", "--shot", picture.path])
        XCTAssertTrue(try Desktop.run(Screen(options), options))
        return try Data(contentsOf: picture)
    }

    func testBlurKeyframesMatchStaticPicturesAndGroups() throws {
        let frames = #".keyframes(blur: [0, 16], duration: 1, curve: "linear").scrub(by: 0.5)"#
        XCTAssertEqual(try shot(frames), try shot(".blur(8)"))
        XCTAssertEqual(try shot("", around: frames), try shot("", around: ".blur(8)"))
        XCTAssertEqual(try shot(".blur(8)" + frames + ".scrub(by: 0)"), try shot(""))
    }

    func testABlurredPictureIsSoft() throws {
        let sharp = try shot(""), soft = try shot(".blur(8)")
        XCTAssertNotEqual(sharp, try shot(".hidden(true)"))
        XCTAssertNotEqual(sharp, soft)
        XCTAssertNotEqual(soft, try shot(".blur(3)"))
        XCTAssertNotEqual(soft, try shot(".blur(8).opacity(0.3)"))
        XCTAssertEqual(try shot(".blur(0)"), sharp)
        XCTAssertEqual(try shot(".blur(8)"), soft)
    }

    func testABlurredPictureKeepsTheRoundClipAroundIt() throws {
        let square = try shot(".blur(8)", around: ".clip()"), round = try shot(".blur(8)", around: ".cornerRadius(30).clip()")
        XCTAssertNotEqual(square, round)
        XCTAssertNotEqual(square, try shot(".blur(8)"))
    }

    func testAPictureInsideABlurredStackIsSoftAndNotBlurredTwice() throws {
        let sharp = try shot(""), stack = try shot("", around: ".blur(8)")
        XCTAssertNotEqual(sharp, stack)
        XCTAssertNotEqual(stack, try shot("", around: ".blur(3)"))
        XCTAssertNotEqual(try shot(".blur(8)"), try shot(".blur(8)", around: ".blur(8)"))
    }

    func testTheRadiusIsReadAndLimited() throws {
        for (view, blur) in [("Image(\"cover\").blur(300)", 200.0), ("Image(\"cover\")", 0), ("Text(\"a\").blur(4)", 4)] {
            let document = try LoomCompiler.compile(view), images = try Images(icons: nil, media: nil)
            let type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            let session = LoomLayoutSession(document: document, measurer: type)
            let painter = Painter(type: type, images: images, document: document)
            func find(_ e: Element) -> Element? { e.kind == .image || e.kind == .text ? e : e.children.lazy.compactMap(find).first }
            let e = try XCTUnwrap(find(session.layout(in: CGSize(width: 100, height: 100))))
            XCTAssertEqual(painter.look(e).blur, blur, view)
        }
    }
}
