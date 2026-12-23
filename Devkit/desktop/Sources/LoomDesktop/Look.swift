import Foundation
import LoomCore

extension ElementStyle {
    var desktopBackdrop: Value {
        let value = backdrop
        if case let .record(fields) = value, fields["material"]?.asString == "variableBlur" { return .null }
        return value
    }
}

final class Look {
    enum Surface {
        case none
        case plain(Ink?, border: Double, Ink)
        case custom

        var isSeen: Bool {
            if case .none = self { return false }
            return true
        }
    }

    final class Text {
        let width: CGFloat
        let ink: Ink?
        let content: Typesetter.Content
        let block: TextBlock

        init(_ e: Element, _ type: Typesetter, width: CGFloat, ink: Ink?) {
            self.width = width
            self.ink = ink
            let text = type.text(e, drawing: true, ink: ink)
            content = text.content
            block = type.block(e, text, width: width)
        }
    }

    let stamp: UInt32
    let palette: Int
    let hidden: Bool
    let skipped: Bool
    let cuts: Bool
    let groups: Bool
    let draws: Bool
    let clips: Bool
    let guarded: Bool
    let bounded: Bool
    let hasShadowStyle: Bool
    let hasMask: Bool
    let bendsBottom: Bool
    let blend: Blend?
    let oneSided: Bool
    let opacity: Double
    let padding: Insets
    let blur: Double
    let surface: Surface
    let isPlain: Bool
    let isFrameOnly: Bool
    private let posed: Bool
    private let rounded: Bool
    private var corners: (size: CGSize, radii: Radii)?
    private var text: Text?
    var changes: ShownContent?
    let hasParticleOverlay: Bool
    let effect: ShaderEffect?
    let isShaded: Bool
    var checkmark: Checkmark?
    var linear: LinearBar?
    var reach: Area?

    init(_ e: Element, _ palette: Palette, _ generation: Int) {
        let s = e.style, scrolls = e.kind.isScroll
        hasParticleOverlay = e.kind != .particles && s.particles != .null
        stamp = e.styleStamp
        self.palette = generation
        effect = s.shader == .null ? nil : ShaderEffect(e)
        isShaded = effect != nil || s.alphaMorphology != .null && ShaderEffect.covers(e)
        hidden = s.hidden
        let blending = s.blend
        blend = blending.isEmpty ? nil : Blend(blending)
        cuts = Blend.cuts(blending) && !s.hidden && !s.maskContent
        skipped = s.hidden || s.maskContent || cuts
        groups = s.glassGroup >= 0
        draws = Self.draws(e.kind)
        let backdrop = s.backdrop, clipsChildren = s.clip && !GlassLook.isGlass(backdrop) && !GlassLook.isBaked(backdrop)
        clips = (clipsChildren || scrolls) && s.shadow == 0 && s.pathData.isEmpty
        bounded = s.clip || scrolls
        hasShadowStyle = s.shadowStyle != .null
        hasMask = s.mask != .null
        bendsBottom = s.bendsBottom
        guarded = s.preventsCapture
        oneSided = s.hidesBackface
        opacity = Self.opacity(e)
        padding = s.padding
        blur = Self.blur(e)
        surface = Self.surface(e, palette)
        posed = s.scale != 1 || s.scaleX != 1 || s.scaleY != 1 || s.rotation != 0 || s.offsetX != 0 || s.offsetY != 0 || s.rotation3D != .null
        isPlain = opacity == 1 && blur == 0 && blend == nil && !posed && !oneSided && !guarded && !hasParticleOverlay && !hasMask && !hasShadowStyle && !isShaded
        isFrameOnly = !surface.isSeen && !draws && !groups && !clips && !scrolls
        rounded = s.cornerRadius != 0 || s.corners != .null
    }

    static func opacity(_ e: Element) -> Double { Double(e.style.opacity) * (e.kind == .segments && e.style.disabled ? 0.45 : 1) }

    static func blur(_ e: Element) -> Double { min(200, max(0, Double(e.style.blur))) }

    private static func draws(_ kind: NodeKind) -> Bool {
        switch kind {
        case .vstack, .hstack, .zstack, .spacer, .button, .scroll, .hscroll, .list, .hlist, .grid, .wrap, .fits, .rect, .circle, .conditional, .forEach, .group, .bind: return false
        default: return true
        }
    }

    private static func surface(_ e: Element, _ palette: Palette) -> Surface {
        let s = e.style
        guard s.ripple == nil else { return .custom }
        guard e.kind != .textField, e.kind != .searchField, s.shadow <= 0, s.shadowStyle == .null, s.pathData.isEmpty, s.gradient == .null, s.backdrop == .null,
              s.borderSides == .null, s.dash == .null, s.mask == .null, s.shader == .null, s.pressColor == nil, s.hoverColor == nil else { return .custom }
        let ink: Ink?
        switch e.kind {
        case .circle, .rect: ink = palette.ink(s.background ?? s.foreground)
        case .divider, .slider, .progress, .toggle, .segments, .stepSlider, .radialProgress: ink = nil
        default: ink = palette.ink(s.background)
        }
        let border = e.kind == .segments ? 0 : Double(s.borderWidth)
        if ink == nil, border <= 0 { return .none }
        return .plain(ink, border: border, border > 0 ? palette.ink(s.borderColor, "separator") : .clear)
    }

    func moves(_ e: Element) -> Bool { posed || e.rightToLeft }

    func radii(_ e: Element, _ size: CGSize) -> Radii {
        if e.kind == .circle { return Radii(Double(min(size.width, size.height) / 2)) }
        guard rounded else { return Radii() }
        if let corners, corners.size == size { return corners.radii }
        let radii = Radii(e.style, size)
        corners = (size, radii)
        return radii
    }

    func text(_ e: Element, _ type: Typesetter, width: CGFloat, ink: Ink? = nil) -> Text {
        if let text, text.width == width, text.ink == ink {
            type.keep(text.block)
            return text
        }
        let made = Text(e, type, width: width, ink: ink)
        text = made.content.marks.contains { $0.image != nil || $0.spoiler } ? nil : made
        return made
    }
}
