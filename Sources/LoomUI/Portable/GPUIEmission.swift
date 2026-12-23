#if DEBUG || LOOM_BENCH || LOOM_PORTABLE
import Foundation
import LoomGeometry

enum GPUIWrapper: Equatable {
    case transform(CGAffineTransform)
    case endTransform
    case opacity(Float)
    case endOpacity
}

protocol GPUIWrapping {
    var wrapper: GPUIWrapper? { get }
}

struct GPUIEmission {
    struct Move: Equatable {
        var shift = CGPoint.zero
        var extent: CGRect
        var leaves = false
    }

    struct Rewrap: Equatable {
        var content: Range<Int>
        var transform: CGAffineTransform?
        var opacity: Float?
        var shift = CGPoint.zero
        var extent: CGRect
    }

    private(set) var frame: UInt64
    private let opened: UInt64
    private(set) var depth: Int
    private(set) var items: Range<Int>
    private(set) var natives: Range<Int>
    private(set) var extent: CGRect
    let isSnapped: Bool
    private(set) var local: CGAffineTransform
    private(set) var surface: CGAffineTransform
    private(set) var clip: CGRect
    let flipped: Bool
    let unsupported: Int
    let drawn: Int
    private var itemShift = 0
    private var nativeShift = 0
    private var move = CGPoint.zero
    private let openedDepth: Int

    var isEmpty: Bool { items.isEmpty && natives.isEmpty }

    init(in frame: UInt64, depth: Int, items: Range<Int>, natives: Range<Int>, extent: CGRect, isSnapped: Bool, space: GPUIMirrorSpace,
         unsupported: Int = 0, drawn: Int = 0) {
        self.frame = frame
        opened = frame
        self.depth = depth
        openedDepth = depth
        self.items = items
        self.natives = natives
        self.extent = extent
        self.isSnapped = isSnapped
        local = space.local
        surface = space.surface
        clip = space.clip
        flipped = space.flipped
        self.unsupported = unsupported
        self.drawn = drawn
    }

    private mutating func shift(items count: Int, natives other: Int) {
        items = items.lowerBound + count ..< items.upperBound + count
        natives = natives.lowerBound + other ..< natives.upperBound + other
        itemShift += count
        nativeShift += other
    }

    mutating func reuse(in frame: UInt64, depth: Int, items first: Int, natives native: Int, space: GPUIMirrorSpace, extent: CGRect) {
        self.frame = frame
        self.depth = depth
        shift(items: first - items.lowerBound, natives: native - natives.lowerBound)
        move.x += space.local.tx - local.tx
        move.y += space.local.ty - local.ty
        local = space.local
        surface = space.surface
        clip = space.clip
        self.extent = extent
    }

    mutating func leave(in frame: UInt64, depth: Int, items first: Int, natives native: Int, space: GPUIMirrorSpace, extent: CGRect) {
        guard isEmpty else {
            self = GPUIEmission(in: frame, depth: depth, items: first ..< first, natives: native ..< native, extent: extent, isSnapped: isSnapped, space: space)
            return
        }
        reuse(in: frame, depth: depth, items: first, natives: native, space: space, extent: extent)
    }

    func hasMoved(before frame: UInt64) -> Bool { self.frame + 1 == frame && opened != self.frame }

    mutating func follow(_ parent: GPUIEmission) {
        guard frame == parent.opened else { return }
        frame = parent.frame
        shift(items: parent.itemShift, natives: parent.nativeShift)
        let moves = depth == parent.openedDepth
        depth += parent.depth - parent.openedDepth
        guard moves else { return }
        local.tx += parent.move.x
        local.ty += parent.move.y
        clip = clip.offsetBy(dx: parent.move.x, dy: parent.move.y)
        extent = extent.offsetBy(dx: parent.move.x, dy: parent.move.y)
        move.x += parent.move.x
        move.y += parent.move.y
    }

    private func fits(_ space: GPUIMirrorSpace, in frame: UInt64) -> Bool {
        space.projection == nil && self.frame + 1 == frame && flipped == space.flipped
    }

    func move(to space: GPUIMirrorSpace, in frame: UInt64, scale: CGFloat) -> Move? {
        guard fits(space, in: frame), natives.isEmpty || surface == space.surface else { return nil }
        guard local != space.local || clip != space.clip else { return Move(extent: extent) }
        guard natives.isEmpty, let shift = shift(to: space, scale: scale) else { return nil }
        let moved = extent.offsetBy(dx: shift.x, dy: shift.y)
        if !space.clip.intersects(moved), unsupported == 0 { return Move(shift: shift, extent: moved, leaves: true) }
        return isSettled(at: moved, in: space.clip) ? Move(shift: shift, extent: moved) : nil
    }

    func rewrap<Items: RandomAccessCollection>(_ known: Items, in space: GPUIMirrorSpace, frame: UInt64, scale: CGFloat, pushesTransform: Bool,
                                               opacity: (old: Float, new: Float)) -> Rewrap? where Items.Index == Int, Items.Element: GPUIWrapping {
        guard fits(space, in: frame), natives.isEmpty, items.count > 2 else { return nil }
        var next = Rewrap(content: items, extent: extent)
        if pushesTransform {
            guard case let .transform(old)? = known[items.lowerBound].wrapper, known[items.upperBound - 1].wrapper == .endTransform,
                  let new = space.pushed()?.transform else { return nil }
            next.extent = extent.isNull ? .null : extent.applying(old.inverted()).applying(new)
            next.transform = new
            next.content = items.lowerBound + 1 ..< items.upperBound - 1
        } else {
            guard let shift = shift(to: space, scale: scale) else { return nil }
            next.extent = extent.offsetBy(dx: shift.x, dy: shift.y)
            next.shift = shift
        }
        guard isSettled(at: next.extent, in: space.clip) else { return nil }
        if opacity.new != opacity.old {
            guard opacity.new < 1, opacity.old < 1, next.content.count > 2, case .opacity? = known[next.content.lowerBound].wrapper,
                  known[next.content.upperBound - 1].wrapper == .endOpacity else { return nil }
            next.opacity = opacity.new
            next.content = next.content.lowerBound + 1 ..< next.content.upperBound - 1
        }
        return next.transform == nil && next.opacity == nil ? nil : next
    }

    private func shift(to space: GPUIMirrorSpace, scale: CGFloat) -> CGPoint? {
        let new = space.local
        guard local.a == new.a, local.b == new.b, local.c == new.c, local.d == new.d else { return nil }
        let shift = CGPoint(x: new.tx - local.tx, y: new.ty - local.ty)
        guard isSnapped else { return shift }
        let x = shift.x * scale, y = shift.y * scale
        return abs(x - x.rounded()) < 1e-6 && abs(y - y.rounded()) < 1e-6 ? shift : nil
    }

    private func isSettled(at moved: CGRect, in clip: CGRect) -> Bool {
        if extent.isNull || self.clip.contains(extent) && clip.contains(moved) { return true }
        return !self.clip.intersects(extent) && !clip.intersects(moved)
    }
}
#endif
