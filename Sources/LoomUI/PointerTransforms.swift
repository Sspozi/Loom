import Foundation
import LoomCore
import LoomGeometry

typealias LoomPointerBinding = LoomPointerTransformBinding<LoomLayer>
typealias LoomPointerTransforms = LoomPointerTransformDriver<LoomViewPointerHost>

final class LoomViewPointerHost: LoomPointerTransformHost {
    private weak var view: LoomView?

    init(view: LoomView) {
        self.view = view
    }

    var isAttached: Bool { view != nil }
    var input: LoomInputHost { LoomView.input }
    var framePeriod: Double { view?.frameClock?.framePeriod ?? 0 }

    func startFrames(_ tick: @escaping (Double) -> Void) -> () -> Void {
        guard let view else { return {} }
        return view.trust == .untrusted ? view.loomFrames(maxFps: LoomPointerHostPlan.untrustedMaxFPS, tick) : view.loomScrollFrames(tick)
    }

    func commit(disablingActions: Bool, _ changes: () -> Void) {
        LoomFrameCommit.frame(bracket: true) {
            if disablingActions { LoomLayerTransaction.disableActions() }
            changes()
        }
    }

    func contentPoint(_ point: CGPoint, in element: Element) -> CGPoint? {
        view?.drawnContentPoint(point, in: element)
    }

    func metrics(of layer: LoomLayer) -> (size: CGSize, scale: CGFloat) {
        (size: layer.bounds.size, scale: layer.contentsScale)
    }

    func posesChanged() {
        view?.pointerPosesChanged()
    }

    func apply(_ binding: LoomPointerBinding, throttled: Bool) {
        guard let layer = binding.layer, let element = layer.owner else { return }
        view?.renderer.applyTransform(element, layer, element.style)
        if let opacity = LoomPointerTransformsPlan.targetOpacity(
            hidesWithoutShift: binding.spec.hidesWithoutShift,
            shiftVisible: binding.shiftVisible,
            styleOpacity: Float(element.style.opacity),
            currentOpacity: layer.opacity
        ) {
            layer.opacity = opacity
        }
        if let index = binding.shaderArgument, let shader = layer.shader, binding.shaderDue(throttled: throttled) {
            shader.setPointerArgument(index, binding.argument)
        }
        if let color = binding.color, LoomPointerTransformsPlan.shouldReplaceBackgroundColor(hasColor: true, hasShader: layer.shader != nil, colorsEqual: layer.backgroundColor == color) {
            layer.backgroundColor = color
            binding.lastAppliedBackgroundColor = color
        }
    }
}

extension LoomPointerTransformDriver where Host == LoomViewPointerHost {
    convenience init(view: LoomView) {
        self.init(host: LoomViewPointerHost(view: view), frozen: view.freezesPointerTransforms)
    }

    func state(of layer: LoomLayer) -> LoomPointerState? {
        guard let binding = binding(of: layer) else { return nil }
        let state = binding.state, pose = state.pose
        return LoomPointerState.weighted(x: pose.x, y: pose.y, hover: pose.z, roll: state.roll,
                                         pitch: state.pitchAngle(spec: binding.spec), yaw: state.yawAngle(spec: binding.spec))
    }
}

extension Renderer {
    func bindPointer(_ layer: LoomLayer, _ element: Element) {
        guard let view = hostView as? LoomView else { return }
        let previous = layer.surface?.pointer
        let plan = LoomPointerBindingPlan.make(for: element, layer: layer, previous: previous, paletteGeneration: themeGeneration) { theme.colorOrNil($0) }
        switch plan {
        case let .remove(restoreBackground):
            unbindPointer(layer)
            if restoreBackground { restorePointerBackground(layer, element, binding: previous) }
            applyTransform(element, layer, element.style)
        case let .update(binding, controls, restoreBackground):
            if restoreBackground { restorePointerBackground(layer, element, binding: binding) }
            pointerTransforms?.update(binding, controls)
        case let .replace(binding, controls, restoreBackground):
            let driver = pointerTransforms ?? LoomPointerTransforms(view: view)
            pointerTransforms = driver
            if restoreBackground { restorePointerBackground(layer, element, binding: previous) }
            layer.surfaceIfNeeded().pointer = binding
            driver.bind(binding, controls, to: layer)
        }
    }

    private func restorePointerBackground(_ layer: LoomLayer, _ element: Element, binding: LoomPointerBinding?) {
        let shader = layer.shader
        guard let restore = LoomPointerBindingPlan<LoomLayer>.backgroundRestore(
            for: element, hasShader: shader != nil, shaderBackground: shader?.background, binding: binding
        ) else { return }
        layer.backgroundColor = restore.defaultToken.map { theme.color(restore.reference, default: $0) } ?? theme.colorOrNil(restore.reference)
    }

    func unbindPointer(_ layer: LoomLayer) {
        guard let driver = pointerTransforms else { return }
        driver.remove(layer)
        layer.surface?.pointer = nil
        if LoomPointerHostPlan.shouldUnbindDriver(isEmpty: driver.isEmpty) { pointerTransforms = nil }
    }
}
