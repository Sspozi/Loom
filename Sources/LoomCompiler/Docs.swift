import Foundation
import LoomCore

public enum LoomDocs {
    public static let index = ["start", "state", "language", "layout", "lists", "overlays", "input", "accessibility", "controls", "views", "text", "theme", "skins", "surface", "animation", "testing", "troubleshooting", "stdlib", "recipes", "screens", "agents", "metrics", "effect-metrics", "hosting", "hosting-surfaces", "hosting-editor", "hosting-windows", "specialised", "shaders", "physics", "scene3d", "glyphs3d", "game", "audio"]
    public static let generatedTopics = ["prelude", "reference", "libraries"]
    public static let pages: [String] = {
        #if canImport(Darwin)
        let files = Set((LoomCompilerResources.bundle.urls(forResourcesWithExtension: "md", subdirectory: "Docs") ?? []).map { $0.deletingPathExtension().lastPathComponent })
        #else
        let directory = LoomCompilerResources.bundle.resourceURL?.appendingPathComponent("Docs")
        let listed = directory.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        let files = Set(listed.filter { $0.pathExtension == "md" }.map { $0.deletingPathExtension().lastPathComponent })
        #endif
        return index.filter { files.contains($0) } + files.subtracting(index).sorted()
    }()
    public static var topics: [String] { pages + generatedTopics + hostTopics }
    public static var hostTopics: [String] {
        LoomHostProfile.current.docTopics.filter { !pages.contains($0) && !generatedTopics.contains($0) }
    }

    public static func hostPage(_ topic: String) -> String? {
        guard hostTopics.contains(topic) else { return nil }
        return LoomHostProfile.current.doc(topic)
    }

    public struct HostVocabulary {
        public var colors: [String]
        public var fonts: [String]
        public var images: [String]
        public var capabilities: [String]

        public init(colors: [String] = [], fonts: [String] = [], images: [String] = [], capabilities: [String] = []) {
            self.colors = colors
            self.fonts = fonts
            self.images = images
            self.capabilities = capabilities
        }
    }

    public static func text(_ topic: String, prelude: String? = LoomHostProfile.current.prelude, components: String? = nil, host: HostVocabulary = HostVocabulary(), libraries: @autoclosure () -> LoomLibraries = LoomHostProfile.current.libraries()) -> String? {
        if topic == "reference" { return reference(prelude: prelude, components: components, host: host) }
        if topic == "libraries" { return librariesReference(libraries()) }
        if topic == "prelude" { return LoomHostProfile.current.preludeDocs }
        return page(topic) ?? hostPage(topic)
    }

    public static func page(_ topic: String) -> String? {
        guard pages.contains(topic), let root = LoomCompilerResources.bundle.resourceURL else { return nil }
        return try? String(contentsOf: root.appendingPathComponent("Docs/\(topic).md"), encoding: .utf8)
    }

    public static func librariesReference(_ libraries: LoomLibraries) -> String {
        var out = "# Loom libraries (generated from the host's libraries)\n\n"
        out += "Use a library with `import <name>` at the top of the file, then call `name.function(…)`: pure functions in expressions, actions in action blocks.\n\n"
        out += "Access: `public` works in every document, including untrusted ones such as third-party widgets; `user` needs a user or app document; `app` only screens the host ships at app trust. A document whose trust is lower than a function's access does not compile, does not load, and the call does nothing at run time. `sensitive` after the access marks a function that signs in or out, changes sign-in protection, ends sessions, deletes the account, reveals secrets or moves money: a user's change to a screen can't call it, even when the screen runs at app trust.\n\n"
        for library in libraries.libraries.values.sorted(by: { $0.name < $1.name }) {
            out += "## \(library.name)\n\n\(library.summary)\n\n| Function | Kind | Access | What it does |\n|---|---|---|---|\n"
            for f in library.functions {
                let kindName: String
                switch f.kind {
                case .pure: kindName = "value"
                case .action: kindName = "action"
                case .source: kindName = "source"
                case .async: kindName = "async"
                }
                let access = f.sensitive == nil ? f.access.name : f.access.name + ", sensitive"
                out += "| `\(f.signature)` | \(kindName) | \(access) | \(f.summary) |\n"
            }
            out += "\n"
        }
        return out
    }

    public static func reference(prelude: String?, components: String?, host: HostVocabulary) -> String {
        var out = "# Loom reference (generated from the running engine)\n\n"
        out += "## Views\n\n" + LoomSyntax.views.joined(separator: ", ") + "\n\n"
        let properties = PropKey.allCases.filter { !$0.isInternal }.map { String(describing: $0) }.sorted()
        out += "## Properties (use as `.name(value)` or `name:`)\n\n" + properties.joined(separator: ", ") + "\n\n"
        let aliases = PropKey.aliases.map { "\($0.key) → \(String(describing: $0.value))" }.sorted()
        out += "Aliases: " + aliases.joined(separator: ", ") + "\n\n"
        out += "Shorthand modifiers: bold(), fillWidth(), fillHeight(), grow(), border(), shadow(), animation(), padding(h:v:top:bottom:leading:trailing:), margin(h:v:top:bottom:leading:trailing:), lineHeight(n)/lineHeight(points:), cornerRadius(topLeading:topTrailing:bottomLeading:bottomTrailing:), border(color, top:bottom:leading:trailing:), border(color, width, dash:), frame(width:height:min…:max…:), offset(x:y:), font(size:weight:)\n\n"
        out += "## Functions\n\n" + Builtin.allCases.map { String(describing: $0) }.joined(separator: ", ") + " (aliases: len, string, tr, sorted, reversed, where)\n\nWith a lambda (`x => e`, `(x, i) => e`): " + LoomSyntax.lambdaFunctions.joined(separator: ", ") + "\n\n"
        out += "## Keywords\n\n" + LoomSyntax.keywords.sorted().joined(separator: ", ") + "\n\n"
        for (title, source) in [("Prelude components", prelude), ("User components", components)] {
            guard let source = source, !source.isEmpty else { continue }
            out += "## \(title)\n\n"
            for c in LoomSyntax.components(source) {
                out += "- `\(c.name)(\(c.parameters.joined(separator: ", ")))`\n"
            }
            out += "\n```\n" + source.trimmingCharacters(in: .whitespacesAndNewlines) + "\n```\n\n"
        }
        if !host.colors.isEmpty { out += "## Theme colour tokens\n\n" + host.colors.sorted().joined(separator: ", ") + "\n\n" }
        if !host.fonts.isEmpty { out += "## Font styles\n\n" + host.fonts.sorted().joined(separator: ", ") + "\n\n" }
        if !host.images.isEmpty { out += "## Images\n\n" + host.images.sorted().joined(separator: ", ") + "\n\nAny other name is drawn as an SF Symbol.\n\n" }
        if !host.capabilities.isEmpty { out += "## Host capabilities\n\n" + host.capabilities.sorted().joined(separator: ", ") + "\n\n" }
        return out
    }
}
