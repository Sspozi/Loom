import Foundation
import LoomCore

enum LoomPipelinePolicy {
    static func usesFractionalFrames(requested: Bool, document: Document) -> Bool {
        requested || document.meta["pixelSnap"] != nil
    }

    static func textPreparationPlan(alreadyStarted: Bool, document: Document) -> Bool? {
        guard !alreadyStarted, document.nodes.contains(where: { $0.kind == .text }) else { return nil }
        return document.nodes.contains { node in
            node.kind == .text && node.props.contains { $0.key == .fontWeight || $0.key == .font }
        }
    }

    static func shouldUpdateScale(current: CGFloat, next: CGFloat) -> Bool { current != next }

    static func rethemePlan(currentImageScale: CGFloat?, nextImageScale: CGFloat?, keepsLayout: Bool)
        -> (rescale: Bool, touchSubtree: Bool, invalidateAllLayout: Bool) {
        let rescale = currentImageScale != nextImageScale
        return (rescale, !rescale && keepsLayout, !keepsLayout)
    }

    static func shouldInvalidateThemedText(themed: Bool, hasHost: Bool, boxPaletteIdentity: Int, targetIdentity: Int) -> Bool {
        themed && !hasHost && boxPaletteIdentity != targetIdentity
    }
}

enum LoomPipelineMediaNotification {
    static func changedDataID(hasHostedLayers: Bool, userInfoValue: @autoclosure () -> Any?) -> String? {
        hasHostedLayers ? userInfoValue() as? String : nil
    }
}
