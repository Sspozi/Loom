#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(ucrt)
import ucrt
#endif
import Foundation
import LoomCompiler
import LoomCore
import LoomUI

public struct LoomPortableCommandLine {
    public struct Result: Equatable {
        public let exitCode: Int32
        public let stdout: String
        public let stderr: String

        public init(exitCode: Int32, stdout: String = "", stderr: String = "") {
            self.exitCode = exitCode
            self.stdout = stdout
            self.stderr = stderr
        }
    }

    public struct ProfileSelection {
        public let profile: LoomHostProfile
        public let usesPrelude: Bool

        public init(profile: LoomHostProfile, usesPrelude: Bool) {
            self.profile = profile
            self.usesPrelude = usesPrelude
        }
    }

    public static let noPreludeText = "No host profile is loaded, so there are no prelude components. The built-in views are listed in `loomc docs reference`. A host's prelude comes with its profile: pass `--profile <dir>`, a folder written by `loomc export-profile`, or use the host's own loomc.\n"

    public static func usage(command: String = "loomc", preludeFlags: [String] = ["--host-prelude"]) -> String {
        let flags = preludeFlags.map { "[\($0)]" }.joined(separator: " ")
        return """
        usage:
          \(command) input.loom [-o output.loomb] \(flags) [--profile <dir>] [--prelude <file.loom>] [--library <manifest.json>]... [--dump] [--skip-modules]
          \(command) check [screen|file|dir] [--repo <dir>] [--profile <dir>] [--prelude <file.loom>] [--library <manifest.json>]... [--trust untrusted|user|app] [--json]
          \(command) new <screen|component|plugin> [path]
          \(command) export-profile <dir> \(flags) [--profile <dir>] [--prelude <file.loom>] [--library <manifest.json>]...
          \(command) docs [topic|Name|search text|grep text|id] [--repo <dir>] [--profile <dir>] [--prelude <file.loom>] [--library <manifest.json>]...

        """
    }

    public static func option(_ name: String, in args: [String]) -> String? {
        args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    }

    public static func options(_ name: String, in args: [String]) -> [String] {
        args.indices.compactMap { args[$0] == name && $0 + 1 < args.count ? args[$0 + 1] : nil }
    }

    public static func docsWords(in args: [String]) -> [String] {
        let valueOptions = ["--repo", "--overrides", "--out", "--profile", "--prelude", "--library"]
        return args.indices.dropFirst(2).filter { !args[$0].hasPrefix("--") && !valueOptions.contains(args[$0 - 1]) }.map { args[$0] }
    }

    private static func resolvePath(_ raw: String, relativeTo directory: URL) -> URL {
        URL(fileURLWithPath: raw, relativeTo: directory)
    }

