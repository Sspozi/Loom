import Foundation
import LoomCore
@_exported import enum LoomCore.LoomParabola

extension LoomView {
    static let installEffectsLibrary: Void = {
        LoomStandardLibrary.pluginActions["effects.play"] = { args, call in
            guard let view = call.origin as? LoomView, args.count >= 2, let name = args[0].asString, let at = args[1].asString else { return }
            view.playOverlayEffect(name, at: at, options: args.count > 2 ? args[2] : .null, call: call)
        }
        LoomStandardLibrary.pluginActions["effects.fly"] = { args, call in
            guard let view = call.origin as? LoomView, args.count >= 3, let to = args[2].asString else { return }
            view.flyOverlayEffect(args[0].asString ?? "", from: args[1], to: to, options: args.count > 3 ? args[3] : .null, call: call)
        }
    }()

    private var overlayLayer: LoomOverlayEffects? {
        if let overlayState { return overlayState }
        guard let host = layer else { return nil }
        let made = LoomOverlayEffects(over: host)
        overlayState = made
        return made
    }

    var overlayEffectCount: Int { overlayState?.count ?? 0 }

    private static func handler(_ options: LoomOverlayOptions, call: LoomCall) -> () -> Void {
        guard let then = options.then else { return {} }
        let send = call.send
        return { send(then, []) }
    }

    private func overlayRect(_ value: Value) -> CGRect? {
        guard let id = value.asString else { return LoomOverlayOptions.rect(value) }
        guard let e = element(id: id), !e.style.hidden else { return nil }
        return rect(of: e)
    }

    private func finishOverlay(after duration: Double, _ work: @escaping () -> Void) {
        #if DEBUG || LOOM_TEST_CLOCK
        if frameClock?.manual == true {
            var elapsed = 0.0
            var cancel: (() -> Void)?
            var done = false
            cancel = loomFrames(maxFps: 0) { dt in
                guard !done else { return }
                elapsed += dt
                if elapsed >= duration - 1e-6 {
                    done = true
                    cancel?()
                    work()
                }
            }
            return
        }
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func runOverlayEffect(_ name: String, _ plan: OverlayEffectPlan, then: @escaping () -> Void) -> Bool {
        guard let host = layer, let overlay = overlayLayer, overlay.count < OverlayEffectPlan.limit(for: trust), let effect = overlayEffects?(name, plan.frame.size) else { return false }
        let key = overlay.add(effect, plan, in: host.bounds, finish: then)
        effect.play { [weak overlay] in
            if plan.flight == nil { DispatchQueue.main.async { overlay?.remove(key) } }
        }
        finishOverlay(after: plan.duration) { [weak overlay] in overlay?.remove(key) }
        return true
    }

    func playOverlayEffect(_ name: String, at id: String, options: Value, call: LoomCall) {
        let options = LoomOverlayOptions(options)
        let then = LoomView.handler(options, call: call)
        updateNow()
        guard let target = overlayRect(.string(id)), let plan = OverlayEffectPlan.play(at: target, options, rightToLeft: userInterfaceLayoutDirection == .rightToLeft),
              runOverlayEffect(name, plan, then: then) else { then(); return }
    }

    func flyOverlayEffect(_ name: String, from: Value, to id: String, options: Value, call: LoomCall) {
        let options = LoomOverlayOptions(options)
        let then = LoomView.handler(options, call: call)
        updateNow()
        guard !(LoomStandardLibrary.reduceMotionOverride ?? LoomView.input.reducesMotion), let start = overlayRect(from), let target = overlayRect(.string(id)),
              let plan = OverlayEffectPlan.fly(from: start, to: target, options), runOverlayEffect(name, plan, then: then) else { then(); return }
    }
}
