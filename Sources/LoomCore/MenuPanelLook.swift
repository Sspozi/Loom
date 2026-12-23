import Foundation
import LoomGeometry

public enum LoomMenuBackdrop: Equatable {
    case glass
    case blur
    case veil
}

public struct LoomMenuShadow: Equatable {
    public var radius: CGFloat
    public var opacity: Float
    public var drop: CGFloat

    public init(radius: CGFloat, opacity: Float, drop: CGFloat = 0) {
        self.radius = radius
        self.opacity = opacity
        self.drop = drop
    }

    public static let menu = LoomMenuShadow(radius: 8, opacity: 0.2)
    public static let glassMenu = LoomMenuShadow(radius: 8, opacity: 0.32, drop: 3)

    package static func under(_ backdrop: LoomMenuBackdrop, supportsGlass: Bool) -> LoomMenuShadow {
        backdrop == .glass && supportsGlass ? .glassMenu : .menu
    }
}

package struct LoomMenuPanelLook: Equatable {
    package struct Edge: Equatable {
        package let width: CGFloat
        package let gray: CGFloat
        package let alpha: CGFloat
        package let outset: CGFloat
    }

    package let backdrop: LoomMenuBackdrop
    package let hostsContentInGlass: Bool
    package let rasterizes: Bool
    package let rasterizationScale: CGFloat?
    package let rim: Edge
    package let hairline: Edge

    package init(_ wanted: LoomMenuBackdrop, hasGlass: Bool, dark: Bool, scale: CGFloat, glassHostsContent: Bool, rasterizesVeil: Bool) {
        backdrop = wanted == .glass && !hasGlass ? .blur : wanted
        hostsContentInGlass = backdrop == .glass && glassHostsContent
        rasterizes = backdrop == .veil && rasterizesVeil
        rasterizationScale = backdrop == .glass ? nil : scale
        rim = Edge(width: 1, gray: 1, alpha: dark ? 0.1 : 0.5, outset: 0)
        hairline = Edge(width: 0.5, gray: 0, alpha: dark ? 0.85 : 0.2, outset: 0.5)
    }

    package var clipsParts: Bool { !hostsContentInGlass }
    package var morphsCorner: Bool { backdrop != .glass }
}

package struct LoomMenuGrowth {
    package let fractions: [Double]
    package let transforms: [LoomTransform3D]
    package let opacities: [Double]
    package let radii: [CGFloat]?

    package init(_ bubble: LoomMenuBubble, about pivot: CGPoint, look: LoomMenuPanelLook) {
        fractions = bubble.frames.map(\.fraction)
        transforms = bubble.frames.map { .scale($0.scale, about: pivot) }
        opacities = bubble.frames.map { Double($0.opacity) }
        radii = bubble.morphsCorner && look.morphsCorner ? bubble.frames.map(\.radius) : nil
    }

    package func radii(of edge: LoomMenuPanelLook.Edge? = nil) -> [Double]? {
        radii?.map { Double($0) + Double(edge?.outset ?? 0) }
    }
}

package struct LoomTopPanelGrowth: Equatable {
    package static let seconds = 0.28

    package let from: LoomTransform3D
    package let to: LoomTransform3D

    package init(menu: CGRect, frame: CGRect, cursor: CGPoint, bounds: CGRect, anchorPoint: CGPoint, flipped: Bool) {
        let anchor = LoomMenuPlacement.topPanelAnchor(menu: menu, frame: frame, cursor: cursor)
        let pivot = LoomMenuPlacement.appearanceOrigin(anchor: anchor, bounds: bounds, anchorPoint: anchorPoint, flipped: flipped)
        from = .scale(0.2, about: pivot)
        to = .scale(1, about: pivot)
    }
}
