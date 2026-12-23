import Foundation
@testable import LoomCore
@testable import LoomUI
import XCTest

final class SpritePlaybackTests: XCTestCase {
    func testFieldsRecognizeKindsAndClampStrength() {
        let kinds: [LoomSpriteFieldPlan.Kind] = [.vortex, .noise, .turbulence, .radialGravity, .drag, .gravity]
        for kind in kinds {
            let plan = LoomSpriteFieldPlan(.record(["field": .string(kind.rawValue)]))
            XCTAssertEqual(plan?.kind, kind)
            XCTAssertEqual(plan?.strength, 1)
        }
        XCTAssertNil(LoomSpriteFieldPlan(.record(["field": .string("unknown")])))
        XCTAssertNil(LoomSpriteFieldPlan(.null))
        XCTAssertEqual(LoomSpriteFieldPlan(.record(["field": .string("drag"), "strength": .int(-101)]))?.strength, -100)
        XCTAssertEqual(LoomSpriteFieldPlan(.record(["field": .string("noise"), "strength": .int(101)]))?.strength, 100)
    }

    func testPlaybackResetsOnlyFiniteBurstsOnResume() {
        let paused: Value = .record(["playing": .bool(false)])
        let burst: Value = .record(["count": .double(0.5)])
        var playback = LoomSpritePlayback()
        playback.birthRate = 150

        XCTAssertNil(playback.update(burst, particleCount: 30_000, archived: false))
        XCTAssertEqual(playback.update(paused, particleCount: 30_000, archived: false), .init(reset: false, birthRate: 0))
        XCTAssertNil(playback.update(paused, particleCount: 30_000, archived: false))
        XCTAssertEqual(playback.update(burst, particleCount: 30_000, archived: false), .init(reset: true, birthRate: 150))

        XCTAssertNotNil(playback.update(paused, particleCount: 30_000, archived: false))
        XCTAssertEqual(playback.update(.null, particleCount: 30_000, archived: false), .init(reset: false, birthRate: 150))
        XCTAssertNotNil(playback.update(paused, particleCount: 30_000, archived: true))
        XCTAssertEqual(playback.update(.null, particleCount: 30_000, archived: true), .init(reset: true, birthRate: 150))
        XCTAssertNotNil(playback.update(paused, particleCount: 0, archived: true))
        XCTAssertEqual(playback.update(.null, particleCount: 0, archived: true), .init(reset: false, birthRate: 150))
    }
}

final class SpriteHostTests: XCTestCase {
    private final class Emitter: SpriteEmitter {
        var particleBirthRate: CGFloat = 500
        var particleLifetime: CGFloat = 2
        var numParticlesToEmit = 50
        var resets = 0

        func resetSimulation() { resets += 1 }
    }

    private final class Host: SpriteHost {
        var frame: CGRect
        var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
        var isHidden = false
        var isPaused = true { didSet { pauseChanges += 1 } }
        var pauseChanges = 0
        var sprite = SpriteScene()
        var emitterNode: Emitter?
        var field: LoomSpriteFieldPlan?
        var position = CGPoint.zero
        var loads: [String] = []
        var draws = 0
        var removed = false

        init(frame: CGRect) { self.frame = frame }

        func present(_ emitter: Emitter?, field: LoomSpriteFieldPlan?) {
            emitterNode = emitter
            self.field = field
        }

        func place(at point: CGPoint) { position = point }

        func removeFromSuperview() {
            XCTAssertNil(emitterNode)
            removed = true
        }

        func update(_ options: LoomRecord = [:], image: String = "", shade: CGFloat = 1) {
            configure(SpriteParticles(.record(options), image: image, foreground: nil), isDark: false, limit: SpriteLimit(particles: 300),
                      color: { _ in [shade] }, load: { name in
                loads.append(name)
                return name == "Fire.sks" ? Emitter() : nil
            }, draw: { _ in
                draws += 1
                return Emitter()
            })
        }
    }

