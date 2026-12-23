import Foundation
import LoomCompiler
import LoomCore
import LoomUI
import LoomFuzz
import LoomTools

public struct LoomCommandLine {
    public struct Host {
        public var profile: LoomHostProfile
        public var command: String
        public var overridesFolderName: String
        public var stringsPath: String?
        public var preludeFlags: [String]

        public init(profile: LoomHostProfile = .current, command: String = "loomc", overridesFolderName: String = "Loom Screens", stringsPath: String? = nil, preludeFlags: [String] = ["--host-prelude"]) {
            self.profile = profile
            self.command = command
            self.overridesFolderName = overridesFolderName
            self.stringsPath = stringsPath
            self.preludeFlags = preludeFlags
        }
    }

    let args: [String]
    var host: Host

    public static func main(_ arguments: [String] = CommandLine.arguments, host: Host = Host()) -> Never {
        var command = LoomCommandLine(args: arguments, host: host)
        command.run()
    }

    private func option(_ name: String) -> String? {
        LoomPortableCommandLine.option(name, in: args)
    }

    private var docsWords: [String] {
        LoomPortableCommandLine.docsWords(in: args)
    }

    private var usage: String {
        let command = host.command
        let flags = host.preludeFlags.map { "[\($0)]" }.joined(separator: " ")
        return """
        usage:
          \(command) input.loom [-o output.loomb] \(flags) [--profile <dir>] [--prelude <file.loom>] [--library <manifest.json>]... [--dump] [--skip-modules]
          \(command) export-profile <dir>         writes the host profile (prelude, prelude docs, library manifests, profile.json) as data
          \(command) docs [topic|Name|search text|id]  embedded documentation: start, state, lists, overlays, testing, …; one view or modifier; a ranked search in English; one section by id
          \(command) tools                        the agent tools as JSON schemas
          \(command) tool <name> ['<json args>']  runs one agent tool, prints JSON (e.g. \(command) tool loom_render '{"id":"\(host.profile.tooling.exampleScreenID)"}')
          \(command) fuzz [--seconds N] [--seed S] [--targets decoder,compiler,vm,runtime,json,regex,date,modelPayload,audioPayload,gltf] [--out dir]
                                             fuzzes in child processes; saves the input of every crash or hang, exits 1 on any
        options for docs/tool: --repo <checkout root> --overrides <dir> --out <render dir>

        """
    }

    private func repositoryRoot() -> URL? {
        if let r = option("--repo") { return URL(fileURLWithPath: r) }
        return host.profile.tooling.repositoryRoot(from: URL(fileURLWithPath: FileManager.default.currentDirectoryPath), levels: 8)
    }

