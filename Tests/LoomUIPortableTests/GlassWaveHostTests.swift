import Foundation
@testable import LoomCore
@testable import LoomUI
import XCTest

private final class Space {}

private final class Driver: LoomFrameDriver {
    var ticks: [Int: (Double) -> Void] = [:]
    private(set) var started = 0

    func loomFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void {
        started += 1
        let id = started
        ticks[id] = tick
        return { [weak self] in self?.ticks[id] = nil }
    }

    func tick(_ seconds: Double) { for tick in Array(ticks.values) { tick(seconds) } }
}

private final class Wave: GlassWaveHost {
    static var isActive: () -> Bool = { true }
    static var reducesMotion: () -> Bool = { false }
    static var hasGlassSupport = true
    static var allowsGlass = true

    var state = GlassWaveState<String, Space, Int>()
    var size = CGSize(width: 100, height: 80)
    var scale: CGFloat = 2
    var rasterSpace = Space()
    var hasStack = false
    var hasGlass = false
    var makesGlass = true
    var drawsShaders = true
    var clips = false
    var log: [String] = []
    var box = CGRect.null
    var bar: LoomGlassWaveMaskLayout?
    var drawings: [GlassWaveDrawing] = []
    var targets: [(width: Int, height: Int)] = []
    var pictures: [GlassWavePass: (target: Int, rect: CGRect)] = [:]
    var plain: Int?
    var conversions = 0
    var activity: (() -> Void)?
    private var actionless = 0

    deinit { state.stop() }

    private func note(_ event: String) { log.append(actionless > 0 ? event : "\(event)!") }

    func insertStack() {
        hasStack = true
        log.append("stack")
    }

    func removeStack() {
        hasStack = false
        log.append("no stack")
    }

    func insertGlass() -> Bool {
        note(makesGlass ? "glass" : "failed glass")
        hasGlass = makesGlass
        return makesGlass
    }

    func removeGlass() {
        note("no glass")
        hasGlass = false
    }

    func clipToBar(_ clips: Bool) { self.clips = clips }

    func place(_ box: CGRect, bar: LoomGlassWaveMaskLayout?) {
        note("place")
        self.box = box
        self.bar = bar
    }

    func withoutActions(_ changes: () -> Void) {
        actionless += 1
        changes()
        actionless -= 1
    }

    func observeActivity(_ changed: @escaping () -> Void) -> () -> Void {
        activity = changed
        return { [weak self] in self?.activity = nil }
    }

    func components(of color: String, in space: Space) -> [Float] {
        conversions += 1
        switch color {
        case "red": return [1, 0, 0, 1]
        case "gray": return [0.5, 1]
        default: return [0, 0, 1, 1]
        }
    }

    func makeTarget(width: Int, height: Int, space: Space) -> Int? {
        targets.append((width, height))
        return targets.count
    }

    func makeCanvas() -> String? { drawsShaders ? "canvas" : nil }

    func encode(_ drawing: GlassWaveDrawing, into target: Int, on canvas: String) -> Bool {
        drawings.append(drawing)
        log.append("encode")
        return true
    }

    func submit(_ canvas: String, waitsForSchedule: Bool) { log.append(waitsForSchedule ? "submit and wait" : "submit") }

    func show(_ target: Int, rect: CGRect, in pass: GlassWavePass) {
        note("show \(pass)")
        pictures[pass] = (target, rect)
    }

    func clearPictures() {
        note("clear")
        pictures = [:]
    }

    func showPlain(_ target: Int, rect: CGRect) -> (() -> Void)? {
        note("plain")
        plain = target
        return { [weak self] in
            self?.note("restore")
            self?.plain = nil
        }
    }
}

final class GlassWaveHostTests: XCTestCase {
    private var active = true
    private var reduced = false
    private let driver = Driver()

    override func setUp() {
        super.setUp()
        Wave.isActive = { [unowned self] in self.active }
        Wave.reducesMotion = { [unowned self] in self.reduced }
        Wave.hasGlassSupport = true
        Wave.allowsGlass = true
    }

    override func tearDown() {
        Wave.isActive = { true }
        Wave.reducesMotion = { false }
        super.tearDown()
    }

