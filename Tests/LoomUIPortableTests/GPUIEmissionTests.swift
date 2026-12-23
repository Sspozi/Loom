#if DEBUG || os(Linux) || os(Windows)
import Foundation
import LoomGeometry
@testable import LoomUI
import XCTest

final class GPUIEmissionTests: XCTestCase {
    private enum Record: GPUIWrapping {
        case wrap(GPUIWrapper)
        case content

        var wrapper: GPUIWrapper? {
            guard case let .wrap(wrapper) = self else { return nil }
            return wrapper
        }
    }

    private let box = CGRect(x: 10, y: 10, width: 20, height: 20)

    private func space(x: CGFloat = 0, y: CGFloat = 0, _ change: (inout GPUIMirrorSpace) -> Void = { _ in }) -> GPUIMirrorSpace {
        var space = GPUIMirrorSpace(local: CGAffineTransform(translationX: x, y: y), clip: CGRect(x: 0, y: 0, width: 100, height: 100))
        change(&space)
        return space
    }

    private func layer(items: Range<Int> = 0 ..< 1, natives: Range<Int> = 0 ..< 0, extent: CGRect? = nil, isSnapped: Bool = false, unsupported: Int = 0,
                       depth: Int = 0, in space: GPUIMirrorSpace? = nil) -> GPUIEmission {
        GPUIEmission(in: 1, depth: depth, items: items, natives: natives, extent: extent ?? box, isSnapped: isSnapped, space: space ?? self.space(),
                     unsupported: unsupported, drawn: 1)
    }

    private func move(_ layer: GPUIEmission, to space: GPUIMirrorSpace, scale: CGFloat = 1) -> GPUIEmission.Move? {
        layer.move(to: space, in: 2, scale: scale)
    }

    private func rewrap(_ records: [Record], from old: Float = 1, to new: Float = 1, pushes: Bool = false, _ layer: GPUIEmission? = nil, in space: GPUIMirrorSpace? = nil) -> GPUIEmission.Rewrap? {
        (layer ?? self.layer(items: 0 ..< records.count)).rewrap(records, in: space ?? self.space(), frame: 2, scale: 1, pushesTransform: pushes, opacity: (old, new))
    }

    func testALayerThatStaysIsRepeatedInTheNextFrameOnly() {
        XCTAssertEqual(move(layer(), to: space()), .init(extent: box))
        XCTAssertNil(layer().move(to: space(), in: 1, scale: 1))
        XCTAssertNil(layer().move(to: space(), in: 3, scale: 1))
    }

    func testALayerIsMovedWhileAllOfItShows() {
        XCTAssertEqual(move(layer(), to: space(x: 5, y: -7.5)), .init(shift: CGPoint(x: 5, y: -7.5), extent: CGRect(x: 15, y: 2.5, width: 20, height: 20)))
        XCTAssertNil(move(layer(), to: space(x: 75)))
        XCTAssertNil(move(layer(extent: CGRect(x: -5, y: 0, width: 20, height: 20)), to: space(x: 10)))
        XCTAssertEqual(move(layer(extent: .null), to: space(x: 5))?.extent, .null)
    }

    func testANewClipCountsLikeAMove() {
        XCTAssertEqual(move(layer(), to: space { $0.clip.size.width = 40 }), .init(extent: box))
        XCTAssertNil(move(layer(), to: space { $0.clip.size.width = 20 }))
        XCTAssertEqual(move(layer(), to: space { $0.clip.size.width = 5 }), .init(extent: box, leaves: true))
    }

    func testARoundedLayerMovesByWholeDevicePixels() {
        let snapped = layer(isSnapped: true)
        XCTAssertNil(move(snapped, to: space(x: 0.5)))
        XCTAssertNil(move(snapped, to: space(y: 0.5)))
        XCTAssertEqual(move(snapped, to: space(x: 0.5, y: 1.5), scale: 2)?.shift, CGPoint(x: 0.5, y: 1.5))
        XCTAssertEqual(move(layer(), to: space(x: 0.3))?.shift, CGPoint(x: 0.3, y: 0))
    }

