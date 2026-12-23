import Foundation
import LoomCore
import LoomGeometry

struct LoomTooltipRegion: Equatable {
    var rect: CGRect
    var text: String

    static func unchanged(_ found: [LoomTooltipRegion], since registered: [CGRect]) -> Int {
        var count = 0
        while count < found.count, count < registered.count, found[count].rect == registered[count] { count += 1 }
        return count
    }
}

extension LoomHitPoseHost {
    static func tooltipRegions(under root: Element, clip: CGRect, nodes: Set<Int32>) -> [LoomTooltipRegion] {
        var found: [LoomTooltipRegion] = []
        collectTooltips(root, toRoot: .identity, clip: clip, nodes: nodes, into: &found)
        return found
    }

    private static func collectTooltips(_ e: Element, toRoot: CGAffineTransform, clip: CGRect, nodes: Set<Int32>, into found: inout [LoomTooltipRegion]) {
        guard nodes.contains(e.node), !e.style.hidden, e.style.opacity > 0 else { return }
        if e.kind.isTransparent {
            guard let rows = e.lazyRows else {
                for c in e.children { collectTooltips(c, toRoot: toRoot, clip: clip, nodes: nodes, into: &found) }
                return
            }
            let pin = e.pinnedRow
            if let span = e.realizedSpan {
                for index in span {
                    guard let row = rows[index], row !== pin?.row else { continue }
                    collectTooltips(row, toRoot: toRoot, clip: clip, nodes: nodes, into: &found)
                }
            }
            if let pin { collectTooltips(pin.row, toRoot: CGAffineTransform(translationX: 0, y: pin.dy).concatenating(toRoot), clip: clip, nodes: nodes, into: &found) }
            return
        }
        let shown = pose(e).map { $0.concatenating(toRoot) } ?? toRoot
        let visible = e.frame.applying(shown).intersection(clip)
        let onScreen = LoomTooltipSyncPlan.isVisibleOnScreen(isNull: visible.isNull, width: visible.width, height: visible.height)
        guard onScreen || escapesFrame(e) else { return }
        if onScreen, !e.style.tooltip.isEmpty { found.append(LoomTooltipRegion(rect: visible, text: e.style.tooltip)) }
        guard !e.children.isEmpty else { return }
        var inner = e.frame.origin
        if e.kind.isScroll {
            inner.x -= e.scrollOffset.x
            inner.y -= e.scrollOffset.y
        }
        let childToRoot = CGAffineTransform(translationX: inner.x, y: inner.y).concatenating(shown)
        let childClip = e.kind.isScroll || e.style.clip ? visible : clip
        for c in e.children { collectTooltips(c, toRoot: childToRoot, clip: childClip, nodes: nodes, into: &found) }
    }
}
