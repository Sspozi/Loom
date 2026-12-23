import Foundation
import LoomCompiler
import LoomUI

package enum LoomScaffold {
    package static func create(kind: String, path: String?, in directory: URL) throws -> [URL] {
        let target = URL(fileURLWithPath: path ?? "example.\(kind)", relativeTo: directory).standardizedFileURL
        let name = target.lastPathComponent
        guard ["screen", "component", "plugin"].contains(kind) else { throw LoomToolError("choose screen, component or plugin") }
        guard LoomScreenID.isValid(name), !["test", "mock", "default"].contains(name.split(separator: ".").last.map(String.init) ?? "") else {
            throw LoomToolError("use a file name with letters, digits, dots, underscores or hyphens")
        }
        let files = try files(kind: kind, name: name)
        let folder = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let paths = files.map { folder.appendingPathComponent($0.0) }
        if let existing = paths.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            throw LoomToolError("already exists: \(existing.path)")
        }
        var created: [URL] = []
        do {
            for (path, file) in zip(paths, files) {
                try Data(file.1.utf8).write(to: path, options: .withoutOverwriting)
                created.append(path)
            }
        } catch {
            for path in created { try? FileManager.default.removeItem(at: path) }
            throw error
        }
        return paths
    }

    static func files(kind: String, name: String) throws -> [(String, String)] {
        let type = name.split(whereSeparator: { ".-_".contains($0) }).map { $0.prefix(1).uppercased() + String($0.dropFirst()) }.joined()
        guard !type.isEmpty else { throw LoomToolError("include a letter or digit in the name") }
        let symbol = type.first?.isNumber == true ? "Loom" + type : type
        let componentName = LoomSyntax.views.contains(symbol) ? "\(symbol)Component" : symbol
        let body = "Text(label).id(\"title\")"
        let view = kind == "component" ? "component \(componentName)(label) { \(body) }\n\(componentName)(label: label)" : "VStack { \(body) }.id(\"root\")"
        var files = [
            ("\(name).loom", "state label = \"Preview\"\n\(kind == "plugin" ? "meta plugin = \"\(name)\"\n" : "")\(view)\n"),
            ("\(name).test.loom", "test \"renders the fixture\" { expect(element(\"title\").visible); expect(element(\"title\").text == \"Example\") }\n"),
            ("\(name).mock.json", "{\n  \"state\": {\"label\": \"Example\"},\n  \"scenarios\": {\"dark\": {\"theme\": \"dark\"}}\n}\n")
        ]
        if kind == "plugin" {
            files.append(("\(symbol)Plugin.swift", """
            import Foundation
            import LoomCore
            import LoomUI

            final class \(symbol)Plugin: LoomViewPlugin {
                static let install: Void = LoomPlugins.register { _, document in
                    document.meta["plugin"]?.asString == "\(name)" ? \(symbol)Plugin() : nil
                }

                func didRender(_ view: LoomView) {}
                func transform(for element: Element) -> LoomPluginTransform? { nil }
                func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { false }
                func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
                func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
                func detach(_ view: LoomView) {}
            }

            """))
        }
        return files
    }
}
