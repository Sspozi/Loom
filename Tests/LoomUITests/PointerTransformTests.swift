#if DEBUG || LOOM_TEST_CLOCK
import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class PointerTransformTests: XCTestCase {
    @MainActor func testInputCompositionAndReturnWithoutLayout() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Tests animated pointer motion") }
        let source = """
        state offset = 5
        state active = true
        ZStack {
            Rect().fill("blue").frame(width: 100, height: 64)
                .pointerTransform(reference: "tile", pitch: 6, yaw: 6, perspective: 800, translateZ: 3, scale: 1.03)
                .transform(matrix: [1,0,0,1,offset,0]).id("face")
            Text("Title").pointerTransform(active ? ["reference": "tile", "parallaxX": 4, "parallaxY": 4, "returnSpring": 0] : null).id("title")
        }.frame(width: 100, height: 64).id("tile")
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 100, height: 64), trust: .app, rendersInitially: false)
        let clock = try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 120))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let face = try XCTUnwrap(view.element(id: "face")?.renderObject as? LoomLayer)
        let title = try XCTUnwrap(view.element(id: "title")?.renderObject as? LoomLayer)
        let metrics = view.metrics
        let timestamp = clock.time
        let move = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: view.convert(CGPoint(x: 75, y: 48), to: nil), modifierFlags: [], timestamp: timestamp, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        view.mouseMoved(with: move)
        XCTAssertEqual(view.frameClock?.subscriberCount, 1)
        for _ in 0..<240 { clock.advance() }
        XCTAssertEqual(view.frameClock?.subscriberCount, 0)
        XCTAssertEqual(view.metrics.measures, metrics.measures)
        XCTAssertEqual(view.metrics.evaluations, metrics.evaluations)
        XCTAssertEqual(title.transform.m41, 2, accuracy: 0.001)
        XCTAssertEqual(title.transform.m42, 2, accuracy: 0.001)
        var pose = CATransform3DIdentity
        pose.m34 = -1.0 / 800
        pose = CATransform3DRotate(pose, -3 * .pi / 180, 1, 0, 0)
        pose = CATransform3DRotate(pose, 3 * .pi / 180, 0, 1, 0)
        pose = CATransform3DTranslate(pose, 0, 0, 3)
        pose = CATransform3DScale(pose, 1.03, 1.03, 1)
        XCTAssertTrue(CATransform3DEqualToTransform(face.transform, CATransform3DConcat(pose, CATransform3DMakeTranslation(5, 0, 0))))
        view.runtime.set("offset", .int(12))
        view.runtime.set("active", .bool(false))
        view.updateNow()
        XCTAssertTrue(CATransform3DEqualToTransform(face.transform, CATransform3DConcat(pose, CATransform3DMakeTranslation(12, 0, 0))))
        XCTAssertTrue(CATransform3DIsIdentity(title.transform))
        view.mouseExited(with: move)
        clock.advance()
        XCTAssertNotEqual(face.transform.m34, 0)
        for _ in 0..<240 { clock.advance() }
        XCTAssertEqual(view.frameClock?.subscriberCount, 0)
        XCTAssertTrue(CATransform3DEqualToTransform(face.transform, CATransform3DMakeTranslation(12, 0, 0)))
    }

    @MainActor func testAWindowDeallocatedUnderARunningClockIsNotObservedAgain() throws {
        LoomFrameClock.assumeVisible = true
        defer { LoomFrameClock.assumeVisible = false }
        let view = LoomView(document: try LoomCompiler.compile("""
        import time
        state clock = 0 from time.frame(0, nil, true, true)
        ZStack {
            Rect().fill("blue").frame(width: 100, height: 64).pointerTransform(reference: "tile", pitch: 6, yaw: 6, perspective: 800, returnSpring: 0).id("face")
            Rect().fill("red").frame(width: clock > 0 ? 10 : 11, height: 10)
        }.frame(width: 200, height: 120).id("tile")
        """), frame: NSRect(x: 0, y: 0, width: 200, height: 120), trust: .app, rendersInitially: false)
        weak var gone: NSWindow?
        try autoreleasepool {
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            view.updateNow()
            gone = window
            view.renderer.pointerTransforms?.move(to: CGPoint(x: 150, y: 30))
            let clock = try XCTUnwrap(view.frameClock)
            XCTAssertTrue(clock.isRunning)
            XCTAssertGreaterThanOrEqual(clock.subscriberCount, 2, "the pointer transform and the frame time")
        }
        XCTAssertNil(gone)
        XCTAssertNil(view.window)
        XCTAssertFalse(view.frameClockRunning)
        let next = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        next.isReleasedWhenClosed = false
        next.contentView = view
        XCTAssertTrue(view.frameClockRunning, "the clock runs again in the next window")
        next.contentView = nil
        XCTAssertFalse(view.frameClockRunning)
    }

    @MainActor private func stage(_ body: String, state: String = "") throws -> (LoomView, LoomTestAnimationClock) {
        let source = "state sway = 0.0\nstate selected = false\nstate still = false\n\(state)ZStack { \(body) }.frame(width: 100, height: 64).id(\"tile\")"
        let view = LoomView(document: try Document(data: LoomCompiler.compile(source).encoded()), frame: CGRect(x: 0, y: 0, width: 100, height: 64), trust: .app, rendersInitially: false)
        let clock = try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 120))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        addTeardownBlock { window.close() }
        return (view, clock)
    }

    @MainActor private func point(_ view: LoomView, _ clock: LoomTestAnimationClock, _ p: CGPoint) throws {
        let timestamp = clock.time
        view.mouseMoved(with: try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: view.convert(p, to: nil), modifierFlags: [], timestamp: timestamp, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)))
    }

    private func set(_ view: LoomView, _ name: String, _ value: Value) {
        view.runtime.set(name, value)
        view.updateNow()
    }

    private let controlled = """
    Rect().fill("blue").frame(width: 100, height: 64).pointerTransform(reference: "tile", pitch: 6, yaw: 6, perspective: 800, returnSpring: 0, roll: sway, suspended: selected, frozen: still).id("face")
    """

    @MainActor func testStateRollEqualsTheHostRoll() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Tests animated pointer motion") }
        let (view, clock) = try stage(controlled)
        let (host, hostClock) = try stage(controlled)
        let face = try XCTUnwrap(view.element(id: "face")?.renderObject as? LoomLayer), other = try XCTUnwrap(host.element(id: "face")?.renderObject as? LoomLayer)
        let binding = try XCTUnwrap(face.surface?.pointer)
        XCTAssertTrue(CATransform3DIsIdentity(face.transform))
        set(view, "sway", 0.2)
        host.setPointerRoll(0.2, reference: "tile")
        XCTAssertFalse(CATransform3DIsIdentity(face.transform))
        XCTAssertTrue(CATransform3DEqualToTransform(face.transform, other.transform))
        XCTAssertEqual(view.pointerState(of: "face")?.roll ?? 0, 0.2, accuracy: 1e-9)
        try point(view, clock, CGPoint(x: 75, y: 48))
        try point(host, hostClock, CGPoint(x: 75, y: 48))
        for i in 0..<240 {
            if i == 10 {
                set(view, "sway", -0.1)
                host.setPointerRoll(-0.1, reference: "tile")
            }
            clock.advance()
            hostClock.advance()
        }
        XCTAssertTrue(CATransform3DEqualToTransform(face.transform, other.transform))
        XCTAssertTrue(face.surface?.pointer === binding, "a new roll keeps the binding")
        view.setPointerRoll(0.3, reference: "tile")
        XCTAssertEqual(view.pointerState(of: "face")?.roll ?? 0, 0.2, accuracy: 1e-9, "both rolls add up")
    }

    @MainActor func testSuspendedReturnsToRestAndIgnoresThePointerUntilItIsSetBack() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Tests animated pointer motion") }
        let (view, clock) = try stage(controlled)
        let face = try XCTUnwrap(view.element(id: "face")?.renderObject as? LoomLayer)
        try point(view, clock, CGPoint(x: 75, y: 48))
        for _ in 0..<240 { clock.advance() }
        let tilted = face.transform
        XCTAssertFalse(CATransform3DIsIdentity(tilted))
        set(view, "selected", true)
        XCTAssertTrue(CATransform3DEqualToTransform(face.transform, tilted), "it leaves from where it was")
        XCTAssertEqual(view.frameClock?.subscriberCount, 1)
        for _ in 0..<400 { clock.advance() }
        XCTAssertTrue(CATransform3DIsIdentity(face.transform))
        XCTAssertEqual(view.frameClock?.subscriberCount, 0)
        try point(view, clock, CGPoint(x: 20, y: 10))
        XCTAssertEqual(view.frameClock?.subscriberCount, 0)
        try point(view, clock, CGPoint(x: 75, y: 48))
        set(view, "selected", false)
        for _ in 0..<240 { clock.advance() }
        XCTAssertTrue(CATransform3DEqualToTransform(face.transform, tilted))
    }

    @MainActor func testFrozenHoldsThePoseWithoutFramesAndThenMovesToTheLatestPointer() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Tests animated pointer motion") }
        let (view, clock) = try stage(controlled)
        let face = try XCTUnwrap(view.element(id: "face")?.renderObject as? LoomLayer)
        try point(view, clock, CGPoint(x: 75, y: 48))
        for _ in 0..<4 { clock.advance() }
        let held = face.transform
        XCTAssertFalse(CATransform3DIsIdentity(held))
        set(view, "still", true)
        clock.advance()
        XCTAssertEqual(view.frameClock?.subscriberCount, 0)
        try point(view, clock, CGPoint(x: 25, y: 16))
        for _ in 0..<60 { clock.advance() }
        XCTAssertTrue(CATransform3DEqualToTransform(face.transform, held))
        set(view, "still", false)
        for _ in 0..<240 { clock.advance() }
        XCTAssertLessThan(view.pointerState(of: "face")?.x ?? 0, -0.49)
    }

    @MainActor func testASpecificationWithoutControlsIsUsedAsWritten() throws {
        let value: Value = ["reference": "tile", "pitch": 6, "yaw": 6]
        let split = LoomPointerTransformControls.split(value)
        XCTAssertEqual(split.specification, value)
        XCTAssertEqual(split.controls, LoomPointerTransformControls())
        let controlled = LoomPointerTransformControls.split(["reference": "tile", "roll": 9, "suspended": true, "frozen": false])
        XCTAssertEqual(controlled.specification, ["reference": "tile"])
        XCTAssertEqual(controlled.controls, LoomPointerTransformControls(roll: .pi, suspended: true, frozen: false))
    }

    private func project(_ point: CGPoint, _ m: CATransform3D) -> CGPoint {
        let w = point.x * m.m14 + point.y * m.m24 + m.m44
        return CGPoint(x: (point.x * m.m11 + point.y * m.m21 + m.m41) / w, y: (point.x * m.m12 + point.y * m.m22 + m.m42) / w)
    }

    private func cornerAnchored(pitch: CGFloat, yaw: CGFloat, strength: CGFloat, size: CGSize, thickness: CGFloat, fit: Bool) -> (face: CATransform3D, edge: CATransform3D, shift: CGPoint) {
        var transform = CATransform3DMakeTranslation(size.width / 2, size.height / 2, 0)
        transform.m34 = -strength / 800
        transform = CATransform3DRotate(transform, pitch, 1, 0, 0)
        transform = CATransform3DRotate(transform, yaw, 0, 1, 0)
        transform = CATransform3DTranslate(transform, -size.width / 2, -size.height / 2, 0)
        var rotation = CATransform3DRotate(CATransform3DIdentity, pitch, 1, 0, 0)
        rotation = CATransform3DRotate(rotation, yaw, 0, 1, 0)
        let shift = CGPoint(x: -thickness * rotation.m31, y: -thickness * rotation.m32)
        let anchor = CGPoint(x: size.width / 2, y: size.height / 2)
        var reach: CGFloat = 0
        for corner in [CGPoint.zero, CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height)] {
            let x = project(corner, transform).x - anchor.x
            reach = max(reach, max(abs(x), abs(x + shift.x)))
        }
        let scale = fit && reach > anchor.x ? anchor.x / reach : 1
        var fitting = CATransform3DMakeTranslation(-anchor.x, -anchor.y, 0)
        fitting = CATransform3DConcat(fitting, CATransform3DMakeScale(scale, scale, 1))
        fitting = CATransform3DConcat(fitting, CATransform3DMakeTranslation(anchor.x, anchor.y, 0))
        let face = CATransform3DConcat(transform, fitting)
        return (face, CATransform3DConcat(face, CATransform3DMakeTranslation(shift.x * scale, shift.y * scale, 0)), shift)
    }

    @MainActor func testCornerOriginFitAndThicknessMatchCornerAnchoredProjection() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Tests animated pointer motion") }
        let size = CGSize(width: 360, height: 214)
        let thickness = 9 * size.width / 370
        let source = """
        ZStack {
            Rect().fill("blue").fillWidth().fillHeight()
                .pointerTransform(reference: "card", pitch: 6.5, yaw: 6.5, perspective: 800, origin: [0, 0], fit: true, thickness: \(thickness), shift: true, shiftOpacity: 0.35, returnSpring: 0).id("edge")
            Rect().fill("red").fillWidth().fillHeight()
                .pointerTransform(reference: "card", pitch: 6.5, yaw: 6.5, perspective: 800, origin: [0, 0], fit: true, thickness: \(thickness), returnSpring: 0).id("face")
        }.frame(width: \(size.width), height: \(size.height)).id("card")
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: document, frame: CGRect(origin: .zero, size: size), trust: .app, rendersInitially: false)
        let clock = try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 120))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let face = try XCTUnwrap(view.element(id: "face")?.renderObject as? LoomLayer)
        let edge = try XCTUnwrap(view.element(id: "edge")?.renderObject as? LoomLayer)
        XCTAssertEqual(edge.opacity, 0)
        view.renderer.pointerTransforms?.move(to: CGPoint(x: 340, y: 20))
        for frame in 0..<90 {
            clock.advance()
            guard frame % 15 == 14 else { continue }
            let state = try XCTUnwrap(view.pointerState(of: "face"))
            XCTAssertEqual(state.pitch, -6.5 * .pi / 180 * state.y, accuracy: 1e-12)
            let reference = cornerAnchored(pitch: state.pitch, yaw: state.yaw, strength: state.hover, size: size, thickness: thickness, fit: true)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            for point in [CGPoint.zero, CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height), CGPoint(x: 90, y: 40)] {
                let expectedFace = project(point, reference.face)
                let loomFace = project(CGPoint(x: point.x - center.x, y: point.y - center.y), face.transform)
                XCTAssertEqual(loomFace.x + center.x, expectedFace.x, accuracy: 1e-9)
                XCTAssertEqual(loomFace.y + center.y, expectedFace.y, accuracy: 1e-9)
                let expectedEdge = project(point, reference.edge)
                let loomEdge = project(CGPoint(x: point.x - center.x, y: point.y - center.y), edge.transform)
                XCTAssertEqual(loomEdge.x + center.x, expectedEdge.x, accuracy: 1e-9)
                XCTAssertEqual(loomEdge.y + center.y, expectedEdge.y, accuracy: 1e-9)
            }
            XCTAssertEqual(edge.opacity, hypot(reference.shift.x, reference.shift.y) * edge.contentsScale > 0.35 ? 1 : 0)
        }
        let corner = project(CGPoint(x: -size.width / 2, y: -size.height / 2), face.transform)
        XCTAssertGreaterThan(abs(corner.x + size.width / 2) + abs(corner.y + size.height / 2), 0.5)
        view.setPointerRoll(0.04, reference: "card")
        let rolled = try XCTUnwrap(view.pointerState(of: "face"))
        XCTAssertEqual(rolled.roll, 0.04)
        XCTAssertEqual(rolled.yaw, 6.5 * .pi / 180 * rolled.x + 0.04, accuracy: 1e-12)
        view.renderer.pointerTransforms?.move(to: nil)
        for _ in 0..<600 { clock.advance() }
        let resting = try XCTUnwrap(view.pointerState(of: "face"))
        XCTAssertEqual(resting.hover, 0)
        let expected = cornerAnchored(pitch: 0, yaw: 0.04, strength: 1, size: size, thickness: thickness, fit: true)
        let loom = project(CGPoint(x: size.width / 2, y: -size.height / 2), face.transform)
        let native = project(CGPoint(x: size.width, y: 0), expected.face)
        XCTAssertEqual(loom.x + size.width / 2, native.x, accuracy: 1e-9)
        XCTAssertEqual(loom.y + size.height / 2, native.y, accuracy: 1e-9)
        view.setPointerRoll(0, reference: "card")
        XCTAssertTrue(CATransform3DIsIdentity(face.transform))
        XCTAssertEqual(edge.opacity, 0)
    }

    @MainActor func testRawRotationAndRollReachTheShaderArgument() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Tests animated pointer motion") }
        let source = """
        ZStack {
            Rect().fill("blue").frame(width: 100, height: 100)
                .pointerTransform(reference: "card", rotate: 60, raw: true, returnSpring: 0, shaderArgument: 0)
                .shader("identity", [0, 0, 0, 0]).transform(matrix: [1, 0, 0, 1.65, 0, 0]).id("shine")
        }.frame(width: 200, height: 100).id("card")
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 200, height: 100), trust: .app, rendersInitially: false)
        let clock = try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 120))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let shine = try XCTUnwrap(view.element(id: "shine")?.renderObject as? LoomLayer)
        view.renderer.pointerTransforms?.move(to: CGPoint(x: 150, y: 25))
        for _ in 0..<12 { clock.advance() }
        let state = try XCTUnwrap(view.pointerState(of: "shine"))
        XCTAssertLessThan(state.hover, 1)
        let rawX = state.hover > 0 ? state.x / state.hover : 0
        let expected = CATransform3DConcat(CATransform3DMakeRotation(60 * .pi / 180 * rawX, 0, 0, 1), CATransform3DMakeScale(1, 1.65, 1))
        XCTAssertTrue(CATransform3DEqualToTransform(shine.transform, expected))
        view.setPointerRoll(0.02, reference: "card")
        XCTAssertEqual(try XCTUnwrap(shine.shader).args[3], 0, accuracy: 1e-6)
        clock.advance()
        let rolled = try XCTUnwrap(view.pointerState(of: "shine"))
        let arguments = try XCTUnwrap(shine.shader).args
        XCTAssertEqual(arguments[0], Float(rolled.hover > 0 ? rolled.x / rolled.hover : 0), accuracy: 1e-6)
        XCTAssertEqual(arguments[2], Float(rolled.hover), accuracy: 1e-6)
        XCTAssertEqual(arguments[3], 0.02, accuracy: 1e-6)
    }

    @MainActor func testColorTableFollowsThePointerAndSurvivesADocumentUpdate() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Tests animated pointer motion") }
        let source = """
        state fade = 1
        state table = true
        ZStack {
            Rect().fillWidth().fillHeight().opacity(fade)
                .pointerTransform(reference: "card", raw: true, returnSpring: 0, colors: table ? ["#000000", "#808080", "#FFFFFF"] : [], colorAxis: 1).id("shine")
        }.fillWidth().fillHeight().id("card")
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 200, height: 100), trust: .app, rendersInitially: false)
        let clock = try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 120))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let shine = try XCTUnwrap(view.element(id: "shine")?.renderObject as? LoomLayer)
        func gray() -> CGFloat? {
            guard let color = shine.backgroundColor?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil), let components = color.components, components.count >= 3 else { return nil }
            XCTAssertEqual(components[0], components[1], accuracy: 0.01)
            return components[0]
        }
        XCTAssertEqual(try XCTUnwrap(gray()), 128.0 / 255.0, accuracy: 0.01)
        let driver = try XCTUnwrap(view.renderer.pointerTransforms)
        driver.move(to: CGPoint(x: 100, y: 95))
        for _ in 0..<240 { clock.advance() }
        let near = try XCTUnwrap(gray())
        XCTAssertTrue(near < 0.01 || near > 0.99)
        driver.move(to: CGPoint(x: 100, y: 5))
        for _ in 0..<240 { clock.advance() }
        let far = try XCTUnwrap(gray())
        XCTAssertEqual(far, 1 - near, accuracy: 0.01)
        view.runtime.set("fade", .double(0.5))
        view.updateNow()
        XCTAssertEqual(shine.opacity, 0.5)
        XCTAssertEqual(try XCTUnwrap(gray()), far, accuracy: 0.01)
        view.setFrameSize(NSSize(width: 160, height: 80))
        view.updateNow()
        XCTAssertEqual(shine.bounds.size, CGSize(width: 160, height: 80))
        XCTAssertEqual(try XCTUnwrap(gray()), far, accuracy: 0.01)
        view.runtime.set("table", .bool(false))
        view.updateNow()
        XCTAssertNil(shine.backgroundColor)
    }

    @MainActor func testRemovingAPointerPaletteRestoresThemedShapeForeground() throws {
        let source = """
        state active = true
        state colored = true
        Rect().frame(width: 80, height: 40).foreground("baseInk")
            .pointerTransform(active ? ["colors": colored ? ["pointerInk"] : []] : ["reference": "missing"])
            .id("shape")
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let pointerInk = LoomTheme.rgb(0xc01020)
        let baseA = LoomTheme.rgb(0x102030)
        let baseB = LoomTheme.rgb(0x305070)
        var themeA = LoomTheme.light
        themeA.colors["baseInk"] = baseA
        themeA.colors["pointerInk"] = pointerInk
        var themeB = themeA
        themeB.colors["baseInk"] = baseB
        themeB.colors["pointerInk"] = nil
        let view = LoomView(document: document, theme: themeA, frame: NSRect(x: 0, y: 0, width: 80, height: 40), trust: .app)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.updateNow()

        let element = try XCTUnwrap(view.element(id: "shape"))
        let layer = try XCTUnwrap(element.renderObject as? LoomLayer)
        XCTAssertNil(element.style.background)
        XCTAssertEqual(element.style.foreground, .token("baseInk"))
        XCTAssertEqual(layer.backgroundColor, pointerInk)

        let binding = try XCTUnwrap(layer.surface?.pointer)
        let previousRecolors = view.themeStats.recolored
        view.theme = themeB
        XCTAssertEqual(view.themeStats.recolored, previousRecolors + 1)
        XCTAssertTrue(layer.surface?.pointer === binding)
        XCTAssertEqual(layer.backgroundColor, baseB)

        view.theme = themeA
        XCTAssertEqual(layer.backgroundColor, pointerInk)
        view.runtime.set("colored", .bool(false))
        view.updateNow()
        XCTAssertNotNil(layer.surface?.pointer)
        XCTAssertEqual(layer.backgroundColor, baseA)

        view.runtime.set("colored", .bool(true))
        view.updateNow()
        XCTAssertEqual(layer.backgroundColor, pointerInk)
        view.runtime.set("active", .bool(false))
        view.updateNow()
        XCTAssertNil(layer.surface?.pointer)
        XCTAssertEqual(layer.backgroundColor, baseA)
    }

    @MainActor func testRemovingAPointerPalettePreservesThemedDefaultsAndShaderBackground() throws {
        let source = """
        state name = ""
        VStack {
            Divider().pointerTransform(colors: ["pointerInk"]).id("separator")
            Divider().foreground("separatorInk").pointerTransform(colors: ["pointerInk"]).id("styled-separator")
            TextField("Name", text: $name).pointerTransform(colors: ["pointerInk"]).id("field")
            Rect().frame(width: 80, height: 20).pointerTransform(colors: ["pointerInk"]).id("shaded")
            Rect().frame(width: 80, height: 20).pointerTransform(colors: ["pointerInk"]).id("inherited")
        }.frame(width: 120, height: 120)
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let paletteInk = LoomTheme.rgb(0xc01020)
        let separator = LoomTheme.rgb(0x102030)
        let styledSeparator = LoomTheme.rgb(0x204060)
        let field = LoomTheme.rgb(0x305070)
        let shaded = LoomTheme.rgb(0x2050a0)
        var themeA = LoomTheme.light
        themeA.colors["pointerInk"] = paletteInk
        themeA.colors["separatorInk"] = styledSeparator
        var themeB = themeA
        themeB.colors["pointerInk"] = nil
        themeB.colors["separator"] = separator
        themeB.colors["surface"] = field
        let view = LoomView(document: document, theme: themeA, frame: NSRect(x: 0, y: 0, width: 120, height: 120), trust: .app)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.updateNow()

        func layer(_ id: String) throws -> LoomLayer {
            try XCTUnwrap(view.element(id: id)?.renderObject as? LoomLayer)
        }
        let dividerLayer = try layer("separator")
        let styledDividerLayer = try layer("styled-separator")
        let fieldLayer = try layer("field")
        let shadedLayer = try layer("shaded")
        let inheritedLayer = try layer("inherited")
        for layer in [dividerLayer, styledDividerLayer, fieldLayer, shadedLayer, inheritedLayer] {
            XCTAssertTrue(layer.surface?.pointer?.hasColors == true)
        }
        let shader = shadedLayer.beginShading()
        shader.background = shaded
        defer { shadedLayer.endShading() }
        let inheritedShader = inheritedLayer.beginShading()
        XCTAssertEqual(inheritedShader.background, paletteInk)
        defer { inheritedLayer.endShading() }

        let previousRecolors = view.themeStats.recolored
        view.theme = themeB
        XCTAssertEqual(view.themeStats.recolored, previousRecolors + 1)
        for layer in [dividerLayer, styledDividerLayer, fieldLayer, shadedLayer, inheritedLayer] {
            XCTAssertTrue(layer.surface?.pointer?.hasColors == false)
        }
        XCTAssertEqual(dividerLayer.backgroundColor, separator)
        XCTAssertEqual(styledDividerLayer.backgroundColor, styledSeparator)
        XCTAssertEqual(fieldLayer.backgroundColor, field)
        XCTAssertEqual(shader.background, shaded)
        XCTAssertNil(inheritedShader.background)
    }

    @MainActor func testShaderFpsCapsArgumentWritesAndWritesTheSettledPose() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Tests animated pointer motion") }
        let source = """
        ZStack {
            Rect().fill("blue").frame(width: 100, height: 100)
                .pointerTransform(reference: "card", returnSpring: 0, shaderArgument: 0)
                .shader("identity", [0, 0, 0, 0]).id("every")
            Rect().fill("blue").frame(width: 100, height: 100)
                .pointerTransform(reference: "card", returnSpring: 0, shaderArgument: 0, shaderFps: 60)
                .shader("identity", [0, 0, 0, 0]).id("capped")
        }.frame(width: 200, height: 100).id("card")
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 200, height: 100), trust: .app, rendersInitially: false)
        let clock = try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 120))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let every = try XCTUnwrap(try XCTUnwrap(view.element(id: "every")?.renderObject as? LoomLayer).shader)
        let capped = try XCTUnwrap(try XCTUnwrap(view.element(id: "capped")?.renderObject as? LoomLayer).shader)
        view.renderer.pointerTransforms?.move(to: CGPoint(x: 170, y: 20))
        var everyWrites = 0
        var cappedWrites = 0
        var lastEvery = Array(every.args[0..<4])
        var lastCapped = Array(capped.args[0..<4])
        for _ in 0..<60 {
            clock.advance()
            let nowEvery = Array(every.args[0..<4])
            let nowCapped = Array(capped.args[0..<4])
            if nowEvery != lastEvery { everyWrites += 1 }
            if nowCapped != lastCapped { cappedWrites += 1 }
            lastEvery = nowEvery
            lastCapped = nowCapped
        }
        XCTAssertGreaterThanOrEqual(everyWrites, 58)
        XCTAssertGreaterThanOrEqual(cappedWrites, 28)
        XCTAssertLessThanOrEqual(cappedWrites, 31)
        for _ in 0..<1200 { clock.advance() }
        let settled = try XCTUnwrap(view.pointerState(of: "capped"))
        XCTAssertEqual(settled.hover, 1)
        XCTAssertEqual(capped.args[0], Float(settled.x), accuracy: 1e-6)
        XCTAssertEqual(capped.args[1], Float(settled.y), accuracy: 1e-6)
        XCTAssertEqual(Array(capped.args[0..<4]), Array(every.args[0..<4]))
    }

    @MainActor func testARollWhileThePointerMovesWaitsForTheNextFrameAndKeepsTheShaderCap() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Tests animated pointer motion") }
        let source = """
        ZStack {
            Rect().fill("blue").frame(width: 100, height: 100)
                .pointerTransform(reference: "card", pitch: 10, yaw: 10, returnSpring: 0, shaderArgument: 0, shaderFps: 60)
                .shader("identity", [0, 0, 0, 0]).id("capped")
        }.frame(width: 200, height: 100).id("card")
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 200, height: 100), trust: .app, rendersInitially: false)
        let clock = try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 120))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let layer = try XCTUnwrap(view.element(id: "capped")?.renderObject as? LoomLayer)
        let shader = try XCTUnwrap(layer.shader)
        var notifications = 0
        let stopObserving = view.observePointer { notifications += 1 }
        defer { stopObserving() }
        view.renderer.pointerTransforms?.move(to: CGPoint(x: 170, y: 20))
        clock.advance()
        var writes = 0
        var last = Array(shader.args[0..<4])
        notifications = 0
        for frame in 0..<60 {
            let roll = 0.2 * sin(Double(frame) / 10)
            view.setPointerRoll(roll, reference: "card")
            XCTAssertEqual(notifications, frame)
            clock.advance()
            XCTAssertEqual(notifications, frame + 1)
            XCTAssertEqual(try XCTUnwrap(view.pointerState(of: "capped")).roll, roll, accuracy: 1e-9)
            let now = Array(shader.args[0..<4])
            if now != last { writes += 1 }
            last = now
        }
        XCTAssertGreaterThanOrEqual(writes, 28)
        XCTAssertLessThanOrEqual(writes, 31)
        let transform = layer.transform
        view.setPointerRoll(0.3, reference: "card")
        XCTAssertTrue(CATransform3DEqualToTransform(layer.transform, transform))
        clock.advance()
        XCTAssertFalse(CATransform3DEqualToTransform(layer.transform, transform))
        for _ in 0..<1200 { clock.advance() }
        XCTAssertEqual(shader.args[3], 0.3, accuracy: 1e-6)
        view.setPointerRoll(-0.3, reference: "card")
        XCTAssertEqual(shader.args[3], -0.3, accuracy: 1e-6)
    }

    @MainActor func testPointerArgumentReachesAShaderPassSlot() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Tests animated pointer motion") }
        let source = """
        state level = 0.5
        ZStack {
            MetalView("identity", passes: [["shader": "identity", "args": [[level, 0, 0, 0], [0, 0, 0, 0]], "pointer": 1]])
                .frame(width: 100, height: 100)
                .pointerTransform(reference: "card", raw: true, returnSpring: 0, shaderArgument: 0).id("bevel")
        }.frame(width: 200, height: 100).id("card")
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 200, height: 100), trust: .app, rendersInitially: false)
        let clock = try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 120))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let bevel = try XCTUnwrap(view.element(id: "bevel")?.renderObject as? LoomLayer)
        view.renderer.pointerTransforms?.move(to: CGPoint(x: 150, y: 25))
        for _ in 0..<12 { clock.advance() }
        let state = try XCTUnwrap(view.pointerState(of: "bevel"))
        let rawX = state.hover > 0 ? state.x / state.hover : 0
        let pass = try XCTUnwrap(bevel.shader?.passes.first)
        XCTAssertEqual(pass.args[0], 0.5)
        XCTAssertEqual(pass.args[4], Float(rawX), accuracy: 1e-6)
        XCTAssertEqual(pass.args[6], Float(state.hover), accuracy: 1e-6)
        view.runtime.set("level", .double(0.25))
        view.updateNow()
        let updated = try XCTUnwrap(bevel.shader?.passes.first)
        XCTAssertEqual(updated.args[0], 0.25)
        XCTAssertEqual(updated.args[4], Float(rawX), accuracy: 1e-6)
        view.setPointerRoll(0.03, reference: "card")
        clock.advance()
        XCTAssertEqual(try XCTUnwrap(bevel.shader?.passes.first).args[7], 0.03, accuracy: 1e-6)
    }

    @MainActor func testNativeViewFollowsAncestorPointerTransform() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Tests animated pointer motion") }
        final class Probe: LoomNativeControl {
            let view = NSView()
            var followsAncestorTransforms: Bool { true }
            func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
        }
        let probe = Probe()
        let source = """
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ZStack { Rect().fill("blue").frame(width: 30, height: 20).id("twin") }.frame(width: 30, height: 20)
                    .offset(x: 40, y: 30).pointerTransform(reference: "card", parallaxX: 4, parallaxY: 4, returnSpring: 0)
                ZStack { Media("probe").frame(width: 30, height: 20) }.frame(width: 30, height: 20)
                    .offset(x: 40, y: 30).pointerTransform(reference: "card", parallaxX: 4, parallaxY: 4, returnSpring: 0)
            }.frame(width: 200, height: 120)
                .pointerTransform(reference: "card", pitch: 6.5, yaw: 6.5, perspective: 800, origin: [0, 0], returnSpring: 0)
                .transform(matrix: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, -0.0005, 0, 0, 0, 1]).id("face")
        }.frame(width: 200, height: 120).id("card")
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 200, height: 120), trust: .app, rendersInitially: false)
        view.media = { element, _ in element.style.image == "probe" ? probe : nil }
        let clock = try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 120))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.renderer.pointerTransforms?.move(to: CGPoint(x: 180, y: 10))
        for _ in 0..<60 { clock.advance() }
        let probeLayer = try XCTUnwrap(probe.view.layer)
        let viewLayer = try XCTUnwrap(view.layer)
        XCTAssertFalse(CATransform3DIsIdentity(probeLayer.transform))
        XCTAssertNotEqual(view.ancestorTransform(of: try XCTUnwrap(view.element(id: "face"))).m43, 0)
        XCTAssertEqual(probeLayer.transform.m13, 0)
        XCTAssertEqual(probeLayer.transform.m23, 0)
        XCTAssertEqual(probeLayer.transform.m33, 1)
        XCTAssertEqual(probeLayer.transform.m43, 0)
        let face = try XCTUnwrap(view.element(id: "face"))
        let total = CATransform3D(view.ancestorTransform(of: try XCTUnwrap(view.element(id: "twin"))))
        XCTAssertFalse(CATransform3DEqualToTransform(total, CATransform3D(view.ancestorTransform(of: face))))
        let twinFrame = view.unposedFrameInRoot(try XCTUnwrap(view.element(id: "twin")))
        for corner in [CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 0), CGPoint(x: 0, y: 20), CGPoint(x: 30, y: 20)] {
            let native = viewLayer.convert(view.isFlipped == probe.view.isFlipped ? corner : CGPoint(x: corner.x, y: 20 - corner.y), from: probeLayer)
            let expected = project(CGPoint(x: twinFrame.minX + corner.x, y: twinFrame.minY + corner.y), total)
            XCTAssertEqual(native.x, expected.x, accuracy: 1e-6)
            XCTAssertEqual(native.y, expected.y, accuracy: 1e-6)
        }
    }

    @MainActor func testRoundedClipOfATransformFollowingNativeUsesTheUnposedAncestor() throws {
        final class Probe: LoomNativeControl {
            let view = NSView()
            var followsAncestorTransforms: Bool { true }
            func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
        }
        let probe = Probe()
        let source = """
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Media("probe").frame(width: 200, height: 120)
            }.frame(width: 200, height: 120).cornerRadius(20).clip()
                .transform(matrix: [0.75, 0, 0, 0, 0, 0.75, 0, 0, 0, 0, 1, -0.0005, 25, 15, 0, 1]).id("face")
        }.frame(width: 200, height: 120).id("card")
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 200, height: 120), trust: .app, rendersInitially: false)
        view.media = { element, _ in element.style.image == "probe" ? probe : nil }
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.updateNow()
        let probeLayer = try XCTUnwrap(probe.view.layer)
        XCTAssertFalse(CATransform3DIsIdentity(probeLayer.transform))
        let mask = try XCTUnwrap(probeLayer.mask as? CAShapeLayer)
        let path = try XCTUnwrap(mask.path)
        XCTAssertEqual(path.boundingBoxOfPath.origin.x, 0, accuracy: 1e-6)
        XCTAssertEqual(path.boundingBoxOfPath.origin.y, 0, accuracy: 1e-6)
        XCTAssertEqual(path.boundingBoxOfPath.width, 200, accuracy: 1e-6)
        XCTAssertEqual(path.boundingBoxOfPath.height, 120, accuracy: 1e-6)
    }

    @MainActor func testANativeThatClipsItselfToTheRoundedAncestorGetsNoMask() throws {
        final class Probe: LoomNativeControl {
            let view = NSView()
            var radius: CGFloat = 20
            var followsAncestorTransforms: Bool { true }
            func update(_ element: Element, theme: LoomTheme, animated: Bool) {
                view.wantsLayer = true
                view.layer?.cornerRadius = radius
                view.layer?.masksToBounds = true
            }
        }
        let source = """
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Media("probe").frame(width: 200, height: 120)
            }.frame(width: 200, height: 120).cornerRadius(20).clip()
                .transform(matrix: [0.75, 0, 0, 0, 0, 0.75, 0, 0, 0, 0, 1, -0.0005, 25, 15, 0, 1]).id("face")
        }.frame(width: 200, height: 120).id("card")
        """
        for (radius, masked) in [(CGFloat(20), false), (CGFloat(8), true)] {
            let probe = Probe()
            probe.radius = radius
            let document = try Document(data: LoomCompiler.compile(source).encoded())
            let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 200, height: 120), trust: .app, rendersInitially: false)
            view.media = { element, _ in element.style.image == "probe" ? probe : nil }
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            view.updateNow()
            let probeLayer = try XCTUnwrap(probe.view.layer)
            XCTAssertFalse(CATransform3DIsIdentity(probeLayer.transform))
            XCTAssertEqual(probeLayer.mask != nil, masked, "radius \(radius)")
            window.close()
        }
    }

    @MainActor func testFreezeHoldsThePoseAndResumesTowardTheLatestPointer() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Tests animated pointer motion") }
        let source = """
        ZStack {
            Rect().fill("blue").frame(width: 200, height: 120)
                .pointerTransform(reference: "card", pitch: 6.5, yaw: 6.5, perspective: 800, returnSpring: 0).id("face")
        }.frame(width: 200, height: 120).id("card")
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 200, height: 120), trust: .app, rendersInitially: false)
        let clock = try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 120))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let driver = try XCTUnwrap(view.renderer.pointerTransforms)
        driver.move(to: CGPoint(x: 190, y: 10))
        for _ in 0..<12 { clock.advance() }
        let held = try XCTUnwrap(view.pointerState(of: "face"))
        XCTAssertGreaterThan(held.hover, 0)
        view.freezesPointerTransforms = true
        driver.move(to: CGPoint(x: 10, y: 110))
        for _ in 0..<60 { clock.advance() }
        let frozen = try XCTUnwrap(view.pointerState(of: "face"))
        XCTAssertEqual(frozen.x, held.x)
        XCTAssertEqual(frozen.y, held.y)
        XCTAssertEqual(frozen.hover, held.hover)
        view.freezesPointerTransforms = false
        for _ in 0..<240 { clock.advance() }
        let resumed = try XCTUnwrap(view.pointerState(of: "face"))
        XCTAssertEqual(resumed.x < 0, held.x > 0)
        XCTAssertEqual(resumed.y < 0, held.y > 0)
        XCTAssertEqual(resumed.hover, 1, accuracy: 0.01)
    }

    @MainActor func testABindingMountedUnderAHoveringPointerTakesThePoseOfItsReference() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Tests animated pointer motion") }
        let source = """
        state extra = false
        state amount = 4
        ZStack(alignment: .topLeading) {
            Rect().fill("blue").frame(width: 200, height: 120)
                .pointerTransform(reference: "card", pitch: 6.5, yaw: 6.5, perspective: 800, returnSpring: 0).id("face")
            if extra {
                Rect().fill("red").frame(width: 20, height: 20)
                    .pointerTransform(reference: "card", parallaxX: amount, parallaxY: amount, returnSpring: 0).id("late")
            }
        }.frame(width: 200, height: 120).id("card")
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 200, height: 120), trust: .app, rendersInitially: false)
        let clock = try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 120))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let driver = try XCTUnwrap(view.renderer.pointerTransforms)
        driver.move(to: CGPoint(x: 190, y: 10))
        for _ in 0..<240 { clock.advance() }
        let face = try XCTUnwrap(view.pointerState(of: "face"))
        XCTAssertEqual(face.hover, 1, accuracy: 0.01)
        view.runtime.set("extra", .bool(true))
        clock.advance()
        let late = try XCTUnwrap(view.pointerState(of: "late"))
        XCTAssertEqual(late.x, face.x, accuracy: 0.01)
        XCTAssertEqual(late.y, face.y, accuracy: 0.01)
        XCTAssertEqual(late.hover, face.hover, accuracy: 0.01)
        view.runtime.set("amount", .double(6))
        clock.advance()
        let respecified = try XCTUnwrap(view.pointerState(of: "late"))
        XCTAssertEqual(respecified.x, face.x, accuracy: 0.01, "a changed specification keeps the pose")
    }

    @MainActor func testPointerFramesReplayBitForBit() throws {
        guard #available(macOS 10.15, *) else { throw XCTSkip("Metal readback requires macOS 10.15") }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Tests animated pointer motion") }
        let source = """
        ZStack {
            Rect().fill("blue").frame(width: 60, height: 40).pointerTransform(reference: "tile", pitch: 18, yaw: 22, perspective: 200)
            Circle().fill("red").frame(width: 12, height: 12).pointerTransform(reference: "tile", parallaxX: 8, parallaxY: 8)
        }.frame(width: 80, height: 60).id("tile")
        """
        let document = try LoomCompiler.compile(source)
        func record() throws -> [[UInt8]] {
            let size = CGSize(width: 80, height: 60)
            let view = LoomView(document: document, frame: CGRect(origin: .zero, size: size), trust: .app, rendersInitially: false)
            let probe = try SurfacePixelProbe(size: size, scale: 1)
            probe.root.addSublayer(try XCTUnwrap(view.layer))
            let clock = try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 120))
            var samples = [[UInt8]]()
            for i in 0..<120 {
                if i < 64 { view.renderer.pointerTransforms?.move(to: CGPoint(x: 8 + i, y: 50 - i / 2)) }
                if i == 64 { view.renderer.pointerTransforms?.move(to: nil) }
                clock.advance()
                if i % 8 == 0 { samples.append(try probe.pixels()) }
            }
            return samples
        }
        let frames = try record()
        XCTAssertGreaterThan(Set(frames).count, 8)
        XCTAssertTrue(try record() == frames)
        if let directory = ProcessInfo.processInfo.environment["LOOM_PIXEL_PROOF"] {
            for (index, frame) in frames.enumerated() {
                try Data(frame).write(to: URL(fileURLWithPath: directory).appendingPathComponent("pointer-\(index * 8).bgra"))
            }
        }
    }
}
#endif