    func testMoveResizeAndPlaybackPreserveTheSceneUntilThePaletteChanges() throws {
        let view = Host(frame: CGRect(x: 0, y: 0, width: 80, height: 80))
        var options: LoomRecord = ["field": .string("vortex"), "y": .double(0.25)]
        view.update(options)
        let first = try XCTUnwrap(view.emitterNode)
        XCTAssertEqual(view.field?.kind, .vortex)
        XCTAssertEqual(view.position, CGPoint(x: 40, y: 60))
        view.frame.size.width = 200
        view.place()
        XCTAssertEqual(view.position, CGPoint(x: 100, y: 60))
        options["x"] = .double(0.25)
        options["playing"] = .bool(false)
        view.update(options)
        XCTAssertEqual(view.position, CGPoint(x: 50, y: 60))
        XCTAssertEqual(first.particleBirthRate, 0)
        view.update(options, shade: 0.5)
        let second = try XCTUnwrap(view.emitterNode)
        XCTAssertFalse(first === second)
        XCTAssertEqual(second.particleBirthRate, 0)
        options["playing"] = .bool(true)
        view.update(options, shade: 0.5)
        XCTAssertTrue(view.emitterNode === second)
        XCTAssertEqual(second.particleBirthRate, 150)
        XCTAssertEqual(second.resets, 0)
        XCTAssertEqual(view.draws, 2)
        XCTAssertTrue(view.loads.isEmpty)
    }

    func testArchivedBurstResumesOnceAndMissingFileClearsTheScene() throws {
        let view = Host(frame: .zero)
        view.update(["playing": .bool(false)], image: "Fire.sks")
        let burst = try XCTUnwrap(view.emitterNode)
        XCTAssertEqual(burst.particleBirthRate, 0)
        view.update(image: "Fire.sks", shade: 0.5)
        view.update(image: "Fire.sks")
        XCTAssertEqual(burst.resets, 1)
        XCTAssertEqual(burst.particleBirthRate, 150)
        view.update(["field": .string("gravity")], image: "missing.sks")
        XCTAssertNil(view.emitterNode)
        XCTAssertNil(view.field)
        XCTAssertEqual(view.loads, ["Fire.sks", "missing.sks"])
        XCTAssertEqual(view.draws, 0)
    }

    func testPauseFollowsWindowVisibilityHiddenStateAndSize() {
        let view = Host(frame: .zero)
        view.refreshPause(visible: true)
        XCTAssertTrue(view.isPaused)
        view.frame.size = CGSize(width: 20, height: 10)
        view.refreshPause(visible: true)
        view.refreshPause(visible: true)
        XCTAssertFalse(view.isPaused)
        view.isHidden = true
        view.refreshPause(visible: true)
        XCTAssertTrue(view.isPaused)
        view.isHidden = false
        view.refreshPause(visible: false)
        XCTAssertTrue(view.isPaused)
        XCTAssertEqual(view.pauseChanges, 2)
    }

    func testHostsAreReusedAndDetachedWhenHiddenCulledOrRemoved() throws {
        let elements = (0..<3).map { Element(node: Int32($0), kind: .particles, scope: .empty) }
        let sprites = Dictionary(uniqueKeysWithValues: elements.map { (ObjectIdentifier($0), $0) })
        var views: [ObjectIdentifier: Host] = [:]
        var attached = 0
        var rect = CGRect(x: 5, y: 4, width: 100, height: 80)
        func sync(_ inputs: [ObjectIdentifier: Element], culled: Element? = nil) {
            Host.sync(inputs, in: &views, frame: { $0 === culled ? nil : rect }, attach: { _ in attached += 1 }) { view, _ in view.update() }
        }
        sync(sprites)
        let hosts = try elements.map { try XCTUnwrap(views[ObjectIdentifier($0)]) }
        elements[0].updateStyle { $0.hidden = true }
        rect.size.width = 120
        sync(sprites, culled: elements[1])
        XCTAssertTrue(hosts[0].removed)
        XCTAssertTrue(hosts[1].removed)
        XCTAssertEqual(views.count, 1)
        XCTAssertTrue(views.values.first === hosts[2])
        XCTAssertEqual(hosts[2].frame, rect)
        XCTAssertEqual(hosts[2].draws, 1)
        XCTAssertEqual(attached, 3)
        sync([:])
        XCTAssertTrue(views.isEmpty)
        XCTAssertTrue(hosts[2].removed)
    }
}
