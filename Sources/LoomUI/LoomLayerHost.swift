import Foundation
import LoomCore
import LoomCoreAnimationCA

public final class LoomLayerHost: LoomRuntimeDelegate {
    public let layer: LoomLayerHostRootLayer
    public private(set) var runtime: LoomRuntime
    public var textSystem: TextSystem { pipeline.textSystem }
    public var layoutEngine: LayoutEngine { pipeline.layoutEngine }
    public var onEmit: ((String, [Value]) -> Void)?
    public var onUpdate: (() -> Void)?
    public var onIntrinsicSizeChange: ((CGSize) -> Void)?
    public var intrinsicSize: CGSize { cycle.intrinsicSize }
    public private(set) var renderPasses = 0
    public var structuralAnimation: Double = 0

    let pipeline: LoomPipeline
    let content = LoomPlaneLayer.make()
    weak var foregroundSlot: LoomLayerHostSlot?
    var renderer: Renderer { pipeline.renderer }
    private var appliedTheme: LoomTheme
    private var requestedTheme: LoomTheme
    private var tokens: LoomDocumentTokenState
    private var cycle = LoomHostedDocumentCycle()
    private var committed: Bool { cycle.isCommitted }

    public init(document: Document, theme: LoomTheme = .light, environment: LoomEnvironment? = nil, initialState: [String: Value] = [:],
                size: CGSize = .zero, libraries: LoomLibraries = .standard, images: LoomImageSource? = nil, layers: LoomHostedLayerFactory? = nil,
                trust: LoomTrust = .untrusted, scale: CGFloat? = nil, startsSources: Bool = true, rendersInitially: Bool = true,
                hostTextRegistry: LoomHostText? = nil) {
        let root = LoomLayerHostRootLayer()
        layer = root
        requestedTheme = theme
        tokens = LoomDocumentTokenState(document: document, initialState: initialState)
        let theme = theme.applyingDocumentTokens(document.meta, state: tokens.value)
        appliedTheme = theme
        let pipeline = LoomPipeline(document: document, theme: theme, renderer: Renderer(theme: theme, root: content), trust: trust, images: images, hostedLayers: layers,
                                    hostTextRegistry: hostTextRegistry, fractionalFrames: false, scale: scale ?? LoomMainScreen.scale ?? 2,
                                    pagers: false)
        self.pipeline = pipeline
        runtime = LoomRuntime(document: document, environment: environment, initialState: LoomAccessibilityDisplay.seeded(initialState, for: document), lazy: false, libraries: libraries, trust: trust,
                              imageSizes: { [weak textSystem = pipeline.textSystem] name in textSystem?.naturalImageSize(name) })
        pipeline.renderer.pagers = runtime.hasPagers
        LoomAccessibilityDisplay.adopt(runtime)
        if let environment = environment as? ContextEnvironment {
            environment.theme = theme
            environment.textSystem = pipeline.textSystem
        }
        _ = LoomView.installScrollLibrary
        root.host = self
        root.anchorPoint = .zero
        root.bounds = CGRect(origin: .zero, size: size)
        root.contentsScale = pipeline.scale
        Renderer.prepareContentLayer(content)
        content.contentsScale = pipeline.scale
        root.addSublayer(content)
        renderer.onInlineMedia = { [weak self] in self?.syncPlayback() }
        renderer.onMediaPlaybackEvent = { [weak self] element, event in
            guard let self, let action = element.style.onChange else { return }
            self.runtime.perform(action: action, on: element, arguments: [event])
        }
        runtime.delegate = self
        if startsSources { runtime.activateSources() }
        if rendersInitially { update(force: true) }
    }

    public convenience init(document: Document, context: LoomUIContext, initialState: [String: Value] = [:], size: CGSize = .zero,
                            images: LoomImageSource? = nil, layers: LoomHostedLayerFactory? = nil, trust: LoomTrust = .untrusted, scale: CGFloat? = nil,
                            startsSources: Bool = true, rendersInitially: Bool = true, hostTextRegistry: LoomHostText? = nil) {
        self.init(document: document, theme: context.theme, environment: ContextEnvironment(context), initialState: initialState, size: size,
                  libraries: context.libraries, images: images, layers: layers, trust: trust, scale: scale, startsSources: startsSources,
                  rendersInitially: rendersInitially, hostTextRegistry: hostTextRegistry)
    }

