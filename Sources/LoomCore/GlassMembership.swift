public struct LoomBlendingGlassRole: Equatable {
    public let isBoundary: Bool
    public let isBlocked: Bool
    public let hasGlass: Bool
    public let isInteractive: Bool
    public let paintsBetweenMembers: Bool

    package init(isBoundary: Bool, isBlocked: Bool, hasGlass: Bool, isInteractive: Bool, paintsBetweenMembers: Bool) {
        self.isBoundary = isBoundary
        self.isBlocked = isBlocked
        self.hasGlass = hasGlass
        self.isInteractive = isInteractive
        self.paintsBetweenMembers = paintsBetweenMembers
    }
}

public enum LoomGlassMembership {
    package static func boundary(above e: Element) -> Element? {
        var parent = e.parent
        while let element = parent {
            if element.style.glassGroup >= 0 { return element }
            parent = element.parent
        }
        return nil
    }

    public static func isPlainLeaf(_ e: Element) -> Bool {
        !e.kind.isTransparent && e.children.isEmpty && e.style.backdrop == .null && e.style.glassGroup < 0
    }

    package static func walk(_ elements: [Element], blocked: Bool = false, role: (Element) -> LoomBlendingGlassRole?, join: (Element) -> Bool) {
        for e in elements {
            guard let own = role(e), e.rendered || e.kind.isTransparent, !e.style.hidden else { continue }
            let joins = !blocked && own.canJoin && join(e)
            if own.isBoundary { continue }
            walk(e.children, blocked: blocked || own.blocksChildren(joined: joins), role: role, join: join)
        }
    }

    fileprivate static func field(_ v: Value, _ name: String) -> Value? {
        guard case let .record(r) = v else { return nil }
        return r[name]
    }
}

public extension LoomBlendingGlassRole {
    init(_ e: Element, in document: Document?, mergesPaths: Bool = false, isRaised: @autoclosure () -> Bool) {
        let s = e.style
        let glass = LoomGlassMembership.field(s.backdrop, "material")?.text == "glass"
        let clipsGlass = glass && LoomGlassMembership.field(s.backdrop, "clip")?.isTruthy == true
        let drawnCornersClip = LoomGlassMembership.field(s.corners, "curve")?.text == "drawn"
        let keyframes = s.keyframes?.values
        let hasMotionKeyframes = keyframes.map { tracks in
            tracks["opacity"] != nil || tracks["scale"] != nil || tracks["scaleX"] != nil ||
                tracks["scaleY"] != nil || tracks["rotation"] != nil || tracks["x"] != nil || tracks["y"] != nil
        } ?? false
        let hasBackgroundKeyframes = s.keyframes?.colors["background"] != nil
        let hasBlurKeyframes = keyframes?["blur"] != nil
        let hasShadowKeyframes = keyframes?["shadowOpacity"] != nil
        let declaresBackground: Bool
        if let document, document.nodes.indices.contains(Int(e.node)) {
            let node = document.nodes[Int(e.node)]
            declaresBackground = node.prop(.background) != nil || node.prop(.hoverColor) != nil || node.prop(.pressColor) != nil
        } else {
            declaresBackground = false
        }
        let isBlocked = s.hidden || s.clip || drawnCornersClip || clipsGlass ||
            s.mask != .null || s.maskContent || s.shader != .null ||
            s.opacity < 1 || hasMotionKeyframes ||
            s.scale != 1 || s.scaleX != 1 || s.scaleY != 1 || s.rotation != 0 ||
            s.rotation3D != .null || s.transform != .null || s.anchor != .null || s.cube != .null ||
            declaresBackground || s.background != nil || s.hoverColor != nil || s.pressColor != nil || hasBackgroundKeyframes ||
            s.gradient != .null || (!glass && s.backdrop != .null) || s.blur != 0 || hasBlurKeyframes || !s.blend.isEmpty ||
            s.borderWidth != 0 || s.borderSides != .null || s.dash != .null || s.stroke != .null ||
            s.shadow != 0 || s.shadowStyle != .null || hasShadowKeyframes ||
            s.rasterize != .null || s.particles != .null || s.replicate != .null || (!mergesPaths && !s.pathData.isEmpty) ||
            s.aboveNatives || s.belowNatives || isRaised() ||
            s.physics != .null || s.body != .null ||
            e.kind.isScroll || e.kind == .list || e.kind == .hlist || s.pager || e.kind == .particles
        let paintsBetweenMembers: Bool
        switch e.kind {
        case .rect, .circle, .divider, .image, .svg: paintsBetweenMembers = true
        default: paintsBetweenMembers = false
        }
        self.init(isBoundary: s.glassGroup >= 0, isBlocked: isBlocked, hasGlass: glass,
                  isInteractive: glass && LoomGlassMembership.field(s.backdrop, "interactive")?.isTruthy == true, paintsBetweenMembers: paintsBetweenMembers)
    }

    var canJoin: Bool { hasGlass && !isBlocked }

    func blocksChildren(joined: Bool) -> Bool {
        isBlocked || isInteractive || paintsBetweenMembers || (hasGlass && !joined)
    }

    func needsWalk(after previous: Self?, childrenChanged: Bool) -> Bool {
        previous != self || (childrenChanged && !isBoundary)
    }
}
