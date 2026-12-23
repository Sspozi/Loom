import Foundation
import LoomCore

struct Wallpaper {
    let inks: [Ink]
    let phase: Int
    let duration: Double
    let rotation: Double
    let canvas: Value?

    init?(_ value: Value, _ palette: Palette) {
        guard case let .record(g) = value, g["type"]?.text == "wallpaper" else { return nil }
        let pattern = g["pattern"]?.text ?? ""
        switch g["colors"] {
        case let .list(items)?:
            guard !items.isEmpty || !pattern.isEmpty else { return nil }
            inks = items.map { palette.ink(ColorRef($0), "clear").opaque(1) }
        case nil, .null?: inks = [palette.ink(.token("card"), "background").opaque(1)]
        default: return nil
        }
        if !pattern.isEmpty { Log.note("no drawing for wallpaper pattern \(pattern)") }
        phase = g["phase"]?.asInt ?? 0
        duration = g["duration"]?.asDouble ?? 0.5
        rotation = g["rotation"]?.asDouble ?? 0
        canvas = g["canvas"]
    }

    var colors: [[Float]] { inks.map { [Float($0.r), Float($0.g), Float($0.b)] } }
}

final class WallpaperMotion {
    struct Picture {
        let bgra: [UInt8]
        let width: Int
        let height: Int

        func frame(over area: CGRect) -> CGRect {
            area.insetBy(dx: -area.width / CGFloat(width - 2), dy: -area.height / CGFloat(height - 2))
        }
    }

    var turn = 0
    private var colors: [[Float]] = []
    private var size = CGSize.zero
    private var phase = 0
    private var from = 0
    private var steps: [CGFloat] = []
    private var started = 0.0
    private var duration = 0.0
    private var shown: (step: CGFloat, picture: Picture)?

    func picture(_ wallpaper: Wallpaper, in frame: CGSize, at time: Double) -> (picture: Picture, moving: Bool)? {
        let size = LoomWallpaperGradient.imageSize(frame), colors = wallpaper.colors
        guard size.width > 0, size.height > 0 else { return nil }
        if colors != self.colors || size != self.size {
            (self.colors, self.size, phase, steps, shown) = (colors, size, wallpaper.phase, [], nil)
        } else if wallpaper.phase != phase {
            steps = wallpaper.duration > 0.001 && wallpaper.duration.isFinite ? LoomWallpaperGradient.morphSteps(duration: min(wallpaper.duration, 60)) : []
            (from, phase, started, duration, shown) = (phase, wallpaper.phase, time, min(wallpaper.duration, 60), nil)
        }
        let place = steps.isEmpty ? 1 : max(0, time - started) / duration
        if place >= 1, !steps.isEmpty { steps = [] }
        let step = steps.isEmpty ? 1 : at(place)
        if let shown, shown.step == step { return (shown.picture, !steps.isEmpty) }
        let end = LoomWallpaperGradient.positions(phase)
        let positions = steps.isEmpty ? end : LoomWallpaperGradient.morphedPositions(from: LoomWallpaperGradient.positions(from), to: end, step: step)
        let picture = Self.picture(size, colors, positions)
        shown = (step, picture)
        return (picture, !steps.isEmpty)
    }

    private func at(_ place: Double) -> CGFloat {
        let index = place * Double(steps.count - 1), low = Int(index), part = CGFloat(index - Double(low))
        return steps[low] + (steps[min(low + 1, steps.count - 1)] - steps[low]) * part
    }

    static func picture(_ size: CGSize, _ colors: [[Float]], _ positions: [CGPoint]) -> Picture {
        let w = Int(size.width), h = Int(size.height)
        let inner = LoomWallpaperGradient.pixels(width: w, height: h, rowBytes: w * 4, colors: colors, positions: positions)
        var bgra: [UInt8] = []
        bgra.reserveCapacity((w + 2) * (h + 2) * 4)
        for y in -1...h {
            let row = min(h - 1, max(0, y)) * w * 4
            bgra += inner[row..<row + 4]
            bgra += inner[row..<row + w * 4]
            bgra += inner[row + (w - 1) * 4..<row + w * 4]
        }
        return Picture(bgra: bgra, width: w + 2, height: h + 2)
    }
}

extension Painter {
    func paint(_ wallpaper: Wallpaper, _ e: Element, _ c: Canvas, _ bounds: CGRect, _ radii: Radii) {
        let frame = CGRect(origin: bounds.origin, size: LoomWallpaperLayout.canvas(wallpaper.canvas, screen: screen) ?? bounds.size)
        let inks = wallpaper.inks
        guard frame.width > 0, frame.height > 0 else { return }
        switch inks.count {
        case 0: return
        case 1: c.fill(bounds.intersection(frame), radii, inks[0])
        case 2:
            let (from, to) = LoomWallpaperLayout.points(size: frame.size, rotation: CGFloat(wallpaper.rotation))
            func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * frame.width, y: p.y * frame.height) }
            c.fill(bounds, radii, nil, gradient: Self.linear(point(from), point(to), [(0, inks[1]), (1, inks[0])], bounds.size))
        default:
            let motion = wallpapers[ObjectIdentifier(e)] ?? WallpaperMotion()
            wallpapers[ObjectIdentifier(e)] = motion
            motion.turn = turn
            guard let (picture, moving) = motion.picture(wallpaper, in: frame.size, at: time) else { return }
            c.pixels(picture.bgra, width: picture.width, bounds, picture: picture.frame(over: frame), radii)
            if moving { again(1.0 / 60) }
        }
    }
}
