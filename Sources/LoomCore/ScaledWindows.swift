import Foundation
import LoomGeometry

package protocol LoomScaledRoot: LoomHost {
    var autoresizesSubviews: Bool { get }
    var needsLayout: Bool { get set }
    func setBoundsSize(_ size: CGSize)
    func resizeSubviews(withOldSize oldSize: CGSize)
    func layoutSubtreeIfNeeded()
}

package protocol LoomScaledWindow: LoomHostWindow {
    var minSize: CGSize { get set }
    var maxSize: CGSize { get }
    var scaledRoot: LoomScaledRoot? { get }
}

package protocol LoomRescaledDocument: AnyObject {
    var frameWindow: LoomHostWindow? { get }
    var isRescaling: Bool { get set }
    var isCommitted: Bool { get }
    var renderPasses: Int { get }
    func prepareScale(_ metrics: LoomInterfaceScale) -> Bool
    func renderAtNewScale()
    func notifyThemeListeners()
}

package final class LoomScaledWindows {
    package enum Step { case changed, laidOut }

    private final class State {
        weak var window: LoomScaledWindow?
        var documents = LoomWeakSet<AnyObject>()
        var scale: LoomWindowScaleState

        init(_ window: LoomScaledWindow) {
            self.window = window
            scale = LoomWindowScaleState(backing: window.backingScaleFactor)
        }
    }

    private var states: [ObjectIdentifier: State] = [:]
    private var display: ((LoomScaledWindow) -> CGRect?)?
    private let instantly: (() -> Void) -> Void
    private let announce: (Step, LoomScaledWindow) -> Void
    package private(set) var percent = LoomWindowScalePlan.defaultPercent

    package init(instantly: @escaping (() -> Void) -> Void, announce: @escaping (Step, LoomScaledWindow) -> Void) {
        self.instantly = instantly
        self.announce = announce
    }

    private func state(of window: LoomScaledWindow) -> State? {
        states[ObjectIdentifier(window)].flatMap { $0.window === window ? $0 : nil }
    }

    package func install(on window: LoomScaledWindow, percent: Int, display: @escaping (LoomScaledWindow) -> CGRect?) {
        self.display = display
        self.percent = percent
        register(window)
    }

    package func setPercent(_ value: Int) {
        guard value != percent else { return }
        percent = value
        refresh()
    }

    package func refresh() {
        apply(states.values.compactMap(\.window))
    }

    package func metrics(for window: LoomScaledWindow) -> LoomInterfaceScale {
        (state(of: window)?.scale ?? LoomWindowScaleState(backing: window.backingScaleFactor)).metrics
    }

    package func setMinimum(_ size: CGSize, for window: LoomScaledWindow) {
        guard let state = state(of: window) else { window.minSize = size; return }
        state.scale.setMinimum(size)
        updateMinimum(window, state: state, available: display?(window)?.size ?? .zero)
    }

    package func activated(_ window: LoomScaledWindow) {
        guard state(of: window) == nil, display?(window) != nil else { return }
        register(window)
    }

    package func resized(_ window: LoomScaledWindow) {
        guard let state = state(of: window), state.scale.followsResize else { return }
        resizeContent(window, state: state)
    }

    package func changedScreen(_ window: LoomScaledWindow) {
        guard state(of: window) != nil else { return }
        apply([window])
    }

    package func attach(_ document: LoomRescaledDocument, to window: LoomScaledWindow, adopt: () -> Void) {
        guard display != nil else { return }
        activated(window)
        guard let state = state(of: window) else { return }
        adopt()
        state.documents.insert(document)
        if document.prepareScale(state.scale.metrics), document.isCommitted { document.renderAtNewScale() }
    }

    private func register(_ window: LoomScaledWindow) {
        if state(of: window) == nil {
            states = states.filter { $0.value.window != nil }
            states[ObjectIdentifier(window)] = State(window)
        }
        apply([window])
    }

    private func updateMinimum(_ window: LoomScaledWindow, state: State, available: CGSize) {
        if let size = state.scale.takeMinimum(frame: window.frame.size, maximum: window.maxSize, available: available) { window.minSize = size }
    }

    private func resizeContent(_ window: LoomScaledWindow, state: State, from old: CGSize? = nil) {
        guard let root = window.scaledRoot else { return }
        let resize = state.scale.resize(root: root.frame.size, bounds: root.bounds.size, autoresizesSubviews: root.autoresizesSubviews, from: old)
        if let size = resize.bounds { root.setBoundsSize(size) }
        if let size = resize.subviewsFrom { root.resizeSubviews(withOldSize: size) }
        root.needsLayout = true
    }

    private func apply(_ windows: [LoomScaledWindow]) {
        instantly { for window in windows { apply(window) } }
    }

    private func apply(_ window: LoomScaledWindow) {
        guard let state = state(of: window), let root = window.scaledRoot else { return }
        let available = display?(window) ?? .zero
        let next = LoomInterfaceScale(percent: percent, backing: window.backingScaleFactor, display: available.size)
        guard let previous = state.scale.begin(next) else { return }
        defer { state.scale.end() }
        updateMinimum(window, state: state, available: available.size)
        guard previous != next else { return }
        let documents = state.documents.live.compactMap { $0 as? LoomRescaledDocument }.filter { $0.frameWindow === window }
        for document in documents { document.isRescaling = true }
        defer { for document in documents { document.isRescaling = false } }
        announce(.changed, window)
        let pending = documents.compactMap { document in
            document.prepareScale(next) ? (document: document, passes: document.renderPasses) : nil
        }
        if previous.factor != next.factor {
            resizeContent(window, state: state, from: root.bounds.size)
            root.layoutSubtreeIfNeeded()
            announce(.laidOut, window)
            if state.scale.needsAnotherPass(root: root.frame.size) {
                resizeContent(window, state: state)
                root.layoutSubtreeIfNeeded()
            }
        }
        for (document, passes) in pending where document.frameWindow === window {
            if document.isCommitted && passes == document.renderPasses { document.renderAtNewScale() }
            document.notifyThemeListeners()
        }
    }
}
