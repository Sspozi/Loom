#if DEBUG && os(macOS)
import AppKit
import AVFoundation
import LoomCore
import LoomCoreAnimation
import XCTest
@testable import LoomCore
@testable import LoomUI

extension GPUIImageUpload {
    var pixels: Data { bgra as Data }
}

final class GPUIRecordingSink: GPUIDisplaySink {
    var items: [GPUIItem] = []
    var uploads: [GPUIImageUpload] = []
    var released: [GPUIResource] = []
    var paths: [GPUIResource: [GPUIPathCommand]] = [:]
    var releasedPaths: [GPUIResource] = []
    var ended = 0

    func begin(sequence: UInt64, time: Double) {
        items = []
        uploads = []
        released = []
        releasedPaths = []
    }

    func register(_ image: GPUIImageUpload) { uploads.append(image) }
    func register(path: GPUIResource, commands: [GPUIPathCommand]) { paths[path] = commands }
    func draw(_ item: GPUIItem) { items.append(item) }
    func release(image: GPUIResource) { released.append(image) }
    func release(path: GPUIResource) { releasedPaths.append(path) }
    func end() { ended += 1 }

    var quads: [GPUIQuad] { items.compactMap { if case let .quad(quad) = $0 { return quad } else { return nil } } }
    var images: [GPUIImage] { items.compactMap { if case let .image(image) = $0 { return image } else { return nil } } }
}

final class GPUIMirrorTests: XCTestCase {
    private let red: UInt32 = 0xFF0000FF
    private let green: UInt32 = 0x00FF00FF
    private let blue: UInt32 = 0x0000FFFF
    private var root = CALayer()
    private var mirror = GPUIMirror()
    private var sink = GPUIRecordingSink()

    override func setUp() {
        root = CALayer()
        root.isGeometryFlipped = true
        root.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        mirror = GPUIMirror()
        mirror.hook = nil
        sink = GPUIRecordingSink()
    }

