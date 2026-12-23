import Foundation

package enum LoomMediaScrollContainerPolicy {
    package enum Insertion {
        case belowRaised, belowOverlay, top
    }

    package static func insertion(raisedAttached: Bool, overlayAttached: Bool) -> Insertion {
        if raisedAttached { return .belowRaised }
        return overlayAttached ? .belowOverlay : .top
    }

    package static func raisedCeiling(in planes: [LoomScrollPlane]) -> Int? {
        LoomScrollPlane.ceiling(of: .raised, in: planes)
    }

    package static func plane(raised: Bool, overlay: Bool, above: Bool) -> LoomScrollPlane {
        if raised { return .raised }
        if overlay { return .overlay }
        return above ? .above : .media
    }

    package static func follow(contentOrigin: CGPoint, contentSize: CGSize, currentFrame: CGRect) -> CGRect? {
        let frame = CGRect(origin: contentOrigin, size: contentSize)
        return frame == currentFrame ? nil : frame
    }

    package static func allowsRaisedHost(isVerticalScroll: Bool, attached: Bool, mediaFollowsScroll: Bool, hostedViewsFollowScroll: Bool) -> Bool {
        isVerticalScroll && attached && (mediaFollowsScroll || hostedViewsFollowScroll)
    }

    @inlinable package static func syncRaised<Scroll: AnyObject, Layer, LiveScrolls: Sequence>(
        scroll: Scroll?, liveScrolls: @autoclosure () -> LiveScrolls, attachedLayer: (Scroll) -> Layer?,
        place: (Scroll, Layer) -> Void, prune: (Bool) -> Void
    ) where LiveScrolls.Element == Scroll? {
        guard let scroll, liveScrolls().contains(where: { $0 === scroll }) else {
            prune(false)
            return
        }
        if let layer = attachedLayer(scroll) { place(scroll, layer) }
        prune(true)
    }
}
