import Foundation
import LoomBenchSupport
import LoomCompiler
import LoomCore
@_spi(LoomBench) @_spi(LoomTools) import LoomUI

public struct LoomScreenBenchReport: Codable {
    public struct Run: Codable {
        public var openMs = 0.0
        public var firstFrameMs = 0.0
        public var settleMs = 0.0
        public var updateMs = 0.0
        public var scrollMs = 0.0
        public var longestFrameMs = 0.0
        public var megaInstructions = 0.0
        public var megaCycles = 0.0
        public var millijoules = 0.0
        public var megabytes = 0.0
        public var heapBlocks = 0.0
        public var layers = 0.0
    }

    public var schema = 1
    public let backend: String
    public let model: String
    public let system: String
    public let runs: Int
    public var screens: [String: [Run]] = [:]
    public var failed: [String: String] = [:]
    public var leakedBlocksPerOpen = 0.0
    public var maxCommitsInFrame: [String: Int] = [:]
}

extension LoomDeveloperTools {
    static func benchScreens(in folder: URL) -> [URL] {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return files.filter { $0.pathExtension == "loom" && ![".test.loom", ".mock.loom"].contains(where: $0.lastPathComponent.hasSuffix) }
            .filter { ((try? LoomScenarioFile.loadIfPresent(beside: $0)) ?? nil) != nil }.sorted { $0.path < $1.path }
    }

    public func bench(_ screens: [(file: URL, scenario: String?)], fixture: URL? = nil, runs: Int = 5, snapshots: URL? = nil) throws -> LoomScreenBenchReport {
        #if DEBUG || LOOM_BENCH
        let stage = ScreenBenchStage()
        let machine = ProcessInfo.processInfo
        var report = LoomScreenBenchReport(backend: LoomBenchDriver.gpuiAvailable ? "gpui" : "ca", model: stage.model, system: machine.operatingSystemVersionString, runs: runs)
        var ready: [(id: String, document: Document, scenario: LoomScenario)] = []
        for (screen, name) in screens {
            let id = screen.deletingPathExtension().lastPathComponent + (name.map { "@" + $0 } ?? "")
            do {
                let beside = fixture.map { $0.deletingPathExtension().deletingPathExtension().appendingPathExtension("loom") } ?? screen
                let entry = (id: id, document: try compile(screen), scenario: try LoomScenarioFile.load(beside: beside).resolve(name))
                try autoreleasepool { _ = try measure(entry.document, entry.scenario, on: stage) }
                stage.countsCommits = true
                defer { stage.countsCommits = false }
                try autoreleasepool { _ = try measure(entry.document, entry.scenario, on: stage) }
                report.maxCommitsInFrame[id] = stage.maxCommitsInFrame
                ready.append(entry)
            } catch {
                report.failed[id] = String(describing: error)
            }
        }
        var settled: [Double] = []
        for _ in 0..<runs {
            for entry in ready where report.failed[entry.id] == nil {
                stage.drain(0.03)
                do {
                    let run = try autoreleasepool { try measure(entry.document, entry.scenario, on: stage) }
                    report.screens[entry.id, default: []].append(run)
                } catch {
                    report.failed[entry.id] = String(describing: error)
                    report.screens[entry.id] = nil
                }
            }
            stage.drain(0.4)
            settled.append(stage.heapBlocks())
        }
        if let first = settled.dropFirst().first, let last = settled.last, settled.count > 2 {
            report.leakedBlocksPerOpen = max(0, last - first) / Double((settled.count - 2) * max(1, report.screens.count))
        }
        if let snapshots {
            try FileManager.default.createDirectory(at: snapshots, withIntermediateDirectories: true)
            for entry in ready {
                try benchSnapshots(entry.document, scenario: entry.scenario, id: entry.id, into: snapshots)
            }
        }
        return report
        #else
        throw LoomToolError("bench needs a Release build with LOOM_BENCH=1")
        #endif
    }

    func benchSnapshots(_ document: Document, scenario: LoomScenario, id: String, into folder: URL) throws {
        var scenario = scenario
        for dark in [false, true] {
            scenario.theme = dark ? "dark" : "light"
            let file = folder.appendingPathComponent("\(id)-\(dark ? "night" : "day").png")
            _ = try autoreleasepool { try shotSummary(document, scenario: scenario, name: "default", dark: dark, to: file) }
        }
    }