    private func configure(_ wave: Wave, level: Double = 0, dark: Bool = false, foreground: ColorRef? = nil, _ fields: [String: Value] = [:]) {
        let e = Element(node: 0, kind: .glassWave, scope: .empty)
        var fields = fields
        fields["seed"] = fields["seed"] ?? .int(5)
        e.storedStyle.glassWave = .record(LoomRecord(fields))
        e.storedStyle.value = level
        e.storedStyle.foreground = foreground
        wave.configure(e, dark: dark) { color in
            if case let .token(name)? = color { return name }
            return "accent"
        }
    }

    private func colors(_ names: String...) -> [String: Value] { ["colors": .list(names.map { .string($0) })] }

    private func stage(_ fields: [String: Value] = [:]) -> Wave {
        let wave = Wave()
        wave.state.frameDriver = driver
        wave.visible = true
        configure(wave, fields)
        wave.log = []
        return wave
    }

    func testTheFirstUpdateBuildsPlacesAndDrawsInOrder() {
        let wave = Wave()
        wave.state.frameDriver = driver
        wave.visible = true
        XCTAssertEqual(wave.log, [])
        configure(wave)
        XCTAssertEqual(wave.log, ["stack", "glass", "place", "place", "encode", "submit and wait", "show content", "show multiply", "show mask", "show displacement"])
        XCTAssertTrue(wave.clips)
        XCTAssertEqual(wave.box, CGRect(x: 0, y: 0, width: 100, height: 80))
        XCTAssertEqual(wave.bar, LoomGlassWaveMaskLayout(size: wave.size, spec: wave.state.spec))
        XCTAssertTrue(wave.framesRunning)
        wave.log = []
        configure(wave)
        XCTAssertEqual(wave.log, [], "the same wave changes nothing")
        configure(wave, dark: true)
        XCTAssertEqual(wave.log.first, "place")
        XCTAssertEqual(wave.state.draws, 2)
    }

    func testAnEmptyWaveLeavesItsBarAloneAndDrawsNothing() {
        let wave = Wave()
        wave.size.width = 0
        wave.visible = true
        configure(wave)
        XCTAssertNil(wave.bar)
        XCTAssertEqual(wave.drawings, [])
        wave.size.width = 40
        wave.resize()
        XCTAssertEqual(wave.bar?.bar.width, 40)
        XCTAssertEqual(wave.drawings.count, 1)
    }

    func testGlassNeedsSupportConsentAndAMovingWave() {
        let wave = stage()
        XCTAssertTrue(wave.hasGlass)
        configure(wave, ["flat": .bool(true)])
        XCTAssertFalse(wave.hasGlass)
        XCTAssertEqual(wave.log.first, "no glass")
        XCTAssertEqual(wave.drawings.last?.draws.map(\.pass), [.content])
        configure(wave)
        XCTAssertTrue(wave.hasGlass)
        Wave.allowsGlass = false
        configure(wave, dark: true)
        XCTAssertFalse(wave.hasGlass)
        Wave.allowsGlass = true
        Wave.hasGlassSupport = false
        configure(wave)
        XCTAssertFalse(wave.hasGlass)
        Wave.hasGlassSupport = true
        wave.makesGlass = false
        wave.log = []
        configure(wave, dark: true)
        XCTAssertEqual(Array(wave.log.prefix(3)), ["failed glass", "no glass", "place"])
        XCTAssertEqual(wave.drawings.last?.draws.map(\.pass), [.content])
    }

    func testOneTargetHoldsThreeFramesUntilItsSizeSpaceOrPassesChange() throws {
        let wave = stage()
        var rows: [CGFloat] = [try XCTUnwrap(wave.pictures[.content]).rect.minY]
        for _ in 0 ..< 3 {
            wave.step(1.0 / 60)
            rows.append(try XCTUnwrap(wave.pictures[.content]).rect.minY)
        }
        XCTAssertEqual(Set(rows).count, LoomGlassWaveLayout.phases)
        XCTAssertEqual(rows[0], rows[3])
        XCTAssertEqual(wave.drawings.map(\.clears), [true, false, false, false])
        XCTAssertEqual(wave.targets.count, 1)
        XCTAssertEqual(wave.drawings[0].draws.map(\.viewport.width), [202, 202, 102, 102])
        wave.size.width = 120
        wave.resize()
        XCTAssertEqual(wave.targets.count, 2)
        wave.rasterSpace = Space()
        wave.redraw()
        XCTAssertEqual(wave.targets.count, 3)
        configure(wave, ["flat": .bool(true)])
        XCTAssertEqual(wave.targets.count, 4)
        XCTAssertEqual(wave.drawings.last?.clears, true)
    }