    deinit {
        let runtime = runtime
        let content = content
        let teardown = {
            runtime.delegate = nil
            runtime.stopSources()
            runtime.cancelScheduledActions()
            content.removeFromSuperlayer()
        }
        if Thread.isMainThread { teardown() } else { DispatchQueue.main.async(execute: teardown) }
    }

    public var size: CGSize {
        get { layer.bounds.size }
        set {
            guard layer.bounds.size != newValue else { return }
            LoomLayerTransaction.still { layer.bounds = CGRect(origin: .zero, size: newValue) }
            refresh()
        }
    }

    public var sizesToFit = false {
        didSet { if sizesToFit != oldValue { refresh() } }
    }

    public var fittingWidth: CGFloat? {
        didSet { if fittingWidth != oldValue { refresh() } }
    }

    public var scale: CGFloat {
        get { pipeline.scale }
        set {
            guard newValue > 0, pipeline.setScale(newValue, root: runtime.root) else { return }
            layer.contentsScale = newValue
            content.contentsScale = newValue
            refreshImageSizes()
            if committed { update(force: true) }
        }
    }

    public var theme: LoomTheme {
        get { requestedTheme }
        set { applyTheme(newValue) }
    }

    public var backgroundToken: String? {
        didSet { content.backgroundColor = backgroundToken.flatMap { appliedTheme.colorOrNil(.token($0)) } }
    }

    public var images: LoomImageSource? {
        get { renderer.images }
        set {
            guard newValue !== renderer.images else { return }
            renderer.images = newValue
            textSystem.images = newValue
            refreshImageSizes()
            rebuild()
        }
    }

    public var hostedLayers: LoomHostedLayerFactory? {
        get { renderer.hostedLayers }
        set {
            renderer.hostedLayers = newValue
            rebuild()
        }
    }

    public weak var mediaVisibilityView: LoomHost? {
        didSet {
            guard mediaVisibilityView !== oldValue else { return }
            renderer.mediaVisibilityView = mediaVisibilityView
            renderer.rehostMedia(under: content)
        }
    }

    public var playsMedia = false {
        didSet { if playsMedia != oldValue { syncPlayback() } }
    }

    public var hasPendingUpdate: Bool { cycle.isScheduled || runtime.hasPendingChanges }

    public func startSources() { runtime.activateSources() }

    public func publish(_ name: String, _ value: Value) { runtime.publish(name, value) }

    public func set(_ name: String, _ value: Value) { runtime.set(name, value) }

    public func value(of name: String) -> Value? { runtime.value(of: name) }

    @discardableResult
    public func handle(_ name: String, _ arguments: [Value] = []) -> Bool {
        runtime.handle(name, arguments)
    }

    public func updateNow() { update(force: !committed) }

    public func fittingSize(for proposal: CGSize = CGSize(width: CGFloat.infinity, height: .infinity)) -> CGSize {
        if runtime.hasPendingChanges { updateNow() }
        return measure(proposal)
    }

    private var hosted: LoomHostedDocument<LoomView> { LoomHostedDocument(runtime: runtime, inHitShape: { LoomView.inHitShape($0, $1) }) }

    public func element(id: String) -> Element? { hosted.element(id: id) }

    public func frame(of element: Element) -> CGRect { hosted.frame(of: element) }

    public func element(at point: CGPoint, where match: (Element) -> Bool = { _ in true }) -> Element? {
        hosted.hit(point, where: match)?.element
    }

    public func takesClick(at point: CGPoint) -> Bool { hosted.takesClick(at: point) }

    @discardableResult
    public func click(at point: CGPoint) -> Bool { hosted.click(at: point) }

