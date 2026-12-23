#if DEBUG && os(macOS)
import AppKit
import LoomCompiler
import LoomCore
import Metal
import XCTest
@testable import LoomUI

@available(macOS 10.15, *)
final class GPUIMirrorShapesTests: XCTestCase {
    private let rect = CGRect(x: 0, y: 0, width: 96, height: 64)
    private let blue = CGColor(srgbRed: 0.13, green: 0.4, blue: 1, alpha: 1)
    private let red = CGColor(srgbRed: 1, green: 0.1, blue: 0.2, alpha: 1)

    private func compare(_ name: String, _ layer: CALayer, reference: CALayer? = nil,
                         meanLimit: Double = 2, outlierLimit: Double = 0.02,
                         file: StaticString = #filePath, line: UInt = #line) throws {
        guard let path = ProcessInfo.processInfo.environment["LOOM_GPUI_BUNDLE"] else {
            throw XCTSkip("Set LOOM_GPUI_BUNDLE to the Debug Metal bundle")
        }
        let bridge = try XCTUnwrap(Bundle(path: path)?.principalClass as? ValueTransformer.Type).init()
        let scale = 2
        let width = Int(rect.width) * scale, height = Int(rect.height) * scale
        CATransaction.setDisableActions(true)
        let root = CALayer()
        root.frame = rect
        root.addSublayer(layer)
        let mirror = GPUIMirror()
        root.isGeometryFlipped = true
        let frame = mirror.frame(root: root, size: rect.size, scale: CGFloat(scale), time: CACurrentMediaTime())
        let input: [Any] = ["render", width, height, scale, frame.data]
        let data = try XCTUnwrap(bridge.transformedValue(input) as? Data, name, file: file, line: line)
        let probe = try SurfacePixelProbe(size: rect.size, scale: scale)
        root.isGeometryFlipped = false
        probe.root.addSublayer(reference ?? root)
        let ca = try probe.pixels()
        guard ca.count == data.count else { return XCTFail(name, file: file, line: line) }
        var error = 0, outliers = 0, coverage = 0, actual = 0
        for index in stride(from: 0, to: ca.count, by: 4) {
            var peak = 0
            for i in index..<(index + 4) {
                let diff = abs(Int(ca[i]) - Int(data[i]))
                error += diff
                peak = max(peak, diff)
            }
            if peak > 32 { outliers += 1 }
            coverage += Int(ca[index + 3])
            actual += Int(data[index + 3])
        }
        let mean = Double(error) / Double(ca.count)
        let fraction = Double(outliers) / Double(width * height)
        print("SHAPES \(name) mean \(mean) outliers \(fraction) alpha \(actual)/\(coverage)")
        XCTAssertGreaterThan(coverage, 0, name, file: file, line: line)
        XCTAssertEqual(Double(actual), Double(coverage), accuracy: Double(coverage) * 0.04, name, file: file, line: line)
        XCTAssertLessThanOrEqual(mean, meanLimit, name, file: file, line: line)
        XCTAssertLessThanOrEqual(fraction, outlierLimit, name, file: file, line: line)
    }

