import Foundation
import LoomCore

struct Wallpaper {
    let inks: [Ink]
    let phase: Int
    let duration: Double
    let rotation: Double
    let canvas: Value?
    let pattern: WallpaperPattern?

    init?(_ value: Value, _ palette: Palette) {
        guard case let .record(g) = value, g["type"]?.text == "wallpaper" else { return nil }
        let name = g["pattern"]?.text ?? ""
        switch g["colors"] {
        case let .list(items)?:
            guard !items.isEmpty || !name.isEmpty else { return nil }
            inks = items.map { palette.ink(ColorRef($0), "clear").opaque(1) }
        case nil, .null?: inks = [palette.ink(.token("card"), "background").opaque(1)]
        default: return nil
        }
        pattern = g["colors"]?.asList == nil || name.isEmpty ? nil : WallpaperPattern(name, g, colors: inks.count, dark: palette.isDark)
        phase = g["phase"]?.asInt ?? 0
        duration = g["duration"]?.asDouble ?? 0.5
        rotation = g["rotation"]?.asDouble ?? 0
        canvas = g["canvas"]
    }

    var colors: [[Float]] { inks.map { [Float($0.r), Float($0.g), Float($0.b)] } }
}

struct WallpaperPattern {
    static let blend = Blend("softLightBlendMode")

    let name: String
    let size: CGSize?
    let blends: Bool
    let opacity: Double
    let tiled: Bool
    let fromBottom: Bool

    init(_ name: String, _ fields: LoomRecord, colors: Int, dark: Bool) {
        self.name = name
        if let sides = fields["patternSize"]?.asList, sides.count == 2 {
            size = CGSize(width: sides[0].asDouble ?? 0, height: sides[1].asDouble ?? 0)
        } else {
            size = nil
        }
        let inverted = fields["invert"].flatMap { $0 == .null ? nil : $0.isTruthy } ?? dark
        blends = colors > 1 && !inverted
        opacity = blends ? min(1, abs(fields["intensity"]?.asDouble ?? 50) / 100) : 1
        tiled = colors > 1
        fromBottom = colors > 0
    }

    func tiles(_ picture: CGSize, in frame: CGRect) -> [CGRect] {
        LoomWallpaperLayout.tileRects(bounds: frame.size, image: size ?? picture, tiled: tiled).map { tile in
            let y = fromBottom ? frame.height - tile.maxY : tile.minY
            return CGRect(x: frame.minX + tile.minX, y: frame.minY + y, width: tile.width, height: tile.height)
        }
    }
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
    private var from: [CGPoint] = []
    private var steps: [CGFloat] = []
    private var started = 0.0
    private var duration = 0.0
    private var shown: (step: CGFloat, picture: Picture)?

    func picture(_ wallpaper: Wallpaper, in frame: CGSize, at time: Double, reducesMotion: Bool = false) -> (picture: Picture, moving: Bool)? {
        let size = LoomWallpaperGradient.imageSize(frame), colors = wallpaper.colors
        guard size.width > 0, size.height > 0 else { return nil }
        if reducesMotion { steps = [] }
        if colors != self.colors || size != self.size && steps.isEmpty {
            (self.colors, phase, steps, shown) = (colors, wallpaper.phase, [], nil)
        } else if wallpaper.phase != phase {
            from = positions(at: step(at: time))
            duration = min(wallpaper.duration, 60)
            steps = !reducesMotion && wallpaper.duration > 0.001 && wallpaper.duration.isFinite ? LoomWallpaperGradient.morphSteps(duration: duration) : []
            (phase, started, shown) = (wallpaper.phase, time, nil)
        }
        if size != self.size {
            self.size = size
            shown = nil
        }
        let step = step(at: time)
        if let shown, shown.step == step { return (shown.picture, !steps.isEmpty) }
        let picture = Self.picture(size, colors, positions(at: step))
        shown = (step, picture)
        return (picture, !steps.isEmpty)
    }

    private func positions(at step: CGFloat) -> [CGPoint] {
        let end = LoomWallpaperGradient.positions(phase)
        return steps.isEmpty ? end : LoomWallpaperGradient.morphedPositions(from: from, to: end, step: step)
    }

    private func step(at time: Double) -> CGFloat {
        guard !steps.isEmpty else { return 1 }
        let place = max(0, time - started) / duration
        if place >= 1 {
            steps = []
            return 1
        }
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
        defer { if let pattern = wallpaper.pattern { paint(pattern, c, bounds, frame, radii) } }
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
            guard let (picture, moving) = motion.picture(wallpaper, in: frame.size, at: time, reducesMotion: reducesMotion) else { return }
            c.pixels(picture.bgra, width: picture.width, bounds, picture: picture.frame(over: frame), radii)
            if moving { again(1.0 / 60) }
        }
    }

    private func paint(_ pattern: WallpaperPattern, _ c: Canvas, _ bounds: CGRect, _ frame: CGRect, _ radii: Radii) {
        guard let art = images.art(pattern.name), !images.loading(pattern.name), let size = images.size(pattern.name) else { return }
        let tiles = pattern.tiles(size, in: frame)
        guard let first = tiles.first else { return }
        guard pattern.blends else {
            c.clipping(bounds, radii) { clipped in
                for tile in tiles { draw(pattern.name, clipped, tile, Radii(), mode: "stretch", current: Ink(0, 0, 0), tint: nil) }
            }
            return
        }
        guard case let .bitmap(id, _) = art, let blend = WallpaperPattern.blend else {
            Log.note("no blending for the vector pattern \(pattern.name)")
            return
        }
        c.pattern(id, blend, bounds, tile: first, columns: tiles.count, radii, opacity: pattern.opacity)
    }
}