    #if DEBUG || LOOM_BENCH
    private func measure(_ document: Document, _ scenario: LoomScenario, on stage: ScreenBenchStage) throws -> LoomScreenBenchReport.Run {
        var run = LoomScreenBenchReport.Run()
        var memory = 0.0, blocks = 0.0, began = 0.0
        var start = LoomBenchCounters.process()
        let session = try LoomDeveloperSession(document, context: context(for: scenario), registry: registry, scenario: scenario, diagnostics: nil, recordCalls: false, trust: trust) {
            memory = LoomBenchCounters.footprintKB()
            blocks = stage.heapBlocks()
            start = LoomBenchCounters.process()
            began = LoomHostClock.now
        }
        run.openMs = (LoomHostClock.now - began) * 1000
        stage.show(session.view)
        defer { stage.clear() }
        run.firstFrameMs = (LoomHostClock.now - began) * 1000
        run.longestFrameMs = run.firstFrameMs
        try session.playScenario()

        func frames(_ count: Int, _ action: (Int) throws -> Void) rethrows -> Double {
            var total = 0.0
            for index in 0..<count {
                let spent = try stage.frame(session.view) { try action(index) }
                total += spent
                run.longestFrameMs = max(run.longestFrameMs, spent)
            }
            return total
        }

        run.settleMs = try frames(45) { _ in }
        if !scenario.update.isEmpty { run.updateMs = try frames(30) { if $0 == 0 { try session.set(scenario.update) } } }
        let view = session.view
        let visible = view.elements(where: { $0.kind == .scroll && $0.maxScrollOffset > 0 && view.automationVisible($0) }, limit: 32)
        if let scroll = visible.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) {
            var step: CGFloat = scroll.scrollOffset.y >= scroll.maxScrollOffset ? -70 : 70
            run.scrollMs = try frames(60) { _ in
                if scroll.scrollOffset.y + step < 0 || scroll.scrollOffset.y + step > scroll.maxScrollOffset { step = -step }
                view.scroll(scroll, by: step)
            }
        }
        if let start, let end = LoomBenchCounters.process() {
            run.megaInstructions = Double(end.instructions &- start.instructions) / 1e6
            run.megaCycles = Double(end.cycles &- start.cycles) / 1e6
            run.millijoules = Double(end.nanojoules &- start.nanojoules) / 1e6
        }
        run.megabytes = max(0, LoomBenchCounters.footprintKB() - memory) / 1024
        run.heapBlocks = max(0, stage.heapBlocks() - blocks)
        run.layers = Double(view.automationLayerCounts().layers)
        return run
    }
    #endif
}

#if DEBUG || LOOM_BENCH
private final class ScreenBenchStage {
    private let window = LoomOffscreenWindow(size: CGSize(width: 400, height: 700))
    private let activity = LoomBenchCounters.holdFullSpeed()
    private var driver: LoomBenchDriver?
    private var now = LoomHostClock.now
    private(set) var maxCommitsInFrame = 0
    var countsCommits = false {
        didSet {
            CommitMeter.shared.probes = countsCommits
            if countsCommits { maxCommitsInFrame = 0 }
        }
    }

    init() {
        CommitMeter.shared.install()
        LoomView.framesIgnoreOcclusion = true
        LoomView.frameRateMode = .native
        LoomView.benchFrameRate = 120
        window.show()
    }

    var model: String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var bytes = [CChar](repeating: 0, count: max(1, size))
        sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0)
        return String(cString: bytes)
    }

    func heapBlocks() -> Double {
        var statistics = malloc_statistics_t()
        malloc_zone_statistics(nil, &statistics)
        return Double(statistics.blocks_in_use)
    }

    func show(_ view: LoomView) {
        now = LoomHostClock.now
        window.host(view, size: view.frame.size)
        let driver = LoomBenchDriver(view: view, framesPerSecond: 120, from: now)
        self.driver = driver
        view.updateNow()
        LoomLayerTransaction.flush()
        _ = driver.presentMirror(at: now)
    }

    func frame(_ view: LoomView, _ action: () throws -> Void) rethrows -> Double {
        now += 1 / 120.0
        let start = LoomHostClock.now, commits = CommitMeter.shared.commits
        try autoreleasepool {
            try action()
            driver?.advance(to: now)
            view.updateNow()
            CommitMeter.shared.countImplicit()
            LoomLayerTransaction.flush()
            _ = driver?.presentMirror(at: now)
            pump()
        }
        maxCommitsInFrame = max(maxCommitsInFrame, CommitMeter.shared.commits - commits)
        return (LoomHostClock.now - start) * 1000
    }

    func pump() { while CFRunLoopRunInMode(.defaultMode, 0, true) == .handledSource {} }

    func drain(_ seconds: Double) {
        let end = LoomHostClock.now + seconds
        autoreleasepool { while LoomHostClock.now < end { pump() } }
    }

    func clear() {
        driver = nil
        window.host(nil)
        LoomLayerTransaction.flush()
    }
}
#endif

