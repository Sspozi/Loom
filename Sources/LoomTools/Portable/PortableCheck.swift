import Foundation
import LoomCompiler
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI

public struct LoomCheckIssue: Equatable {
    public let file: String
    public let line: Int?
    public let column: Int?
    public let severity: String
    public let message: String

    public init(file: String, line: Int? = nil, column: Int? = nil, severity: String, message: String) {
        self.file = file
        self.line = line
        self.column = column
        self.severity = severity
        self.message = message
    }

    public var formattedLine: String {
        let location = line.map { ":\($0)" + (column.map { $0 > 0 ? ":\($0)" : "" } ?? "") } ?? ""
        return "\(file)\(location) \(message)"
    }

    public var dictionary: [String: Any] {
        var dict: [String: Any] = ["file": file, "severity": severity, "message": message]
        if let line { dict["line"] = line }
        if let column { dict["column"] = column }
        return dict
    }
}

public struct LoomCheckReport {
    public let files: Int
    public let checked: Int
    public let nodes: Int
    public let errors: Int
    public let warnings: Int
    public let skipped: Int
    public let issues: [LoomCheckIssue]
    public let message: String

    public var ok: Bool { errors == 0 }

    public var payload: [String: Any] {
        ["files": files, "checked": checked, "nodes": nodes, "issues": issues.map(\.dictionary)]
    }

    public var json: Data {
        (try? JSONSerialization.data(withJSONObject: payload.merging(["ok": ok]) { _, ok in ok }, options: [.sortedKeys])) ?? Data()
    }
}