    public static func applyProfileOptions(args: [String], base: LoomHostProfile, preludeFlags: [String] = ["--host-prelude"], currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)) throws -> ProfileSelection {
        var profile = base
        let preludeFile = option("--prelude", in: args)
        let manifests = options("--library", in: args)
        if let directory = option("--profile", in: args) {
            do {
                profile = try LoomHostProfileFile.load(resolvePath(directory, relativeTo: currentDirectory)).with(tooling: profile.tooling)
            } catch {
                throw LoomToolError("\(directory): \(error)")
            }
            if preludeFile == nil && manifests.isEmpty {
                return ProfileSelection(profile: profile, usesPrelude: true)
            }
        }
        guard preludeFile != nil || !manifests.isEmpty else {
            return ProfileSelection(profile: profile, usesPrelude: preludeFlags.contains(where: args.contains))
        }
        let prelude: String?
        if let preludeFile {
            guard let text = try? String(contentsOf: resolvePath(preludeFile, relativeTo: currentDirectory), encoding: .utf8) else {
                throw LoomToolError("\(preludeFile): cannot read the prelude")
            }
            prelude = text
        } else {
            prelude = profile.prelude
        }
        var declared: [LoomLibrary] = []
        for manifest in manifests {
            do {
                declared.append(try LoomLibraryManifest.load(resolvePath(manifest, relativeTo: currentDirectory)))
            } catch {
                throw LoomToolError("\(manifest): \(error)")
            }
        }
        let baseProfile = profile
        let merged = LoomHostProfile(
            name: baseProfile.name,
            prelude: { prelude },
            preludeDocs: { baseProfile.preludeDocs },
            docs: baseProfile.docs,
            libraries: {
                let libraries = baseProfile.libraries()
                for library in declared where libraries.libraries[library.name] == nil { libraries.declare(library) }
                return libraries
            },
            tooling: baseProfile.tooling,
            iconTable: baseProfile.iconTable
        )
        return ProfileSelection(profile: merged, usesPrelude: true)
    }

    public static func exportProfile(to directory: String, profile: LoomHostProfile, currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)) -> Result {
        do {
            try LoomHostProfileFile.write(profile, to: resolvePath(directory, relativeTo: currentDirectory))
            return Result(exitCode: 0, stdout: "\(directory): \(profile.name) profile\n")
        } catch {
            return Result(exitCode: 1, stderr: "\(directory): \(error)\n")
        }
    }

    public static func lookupDocs(topic: String?, profile: LoomHostProfile, repositoryRoot: URL?, components: String? = nil, vocabulary: LoomDocs.HostVocabulary = LoomDocs.HostVocabulary(), libraries: LoomLibraries? = nil) -> Result {
        let previousProfile = LoomHostProfile.current
        let previousRoot = LoomDocs.repositoryRoot
        LoomHostProfile.current = profile
        LoomDocs.repositoryRoot = repositoryRoot
        defer {
            LoomHostProfile.current = previousProfile
            LoomDocs.repositoryRoot = previousRoot
        }
        guard let topic, !topic.isEmpty else {
            return Result(exitCode: 0, stdout: "topics: \(LoomDocs.topics.joined(separator: ", "))\n")
        }
        let activeLibraries = libraries ?? profile.libraries()
        let topicText: (String) -> String? = { name in
            LoomDocs.text(name, prelude: profile.prelude, components: name == "reference" ? components : nil, host: vocabulary, libraries: activeLibraries)
        }
        let whole = topicText(topic) ?? (topic == "prelude" ? noPreludeText : nil)
        let resolved = whole.map { LoomDocs.bounded(topic, $0) } ?? LoomDocs.lookup(topic, generatedTopic: topicText)
        guard let text = resolved else {
            return Result(exitCode: 1, stderr: "nothing named \(topic) in the docs; \"search \(topic)\" finds lines that mention it. Topics: \(LoomDocs.topics.joined(separator: ", ")); also a view, modifier or function name, \"<topic> <heading>\" or \"search <words>\"\n")
        }
        let formatted = text.hasSuffix("\n") ? text : text + "\n"
        return Result(exitCode: 0, stdout: formatted)
    }

    public static func compileDocument(args: [String], profile: LoomHostProfile, usesPrelude: Bool, theme: LoomThemeVocabulary? = nil, currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)) -> Result {
        let outputFlags = args.dropFirst(2).indices.filter { args[$0] == "-o" }
        let output: URL?
        if let index = outputFlags.first {
            guard outputFlags.count == 1, index + 1 < args.count, !args[index + 1].isEmpty,
                  !args[index + 1].hasPrefix("-") else {
                return Result(exitCode: 2, stderr: "-o requires exactly one output path\n")
            }
            output = resolvePath(args[index + 1], relativeTo: currentDirectory)
        } else {
            output = nil
        }

        let inputArgument = args[1]
        let input = resolvePath(inputArgument, relativeTo: currentDirectory).standardizedFileURL.resolvingSymlinksInPath()
        var warningsOutput = ""
        do {
            let source = try String(contentsOf: input, encoding: .utf8)
            let base = input.deletingLastPathComponent()
            let modules = LoomModules.fileResolver(root: LoomScreenBuild.moduleRoot(from: base))
            var doc: Document
            do {
                doc = try LoomCompiler.compile(
                    source,
                    prelude: usesPrelude ? profile.prelude : nil,
                    libraries: usesPrelude ? profile.libraries() : nil,
                    trust: .app,
                    resources: LoomSVG.fileResolver(base: base),
                    modules: modules,
                    sourceID: input.path,
                    theme: theme,
                    warnings: { warningsOutput += "\($0.file ?? inputArgument):\($0) (warning)\n" }
                )
            } catch let error as CompileError where error.isViewlessModule && args.contains("--skip-modules") {
                return Result(exitCode: 0, stdout: "\(inputArgument): module\n", stderr: warningsOutput)
            }
            try LoomShaderBuild.embedLibrary(&doc, file: inputArgument)
            let data = doc.encoded()
            do {
                _ = try Document(data: data, limits: .bundled)
            } catch {
                return Result(exitCode: 1, stderr: warningsOutput + "\(inputArgument): does not decode with the bundled limits (maxDepth \(DecodeLimits.bundled.maxDepth)): \(error)\n")
            }
            if let output {
                try data.write(to: output)
            }
            var stdout = ""
            if args.contains("--dump") {
                stdout += "title: \(doc.title)\n"
                for (i, s) in doc.state.enumerated() { stdout += "state[\(i)] \(s.name) = \(s.initial.text)\n" }
                for (i, e) in doc.exprs.enumerated() { stdout += "expr[\(i)] deps=\(e.deps.slots) \(e.code)\n" }
                for (i, a) in doc.actions.enumerated() { stdout += "action[\(i)] \(a.ops)\n" }
                for (i, n) in doc.nodes.enumerated() { stdout += "node[\(i)] \(n.kind) children=\(n.children) props=\(n.props.map { "\($0.key)=\($0.value)" })\n" }
            }
            stdout += "\(inputArgument): \(doc.nodes.count) nodes, \(doc.exprs.count) exprs, \(doc.actions.count) actions, \(data.count) bytes\n"
            return Result(exitCode: 0, stdout: stdout, stderr: warningsOutput)
        } catch let error as CompileError {
            let excerpt = error.file == nil ? (try? String(contentsOf: input, encoding: .utf8)).flatMap { error.excerpt(in: $0) } : nil
            return Result(exitCode: 1, stderr: warningsOutput + "\(error.file ?? inputArgument):\(error)\n\(excerpt.map { $0 + "\n" } ?? "")")
        } catch {
            return Result(exitCode: 1, stderr: warningsOutput + "\(inputArgument):\(error)\n")
        }
    }

    public static func run(_ arguments: [String], host: LoomHostProfile = .current, command: String = "loomc", preludeFlags: [String] = ["--host-prelude"], currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)) -> Result {
        guard arguments.count >= 2 else {
            return Result(exitCode: 2, stderr: usage(command: command, preludeFlags: preludeFlags))
        }
        switch arguments[1] {
        case "help", "--help", "-h":
            return Result(exitCode: 0, stdout: usage(command: command, preludeFlags: preludeFlags))
        case "check":
            return runCheck(Array(arguments.dropFirst(2)), host: host, command: command, currentDirectory: currentDirectory)
        case "new":
            guard (3...4).contains(arguments.count) else {
                return Result(exitCode: 2, stderr: "Usage: \(command) new <screen|component|plugin> [path]\n")
            }
            do {
                let paths = try LoomScaffold.create(kind: arguments[2], path: arguments.count == 4 ? arguments[3] : nil, in: currentDirectory)
                return Result(exitCode: 0, stdout: "Created \(paths.map(\.path).joined(separator: ", "))\n")
            } catch {
                return Result(exitCode: 1, stderr: "\(error)\n")
            }
        case "export-profile":
            guard arguments.count >= 3, !arguments[2].hasPrefix("-") else {
                return Result(exitCode: 2, stderr: usage(command: command, preludeFlags: preludeFlags))
            }
            do {
                let selection = try applyProfileOptions(args: arguments, base: host, preludeFlags: preludeFlags, currentDirectory: currentDirectory)
                return exportProfile(to: arguments[2], profile: selection.profile, currentDirectory: currentDirectory)
            } catch {
                return Result(exitCode: 1, stderr: "\(error)\n")
            }
        case "docs":
            do {
                let selection = try applyProfileOptions(args: arguments, base: host, preludeFlags: preludeFlags, currentDirectory: currentDirectory)
                let root = option("--repo", in: arguments).map { resolvePath($0, relativeTo: currentDirectory) }
                    ?? selection.profile.tooling.repositoryRoot(from: currentDirectory, levels: 8)
                let words = docsWords(in: arguments)
                let topic = words.isEmpty ? nil : words.joined(separator: " ")
                return lookupDocs(topic: topic, profile: selection.profile, repositoryRoot: root)
            } catch {
                return Result(exitCode: 1, stderr: "\(error)\n")
            }
        default:
            do {
                let selection = try applyProfileOptions(args: arguments, base: host, preludeFlags: preludeFlags, currentDirectory: currentDirectory)
                let previous = LoomHostProfile.current
                LoomHostProfile.current = selection.profile
                defer { LoomHostProfile.current = previous }
                return compileDocument(args: arguments, profile: selection.profile, usesPrelude: selection.usesPrelude, currentDirectory: currentDirectory)
            } catch {
                return Result(exitCode: 1, stderr: "\(error)\n")
            }
        }
    }

    private static func runCheck(_ arguments: [String], host: LoomHostProfile, command: String, currentDirectory: URL) -> Result {
        let wantsJSON = arguments.contains("--json")
        func failure(_ error: Error) -> Result {
            let message = String(describing: error)
            if wantsJSON {
                let data = (try? JSONSerialization.data(withJSONObject: ["ok": false, "error": message], options: [.sortedKeys])) ?? Data()
                return Result(exitCode: 1, stdout: String(decoding: data, as: UTF8.self) + "\n")
            }
            return Result(exitCode: 1, stderr: message + "\n")
        }
        do {
            let allowed: Set<String> = ["--repo", "--profile", "--prelude", "--library", "--trust"]
            var positionals: [String] = []
            var values: [String: String] = [:]
            var libraryPaths: [String] = []
            var args = arguments.filter { $0 != "--json" }[...]
            while let arg = args.popFirst() {
                if allowed.contains(arg) {
                    guard (arg == "--library" || values[arg] == nil), let value = args.popFirst(), !value.hasPrefix("--") else {
                        throw LoomToolError("\(arg) requires one value")
                    }
                    if arg == "--library" {
                        libraryPaths.append(value)
                    } else {
                        values[arg] = value
                    }
                } else if arg.hasPrefix("-") {
                    throw LoomToolError("unknown option \(arg) for \(command) check")
                } else {
                    positionals.append(arg)
                }
            }
            guard positionals.count <= 1 else {
                throw LoomToolError("wrong number of arguments for \(command) check. Run \(command) help.")
            }
            let trust = try values["--trust"].map { name in
                guard let parsed = LoomTrust.allCases.first(where: { $0.name == name }) else {
                    throw LoomToolError("--trust takes untrusted, user or app")
                }
                return parsed
            } ?? .app
            var profile = try values["--profile"].map {
                try LoomHostProfileFile.load(resolvePath($0, relativeTo: currentDirectory)).with(tooling: host.tooling)
            } ?? host
            if let preludeFile = values["--prelude"] {
                guard let text = try? String(contentsOf: resolvePath(preludeFile, relativeTo: currentDirectory), encoding: .utf8) else {
                    throw LoomToolError("\(preludeFile): cannot read the prelude")
                }
                let baseProfile = profile
                profile = LoomHostProfile(
                    name: baseProfile.name,
                    prelude: { text },
                    preludeDocs: { baseProfile.preludeDocs },
                    docs: baseProfile.docs,
                    libraries: { baseProfile.libraries() },
                    tooling: baseProfile.tooling,
                    iconTable: baseProfile.iconTable
                )
            }
            let libraries = try libraryPaths.map { try LoomLibraryManifest.load(resolvePath($0, relativeTo: currentDirectory)) }
            let root = values["--repo"].map { resolvePath($0, relativeTo: currentDirectory).standardizedFileURL }
                ?? profile.tooling.repositoryRoot(from: currentDirectory, levels: 8)
            let path = try positionals.first.map { try LoomPortableCheck.resolveScreen($0, root: root, currentDirectory: currentDirectory) }
            let report = try LoomPortableCheck.check(
                path: path,
                root: root,
                currentDirectory: currentDirectory,
                profile: profile,
                libraries: libraries,
                trust: trust
            )
            if wantsJSON {
                return Result(exitCode: report.ok ? 0 : 1, stdout: String(decoding: report.json, as: UTF8.self) + "\n")
            }
            return Result(exitCode: report.ok ? 0 : 1, stdout: report.message + "\n")
        } catch {
            return failure(error)
        }
    }

    public static func main(_ arguments: [String] = CommandLine.arguments, host: LoomHostProfile = .current, command: String = "loomc", preludeFlags: [String] = ["--host-prelude"]) -> Never {
        let result = run(arguments, host: host, command: command, preludeFlags: preludeFlags)
        if !result.stderr.isEmpty {
            FileHandle.standardError.write(Data(result.stderr.utf8))
        }
        if !result.stdout.isEmpty {
            FileHandle.standardOutput.write(Data(result.stdout.utf8))
        }
        exit(result.exitCode)
    }
}
