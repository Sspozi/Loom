#if LOOM_CAPTURE
import CLoomHost
import Foundation
import LoomBenchScenes
import LoomCore
#if os(macOS)
import LoomBenchSupport
#elseif os(Windows)
import WinSDK
#endif

final class Bench: SceneStage {
    struct Report: Encodable {
        let scenario: String
        let system: String
        let frames: Int
        let frameMs: [Double]
        let wallMs: Double
        let processMs: Double
        let megaCycles: Double?
        let megaInstructions: Double?
        let peakMegabytes: Double
        var settled: SettledMemory?
    }

    private static let warmUp = 30
    private static let settle = 20
    let screen: Screen
    var data: SeededData
    private let scenario: LoomBenchScenes.Scenario
    private let frames: Int
    private let output: URL
    private let pictures: BenchPictures
    private var size: CGSize
    private var index = -Bench.warmUp
    private var spent: [Double] = []
    private var began = ContinuousClock.now
    private var usage = Usage()
    private var report: Report?
    private var footprints: [Double] = []

    init(_ name: String, frames: Int, output: URL) throws {
        guard frames <= Int.max - Self.warmUp - Self.settle - SettledMemory.frames else { throw Failure("--frames is too large") }
        scenario = try .named(name)
        data = SeededData(seed: scenario.seed)
        size = scenario.size
        self.frames = frames
        self.output = output
        screen = try Screen(document: try scenario.document(), title: name, size: scenario.size, state: scenario.state(&data))
        screen.clock.uptime = { 0 }
        pictures = try BenchPictures()
        screen.images.host = pictures.picture
    }

    func frame(_ scale: Double) {
        if index == 0 { (usage, began) = (Usage(), .now) }
        let start = ContinuousClock.now
        if (0..<frames).contains(index) { scenario.step(self, index) }
        pictures.show(frame: (index + Self.warmUp) / 2, scale: scale)
        screen.frame(size, scale: scale, time: Double(index + Self.warmUp) / 120)
        if (0..<frames).contains(index) { spent.append((.now - start) / .milliseconds(1)) }
        index += 1
        if index == frames + Self.settle { report = measured() }
        if let report {
            footprints.append(ProcessMemory.megabytes)
            if footprints.count > SettledMemory.frames { finish(report) }
        }
        loom_host_redraw()
    }

    private func measured() -> Report {
        let now = Usage(), system = ProcessInfo.processInfo.operatingSystemVersionString
        return Report(scenario: scenario.name, system: system, frames: frames, frameMs: spent, wallMs: (.now - began) / .milliseconds(1),
                      processMs: (now.seconds - usage.seconds) * 1000, megaCycles: now.cycles > 0 ? Double(now.cycles - usage.cycles) / 1e6 : nil, megaInstructions: now.instructions > 0 ? Double(now.instructions - usage.instructions) / 1e6 : nil, peakMegabytes: now.peakMegabytes)
    }

    private func finish(_ measured: Report) {
        var report = measured
        report.settled = ProcessMemory.isReadable ? SettledMemory(footprints) : nil
        do {
            try JSONEncoder().encode(report).write(to: output)
            exit(0)
        } catch {
            Log.warn("\(error)")
            exit(1)
        }
    }

    func set(_ slot: String, _ value: Value, animation: Double) { screen.change(animation) { $0.set(slot, value) } }
    func apply(_ slot: String, _ operations: [LoomListOp], animation: Double) { screen.change(animation) { _ = $0.applyListOps(slot, operations) } }
    func count(_ slot: String) -> Int { screen.count(slot) }
    func wheel(_ dy: Double, dx: Double, phase: Int64, at point: CGPoint) { screen.scroll(point, dx: dx, dy: dy, precise: true) }
    func hover(at point: CGPoint) { screen.move(point, held: false) }
    func press(at point: CGPoint) { screen.down(point, button: 0, clicks: 1, modifiers: 0) }
    func drag(to point: CGPoint) { screen.move(point, held: true) }
    func beginResize() {}
    func resize(to size: CGSize) { self.size = size }
    func switchTheme(dark: Bool) { screen.repaint(dark: dark) }
}

struct Usage {
    var seconds = 0.0
    var cycles: UInt64 = 0
    var instructions: UInt64 = 0
    var peakMegabytes = 0.0

    init() {
        #if os(Windows)
        var created = FILETIME(), exited = FILETIME(), kernel = FILETIME(), user = FILETIME()
        if GetProcessTimes(GetCurrentProcess(), &created, &exited, &kernel, &user) {
            seconds = [kernel, user].reduce(0) { $0 + Double(UInt64($1.dwHighDateTime) << 32 | UInt64($1.dwLowDateTime)) / 1e7 }
        }
        _ = QueryProcessCycleTime(GetCurrentProcess(), &cycles)
        #else
        var time = timespec()
        if clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &time) == 0 { seconds = Double(time.tv_sec) + Double(time.tv_nsec) / 1e9 }
        #endif
        #if os(macOS)
        if let counters = LoomBenchCounters.process() { (instructions, cycles, peakMegabytes) = (counters.instructions, counters.cycles, Double(counters.peakFootprint) / 1_048_576) }
        #else
        peakMegabytes = ProcessMemory.peakMegabytes
        #endif
    }
}
#endif
