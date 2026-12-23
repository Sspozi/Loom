import Foundation
import LoomCore
import LoomGeometry

enum LoomGlassTierPosition: Equatable {
    case keep
    case top
    case at(Int)
    case below(Int)
}

enum LoomGlassTierResize: Equatable {
    case keep
    case wait
    case now
}

enum LoomGlassTierLayoutPlan {
    static let tierLimit = LoomGlassTierChoice.limit
    static let poolLimit = 16

    static func position<Layer: AnyObject>(of host: Layer, at index: Int, in layers: [Layer]) -> LoomGlassTierPosition {
        layers.indices.contains(index) && layers[index] === host ? .keep : .at(index)
    }

    static func blendingPosition<Layer: AnyObject>(of host: Layer, in layers: [Layer], isContent: (Layer) -> Bool) -> LoomGlassTierPosition {
        let content = layers.firstIndex { $0 !== host && isContent($0) } ?? layers.count
        if content > 0, layers[content - 1] === host { return .keep }
        return content < layers.count ? .below(content) : .top
    }

    static func resize(from current: CGSize, to next: CGSize, blends: Bool) -> LoomGlassTierResize {
        guard current != next else { return .keep }
        return blends && current.height == next.height && current.width > 0 && next.width > 0 ? .wait : .now
    }

    static func keptBounds(currentWidth: CGFloat, nextWidth: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: 0, y: 0, width: min(currentWidth, nextWidth), height: height)
    }

    static func allMembersFit(kept: CGRect, frames: [CGRect]) -> Bool {
        frames.allSatisfy { $0.isNull || kept.contains($0) }
    }

    static func canAllocateTier(existingCount: Int) -> Bool {
        existingCount < tierLimit
    }

    static func shouldPoolTier(poolCount: Int) -> Bool {
        poolCount < poolLimit
    }
}
