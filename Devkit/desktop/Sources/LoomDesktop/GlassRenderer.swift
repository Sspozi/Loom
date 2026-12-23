import CLoomHost
import Foundation
import LoomCore

struct GlassMember {
    var element: Element
    var rect: CGRect
    var look: GlassLook
    var path: GlassPath?
    var press: MetalGlassPress.State?
}

struct GlassKey: Equatable {
    var numbers: [Double]
    var text: [String]
    var paths: [GlassPath?] = []
}

struct GlassCacheID: Hashable {
    var element: ObjectIdentifier
    var part: Int
}

final class GlassRenderer {
    static let gamma = 2.2
    static let groupLimit = 4096.0

    var send: ([UInt8]) -> Bool = { loom_glass_paint($0, $0.count) }
    var keyWindow: () -> Bool = { GlassHost.capturing || loom_host_active() }
    private(set) var builds = 0
    private(set) var paints = 0
    private var cache: [GlassCacheID: (key: GlassKey, bytes: [UInt8]?, frame: Int)] = [:]
    private var frame = 0
    private var captures = false
    private var refused = false

    func capture(_ body: () -> Void) -> Bool {
        let outer = (captures, refused)
        (captures, refused) = (true, false)
        body()
        let holds = !refused
        (captures, refused) = (outer.0, outer.1 || refused)
        return holds
    }

    var enabled: Bool { GlassSetting.active == .gpui }

    func begin() { frame += 1 }

    func end() {
        if cache.contains(where: { $0.value.frame != frame }) { cache = cache.filter { $0.value.frame == frame } }
    }

    func draw(_ id: GlassCacheID, _ key: GlassKey, build: () -> [UInt8]?) -> Bool {
        guard !captures else {
            refused = true
            return false
        }
        var key = key
        key.numbers += [Double(GlassHost.size.width), Double(GlassHost.size.height), GlassHost.scale]
        let bytes: [UInt8]?
        if let kept = cache[id], kept.key == key {
            bytes = kept.bytes
        } else {
            builds += 1
            bytes = build()
        }
        cache[id] = (key, bytes, frame)
        guard let bytes else { return false }
        if bytes.isEmpty { return true }
        paints += 1
        return send(bytes)
    }

    static var canvas: [Double] { [Double(GlassHost.size.width), Double(GlassHost.size.height)] }

    static var visible: CGRect { CGRect(origin: .zero, size: GlassHost.size) }

    static func program(_ plan: MetalGlassPlan, _ build: (GlassProgramBuilder) -> Bool) -> [UInt8]? {
        let builder = GlassProgramBuilder(frame: GlassProgramFrame.window(plan.rootPixels))
        guard build(builder) else { return nil }
        if builder.steps.isEmpty { return [] }
        return builder.finish()?.encoded()
    }

    func glass(_ members: [GlassMember], id: ObjectIdentifier, spacing: Double?, opacity: Double) -> Bool {
        let members = Array(members.filter { $0.rect.width >= 1 && $0.rect.height >= 1 }.prefix(MetalGlassUniforms.maxElements))
        guard !members.isEmpty, GlassHost.size.width >= 1, GlassHost.size.height >= 1 else { return false }
        var key = GlassKey(numbers: [spacing ?? -2, opacity], text: [])
        for m in members {
            key.numbers += [Double(m.rect.minX), Double(m.rect.minY), Double(m.rect.width), Double(m.rect.height)] + m.look.numbers
            if let p = m.press { key.numbers += Self.glow(p) }
            key.paths.append(m.path)
        }
        return draw(GlassCacheID(element: id, part: spacing == nil ? 0 : 1), key) {
            Self.build(members, spacing: spacing, opacity: opacity)
        }
    }

    private static func radius(_ m: GlassMember) -> Double {
        max(0, min(m.look.radius * (m.press?.scale ?? 1), Double(min(m.rect.width, m.rect.height)) / 2))
    }

    private static func list(_ r: CGRect) -> [Double] { [Double(r.minX), Double(r.minY), Double(r.width), Double(r.height)] }

    private static func imageRect(_ r: [Double]) -> CGRect { CGRect(x: r[0], y: r[1], width: r[2], height: r[3]) }

    static func build(_ members: [GlassMember], spacing: Double?, opacity: Double) -> [UInt8]? {
        var look = members[0].look
        look.contentLensing = false
        let scale = GlassHost.scale
        let hasPath = members.contains { $0.path != nil }
        var layout = GlassSceneLayout(look: look, spacing: CGFloat(spacing ?? -1), single: members.count == 1)
        for member in members {
            if let path = member.path { layout.add(path.box) }
            else { layout.add(member.rect, radius: member.look.radius * CGFloat(member.press?.scale ?? 1)) }
        }
        guard let (plan, group) = layout.plan(size: GlassHost.size, scale: scale, gamma: gamma, pressScale: members[0].press?.scale ?? 1,
                                             members: hasPath ? members.count : 0, clipPath: look.clip && hasPath, groupLimit: groupLimit) else {
            return layout.union.insetBy(dx: -64, dy: -64).intersects(visible) ? nil : []
        }
        let origin = CGPoint(x: plan.canvas[0], y: plan.canvas[1])
        var shape = GlassProgramShape.analytic
        if hasPath && !layout.single {
            guard let group else { return nil }
            var parts: [GlassProgramMember] = []
            for (member, box) in zip(members, group.rects) {
                if let path = member.path {
                    parts.append(.path(path.outline(rect: imageRect(box), origin: origin, scale: scale)))
                } else {
                    let element = MetalGlassElement(frame: list(member.rect), cornerRadius: radius(member))
                    parts.append(.rounded(plan.roundedMember(element), rect: list(plan.localRect(box))))
                }
            }
            shape = .group(parts, rect: list(plan.localRect(group.rect)), smoothness: layout.smoothness, clamp: group.clamp)
        } else if members.count == 1, let path = members[0].path {
            let image = imageRect(MetalGlassPathSDF.imageRect(box: list(path.box), dark: look.dark))
            guard Double(image.width) * scale <= groupLimit, Double(image.height) * scale <= groupLimit else { return nil }
            shape = .path(path.outline(rect: image, origin: origin, scale: scale), dark: look.dark)
        }
        let presses = members.compactMap { m in
            m.press.map { GlassProgramPress(state: $0, frame: m.rect, radius: radius(m), dark: m.look.dark) }
        }
        return program(plan) {
            $0.glass(GlassProgramGlass(plan: plan, shape: shape, opacity: opacity < 1 ? opacity : nil, press: presses))
        }
    }
}