    private func makeHost() -> LoomDirectoryHost {
        let root = repositoryRoot()
        lazy var bundledScreens = root.map { LoomDirectoryHost.repositoryScreens(root: $0) } ?? [:]
        let overrides = option("--overrides").map { URL(fileURLWithPath: $0) } ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(host.overridesFolderName)
        let out = option("--out").map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory.appendingPathComponent("loom-renders")
        let themeDirs = [overrides.appendingPathComponent("theme")] + (root.flatMap { root in host.profile.tooling.themeDirectory.map { [root.appendingPathComponent($0)] } } ?? [])
        let themeDir = themeDirs.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("themes.json").path) }
        let exported = themeDir.map { LoomTheme.importThemes(from: $0) } ?? []
        var themes: [(name: String, theme: LoomTheme)] = exported.isEmpty ? [("Light", .light), ("Dark", .dark)] : exported
        if let bytes = host.profile.iconTable, let icons = try? LoomIconSet(bytes: Array(bytes)) {
            for index in themes.indices { themes[index].theme.icons = icons }
        }
        let stringsPath = host.stringsPath
        let strings = root.flatMap { root in stringsPath.map { LoomDirectoryHost.loadStrings(root.appendingPathComponent($0)) } } ?? [:]
        let first = themes[0].theme
        var context = LoomUIContext(theme: first, localize: { strings[$0] ?? $0 })
        context.libraries = host.profile.libraries()
        let directoryHost = LoomDirectoryHost(
            bundled: { bundledScreens },
            overrides: overrides,
            renderDirectory: out,
            prelude: host.profile.prelude,
            vocabulary: .init(colors: first.colors.keys.sorted(), fonts: first.fontSizes.keys.sorted(), images: themeDir.map { LoomTheme.exportedImageNames(in: $0) } ?? []),
            context: { context },
            themes: { themes },
            strings: { strings }
        )
        directoryHost.onDemo = { source, title, id in
            LoomEditorWindow.runApplication {
                directoryHost.onDemo = nil
                directoryHost.demo(source: source, title: title, id: id)
            }
        }
        return directoryHost
    }

    private mutating func applyPreludeOptions() -> Bool {
        do {
            let selection = try LoomPortableCommandLine.applyProfileOptions(args: args, base: host.profile, preludeFlags: host.preludeFlags)
            host.profile = selection.profile
            LoomHostProfile.current = host.profile
            return selection.usesPrelude
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
    }

    private mutating func run() -> Never {
        LoomHostProfile.current = host.profile
        LoomCompilation.useInProcessCompiler()
        let developerCLI = ProcessInfo.processInfo.environment["LOOM_DEVELOPER_CLI"] == "1"
        let developerCommand = args.count > 1 && LoomDeveloperCommand.commands.contains(args[1]) &&
            (args[1] != "docs" || args.contains("--json") || docsWords.first == "cli")
        if developerCLI || developerCommand {
            let result = LoomDeveloperCommand(program: developerCLI ? "loom" : host.command).run(Array(args.dropFirst()))
            if args.contains("--json") {
                print(String(decoding: result.json, as: UTF8.self))
            } else if result.ok || ["test", "check"].contains(args.dropFirst().first ?? "") {
                print(result.message)
            } else {
                FileHandle.standardError.write(Data((result.message + "\n").utf8))
            }
            exit(result.ok ? 0 : 1)
        }

        guard args.count >= 2 else {
            FileHandle.standardError.write(usage.data(using: .utf8)!)
            exit(2)
        }

        switch args[1] {
        case "docs":
            _ = applyPreludeOptions()
            LoomDocs.repositoryRoot = repositoryRoot()
            let directoryHost = makeHost()
            let words = docsWords
            let topic = words.isEmpty ? nil : words.joined(separator: " ")
            let result = LoomAgentTools(host: directoryHost).call("loom_docs", topic.map { ["topic": $0] } ?? [:])
            if let text = result["text"] as? String {
                print(text)
            } else if let error = result["error"] as? String {
                FileHandle.standardError.write(Data((error + "\n").utf8))
            } else {
                print("topics: \(LoomDocs.topics.joined(separator: ", "))")
            }
            exit(result["ok"] as? Bool == true ? 0 : 1)
        case "tools":
            let specs: [[String: Any]] = LoomAgentTools.specs.map { spec in
                var properties: [String: Any] = [:]
                for p in spec.parameters { properties[p.name] = ["type": p.type, "description": p.description] }
                return ["name": spec.name, "description": spec.description, "input_schema": ["type": "object", "properties": properties, "required": spec.required]]
            }
            let data = try! JSONSerialization.data(withJSONObject: specs, options: [.prettyPrinted, .sortedKeys])
            print(String(decoding: data, as: UTF8.self))
            exit(0)
        case "tool":
            guard args.count >= 3 else {
                FileHandle.standardError.write(usage.data(using: .utf8)!)
                exit(2)
            }
            let json = args.count > 3 && !args[3].hasPrefix("--") ? args[3] : "{}"
            let output = LoomAgentTools(host: makeHost()).callJSON(args[2], json)
            print(output)
            exit(output.contains("\"ok\" : true") ? 0 : 1)
        case "export-profile":
            guard args.count >= 3 else {
                FileHandle.standardError.write(usage.data(using: .utf8)!)
                exit(2)
            }
            let result = LoomPortableCommandLine.exportProfile(to: args[2], profile: host.profile)
            if !result.stderr.isEmpty { FileHandle.standardError.write(Data(result.stderr.utf8)) }
            if !result.stdout.isEmpty { FileHandle.standardOutput.write(Data(result.stdout.utf8)) }
            exit(result.exitCode)
        case "fuzz":
            guard let targets = option("--targets").map({ LoomFuzz.Target.list($0) }) ?? LoomFuzz.Target.allCases else {
                FileHandle.standardError.write(Data("--targets takes a comma-separated list of \(LoomFuzz.Target.allCases.map { $0.rawValue }.joined(separator: ", "))\n".utf8))
                exit(2)
            }
            let seed = option("--seed").flatMap { UInt64($0) } ?? UInt64(Date().timeIntervalSince1970)
            let out = URL(fileURLWithPath: option("--out") ?? FileManager.default.temporaryDirectory.appendingPathComponent("loom-fuzz").path)
            let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
            let extra = repositoryRoot().map { ["--repo", $0.path] } ?? []
            if targets.contains(.decoder), let root = repositoryRoot() {
                LoomFuzz.extraCorpus = LoomDirectoryHost.repositoryScreens(root: root).values.sorted { $0.path < $1.path }.compactMap { try? String(contentsOf: $0, encoding: .utf8) }
            }
            print("fuzzing \(targets.map { $0.rawValue }.joined(separator: ", ")) with seed \(seed); failures go to \(out.path)")
            let failures = LoomFuzzDriver.run(executable: executable, extraArguments: extra, targets: targets, seconds: option("--seconds").flatMap { Double($0) } ?? 60, seed: seed, out: out, log: { print($0); fflush(stdout) })
            exit(failures.isEmpty ? 0 : 1)
        case "fuzz-run":
            guard args.count >= 6, let target = LoomFuzz.Target(rawValue: args[2]), let seed = UInt64(args[3]), let start = Int(args[4]), let count = Int(args[5]) else { exit(2) }
            if target == .compiler || target == .runtime, let root = repositoryRoot(), let corpus = host.profile.tooling.fuzzCorpusDirectory {
                let fixtures = root.appendingPathComponent(corpus)
                LoomFuzz.regressionSources = ((try? FileManager.default.contentsOfDirectory(at: fixtures, includingPropertiesForKeys: nil)) ?? [])
                    .filter { $0.pathExtension == "loom" }.sorted { $0.path < $1.path }
                    .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
            }
            if target == .decoder, let root = repositoryRoot() {
                LoomFuzz.extraCorpus = LoomDirectoryHost.repositoryScreens(root: root).values.sorted { $0.path < $1.path }.compactMap { try? String(contentsOf: $0, encoding: .utf8) }
            }
            LoomFuzzDriver.child(target: target, seed: seed, start: start, count: count)
            exit(0)
        default:
            break
        }

        let usesPrelude = applyPreludeOptions()
        let theme = repositoryRoot() == nil && host.profile.name == LoomHostProfile.engine.name ? LoomDeveloperTools.standaloneTheme : nil
        let result = LoomPortableCommandLine.compileDocument(args: args, profile: host.profile, usesPrelude: usesPrelude, theme: theme)
        if !result.stderr.isEmpty { FileHandle.standardError.write(Data(result.stderr.utf8)) }
        if !result.stdout.isEmpty { FileHandle.standardOutput.write(Data(result.stdout.utf8)) }
        exit(result.exitCode)
    }
}