extension LoomDeveloperTools {
    public func budget(_ screen: URL, scenario name: String? = nil) throws -> [String: Any] {
        let scenario = try LoomScenarioFile.load(beside: screen).resolve(name)
        let document = try compile(screen)
        return try measureBudget(document, file: screen, scenario: scenario, registry: registry, trust: trust)
    }

    func measureBudget(_ document: Document, file: URL?, scenario: LoomScenario, registry: LoomLibraries, trust: LoomTrust, repetitions: Int = 3, preview: LoomUIContext? = nil) throws -> [String: Any] {
        let policy = try LoomScreenBudget(document, file: file)
        let context = preview ?? context(for: scenario)
        func open() throws -> LoomDeveloperSession {
            try LoomDeveloperSession(document, context: context, registry: registry, scenario: scenario, diagnostics: nil, recordCalls: false, trust: trust)
        }
        try autoreleasepool { _ = try open() }
        var scrolled = false
        let samples = try (0..<repetitions).map { _ in
            try autoreleasepool { () throws -> [String: Double] in
                LoomLayerTransaction.flush()
                let memory = LoomBenchCounters.footprintKB()
                let cpu = clock()
                let start = LoomHostClock.now
                let session = try open()
                LoomLayerTransaction.flush()
                let first = (LoomHostClock.now - start) * 1000
                var peak = LoomBenchCounters.footprintKB()
                try session.playScenario()
                var frames = [Double]()
                func frame(_ action: () throws -> Void) rethrows {
                    let begin = LoomHostClock.now
                    try action()
                    LoomLayerTransaction.flush()
                    frames.append((LoomHostClock.now - begin) * 1000)
                    peak = max(peak, LoomBenchCounters.footprintKB())
                }
                let view = session.view
                if let scroll = view.elements(where: { $0.kind == .scroll && $0.maxScrollOffset > 0 && view.automationVisible($0) }, limit: 1).first {
                    scrolled = true
                    for step in 0..<12 {
                        frame { view.scroll(scroll, by: step < 6 ? 37 : -37); view.updateNow() }
                    }
                }
                if scenario.update.isEmpty {
                    var next: LoomDeveloperSession?
                    try frame { next = try open() }
                    withExtendedLifetime(next) {}
                } else { try frame { try session.set(scenario.update) } }
                let cpuTime = Double(clock() - cpu) * 1000 / Double(CLOCKS_PER_SEC)
                var values = ["cpuMs": cpuTime, "firstFrameMs": first, "prepareMs": session.prepareMs,
                              "frameMs": frames.max() ?? 0, "hitches": Double(frames.filter { $0 > 1000 / 60 }.count)]
                if memory > 0, peak > 0 { values["memoryMB"] = max(0, peak - memory) / 1024 }
                return values
            }
        }
        var result = policy.report(samples)
        result["scroll"] = scrolled
        result["switch"] = scenario.update.isEmpty ? "reopen" : "mock update"
        return result
    }
}

extension LoomProfileReport {
    public var summary: String { summary(top: 15) }

    public func summary(top: Int) -> String {
        summary(top: top, unavailableReason: LoomBenchCounters.unavailableReason)
    }
}

extension LoomDeveloperTools {
    public func profile(_ screen: URL, scenario name: String? = nil) throws -> LoomProfileReport {
        let scenario = try LoomScenarioFile.load(beside: screen).resolve(name)
        let document = try compile(screen)
        return try Self.profile(document, context: context(for: scenario), scenario: scenario, name: name ?? "default", libraries: registry, trust: trust)
    }

