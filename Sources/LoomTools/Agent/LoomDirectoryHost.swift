import Foundation
import LoomAssetClient
import LoomAssetWire
import LoomCompiler
@_spi(LoomTools) import LoomUI
import LoomCore

public final class LoomDirectoryHost: LoomAgentHost {
    public let resolver: LoomScreenResolver
    public let renderDirectory: URL
    public var vocabulary: LoomDocs.HostVocabulary
    public var onDemo: ((String, String, String?) -> Void)?
    public var drafts: (read: (String) -> String?, write: (String, String) -> Bool)?
    private let overrides: URL
    private let bundled: () -> [String: URL]
    private let makeContext: () -> LoomUIContext
    private let makeThemes: () -> [(name: String, theme: LoomTheme)]
    private let table: () -> [String: String]

    public init(bundled: @escaping () -> [String: URL], overrides: URL, renderDirectory: URL, prelude: String?, vocabulary: LoomDocs.HostVocabulary = LoomDocs.HostVocabulary(), context: @escaping () -> LoomUIContext, themes: @escaping () -> [(name: String, theme: LoomTheme)] = { [] }, strings: @escaping () -> [String: String] = { [:] }, signer: LoomOverrideSigner? = nil, requireSignatures: Bool = false, grantsAppAccess: Bool = false, userPrelude: LoomUserPrelude? = nil) {
        self.overrides = overrides
        self.bundled = bundled
        var resolver = LoomScreenResolver(directory: overrides, prelude: prelude, signer: signer, requireSignatures: requireSignatures)
        resolver.libraries = context().libraries
        resolver.grantsAppAccess = grantsAppAccess
        resolver.userPrelude = userPrelude
        resolver.baselineSource = { bundled()[$0] }
        self.resolver = resolver
        self.renderDirectory = renderDirectory
        self.vocabulary = vocabulary
        self.makeContext = context
        self.makeThemes = themes
        self.table = strings
    }

    public var context: LoomUIContext { makeContext() }
    public var overrideLibraries: LoomLibraries { resolver.overrideLibraries }
    public var overrideTrust: LoomTrust { resolver.documentTrust }

    public func changeRefusal(id: String) -> String? {
        if let problem = resolver.moduleLock(id) { return problem }
        return resolver.changeRefusal(id: id, bundled: bundledDocument(of: id))
    }

    public func moduleImporters(of id: String) -> [String]? {
        guard let catalog = LoomScreenResolver.sources, catalog.isModule(id) else { return nil }
        return catalog.importers(of: id)
    }

    public func checkModule(id: String, source: String) -> [String: Any] {
        var out: [String: Any] = [:]
        let compiled = resolver.compileImporters(module: id, source: source)
        guard !compiled.isEmpty else {
            return ["errors": [["line": 0, "column": 0, "message": "no screen imports \(id), so the change can't be checked"]]]
        }
        var checked: [String] = []
        for entry in compiled {
            switch entry.result {
            case let .success(document):
                if let problem = resolver.overrideLibraries.violation(document, trust: resolver.documentTrust) {
                    return ["errors": [["line": 0, "column": 0, "message": "\(entry.screen): \(problem)"]]]
                }
                if let bundled = bundledDocument(of: entry.screen), let problem = LoomScreenResolver.contractViolation(document, against: bundled) {
                    out["contract"] = "\(entry.screen): \(problem)"
                }
                checked.append(entry.screen)
            case let .failure(error as LoomCompilation.Failure):
                var item: [String: Any] = ["line": error.line, "column": error.column, "message": "\(entry.screen) does not compile with this change: \(error.message)"]
                let lines = source.components(separatedBy: "\n")
                if error.line > 0, error.line <= lines.count { item["text"] = String(lines[error.line - 1].prefix(200)) }
                return ["errors": [item]]
            case let .failure(error):
                return ["errors": [["line": 0, "column": 0, "message": "\(entry.screen) does not compile with this change: \(error)"]]]
            }
        }
        out["checked"] = checked
        return out
    }

    public func draft(of id: String) -> String? {
        drafts?.read(id)
    }