    private func color(_ value: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat(value >> 24) / 255, green: CGFloat(value >> 16 & 0xFF) / 255, blue: CGFloat(value >> 8 & 0xFF) / 255, alpha: CGFloat(value & 0xFF) / 255)
    }

    @discardableResult
    private func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ fill: UInt32 = 0, in parent: CALayer? = nil) -> CALayer {
        let layer = CALayer()
        layer.delegate = LoomActionlessDelegate.shared
        layer.frame = CGRect(x: x, y: y, width: width, height: height)
        if fill != 0 { layer.backgroundColor = color(fill) }
        (parent ?? root).addSublayer(layer)
        return layer
    }

    private func image(_ width: Int, _ height: Int, alpha: CGFloat = 1) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: alpha))
        context.fill(CGRect(x: 0, y: height / 2, width: width, height: height - height / 2))
        return try XCTUnwrap(context.makeImage())
    }

    @discardableResult
    private func record() -> (natives: [CGRect], animates: Bool) {
        mirror.frame(root: root, size: root.bounds.size, scale: 2, time: 1, sink: sink)
    }

    private func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect { CGRect(x: x, y: y, width: width, height: height) }

    func testClearContainerKeepsOverflowAndRespondsToClippingAndPaintChanges() {
        let parent = box(-50, 0, 40, 40)
        box(60, 10, 20, 20, red, in: parent)
        record()
        XCTAssertEqual(sink.quads.map(\.rect), [rect(10, 10, 20, 20)])
        parent.masksToBounds = true
        record()
        XCTAssertTrue(sink.quads.isEmpty)
        parent.masksToBounds = false
        parent.frame = rect(0, 0, 40, 40)
        parent.backgroundColor = color(green)
        parent.borderWidth = 2
        parent.borderColor = color(blue)
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [green, red, 0])
        XCTAssertEqual(sink.quads.last?.border, blue)
        parent.backgroundColor = nil
        parent.borderWidth = 0
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [red])
    }

    func testOverlappingSiblingsKeepOrderAndZPosition() {
        let first = box(0, 0, 50, 50, red)
        box(10, 10, 50, 50, green)
        box(20, 20, 50, 50, blue)
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [red, green, blue])
        first.zPosition = 1
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [green, blue, red])
        first.zPosition = -1
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [red, green, blue])
        XCTAssertEqual(sink.quads.map(\.rect), [rect(0, 0, 50, 50), rect(10, 10, 50, 50), rect(20, 20, 50, 50)])
    }

    func testNestedClipsAndCulling() {
        let outer = box(10, 10, 100, 60)
        outer.masksToBounds = true
        outer.cornerRadius = 8
        let inner = box(50, 0, 100, 100, in: outer)
        inner.masksToBounds = true
        box(0, 0, 20, 20, red, in: inner)
        box(60, 0, 20, 20, green, in: inner)
        record()
        XCTAssertEqual(sink.items, [
            .pushClip(rect(10, 10, 100, 60), .init(topLeft: 8, topRight: 8, bottomRight: 8, bottomLeft: 8)),
            .pushClip(rect(60, 10, 100, 100), .zero),
            .quad(.init(rect: rect(60, 10, 20, 20), fill: red)),
            .popClip, .popClip,
        ])
        XCTAssertEqual(mirror.statistics.skipped, 1)
    }

    func testFlatSceneClipsItsPaintButNotItsSublayers() {
        let enabled = GPUIFlatScene.enabled
        GPUIFlatScene.enabled = true
        defer { GPUIFlatScene.enabled = enabled }
        let row = FlatLayer()
        row.frame = rect(10, 20, 50, 60)
        root.addSublayer(row)
        XCTAssertTrue(row.show([.fill(rect(0, -10, 50, 80), color(red), 0, ellipse: false)], size: row.bounds.size, scale: 1))
        box(0, 62, 10, 10, green, in: row)
        record()
        XCTAssertEqual(sink.items, [
            .pushClip(row.frame, .zero),
            .quad(.init(rect: rect(10, 10, 50, 80), fill: red)),
            .popClip,
            .quad(.init(rect: rect(10, 82, 10, 10), fill: green)),
        ])
    }

    func testClipThatCoversTheVisibleAreaIsElided() {
        let outer = box(-10, -10, 400, 400)
        outer.masksToBounds = true
        box(10, 10, 20, 20, red, in: outer)
        record()
        XCTAssertEqual(sink.items, [.quad(.init(rect: rect(0, 0, 20, 20), fill: red))])
    }

    func testOverflowOfAnOffscreenParentIsDrawn() {
        let parent = box(-100, 0, 50, 50, blue)
        box(120, 0, 20, 20, red, in: parent)
        record()
        XCTAssertEqual(sink.items, [.quad(.init(rect: rect(20, 0, 20, 20), fill: red))])
        parent.masksToBounds = true
        record()
        XCTAssertEqual(sink.items, [])
    }

    func testAChildThatLeavesAnOffscreenShadowGroupIsDrawn() {
        let group = box(-300, 10, 40, 40)
        group.shadowOpacity = 0.5
        let child = box(0, 0, 20, 20, green, in: group)
        record()
        XCTAssertEqual(sink.items, [])
        child.position.x += 320
        record()
        XCTAssertTrue(sink.quads.contains { $0.fill == green })
    }

    func testContentsOverflowingAnOffscreenLayerAreDrawn() throws {
        let layer = box(-50, 0, 40, 40)
        layer.contents = try image(80, 40)
        layer.contentsScale = 1
        layer.contentsGravity = .center
        record()
        XCTAssertEqual(sink.images.map(\.rect), [rect(-70, 0, 80, 40)])
        layer.masksToBounds = true
        record()
        XCTAssertEqual(sink.items, [])
    }

    func testHiddenAndTransparentSubtrees() {
        let hidden = box(0, 0, 50, 50, red)
        box(0, 0, 10, 10, green, in: hidden)
        let clear = box(0, 0, 50, 50, red)
        box(0, 0, 10, 10, green, in: clear)
        hidden.isHidden = true
        clear.opacity = 0
        record()
        XCTAssertEqual(sink.items, [])
        root.isHidden = true
        root.opacity = 0
        hidden.isHidden = false
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [red, green])
    }

    func testOpacityFoldsLeavesAndGroupsOverlaps() {
        let leaf = box(0, 0, 10, 10, red)
        leaf.opacity = 0.5
        let group = box(20, 0, 20, 20, red)
        group.opacity = 0.25
        box(0, 0, 10, 10, green, in: group)
        record()
        XCTAssertEqual(sink.items, [
            .quad(.init(rect: rect(0, 0, 10, 10), fill: 0xFF000080)),
            .pushOpacity(0.25),
            .quad(.init(rect: rect(20, 0, 20, 20), fill: red)),
            .quad(.init(rect: rect(20, 0, 10, 10), fill: green)),
            .popOpacity,
        ])
    }

    func testRotationPushesACenteredTransform() throws {
        let layer = box(40, 20, 40, 20, red)
        layer.transform = CATransform3DMakeRotation(.pi / 2, 0, 0, 1)
        box(0, 0, 10, 5, green, in: layer)
        record()
        guard case let .pushTransform(transform)? = sink.items.first else { return XCTFail("\(sink.items)") }
        XCTAssertEqual(sink.items.count, 4)
        XCTAssertEqual(sink.items.last, .popTransform)
        XCTAssertEqual(sink.quads.map(\.rect), [rect(0, 0, 40, 20), rect(0, 0, 10, 5)])
        let corner = CGPoint.zero.applying(transform), expected = layer.convert(CGPoint.zero, to: root)
        XCTAssertEqual(corner.x, expected.x, accuracy: 1e-6)
        XCTAssertEqual(corner.y, expected.y, accuracy: 1e-6)
        XCTAssertEqual(transform.b, 1, accuracy: 1e-6)
    }

    func testScaleIsAppliedWithoutATransform() {
        let layer = box(40, 20, 40, 20, red)
        layer.cornerRadius = 4
        layer.borderWidth = 1
        layer.borderColor = color(blue)
        layer.transform = CATransform3DMakeScale(0.5, 0.5, 1)
        record()
        XCTAssertEqual(sink.items, [.quad(.init(rect: rect(50, 25, 20, 10), radii: .init(topLeft: 2, topRight: 2, bottomRight: 2, bottomLeft: 2),
                                                fill: red, borderWidth: 0.5, border: blue))])
        layer.transform = CATransform3DMakeScale(0.5, 1, 1)
        record()
        XCTAssertEqual(sink.items.count, 3)
    }

    func testRoundedCornersFollowTheFlip() {
        let layer = box(0, 0, 40, 40, red)
        layer.cornerRadius = 100
        layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMaxYCorner]
        record()
        XCTAssertEqual(sink.quads.first?.radii, .init(topLeft: 20, topRight: 0, bottomRight: 20, bottomLeft: 0))
        root.isGeometryFlipped = false
        record()
        XCTAssertEqual(sink.quads.first?.radii, .init(topLeft: 0, topRight: 20, bottomRight: 0, bottomLeft: 20))
        XCTAssertEqual(sink.quads.first?.rect, rect(0, 60, 40, 40))
    }

    func testContinuousCornersReachQuadsClipsAndImages() throws {
        let layer = box(0, 0, 40, 40, red)
        layer.cornerRadius = 10
        layer.loomContinuousCorners = true
        layer.masksToBounds = true
        layer.contents = try image(4, 4)
        record()
        let radii = GPUIRadii(topLeft: 10, topRight: 10, bottomRight: 10, bottomLeft: 10, continuous: true)
        XCTAssertEqual(sink.quads.map(\.radii), [radii])
        XCTAssertEqual(sink.images.map(\.radii), [radii])
        box(0, 0, 20, 20, blue, in: layer)
        record()
        XCTAssertTrue(sink.items.contains(.pushClip(rect(0, 0, 40, 40), radii)))
        layer.cornerRadius = 0
        record()
        XCTAssertEqual(sink.quads.first?.radii, .zero)
        layer.cornerRadius = 10
        layer.loomContinuousCorners = false
        record()
        XCTAssertEqual(sink.quads.first?.radii, .init(topLeft: 10, topRight: 10, bottomRight: 10, bottomLeft: 10))
    }

    func testLoomLayersKeepTheirCornerCurve() {
        let layer = LoomLayer()
        layer.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        layer.backgroundColor = color(red)
        layer.cornerRadius = 10
        root.addSublayer(layer)
        for setCurve in [{ layer.loomContinuousCorners = $0 }, layer.setCornerCurve(continuous:)] as [(Bool) -> Void] {
            for continuous in [true, false] {
                setCurve(continuous)
                record()
                XCTAssertEqual(sink.quads.first?.radii.continuous, continuous)
            }
        }
    }

    func testAnAnimatedRadiusKeepsTheCornerCurve() throws {
        let renderer = try attached()
        defer { renderer.layer = nil }
        root.speed = 0
        root.timeOffset = 100
        let layer = box(0, 0, 40, 40, red)
        layer.loomContinuousCorners = true
        let animation = basic("cornerRadius", 0, 12)
        animation.beginTime = 99
        animation.duration = 4
        layer.add(animation, forKey: "radius")
        for (time, radius) in [(100, 3), (101, 6)] as [(Double, Float)] {
            root.timeOffset = time
            CATransaction.flush()
            record()
            let radii = try XCTUnwrap(sink.quads.first).radii
            XCTAssertEqual(radii.topLeft, radius, accuracy: 0.01)
            XCTAssertTrue(radii.continuous)
        }
    }

    func testARoundedMaskKeepsItsCornerCurve() {
        let layer = box(0, 0, 40, 40, red)
        let mask = CALayer()
        mask.frame = layer.bounds
        mask.backgroundColor = color(blue)
        mask.cornerRadius = 10
        layer.mask = mask
        for continuous in [true, false] {
            mask.loomContinuousCorners = continuous
            record()
            let radii = GPUIRadii(topLeft: 10, topRight: 10, bottomRight: 10, bottomLeft: 10, continuous: continuous)
            XCTAssertTrue(sink.items.contains(.pushClip(rect(0, 0, 40, 40), radii)))
        }
    }

    func testSquaresAlmostWithoutStraightSidesLoseThem() throws {
        let layer = box(0, 0, 48, 48, red)
        layer.cornerRadius = 16
        record()
        XCTAssertEqual(sink.quads.first?.radii.topLeft, 16)
        layer.loomContinuousCorners = true
        record()
        XCTAssertEqual(try XCTUnwrap(sink.quads.first).radii.topLeft, 15.7, accuracy: 0.001)
        layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        record()
        XCTAssertEqual(sink.quads.first?.radii.topLeft, 16)
        layer.maskedCorners.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
        layer.frame.size.width = 49
        record()
        XCTAssertEqual(sink.quads.first?.radii.topLeft, 16)
    }

    func testCircularShadowPathStaysCircular() {
        let layer = box(10, 10, 40, 40, red)
        layer.cornerRadius = 10
        layer.loomContinuousCorners = true
        layer.shadowOpacity = 1
        record()
        XCTAssertEqual(sink.quads.map(\.radii.continuous), [true])
        layer.shadowPath = CGPath(roundedRect: layer.bounds, cornerWidth: 10, cornerHeight: 10, transform: nil)
        record()
        XCTAssertEqual(sink.quads.map(\.radii.continuous), [false, true])
    }

    func testBorderIsDrawnAboveSublayers() {
        let layer = box(0, 0, 40, 40, red)
        layer.borderWidth = 2
        layer.borderColor = color(blue)
        record()
        XCTAssertEqual(sink.quads, [.init(rect: rect(0, 0, 40, 40), fill: red, borderWidth: 2, border: blue)])
        box(0, 0, 40, 40, green, in: layer)
        record()
        XCTAssertEqual(sink.quads, [
            .init(rect: rect(0, 0, 40, 40), fill: red), .init(rect: rect(0, 0, 40, 40), fill: green),
            .init(rect: rect(0, 0, 40, 40), borderWidth: 2, border: blue),
        ])
    }

    func testDelayedReplicasKeepTheirShadow() {
        mirror.hook = GPUIMirror().hook
        let group = CAReplicatorLayer()
        group.frame = rect(0, 0, 100, 40)
        group.instanceCount = 2
        group.instanceTransform = CATransform3DMakeTranslation(40, 0, 0)
        group.instanceDelay = 0.1
        root.addSublayer(group)
        let dot = box(10, 10, 20, 20, red, in: group)
        dot.shadowColor = color(blue)
        dot.shadowOpacity = 1
        dot.shadowRadius = 0
        dot.shadowOffset = CGSize(width: 0, height: 4)
        let pulse = basic("opacity", 1, 1)
        pulse.duration = 1000
        dot.add(pulse, forKey: "pulse")
        record()
        XCTAssertEqual(sink.quads.map(\.rect), [rect(10, 10, 20, 20), rect(50, 10, 20, 20)])
        XCTAssertEqual(sink.quads.map(\.shadow), Array(repeating: GPUIShadow(x: 0, y: 4, blur: 0, color: blue), count: 2))
    }

    func testDelayedReplicasKeepTheirZPosition() {
        mirror.hook = GPUIMirror().hook
        let group = CAReplicatorLayer()
        group.delegate = LoomActionlessDelegate.shared
        group.frame = rect(0, 0, 100, 40)
        group.instanceCount = 3
        group.instanceDelay = 0.1
        root.addSublayer(group)
        let raised = box(10, 10, 20, 20, blue, in: group)
        raised.zPosition = 1
        let pulse = basic("opacity", 1, 1)
        pulse.duration = 1000
        raised.add(pulse, forKey: "pulse")
        box(20, 10, 20, 20, red, in: group)
        for _ in 0 ..< 2 {
            record()
            XCTAssertEqual(sink.quads.map(\.fill), [red, blue, red, blue, red, blue])
        }
    }

    func testShadow() {
        let layer = box(10, 10, 40, 40, red)
        layer.shadowOpacity = 0.5
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 1, height: 2)
        layer.shadowColor = color(0x000000FF)
        record()
        XCTAssertEqual(sink.quads.map(\.shadow), [.init(x: 1, y: 2, blur: 3, color: 0x80)])
        root.isGeometryFlipped = false
        record()
        XCTAssertEqual(sink.quads.map(\.shadow), [.init(x: 1, y: -2, blur: 3, color: 0x80)])
        root.isGeometryFlipped = true
        layer.shadowPath = CGPath(rect: CGRect(x: 0, y: 0, width: 40, height: 10), transform: nil)
        record()
        XCTAssertEqual(sink.quads.map(\.rect), [rect(10, 10, 40, 10), rect(10, 10, 40, 40)])
        layer.shadowPath = nil
        layer.masksToBounds = true
        record()
        XCTAssertEqual(sink.quads.map(\.shadow), [.init()])
    }

    func testAScrolledRingMovesWithItsRow() {
        let row = box(0, 0, 100, 40)
        let overlay = LoomGPUIOverlay()
        row.addSublayer(overlay)
        let bounds = CGRect(x: 0, y: 0, width: 40, height: 40)
        let model = LoomStrokeLayer(bounds: bounds, stroke: .init(rect: bounds.insetBy(dx: 2, dy: 2), width: 4), end: 1)
        let paint = LoomLinearGradient(start: .zero, end: .init(x: 0, y: 1), colors: [color(red), color(blue)])
        overlay.apply(model, paint: paint, scale: 2, rotation: .init(.rotation, .tween(0, 1), duration: 1), trim: nil, animated: false, view: nil)
        var rings: [CGRect] { sink.items.compactMap { if case let .ring(ring) = $0 { return ring.rect } else { return nil } } }
        record()
        XCTAssertEqual(rings, [rect(0, 0, 40, 40)])
        row.position.y += 30
        record()
        XCTAssertEqual(rings, [rect(0, 30, 40, 40)])
    }

    func testContentsGravity() throws {
        let layer = box(0, 0, 40, 40)
        layer.contents = try image(20, 10)
        layer.contentsScale = 1
        func target(_ gravity: CALayerContentsGravity) -> CGRect? {
            layer.contentsGravity = gravity
            record()
            return sink.images.first?.rect
        }
        XCTAssertEqual(target(.resize), rect(0, 0, 40, 40))
        XCTAssertEqual(target(.resizeAspect), rect(0, 10, 40, 20))
        XCTAssertEqual(target(.resizeAspectFill), rect(-20, 0, 80, 40))
        XCTAssertEqual(target(.center), rect(10, 15, 20, 10))
        XCTAssertEqual(target(.top), rect(10, 30, 20, 10))
        XCTAssertEqual(target(.bottom), rect(10, 0, 20, 10))
        XCTAssertEqual(target(.left), rect(0, 15, 20, 10))
        XCTAssertEqual(target(.right), rect(20, 15, 20, 10))
        XCTAssertEqual(target(.topLeft), rect(0, 30, 20, 10))
        XCTAssertEqual(target(.bottomLeft), rect(0, 0, 20, 10))
        XCTAssertEqual(target(.bottomRight), rect(20, 0, 20, 10))
        XCTAssertEqual(target(CALayerContentsGravity(rawValue: "unknown")), rect(10, 15, 20, 10))
        XCTAssertEqual(target(.topRight), rect(20, 30, 20, 10))
        root.isGeometryFlipped = false
        XCTAssertEqual(target(.top), rect(10, 60, 20, 10))
        root.isGeometryFlipped = true
        layer.contentsScale = 2
        XCTAssertEqual(target(.center), rect(15, 17.5, 10, 5))
    }

    func testMaskedAspectFillIsCroppedWithRadii() throws {
        let layer = box(0, 0, 40, 40)
        layer.contents = try image(20, 10)
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        layer.cornerRadius = 20
        record()
        XCTAssertEqual(sink.items.count, 1)
        XCTAssertEqual(sink.images.first?.rect, rect(0, 0, 40, 40))
        XCTAssertEqual(sink.images.first?.source, rect(0.25, 0, 0.5, 1))
        XCTAssertEqual(sink.images.first?.radii.topLeft, 20)
        layer.contentsGravity = .resizeAspect
        record()
        XCTAssertEqual(sink.items.count, 3)
        XCTAssertEqual(sink.images.first?.rect, rect(0, 10, 40, 20))
    }

    func testContentsRectFollowsTheFlip() throws {
        let layer = box(0, 0, 40, 40)
        layer.contents = try image(20, 20)
        layer.contentsRect = rect(0, 0, 1, 0.25)
        record()
        XCTAssertEqual(sink.images.first?.source, rect(0, 0, 1, 0.25))
        root.isGeometryFlipped = false
        record()
        XCTAssertEqual(sink.images.first?.source, rect(0, 0.75, 1, 0.25))
    }

    func testStretchableContentsBecomeSlices() throws {
        let layer = box(10, 10, 60, 40)
        layer.contents = try image(20, 20)
        layer.contentsScale = 2
        layer.contentsCenter = rect(0.4, 0.4, 0.2, 0.2)
        layer.opacity = 0.5
        record()
        XCTAssertEqual(sink.images.count, 9)
        XCTAssertEqual(sink.items.count, 9)
        XCTAssertEqual(sink.images.first?.rect, rect(10, 10, 4, 4))
        XCTAssertEqual(sink.images.last?.rect, rect(66, 46, 4, 4))
        XCTAssertEqual(sink.images.reduce(0) { $0 + $1.rect.width * $1.rect.height }, 2400)
        XCTAssertEqual(Set(sink.images.map(\.opacity)), [0.5])
    }

    func testImagesUploadOnceAndReleaseAfterTwoFrames() throws {
        let layer = box(0, 0, 40, 40)
        layer.contents = try image(4, 4)
        record()
        XCTAssertEqual(sink.uploads.count, 1)
        let first = try XCTUnwrap(sink.uploads.first)
        XCTAssertEqual([first.width, first.height, first.bytesPerRow, first.pixels.count], [4, 4, 16, 64])
        XCTAssertEqual(Array(first.pixels.prefix(4)), [0, 0, 255, 255])
        XCTAssertEqual(Array(first.pixels.suffix(4)), [0, 0, 0, 0])
        XCTAssertFalse(record().animates)
        XCTAssertEqual(sink.uploads.count, 0)
        XCTAssertEqual(sink.images.map(\.resource), [first.resource])
        layer.contents = try image(4, 4, alpha: 0.5)
        XCTAssertTrue(record().animates)
        let second = try XCTUnwrap(sink.uploads.first)
        XCTAssertNotEqual(second.resource, first.resource)
        XCTAssertEqual(Array(second.pixels.prefix(4)), [0, 0, 128, 128])
        XCTAssertEqual(sink.released, [])
        XCTAssertFalse(record().animates)
        XCTAssertEqual(sink.released, [first.resource])
        record()
        XCTAssertEqual(sink.released, [])
        XCTAssertEqual(mirror.resources.imageCount, 1)
        mirror.reset()
        record()
        XCTAssertEqual(sink.uploads.count, 1)
    }

    func testAnImageThatReturnsReusesItsTexture() throws {
        let layer = box(0, 0, 40, 40), picture = try image(4, 4)
        layer.contents = picture
        record()
        let first = try XCTUnwrap(sink.uploads.first)
        for _ in 0 ..< 5 { record() }
        layer.isHidden = true
        for _ in 0 ..< 10 {
            record()
            XCTAssertEqual(sink.released, [])
        }
        XCTAssertFalse(record().animates)
        layer.isHidden = false
        record()
        XCTAssertEqual(sink.uploads.count, 0)
        XCTAssertEqual(sink.images.map(\.resource), [first.resource])
    }

    func testConversionQueuePreservesUploadOrderAcrossIdleFrames() throws {
        let resources = GPUIMirrorResources()
        let layer = box(0, 0, 40, 40)
        var expected: [GPUIResource] = []
        for count in [0, 0, 0, 0, 1, 0, 5, 0, 2] {
            resources.beginFrame()
            for index in 0 ..< count {
                let source = try image(4 + index, 4)
                let shown = try XCTUnwrap(resources.picture(source, in: layer))
                expected.append(shown.resource)
            }
            resources.register(in: sink)
            XCTAssertEqual(sink.uploads.map(\.resource), expected)
            XCTAssertEqual(resources.work.conversions.count, expected.count)
            XCTAssertEqual(resources.work.conversions.bytes, sink.uploads.reduce(0) { $0 + $1.bgra.count })
        }
    }

    func testResetReleasesAnUnusedPreparedImage() throws {
        let resources = GPUIMirrorResources()
        weak var held: CGImage?
        try autoreleasepool {
            let source = try image(4, 4)
            held = source
            resources.prepare(source)
        }
        XCTAssertEqual(resources.imageCount, 1)
        XCTAssertNotNil(held)
        resources.reset()
        XCTAssertNil(held)
    }

    func testAPicturePlayingOutOfSightKeepsOnlyItsLastPreparedImage() throws {
        let layer = box(0, 2000, 40, 40), pictures = try (0 ..< 6).map { _ in try image(4, 4) }
        for picture in pictures {
            layer.contents = picture
            record()
        }
        XCTAssertEqual(mirror.resources.imageCount, 1)
        XCTAssertEqual(sink.uploads.count, 0)
        layer.frame.origin.y = 0
        record()
        XCTAssertEqual(sink.uploads.count, 1)
        XCTAssertEqual(mirror.resources.imageCount, 1)
    }

    func testALayerShowsAnImageAnotherLayerStoppedWaitingFor() throws {
        let first = box(0, 2000, 40, 40), second = box(0, 2100, 40, 40), shared = try image(4, 4)
        first.contents = shared
        second.contents = shared
        record()
        first.contents = try image(4, 4)
        record()
        second.frame.origin.y = 0
        record()
        XCTAssertEqual(sink.uploads.count, 1)
        XCTAssertEqual(mirror.resources.imageCount, 2)
    }

    func testSpareTexturesStayWithinTheirBudgetAndDropTheOldestFirst() throws {
        let side = 512, count = 12
        let pictures = try (0 ..< count).map { _ in try image(side, side) }
        let layer = box(0, 0, 40, 40)
        var uploaded: [GPUIResource] = [], released: [GPUIResource] = []
        for picture in pictures {
            layer.contents = picture
            for _ in 0 ... GPUIMirrorResources.quickFrames {
                record()
                uploaded += sink.uploads.map(\.resource)
                released += sink.released
            }
        }
        layer.isHidden = true
        for _ in 0 ..< 4 {
            record()
            released += sink.released
        }
        let kept = GPUIMirrorResources.spareBytes / (side * side * 4)
        XCTAssertEqual(uploaded.count, count)
        XCTAssertEqual(mirror.resources.imageCount, kept)
        XCTAssertEqual(released, Array(uploaded.prefix(count - kept)))
    }

    private func play(_ pictures: [CGImage], in layer: CALayer, frames: Int = 1) -> (uploads: Int, released: Int) {
        var uploads = 0, released = 0
        for picture in pictures {
            layer.contents = picture
            for _ in 0 ..< frames {
                record()
                uploads += sink.uploads.count
                released += sink.released.count
            }
        }
        return (uploads, released)
    }

    func testFramesOfALoopAreUploadedOnce() throws {
        let pictures = try (0 ..< 6).map { _ in try image(4, 4) }
        let layer = box(0, 0, 40, 40)
        XCTAssertEqual(play(pictures, in: layer, frames: 2).uploads, 6)
        XCTAssertLessThanOrEqual(play(pictures, in: layer, frames: 2).uploads, 1)
        for _ in 0 ..< 3 {
            let loop = play(pictures, in: layer, frames: 2)
            XCTAssertEqual(loop.uploads, 0)
            XCTAssertEqual(loop.released, 0)
        }
        XCTAssertEqual(mirror.resources.imageCount, 6)
    }

    func testALoopThatMakesNewImagesForItsFramesUploadsEachFrameOnce() throws {
        let enabled = LoomGPUIHost.enabled
        LoomGPUIHost.enabled = true
        defer { LoomGPUIHost.enabled = enabled }
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        func frames(_ shade: UInt8) throws -> [CGImage] {
            try (0 ..< 6).map { index in
                var pixels = [UInt8](repeating: shade, count: 4 * 64)
                pixels[64 * (index / 4) + 4 * (index % 4) + 3] = 255
                return try XCTUnwrap(LoomBitmap.image(pixels, width: 4, height: 4, bytesPerRow: 64, space: space))
            }
        }
        let layer = box(0, 0, 40, 40)
        XCTAssertEqual(play(try frames(9), in: layer, frames: 2).uploads, 6)
        XCTAssertLessThanOrEqual(play(try frames(9), in: layer, frames: 2).uploads, 1)
        XCTAssertEqual(play(try frames(9), in: layer, frames: 2).uploads, 0)
        XCTAssertEqual(play(try frames(10), in: layer, frames: 2).uploads, 6)
    }

    func testPicturesThatOnlyPassByAreNotKeptAsLoops() throws {
        let pictures = try (0 ..< 6).map { _ in try image(4, 4) }
        for picture in pictures {
            let layer = box(0, 0, 40, 40)
            layer.contents = picture
            record()
            layer.removeFromSuperlayer()
        }
        for _ in 0 ..< 3 { record() }
        XCTAssertEqual(mirror.resources.imageCount, 0)
    }

    func testLoopsStayWithinTheirBudgetAndKeepWhatTheyHave() throws {
        let side = 512, fits = GPUIMirrorResources.loopBytes / (side * side * 4)
        let pictures = try (0 ..< fits + 10).map { _ in try image(side, side) }
        let layer = box(0, 0, 40, 40)
        for _ in 0 ..< 3 { _ = play(pictures, in: layer) }
        for _ in 0 ..< 2 {
            XCTAssertLessThanOrEqual(play(pictures, in: layer).uploads, 10)
            XCTAssertLessThanOrEqual(mirror.resources.imageCount, fits + 3)
        }
    }

    func testLoopsThatStopOrLoseTheirImagesAreReleased() throws {
        let layer = box(0, 0, 40, 40)
        var pictures = try (0 ..< 6).map { _ in try image(4, 4) }
        for _ in 0 ..< 3 { _ = play(pictures, in: layer) }
        layer.contents = nil
        for _ in 0 ..< GPUIMirrorResources.loopFrames / 2 { record() }
        XCTAssertGreaterThanOrEqual(mirror.resources.imageCount, 5)
        for _ in 0 ..< GPUIMirrorResources.loopFrames { record() }
        XCTAssertEqual(mirror.resources.imageCount, 0)
        for _ in 0 ..< 3 { _ = play(pictures, in: layer) }
        layer.contents = nil
        pictures.removeAll()
        CATransaction.flush()
        for _ in 0 ..< GPUIMirrorResources.loopSweep + 2 { record() }
        XCTAssertEqual(mirror.resources.imageCount, 0)
    }

    func testASpareTextureIsReleasedWithItsImage() throws {
        let layer = box(0, 0, 40, 40)
        var pictures = [try image(4, 4)]
        layer.contents = pictures[0]
        record()
        let first = try XCTUnwrap(sink.uploads.first)
        for _ in 0 ..< 5 { record() }
        layer.contents = nil
        for _ in 0 ..< 4 { record() }
        XCTAssertEqual(mirror.resources.imageCount, 1)
        pictures.removeAll()
        CATransaction.flush()
        record()
        XCTAssertEqual(sink.released, [first.resource])
        XCTAssertEqual(mirror.resources.imageCount, 0)
    }

    func testMatchingDisplayImagesShareOneUpload() throws {
        let images = GPUIDisplayImages()
        func photo(_ corner: CGFloat = 0) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(data: nil, width: 96, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: LoomRasterSpace.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(rect(0, 0, 96, 96))
            context.setFillColor(CGColor(gray: corner, alpha: 1))
            context.fill(rect(0, 0, 1, 1))
            return try XCTUnwrap(context.makeImage())
        }
        let first = images.matching(try photo())
        let second = images.matching(try photo())
        let changed = images.matching(try photo(1))
        XCTAssertTrue(first === second)
        XCTAssertFalse(first === changed)
        box(0, 0, 40, 40).contents = first
        box(50, 0, 40, 40).contents = second
        box(100, 0, 40, 40).contents = changed
        record()
        XCTAssertEqual(sink.uploads.count, 2)
        XCTAssertEqual(sink.images.count, 3)
    }

    func testConcurrentDisplayImageMatchesVerifyUnsampledPixels() throws {
        let images = GPUIDisplayImages()
        func photo(_ x: Int) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(data: nil, width: 96, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: LoomRasterSpace.sRGB, bitmapInfo: LoomBitmap.bgra))
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: x, y: 8, width: 1, height: 1))
            return try XCTUnwrap(context.makeImage())
        }
        let originals = try (1...8).map(photo)
        let copies = try (1...8).map(photo)
        for image in originals {
            XCTAssertTrue(images.matching(image) === image)
        }
        DispatchQueue.concurrentPerform(iterations: 256) { i in
            let index = i % copies.count
            XCTAssertTrue(images.matching(copies[index]) === originals[index])
        }
    }

    func testOpaqueDisplayImagesUploadTheirStoredPixels() throws {
        let format = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        func picture() throws -> CGImage {
            let context = try XCTUnwrap(CGContext(data: nil, width: 100, height: 64, bitsPerComponent: 8, bytesPerRow: 448,
                                                  space: LoomRasterSpace.sRGB, bitmapInfo: format))
            context.setFillColor(CGColor(srgbRed: 1, green: 0.5, blue: 0.25, alpha: 1))
            context.fill(rect(10, 10, 40, 30))
            return try XCTUnwrap(context.makeImage())
        }
        let source = try picture()
        let images = GPUIDisplayImages()
        let display = images.matching(source)
        XCTAssertTrue(images.matching(display) === display)
        XCTAssertTrue(images.matching(try picture()) === display)
        XCTAssertEqual(display.alphaInfo, .noneSkipFirst)
        let layer = box(0, 0, 40, 40)
        func upload(_ image: CGImage) throws -> (stride: Int, rows: [UInt8]) {
            layer.contents = image
            record()
            let upload = try XCTUnwrap(sink.uploads.first)
            let pixels = [UInt8](upload.bgra)
            let rows = (0 ..< upload.height).flatMap { pixels[($0 * upload.bytesPerRow) ..< ($0 * upload.bytesPerRow + upload.width * 4)] }
            return (upload.bytesPerRow, rows)
        }
        let drawn = try upload(source), stored = try upload(display)
        XCTAssertEqual(drawn.stride, 400)
        XCTAssertEqual(stored.stride, 448)
        XCTAssertEqual(stored.rows, drawn.rows)
        XCTAssertTrue(stride(from: 3, to: stored.rows.count, by: 4).allSatisfy { stored.rows[$0] == 255 })
    }

    func testDisplayImageLookupDoesNotRetainImages() throws {
        let images = GPUIDisplayImages()
        weak var released: CGImage?
        try autoreleasepool {
            let context = try XCTUnwrap(CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: LoomRasterSpace.sRGB, bitmapInfo: LoomBitmap.bgra))
            let source = try XCTUnwrap(context.makeImage())
            released = images.matching(source)
            XCTAssertTrue(released === source)
        }
        XCTAssertNil(released)
    }

    func testStoredPixelsMatchDrawnPixels() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 8, bitsPerComponent: 8, bytesPerRow: 64,
                                              space: LoomRasterSpace.sRGB, bitmapInfo: LoomBitmap.bgra))
        for x in 0 ..< 16 {
            for y in 0 ..< 8 {
                context.setFillColor(CGColor(srgbRed: CGFloat(x) / 16, green: CGFloat(y) / 8, blue: 0.25, alpha: x % 3 == 0 ? 0.5 : 1))
                context.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        let whole = try XCTUnwrap(context.makeImage())
        let display = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let sources = [whole, try XCTUnwrap(whole.copy(colorSpace: display))] + (try [
            CGRect(x: 5, y: 2, width: 8, height: 4), CGRect(x: 5, y: 0, width: 8, height: 8), CGRect(x: 0, y: 3, width: 16, height: 5),
            CGRect(x: 0, y: 0, width: 16, height: 3), CGRect(x: 0, y: 0, width: 8, height: 8)
        ].map { try XCTUnwrap(whole.cropping(to: $0)) })
        let layer = box(0, 0, 40, 40)
        for source in sources {
            layer.contents = source
            record()
            let upload = try XCTUnwrap(sink.uploads.first)
            XCTAssertEqual([upload.width, upload.height], [source.width, source.height])
            XCTAssertEqual(upload.pixels.count, upload.bytesPerRow * upload.height)
            let drawn = try XCTUnwrap(CGContext(data: nil, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: source.width * 4,
                                                space: LoomRasterSpace.sRGB, bitmapInfo: LoomBitmap.bgra))
            drawn.interpolationQuality = .none
            drawn.setBlendMode(.copy)
            drawn.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
            let expected = [UInt8](try XCTUnwrap(drawn.makeImage()?.dataProvider?.data as Data?))
            let pixels = [UInt8](upload.pixels)
            let rows = (0 ..< upload.height).flatMap { pixels[($0 * upload.bytesPerRow) ..< ($0 * upload.bytesPerRow + upload.width * 4)] }
            XCTAssertEqual(rows, expected)
        }
    }

    func testUploadKeepsThePixelsOfAPictureWhoseBufferChanges() throws {
        for info in [LoomBitmap.bgra, CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue] {
            let buffer = NSMutableData(data: Data(repeating: 255, count: 16 * 8 * 4))
            let image = try XCTUnwrap(CGImage(width: 16, height: 8, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 64, space: LoomRasterSpace.sRGB,
                                              bitmapInfo: CGBitmapInfo(rawValue: info), provider: XCTUnwrap(CGDataProvider(data: buffer)),
                                              decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            box(0, 0, 40, 40).contents = image
            record()
            let upload = try XCTUnwrap(sink.uploads.first)
            buffer.resetBytes(in: NSRange(location: 0, length: buffer.length))
            XCTAssertEqual(upload.pixels, Data(repeating: 255, count: 16 * 8 * 4))
        }
    }

    func testLargeImagesConvertOffTheMainThread() throws {
        mirror.resources.asynchronousPixels = 100
        box(0, 0, 40, 40).contents = try image(20, 20)
        XCTAssertTrue(record().animates)
        XCTAssertEqual(sink.items, [])
        let deadline = Date(timeIntervalSinceNow: 5)
        while sink.uploads.isEmpty, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            record()
        }
        XCTAssertEqual(sink.uploads.count, 1)
        XCTAssertEqual(sink.images.count, 1)
        XCTAssertFalse(record().animates)
    }

    func testALayerKeepsItsImageWhileALargeReplacementConverts() throws {
        mirror.resources.asynchronousPixels = 100
        let layer = box(0, 0, 40, 40)
        layer.contents = try image(10, 10)
        record()
        let first = try XCTUnwrap(sink.images.first?.resource)
        layer.contents = try image(20, 20)
        record()
        XCTAssertEqual(sink.images.map(\.resource), [first])
        layer.contents = try image(30, 30)
        record()
        record()
        XCTAssertEqual(sink.images.map(\.resource), [first])
        let deadline = Date(timeIntervalSinceNow: 5)
        while sink.uploads.isEmpty, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            record()
        }
        XCTAssertEqual(sink.uploads.map(\.width), [20])
        XCTAssertEqual(sink.images.map(\.resource), sink.uploads.map(\.resource))
        layer.contents = try image(5, 5)
        record()
        XCTAssertEqual(sink.uploads.map(\.width), [5])
        XCTAssertEqual(sink.images.map(\.resource), sink.uploads.map(\.resource))
    }

    func testDrawnLayersAreRasterizedAndRefreshed() throws {
        final class Drawn: CALayer {
            var fill = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
            override func draw(in context: CGContext) {
                context.setFillColor(fill)
                context.fill(bounds)
            }
        }
        let layer = Drawn()
        layer.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        layer.contentsScale = 2
        root.addSublayer(layer)
        layer.setNeedsDisplay()
        layer.displayIfNeeded()
        record()
        let upload = try XCTUnwrap(sink.uploads.first)
        XCTAssertEqual([upload.width, upload.height], [20, 20])
        XCTAssertEqual(Array(upload.pixels.prefix(4)), [0, 0, 255, 255])
        record()
        XCTAssertEqual(sink.uploads.count, 0)
        layer.fill = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        layer.setNeedsDisplay()
        layer.displayIfNeeded()
        record()
        XCTAssertEqual(sink.uploads.first.map { Array($0.pixels.prefix(4)) }, [255, 0, 0, 255])
    }

    func testTypedTextIsNotStretchedWhenItsLayerGrows() throws {
        final class RetinaWindow: NSWindow {
            override var backingScaleFactor: CGFloat { 2 }
        }
        let window = RetinaWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = try XCTUnwrap(window.contentView)
        host.wantsLayer = true
        let view = LoomView(document: Document(nodes: [Node(kind: .spacer)]), trust: .app, usesContextInk: true)
        view.frame = CGRect(x: 10, y: 20, width: 300, height: 40)
        view.wantsLayer = true
        host.addSubview(view)
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.red]
        let editor = LoomTextKitEditor(attributes: attributes)
        editor.caretBlinkInterval = 0
        editor.attach(to: view)
        window.displayIfNeeded()
        let root = try XCTUnwrap(host.layer), layer = try XCTUnwrap(view.layer)
        var pictures: [GPUIResource: GPUIImageUpload] = [:]
        func display(_ layer: CALayer) {
            layer.displayIfNeeded()
            layer.sublayers?.forEach(display)
        }
        func ink() throws -> CGRect {
            mirror.frame(root: root, size: host.bounds.size, scale: 2, time: 1, sink: sink)
            for upload in sink.uploads { pictures[upload.resource] = upload }
            var ink = CGRect.null
            for image in sink.images {
                let picture = try XCTUnwrap(pictures[image.resource])
                let x = image.rect.width / CGFloat(picture.width), y = image.rect.height / CGFloat(picture.height)
                for row in 0 ..< picture.height {
                    for column in 0 ..< picture.width where picture.pixels[picture.pixels.startIndex + row * picture.bytesPerRow + column * 4 + 3] > 40 {
                        ink = ink.union(CGRect(x: image.rect.minX + CGFloat(column) * x, y: image.rect.minY + CGFloat(row) * y, width: x, height: y))
                    }
                }
            }
            return ink
        }
        for text in ["ког", "когда", "когда придёт", "ког"] {
            editor.setAttributedText(NSAttributedString(string: text, attributes: attributes))
            layer.setNeedsDisplay()
            display(layer)
            let ink = try ink(), size = (text as NSString).size(withAttributes: attributes)
            XCTAssertEqual(ink.minX, 11, accuracy: 2, text)
            XCTAssertEqual(ink.width, size.width, accuracy: 4, text)
            XCTAssertLessThanOrEqual(ink.height, size.height + 1, text)
        }
        _ = try ink()
        XCTAssertEqual(sink.uploads.count, 0)
    }

    func testMaskRecordsAndPlainMaskClip() throws {
        let layer = box(0, 0, 40, 40, red)
        let mask = CALayer()
        mask.frame = CGRect(x: 5, y: 5, width: 20, height: 20)
        mask.cornerRadius = 5
        mask.backgroundColor = color(0x000000FF)
        layer.mask = mask
        record()
        XCTAssertEqual(sink.items, [
            .pushClip(rect(5, 5, 20, 20), .init(topLeft: 5, topRight: 5, bottomRight: 5, bottomLeft: 5)),
            .quad(.init(rect: rect(0, 0, 40, 40), fill: red)), .popClip,
        ])
        mask.contents = try image(20, 20)
        record()
        XCTAssertEqual(sink.items.count, 6)
        XCTAssertEqual(sink.items.first, .beginMask)
        XCTAssertEqual(sink.items[3], .maskContent)
        XCTAssertEqual(sink.items.last, .endMask)
        layer.mask = CAShapeLayer()
        record()
        XCTAssertEqual(sink.items, [.quad(.init(rect: rect(0, 0, 40, 40), fill: red))])
        XCTAssertEqual(mirror.statistics.unsupported, 1)
    }

    func testNativeLayersAreReportedInRootCoordinates() {
        root.isGeometryFlipped = false
        let clip = box(10, 10, 50, 50)
        clip.masksToBounds = true
        let metal = CAMetalLayer()
        metal.frame = CGRect(x: 20, y: 20, width: 100, height: 100)
        clip.addSublayer(metal)
        let video = AVPlayerLayer()
        video.frame = CGRect(x: 100, y: 0, width: 20, height: 20)
        video.transform = CATransform3DMakeRotation(.pi / 2, 0, 0, 1)
        root.addSublayer(video)
        let natives = record().natives
        XCTAssertEqual(sink.items, [])
        XCTAssertEqual(natives.count, 2)
        XCTAssertEqual(natives.first, rect(30, 30, 30, 30))
        XCTAssertEqual(natives.last?.minX ?? 0, 100, accuracy: 1e-6)
        XCTAssertEqual(natives.last?.minY ?? 1, 0, accuracy: 1e-6)
    }

    func testGlassPaintsOneRoundedFillAndContainersPaintNothing() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("needs Liquid Glass") }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        host.wantsLayer = true
        window.contentView = host
        let tier = LoomGlassHostView(frame: host.bounds)
        tier.wantsLayer = true
        host.addSubview(tier)
        let container = NSGlassEffectContainerView(frame: host.bounds)
        let members = NSView(frame: host.bounds)
        container.contentView = members
        tier.addSubview(container)
        let glass = NSGlassEffectView(frame: CGRect(x: 20, y: 20, width: 100, height: 40))
        glass.cornerRadius = 20
        glass.tintColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5)
        let content = NSView(frame: glass.bounds)
        content.wantsLayer = true
        content.layer?.backgroundColor = color(green)
        glass.contentView = content
        members.addSubview(glass)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        final class Fill: GPUIMirrorHook {
            func paint(_ node: GPUIMirrorNode, in mirror: GPUIMirror) -> GPUIMirrorPainted {
                mirror.emit(.quad(.init(rect: node.rect, radii: node.radii, fill: 0xFFFFFFFF)))
                return .paint
            }
        }
        mirror.hook = Fill()
        mirror.frame(root: try XCTUnwrap(host.layer), size: host.bounds.size, scale: 2, time: 1, sink: sink)
        let radii = GPUIRadii(topLeft: 20, topRight: 20, bottomRight: 20, bottomLeft: 20)
        XCTAssertEqual(sink.quads.map(\.fill), [0xFFFFFFFF, 0xFF000080, green])
        XCTAssertEqual(sink.quads.prefix(2).map(\.radii), [radii, radii])
        XCTAssertEqual(sink.quads.first?.rect.size, CGSize(width: 100, height: 40))
    }

    func testSystemMaterialBackdropsAreNotReportedAsMissedChanges() throws {
        let backdrop = try XCTUnwrap((NSClassFromString("CABackdropLayer") as? NSObject.Type)?.init() as? CALayer)
        let effect = NSVisualEffectView()
        let material = box(0, 0, 100, 40)
        material.delegate = try XCTUnwrap(effect as Any as? CALayerDelegate)
        let container = CALayer()
        container.frame = material.bounds
        container.addSublayer(backdrop)
        material.addSublayer(container)
        for _ in 0 ..< 4 { record() }
        XCTAssertEqual(mirror.missedChanges, 0)
        withExtendedLifetime(effect) {}
    }

    func testTextViewsAreNative() {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        host.wantsLayer = true
        window.contentView = host
        let text = NSTextView(frame: CGRect(x: 10, y: 20, width: 30, height: 40))
        text.wantsLayer = true
        host.addSubview(text)
        window.displayIfNeeded()
        guard let layer = host.layer, text.layer != nil else { return XCTFail("no layers") }
        let result = mirror.frame(root: layer, size: host.bounds.size, scale: 2, time: 1, sink: sink)
        XCTAssertEqual(result.natives, [CGRect(x: 10, y: 20, width: 30, height: 40)])
    }

    func testAnimationsUsePresentationValues() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 8, height: 8, mipmapped: false)
        descriptor.usage = [.renderTarget]
        let renderer = CARenderer(mtlTexture: try XCTUnwrap(device.makeTexture(descriptor: descriptor)))
        renderer.layer = root
        defer { renderer.layer = nil }
        let layer = box(0, 0, 10, 10, red)
        layer.speed = 0
        layer.timeOffset = 1
        let move = CABasicAnimation(keyPath: "position.x")
        move.fromValue = 5
        move.toValue = 105
        move.duration = 1
        move.timeOffset = 0.5
        layer.add(move, forKey: "move")
        CATransaction.flush()
        XCTAssertTrue(record().animates)
        XCTAssertEqual(sink.quads.first?.rect.minX ?? 0, 50, accuracy: 0.01)
        XCTAssertEqual(layer.position.x, 5)
        layer.removeAllAnimations()
        CATransaction.flush()
        XCTAssertFalse(record().animates)
        XCTAssertEqual(sink.quads.first?.rect.minX, 0)
    }

    private final class CountingLayer: LoomLayer {
        private(set) var copies = 0

        override func presentation() -> Self? {
            copies += 1
            return super.presentation()
        }
    }

    private func attached() throws -> CARenderer {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 8, height: 8, mipmapped: false)
        descriptor.usage = [.renderTarget]
        let texture = try XCTUnwrap(MTLCreateSystemDefaultDevice()?.makeTexture(descriptor: descriptor))
        let renderer = CARenderer(mtlTexture: texture)
        renderer.layer = root
        return renderer
    }

    private func moving(_ frame: CGRect, _ animations: CAAnimation..., contents: CGImage? = nil) -> CountingLayer {
        let layer = CountingLayer()
        layer.frame = frame
        layer.backgroundColor = color(red)
        if let contents {
            layer.contents = contents
            layer.contentsGravity = .center
        }
        root.addSublayer(layer)
        for (index, animation) in animations.enumerated() {
            animation.duration = 1000
            layer.add(animation, forKey: "a\(index)")
        }
        return layer
    }

    private func basic(_ path: String, _ from: Any?, _ to: Any?) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: path)
        animation.fromValue = from
        animation.toValue = to
        return animation
    }

    private func frames(_ path: String, _ values: [Any], curve: CAMediaTimingFunction? = nil) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: path)
        animation.values = values
        animation.timingFunctions = curve.map { Array(repeating: $0, count: values.count - 1) }
        return animation
    }

    func testAnimatedLayersThatStayOutsideAreNotCopied() throws {
        let renderer = try attached()
        defer { renderer.layer = nil }
        let away = CGRect(x: 0, y: 300, width: 20, height: 20)
        let layers = [
            moving(away, basic("opacity", 0, 1)),
            moving(away, frames("transform.scale", [1, 1.5, 0.9, 1]), frames("transform.rotation.z", [0, -0.3, 0.2, 0])),
            moving(away, basic("transform.scale", 1, 3), basic("backgroundColor", color(red), color(green))),
            moving(away, basic("opacity", 0, 1), contents: try image(80, 80)),
            moving(away, basic("position", CGPoint(x: 10, y: 310), CGPoint(x: 90, y: 200))),
        ]
        let clipping = moving(away, basic("opacity", 0, 1))
        clipping.masksToBounds = true
        box(0, -300, 20, 20, blue, in: clipping)
        let inside = moving(CGRect(x: 10, y: 10, width: 20, height: 20), basic("opacity", 1, 1))
        CATransaction.flush()

        XCTAssertTrue(record().animates)
        let copies = layers.map(\.copies)
        XCTAssertTrue(record().animates)
        XCTAssertEqual(layers.map(\.copies), copies)
        XCTAssertEqual(clipping.copies, 0)
        XCTAssertEqual(mirror.statistics.skipped, 6)
        XCTAssertEqual(sink.quads.map(\.rect), [CGRect(x: 10, y: 10, width: 20, height: 20)])
        CATransaction.setDisableActions(true)
        root.sublayerTransform = CATransform3DMakeTranslation(0, -290, 0)
        CATransaction.flush()
        record()
        XCTAssertEqual(sink.quads.count, 3)
    }

    func testAnimatedLayersThatMayComeIntoViewAreDrawn() throws {
        let renderer = try attached()
        defer { renderer.layer = nil }
        let below = CGRect(x: 0, y: 110, width: 20, height: 20)
        let overshoot = CAMediaTimingFunction(controlPoints: 0.3, 3, 0.6, 1)
        let additive = frames("transform.scale", [2, 2])
        additive.isAdditive = true
        let shadowed = moving(below, basic("opacity", 1, 1))
        shadowed.shadowOpacity = 1
        let parent = moving(below, basic("opacity", 1, 1))
        box(0, -50, 10, 10, blue, in: parent)
        let layers = [
            moving(below, basic("position", CGPoint(x: 50, y: 50), CGPoint(x: 50, y: 50))),
            moving(below, basic("position", CGPoint(x: 10, y: 90), CGPoint(x: 10, y: 200)), basic("opacity", 1, 1)),
            moving(below, frames("position", [CGPoint(x: 10, y: 120), CGPoint(x: 10, y: 200)], curve: overshoot)),
            moving(below, basic("transform.translation.y", -60, -60)),
            moving(below, basic("transform.scale", 4, 4)),
            moving(below, frames("transform.scale", [1, 1.5], curve: overshoot)),
            moving(below, additive),
            moving(below, basic("transform.scale", nil, 1)),
            moving(below, basic("opacity", 1, 1), contents: try image(100, 100)),
            shadowed,
            parent,
        ]
        CATransaction.flush()

        record()
        XCTAssertEqual(sink.images.count, 1)
        XCTAssertTrue(sink.quads.contains { $0.fill == blue })
        XCTAssertTrue(sink.quads.contains { $0.rect == CGRect(x: 40, y: 40, width: 20, height: 20) })
        XCTAssertTrue(sink.quads.contains { $0.rect == CGRect(x: 0, y: 50, width: 20, height: 20) })
        XCTAssertTrue(sink.quads.contains { $0.rect == CGRect(x: -30, y: 80, width: 80, height: 80) })
    }

    func testLayersAreCheckedAgainWhenAnimationsChange() throws {
        let renderer = try attached()
        defer { renderer.layer = nil }
        let layer = moving(CGRect(x: 0, y: 300, width: 20, height: 20), basic("opacity", 0, 1))
        CATransaction.flush()
        XCTAssertTrue(record().animates)
        XCTAssertEqual(layer.copies, 0)

        layer.removeAllAnimations()
        XCTAssertFalse(record().animates)

        layer.animating = true
        layer.curve = LoomCurve(kind: .timing("easeOut"), duration: 1000, delay: 0)
        layer.position = CGPoint(x: 10, y: 400)
        XCTAssertFalse(layer.animationKeys()?.isEmpty ?? true)
        XCTAssertTrue(record().animates)
        XCTAssertEqual(mirror.statistics.skipped, 0)
    }

    func testOffscreenGroupsAreSkippedUntilTheyChange() {
        let row = LoomLayer()
        row.frame = CGRect(x: 0, y: 300, width: 200, height: 40)
        root.addSublayer(row)
        let cell = LoomLayer()
        cell.frame = CGRect(x: 10, y: 5, width: 100, height: 30)
        row.addSublayer(cell)
        let label = LoomLayer()
        label.frame = CGRect(x: 5, y: 5, width: 20, height: 20)
        label.backgroundColor = color(red)
        cell.addSublayer(label)

        for _ in 0 ..< 2 {
            record()
            XCTAssertEqual(sink.items, [])
        }
        XCTAssertEqual(mirror.statistics.visited, 1)
        label.position.y -= 290
        record()
        XCTAssertEqual(sink.quads.map(\.rect), [rect(15, 20, 20, 20)])
        label.position.y += 290
        for _ in 0 ..< 2 {
            record()
            XCTAssertEqual(sink.items, [])
        }
        XCTAssertEqual(mirror.statistics.visited, 1)

        let added = LoomLayer()
        added.frame = CGRect(x: 0, y: -290, width: 10, height: 10)
        added.backgroundColor = color(green)
        label.addSublayer(added)
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [green])
        added.removeFromSuperlayer()
        row.position.y -= 300
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [red])
    }

    func testEveryChangeThatBringsAnOffscreenGroupIntoViewIsDrawn() throws {
        let tall = try image(20, 800)
        let up = CATransform3DMakeTranslation(0, -290, 0)
        typealias Change = (_ row: LoomLayer, _ cell: LoomLayer, _ label: LoomLayer) -> Void
        let none: Change = { _, _, _ in }
        let filled: Change = { _, _, label in
            label.contents = tall
            label.contentsGravity = .center
        }
        let shadowed: Change = { _, _, label in
            label.shadowColor = self.color(self.blue)
            label.shadowRadius = 0
            label.shadowOpacity = 1
        }
        func extra() -> LoomLayer {
            let layer = LoomLayer()
            layer.frame = CGRect(x: 0, y: -290, width: 20, height: 20)
            layer.backgroundColor = color(green)
            return layer
        }
        let cases: [(name: String, before: Change, change: Change)] = [
            ("position", none, { _, _, label in label.position.y -= 290 }),
            ("size", none, { _, _, label in label.bounds.size.height = 700 }),
            ("origin", none, { _, cell, _ in cell.bounds.origin.y = 290 }),
            ("flip", { _, _, label in label.position.y = 320 }, { _, cell, _ in cell.isGeometryFlipped = true }),
            ("transform", none, { _, cell, _ in cell.transform = up }),
            ("another transform", { _, cell, _ in cell.transform = CATransform3DMakeScale(2, 2, 1) }, { _, cell, _ in cell.transform = up }),
            ("sublayer transform", none, { _, cell, _ in cell.sublayerTransform = up }),
            ("sublayer transform of the group", none, { row, _, _ in row.sublayerTransform = up }),
            ("anchor point", none, { _, cell, _ in cell.anchorPoint.y = 10 }),
            ("clip", { _, cell, label in
                cell.masksToBounds = true
                label.position.y -= 290
            }, { _, cell, _ in cell.masksToBounds = false }),
            ("contents", { _, _, label in label.contentsGravity = .center }, { _, _, label in label.contents = tall }),
            ("gravity", { _, _, label in label.contents = tall }, { _, _, label in label.contentsGravity = .center }),
            ("scale", { row, cell, label in
                filled(row, cell, label)
                label.contentsScale = 20
            }, { _, _, label in label.contentsScale = 1 }),
            ("contents rectangle", { row, cell, label in
                filled(row, cell, label)
                label.contentsRect.size.height = 0.05
            }, { _, _, label in label.contentsRect.size.height = 1 }),
            ("shadow", { row, cell, label in
                shadowed(row, cell, label)
                label.shadowOpacity = 0
                label.shadowOffset.height = -290
            }, { _, _, label in label.shadowOpacity = 1 }),
            ("shadow offset", shadowed, { _, _, label in label.shadowOffset.height = -290 }),
            ("shadow radius", shadowed, { _, _, label in label.shadowRadius = 100 }),
            ("shadow path", shadowed, { _, _, label in label.shadowPath = CGPath(rect: CGRect(x: 0, y: -290, width: 9, height: 9), transform: nil) }),
            ("hidden", { _, _, label in
                label.isHidden = true
                label.position.y -= 290
            }, { _, _, label in label.isHidden = false }),
            ("opacity", { _, _, label in
                label.opacity = 0
                label.position.y -= 290
            }, { _, _, label in label.opacity = 1 }),
            ("animation", none, { _, _, label in
                let point = CGPoint(x: label.position.x, y: label.position.y - 290)
                let animation = self.basic("position", point, point)
                animation.duration = 1000
                label.add(animation, forKey: "a")
            }),
            ("added", none, { _, _, label in label.addSublayer(extra()) }),
            ("inserted at", none, { _, cell, _ in cell.insertSublayer(extra(), at: 0) }),
            ("inserted below", none, { _, cell, label in cell.insertSublayer(extra(), below: label) }),
            ("inserted above", none, { _, cell, label in cell.insertSublayer(extra(), above: label) }),
            ("replaced", none, { _, cell, label in cell.replaceSublayer(label, with: extra()) }),
        ]
        let renderer = try attached()
        defer { renderer.layer = nil }
        for (name, before, change) in cases {
            root.sublayers = nil
            let row = LoomLayer(), cell = LoomLayer(), label = LoomLayer()
            row.frame = CGRect(x: 0, y: 300, width: 200, height: 40)
            cell.frame = CGRect(x: 10, y: 5, width: 100, height: 30)
            label.frame = CGRect(x: 5, y: 5, width: 20, height: 20)
            label.backgroundColor = color(red)
            root.addSublayer(row)
            row.addSublayer(cell)
            cell.addSublayer(label)
            before(row, cell, label)
            CATransaction.flush()
            for _ in 0 ..< 2 {
                record()
                XCTAssertEqual(sink.items, [], name)
            }
            XCTAssertEqual(mirror.statistics.visited, 1, name)
            change(row, cell, label)
            CATransaction.flush()
            record()
            XCTAssertFalse(sink.items.isEmpty, name)
        }
    }

    func testGravityHasTheNamesOfCoreAnimation() {
        let names: [(CALayerContentsGravity, LoomGravity)] = [
            (.resize, .resize), (.resizeAspect, .aspect), (.resizeAspectFill, .fill), (.center, .center), (.left, .left), (.right, .right),
            (.top, .top), (.bottom, .bottom), (.topLeft, .topLeft), (.topRight, .topRight), (.bottomLeft, .bottomLeft), (.bottomRight, .bottomRight),
        ]
        for (name, gravity) in names {
            XCTAssertEqual(LoomGravity(name), gravity, name.rawValue)
            let layer = LoomLayer()
            XCTAssertEqual(layer.gravity, .resize)
            layer.contentsGravity = name
            XCTAssertEqual(layer.gravity, gravity, name.rawValue)
        }
    }

    func testDepthAndSublayerTransformFollowTheLayer() {
        let back = LoomLayer(), front = LoomLayer(), inner = LoomLayer()
        for layer in [front, back] {
            layer.frame = CGRect(x: 0, y: 0, width: 50, height: 50)
            root.addSublayer(layer)
        }
        func depths() -> [UInt32] {
            record()
            return sink.items.compactMap { item in
                guard case let .quad(quad) = item else { return nil }
                return quad.fill
            }
        }
        front.backgroundColor = color(red)
        back.backgroundColor = color(green)
        XCTAssertEqual(depths(), [red, green])
        front.zPosition = 1
        XCTAssertEqual(depths(), [green, red])
        front.setValue(-1, forKey: "zPosition")
        back.zPosition = -2
        XCTAssertEqual(depths(), [green, red])
        front.zPosition = 0
        back.zPosition = 0
        XCTAssertEqual(depths(), [red, green])
        inner.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        inner.backgroundColor = color(blue)
        front.addSublayer(inner)
        record()
        let still = sink.items
        front.sublayerTransform = CATransform3DMakeTranslation(20, 0, 0)
        record()
        XCTAssertNotEqual(sink.items, still)
        front.sublayerTransform = CATransform3DIdentity
        record()
        XCTAssertEqual(sink.items, still)
    }

    func testShapesOfOffscreenGroupsMayReachIntoView() {
        mirror.hook = GPUIMirror().hook
        let row = LoomLayer(), shape = CAShapeLayer()
        row.frame = CGRect(x: 0, y: 300, width: 200, height: 40)
        root.addSublayer(row)
        shape.delegate = LoomActionlessDelegate.shared
        shape.frame = CGRect(x: 10, y: 0, width: 20, height: 20)
        shape.fillColor = color(green)
        shape.path = CGPath(rect: CGRect(x: 0, y: 0, width: 20, height: 20), transform: nil)
        row.addSublayer(shape)
        record()
        XCTAssertEqual(sink.items, [])
        shape.path = CGPath(rect: CGRect(x: 0, y: -280, width: 20, height: 20), transform: nil)
        record()
        XCTAssertFalse(sink.items.isEmpty)
        shape.path = CGPath(rect: CGRect(x: 0, y: -150, width: 20, height: 20), transform: nil)
        record()
        XCTAssertEqual(sink.items, [])
        shape.strokeColor = color(red)
        shape.lineWidth = 30
        record()
        XCTAssertFalse(sink.items.isEmpty)
    }

    private struct Mark {
        var area: CGRect
        var limit: CGRect
        var tint: UInt32
        var strength: CGFloat

        func isClose(to other: Mark) -> Bool {
            func near(_ a: CGRect, _ b: CGRect) -> Bool {
                max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.maxX - b.maxX), abs(a.maxY - b.maxY)) < 1e-6
            }
            return near(area, other.area) && near(limit, other.limit) && tint == other.tint && abs(strength - other.strength) < 0.02
        }
    }

    private func onScreen(_ items: [GPUIItem]) -> [Mark] {
        let screen = CGRect(x: 0, y: 0, width: 200, height: 100)
        var transforms = [CGAffineTransform.identity], limits = [screen], strengths: [CGFloat] = [1]
        var marks: [Mark] = []
        func mark(_ rect: CGRect, _ tint: UInt32, _ strength: CGFloat) {
            let area = rect.applying(transforms.last!)
            guard strength > 0, area.insetBy(dx: 1e-3, dy: 1e-3).intersects(limits.last!) else { return }
            marks.append(Mark(area: area, limit: limits.last!, tint: tint, strength: strength * strengths.last!))
        }
        for item in items {
            switch item {
            case let .quad(quad):
                let shadow = quad.shadow, reach = -3 * CGFloat(shadow.blur)
                mark(quad.rect.offsetBy(dx: CGFloat(shadow.x), dy: CGFloat(shadow.y)).insetBy(dx: reach, dy: reach), shadow.color >> 8, CGFloat(shadow.color & 0xFF) / 255)
                mark(quad.rect, quad.fill >> 8, CGFloat(quad.fill & 0xFF) / 255)
            case let .image(image): mark(image.rect, 1, CGFloat(image.opacity))
            case let .pushTransform(transform): transforms.append(transform.concatenating(transforms.last!))
            case .popTransform: transforms.removeLast()
            case let .pushClip(rect, _): limits.append(limits.last!.intersection(rect.applying(transforms.last!)))
            case .popClip: limits.removeLast()
            case let .pushOpacity(opacity): strengths.append(strengths.last! * CGFloat(opacity))
            case .popOpacity: strengths.removeLast()
            case .beginShadow, .endShadow: break
            default: XCTFail("\(item)")
            }
        }
        return marks
    }

    func testSkippedGroupsMatchAFullWalk() throws {
        var generator = Seeded(state: 11)
        func number(_ range: ClosedRange<CGFloat>) -> CGFloat { CGFloat.random(in: range, using: &generator) }
        func pick(_ count: Int) -> Int { Int.random(in: 0 ..< count, using: &generator) }
        let wide = try image(160, 20), tall = try image(20, 300)
        var visited = [0, 0], drawn = 0
        for _ in 0 ..< 40 {
            var trees: [[CALayer]] = [[], []]
            var sinks: [GPUIRecordingSink] = [], mirrors: [GPUIMirror] = [], renderers: [CARenderer] = []
            for index in 0 ..< 2 {
                root = CALayer()
                root.isGeometryFlipped = true
                root.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
                trees[index].append(root)
                sinks.append(GPUIRecordingSink())
                mirrors.append(GPUIMirror())
                mirrors[index].hook = nil
                renderers.append(try attached())
            }
            defer { renderers.forEach { $0.layer = nil } }
            func grow(_ how: Int) {
                let kind = pick(12), parent = pick(trees[0].count), sibling = pick(4)
                let frame = CGRect(x: number(-60 ... 160), y: number(-300 ... 400), width: number(5 ... 90), height: number(5 ... 60))
                for index in 0 ..< 2 {
                    let layer: CALayer = switch kind {
                    case 0: CAGradientLayer()
                    case 1: CAShapeLayer()
                    case 2: CALayer()
                    default: index == 0 ? LoomLayer() : CALayer()
                    }
                    if !(layer is LoomLayer) { layer.delegate = LoomActionlessDelegate.shared }
                    layer.frame = frame
                    layer.backgroundColor = color(red)
                    let owner = trees[index][parent]
                    let near = owner.sublayers.flatMap { sibling < $0.count ? $0[sibling] : nil }
                    switch how {
                    case 1: owner.insertSublayer(layer, at: 0)
                    case 2 where near != nil: owner.insertSublayer(layer, below: near)
                    case 3 where near != nil: owner.insertSublayer(layer, above: near)
                    default: owner.addSublayer(layer)
                    }
                    trees[index].append(layer)
                }
            }
            for _ in 0 ..< 14 { grow(0) }
            for step in 0 ..< 60 {
                let target = 1 + pick(trees[0].count - 1), other = pick(trees[0].count), change = pick(24)
                let x = number(-1 ... 1), y = number(-1 ... 1), flag = pick(2) == 0
                if change < 3 { grow(change + 1) }
                for index in 0 ..< 2 {
                    let layer = trees[index][target]
                    switch change {
                    case 3, 4: layer.position = CGPoint(x: 100 + x * 150, y: 50 + y * 350)
                    case 5: layer.bounds.size = CGSize(width: 40 + x * 38, height: 60 + y * 58)
                    case 6: layer.bounds.origin = CGPoint(x: x * 50, y: y * 200)
                    case 7: layer.transform = flag ? CATransform3DIdentity : CATransform3DMakeRotation(x * 3, 0, 0, 1)
                    case 8: layer.transform = CATransform3DMakeScale(1 + x * 0.8, 3 + y * 2.5, 1)
                    case 9: layer.anchorPoint = CGPoint(x: x, y: y * 3)
                    case 10: layer.masksToBounds = flag
                    case 11: layer.contents = flag ? wide : tall
                    case 12: layer.contentsGravity = [.center, .resize, .resizeAspect, .resizeAspectFill, .top, .bottomLeft][Int((x + 1) * 2.9)]
                    case 13: layer.contentsScale = flag ? 1 : 0.4
                    case 14: layer.contentsRect = flag ? CGRect(x: 0, y: 0, width: 1, height: 1) : CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
                    case 15: layer.isHidden = flag
                    case 16: layer.opacity = [0, 0.5, 1][Int((x + 1) * 1.4)]
                    case 17:
                        layer.shadowOpacity = flag ? 0.5 : 0
                        layer.shadowColor = color(blue)
                        layer.shadowRadius = 10 + x * 9
                        layer.shadowOffset = CGSize(width: 0, height: y * 200)
                    case 18: layer.shadowPath = flag ? nil : CGPath(rect: CGRect(x: 0, y: y * 200, width: 10, height: 10), transform: nil)
                    case 19: layer.sublayerTransform = flag ? CATransform3DIdentity : CATransform3DMakeTranslation(0, y * 200, 0)
                    case 20: layer.isGeometryFlipped = flag
                    case 21:
                        let animation = [basic("position", CGPoint(x: 100, y: y * 200), CGPoint(x: 100, y: y * 200)), basic("opacity", 0.5, 0.5),
                                         basic("transform.translation.y", y * 200, y * 200)][Int((x + 1) * 1.4)]
                        animation.isAdditive = animation.keyPath == "transform.translation.y"
                        animation.duration = 1000
                        layer.add(animation, forKey: "a")
                    case 22: layer.removeAllAnimations()
                    case 23:
                        let owner = trees[index][other]
                        var above: CALayer? = owner
                        while let current = above, current !== layer { above = current.superlayer }
                        if above == nil { flag ? owner.addSublayer(layer) : layer.removeFromSuperlayer() }
                    default: break
                    }
                }
                CATransaction.flush()
                mirrors[1] = GPUIMirror()
                mirrors[1].hook = nil
                for index in 0 ..< 2 {
                    mirrors[index].frame(root: trees[index][0], size: CGSize(width: 200, height: 100), scale: 2, time: 1, sink: sinks[index])
                    visited[index] += mirrors[index].statistics.visited
                }
                let skipped = onScreen(sinks[0].items), full = onScreen(sinks[1].items)
                drawn += full.count
                XCTAssertTrue(skipped.elementsEqual(full, by: { $0.isClose(to: $1) }), "step \(step) change \(change): \(skipped) is not \(full)")
                if skipped.count != full.count { return }
            }
        }
        XCTAssertGreaterThan(drawn, 3000)
        XCTAssertLessThan(visited[0] * 10, visited[1] * 9)
    }

    func testRandomTreesMatchCoreAnimationGeometry() throws {
        var generator = Seeded(state: 7)
        func number(_ range: ClosedRange<CGFloat>) -> CGFloat { CGFloat.random(in: range, using: &generator) }
        for _ in 0 ..< 200 {
            root.sublayers = nil
            root.isGeometryFlipped = Bool.random(using: &generator)
            var parent = root
            for _ in 0 ..< 4 {
                let layer = CALayer()
                layer.anchorPoint = CGPoint(x: number(0 ... 1), y: number(0 ... 1))
                layer.bounds = CGRect(x: number(-20 ... 20), y: number(-20 ... 20), width: number(5 ... 60), height: number(5 ... 60))
                layer.position = CGPoint(x: number(20 ... 60), y: number(20 ... 60))
                layer.isGeometryFlipped = Bool.random(using: &generator)
                if Bool.random(using: &generator) { layer.transform = CATransform3DMakeRotation(number(-3 ... 3), 0, 0, 1) }
                if Bool.random(using: &generator) { layer.transform = CATransform3DScale(layer.transform, number(0.5 ... 2), number(0.5 ... 2), 1) }
                if Bool.random(using: &generator) { layer.sublayerTransform = CATransform3DMakeTranslation(number(-9 ... 9), number(-9 ... 9), 0) }
                parent.addSublayer(layer)
                parent = layer
            }
            parent.backgroundColor = color(red)
            mirror.frame(root: root, size: CGSize(width: 200, height: 100), scale: 2, time: 1, sink: sink)
            var transform = CGAffineTransform.identity
            var quad: GPUIQuad?
            for item in sink.items {
                if case let .pushTransform(next) = item { transform = next.concatenating(transform) }
                if case let .quad(found) = item { quad = found }
            }
            guard let quad else { continue }
            let bounds = parent.bounds
            let corners = [bounds.origin, CGPoint(x: bounds.maxX, y: bounds.minY), CGPoint(x: bounds.minX, y: bounds.maxY)].map { corner -> CGPoint in
                let point = parent.convert(corner, to: root)
                return root.isGeometryFlipped ? point : CGPoint(x: point.x, y: 100 - point.y)
            }
            let drawn = [CGPoint(x: quad.rect.minX, y: quad.rect.minY), CGPoint(x: quad.rect.maxX, y: quad.rect.minY),
                         CGPoint(x: quad.rect.minX, y: quad.rect.maxY), CGPoint(x: quad.rect.maxX, y: quad.rect.maxY)].map { $0.applying(transform) }
            for corner in corners {
                XCTAssertTrue(drawn.contains { hypot($0.x - corner.x, $0.y - corner.y) < 0.01 }, "\(corner) not in \(drawn)")
            }
        }
    }

    func testEncoderRecordsHaveDeclaredSizes() throws {
        let layer = box(0, 0, 40, 40, red)
        layer.contents = try image(3, 2)
        layer.transform = CATransform3DMakeRotation(1, 0, 0, 1)
        layer.opacity = 0.5
        let encoder = GPUIDisplayEncoder()
        encoder.begin(sequence: 1, time: 2)
        let resource = GPUIResource(handle: 9)
        encoder.register(path: resource, commands: [.init(verb: .move), .init(verb: .cubic)])
        encoder.draw(.path(.init(resource: resource, paint: .stroke, color: red, dashes: [1, 2, 3])))
        encoder.draw(.gradient(.init(kind: .sweep, rect: .zero, start: .zero, end: .zero, stops: [.init(location: 0, color: red), .init(location: 1, color: blue)])))
        for item in [GPUIItem.backdrop(.init(rect: .zero, fallback: red)), .beginShadow(.init(x: 1, y: 2, blur: 3, color: red)), .endShadow,
                     .pushBlend(.softLight, 0.5), .popBlend, .pushLayer, .popLayer,
                     .ring(.init(rect: .zero, radius: 1, width: 1, top: 0, bottom: 0, arcs: [.init(start: 0, length: 1), .init(start: 2, length: 1)]))] { encoder.draw(item) }
        encoder.release(path: resource)
        encoder.release(image: resource)
        encoder.end()
        XCTAssertEqual(try opcodes(whole(encoder.take())), [1, 15, 6, 65, 69, 70, 71, 72, 73, 74, 75, 76, 16, 14, 2])
        XCTAssertEqual(encodedSizes(continuous: true), encodedSizes(continuous: false).map { $0 + 4 })
        let frame = mirror.frame(root: root, size: root.bounds.size, scale: 2, time: 1)
        XCTAssertEqual(try opcodes(frame.data), [1, 13, 11, 9, 3, 5, 10, 12, 2])
    }

    func testEncoderKeepsPixelsBetweenTheirRecords() throws {
        let encoder = GPUIDisplayEncoder()
        let second = Data((0 ..< 8).map { UInt8(200 + $0) })
        for bytesPerRow in [8, 9] {
            let first = Data((0 ..< bytesPerRow * 2).map { UInt8($0) })
            encoder.begin(sequence: 1, time: 2)
            encoder.register(GPUIImageUpload(resource: .init(handle: 1), width: 2, height: 2, bytesPerRow: bytesPerRow, bgra: first as NSData))
            encoder.register(GPUIImageUpload(resource: .init(handle: 2), width: 2, height: 1, bytesPerRow: 8, bgra: second as NSData))
            encoder.draw(.popClip)
            encoder.end()
            let data = whole(encoder.take())
            XCTAssertEqual(try opcodes(data), [1, 13, 13, 8, 2])
            let firstEnd = 68 + first.count
            let secondStart = firstEnd + 36
            XCTAssertEqual(data.count, secondStart + second.count + 8 + 8)
            XCTAssertEqual(data.subdata(in: 68 ..< firstEnd), first)
            XCTAssertEqual(data.subdata(in: secondStart ..< secondStart + second.count), second)
        }
    }

    func testPicturesTravelInTheirOwnBuffers() {
        let encoder = GPUIDisplayEncoder()
        let pixels = NSData(data: Data(repeating: 9, count: 16))
        encoder.begin(sequence: 1, time: 2)
        encoder.register(GPUIImageUpload(resource: .init(handle: 1), width: 2, height: 2, bytesPerRow: 8, bgra: pixels))
        encoder.draw(.popClip)
        encoder.end()
        let parts = encoder.take()
        XCTAssertEqual(parts.map(\.length), [68, 16, 16])
        XCTAssertTrue(parts[1] === pixels)
    }

    private func whole(_ parts: [NSData]) -> Data { parts.reduce(into: Data()) { $0.append($1 as Data) } }

    private func encodedSizes(continuous: Bool) -> [Int] {
        let radii = GPUIRadii(topLeft: 4, continuous: continuous)
        let items: [GPUIItem] = [
            .quad(.init(rect: .zero, radii: radii)), .pushClip(.zero, radii), .image(.init(resource: .init(handle: 1), rect: .zero, radii: radii)),
            .gradient(.init(rect: .zero, radii: radii, start: .zero, end: .zero, stops: [.init(location: 0, color: red), .init(location: 1, color: blue)])),
            .backdrop(.init(rect: .zero, radii: radii, fallback: red)),
        ]
        return items.map { item in
            let encoder = GPUIDisplayEncoder()
            encoder.begin(sequence: 1, time: 0)
            encoder.draw(item)
            encoder.end()
            let data = whole(encoder.take())
            let length = data[36 ..< 40].enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
            XCTAssertEqual(data.count, 32 + length + 8)
            return length
        }
    }

    private func opcodes(_ data: Data) throws -> [UInt32] {
        let bytes = [UInt8](data)
        func word(_ index: Int) -> UInt32 { (0 ..< 4).reduce(0) { $0 | UInt32(bytes[index + $1]) << (8 * UInt32($1)) } }
        let fixed: [UInt32: Int] = [1: 32, 2: 8, 3: 72, 5: 76, 7: 40, 8: 8, 9: 12, 10: 8, 11: 32, 12: 8, 14: 24, 16: 24, 69: 76, 70: 28, 71: 8, 72: 16, 73: 8, 74: 8, 75: 8]
        var result: [UInt32] = []
        var index = 0
        while index < bytes.count {
            let opcode = word(index), length = Int(word(index + 4))
            guard length >= 8, index + length <= bytes.count else { throw CocoaError(.fileReadCorruptFile) }
            if let expected = fixed[opcode] { XCTAssertEqual(length, expected, "opcode \(opcode)") }
            if opcode == 6 { XCTAssertEqual(length, 68 + 4 * Int(word(index + length - 16))) }
            if opcode == 15 { XCTAssertEqual(length, 28 + 28 * Int(word(index + 24))) }
            if opcode == 13 { XCTAssertEqual(length, 36 + Int(word(index + 28) * word(index + 32))) }
            result.append(opcode)
            index += length
        }
        return result
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ state >> 29
        }
    }
}
#endif
