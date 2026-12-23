import AppKit
import LoomCore
import LoomGeometry

public extension LoomHostWindow {
    var displayColorSpace: CGColorSpace? {
        guard let window = self as? NSWindow else { return nil }
        return window.colorSpace?.cgColorSpace ?? (window.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace
    }
}

package extension NSWindow {
    var loomRasterScale: CGFloat { LoomWindowScale.shared.metrics(for: self).density }
}

package protocol LoomScaledDocument: NSView {
    var scaleController: LoomWindowScale? { get set }
    var isRescaling: Bool { get set }
    var isCommitted: Bool { get }
    var renderPasses: Int { get }
    func prepareScale(_ metrics: LoomInterfaceScale) -> Bool
    func renderAtNewScale()
    func notifyThemeListeners()
}

public final class LoomWindowScale: NSObject {
    public static let shared = LoomWindowScale()
    public static let didChange = Notification.Name("LoomWindowScaleDidChange")
    public static let didLayout = Notification.Name("LoomWindowScaleDidLayout")
    private final class State {
        let documents = NSHashTable<NSView>.weakObjects()
        var metrics: LoomInterfaceScale
        var minimum: CGSize?
        var appliedMinimum: CGSize?
        var applying = false
        var viewport: CGSize = .zero

        init(_ window: NSWindow) {
            metrics = LoomInterfaceScale(percent: 100, backing: window.backingScaleFactor)
        }
    }

    private let states = NSMapTable<NSWindow, State>.weakToStrongObjects()
    private var display: ((NSWindow) -> CGRect?)?
    public private(set) var percent = LoomWindowScalePlan.defaultPercent

    package override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(activated), name: NSWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSWindow.didResizeNotification, object: nil)
        for event in [NSWindow.didChangeScreenNotification, NSWindow.didChangeBackingPropertiesNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(refreshWindow), name: event, object: nil)
        }
    }

    public func install(on window: NSWindow, percent: Int, display: @escaping (NSWindow) -> CGRect?) {
        self.display = display
        self.percent = percent
        register(window)
    }

    public func setPercent(_ value: Int) {
        guard value != percent else { return }
        percent = value
        refresh()
    }

    public func refresh() {
        apply(states.keyEnumerator().allObjects.compactMap { $0 as? NSWindow })
    }

    public func metrics(for window: NSWindow) -> LoomInterfaceScale {
        states.object(forKey: window)?.metrics ?? LoomInterfaceScale(percent: 100, backing: window.backingScaleFactor)
    }

    public func setMinimum(_ size: CGSize, for window: NSWindow) {
        guard let state = states.object(forKey: window) else { window.minSize = size; return }
        state.minimum = size
        updateMinimum(window, state: state, available: display?(window)?.size ?? .zero)
    }

    private func updateMinimum(_ window: NSWindow, state: State, available: CGSize) {
        guard let minimum = state.minimum else { return }
        let size = LoomWindowScalePlan.clampedMinimum(minimum: minimum, frame: window.frame.size, maximum: window.maxSize, available: available)
        guard state.appliedMinimum != size else { return }
        state.appliedMinimum = size
        window.minSize = size
    }

    @objc private func activated(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, states.object(forKey: window) == nil, display?(window) != nil else { return }
        register(window)
    }

    @objc private func resized(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let state = states.object(forKey: window),
              !state.applying, state.metrics.factor != 1 else { return }
        resizeContent(window, state: state, from: state.viewport)
    }

    private func resizeContent(_ window: NSWindow, state: State, from old: CGSize) {
        guard let root = window.contentView else { return }
        let size = state.metrics.viewport(root.frame.size)
        state.viewport = size
        if root.bounds.size != size { root.setBoundsSize(size) }
        if LoomWindowScalePlan.shouldResizeSubviews(autoresizesSubviews: root.autoresizesSubviews, previous: old, next: size) {
            root.resizeSubviews(withOldSize: LoomWindowScalePlan.resizeOldSize(frame: root.frame.size, previous: old, next: size))
        }
        root.needsLayout = true
    }

    @objc private func refreshWindow(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, states.object(forKey: window) != nil else { return }
        apply([window])
    }

    private func register(_ window: NSWindow) {
        if states.object(forKey: window) == nil { states.setObject(State(window), forKey: window) }
        apply([window])
    }

    package func attach(_ view: LoomScaledDocument, to window: NSWindow) {
        guard display != nil else { return }
        if states.object(forKey: window) == nil {
            guard display?(window) != nil else { return }
            register(window)
        }
        guard let state = states.object(forKey: window) else { return }
        view.scaleController = self
        state.documents.add(view)
        if view.prepareScale(state.metrics), view.isCommitted { view.renderAtNewScale() }
    }

    private func apply(_ windows: [NSWindow]) {
        LoomLayerTransaction.joinRunLoopCommit()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setAnimationDuration(0)
        for window in windows { apply(window) }
        CATransaction.commit()
    }

    private func apply(_ window: NSWindow) {
        guard let state = states.object(forKey: window), !state.applying, let root = window.contentView else { return }
        let available = display?(window) ?? .zero
        let next = LoomInterfaceScale(percent: percent, backing: window.backingScaleFactor, display: available.size)
        let previous = state.metrics
        state.applying = true
        defer { state.applying = false }
        state.metrics = next
        updateMinimum(window, state: state, available: available.size)
        guard previous != next else { return }
        let documents = state.documents.allObjects.compactMap { $0.window === window ? $0 as? LoomScaledDocument : nil }
        for view in documents { view.isRescaling = true }
        defer { for view in documents { view.isRescaling = false } }
        NotificationCenter.default.post(name: Self.didChange, object: window)
        let pending = documents.compactMap { view -> (LoomScaledDocument, Int)? in
            view.prepareScale(next) ? (view, view.renderPasses) : nil
        }
        if previous.factor != next.factor {
            resizeContent(window, state: state, from: root.bounds.size)
            root.layoutSubtreeIfNeeded()
            NotificationCenter.default.post(name: Self.didLayout, object: window)
            if next.factor != 1, state.viewport != next.viewport(root.frame.size) {
                resizeContent(window, state: state, from: state.viewport)
                root.layoutSubtreeIfNeeded()
            }
        }
        for (view, passes) in pending where view.window === window {
            if view.isCommitted && passes == view.renderPasses { view.renderAtNewScale() }
            view.notifyThemeListeners()
        }
    }
}

package enum LoomLayerWindow {
    package static func of(_ layer: CALayer?) -> NSWindow? {
        var current = layer
        while let layer = current {
            if let view = layer.delegate as? NSView { return view.window }
            current = layer.superlayer
        }
        return nil
    }

    package static func displaySpace(of layer: CALayer?) -> CGColorSpace? {
        let window = of(layer)
        return window?.colorSpace?.cgColorSpace ?? (window?.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace
    }

    package static func isShown(_ layer: CALayer?) -> Bool {
        guard let window = of(layer) else { return false }
        return window.isVisible && window.occlusionState.contains(.visible)
    }
}
