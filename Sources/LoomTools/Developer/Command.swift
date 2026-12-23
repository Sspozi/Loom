import Foundation
import LoomCompiler
import LoomCore
import LoomUI

public struct LoomDeveloperCommand {
    public struct Result {
        public let ok: Bool
        public let message: String
        public let payload: [String: Any]

        public var json: Data {
            (try? JSONSerialization.data(withJSONObject: payload.merging(["ok": ok]) { _, ok in ok }, options: [.sortedKeys])) ?? Data()
        }
    }

    public static let commands: Set<String> = ["task", "contract-test", "previews", "ast", "record", "graph", "budget", "bench", "validate", "query", "diff", "new", "check", "test", "shot", "tree", "profile", "run", "find", "docs", "help", "--help", "-h"]
    public static func usage(_ program: String = "loomc") -> String {
        """
    \(program) new <screen|component|plugin> [name]
    \(program) check [screen|file|dir]
    \(program) test <file|dir|screen> [--filter text] [--scenario name]
    \(program) shot <screen> [--scenario name] [--dark] [--rtl] <out.png>
    \(program) shot <screen> --all <dir> [--rtl]  every scenario of the mock file, light and dark, into <dir>
    \(program) task <screen> "<goal>" <budget> [--tokens n] [--element id] [--variants JSON]   dry run
    \(program) contract-test [component]
    \(program) previews <screen|@Contract> '<JSON variants>' <out.png>
    \(program) ast <screen> '<JSON edit array>' [--output path]
    \(program) record <screen> [--scenario name] [--width points] [--step n] [--element id] [--anonymize true]
    \(program) graph <screen|component|lib.fn> [--offset n] [--limit n]
    \(program) budget <screen> [--scenario name]
    \(program) bench <screen[@scenario]|dir>... [--runs n] [--fixture file.mock.json] [--snapshots dir] [--output report.json]   opens, settles, updates and scrolls each screen; needs LOOM_BENCH=1
    \(program) validate <screen> [--width n] [--inset n]
    \(program) query <screen> "kind=text and truncated" [--tokens n]
    \(program) diff <before.json> <after.json> [--points n] [--color n]
    \(program) tree <screen> [--scenario name]   [--element id] [--question why] [--width points] [--tokens n]
    \(program) profile <screen> [--scenario name]
    \(program) run <screen> [--scenario name] --journal <out.json>
    \(program) find <visible text>
    \(program) docs [topic [heading|part] | name | search <english words> | <section id> [part] | grep <words>]
    Every command accepts --json and --repo <path>.
    Check, test, shot, tree, profile and run accept repeatable --library <manifest.json>, --profile <dir> (a host profile written by
    loomc export-profile) and --trust <untrusted|user|app> (default app; plugins and widgets are checked at the trust their host gives them).
    """
    }

    private let currentDirectory: URL
    public let program: String

