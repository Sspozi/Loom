import Foundation
import XCTest
@testable import LoomDesktop

final class ImageFileTests: XCTestCase {
    func testIconManifestRecognizesSVGExtensionsWithoutChangingTheFilename() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let names = ["lower": "Icon.svg", "upper": "Upper.SVG", "mixed": "Mixed.sVg"]
        let svg = Data(#"<svg width="9" height="7" viewBox="0 0 9 7"><path d="M0 0H9V7Z"/></svg>"#.utf8)
        for file in names.values { try svg.write(to: folder.appendingPathComponent(file)) }
        let manifest = names.mapValues { ["file": $0] }
        try JSONEncoder().encode(manifest).write(to: folder.appendingPathComponent("icons.json"))

        let images = try Images(icons: folder, media: nil)
        for name in names.keys.sorted() {
            guard case let .vector(vector, _)? = images.art(name) else {
                XCTFail("Expected vector icon for \(name)")
                continue
            }
            XCTAssertEqual(vector.size, CGSize(width: 9, height: 7))
        }
    }

    func testPicturesOfADocumentOpenBeforeTheyAreDrawn() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("icons"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let devkit = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { path, _ in path.deletingLastPathComponent() }
        let sample = devkit.appendingPathComponent("media/fixtures/sample.png")
        for name in ["icons/later.png", "icons/unused.png", "avatar.png"] { try FileManager.default.copyItem(at: sample, to: folder.appendingPathComponent(name)) }
        try #"<svg width="9" height="7" viewBox="0 0 9 7"><path d="M0 0H9V7Z"/></svg>"#.write(to: folder.appendingPathComponent("icons/shape.svg"), atomically: true, encoding: .utf8)
        try #"{"later": {"file": "later.png"}, "unused": {"file": "unused.png"}}"#.write(to: folder.appendingPathComponent("icons/icons.json"), atomically: true, encoding: .utf8)
        try #"{"user:*": "avatar.png"}"#.write(to: folder.appendingPathComponent("media.json"), atomically: true, encoding: .utf8)
        let page = folder.appendingPathComponent("page.loom")
        try """
        state open = false
        VStack { Text("Hi"); if open { Image("later"); Image("user:1"); Image("user:2"); Image("shape"); Image("missing"); Image("../avatar") } }
        """.write(to: page, atomically: true, encoding: .utf8)
        let screen = try Screen(Options([page.path, "--icons", folder.appendingPathComponent("icons").path, "--media", folder.appendingPathComponent("media.json").path]))
        XCTAssertEqual(Set(screen.images.handles.keys.map { URL(fileURLWithPath: $0).lastPathComponent }), ["later.png", "avatar.png"])
        guard case .vector? = screen.images.art("shape") else { return XCTFail("Expected a vector icon") }
    }
}
