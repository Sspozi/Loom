import Foundation
import LoomCore
import LoomGeometry

enum LoomInteractionRules {
    static func isHeld(isHidden: Bool, opacity: Float?) -> Bool { isHidden || (opacity ?? 1) == 0 }

    static func hasProxy(_ frame: CGRect, in bounds: CGRect) -> Bool { frame.width > 0 && frame.height > 0 && frame.intersects(bounds) }

    static func canDrop(isHeld: Bool, isHidden: Bool) -> Bool { !isHeld && !isHidden }

    static func conceal(_ id: String, _ hidden: Bool, in ids: inout Set<String>) {
        if hidden { ids.insert(id) } else { ids.remove(id) }
    }

    static func cornerRadius(_ style: ElementStyle, layer layerRadius: CGFloat, size: CGSize) -> CGFloat {
        let declared = style.morphRadius, limit = min(size.width, size.height) / 2
        guard declared != .null else { return layerRadius }
        if case let .double(fixed) = declared { return max(0, min(CGFloat(fixed), limit)) }
        var radius = layerRadius
        if radius <= 0 { radius = style.cornerRadius }
        if radius <= 0, case let .record(glass) = style.backdrop, glass["material"]?.text == "glass" {
            radius = CGFloat(glass["radius"]?.asDouble ?? glass["cornerRadius"]?.asDouble ?? 16)
        }
        return max(0, min(radius, limit))
    }

    static func liveIDs(under root: Element, among ids: Set<String>) -> Set<String> {
        var live: Set<String> = []
        func visit(_ e: Element) {
            let id = e.style.id
            if !id.isEmpty, ids.contains(id) { live.insert(id) }
            for c in e.children where e.hostsChosenAlternative(c) { visit(c) }
        }
        visit(root)
        return live
    }

    static func pixels(_ size: CGSize, scale: CGFloat) -> (width: Int, height: Int)? {
        guard size.width > 0, size.height > 0 else { return nil }
        return (Int((size.width * scale).rounded(.up)), Int((size.height * scale).rounded(.up)))
    }
}