    public init(currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath), program: String = "loomc") {
        self.currentDirectory = currentDirectory.standardizedFileURL
        self.program = program
    }

    public func run(_ input: [String]) -> Result {
        do {
            return try dispatch(input)
        } catch {
            let message = String(describing: error)
            return Result(ok: false, message: message, payload: ["error": message])
        }
    }

    private func dispatch(_ arguments: [String]) throws -> Result {
        let input = arguments.filter { $0 != "--json" }
        guard let command = input.first, !["help", "--help", "-h"].contains(command) else {
            let usage = Self.usage(program)
            return Result(ok: true, message: usage, payload: ["usage": usage])
        }
        let optionsByCommand: [String: Set<String>] = [
            "task": ["--tokens", "--element", "--variants"], "contract-test": [], "previews": [], "ast": ["--output", "--profile", "--library"], "record": ["--step", "--scenario", "--width", "--element", "--anonymize"], "graph": ["--limit", "--offset"], "budget": ["--scenario", "--profile", "--library"], "bench": ["--runs", "--fixture", "--snapshots", "--output", "--library", "--profile", "--trust"], "validate": ["--inset", "--scenario", "--width", "--profile", "--library"], "query": ["--tokens", "--scenario", "--width", "--profile", "--library"], "diff": ["--points", "--color"], "new": [], "check": ["--library", "--profile", "--trust"], "test": ["--filter", "--scenario", "--library", "--profile", "--trust"],
            "shot": ["--scenario", "--all", "--library", "--profile", "--trust"], "tree": ["--element", "--question", "--tokens", "--width", "--scenario", "--library", "--profile", "--trust"], "profile": ["--scenario", "--library", "--profile", "--trust", "--top"],
            "run": ["--scenario", "--journal", "--library", "--profile", "--trust"], "find": [], "docs": []
        ]
        guard let allowed = optionsByCommand[command] else { throw LoomToolError("unknown command \(command). Run \(program) help.") }
        var positionals: [String] = []
        var values: [String: String] = [:]
        var libraryPaths: [String] = []
        var dark = false
        var rightToLeft = false
        var args = input.dropFirst()
        while let arg = args.popFirst() {
            if arg == "--dark", command == "shot" { dark = true; continue }
            if arg == "--rtl", command == "shot" { rightToLeft = true; continue }
            if arg == "--repo" || allowed.contains(arg) {
                guard values[arg] == nil, let value = args.popFirst(), !value.hasPrefix("--") else {
                    throw LoomToolError("\(arg) requires one value")
                }
                if arg == "--library" {
                    libraryPaths.append(value)
                } else {
                    values[arg] = value
                }
            } else if arg.hasPrefix("-") {
                throw LoomToolError("unknown option \(arg) for \(program) \(command)")
            } else {
                positionals.append(arg)
            }
        }
        let root = values["--repo"].map(local) ?? repository()
        let libraries = try libraryPaths.map { try LoomLibraryManifest.load(local($0)) }
        let profile = try values["--profile"].map { try LoomHostProfileFile.load(local($0)).with(tooling: LoomHostProfile.current.tooling) } ?? .current
        let trust = try values["--trust"].map { name in
            guard let trust = LoomTrust.allCases.first(where: { $0.name == name }) else { throw LoomToolError("--trust takes untrusted, user or app") }
            return trust
        } ?? .app
        lazy var tools = LoomDeveloperTools(root: root, libraries: libraries, profile: profile, trust: trust)
        let scenario = values["--scenario"]
        func number(_ name: String) throws -> Double? {
            try values[name].map { value in
                guard let number = Double(value) else { throw LoomToolError("\(name) takes a number") }
                return number
            }
        }
        func integer(_ name: String) throws -> Int? {
            try values[name].map { value in
                guard let number = Int(value) else { throw LoomToolError("\(name) takes an integer") }
                return number
            }
        }
        func result(_ message: String, _ payload: [String: Any], ok: Bool = true) -> Result {
            Result(ok: ok, message: message, payload: payload)
        }
        func require(_ count: ClosedRange<Int>) throws {
            guard count.contains(positionals.count) else { throw LoomToolError("wrong number of arguments for \(program) \(command). Run \(program) help.") }
        }
        func screen(_ value: String) throws -> URL {
            let path = local(value)
            if FileManager.default.fileExists(atPath: path.path) { return path }
            if let root, let file = LoomDirectoryHost.repositoryScreens(root: root)[value] { return file }
            throw LoomToolError("screen or path not found: \(value)")
        }
        switch command {
        case "new":
            try require(1...2)
            let paths = try LoomScaffold.create(kind: positionals[0], path: positionals.count == 2 ? positionals[1] : nil, in: currentDirectory)
            let folder = paths[0].deletingLastPathComponent()
            let shown = folder.standardizedFileURL.path == currentDirectory.path ? paths.map(\.lastPathComponent) : paths.map(\.path)
            return result("Created \(shown.joined(separator: ", "))", ["files": paths.map(\.path)])
        case "check":
            try require(0...1)
            let path = try positionals.first.map(screen)
            return try runCheck(path, root: root, tools: tools)
        case "test":
            try require(1...1)
            let report = try tools.test(screen(positionals[0]), filter: values["--filter"], scenario: scenario)
            let failures = report.tests.compactMap { test in test.error.map { "\(test.file):\(test.line) \(test.name): \($0)" } }
            return result((["\(report.passed) passed, \(report.failed) failed"] + failures).joined(separator: "\n"),
                          try object(report), ok: report.failed == 0)
        case "shot":
            if let allDir = values["--all"] {
                try require(1...1)
                guard scenario == nil, !dark else { throw LoomToolError("--all renders every scenario in both themes; leave out --scenario and --dark") }
                return try runShotAll(try screen(positionals[0]), folder: local(allDir), rightToLeft: rightToLeft, tools: tools)
            }
            try require(2...2)
            let output = local(positionals[1])
            let report = try tools.shotSummary(screen(positionals[0]), scenario: scenario, dark: dark, rightToLeft: rightToLeft, to: output)
            return result("Rendered \(output.path) (\(report.width)×\(report.height), scenario \(report.scenario), theme \(report.theme))", report.dictionary)
        case "contract-test":
            try require(0...1)
            let selected = profile.previewContracts.filter { positionals.isEmpty || $0.key == positionals.first }
            let report = try LoomContractTests.run(selected, prelude: profile.prelude ?? "", reference: profile.referencePrelude?())
            return result(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self), report, ok: report["passed"] as? Bool == true)
        case "previews":
            try require(3...3)
            let key = positionals[0]
            let component = key.hasPrefix("@") ? String(key.dropFirst()) : nil
            guard let variants = try JSONSerialization.jsonObject(with: Data(positionals[1].utf8)) as? [[String: Any]] else { throw LoomToolError("Expected a JSON variant array") }
            let output = local(positionals[2])
            guard output.pathExtension == "png" else { throw LoomToolError("Use a PNG destination") }
            let report = try tools.previews(component == nil ? screen(key) : nil, component: component, variants: variants, output: output)
            return result(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self), report)
        case "task":
            try require(3...3)
            guard let attempts = Int(positionals[2]), let tokens = Int(values["--tokens"] ?? "4000") else { throw LoomToolError("Expected numeric budgets") }
            let file = try screen(positionals[0])
            let id = file.deletingPathExtension().lastPathComponent
            var args: [String: Any] = ["screen": id, "goal": positionals[1], "budget": attempts, "tokens": tokens, "dry_run": true]
            args["element"] = values["--element"]
            if let variants = values["--variants"] {
                args["variants"] = try JSONDecoder().decode([[String: [[String: String]]]].self, from: Data(variants.utf8))
            }
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: scratch) }
            var context = tools.context(for: LoomScenario())
            context.libraries = tools.registry
            var night = LoomScenario()
            night.theme = "dark"
            let themes = [("light", context.theme), ("dark", tools.context(for: night).theme)]
            let host = LoomDirectoryHost(bundled: { [id: file] }, overrides: scratch, renderDirectory: scratch, prelude: profile.prelude,
                                         context: { context }, themes: { themes }, grantsAppAccess: true)
            let report = LoomAgentTools(host: host).call("loom_task", args)
            let success = ["satisfied", "success"].contains(report["stop"] as? String ?? "")
            return result(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self), report, ok: success)
        case "ast":
            try require(2...2)
            let file = try screen(positionals[0])
            let base = try String(contentsOf: file, encoding: .utf8)
            let edits = try JSONDecoder().decode([[String: String]].self, from: Data(positionals[1].utf8))
            guard !edits.isEmpty, edits.allSatisfy({ $0["op"] != nil }) else { throw LoomToolError("Expected structural operations") }
            let source = try LoomAgentTools.apply(edits, to: base)
            _ = try tools.compile(file, source: source)
            let diff = LoomAgentTools.shortDiff(from: base, to: source, name: file.deletingPathExtension().lastPathComponent)
            if let value = values["--output"] {
                let output = local(value)
                guard output.pathExtension == "loom", !FileManager.default.fileExists(atPath: output.path) || output == file else {
                    throw LoomToolError("Choose a new .loom file or the original screen")
                }
                guard try String(contentsOf: file, encoding: .utf8) == base else { throw LoomToolError("The screen changed") }
                try source.write(to: output, atomically: true, encoding: .utf8)
            }
            return result(diff, ["diff": diff, "source": source])
        case "record":
            try require(1...1)
            guard let anonymize = Bool(values["--anonymize"] ?? "false") else { throw LoomToolError("--anonymize takes true or false") }
            let report = try tools.record(screen(positionals[0]), scenario: scenario, width: number("--width"), step: integer("--step") ?? -1, element: values["--element"], anonymize: anonymize)
            return result(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self), report)
        case "graph":
            try require(1...1)
            guard let limit = Int(values["--limit"] ?? "80") else { throw LoomToolError("--limit takes an integer") }
            guard let offset = Int(values["--offset"] ?? "0") else { throw LoomToolError("--offset takes an integer") }
            let graph = try tools.graph(positionals[0], limit: limit, offset: offset)
            return result(String(decoding: try JSONSerialization.data(withJSONObject: graph, options: [.sortedKeys]), as: UTF8.self), graph)
        case "budget":
            try require(1...1)
            let report = try tools.budget(screen(positionals[0]), scenario: scenario)
            return result(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self), report, ok: report["passed"] as? Bool == true)
        case "bench":
            guard !positionals.isEmpty, let runs = Int(values["--runs"] ?? "5"), runs > 0 else { throw LoomToolError("bench takes screens or folders and a positive --runs") }
            let screens = try positionals.flatMap { name -> [(file: URL, scenario: String?)] in
                let parts = name.split(separator: "@", maxSplits: 1).map(String.init)
                let file = try screen(parts[0])
                let folder = try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                return folder ? LoomDeveloperTools.benchScreens(in: file).map { ($0, nil) } : [(file, parts.count > 1 ? parts[1] : nil)]
            }
            let report = try tools.bench(screens, fixture: values["--fixture"].map(local), runs: runs, snapshots: values["--snapshots"].map(local))
            if let output = values["--output"] {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(report).write(to: local(output), options: .atomic)
            }
            let failures = report.failed.keys.sorted().map { "\($0): \(report.failed[$0] ?? "")" }
            return result((["\(report.screens.count) screens, \(report.failed.count) failed"] + failures).joined(separator: "\n"), values["--output"] == nil ? try object(report) : ["screens": report.screens.count, "failed": report.failed])
        case "validate":
            try require(1...1)
            let issues = try tools.validateLayout(screen(positionals[0]), scenario: scenario, width: number("--width"), inset: number("--inset") ?? 0)
            return result(String(decoding: try JSONSerialization.data(withJSONObject: issues, options: [.sortedKeys]), as: UTF8.self), ["findings": issues])
        case "query":
            try require(2...2)
            let rows = try tools.tree(screen(positionals[0]), scenario: scenario, width: number("--width"), analysis: true)
            let payload = try LoomElementIndex(rows).query(positionals[1], tokens: integer("--tokens") ?? 2000)
            return result(String(decoding: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), as: UTF8.self), payload)
        case "diff":
            try require(2...2)
            func read(_ path: String) throws -> [[String: Any]] {
                let data = try Data(contentsOf: local(path))
                guard let value = LoomJSON.decodeUTF8(data, maxBytes: 4 << 20, maxNodes: 200000, maxDepth: 32)?.json,
                      let rows = value as? [[String: Any]] ?? (value as? [String: Any])?["elements"] as? [[String: Any]] else {
                    throw LoomToolError("Expected an element tree")
                }
                return rows
            }
            guard let points = Double(values["--points"] ?? "0"), points.isFinite, points >= 0 else {
                throw LoomToolError("--points takes a finite nonnegative number")
            }
            guard let color = Int(values["--color"] ?? "0"), color >= 0 else { throw LoomToolError("--color takes a nonnegative integer") }
            let changes = try LoomElementDiff.compare(read(positionals[0]), read(positionals[1]), points: points, color: color)
            return result(String(decoding: try JSONSerialization.data(withJSONObject: changes, options: [.sortedKeys]), as: UTF8.self), ["changes": changes])
        case "tree":
            try require(1...1)
            let elements = try tools.tree(screen(positionals[0]), scenario: scenario, element: values["--element"], question: values["--question"], tokens: integer("--tokens"), width: number("--width"))
            if values["--question"] != nil {
                return result(String(decoding: try JSONSerialization.data(withJSONObject: elements, options: [.sortedKeys]), as: UTF8.self), ["elements": elements])
            }
            return result(LoomDeveloperTools.describeTree(elements), ["elements": elements])
        case "profile":
            try require(1...1)
            let report = try tools.profile(screen(positionals[0]), scenario: scenario)
            let top = try values["--top"].map { value in
                guard let count = Int(value), count > 0 else { throw LoomToolError("--top takes a positive number") }
                return count
            } ?? 15
            return result(report.summary(top: top), try object(report))
        case "run":
            try require(1...1)
            guard let path = values["--journal"] else { throw LoomToolError("\(program) run requires --journal <out.json>") }
            let output = local(path)
            let journal = try tools.run(screen(positionals[0]), scenario: scenario, writing: output)
            let errors = journal.entries.filter { $0.kind == "error" }.map { entry in entry.value?.asString ?? entry.name }
            let message = (["Recorded \(journal.entries.count) entries in \(output.path)"] + errors.prefix(8)).joined(separator: "\n")
            return result(message, ["journal": output.path, "entries": journal.entries.count, "errors": errors])
        case "find":
            guard !positionals.isEmpty, let root else { throw LoomToolError("\(program) find requires visible text and a repository") }
            return try runFind(positionals.joined(separator: " "), at: root, tools: tools)
        case "docs":
            let cliText = root.flatMap(cliDocs)
            let topics = LoomDocs.topics + (cliText == nil ? [] : ["cli"])
            guard !positionals.isEmpty else { return result(topics.joined(separator: "\n"), ["topics": topics]) }
            let topic = positionals.joined(separator: " ")
            if LoomDocs.repositoryRoot == nil, let root { LoomDocs.repositoryRoot = root }
            let whole = LoomDocs.text(topic) ?? (topic == "prelude" ? LoomAgentTools.noPreludeText : nil)
            let found = whole.map { LoomDocs.bounded(topic, $0) } ?? LoomDocs.lookup(topic)
            let text = topic == "cli" ? cliText : found
            guard let text else { throw LoomToolError("unknown docs topic \(topic). Available: \(topics.joined(separator: ", "))") }
            return result(text, ["topic": topic, "text": text])
        default:
            throw LoomToolError("unknown command \(command)")
        }
    }

    private func object<T: Encodable>(_ value: T) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any] else {
            throw LoomToolError("invalid report")
        }
        return object
    }

    private func local(_ path: String) -> URL {
        URL(fileURLWithPath: path, relativeTo: currentDirectory).standardizedFileURL
    }

    private func cliDocs(in root: URL) -> String? {
        for path in LoomHostProfile.current.tooling.cliGuidePaths {
            if let text = try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) {
                return text
            }
        }
        return nil
    }

    private func repository() -> URL? {
        LoomHostProfile.current.tooling.repositoryRoot(from: currentDirectory)
    }

    private func checkFiles(_ path: URL?, root: URL?) throws -> [URL] {
        func withSidecars(_ screen: URL) -> [URL] {
            let stem = screen.deletingPathExtension()
            let companions = ["test.loom", "mock.loom", "mock.json"].map(stem.appendingPathExtension)
            return [screen] + companions.filter { FileManager.default.fileExists(atPath: $0.path) }
        }
        var directory: ObjCBool = false
        if let path, FileManager.default.fileExists(atPath: path.path, isDirectory: &directory), !directory.boolValue {
            return path.pathExtension == "loom" && !path.deletingPathExtension().lastPathComponent.hasSuffix(".test") &&
                !path.deletingPathExtension().lastPathComponent.hasSuffix(".mock") ? withSidecars(path) : [path]
        }
        if path == nil, let root {
            let screens = LoomDirectoryHost.repositoryScreens(root: root)
            guard !screens.isEmpty else { throw LoomToolError("no Loom screens in \(root.path)") }
            return screens.values.flatMap(withSidecars).sorted { $0.path < $1.path }
        }
        let folder = path ?? currentDirectory
        let files = walk(folder) { $0.pathExtension == "loom" || $0.lastPathComponent.hasSuffix(".mock.json") }
        guard !files.isEmpty else { throw LoomToolError("no Loom sources in \(folder.path)") }
        return files
    }

    private func walk(_ folder: URL, matching: (URL) -> Bool) -> [URL] {
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [], options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var urls: [URL] = []
        while let url = walker?.nextObject() as? URL {
            if ["submodules", "third-party", "node_modules"].contains(url.lastPathComponent) { walker?.skipDescendants() }
            if matching(url) { urls.append(url) }
        }
        return urls.sorted { $0.path < $1.path }
    }

    private struct CheckIssue {
        let file: String
        let line: Int?
        let column: Int?
        let severity: String
        let message: String

        init(file: String, line: Int? = nil, column: Int? = nil, severity: String, message: String) {
            self.file = file
            self.line = line
            self.column = column
            self.severity = severity
            self.message = message
        }

        var formattedLine: String {
            let location = line.map { ":\($0)" + (column.map { $0 > 0 ? ":\($0)" : "" } ?? "") } ?? ""
            return "\(file)\(location) \(message)"
        }

        var dictionary: [String: Any] {
            var dict: [String: Any] = ["file": file, "severity": severity, "message": message]
            if let line { dict["line"] = line }
            if let column { dict["column"] = column }
            return dict
        }
    }

    private struct FindReferences {
        var ids: Set<Substring> = []
        var modules: Set<Substring> = []

        init() {}

        init?<Screens: Sequence>(_ screens: Screens) where Screens.Element == FindScreenMatch {
            for screen in screens {
                guard LoomAgentTools.isValidScreenId(screen.id) else { return nil }
                ids.insert(screen.id[...])
                for name in screen.imports {
                    guard LoomAgentTools.isValidScreenId(name), !name.contains(".") else { return nil }
                    modules.insert(name[...])
                }
            }
        }

        func matches(in source: String, canImplementLibrary: Bool) -> FindReferences? {
            let bytes = source.utf8
            guard bytes.allSatisfy({ $0 < 128 }) else { return nil }
            var found = FindReferences()
            var quote = bytes.firstIndex(of: UInt8(ascii: "\""))
            while let opening = quote {
                let start = bytes.index(after: opening)
                quote = bytes[start...].firstIndex(of: UInt8(ascii: "\""))
                let end = quote ?? bytes.endIndex
                if quote != nil, start != end, ids.contains(source[start..<end]) {
                    found.ids.insert(source[start..<end])
                }
                if canImplementLibrary, let dot = bytes[start..<end].firstIndex(of: UInt8(ascii: ".")),
                   modules.contains(source[start..<dot]) {
                    found.modules.insert(source[start..<dot])
                }
            }
            return found
        }
    }

    private struct FindScreenMatch {
        let id: String
        let file: String
        var hosts: [String] = []
        var libraries: [String] = []
        let imports: [String]

        mutating func recordReferences(in source: String, matches: FindReferences?, canImplementLibrary: Bool, relativePath: @autoclosure () -> String) {
            if matches?.ids.contains(id[...]) ?? source.contains("\"\(id)\"") { hosts.append(relativePath()) }
            if canImplementLibrary, imports.contains(where: { matches?.modules.contains($0[...]) ?? source.contains("\"\($0).") }) {
                libraries.append(relativePath())
            }
        }

        var formattedLines: [String] {
            ["  \(file)"] + (hosts + libraries).map { "    \($0)" }
        }

        var dictionary: [String: Any] {
            ["id": id, "file": file, "hosts": hosts, "libraries": libraries, "imports": imports]
        }
    }

    private struct FindMatch {
        let key: String
        let text: String
        let screens: [FindScreenMatch]

        var formattedText: String {
            (["\(key) — \(text)"] + screens.flatMap(\.formattedLines)).joined(separator: "\n")
        }

        var dictionary: [String: Any] {
            ["key": key, "text": text, "screens": screens.map(\.dictionary)]
        }
    }

    private func runCheck(_ path: URL?, root: URL?, tools: LoomDeveloperTools) throws -> Result {
        let files = try checkFiles(path, root: root)
        var issues: [CheckIssue] = []
        var nodes = 0
        var checked = 0
        var skipped = 0
        var previousScreen: (url: URL, document: Document)?
        for file in files {
            do {
                if file.lastPathComponent.hasSuffix(".test.loom") {
                    let source = try String(contentsOf: file, encoding: .utf8)
                    let tests = try LoomFixtureBlock.parse(source, keyword: "test")
                    guard !tests.isEmpty else { throw LoomToolError("expected at least one test") }
                    let testIssues = checkTestCommands(tests, file: file)
                    if !testIssues.isEmpty {
                        issues += testIssues
                        continue
                    }
                } else if file.lastPathComponent.hasSuffix(".mock.loom") || file.lastPathComponent.hasSuffix(".mock.json") {
                    let screen = file.deletingPathExtension().deletingPathExtension().appendingPathExtension("loom")
                    let registry = try tools.fixtureRegistry(for: screen)
                    let doc: Document
                    do {
                        if let previousScreen, previousScreen.url == screen.standardizedFileURL {
                            doc = previousScreen.document
                        } else {
                            doc = try tools.compile(screen, registry: registry)
                        }
                    } catch let error as CompileError {
                        if files.contains(where: { $0.standardizedFileURL.path == screen.standardizedFileURL.path }) {
                            skipped += 1
                            issues.append(CheckIssue(file: file.path, severity: "skipped", message: "skipped: \(screen.lastPathComponent) does not compile"))
                        } else {
                            issues.append(CheckIssue(file: error.file ?? screen.path, line: error.line, column: error.column, severity: "error", message: error.message))
                        }
                        continue
                    }
                    let scenarios = try LoomScenarioFile.load(beside: screen)
                    for name in scenarios.names {
                        do {
                            try scenarios.resolve(name).validate(document: doc, registry: registry)
                        } catch {
                            throw LoomToolError("\(name): \(error)")
                        }
                    }
                } else {
                    previousScreen = nil
                    func checkLocalization(_ references: [(key: String, line: Int)]) {
                        for reference in references where tools.strings[reference.key] == nil {
                            issues.append(CheckIssue(file: file.path, line: reference.line, severity: "error", message: "unknown localization key \(reference.key)"))
                        }
                    }
                    do {
                        let doc = try tools.compile(file, registry: tools.fixtureRegistry(for: file), localizationReferences: tools.strings.isEmpty ? nil : checkLocalization) { warning in
                            issues.append(CheckIssue(file: warning.file ?? file.path, line: warning.line, column: warning.column, severity: warning.strict ? "error" : "warning", message: warning.message))
                        }
                        previousScreen = (file.standardizedFileURL, doc)
                        nodes += doc.nodes.count
                    } catch let error as CompileError where error.isViewlessModule {}
                }
                checked += 1
            } catch let error as CompileError {
                issues.append(CheckIssue(file: error.file ?? file.path, line: error.line, column: error.column, severity: "error", message: error.message))
            } catch {
                issues.append(CheckIssue(file: file.path, severity: "error", message: String(describing: error)))
            }
        }
        var sources: [String: String] = [:]
        func excerpt(_ issue: CheckIssue) -> String? {
            guard let line = issue.line, let column = issue.column, column > 0 else { return nil }
            if sources[issue.file] == nil { sources[issue.file] = (try? String(contentsOfFile: issue.file, encoding: .utf8)) ?? "" }
            return sources[issue.file].flatMap { CompileError.excerpt($0, line: line, column: column) }
        }
        let ranked = issues.filter { $0.severity == "error" } + issues.filter { $0.severity != "error" }
        let lines = ranked.prefix(12).map { issue in
            excerpt(issue).map { issue.formattedLine + "\n" + $0.split(separator: "\n").map { "    " + $0 }.joined(separator: "\n") } ?? issue.formattedLine
        }
        let errors = issues.filter { $0.severity == "error" }.count
        let sidecars = files.filter { file in [".test.loom", ".mock.loom", ".mock.json"].contains { file.lastPathComponent.hasSuffix($0) } }.count
        let counts = sidecars > 0 ? " (\(files.count - sidecars) screens, \(sidecars) sidecars)" : ""
        let summary = "Checked \(checked)/\(files.count) files\(counts), \(errors) errors, \(issues.count - errors - skipped) warnings" + (skipped > 0 ? ", \(skipped) skipped" : "")
        return Result(ok: errors == 0, message: ([summary] + lines).joined(separator: "\n"),
                      payload: ["files": files.count, "checked": checked, "nodes": nodes, "issues": issues.map(\.dictionary)])
    }

    private func checkTestCommands(_ tests: [LoomFixtureBlock], file: URL) -> [CheckIssue] {
        var issues: [CheckIssue] = []
        for test in tests {
            for (index, step) in test.steps.enumerated() {
                let message: String
                if LoomScenario.testSetupCommands.contains(step.name) {
                    guard index != 0 else { continue }
                    message = "\(step.name) must be the first step of a test"
                } else {
                    guard !LoomScenario.actionCommands.contains(step.name) else { continue }
                    message = LoomScenario.unknownTestCommand(step.name)
                }
                issues.append(CheckIssue(file: file.path, line: step.line, severity: "error", message: message))
            }
        }
        return issues
    }

    private func runShotAll(_ file: URL, folder: URL, rightToLeft: Bool, tools: LoomDeveloperTools) throws -> Result {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stem = file.deletingPathExtension().lastPathComponent
        let caseSensitive = (try? folder.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?.volumeSupportsCaseSensitiveNames != false
        let locale = Locale(identifier: "en_US_POSIX")
        let scenarios = try LoomScenarioFile.load(beside: file)
        var outputs: [(name: String, scenario: LoomScenario, dark: Bool, url: URL)] = []
        var owners: [String: String] = [:]
        for name in scenarios.names {
            var scenario = try scenarios.resolve(name)
            if rightToLeft { scenario.direction = "rtl" }
            for dark in scenario.theme == nil ? [false, true] : [false] {
                let output = folder.appendingPathComponent("\(stem)-\(name)\(dark ? "-dark" : "")\(rightToLeft ? "-rtl" : "").png")
                let path = output.standardizedFileURL.path
                let key = caseSensitive ? path : path.folding(options: [.caseInsensitive], locale: locale)
                let owner = "scenario \(String(reflecting: name)) (\(dark ? "dark" : scenario.theme ?? "light"))"
                if let previous = owners.updateValue(owner, forKey: key) {
                    throw LoomToolError("shot --all would write \(output.lastPathComponent) for both \(previous) and \(owner). Rename one of the scenarios.")
                }
                outputs.append((name, scenario, dark, output))
            }
        }
        let document = try tools.compile(file)
        let written = try outputs.map { output in
            _ = try tools.shotSummary(document, scenario: output.scenario, name: output.name, dark: output.dark, to: output.url)
            return output.url.path
        }
        return Result(ok: true,
                      message: "Rendered \(written.count) shots into \(folder.path):\n" + written.map { "  " + ($0 as NSString).lastPathComponent }.joined(separator: "\n"),
                      payload: ["png": written])
    }

    private func runFind(_ query: String, at root: URL, tools: LoomDeveloperTools) throws -> Result {
        let matches = try find(query, at: root, strings: tools.strings, hostSources: tools.profile.tooling.hostSourceDirectories)
        let lines = matches.map(\.formattedText)
        return Result(ok: !matches.isEmpty,
                      message: lines.isEmpty ? "No localization matches" : lines.joined(separator: "\n"),
                      payload: ["matches": matches.map(\.dictionary)])
    }

    private func find(_ query: String, at root: URL, strings: [String: String], hostSources: [String]) throws -> [FindMatch] {
        let host = LoomDirectoryHost(bundled: { [:] }, overrides: root, renderDirectory: root, prelude: nil,
                                     context: { LoomUIContext(theme: .light, localize: { $0 }) }, strings: { strings })
        let found = host.strings(matching: query, limit: 15)
        if found.isEmpty { return [] }
        let keys = Set(found.map(\.key))
        var matchedScreens: [(keys: Set<String>, screen: FindScreenMatch)] = []
        var screenIndicesByPackage: [URL: [Int]] = [:]
        let screens = LoomDirectoryHost.repositoryScreens(root: root)
        func relative(_ url: URL) -> String { url.path.replacingOccurrences(of: root.path + "/", with: "") }
        for (id, file) in screens.sorted(by: { $0.key < $1.key }) {
            guard let source = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let matching = keys.filter { source.contains("\"\($0)\"") }
            if matching.isEmpty { continue }
            let index = try LoomSourceIndex.scan(source)
            let pkg = file.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            screenIndicesByPackage[pkg, default: []].append(matchedScreens.count)
            matchedScreens.append((keys: matching, screen: FindScreenMatch(id: id, file: relative(file), imports: index.imports)))
        }
        func scan<Indices: Collection>(_ files: [URL], for indices: Indices) where Indices.Element == Int {
            let hasImports = indices.contains { !matchedScreens[$0].screen.imports.isEmpty }
            let requested = indices.count >= 4 ? FindReferences(indices.lazy.map { matchedScreens[$0].screen }) : nil
            for file in files {
                guard let source = try? String(contentsOf: file, encoding: .utf8) else { continue }
                let canImplement = hasImports && (file.lastPathComponent.hasSuffix("LoomLibrary.swift") || source.contains(".implement"))
                let matches = requested?.matches(in: source, canImplementLibrary: canImplement)
                for i in indices {
                    matchedScreens[i].screen.recordReferences(in: source, matches: matches, canImplementLibrary: canImplement, relativePath: relative(file))
                }
            }
        }
        for (package, indices) in screenIndicesByPackage {
            scan(walk(package) { $0.pathExtension == "swift" }, for: indices)
        }
        if !matchedScreens.isEmpty {
            let appFiles = hostSources.flatMap { path in walk(root.appendingPathComponent(path)) { $0.pathExtension == "swift" } }
            scan(appFiles, for: matchedScreens.indices)
        }
        var matches: [String: [FindScreenMatch]] = [:]
        for (keys, screen) in matchedScreens {
            for key in keys { matches[key, default: []].append(screen) }
        }
        return found.map { FindMatch(key: $0.key, text: $0.value, screens: matches[$0.key] ?? []) }
    }
}
