import AppKit
@testable import LoomCompiler
import LoomCore
import XCTest
@testable import LoomUI

final class CacheTests: XCTestCase {
    func testImageBytesIncludesRadialAndKnobImages() {
        RadialRaster.cache.removeAll()
        BarLayer.knobs.removeAll()
        defer {
            RadialRaster.cache.removeAll()
            BarLayer.knobs.removeAll()
        }
        let before = LoomCaches.imageBytes
        let paint = RadialPaint(diameter: 8, scale: 1, background: nil, foreground: CGColor(gray: 1, alpha: 1), lineWidth: 2, twist: false, clockwise: true, cutout: false, cancelIcon: nil, iconOffset: .zero, badge: nil)
        let ring = image(8, 8)
        let knob = image(16, 16)
        RadialRaster.cache.set(.init(paint: paint, part: .ring(.init(alpha: 1, progress: 0.5))), ring)
        XCTAssertEqual(LoomCaches.imageBytes, before + ring.bytesPerRow * ring.height)
        BarLayer.knobs.set("knob", knob)
        XCTAssertEqual(LoomCaches.imageBytes, before + ring.bytesPerRow * ring.height + knob.bytesPerRow * knob.height)
        LoomCaches.purge()
        XCTAssertEqual(LoomCaches.imageBytes, 0)
    }

    func image(_ w: Int, _ h: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        return ctx.makeImage()!
    }

    @MainActor func testAMissingImageIsNotCachedOverAThemeThatSuppliesIt() throws {
        let name = "CacheTestsMissingImage\(UInt32.random(in: 0...UInt32.max))"
        let document = try Document(data: LoomCompiler.compile("Image(\"\(name)\").frame(width: 24, height: 24)").encoded())
        let supplied = image(48, 48)
        func contents(_ images: ((String) -> CGImage?)?) throws -> CGImage? {
            var theme = LoomTheme.light
            theme.images = images
            let view = LoomView(document: document, theme: theme, frame: CGRect(x: 0, y: 0, width: 24, height: 24), trust: .app, rendersInitially: false)
            view.updateNow()
            let layer = try XCTUnwrap(view.layer)
            var images: [CGImage] = []
            var stack = [layer]
            while let next = stack.popLast() {
                if let image = next.contents, CFGetTypeID(image as CFTypeRef) == CGImage.typeID { images.append(image as! CGImage) }
                stack.append(contentsOf: next.sublayers ?? [])
            }
            return images.first
        }
        let missing = try contents(nil)
        XCTAssertNotNil(missing)
        XCTAssertTrue(try contents({ $0 == name ? supplied : nil }) === supplied)
    }

    func testBoundedByBytesOldestFirst() {
        let one = image(100, 100).bytesPerRow * 100
        let cache = LoomImageCache<Int>(byteLimit: one * 3, countLimit: 100)
        for i in 0..<5 { cache.set(i, image(100, 100)) }
        XCTAssertLessThanOrEqual(cache.bytes, one * 3)
        XCTAssertEqual(cache.count, 3)
        XCTAssertTrue(cache.get(0) == nil)
        XCTAssertTrue(cache.get(1) == nil)
        XCTAssertTrue(cache.get(4) != nil)
        for i in 5..<2000 { cache.set(i, nil) }
        XCTAssertEqual(cache.count, 100)
        cache.removeAll()
        XCTAssertEqual(cache.bytes, 0)
    }

    func testSelectiveRemovalKeepsInsertionOrderAfterEvictionAndReinsertion() {
        let cache = LoomImageCache<Int>(byteLimit: 1 << 20, countLimit: 4)
        let tile = image(8, 8)
        for i in 0...5 { cache.set(i, tile) }
        cache.remove { $0 == 3 || $0 == 5 }
        XCTAssertEqual(cache.bytes, tile.bytesPerRow * tile.height * 2)
        cache.set(3, tile)
        cache.set(6, tile)
        cache.set(7, tile)
        XCTAssertEqual(cache.keys.sorted(), [3, 4, 6, 7])
        cache.remove { _ in true }
        XCTAssertEqual(cache.bytes, 0)
        XCTAssertEqual(cache.count, 0)
        cache.set(3, tile)
        XCTAssertTrue(cache.get(3) != nil)
    }

    func testOwnerMustMatch() {
        let cache = LoomImageCache<String>(byteLimit: 1 << 20, countLimit: 10)
        let a = NSObject(), b = NSObject()
        cache.set("k", image(4, 4), owner: a)
        XCTAssertTrue(cache.get("k", owner: a) != nil)
        XCTAssertTrue(cache.get("k", owner: b) == nil)
    }