    public func writeDraft(id: String, source: String) -> Bool {
        drafts?.write(id, source) ?? false
    }
    public var prelude: String? { resolver.prelude }
    public var themes: [(name: String, theme: LoomTheme)] { makeThemes() }

    public static func repositoryScreens(root: URL) -> [String: URL] {
        LoomPortableCheck.repositoryScreens(root: root)
    }

    private func overrideFiles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: overrides.path)) ?? [])
            .filter { $0.hasSuffix(".loom") && !$0.hasSuffix(".default.loom") && $0 != "components.loom" }
            .map { ($0 as NSString).deletingPathExtension }
            .filter { LoomAgentTools.isValidScreenId($0) }
    }

    public func screens() -> [(id: String, origin: String)] {
        let overridden = Set(overrideFiles())
        let ids = Set(bundled().keys).union(overridden)
        let tracked = resolver.tracksVersions
        return ids.sorted().map { id in
            guard overridden.contains(id) else { return (id, bundledOrigin(id)) }
            guard tracked else { return (id, "override") }
            return (id, resolver.activeOverrideSource(id: id) == nil ? "bundled, change waiting to be redone" : "override")
        }
    }

    private func bundledOrigin(_ id: String) -> String {
        switch resolver.userPrelude?.status(id: id) ?? .inactive {
        case .inactive: return "bundled"
        case .applied: return "bundled, with the user's components"
        case let .waiting(reason): return "bundled, the user's components are not applied yet: \(reason)"
        case let .fallback(reason): return "bundled, the user's components can't apply: \(reason)"
        }
    }

    public func source(of id: String) -> String? {
        guard LoomAgentTools.isValidScreenId(id) else { return nil }
        if resolver.tracksVersions {
            return resolver.activeOverrideSource(id: id) ?? bundledSource(of: id)
        }
        let url = overrides.appendingPathComponent("\(id).loom")
        if let text = try? String(contentsOf: url, encoding: .utf8) { return text }
        return bundledSource(of: id)
    }

    func screenURL(_ id: String) -> URL? { bundled()[id] }

    public func bundledSource(of id: String) -> String? {
        guard let url = bundled()[id], url.pathExtension == "loom" else { return nil }
        return try? resolver.baselineText(for: id, bundledURL: url)
    }

    public lazy var reconciler = LoomOverrideReconciler(resolver: resolver, baseSource: { [weak self] in self?.bundledSource(of: $0) },
                                                        bundledDocument: { [weak self] in self?.bundledDocument(of: $0) })

    public func versionReport() -> [String: Any]? {
        guard resolver.tracksVersions, let versioning = LoomScreenResolver.versioning else { return nil }
        let changes = reconciler.overrideIDs().map { id -> [String: Any] in
            var entry = resolver.record(id: id)?.report ?? ["id": id, "state": LoomOverrideRecord.State.pending.rawValue, "base": "unknown", "reason": "made before versions were recorded"]
            entry["baseNow"] = resolver.currentBase(id: id)?.json
            entry["shown"] = resolver.activeOverrideSource(id: id) != nil
            return entry
        }
        return ["flavour": versioning.flavour, "build": versioning.build, "loomRevision": NSNumber(value: versioning.revision()), "abi": versioning.abi, "changes": changes]
    }

    public func pendingChanges() -> [[String: Any]] {
        reconciler.records().filter { !$0.state.isActive }.map { record in
            var entry = record.report
            entry["baseNow"] = resolver.currentBase(id: record.id)?.json
            if !record.diff.isEmpty {
                entry["diff"] = String(record.diff.prefix(LoomDirectoryHost.maxReportedText))
            } else if let previous = reconciler.previousSource(id: record.id) {
                entry["previousSource"] = String(previous.prefix(LoomDirectoryHost.maxReportedText))
            }
            return entry
        }
    }

    static let maxReportedText = 64 * 1024

    public func markChangeFailed(id: String, reason: String) throws {
        do { try reconciler.markFailed(id: id, reason: reason) } catch let e as LoomOverrideError { throw LoomToolError(e.description) }
    }

    public func retryChange(id: String) throws {
        do { try reconciler.retry(id: id) } catch let e as LoomOverrideError { throw LoomToolError(e.description) }
    }

    public func bundledDocument(of id: String) -> Document? {
        guard let url = bundled()[id] else { return nil }
        if let active = LoomScreenResolver.versioning?.baselineDocument { return active(id) }
        if let doc = try? Document(data: Data(contentsOf: url.deletingPathExtension().appendingPathExtension("loomb")), limits: .bundled) { return doc }
        let file = url.standardizedFileURL.resolvingSymlinksInPath()
        return (try? String(contentsOf: file, encoding: .utf8)).flatMap { try? LoomCompilation.document($0, prelude: prelude, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: file.deletingLastPathComponent()), sourceID: file.path) }
    }

    public func moduleContext(for id: String?, useCurrentSource: Bool) -> (resolver: LoomModuleResolver?, sourceID: String?) {
        let screenID = id.flatMap { LoomAgentTools.isValidScreenId($0) ? $0 : nil }
        if useCurrentSource, let screenID, resolver.overrideURL(id: screenID)?.pathExtension != "loom", let url = bundled()[screenID] {
            let file = url.standardizedFileURL.resolvingSymlinksInPath()
            return (resolver.baselineModules(for: screenID, bundledURL: file), file.path)
        }
        let sourceID = screenID.map { overrides.appendingPathComponent($0 + ".loom").standardizedFileURL.resolvingSymlinksInPath().path }
        return (resolver.overrideModuleResolver(for: screenID), sourceID)
    }

    public func writeScreen(id: String, source: String) throws {
        try writeScreen(id: id, source: source, request: "")
    }

    public func writeScreen(id: String, source: String, request: String) throws {
        guard LoomAgentTools.isValidScreenId(id) else { throw LoomToolError("bad screen id") }
        let change = historyChange(id: id)
        do {
            let base = bundledSource(of: id)
            if resolver.tracksVersions && base == nil { throw LoomToolError("no baseline source for \(id)") }
            try resolver.writeOverride(id: id, source: source, request: request, baseSource: base)
        } catch let e as LoomOverrideError {
            throw LoomToolError(e.description)
        }
        change(source, request)
    }

    public func revertScreen(id: String) throws {
        guard LoomAgentTools.isValidScreenId(id) else { throw LoomToolError("bad screen id") }
        if (try? moveHistory(id: id, .goto(0))) != nil { return }
        try resolver.removeOverride(id: id)
    }

    public func components() -> String {
        resolver.componentsURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    public func writeComponents(_ source: String) throws {
        do { try resolver.writeComponents(source) } catch let e as LoomOverrideError { throw LoomToolError(e.description) }
    }

    public func revertComponents() throws {
        if (try? moveHistory(id: LoomOverrideHistory.componentsID, .goto(0))) != nil { return }
        do { try resolver.removeComponents() } catch let e as LoomOverrideError { throw LoomToolError(e.description) }
    }

    public func writeComponents(_ source: String, request: String) throws {
        let change = historyChange(id: LoomOverrideHistory.componentsID)
        try writeComponents(source)
        change(source, request)
    }

    public func strings(matching query: String, limit: Int) -> [(key: String, value: String)] {
        let compact = query.lowercased()
        let words = compact.split(whereSeparator: { $0 == " " || $0 == "." }).map(String.init)
        guard !words.isEmpty, limit > 0 else { return [] }
        var hits = table().compactMap { entry -> (rank: Int, length: Int, key: String, value: String)? in
            let key = entry.key.lowercased()
            var value: String?
            for word in words where !key.contains(word) {
                if value == nil { value = entry.value.lowercased() }
                guard value?.contains(word) == true else { return nil }
            }
            let rank = key.hasPrefix(compact) ? 0 : (value == nil ? 1 : 2)
            return (rank, entry.key.count, entry.key, entry.value)
        }
        hits.sort { ($0.rank, $0.length, $0.key) < ($1.rank, $1.length, $1.key) }
        return hits.prefix(limit).map { ($0.key, $0.value) }
    }

    public func demo(source: String, title: String, id: String?) {
        if let onDemo = onDemo { return onDemo(source, title, id) }
        let completion = LoomCompletionData(prelude: prelude, colorTokens: vocabulary.colors, fontStyles: vocabulary.fonts, images: vocabulary.images, localizationKeys: Array(table().keys))
        if let id = id, let url = bundled()[id], var config = LoomEditorConfiguration.bundledScreen(id: id, bundledURL: url, resolver: resolver, context: context, completion: completion, themes: themes) {
            config.source = source
            config.title = title
            LoomEditorWindow.present(config)
            return
        }
        LoomEditorWindow.present(LoomEditorConfiguration(title: title, source: source, context: context, prelude: [prelude, components()].compactMap { $0 }.joined(separator: "\n"), completion: completion, themes: themes))
    }

    public static func loadStrings(_ url: URL) -> [String: String] {
        (NSDictionary(contentsOf: url) as? [String: String]) ?? [:]
    }

    public static func loadCheckoutStrings(_ url: URL) throws -> [String: String] {
        let operation = LoomAssetServiceInterface.Operation.localization
        let bytes = try LoomToolJSON.readBytes(url, limit: operation.maxInputBytes)
        let result = try LoomAssetClient.shared.value(bytes, operation: operation)
        return try LoomAssetMetadataDecoder.decode([String: String].self, from: result)
    }
}

