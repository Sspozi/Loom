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
