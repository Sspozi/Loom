#if os(Linux) || os(Windows)
@testable import LoomDesktop
import LoomAudio
import LoomCompiler
import XCTest

final class DocumentAudioTests: XCTestCase {
    private final class Device: LoomAudioDevice {
        weak var mixer: LoomAudioMixer?
        var isRendering = false
        var isLate = false

        func start() -> Bool {
            isRendering = !isLate
            return true
        }

        func pause() { isRendering = false }

        func loudest(within seconds: Double) -> Float {
            var loudest: Float = 0
            for _ in 0..<Int(seconds * 100) {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
                var block = [Float](repeating: 0, count: 960)
                if isRendering { mixer?.render(into: &block) }
                loudest = max(loudest, block.max() ?? 0)
            }
            return loudest
        }
    }

    private let size = CGSize(width: 200, height: 100)
    private let device = Device()

    override func setUp() {
        LoomAudio.install()
        LoomAudioMixer.makeDevice = { [device] mixer in
            device.mixer = mixer
            return device
        }
        LoomAudioEngine.shared = LoomAudioEngine(offline: false)
    }

    override func tearDown() {
        Desktop.screen = nil
        LoomAudioMixer.makeDevice = nil
    }

    private func show(_ body: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(body), title: "", size: size, state: [:])
        Desktop.screen = screen
        screen.clock.uptime = { 0 }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func tap(_ screen: Screen, at point: CGPoint) {
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 0.1)
    }

    func testATapPlaysASound() throws {
        let screen = try show("""
        import audio
        Rect().frame(width: 200, height: 100).onTap { audio.play("builtin:blip") }
        """)
        XCTAssertEqual(screen.sound?.session.activeVoices, 0)
        XCTAssertFalse(device.isRendering)
        tap(screen, at: CGPoint(x: 50, y: 50))
        XCTAssertEqual(screen.sound?.session.activeVoices, 1)
        XCTAssertTrue(device.isRendering)
    }

    func testAShortSoundIsHeardWhenTheOutputStartsLate() throws {
        device.isLate = true
        let screen = try show("""
        import audio
        Rect().frame(width: 200, height: 100).onTap { audio.play("builtin:blip") }
        """)
        tap(screen, at: CGPoint(x: 50, y: 50))
        XCTAssertEqual(device.loudest(within: 0.6), 0)
        device.isRendering = true
        XCTAssertGreaterThan(device.loudest(within: 0.6), 0.1)
        XCTAssertEqual(screen.sound?.session.activeVoices, 0)
    }

    func testTheNewRowIsHeardWhenTwoKeysArriveBetweenFrames() throws {
        let screen = try show("""
        state typed = 0
        VStack {
            KeyEntry(text: "12.5", selection: [4, 4]).id("entry").frame(width: 100, height: 40).onChange { typed = typed + 1 }
            for row in [typed] key row { Text("Row").sound("builtin:blip") }
        }
        """)
        XCTAssertTrue(screen.focus(on: "entry"))
        screen.frame(size, scale: 1, time: 0.1)
        let sound = try XCTUnwrap(screen.sound), before = sound.session.stats.plays
        for frame in 1...10 {
            screen.key("left", modifiers: 0)
            screen.key("left", modifiers: 0)
            screen.frame(size, scale: 1, time: 0.1 + Double(frame) * 0.1)
        }
        XCTAssertEqual(sound.session.stats.plays, before + 10)
    }

    func testALoopFollowsState() throws {
        let screen = try show("""
        state on = false
        Rect().frame(width: 200, height: 100).sound("builtin:engine", loop: true, playing: on, fade: 0)
        """)
        XCTAssertEqual(screen.sound?.session.activeVoices, 0)
        screen.change(0) { $0.set("on", .bool(true)) }
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertEqual(screen.sound?.session.activeVoices, 1)
    }

    func testAnotherScreenPausesTheSound() throws {
        let screen = try show("Rect().frame(width: 200, height: 100).sound(\"builtin:engine\", loop: true)")
        XCTAssertEqual(screen.sound?.session.paused, false)
        Desktop.screen = nil
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
        XCTAssertEqual(screen.sound?.session.paused, true)
    }

    func testAScrolledViewIsPlacedWhereItIsSeen() throws {
        let screen = try show("""
        ScrollView { VStack(spacing: 0) { Rect().frame(width: 200, height: 300); Rect().frame(width: 50, height: 50).id("horn") } }.frame(width: 200, height: 100)
        """)
        let horn = try XCTUnwrap(screen.element(withId: "horn"))
        let before = screen.absoluteFrame(horn)
        screen.runtime.root.forEachDescendant { if $0.kind == .scroll { $0.scrollOffset.y = 250 } }
        if screen.runtime.root.kind == .scroll { screen.runtime.root.scrollOffset.y = 250 }
        XCTAssertEqual(before.minY, 300)
        XCTAssertEqual(screen.absoluteFrame(horn).minY, 50)
    }

    func testASilentDocumentHasNoSession() throws {
        XCTAssertNil(try show("Text(\"Quiet\")").sound)
    }
}
#endif
