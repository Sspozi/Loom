import LoomGeometry

public enum RadialGlyphDrawing: Equatable {
    case none
    case strokes([[LoomPoint]], width: CGFloat)
    case play(origin: LoomPoint, scale: CGFloat)
    case icon(String)
    case cancelIcon

    public init(_ glyph: RadialGlyph, diameter: CGFloat, ringInnerRadius: CGFloat, hasCancelIcon: Bool) {
        switch glyph {
        case .none, .impossible:
            self = .none
        case .success:
            let check = RadialProgressCheckmark(diameter: diameter)
            self = .strokes([[check.tip, check.corner, check.start]], width: check.lineWidth)
        case .fetching where hasCancelIcon:
            self = .cancelIcon
        case .fetching:
            let cross = RadialProgressGlyphGeometry.cross(diameter: diameter, ringInnerRadius: ringInnerRadius)
            self = .strokes([[cross.first.from, cross.first.to], [cross.second.from, cross.second.to]], width: cross.lineWidth)
        case .remote:
            let arrow = RadialProgressGlyphGeometry.arrow(diameter: diameter)
            self = .strokes([[arrow.stem.from, arrow.stem.to], [arrow.first.from, arrow.first.to, arrow.second.from]], width: arrow.lineWidth)
        case .play:
            self = .play(origin: RadialProgressPlayShape.origin(diameter: diameter), scale: RadialProgressPlayShape.scale(diameter: diameter))
        case let .icon(name):
            self = .icon(name)
        }
    }
}