    private func shape(_ path: CGPath) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.frame = rect
        layer.contentsScale = 2
        layer.fillColor = blue
        layer.path = path
        return layer
    }

    func testFillRules() throws {
        let path = CGMutablePath()
        path.addRect(rect.insetBy(dx: 6, dy: 6))
        path.addRect(rect.insetBy(dx: 25, dy: 19))
        for rule: CAShapeLayerFillRule in [.nonZero, .evenOdd] {
            let layer = shape(path)
            layer.fillRule = rule
            try compare(rule.rawValue, layer)
        }
    }

    func testCapsJoinsDashesAndTrim() throws {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 7, y: 50))
        path.addLine(to: CGPoint(x: 22, y: 10))
        path.addLine(to: CGPoint(x: 38, y: 50))
        path.addQuadCurve(to: CGPoint(x: 60, y: 21), control: CGPoint(x: 51, y: 61))
        path.addCurve(to: CGPoint(x: 89, y: 45), control1: CGPoint(x: 70, y: -8), control2: CGPoint(x: 85, y: 15))
        let caps: [CAShapeLayerLineCap] = [.butt, .round, .square]
        let joins: [CAShapeLayerLineJoin] = [.miter, .round, .bevel]
        for i in 0...3 {
            let layer = shape(path)
            layer.strokeColor = red
            layer.fillColor = nil
            layer.lineWidth = 6
            layer.lineCap = caps[i % 3]
            layer.lineJoin = joins[i % 3]
            if i == 3 {
                layer.lineDashPattern = [9, 5]
                layer.lineDashPhase = 3
                layer.strokeStart = 0.13
                layer.strokeEnd = 0.88
            }
            try compare(i == 3 ? "trim-dash" : caps[i].rawValue + "-" + joins[i].rawValue, layer)
        }
    }

    private func gradient(_ kind: CAGradientLayerType) -> CAGradientLayer {
        let layer = CAGradientLayer()
        layer.frame = rect
        layer.contentsScale = 2
        layer.type = kind
        layer.colors = [blue, CGColor(srgbRed: 0, green: 1, blue: 0.4, alpha: 0.6), red, blue]
        layer.locations = [0, 0.23, 0.69, 1]
        layer.startPoint = kind == .axial ? CGPoint(x: 0.1, y: 0.12) : CGPoint(x: 0.47, y: 0.55)
        layer.endPoint = CGPoint(x: 0.9, y: 0.93)
        return layer
    }

    func testGradientTypes() throws {
        for kind: CAGradientLayerType in [.axial, .radial, .conic] {
            try compare(kind.rawValue, gradient(kind), outlierLimit: 0.005)
        }
    }

    func testMasks() throws {
        let box = rect.insetBy(dx: 8, dy: 6)
        let mask = CALayer()
        mask.frame = box
        mask.backgroundColor = red
        mask.cornerRadius = 12
        let rounded = shape(CGPath(roundedRect: box, cornerWidth: 12, cornerHeight: 12, transform: nil))
        let alpha = shape(CGPath(ellipseIn: box, transform: nil))
        alpha.opacity = 0.58
        for (name, m) in [("rounded", mask), ("rounded-path", rounded), ("alpha", alpha)] {
            let layer = CALayer()
            layer.frame = rect
            layer.backgroundColor = red
            let child = CALayer()
            child.frame = CGRect(x: 36, y: 4, width: 60, height: 55)
            child.backgroundColor = blue
            layer.addSublayer(child)
            layer.mask = m
            try compare(name, layer)
        }
    }

    func testReplicas() throws {
        let group = CAReplicatorLayer()
        group.frame = rect
        group.instanceCount = 5
        group.instanceTransform = CATransform3DMakeRotation(.pi * 2 / 5, 0, 0, 1)
        group.instanceAlphaOffset = -0.15
        group.addSublayer(shape(CGPath(rect: CGRect(x: 43, y: 6, width: 10, height: 13), transform: nil)))
        try compare("replicas", group)
    }

    func testReplicaColors() throws {
        let group = CAReplicatorLayer()
        group.frame = rect
        group.instanceCount = 4
        group.instanceTransform = CATransform3DMakeTranslation(22, 0, 0)
        group.instanceColor = CGColor(srgbRed: 0.5, green: 1, blue: 0, alpha: 0.8)
        group.instanceRedOffset = -0.1
        group.instanceGreenOffset = -0.2
        group.instanceBlueOffset = 0.25
        group.instanceAlphaOffset = -0.1
        let bar = shape(CGPath(rect: CGRect(x: 6, y: 10, width: 16, height: 44), transform: nil))
        bar.fillColor = CGColor(gray: 1, alpha: 1)
        group.addSublayer(bar)
        let cap = CALayer()
        cap.frame = CGRect(x: 6, y: 2, width: 16, height: 6)
        cap.backgroundColor = blue
        group.addSublayer(cap)
        try compare("replica-tint", group, meanLimit: 1, outlierLimit: 0)
    }

    func testGradientWithReplicatedStrokeMask() throws {
        let group = CAReplicatorLayer()
        group.frame = rect
        group.instanceCount = 8
        group.instanceTransform = CATransform3DMakeRotation(.pi / 4, 0, 0, 1)
        let ring = shape(CGPath(ellipseIn: CGRect(x: 21, y: 5, width: 54, height: 54), transform: nil))
        ring.fillColor = nil
        ring.strokeColor = blue
        ring.strokeStart = 0.02
        ring.strokeEnd = 0.092
        ring.lineCap = .round
        ring.lineWidth = 4
        group.addSublayer(ring)
        let color = gradient(.axial)
        color.mask = group
        try compare("ring", color)
    }

    func testReflectedSweepAndTransparentStops() throws {
        let sweep = gradient(.conic)
        sweep.isGeometryFlipped = true
        try compare("reflected-sweep", sweep)
        let radial = gradient(.radial)
        radial.colors = [blue, try XCTUnwrap(red.copy(alpha: 0))]
        radial.locations = nil
        try compare("transparent-stop", radial)
    }

    func testDelayedTrim() throws {
        let group = CAReplicatorLayer()
        group.frame = rect
        group.speed = 0
        group.timeOffset = 1.75
        group.instanceCount = 4
        group.instanceDelay = 0.15
        group.instanceTransform = CATransform3DMakeTranslation(0, 14, 0)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 8, y: 10))
        path.addLine(to: CGPoint(x: 88, y: 10))
        let bar = shape(path)
        bar.fillColor = nil
        bar.strokeColor = red
        bar.lineWidth = 6
        let animation = CABasicAnimation(keyPath: "strokeEnd")
        animation.fromValue = 0
        animation.toValue = 1
        animation.duration = 1
        animation.beginTime = 1
        bar.add(animation, forKey: "trim")
        group.addSublayer(bar)
        try compare("delayed-trim", group)
        XCTAssertEqual(bar.strokeEnd, 1)
    }

    func testResourceLifetimeAndClipSelection() throws {
        let root = CALayer()
        root.frame = rect
        root.isGeometryFlipped = true
        let layer = shape(CGPath(ellipseIn: rect, transform: nil))
        layer.strokeColor = red
        root.addSublayer(layer)
        let mirror = GPUIMirror()
        let sink = GPUIRecordingSink()
        func frame() -> [GPUIPath] {
            sink.paths = [:]
            _ = mirror.frame(root: root, size: rect.size, scale: 2, time: 1, sink: sink)
            return mirror.items.compactMap { if case let .path(path) = $0 { return path }; return nil }
        }
        let first = frame()
        XCTAssertEqual(first.count, 2)
        let key = try XCTUnwrap(first.first?.resource)
        XCTAssertEqual(first.last?.resource, key)
        XCTAssertEqual(sink.paths.count, 1)
        layer.strokeEnd = 0.5
        XCTAssertEqual(frame().last?.resource, key)
        XCTAssertTrue(sink.paths.isEmpty)
        layer.path = CGPath(rect: rect, transform: nil)
        XCTAssertNotEqual(frame().first?.resource, key)
        XCTAssertEqual(sink.paths.count, 1)
        let box = rect.insetBy(dx: 5, dy: 5)
        let mask = shape(CGPath(roundedRect: box, cornerWidth: 8, cornerHeight: 8, transform: nil))
        layer.mask = mask
        _ = frame()
        XCTAssertTrue(mirror.items.contains(.pushClip(box, GPUIRadii(topLeft: 8, topRight: 8, bottomRight: 8, bottomLeft: 8))))
        mask.opacity = 0.8
        _ = frame()
        XCTAssertTrue(mirror.items.contains(.beginMask))
        layer.removeFromSuperlayer()
        for _ in 0..<4 { _ = frame() }
        XCTAssertEqual(mirror.resources.pathCount, 0)
    }

    func testNativeMaterialsAreReadFromTheirViews() throws {
        let view = NSVisualEffectView(frame: rect)
        view.wantsLayer = true
        let layer = try XCTUnwrap(view.layer)
        for dark in [false, true] {
            view.appearance = NSAppearance.loom(dark: dark)
            XCTAssertEqual(layer.isHostDark, dark)
            XCTAssertEqual(Renderer.lightness(layer.hostWindowBackground) < 0.5, dark)
        }
        for mode in [NSVisualEffectView.BlendingMode.withinWindow, .behindWindow] {
            view.blendingMode = mode
            XCTAssertEqual(layer.hostMaterial, .blur(withinWindow: mode == .withinWindow))
        }
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: rect)
            glass.wantsLayer = true
            glass.cornerRadius = 12
            XCTAssertEqual(glass.layer?.hostMaterial, .glass(cornerRadius: 12))
        }
        XCTAssertNil(CALayer().hostMaterial)
        XCTAssertFalse(CALayer().isHostDark)
    }

    func testTheFiltersOfALayerAreReadBack() throws {
        let layer = CALayer()
        XCTAssertNil(LoomBackdropFilters(layer))
        layer.backgroundFilters = [try XCTUnwrap(LoomAlphaFilter.blur(12)), try XCTUnwrap(LoomBackdropFilter.colorControls(saturation: 1.5, brightness: 0.25))]
        let filters = try XCTUnwrap(LoomBackdropFilters(layer))
        XCTAssertEqual([filters.blur, filters.saturation, filters.brightness], [12, 1.5, 0.25])
    }

    func testMaterials() throws {
        let window = NSVisualEffectView(frame: rect)
        window.wantsLayer = true
        window.blendingMode = .behindWindow
        let inner = NSVisualEffectView(frame: rect)
        inner.wantsLayer = true
        inner.blendingMode = .withinWindow
        inner.appearance = NSAppearance(named: .aqua)
        let blur = CALayer()
        blur.backgroundFilters = [try XCTUnwrap(CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 3]))]
        let system: GPUIGlassLook
        if #available(macOS 26.0, *) { system = .darkGlass } else { system = .darkVisual }
        for (name, effect, look) in [("visual", try XCTUnwrap(window.layer), nil), ("within", try XCTUnwrap(inner.layer), GPUIGlassLook.lightVisual),
                                     ("glass", LoomGlassLayer(), system), ("blur", blur, GPUIGlassLook(blur: 3))] as [(String, CALayer, GPUIGlassLook?)] {
            let host = CALayer()
            host.frame = rect
            host.backgroundColor = blue
            effect.frame = rect.insetBy(dx: 10, dy: 8)
            effect.backgroundColor = red.copy(alpha: 0.5)
            host.addSublayer(effect)
            let mirror = GPUIMirror()
            _ = mirror.frame(root: host, size: rect.size, scale: 2, time: 1)
            XCTAssertEqual(mirror.items.count, 2, name)
            guard let look else {
                guard case let .quad(quad)? = mirror.items.last else { return XCTFail(name) }
                XCTAssertEqual(quad.rect, effect.frame)
                XCTAssertEqual(quad.fill & 255, 255)
                continue
            }
            guard case let .backdrop(backdrop)? = mirror.items.last else { return XCTFail(name) }
            XCTAssertEqual(backdrop.rect, effect.frame, name)
            XCTAssertEqual(backdrop.look, look, name)
            XCTAssertEqual(backdrop.fallback & 255, 255, name)
            XCTAssertEqual(backdrop.tint, mirror.color(red.copy(alpha: 0.5)), name)
            XCTAssertEqual(backdrop.isLinear, name == "blur", name)
            guard name == "blur" else { continue }
            let reference = CALayer()
            reference.frame = rect
            reference.backgroundColor = blue
            let plate = CALayer()
            plate.frame = effect.frame
            plate.backgroundColor = CGColor(srgbRed: 0.565, green: 0.25, blue: 0.6, alpha: 1)
            reference.addSublayer(plate)
            try compare(name, host, reference: reference, meanLimit: 1, outlierLimit: 0)
        }
        withExtendedLifetime((window, inner)) {}
    }

    func testGlassUsesLoomTheme() throws {
        let document = try Document(data: LoomCompiler.compile("Rect()").encoded())
        for theme in [LoomTheme.light, .dark] {
            let host = LoomLayerHost(document: document, theme: theme, size: rect.size, scale: 2, rendersInitially: false)
            let glass = LoomGlassLayer()
            glass.frame = rect
            host.layer.addSublayer(glass)
            let reference = CALayer()
            reference.frame = rect
            reference.backgroundColor = try XCTUnwrap(theme.colors["background"])
            try compare(theme.isDark ? "glass-dark" : "glass-light", host.layer, reference: reference,
                        meanLimit: 0.5, outlierLimit: 0)
            withExtendedLifetime(host) {}
        }
    }

    func testNativeHoles() throws {
        for (name, hole) in [("emitter", CAEmitterLayer() as CALayer), ("metal", CAMetalLayer())] {
            let host = CALayer()
            host.frame = rect
            host.isGeometryFlipped = true
            host.backgroundColor = blue
            hole.frame = rect.insetBy(dx: 10, dy: 8)
            hole.backgroundColor = red
            host.addSublayer(hole)
            let mirror = GPUIMirror()
            let frame = mirror.frame(root: host, size: rect.size, scale: 2, time: 1)
            XCTAssertEqual(frame.natives, [hole.frame], name)
            let reference = CALayer()
            reference.frame = rect
            reference.backgroundColor = blue
            try compare(name, host, reference: reference, meanLimit: 0.5, outlierLimit: 0)
        }
    }
}
#endif