    func testATurnedOrScaledLayerIsDrawnAgain() {
        for change: WritableKeyPath<CGAffineTransform, CGFloat> in [\.a, \.b, \.c, \.d] {
            XCTAssertNil(move(layer(), to: space { $0.local[keyPath: change] += 0.5 }))
        }
        XCTAssertNil(move(layer(), to: space { $0.flipped = false }))
        XCTAssertNil(move(layer(), to: space { $0.projection = GPUIProjection(.identity, base: .identity) }))
    }

    func testALayerThatLeavesItsClipDrawsNothing() {
        XCTAssertEqual(move(layer(), to: space(x: 95)), .init(shift: CGPoint(x: 95, y: 0), extent: CGRect(x: 105, y: 10, width: 20, height: 20), leaves: true))
        XCTAssertNil(move(layer(unsupported: 1), to: space(x: 95)))
        let outside = CGRect(x: 200, y: 10, width: 20, height: 20)
        XCTAssertEqual(move(layer(extent: outside, unsupported: 1), to: space(x: 5)), .init(shift: CGPoint(x: 5, y: 0), extent: outside.offsetBy(dx: 5, dy: 0)))
        XCTAssertNil(move(layer(extent: outside), to: space(x: -180)))
    }

    func testNativeViewsStayWhereTheyAre() {
        let native = layer(natives: 0 ..< 1)
        XCTAssertEqual(move(native, to: space()), .init(extent: box))
        XCTAssertNil(move(native, to: space(x: 1)))
        XCTAssertNil(move(native, to: space { $0.clip.size.width = 90 }))
        XCTAssertNil(move(native, to: space { $0.surface.tx = 1 }))
        XCTAssertEqual(move(layer(), to: space { $0.surface.tx = 1 }), .init(extent: box))
    }