    func testEntriesOfReleasedOwnersAreDropped() {
        let cache = LoomImageCache<Int>(byteLimit: 64 << 20, countLimit: 4000)
        let kept = NSObject()
        let one = image(16, 16).bytesPerRow * 16
        cache.set(-1, image(16, 16), owner: kept)
        autoreleasepool {
            for i in 0..<300 { cache.set(i, image(16, 16), owner: NSObject()) }
        }
        XCTAssertTrue(cache.get(299) == nil)
        XCTAssertLessThan(cache.count, 300 - 200)
        XCTAssertTrue(cache.get(-1, owner: kept) != nil)
        XCTAssertEqual(cache.bytes, cache.count * one)
        cache.removeOrphans()
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.bytes, one)
    }

    func testPurgeReleasesCachedAnimationImages() throws {
        let color = CGColor(gray: 0.5, alpha: 1)
        let key = LoomSpinnerKey(color: ImageLayer.colorKey(color), width: 24, height: 24, scale: 2)
        let colors: [[Float]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [1, 1, 0]]
        let size = CGSize(width: 16, height: 12)
        func images() throws -> [CGImage] {
            let spinner = try XCTUnwrap(SpinnerLayer.frames(key, color: color))
            let still = try XCTUnwrap(LoomWallpaperGradient.still(size: size, colors: colors, phase: 0))
            let transition = LoomWallpaperGradient.morph(size: size, colors: colors, from: 0, to: 1, duration: 0.5)
            XCTAssertFalse(transition.isEmpty)
            return spinner + [still] + transition
        }
        let first = try images()
        XCTAssertTrue(zip(first, try images()).allSatisfy { $0 === $1 })
        LoomCaches.purge()
        let rebuilt = try images()
        XCTAssertEqual(first.count, rebuilt.count)
        for (original, new) in zip(first, rebuilt) {
            XCTAssertFalse(original === new)
            XCTAssertEqual(original.dataProvider?.data as Data?, new.dataProvider?.data as Data?)
        }
    }

    func testPurgeClearsRadialAndKnobImages() throws {
        RadialRaster.cache.removeAll()
        BarLayer.knobs.removeAll()
        defer {
            RadialRaster.cache.removeAll()
            BarLayer.knobs.removeAll()
        }
        let paint = RadialPaint(diameter: 24, scale: 2, background: nil, foreground: CGColor(gray: 1, alpha: 1), lineWidth: 2, twist: false, clockwise: true, cutout: false, cancelIcon: nil, iconOffset: .zero, badge: nil)
        let ring = RadialRaster.Part.ring(RadialRingKey(alpha: 1, progress: 0.5))
        _ = try XCTUnwrap(RadialRaster.image(paint, ring, cached: true, icon: { _ in nil }))
        _ = try XCTUnwrap(BarLayer.shadowedKnobImage(16, shift: 0, scale: 2))
        XCTAssertGreaterThan(RadialRaster.cache.bytes, 0)
        XCTAssertGreaterThan(BarLayer.knobs.bytes, 0)
        LoomCaches.purge()
        XCTAssertEqual(RadialRaster.cache.count, 0)
        XCTAssertEqual(RadialRaster.cache.bytes, 0)
        XCTAssertEqual(BarLayer.knobs.count, 0)
        XCTAssertEqual(BarLayer.knobs.bytes, 0)
    }

    func testChartLabelsCountAsImagesAndLeaveWithAPurge() throws {
        LoomCaches.purge()
        let label = try XCTUnwrap(ChartTextCache.label("12.5K", size: 11, weight: .regular, color: CGColor(gray: 1, alpha: 1), scale: 2, space: LoomRasterSpace.sRGB))
        XCTAssertEqual(LoomCaches.imageBytes, label.image.bytesPerRow * label.image.height)
        LoomCaches.purge()
        XCTAssertEqual(LoomCaches.imageBytes, 0)
    }

    func testPurgeEmptiesSharedCaches() {
        ImageLayer.cache.set(.init(name: "x", width: 8, height: 8, color: 0, scale: 1, weight: nil), image(8, 8))
        LoomCaches.purge()
        XCTAssertEqual(LoomCaches.imageBytes, 0)
        XCTAssertEqual(LoomCaches.textBytes, 0)
    }
}