    func testDrawingsCarryTheShapeAndItsMode() throws {
        let wave = stage()
        let bar = try XCTUnwrap(wave.drawings.last)
        XCTAssertFalse(bar.disc)
        XCTAssertEqual(bar.samples, LoomGlassWaveLayout.sampleCount)
        XCTAssertEqual(bar.parameters, LoomGlassWaveModel(crests: 3, seed: 5).parameters(width: 100, spec: wave.state.spec))
        let slot = LoomGlassWaveLayout.atlasLayout([(200, 160), (200, 160), (100, 160), (100, 160)]).slots[0][0]
        XCTAssertEqual(bar.draws[0].uniforms, LoomGlassWaveLayout.uniforms(colors: [0, 0, 1, 1, 0, 0, 1, 1], size: wave.size, slot: slot, mode: .glass, dark: false, crests: 3))
        configure(wave, ["disc": .double(40)])
        let disc = try XCTUnwrap(wave.drawings.last)
        XCTAssertTrue(disc.disc)
        XCTAssertFalse(wave.clips)
        XCTAssertEqual(disc.samples, LoomGlassDiscModel.sampleCount)
        XCTAssertEqual(disc.draws.map(\.viewport.width), [202, 202, 202, 202])
    }

    func testFramesFollowVisibilityFocusAndReduceMotion() {
        let wave = stage()
        XCTAssertTrue(wave.framesRunning)
        wave.visible = false
        XCTAssertFalse(wave.framesRunning)
        XCTAssertTrue(driver.ticks.isEmpty)
        XCTAssertNil(wave.activity)
        XCTAssertNil(wave.state.atlas)
        XCTAssertTrue(wave.pictures.isEmpty)
        let draws = wave.state.draws
        configure(wave, level: 1)
        XCTAssertEqual(wave.state.draws, draws)
        wave.visible = true
        XCTAssertTrue(wave.framesRunning)
        XCTAssertEqual(wave.state.draws, draws + 1)
        active = false
        wave.activity?()
        XCTAssertFalse(wave.framesRunning)
        active = true
        wave.activity?()
        XCTAssertTrue(wave.framesRunning)
        reduced = true
        wave.activity?()
        XCTAssertFalse(wave.framesRunning)
        wave.state.frameDriver = nil
        reduced = false
        wave.activity?()
        XCTAssertFalse(wave.framesRunning, "without a driver there are no frames")
    }

    func testADiscRunsWithoutFocusUntilItRests() {
        active = false
        let wave = stage(["disc": .double(40), "animated": .bool(false)])
        XCTAssertFalse(wave.framesRunning)
        configure(wave, level: 1, ["disc": .double(40)])
        XCTAssertTrue(wave.framesRunning)
        for _ in 0 ..< 60 { driver.tick(1.0 / 60) }
        XCTAssertEqual(wave.state.shapes.disc?.presence, 1)
        configure(wave, ["disc": .double(40), "animated": .bool(false)])
        for _ in 0 ..< 60 { driver.tick(1.0 / 60) }
        XCTAssertFalse(wave.framesRunning)
        XCTAssertTrue(driver.ticks.isEmpty)
    }

