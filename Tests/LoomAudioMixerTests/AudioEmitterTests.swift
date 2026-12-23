import Foundation
@testable import LoomAudio
import LoomCompiler
import LoomCore
import LoomUI
import XCTest

private final class Host: LoomAudioHost {
    let runtime: LoomRuntime
    let trust = LoomTrust.app
    let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
    let sounds: LoomAudioAssetSource? = nil
    let spatialAudioSources: [LoomSpatialAudioSource] = []
    let loomIsVisible = true
    var audioPlugin: LoomAudioPlugin?

    init(_ source: String) throws {
        runtime = try LoomRuntime(document: Document(data: LoomCompiler.compile(source).encoded()), trust: .app)
        audioPlugin = LoomAudioPlugin(view: self, engine: LoomAudioEngine(offline: true, driver: LoomAudioMixer(offline: true)))
    }

    var row: Element? {
        var row: Element?
        runtime.root.forEachDescendant { if $0.style.sound != .null { row = $0 } }
        return row
    }

    func show(_ lists: [Int]...) {
        for list in lists {
            runtime.set("shown", .list(list.map { .int($0) }))
            _ = runtime.flush()
        }
        audioPlugin?.didRender()
    }

    func absoluteFrame(_ element: Element) -> CGRect { element.frame }
    func element(withId id: String) -> Element? { nil }
    func loomFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void { {} }
}

final class AudioEmitterTests: XCTestCase {
    private func host(_ sound: String) throws -> Host {
        try Host("state shown = []\nVStack { for row in shown key row { Text(\"Row\").sound(\(sound)) } }")
    }

    func testARowReplacedTwiceBeforeARenderStillPlaysItsSound() throws {
        let host = try host("\"builtin:blip\"")
        for step in 0..<20 { host.show([step * 2], [step * 2 + 1]) }
        XCTAssertEqual(host.audioPlugin?.session.stats.plays, 20)
    }

    func testALoopFollowsTheRowThatReplacedItsOwn() throws {
        let host = try host("\"builtin:hum\", loop: true, fade: 0")
        for step in 0..<20 {
            host.show([step * 2], [step * 2 + 1])
            let playing = try XCTUnwrap(host.audioPlugin).session.voices.filter(\.active)
            XCTAssertEqual(playing.count, 1)
            XCTAssertTrue(playing.first?.element === host.row)
        }
    }

    func testARowThatOnlyMovedKeepsItsSound() throws {
        for sound in ["\"builtin:blip\"", "\"builtin:hum\", loop: true, fade: 0"] {
            let host = try host(sound)
            host.show([1, 2])
            let moved = host.row
            for _ in 0..<5 { host.show([2, 1], [1, 2], [2, 1]) }
            XCTAssertFalse(host.row === moved)
            XCTAssertEqual(host.audioPlugin?.session.stats.plays, 2)
            XCTAssertEqual(host.audioPlugin?.emitters.count, 2)
        }
    }

    func testARemovedRowThatIsStillAliveGivesUpItsLoop() throws {
        let host = try host("\"builtin:hum\", loop: true, fade: 0")
        host.show([1])
        let removed = try XCTUnwrap(host.row)
        host.show([2], [3])
        let playing = try XCTUnwrap(host.audioPlugin).session.voices.filter(\.active)
        XCTAssertEqual(playing.count, 1)
        XCTAssertTrue(playing.first?.element === host.row)
        XCTAssertFalse(playing.first?.element === removed)
    }
}