public enum LoomPortableCheck {
    public static func repositoryScreens(root: URL) -> [String: URL] {
        var out: [String: URL] = [:]
        let packages = root.appendingPathComponent("packages")
        for package in (try? FileManager.default.contentsOfDirectory(at: packages, includingPropertiesForKeys: nil)) ?? [] {
            let sources = package.appendingPathComponent("Sources")
            for target in (try? FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)) ?? [] {
                let dir = target.appendingPathComponent("Loom")
                for file in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
                    where file.pathExtension == "loom" && !file.lastPathComponent.hasSuffix(".test.loom") && !file.lastPathComponent.hasSuffix(".mock.loom") {
                    if !FileManager.default.fileExists(atPath: file.deletingPathExtension().appendingPathExtension("loomb").path),
                       let source = try? String(contentsOf: file, encoding: .utf8), LoomCompiler.isModuleSource(source) { continue }
                    out[file.deletingPathExtension().lastPathComponent] = file
                }
            }
        }
        return out
    }

    public static func walk(_ folder: URL, matching: (URL) -> Bool) -> [URL] {
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [], options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var urls: [URL] = []
        while let url = walker?.nextObject() as? URL {
            if ["submodules", "third-party", "node_modules"].contains(url.lastPathComponent) { walker?.skipDescendants() }
            if matching(url) { urls.append(url) }
        }
        return urls.sorted { $0.path < $1.path }
    }

    public static func resolveScreen(_ value: String, root: URL?, currentDirectory: URL) throws -> URL {
        let path = URL(fileURLWithPath: value, relativeTo: currentDirectory).standardizedFileURL
        if FileManager.default.fileExists(atPath: path.path) { return path }
        if let root, let file = repositoryScreens(root: root)[value] { return file }
        throw LoomToolError("screen or path not found: \(value)")
    }

    public static func checkFiles(_ path: URL?, root: URL?, currentDirectory: URL) throws -> [URL] {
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
            let screens = repositoryScreens(root: root)
            guard !screens.isEmpty else { throw LoomToolError("no Loom screens in \(root.path)") }
            return screens.values.flatMap(withSidecars).sorted { $0.path < $1.path }
        }
        let folder = path ?? currentDirectory
        let files = walk(folder) { $0.pathExtension == "loom" || $0.lastPathComponent.hasSuffix(".mock.json") }
        guard !files.isEmpty else { throw LoomToolError("no Loom sources in \(folder.path)") }
        return files
    }

    public static func fixtureRegistry(for screen: URL, base: LoomLibraries) throws -> LoomLibraries {
        let manifest = screen.deletingPathExtension().appendingPathExtension("libraries.json")
        guard FileManager.default.fileExists(atPath: manifest.path) else { return base }
        let library = try LoomLibraryManifest.load(manifest)
        guard base.libraries[library.name] == nil else { return base }
        let local = LoomLibraries().merged(with: base)
        local.declare(library)
        return local
    }

    public static func loadStrings(_ url: URL) -> [String: String] {
        #if canImport(Darwin)
        return (NSDictionary(contentsOf: url) as? [String: String]) ?? [:]
        #else
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return [:] }
        if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: String] {
            return plist
        }
        let text: String?
        if data.count >= 2, data[data.startIndex] == 0xFF, data[data.startIndex + 1] == 0xFE {
            text = String(data: data.dropFirst(2), encoding: .utf16LittleEndian)
        } else if data.count >= 2, data[data.startIndex] == 0xFE, data[data.startIndex + 1] == 0xFF {
            text = String(data: data.dropFirst(2), encoding: .utf16BigEndian)
        } else {
            text = String(data: data, encoding: .utf8)
        }
        return text.map(parseStrings) ?? [:]
        #endif
    }

    public static func parseStrings(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        let chars = Array(text.unicodeScalars)
        var index = 0
        func skipTrivia() {
            while index < chars.count {
                let c = chars[index]
                if c == " " || c == "\t" || c == "\n" || c == "\r" || c == "\u{FEFF}" {
                    index += 1
                } else if c == "/", index + 1 < chars.count, chars[index + 1] == "/" {
                    index += 2
                    while index < chars.count && chars[index] != "\n" { index += 1 }
                } else if c == "/", index + 1 < chars.count, chars[index + 1] == "*" {
                    index += 2
                    while index + 1 < chars.count && !(chars[index] == "*" && chars[index + 1] == "/") { index += 1 }
                    index = min(chars.count, index + 2)
                } else {
                    break
                }
            }
        }
        func readQuoted() -> String? {
            guard index < chars.count, chars[index] == "\"" else { return nil }
            index += 1
            var out = ""
            while index < chars.count {
                let c = chars[index]
                index += 1
                if c == "\"" { return out }
                if c == "\\", index < chars.count {
                    let esc = chars[index]
                    index += 1
                    switch esc {
                    case "n": out.append("\n")
                    case "r": out.append("\r")
                    case "t": out.append("\t")
                    case "\"": out.append("\"")
                    case "\\": out.append("\\")
                    case "U", "u":
                        var hex = ""
                        while hex.count < 4, index < chars.count,
                              ("0"..."9").contains(chars[index]) || ("a"..."f").contains(chars[index]) || ("A"..."F").contains(chars[index]) {
                            hex.append(Character(chars[index]))
                            index += 1
                        }
                        if let value = UInt32(hex, radix: 16), let scalar = UnicodeScalar(value) {
                            out.append(Character(scalar))
                        }
                    default:
                        out.append(Character(esc))
                    }
                } else {
                    out.append(Character(c))
                }
            }
            return nil
        }
        func readToken() -> String? {
            skipTrivia()
            guard index < chars.count else { return nil }
            if chars[index] == "\"" { return readQuoted() }
            let start = index
            while index < chars.count {
                let c = chars[index]
                if c == "=" || c == ";" || c == " " || c == "\t" || c == "\n" || c == "\r" || c == "/" { break }
                index += 1
            }
            guard index > start else { return nil }
            return String(String.UnicodeScalarView(chars[start..<index]))
        }
        while true {
            guard let key = readToken() else { break }
            skipTrivia()
            guard index < chars.count, chars[index] == "=" else { break }
            index += 1
            guard let value = readToken() else { break }
            skipTrivia()
            if index < chars.count, chars[index] == ";" { index += 1 }
            result[key] = value
        }
        return result
    }

    public static func check(
        path: URL?,
        root: URL?,
        currentDirectory: URL,
        profile: LoomHostProfile = .current,
        libraries: [LoomLibrary] = [],
        registry providedRegistry: LoomLibraries? = nil,
        trust: LoomTrust = .app,
        strings providedStrings: [String: String]? = nil,
        theme: LoomThemeVocabulary? = nil
    ) throws -> LoomCheckReport {
        let files = try checkFiles(path, root: root, currentDirectory: currentDirectory)
        let baseRegistry: LoomLibraries
        if let providedRegistry {
            baseRegistry = providedRegistry
        } else {
            let built = profile.libraries()
            for library in libraries where built.libraries[library.name] == nil {
                built.declare(library)
            }
            baseRegistry = built
        }
        let strings = providedStrings ?? (root.flatMap { root in
            profile.tooling.stringsPath.map { loadStrings(root.appendingPathComponent($0)) }
        } ?? [:])
        var preparedPrelude: Result<LoomCompiler.PreparedPrelude, Error>?
        func prelude() throws -> LoomCompiler.PreparedPrelude {
            if let preparedPrelude { return try preparedPrelude.get() }
            let built = Result { try LoomCompiler.PreparedPrelude(profile.prelude ?? "") }
            preparedPrelude = built
            return try built.get()
        }
        func compileScreen(
            _ file: URL,
            registry: LoomLibraries,
            localizationReferences: (([(key: String, line: Int)]) -> Void)? = nil,
            warnings: ((CompileError) -> Void)? = nil
        ) throws -> Document {
            let text = try String(contentsOf: file, encoding: .utf8)
            let folder = file.deletingLastPathComponent()
            let resolvedFolder = folder.standardizedFileURL.resolvingSymlinksInPath()
            return try LoomCompiler.compile(
                text,
                prelude: prelude(),
                libraries: registry,
                trust: trust,
                resources: LoomSVG.fileResolver(base: folder),
                modules: LoomModules.fileResolver(root: LoomScreenBuild.moduleRoot(from: resolvedFolder)),
                sourceID: resolvedFolder.appendingPathComponent(file.lastPathComponent).path,
                theme: theme,
                warnings: warnings,
                localizationReferences: localizationReferences
            )
        }

        var issues: [LoomCheckIssue] = []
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
                    let registry = try fixtureRegistry(for: screen, base: baseRegistry)
                    let doc: Document
                    do {
                        if let previousScreen, previousScreen.url == screen.standardizedFileURL {
                            doc = previousScreen.document
                        } else {
                            doc = try compileScreen(screen, registry: registry)
                        }
                    } catch let error as CompileError {
                        if files.contains(where: { $0.standardizedFileURL.path == screen.standardizedFileURL.path }) {
                            skipped += 1
                            issues.append(LoomCheckIssue(file: file.path, severity: "skipped", message: "skipped: \(screen.lastPathComponent) does not compile"))
                        } else {
                            issues.append(LoomCheckIssue(file: error.file ?? screen.path, line: error.line, column: error.column, severity: "error", message: error.message))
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
                        for reference in references where strings[reference.key] == nil {
                            issues.append(LoomCheckIssue(file: file.path, line: reference.line, severity: "error", message: "unknown localization key \(reference.key)"))
                        }
                    }
                    do {
                        let registry = try fixtureRegistry(for: file, base: baseRegistry)
                        let doc = try compileScreen(file, registry: registry, localizationReferences: strings.isEmpty ? nil : checkLocalization) { warning in
                            issues.append(LoomCheckIssue(file: warning.file ?? file.path, line: warning.line, column: warning.column, severity: warning.strict ? "error" : "warning", message: warning.message))
                        }
                        previousScreen = (file.standardizedFileURL, doc)
                        nodes += doc.nodes.count
                    } catch let error as CompileError where error.isViewlessModule {}
                }
                checked += 1
            } catch let error as CompileError {
                issues.append(LoomCheckIssue(file: error.file ?? file.path, line: error.line, column: error.column, severity: "error", message: error.message))
            } catch {
                issues.append(LoomCheckIssue(file: file.path, severity: "error", message: String(describing: error)))
            }
        }
        var sources: [String: String] = [:]
        func excerpt(_ issue: LoomCheckIssue) -> String? {
            guard let line = issue.line, let column = issue.column, column > 0 else { return nil }
            if sources[issue.file] == nil { sources[issue.file] = (try? String(contentsOfFile: issue.file, encoding: .utf8)) ?? "" }
            return sources[issue.file].flatMap { CompileError.excerpt($0, line: line, column: column) }
        }
        let ranked = issues.filter { $0.severity == "error" } + issues.filter { $0.severity != "error" }
        let lines = ranked.prefix(12).map { issue in
            excerpt(issue).map { issue.formattedLine + "\n" + $0.split(separator: "\n").map { "    " + $0 }.joined(separator: "\n") } ?? issue.formattedLine
        }
        let errors = issues.filter { $0.severity == "error" }.count
        let warnings = issues.count - errors - skipped
        let sidecars = files.filter { file in [".test.loom", ".mock.loom", ".mock.json"].contains { file.lastPathComponent.hasSuffix($0) } }.count
        let counts = sidecars > 0 ? " (\(files.count - sidecars) screens, \(sidecars) sidecars)" : ""
        let summary = "Checked \(checked)/\(files.count) files\(counts), \(errors) errors, \(warnings) warnings" + (skipped > 0 ? ", \(skipped) skipped" : "")
        return LoomCheckReport(
            files: files.count,
            checked: checked,
            nodes: nodes,
            errors: errors,
            warnings: warnings,
            skipped: skipped,
            issues: issues,
            message: ([summary] + lines).joined(separator: "\n")
        )
    }

    static func checkTestCommands(_ tests: [LoomFixtureBlock], file: URL) -> [LoomCheckIssue] {
        var issues: [LoomCheckIssue] = []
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
                issues.append(LoomCheckIssue(file: file.path, line: step.line, severity: "error", message: message))
            }
        }
        return issues
    }
}
