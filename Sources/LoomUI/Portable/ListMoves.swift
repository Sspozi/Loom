import Foundation
import LoomCore

struct LoomListMove {
    struct Travel: Equatable {
        let moves: Bool
        let startsOnScreen: Bool
        let endsOnScreen: Bool

        func crossfades(whenSeenThroughout: Bool) -> Bool {
            moves && (startsOnScreen || endsOnScreen) && (whenSeenThroughout || !startsOnScreen || !endsOnScreen)
        }
    }

    let list: Element
    let key: Value
    let oldRow: Element?
    let oldY: CGFloat
    let oldHeight: CGFloat
    let oldScrollOffset: CGFloat

    init(_ move: LoomLazyRowMove, in scroll: Element, top: CGFloat) {
        let heights = move.list.rowHeightList
        list = move.list
        key = move.key
        oldRow = move.row
        oldY = top + move.oldOffset - scroll.scrollOffset.y
        oldHeight = move.row?.locals.last?.asInt.flatMap { heights.indices.contains($0) ? heights[$0] : nil } ?? 0
        oldScrollOffset = scroll.scrollOffset.y
    }

    func travel(to index: Int, in scroll: Element, top: CGFloat) -> Travel? {
        guard list.rowOffsets.indices.contains(index), list.rowHeightList.indices.contains(index) else { return nil }
        let y = top + list.rowOffsets[index] - scroll.scrollOffset.y, screen = scroll.frame.height
        return Travel(moves: abs(oldY - y) > 0.001, startsOnScreen: oldRow != nil && oldY < screen && oldY + oldHeight > 0,
                      endsOnScreen: y < screen && y + list.rowHeightList[index] > 0)
    }
}

struct LoomListRowCrossfade {
    let outgoing: Element?
    let incoming: Element?
    let visibleOrigin: Bool
    let scrollShift: CGFloat

    func snapshotTarget<Layer: AnyObject>(isAttached: (Layer) -> Bool) -> Layer? {
        guard visibleOrigin, let outgoing else { return nil }
        func projectedLayer(_ element: Element) -> Layer? {
            if let layer = element.renderObject as? Layer, isAttached(layer) { return layer }
            for child in element.children {
                if let layer = projectedLayer(child) { return layer }
            }
            return nil
        }
        return projectedLayer(outgoing)
    }
}