    public func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        onEmit?(name, args)
    }

    public func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}

    public func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {
        if cycle.schedule() { updateLater() }
    }

    private func updateLater() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.cycle.isScheduled else { return }
            self.update(force: false)
        }
    }

    func rootLayerDidLayout() {
        guard cycle.needsUpdate(for: layer.bounds.size, sizesToFit: sizesToFit) else { return }
        update(force: false)
    }

    private func measure(_ proposal: CGSize) -> CGSize {
        LoomHostedDocumentCycle.fitted(layoutEngine.size(runtime.root, proposal))
    }

    private func refresh() {
        if committed { update(force: false) }
    }

    private func refreshImageSizes() {
        if runtime.readsImageSizes { runtime.refreshEnvironment() }
    }

    func rebuild() {
        guard committed else { return }
        renderer.detach(runtime.root)
        LoomPipeline.touchSubtree(runtime.root)
        runtime.invalidateAllLayout()
        update(force: true)
    }

    private func applyTheme(_ requested: LoomTheme) {
        requestedTheme = requested
        tokens.read(from: runtime)
        let next = requested.applyingDocumentTokens(runtime.document.meta, state: tokens.value)
        let old = appliedTheme
        if let environment = runtime.environment as? ContextEnvironment {
            environment.theme = next
            if !next.sameFonts(old) { runtime.refreshEnvironment() }
        }
        appliedTheme = next
        defer { refreshImageSizes() }
        content.backgroundColor = backgroundToken.flatMap { next.colorOrNil(.token($0)) }
        guard committed else {
            pipeline.retheme(next, runtime: runtime, keepsLayout: false)
            return
        }
        switch LoomThemeChange(from: old, to: next).step(sameIdentity: next.identity == old.identity) {
        case .recolor, .redraw:
            LoomLayerTransaction.begin(animated: false)
            let result = pipeline.recolor(next, root: runtime.root)
            LoomLayerTransaction.commit()
            if result.reshaped > 0 { update(force: true) }
        case let .rebuild(keepsLayout):
            pipeline.retheme(next, runtime: runtime, keepsLayout: keepsLayout)
            update(force: true)
        }
    }

    private func syncPlayback() {
        renderer.layerHostShown = playsMedia
        renderer.updateHostedVisibility()
        guard renderer.hasPlayableMedia else { return }
        renderer.hostedStartDwell = 0
        renderer.updateInlinePlayback(visible: playsMedia ? content.bounds : nil)
    }

    func update(force requestedForce: Bool) {
        guard !cycle.isUpdating else { return }
        if tokens.isStale(in: runtime) { applyTheme(requestedTheme) }
        let force = cycle.begin(force: requestedForce)
        defer { cycle.end() }
        let result = runtime.flush()
        let measures = cycle.measures(width: fittingWidth, changed: force || result.needsLayout)
        let measured = measures ? measure(CGSize(width: fittingWidth ?? .infinity, height: .infinity)) : intrinsicSize
        let size: CGSize
        if sizesToFit {
            size = measured
            if layer.bounds.size != size {
                LoomLayerTransaction.still { layer.bounds = CGRect(origin: .zero, size: size) }
            }
        } else {
            size = layer.bounds.size
        }
        let pass = cycle.pass(force: force, needsLayout: result.needsLayout, removes: !result.removed.isEmpty, size: size, contentFrame: content.frame,
                              animation: result.animation, structuralAnimation: structuralAnimation)
        if pass.laysOut {
            layoutEngine.layout(runtime.root, in: size)
            runtime.endInsertions()
        }
        if pass.renders || !renderer.renderMotion(result.changed, root: runtime.root, moved: nil) {
            renderer.render(runtime.root, removed: result.removed, animation: pass.animation, explicit: pass.isExplicit,
                            flushCurve: force ? nil : result.animationCurve, rootFrame: pass.resized ? CGRect(origin: .zero, size: size) : nil)
            renderPasses += 1
        }
        if !renderer.raised.isEmpty { renderer.syncRaised(animation: pass.animation) }
        foregroundSlot?.align()
        if renderer.hasPlayableMedia { syncPlayback() }
        let changedIntrinsic = cycle.commit(measured: measured)
        if cycle.isScheduled { updateLater() }
        if changedIntrinsic { onIntrinsicSizeChange?(measured) }
        onUpdate?()
    }
}
