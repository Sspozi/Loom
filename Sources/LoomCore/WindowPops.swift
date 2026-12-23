import Foundation
import LoomGeometry

package struct WindowPops<Window: AnyObject> {
    private struct Hide {
        weak var window: Window?
        let id: Int
    }

    private var hides: [Hide] = []
    private var lastID = 0

    package init() {}

    package var count: Int { hides.count }

    package mutating func show(_ window: Window) {
        hides.removeAll { $0.window == nil || $0.window === window }
    }

    package mutating func hide(_ window: Window) -> Int {
        show(window)
        lastID += 1
        hides.append(Hide(window: window, id: lastID))
        return lastID
    }

    package mutating func finish(_ hide: Int, of window: Window) -> Bool {
        guard let index = hides.firstIndex(where: { $0.id == hide && $0.window === window }) else { return false }
        hides.remove(at: index)
        return true
    }
}

package struct WindowPopScale: Equatable {
    package static let away: CGFloat = 1.04

    package let from: LoomTransform3D
    package let to: LoomTransform3D
    package let holds: Bool

    package init?(hiding: Bool, reducesMotion: Bool, size: CGSize, scale: CGFloat?) {
        guard !reducesMotion else { return nil }
        let pivot = PixelPivot(size: size, scale: scale ?? 2)
        from = pivot.scaled(hiding ? 1 : Self.away)
        to = pivot.scaled(hiding ? Self.away : 1)
        holds = hiding
    }
}