    func testAColourFadesFromWhatIsShownAndAsksForFramesOnlyMeanwhile() throws {
        let still: [String: Value] = ["animated": .bool(false)]
        func fields(_ name: String) -> [String: Value] { still.merging(colors(name)) { $1 } }
        let wave = stage(fields("red"))
        XCTAssertFalse(wave.framesRunning)
        XCTAssertEqual(wave.state.shown, [1, 0, 0, 1, 1, 0, 0, 1])
        configure(wave, fields("gray"))
        XCTAssertTrue(wave.framesRunning)
        XCTAssertEqual(wave.state.shown[0], 1)
        for _ in 0 ..< 3 { driver.tick(1) }
        XCTAssertEqual(wave.state.shown[0], 0.75, accuracy: 0.001, "a late frame counts for 50 ms")
        XCTAssertEqual(wave.state.shown[1], 0.25, accuracy: 0.001)
        XCTAssertEqual(wave.conversions, 4, "colours are converted once")
        configure(wave, fields("blue"))
        XCTAssertEqual(wave.state.shown[0], 0.75, accuracy: 0.001, "the next fade starts from the mixture")
        for _ in 0 ..< 7 { driver.tick(0.05) }
        XCTAssertEqual(wave.state.shown, [0, 0, 1, 1, 0, 0, 1, 1])
        XCTAssertFalse(wave.framesRunning)
        reduced = true
        configure(wave, fields("red"))
        XCTAssertFalse(wave.framesRunning)
        XCTAssertEqual(wave.state.shown, [1, 0, 0, 1, 1, 0, 0, 1])
    }

    func testAWaveWithoutColorsTakesTheForeground() {
        let wave = stage()
        configure(wave, foreground: .token("red"))
        for _ in 0 ..< 7 { driver.tick(0.05) }
        XCTAssertEqual(wave.state.shown, [1, 0, 0, 1, 1, 0, 0, 1])
        configure(wave, foreground: .token("red"), colors("blue"))
        for _ in 0 ..< 7 { driver.tick(0.05) }
        XCTAssertEqual(wave.state.shown, [0, 0, 1, 1, 0, 0, 1, 1])
    }

    func testARenderOfGlassDrawsThePlainWaveAndRestoresIt() throws {
        let wave = stage()
        var drawn: [Int?] = []
        let atlas = wave.state.atlas?.target
        wave.render { drawn.append(wave.plain) }
        XCTAssertEqual(drawn, [2])
        XCTAssertNil(wave.plain)
        XCTAssertEqual(wave.log, ["encode", "submit", "plain", "restore"])
        let plain = try XCTUnwrap(wave.drawings.last)
        XCTAssertEqual(plain.draws.map(\.pass), [.content])
        XCTAssertTrue(plain.clears)
        XCTAssertEqual(plain.parameters, wave.drawings[0].parameters)
        XCTAssertEqual(wave.state.atlas?.target, atlas)
        configure(wave, ["flat": .bool(true)])
        wave.log = []
        wave.render { drawn.append(wave.plain) }
        XCTAssertEqual(drawn, [2, nil])
        XCTAssertEqual(wave.log, [], "a wave without glass is drawn as it is")
    }

    func testWithoutShadersNothingIsDrawnOrRemembered() {
        let wave = Wave()
        wave.drawsShaders = false
        wave.state.frameDriver = driver
        wave.visible = true
        configure(wave)
        XCTAssertTrue(wave.targets.isEmpty)
        XCTAssertTrue(wave.state.shown.isEmpty)
        var renders = 0
        wave.render { renders += 1 }
        XCTAssertEqual(renders, 1)
    }

    func testAResetWaveStartsOver() {
        let wave = stage()
        wave.step(1.0 / 60)
        wave.log = []
        wave.reset()
        XCTAssertEqual(wave.log, ["clear", "clear", "no glass", "no stack"])
        XCTAssertTrue(driver.ticks.isEmpty)
        XCTAssertNil(wave.activity)
        XCTAssertNil(wave.state.shapes.model)
        XCTAssertNil(wave.state.frameDriver)
        XCTAssertEqual(wave.state.spec, LoomGlassWaveSpec())
        wave.log = []
        configure(wave)
        XCTAssertEqual(wave.log.first, "stack")
        XCTAssertEqual(wave.state.shapes.model?.parameters(width: 100, spec: wave.state.spec), LoomGlassWaveModel(crests: 3, seed: 5).parameters(width: 100, spec: wave.state.spec))
    }

    func testAWaveThatGoesAwayStopsItsFramesAndObservers() {
        var wave: Wave? = stage()
        weak var gone = wave
        XCTAssertEqual(driver.ticks.count, 1)
        wave = nil
        XCTAssertNil(gone)
        XCTAssertTrue(driver.ticks.isEmpty)
    }
}
