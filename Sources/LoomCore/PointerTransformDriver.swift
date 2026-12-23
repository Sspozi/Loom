import Foundation
import LoomGeometry

public final class LoomPointerTransformBinding<Layer: AnyObject> {
    public private(set) weak var layer: Layer?
    public private(set) weak var reference: Element?
    public let specification: Value
    public let spec: LoomPointerTransformSpec
    public fileprivate(set) var state = LoomPointerTransformState()
    public private(set) var transform: LoomTransform3D?
    public private(set) var shiftVisible = false
    private var colors: [LoomColor]
    package private(set) var paletteGeneration: Int?
    package var lastAppliedBackgroundColor: LoomColor?
    fileprivate var rollPending = false

    public init(layer: Layer, reference: Element, specification: Value, colors: [LoomColor] = []) {
        self.layer = layer
        self.reference = reference
        self.specification = specification
        self.spec = LoomPointerTransformSpec(value: specification)
        self.colors = colors
    }

    public var hasColors: Bool { !colors.isEmpty }
    public var shaderArgument: Int? { spec.shaderArgument }
    public var argument: SIMD4<Float> { state.argument(spec: spec) }
    public var color: LoomColor? { state.colorIndex(spec: spec, count: colors.count).map { colors[$0] } }

    package func replacePalette(_ colors: [LoomColor], generation: Int) {
        self.colors = colors
        paletteGeneration = generation
    }

    public func shaderDue(throttled: Bool) -> Bool {
        state.shaderDue(spec: spec, throttled: throttled)
    }

    fileprivate var referenceId: String? { reference?.style.id }

    fileprivate func compose(size: CGSize, backingScale: CGFloat) {
        let result = state.compose(spec: spec, size: size, backingScale: backingScale)
        shiftVisible = result.shiftVisible
        transform = result.transform
    }
}

public protocol LoomPointerTransformHost: AnyObject {
    associatedtype Layer: AnyObject

    var isAttached: Bool { get }
    var input: LoomInputHost { get }
    var framePeriod: Double { get }

    func startFrames(_ tick: @escaping (Double) -> Void) -> () -> Void
    func commit(disablingActions: Bool, _ changes: () -> Void)
    func contentPoint(_ point: CGPoint, in element: Element) -> CGPoint?
    func metrics(of layer: Layer) -> (size: CGSize, scale: CGFloat)
    func apply(_ binding: LoomPointerTransformBinding<Layer>, throttled: Bool)
    func posesChanged()
}

public final class LoomPointerTransformDriver<Host: LoomPointerTransformHost> {
    public typealias Binding = LoomPointerTransformBinding<Host.Layer>

    private let host: Host
    private var bindings: [ObjectIdentifier: Binding] = [:]
    private var stopFrames: (() -> Void)?
    private var accessibilityMonitor: LoomEventMonitor?
    private var point: CGPoint?
    private var rolls: [String: Double] = [:]
    private var frozen: Bool

    public init(host: Host, frozen: Bool) {
        self.host = host
        self.frozen = frozen
        accessibilityMonitor = host.input.onAccessibilityChange { [weak self] in
            guard let self, self.host.input.reducesMotion else { return }
            self.reset()
        }
    }

    deinit {
        accessibilityMonitor?.cancel()
        stopFrames?()
    }

    public var isEmpty: Bool { bindings.isEmpty }

    public func binding(of layer: Host.Layer) -> Binding? {
        bindings[ObjectIdentifier(layer)]
    }

    public func bind(_ binding: Binding, _ controls: LoomPointerTransformControls, to layer: Host.Layer) {
        _ = binding.state.apply(controls)
        let reference = binding.referenceId
        let previous = self.binding(of: layer)
        if let peer = previous.flatMap({ $0.referenceId == reference ? $0 : nil }) ?? bindings.values.first(where: { reference != nil && $0.referenceId == reference }) {
            binding.state.adopt(peer.state)
        }
        bindings[ObjectIdentifier(layer)] = binding
        if let reference, let roll = rolls[reference] { binding.state.setRoll(roll) }
        aim(binding)
        compose(binding)
        startIfNeeded()
        host.apply(binding, throttled: false)
    }