    func testAMovingLayerKeepsWhatItsTransformHolds() {
        let old = CGAffineTransform(translationX: 10, y: 10), new = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 50, ty: 20)
        let records: [Record] = [.wrap(.transform(old)), .content, .wrap(.endTransform)]
        XCTAssertEqual(rewrap(records, pushes: true, in: space { $0.local = new }), .init(content: 1 ..< 2, transform: new, extent: CGRect(x: 30, y: 20, width: 20, height: 20)))
        XCTAssertEqual(rewrap(records, pushes: true, layer(items: 0 ..< 3, extent: .null), in: space { $0.local = new })?.extent, .null)
        XCTAssertNil(rewrap(records, pushes: true, in: space(x: 95)))
        XCTAssertNil(rewrap(records, pushes: true, in: space { $0.local.a = 0 }))
        XCTAssertNil(rewrap([.content, .content, .wrap(.endTransform)], pushes: true))
        XCTAssertNil(rewrap([.wrap(.transform(old)), .content, .content], pushes: true))
        XCTAssertNil(rewrap([.wrap(.transform(old)), .wrap(.endTransform)], pushes: true))
    }

    func testAFadingLayerKeepsWhatItsOpacityHolds() {
        let records: [Record] = [.wrap(.opacity(0.5)), .content, .wrap(.endOpacity)]
        XCTAssertEqual(rewrap(records, from: 0.5, to: 0.25), .init(content: 1 ..< 2, opacity: 0.25, extent: box))
        XCTAssertEqual(rewrap(records, from: 0.5, to: 0.25, in: space(x: 3)), .init(content: 1 ..< 2, opacity: 0.25, shift: CGPoint(x: 3, y: 0), extent: box.offsetBy(dx: 3, dy: 0)))
        XCTAssertNil(rewrap(records, from: 0.5, to: 1))
        XCTAssertNil(rewrap(records, from: 1, to: 0.5))
        XCTAssertNil(rewrap(records, from: 0.5, to: 0.25, in: space(x: 75)))
        XCTAssertNil(rewrap(records, from: 0.5, to: 0.25, in: space { $0.local.a = 2 }))
        XCTAssertNil(rewrap([.content, .content, .wrap(.endOpacity)], from: 0.5, to: 0.25))
        XCTAssertNil(rewrap([.wrap(.opacity(0.5)), .content, .content], from: 0.5, to: 0.25))
    }

    func testMovingAndFadingUnwrapsBoth() {
        let old = CGAffineTransform(translationX: 10, y: 10)
        let records: [Record] = [.wrap(.transform(old)), .wrap(.opacity(0.5)), .content, .content, .wrap(.endOpacity), .wrap(.endTransform)]
        let moved = GPUIEmission.Rewrap(content: 2 ..< 4, transform: CGAffineTransform(translationX: 12, y: 10), opacity: 0.75, extent: box.offsetBy(dx: 2, dy: 0))
        XCTAssertEqual(rewrap(records, from: 0.5, to: 0.75, pushes: true, in: space(x: 12, y: 10)), moved)
        XCTAssertEqual(rewrap(records, from: 0.5, to: 0.5, pushes: true, in: space(x: 12, y: 10))?.content, 1 ..< 5)
        XCTAssertNil(rewrap([.wrap(.transform(old)), .wrap(.opacity(0.5)), .wrap(.endTransform)], from: 0.5, to: 0.75, pushes: true))
        XCTAssertNil(rewrap([.wrap(.transform(old)), .wrap(.opacity(0.5)), .wrap(.endOpacity), .wrap(.endTransform)], from: 0.5, to: 0.75, pushes: true))
    }

    func testOnlyAPlainLayerWithContentIsRewrapped() {
        let records: [Record] = [.wrap(.opacity(0.5)), .content, .wrap(.endOpacity)]
        XCTAssertNil(rewrap(records, from: 0.5, to: 0.5))
        XCTAssertNil(rewrap(records, from: 0.5, to: 0.25, layer(items: 0 ..< 3, natives: 0 ..< 1)))
        XCTAssertNil(rewrap(records, from: 0.5, to: 0.25, layer(items: 0 ..< 2)))
        XCTAssertNil(rewrap(records, from: 0.5, to: 0.25, in: space { $0.flipped = false }))
        XCTAssertNil(layer(items: 0 ..< 3).rewrap(records, in: space(), frame: 3, scale: 1, pushesTransform: false, opacity: (0.5, 0.25)))
    }

    func testAChildFollowsALayerThatWasRepeated() {
        var parent = layer(items: 10 ..< 20, natives: 2 ..< 4, depth: 1)
        var child = layer(items: 12 ..< 15, natives: 3 ..< 4, depth: 1, in: space(x: 2))
        XCTAssertFalse(parent.hasMoved(before: 2))
        parent.reuse(in: 2, depth: 3, items: 30, natives: 7, space: space(x: 5, y: 1), extent: box.offsetBy(dx: 5, dy: 1))
        XCTAssertTrue(parent.hasMoved(before: 3))
        XCTAssertFalse(parent.hasMoved(before: 4))
        XCTAssertEqual([parent.items, parent.natives], [30 ..< 40, 7 ..< 9])
        parent.reuse(in: 3, depth: 2, items: 0, natives: 0, space: space(x: 6, y: -2) { $0.surface.tx = 3; $0.clip.size.width = 90 }, extent: box.offsetBy(dx: 6, dy: -2))
        XCTAssertEqual([parent.local, parent.surface], [CGAffineTransform(translationX: 6, y: -2), CGAffineTransform(translationX: 3, y: 0)])
        XCTAssertEqual([parent.clip, parent.extent], [CGRect(x: 0, y: 0, width: 90, height: 100), box.offsetBy(dx: 6, dy: -2)])
        child.follow(parent)
        XCTAssertEqual([child.items, child.natives], [2 ..< 5, 1 ..< 2])
        XCTAssertEqual([child.frame, UInt64(child.depth)], [3, 2])
        XCTAssertEqual(child.local, CGAffineTransform(translationX: 8, y: -2))
        XCTAssertEqual(child.clip, CGRect(x: 6, y: -2, width: 100, height: 100))
        XCTAssertEqual(child.extent, box.offsetBy(dx: 6, dy: -2))
        XCTAssertEqual(child.move(to: space(x: 8, y: -2) { $0.clip.origin = CGPoint(x: 6, y: -2) }, in: 4, scale: 1), .init(extent: child.extent))
    }

    func testAGrandchildFollowsThroughItsParent() {
        var parent = layer(items: 0 ..< 9), child = layer(items: 1 ..< 8), last = layer(items: 2 ..< 3)
        parent.reuse(in: 2, depth: 0, items: 5, natives: 0, space: space(x: 4, y: 3), extent: box.offsetBy(dx: 4, dy: 3))
        child.follow(parent)
        XCTAssertTrue(child.hasMoved(before: 3))
        last.follow(child)
        XCTAssertEqual(last.items, 7 ..< 8)
        XCTAssertEqual(last.extent, box.offsetBy(dx: 4, dy: 3))
        XCTAssertEqual(last.frame, 2)
    }

    func testAChildInItsOwnTransformKeepsItsPlace() {
        var parent = layer(items: 10 ..< 20), child = layer(items: 12 ..< 15, depth: 1)
        parent.reuse(in: 2, depth: 1, items: 11, natives: 0, space: space(x: 5), extent: box.offsetBy(dx: 5, dy: 0))
        child.follow(parent)
        XCTAssertEqual(child.items, 13 ..< 16)
        XCTAssertEqual(child.depth, 2)
        XCTAssertEqual(child.local, .identity)
        XCTAssertEqual(child.extent, box)
        XCTAssertEqual(child.clip, space().clip)
    }

    func testAChildFromAnotherFrameDoesNotFollow() {
        var parent = GPUIEmission(in: 2, depth: 0, items: 0 ..< 4, natives: 0 ..< 0, extent: box, isSnapped: false, space: space())
        parent.reuse(in: 3, depth: 0, items: 7, natives: 0, space: space(x: 5), extent: box)
        var child = layer(items: 1 ..< 2)
        child.follow(parent)
        XCTAssertEqual(child.items, 1 ..< 2)
        XCTAssertEqual(child.frame, 1)
        XCTAssertEqual(child.local, .identity)
    }

    func testALayerThatLeftKeepsNoRecords() {
        let moved = box.offsetBy(dx: 95, dy: 0)
        var left = layer(items: 3 ..< 8, isSnapped: true)
        left.leave(in: 2, depth: 1, items: 6, natives: 2, space: space(x: 95), extent: moved)
        XCTAssertTrue(left.isEmpty)
        XCTAssertEqual([left.items, left.natives], [6 ..< 6, 2 ..< 2])
        XCTAssertEqual([left.drawn, left.unsupported, left.depth], [0, 0, 1])
        XCTAssertEqual(left.extent, moved)
        XCTAssertTrue(left.isSnapped)
        XCTAssertFalse(left.hasMoved(before: 3))
        XCTAssertEqual(left.move(to: space(x: 95), in: 3, scale: 1), .init(extent: moved))
        XCTAssertNil(left.move(to: space(), in: 3, scale: 1))
        left.leave(in: 3, depth: 1, items: 9, natives: 4, space: space(x: 96), extent: moved)
        XCTAssertTrue(left.hasMoved(before: 4))
        XCTAssertEqual(left.items, 9 ..< 9)
        XCTAssertEqual(left.local, CGAffineTransform(translationX: 96, y: 0))
    }
}
#endif
