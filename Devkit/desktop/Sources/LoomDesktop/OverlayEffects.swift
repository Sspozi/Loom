import CLoomHost
import Foundation
import LoomCore
import LoomGeometry

final class OverlayEffects {
    enum Picture {
        case missing
        case loading
        case drawn(length: Double?)
    }

    private struct Request {
        let name: String
        let from: Value?
        let target: String
        let options: LoomOverlayOptions
        let then: () -> Void
    }

    private struct Running {
        let name: String
        let plan: OverlayEffectPlan
        let then: () -> Void
        var start: Double?
    }

    private var requests: [Request] = []
    private var running: [Running] = []
    private var finished: [() -> Void] = []

    var count: Int { running.count }

    func install(in libraries: LoomLibraries, for document: Document) -> LoomLibraries {
        (requests, running, finished) = ([], [], [])
        let names = ["effects.play", "effects.fly"].filter(document.functions.contains)
        guard !names.isEmpty else { return libraries }
        let result = LoomLibraries().merged(with: libraries)
        for name in names {
            let flies = name == "effects.fly"
            result.implementAction(name) { [weak self] args, call in
                guard let self, args.count >= (flies ? 3 : 2), let target = args[flies ? 2 : 1].asString else { return }
                let options = LoomOverlayOptions(args.count > (flies ? 3 : 2) ? args[flies ? 3 : 2] : .null), send = call.send
                requests.append(Request(name: args[0].asString ?? "", from: flies ? args[1] : nil, target: target, options: options,
                                        then: options.then.map { name in { send(name, []) } } ?? {}))
                loom_host_redraw()
            }
        }
        return result
    }

    func start(limit: Int, rightToLeft: Bool, still: Bool, rect: (String) -> CGRect?) {
        guard !requests.isEmpty else { return }
        for request in requests {
            guard let plan = Self.plan(request, rightToLeft: rightToLeft, still: still, rect: rect), running.count < limit else {
                finished.append(request.then)
                continue
            }
            running.append(Running(name: request.name, plan: plan, then: request.then))
        }
        requests = []
    }

    private static func plan(_ request: Request, rightToLeft: Bool, still: Bool, rect: (String) -> CGRect?) -> OverlayEffectPlan? {
        guard let from = request.from else {
            return rect(request.target).flatMap { .play(at: $0, request.options, rightToLeft: rightToLeft) }
        }
        guard !still, let start = from.asString.map(rect) ?? LoomOverlayOptions.rect(from), let target = rect(request.target) else { return nil }
        return .fly(from: start, to: target, request.options)
    }

    func draw(at time: Double, _ picture: (_ name: String, _ frame: CGRect, _ elapsed: Double) -> Picture) -> Double? {
        var wake: Double?
        var kept: [Running] = []
        for var effect in running {
            let elapsed = max(0, time - (effect.start ?? time)), duration = effect.plan.duration, flies = effect.plan.flight != nil
            let shown = effect.start == nil || elapsed < duration ? picture(effect.name, effect.plan.frame(at: elapsed), elapsed) : .missing
            switch shown {
            case .loading: kept.append(effect)
            case let .drawn(length) where flies || length.map({ elapsed < $0 }) ?? true:
                let left = flies || length != nil ? 1.0 / 60 : duration - elapsed
                wake = min(wake ?? left, left)
                effect.start = effect.start ?? time
                kept.append(effect)
            default: finished.append(effect.then)
            }
        }
        running = kept
        return wake
    }

    func takeFinished() -> [() -> Void] {
        guard !finished.isEmpty else { return [] }
        defer { finished = [] }
        return finished
    }
}

extension Painter {
    func overlay(_ name: String, _ c: Canvas, _ rect: CGRect, _ elapsed: Double) -> OverlayEffects.Picture {
        if art?(name, c, rect) == true { return .drawn(length: nil) }
        guard !name.isEmpty, let art = images.art(name) else { return .missing }
        guard case let .bitmap(id, _) = art else {
            draw(name, c, rect, Radii(), mode: "fit", current: palette.ink(nil, "text"), tint: nil)
            return .drawn(length: nil)
        }
        switch loom_image_state(id) {
        case 0: return .loading
        case 1:
            let size = CGSize(width: Double(loom_image_width(id)), height: Double(loom_image_height(id)))
            _ = c.image(id, rect, picture: LoomImagePlacement.fit.rect(of: size, in: rect), Radii(), time: elapsed, tint: nil)
            return .drawn(length: loom_image_frame_count(id) > 1 ? loom_image_duration(id) : nil)
        default: return .missing
        }
    }
}

extension Screen {
    func elementFrame(_ id: String) -> CGRect? {
        var found: Element? = runtime.root.style.id == id ? runtime.root : nil
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        guard let found, !sequence(first: found, next: \.parent).contains(where: \.style.hidden) else { return nil }
        return window(found).bounds(CGRect(origin: .zero, size: found.frame.size))
    }
}