extension LoomDirectoryHost {
    public var historyStore: LoomOverrideHistoryStore { LoomOverrideHistoryStore(resolver: resolver) }

    func shownSource(of id: String) -> String {
        id == LoomOverrideHistory.componentsID ? components() : source(of: id) ?? ""
    }

    func historyChange(id: String) -> (String, String) -> Void {
        let store = historyStore
        let prior = store.prepare(id: id)
        let previous = shownSource(of: id)
        let base = id == LoomOverrideHistory.componentsID ? nil : bundledSource(of: id)
        return { source, request in
            _ = try? store.installed(prior, source: source, request: request, summary: LoomOverrideHistory.summary(from: previous, to: source), baseSource: base)
        }
    }

    public func history(id: String) throws -> LoomOverrideHistory {
        guard LoomOverrideHistory.isValidID(id) else { throw LoomToolError("bad screen id") }
        do { return try historyStore.history(id: id) } catch let e as LoomOverrideError { throw LoomToolError(e.description) }
    }

    public func moveHistory(id: String, _ move: LoomOverrideHistory.Move) throws -> (history: LoomOverrideHistory, diff: String) {
        guard LoomOverrideHistory.isValidID(id) else { throw LoomToolError("bad screen id") }
        let isComponents = id == LoomOverrideHistory.componentsID
        if !isComponents, let problem = changeRefusal(id: id) { throw LoomToolError(problem) }
        let store = historyStore
        let before = shownSource(of: id)
        do {
            let current: LoomOverrideHistory
            do {
                current = try store.history(id: id)
            } catch let e as LoomOverrideError {
                guard move == .goto(0) else { throw e }
                try store.removeShown(id: id)
                let fresh = LoomOverrideHistory(id: id, created: store.now())
                try store.save(fresh)
                return (fresh, LoomAgentTools.shortDiff(from: before, to: shownSource(of: id), name: id))
            }
            let target = try current.target(move)
            let bundled = isComponents ? nil : bundledDocument(of: id)
            let module = !isComponents && resolver.isModule(id)
            let moved = try store.restore(id: id, to: target, baseSource: isComponents ? nil : bundledSource(of: id)) { candidate in
                if isComponents { return LoomAgentTools.componentsProblem(candidate, host: self) }
                if module { return self.resolver.validateModule(id: id, source: candidate) }
                return bundled.flatMap { self.resolver.validate(id: id, source: candidate, bundled: $0) }
            }
            return (moved, LoomAgentTools.shortDiff(from: before, to: shownSource(of: id), name: id))
        } catch let e as LoomOverrideError {
            throw LoomToolError(e.description)
        }
    }
}
