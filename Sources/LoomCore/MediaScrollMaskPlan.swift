import Foundation

package enum LoomMediaScrollMaskPlan {
    package static func shouldRestack(
        placingMedia: Bool,
        restacking: Bool,
        hasOverlayOrRaised: Bool,
        isRaisedView: Bool
    ) -> Bool {
        !placingMedia && !restacking && hasOverlayOrRaised && !isRaisedView
    }

    package static func shouldKeepMask(visibleRect: CGRect?) -> Bool {
        visibleRect != nil
    }

    package static func shouldUpdateFrame(current: CGRect, next: CGRect) -> Bool {
        current != next
    }
}
