import Foundation
import LoomCompiler
@testable import LoomTools
import XCTest

final class ScaffoldTests: XCTestCase {
    func testPluginUsesTheHostContract() throws {
        let files = try LoomScaffold.files(kind: "plugin", name: "3d-card")
        XCTAssertEqual(files.map { $0.0 }, ["3d-card.loom", "3d-card.test.loom", "3d-card.mock.json", "Loom3dCardPlugin.swift"])
        let document = try LoomCompiler.compile(files[0].1)
        XCTAssertEqual(document.meta["plugin"]?.asString, "3d-card")
        let plugin = files[3].1
        XCTAssertTrue(plugin.contains("class Loom3dCardPlugin: LoomViewPlugin"))
        XCTAssertTrue(plugin.contains("transform(for element: Element) -> LoomPluginTransform?"))
        XCTAssertFalse(plugin.contains("AppKit"))
        XCTAssertFalse(plugin.contains("CATransform3D"))
    }

    func testBuiltInViewNameAndScreen() throws {
        for kind in ["component", "screen"] {
            let files = try LoomScaffold.files(kind: kind, name: "v-stack")
            XCTAssertEqual(files.count, 3)
            XCTAssertEqual(files[0].1.contains("component VStackComponent("), kind == "component")
            _ = try LoomCompiler.compile(files[0].1)
        }
        XCTAssertThrowsError(try LoomScaffold.files(kind: "component", name: "_-"))
    }

    func testSharedWriterValidatesBeforeCreatingAndPreservesCollisions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for path in ["bad/thing.test", "bad/thing.mock", "bad/components", "bad/thing..name", "bad/-_"] {
            XCTAssertThrowsError(try LoomScaffold.create(kind: "screen", path: path, in: directory))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        let paths = try LoomScaffold.create(kind: "component", path: "nested/text", in: directory)
        XCTAssertEqual(paths.map(\.lastPathComponent), ["text.loom", "text.test.loom", "text.mock.json"])
        let source = try String(contentsOf: paths[0], encoding: .utf8)
        _ = try LoomCompiler.compile(source)
        try FileManager.default.removeItem(at: paths[0])
        let existing = Data("existing".utf8)
        try existing.write(to: paths[1])
        XCTAssertThrowsError(try LoomScaffold.create(kind: "component", path: "nested/text", in: directory))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths[0].path))
        XCTAssertEqual(try Data(contentsOf: paths[1]), existing)
        XCTAssertEqual(try LoomScaffold.create(kind: "screen", path: nil, in: directory).first?.lastPathComponent, "example.screen.loom")
    }
}