    static func profile(_ document: Document, context: LoomUIContext, scenario: LoomScenario, name: String, libraries: LoomLibraries, trust: LoomTrust = .app) throws -> LoomProfileReport {
        let trace = ProfileTrace()

        func make(_ diagnostics: LoomDiagnostics?) throws -> LoomDeveloperSession {
            try LoomDeveloperSession(document, context: context, registry: libraries, scenario: scenario,
                                     diagnostics: diagnostics, recordCalls: false, trust: trust)
        }

        let update = LoomProfileUpdate.values(document, proposed: scenario.update, state: scenario.state)

        func scroll(_ session: LoomDeveloperSession) -> Double {
            let view = session.view
            func range(_ element: Element) -> CGFloat {
                switch element.kind {
                case .scroll: return element.maxScrollOffset
                case .hscroll: return max(0, element.contentSize.width - element.frame.width)
                default: return 0
                }
            }
            guard let target = view.elements(where: { range($0) > 0 && view.automationVisible($0) }, limit: 1).first else { return 0 }
            let axis: KeyPath<CGPoint, CGFloat> = target.kind == .hscroll ? \.x : \.y
            let before = target.scrollOffset[keyPath: axis]
            let step: CGFloat = before >= range(target) ? -37 : 37
            for _ in 0..<8 {
                if target.kind == .hscroll { view.scroll(target, byX: step) } else { view.scroll(target, by: step) }
            }
            return abs(Double(target.scrollOffset[keyPath: axis] - before))
        }

        let diagnosticSession = try autoreleasepool { try make(trace.diagnostics) }
        let openTrace = (trace.elements, trace.dirty, trace.renders)
        try diagnosticSession.playScenario()
        trace.reset()
        try diagnosticSession.set(update)
        let updateTrace = (trace.elements, trace.dirty, trace.renders)
        trace.reset()
        _ = scroll(diagnosticSession)
        let scrollTrace = (trace.elements, trace.dirty, trace.renders)

        func sample<T>(_ work: () throws -> T) rethrows -> (T, UInt64?, Double, Int) {
            let memory = LoomBenchCounters.footprintKB()
            let start = LoomHostClock.now
            let count = LoomBenchCounters.counters()
            let result = try autoreleasepool(invoking: work)
            LoomLayerTransaction.flush()
            let end = LoomBenchCounters.counters()
            let elapsed = (LoomHostClock.now - start) * 1000
            let instructions = count.flatMap { start in end.map { $0.instructions &- start.instructions } }
            return (result, instructions, elapsed, Int((LoomBenchCounters.footprintKB() - memory) * 1024))
        }

        func phase<T>(_ name: String, _ session: LoomDeveloperSession, _ sample: (T, UInt64?, Double, Int),
                      _ trace: ([String: Int], [String: Int], [String: Int]), before: Int, renderedBefore: Int = 0,
                      distance: Double = 0) -> LoomProfileReport.Phase {
            let layers = session.view.automationLayerCounts()
            return .init(name: name, instructions: sample.1, milliseconds: sample.2, memoryDeltaBytes: sample.3,
                         layers: layers.layers, flatLayers: layers.flat, evaluations: session.view.runtime.stats.evaluations - before,
                         renderPasses: session.view.renderPasses - renderedBefore, elementEvaluations: trace.0, dirtyCauses: trace.1, renderCauses: trace.2, scrollDistance: distance)
        }

        let profiler = LoomProfiler()
        let profiled = try autoreleasepool {
            try LoomDeveloperSession(document, context: context, registry: libraries, scenario: scenario,
                                     diagnostics: nil, recordCalls: false, trust: trust, profiler: profiler)
        }
        var functions = [profiler.report(document, label: "open")]
        try profiled.playScenario()
        profiler.reset()
        try profiled.set(update)
        functions.append(profiler.report(document, label: "update"))
        profiler.reset()
        _ = scroll(profiled)
        functions.append(profiler.report(document, label: "scroll"))
        let faults = profiler.faults
        profiled.view.runtime.profiler = nil

        let opened = try sample { try make(nil) }
        let session = opened.0
        let openPhase = phase("open", session, opened, openTrace, before: 0)
        try session.playScenario()
        let beforeUpdate = session.view.runtime.stats.evaluations
        let renderedBeforeUpdate = session.view.renderPasses
        let updated = try sample { try session.set(update) }
        let updatePhase = phase("update", session, updated, updateTrace, before: beforeUpdate, renderedBefore: renderedBeforeUpdate)
        let beforeScroll = session.view.runtime.stats.evaluations
        let renderedBeforeScroll = session.view.renderPasses
        let scrolled = sample { scroll(session) }
        let scrollPhase = phase("scroll", session, scrolled, scrollTrace, before: beforeScroll,
                                renderedBefore: renderedBeforeScroll, distance: scrolled.0)
        return .init(scenario: name, instrumentationAvailable: LoomDiagnostics.isAvailable, updateSlots: update.keys.sorted(),
                     phases: [openPhase, updatePhase, scrollPhase], functions: functions, faults: faults)
    }
}
