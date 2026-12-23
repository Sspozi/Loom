import CLoomHost
import Foundation
import LoomCore

struct SearchLayout {
    static let textPadding: CGFloat = 5
    static let promptPadding: CGFloat = 2

    let model: LoomSearchFieldModel
    private let frames: LoomSearchFieldLayout
    private let promptSize: CGSize
    private let mirrored: Bool

    init(_ e: Element, block: TextBlock, focused: Bool, hasText: Bool) {
        let s = e.style, padding = s.logicalPadding
        promptSize = CGSize(width: block.size.width.rounded(.up), height: block.size.height.rounded(.up))
        mirrored = e.rightToLeft
        model = LoomSearchFieldModel(state: focused ? .focus : .none, hasText: hasText, isLoading: s.loading, isBare: s.stripWheel)
        frames = LoomSearchFieldLayout(size: e.frame.size, placeholderSize: CGSize(width: promptSize.width + Self.promptPadding * 2, height: promptSize.height),
                                       searchImageSize: LoomSearchFieldIcon.magnifier.size, clearSize: LoomSearchFieldIcon.clear.size, alignsLeft: model.showsText,
                                       bareInsets: s.stripWheel ? .init(left: padding.leading, right: padding.trailing) : nil)
    }

    var area: CGRect {
        let input = frames.inputFrame
        return placed(CGRect(x: input.minX + Self.textPadding, y: 0, width: max(0, input.width - Self.textPadding * 2), height: frames.size.height))
    }

    var icon: CGRect? {
        guard !model.isBare else { return nil }
        return placed(frames.iconFrame.offsetBy(dx: frames.holderFrame.minX, dy: frames.holderFrame.minY))
    }

    var prompt: CGRect? {
        guard !model.isBare, !model.hasText else { return nil }
        return placed(CGRect(x: frames.holderFrame.minX + frames.placeholderFrame.minX + Self.promptPadding, y: 0, width: promptSize.width, height: frames.size.height))
    }

    var spinner: CGRect? { model.showsSpinner ? placed(frames.spinnerFrame) : nil }

    func clear(scale: CGFloat) -> CGRect? { model.showsClear && !model.isBare ? placed(frames.clearFrame(scale: scale)) : nil }

    func cancels(at point: CGPoint, scale: CGFloat) -> Bool {
        let p = mirrored ? CGPoint(x: frames.size.width - point.x, y: point.y) : point
        return model.release(at: p, pressedClear: model.pressesClear(at: p, in: frames, scale: scale), isResponder: true, in: frames, scale: scale) == .cancel
    }

    private func placed(_ rect: CGRect) -> CGRect {
        mirrored ? CGRect(x: frames.size.width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height) : rect
    }
}

final class SearchSlide {
    private static let duration = 0.2
    private static let curve = LoomTimingCurve(.named("easeOut"))
    private var target: Double?
    private var focused = false
    private var from = 0.0
    private var start = 0.0

    static func of(_ e: Element) -> SearchSlide {
        if let slide = e.renderObject as? SearchSlide { return slide }
        let slide = SearchSlide()
        e.renderObject = slide
        return slide
    }

    func offset(to x: Double, focused: Bool, still: Bool, at time: Double) -> Double {
        if let target, focused != self.focused, !still {
            from = target + remaining(at: time) - x
            start = time
        } else if x != target || still {
            from = 0
        }
        target = x
        self.focused = focused
        return remaining(at: time)
    }

    private func remaining(at time: Double) -> Double {
        let progress = (time - start) / Self.duration
        return from == 0 || progress >= 1 ? 0 : from * (1 - Self.curve.value(at: max(0, progress)))
    }
}

extension Painter {
    func search(_ e: Element, _ search: SearchLayout, _ block: TextBlock, _ c: Canvas) -> Double {
        let gray = palette.ink(.token("grayIcon"), "secondary")
        if let spinner = search.spinner { spinnerFins(c, spinner, palette.ink(e.effectiveForeground, "text")) }
        if let clear = search.clear(scale: scale) { icon(.clear, c, clear, gray) }
        guard let frame = search.icon else { return 0 }
        let shift = SearchSlide.of(e).offset(to: Double(frame.minX), focused: search.model.state == .focus, still: reducesMotion, at: time)
        if shift != 0 { again(1.0 / 60) }
        c.clipping(CGRect(origin: .zero, size: e.frame.size), Radii()) { inner in
            icon(.magnifier, inner, frame.offsetBy(dx: CGFloat(shift), dy: 0), palette.ink(e.style.tint) ?? gray)
            guard let prompt = search.prompt else { return }
            inner.text(block, x: Double(prompt.minX) + shift, y: Double(prompt.height - block.size.height) / 2, width: Double(prompt.width), align: .start)
        }
        return shift
    }

    func icon(_ icon: LoomSearchFieldIcon, _ c: Canvas, _ frame: CGRect, _ ink: Ink) {
        var c = c
        let fit = Double(frame.width / icon.side)
        c.t = Affine.scale(fit, fit).then(.translation(Double(frame.minX), Double(frame.minY))).then(c.t)
        let center = CGPoint(x: icon.circle.midX, y: icon.circle.midY), radius = Double(icon.circle.width) / 2, width = Double(LoomSearchFieldIcon.lineWidth)
        guard icon.isSolid else {
            c.arc(center, radius, 0, 2 * .pi, width: width, ink)
            loom_path_begin()
            for line in icon.lines {
                c.move(Double(line.start.x), Double(line.start.y))
                c.line(Double(line.end.x), Double(line.end.y))
            }
            return loom_path_stroke(ink.faded(c.alpha).packed, Float(width * c.t.magnitude), 1, 1)
        }
        loom_path_begin()
        disc(c, center, radius)
        let half = width / 2, bend = half * 0.5522847498
        for (index, arm) in icon.lines.flatMap({ [$0.start, $0.end] }).sorted(by: { atan2($0.y - center.y, $0.x - center.x) < atan2($1.y - center.y, $1.x - center.x) }).enumerated() {
            let dx = Double(arm.x - center.x), dy = Double(arm.y - center.y), length = hypot(dx, dy), ux = dx / length, uy = dy / length
            func at(_ along: Double, _ across: Double) -> (Double, Double) { (Double(center.x) + ux * along - uy * across, Double(center.y) + uy * along + ux * across) }
            let inner = at(half, -half), near = at(length, -half), a = at(length + bend, -half), b = at(length + half, -bend), tip = at(length + half, 0)
            let d = at(length + half, bend), f = at(length + bend, half), far = at(length, half)
            if index == 0 { c.move(inner.0, inner.1) } else { c.line(inner.0, inner.1) }
            c.line(near.0, near.1)
            c.cubic(a.0, a.1, b.0, b.1, tip.0, tip.1)
            c.cubic(d.0, d.1, f.0, f.1, far.0, far.1)
        }
        loom_path_close()
        loom_path_fill(ink.faded(c.alpha).packed, true)
    }

    private func disc(_ c: Canvas, _ center: CGPoint, _ r: Double) {
        let x = Double(center.x), y = Double(center.y), k = r * 0.5522847498
        c.move(x + r, y)
        c.cubic(x + r, y + k, x + k, y + r, x, y + r)
        c.cubic(x - k, y + r, x - r, y + k, x - r, y)
        c.cubic(x - r, y - k, x - k, y - r, x, y - r)
        c.cubic(x + k, y - r, x + r, y - k, x + r, y)
        loom_path_close()
    }
}