    public func update(_ binding: Binding, _ controls: LoomPointerTransformControls) {
        let changed = binding.state.apply(controls)
        if changed.aims {
            aim(binding)
            startIfNeeded()
        }
        if changed.rolls {
            if stopFrames != nil {
                binding.rollPending = true
            } else {
                compose(binding)
                host.apply(binding, throttled: false)
                host.posesChanged()
            }
        }
        if binding.spec.dependsOnSize {
            compose(binding)
            host.apply(binding, throttled: false)
        } else if binding.hasColors {
            host.apply(binding, throttled: false)
        }
    }

    public func remove(_ layer: Host.Layer) {
        bindings.removeValue(forKey: ObjectIdentifier(layer))
        if bindings.isEmpty { stop() }
    }

    public func setRoll(_ roll: Double, reference: String) {
        rolls[reference] = roll == 0 ? nil : roll
        var changed: [Binding] = []
        for binding in bindings.values where binding.referenceId == reference {
            if binding.state.setRoll(roll) { changed.append(binding) }
        }
        guard !changed.isEmpty else { return }
        if stopFrames != nil {
            for binding in changed { binding.rollPending = true }
            return
        }
        settle(changed)
    }

    public func move(to point: CGPoint?) {
        self.point = point
        guard !frozen else { return }
        for binding in bindings.values { aim(binding) }
        startIfNeeded()
    }

    public func setFrozen(_ value: Bool) {
        guard frozen != value else { return }
        frozen = value
        if value {
            stop()
        } else {
            move(to: point)
        }
    }

    public func reset() {
        point = nil
        stop()
        host.commit(disablingActions: false) {
            for binding in bindings.values {
                binding.state.reset()
                compose(binding)
                host.apply(binding, throttled: false)
            }
        }
    }

    private func aim(_ binding: Binding) {
        binding.state.target = .zero
        guard !binding.state.suspended, let point, let reference = binding.reference,
              !reference.style.hidden, !reference.style.disabled else { return }
        var local = point
        if let parent = reference.parent {
            guard let converted = host.contentPoint(point, in: parent) else { return }
            local = converted
        }
        binding.state.aimNormalized(localPoint: local, frame: reference.frame)
    }

    private func compose(_ binding: Binding) {
        let metrics = binding.layer.map { host.metrics(of: $0) } ?? (size: .zero, scale: 2)
        binding.compose(size: metrics.size, backingScale: metrics.scale)
    }

    private func settle(_ changed: [Binding]) {
        host.commit(disablingActions: true) {
            for binding in changed {
                binding.rollPending = false
                compose(binding)
                host.apply(binding, throttled: false)
            }
        }
        host.posesChanged()
    }

    private func startIfNeeded() {
        guard !frozen, stopFrames == nil, host.isAttached, bindings.values.contains(where: { $0.state.moving }), !host.input.reducesMotion else { return }
        stopFrames = host.startFrames { [weak self] dt in self?.step(dt) }
    }

    private func stop() {
        let old = stopFrames
        stopFrames = nil
        old?()
        let pending = bindings.values.filter { $0.rollPending }
        guard !pending.isEmpty else { return }
        settle(pending)
    }

    private func step(_ dt: Double) {
        guard host.isAttached else { return stop() }
        let period = host.framePeriod
        let seconds = min(0.1, dt > 0 ? dt : period > 0 ? period : 1 / 60)
        var moving = false
        host.commit(disablingActions: true) {
            for binding in bindings.values where binding.state.moving || binding.rollPending {
                binding.rollPending = false
                if binding.state.moving { binding.state.step(spec: binding.spec, dt: seconds) }
                compose(binding)
                host.apply(binding, throttled: true)
                if binding.state.moving { moving = true }
            }
        }
        if !moving { stop() }
        host.posesChanged()
    }
}

extension LoomPointerTransformSpec {
    public static func reference(in specification: Value, from element: Element) -> Element? {
        guard case let .record(record) = specification else { return nil }
        guard let id = record["reference"]?.asString else { return element }
        var candidate: Element? = element
        while let current = candidate, current.style.id != id { candidate = current.parent }
        return candidate
    }
}
