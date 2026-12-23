import AppKit
import LoomCore
import LoomNavigation

public struct LoomMetrics {
    public var lastFlush: Double = 0
    public var lastLayout: Double = 0
    public var lastRender: Double = 0
    public var elements = 0
    public var liveLayers = 0
    public var createdLayers = 0
    public var textLayouts = 0
    public var idleWork: Double = 0
    public var idleRealize: Double = 0
    public var idleLayout: Double = 0
    public var idleRender: Double = 0
    public var idlePasses = 0
    public var idlePassesOver2ms = 0
    public var idlePassesOver4ms = 0
    public var idleRenders = 0
    public var measures = 0
    public var evaluations = 0
}

public struct LoomRenderCounters: Equatable {
    public var walked = 0
    public var painted = 0
    public var motionPainted = 0
    public var moved = 0
    public var flatPlanned = 0
    public var flatPainted = 0
    public var textRasterized = 0
    public var liveTextDrawn = 0
    public var skippedRevisits = 0
    public init() {}
}

public enum LoomWindowChange {
    case attachment(NSWindow?)
    case backingProperties(NSWindow)
}

public enum LoomLiveResizeEvent {
    case began
    case ended
}

extension LoomView: LoomHitWalkHost {}

public final class LoomView: NSView, LoomRuntimeDelegate, NSTextFieldDelegate, LoomHorizontalScrollConsumer {
    private var storedRuntime: LoomRuntime
    public private(set) var runtime: LoomRuntime {
        get { storedRuntime }
        set {
            storedRuntime = newValue
            LoomAccessibilityDisplay.adopt(newValue)
            tokens.follow(newValue.document)
            renderer.pagers = runtime.hasPagers
            layoutEngine.holdsHiddenPages = runtime.hasPagers && !runtime.hasGeometryBindings
            firstScrollGeneration = -1
            scrollsByIDGeneration = -1
            heldScrolls.removeAll()
            loadMore = LoomLoadMoreTracker()
            accessibilityGroupContext = nil
            refreshTooltipDocument()
            updateWindowInputMonitor()
            LoomView.runtimeLock.lock()
            publishedRuntime = runtime
            LoomView.runtimeLock.unlock()
            if layoutEngine.rightToLeft { syncEnvironmentDirection() }
        }
    }
    private var explicitLayoutDirection: NSUserInterfaceLayoutDirection?
    public override var userInterfaceLayoutDirection: NSUserInterfaceLayoutDirection {
        get { explicitLayoutDirection ?? (LoomView.interfaceRightToLeft ? .rightToLeft : .leftToRight) }
        set {
            explicitLayoutDirection = newValue
            applyLayoutDirection()
        }
    }

    var isRightToLeftLayout: Bool { userInterfaceLayoutDirection == .rightToLeft }

    func markNeedsLayout() { needsLayout = true }
    private static let runtimeLock = NSLock()
    private var publishedRuntime: LoomRuntime
    public let textSystem: TextSystem
    private let startsWithColdTextCache: Bool
    public let layoutEngine: LayoutEngine
    let pipeline: LoomPipeline
    let renderer: Renderer
    let content = CALayer()
    weak var renderLayerHost: CALayer?
    var interactionProxies: [String: LoomInteractionView] = [:]
    var interactionHidden: Set<String> = []
    var raisedView: LoomRaisedView?
    var belowView: LoomRaisedView?
    var scrollRaisedViews: [ObjectIdentifier: LoomRaisedView] = [:]
    @_spi(LoomTools) public var traceFrame: ((LoomView) -> Void)? {
        didSet {
            (runtime.environment as? ContextEnvironment)?.onSeed = traceFrame == nil ? nil : { [weak self] seed in
                self?.runtime.traceInput?("seed", "random", [.int(seed)])
            }
        }
    }
    var plugins: [LoomViewPlugin] = []
    var composer: LoomTransformComposer?
    var hitTransforms = false
    weak var hoveredChart: Element?
    public var onEmit: ((String, [Value]) -> Void)?
    public var suspendsPointerTransforms = false {
        didSet {
            guard suspendsPointerTransforms != oldValue, suspendsPointerTransforms else { return }
            renderer.pointerTransforms?.move(to: nil)
        }
    }
    public var freezesPointerTransforms = false {
        didSet {
            guard freezesPointerTransforms != oldValue else { return }
            renderer.pointerTransforms?.setFrozen(freezesPointerTransforms)
        }
    }
    var storedMetrics = LoomMetrics()
    public private(set) var metrics: LoomMetrics {
        get { storedMetrics }
        set { storedMetrics = newValue }
    }
    @_spi(LoomTools) public static var skipsUnchangedRevisits: Bool {
        get { Renderer.skipsUnchangedRevisits }
        set { Renderer.skipsUnchangedRevisits = newValue }
    }

    public var renderCounters: LoomRenderCounters {
        var counters = renderer.counters
        counters.textRasterized = TextRasterizer.shared.rendered
        return counters
    }
    var storedOnUpdate: ((LoomMetrics) -> Void)?
    public var onUpdate: ((LoomMetrics) -> Void)? {
        get { storedOnUpdate }
        set {
            var value = newValue
            swap(&value, &storedOnUpdate)
        }
    }
    public var onSegmentPick: ((Element, Int) -> Void)?
    @_spi(LoomTools) public var onFieldSubmit: ((Element) -> Void)?
    public weak var segmentAccessibilityParent: NSView?
    public var hostedAccessibilityList: LoomHostedAccessibilityList?
    public var structuralAnimation: Double = 0
    public var suppressesRowMotion = false
    public var keepsLayoutOnResize = false
    public var nativesFollowPaintOrder = false
    public var nativeMovesFollowCurve = false
    public var nativeAppearanceSpringPivot: ((Element, NSView) -> CGPoint?)?
    public var dragThreshold: CGFloat = 3
    public var imageReleaseDelay: TimeInterval? = LoomView.defaultImageReleaseDelay {
        didSet { noteImageVisibility() }
    }
    var imageReleaseTimer: Timer?
    var imageRelease = LoomImageReleaseCycle<(layer: ImageLayer, image: CGImage)>()
    public var passesThroughUnpainted = false
    public var hitTestRegions: [CGRect]?
    public var allowsHitTest: ((CGPoint) -> Bool)?
    public var hostHitTest: ((CGPoint, () -> NSView?) -> NSView?)?
    public var onHostPrimaryPointer: ((NSEvent, CGPoint) -> Bool)?
    public var onHostSecondaryPointer: ((NSEvent, CGPoint) -> Bool)?
    public var claimsUnhandledHit: ((CGPoint) -> Bool)?
    public var claimsHitBeforeSubviews: ((CGPoint) -> Bool)?
    public var passesThroughNonInteractive = false
    public var bypassesLoomParentResponder = false
    public var hostedSubviewPressRegions: [LoomHostedSubviewPressRegion] = []
    private var hostedSubviewPress: LoomHostedSubviewPress?
    public var tracksPointerInActiveApp = false {
        didSet {
            if tracksPointerInActiveApp != oldValue { installPointerTrackingAreas() }
        }
    }
    public var pointerTrackingRects: [CGRect]? {
        didSet {
            if pointerTrackingRects != oldValue { installPointerTrackingAreas() }
        }
    }
    public var tracksPointerDuringDrag = false {
        didSet {
            if tracksPointerDuringDrag != oldValue { installPointerTrackingAreas() }
        }
    }

    public override var nextResponder: NSResponder? {
        get {
            if bypassesLoomParentResponder, let parent = superview as? LoomView, let owner = parent.superview {
                return owner
            }
            return super.nextResponder
        }
        set { super.nextResponder = newValue }
    }
    private var hitTestDepthContainerID: String?
    private var hitDepthOrder = LoomHitDepthOrder()
    private var textInteractionOccluderID: String?
    public var aboveNativesInScrolls = false {
        didSet {
            guard aboveNativesInScrolls != oldValue else { return }
            renderer.raisedScrollHost = aboveNativesInScrolls ? { [weak self] in self?.raisedScrollLayerHost(for: $0) } : nil
            guard committed else { return }
            renderer.detach(runtime.root)
            update(force: true)
        }
    }
    private var storedTrust: LoomTrust = .untrusted
    public var trust: LoomTrust {
        get { storedTrust }
        set {
            let oldValue = storedTrust
            storedTrust = newValue
            runtime.trust = trust
            renderer.trust = trust
            textSystem.hostTextTrust = trust
            updateWindowInputMonitor()
            let textChanged = (oldValue == .app) != (trust == .app) && invalidateTrustDependentText()
            var detach = false
            if (oldValue == .app) != (trust == .app) {
                syncShaderLibrary()
                detach = runtime.root.style.shader != .null
                runtime.root.forEachDescendant { if !detach && $0.style.shader != .null { detach = true } }
            }
            if !detach, LoomLimits.of(oldValue) != LoomLimits.of(trust) {
                func check(_ e: Element) {
                    let s = e.style
                    if !detach, s.keyframes != nil || s.animation > 0 || s.blur > 0 || s.hasSurface || e.kind == .particles { detach = true }
                }
                check(runtime.root)
                runtime.root.forEachDescendant(check)
            }
            if detach { renderer.detach(runtime.root) }
            if detach || (textChanged && committed) { update(force: true) }
        }
    }
    public var effectBudget: LoomEffectBudget? {
        didSet {
            guard effectBudget != oldValue else { return }
            renderer.effectBudget = effectBudget
            guard committed else { return }
            renderer.detach(runtime.root)
            update(force: true)
        }
    }
    public var userActions: UInt64 { runtime.userActions }
    var storedOnScroll: ((Element) -> Void)?
    public var onScroll: ((Element) -> Void)? {
        get { storedOnScroll }
        set {
            var value = newValue
            swap(&value, &storedOnScroll)
        }
    }
    var storedUpdatesNativeContentOnScroll: Bool = true
    public var updatesNativeContentOnScroll: Bool {
        get { storedUpdatesNativeContentOnScroll }
        set { storedUpdatesNativeContentOnScroll = newValue }
    }
    var scrollObservers: [(id: Int, strips: Bool, observer: (Element) -> Void)] = []
    private weak var cachedFirstScroll: Element?
    private var firstScrollGeneration = -1
    private struct CachedScroll {
        weak var element: Element?
    }
    private var scrollsByID: [String: CachedScroll] = [:]
    private var scrollsByIDGeneration = -1
    private var missingScrolls: Set<String> = []
    private var rowMotion: Double?

    private func captureRowMotion(duration: Double) -> [LoomRowMotionSnapshot] {
        runtime.lazyForEaches.compactMap { list in
            LoomRowMotionSnapshot(of: list, until: { scroll in (scroll.renderObject as? ScrollLayer).map { $0.localTime + duration } })
        }
    }

    private func rowMotionBlocks(_ snapshots: [LoomRowMotionSnapshot]) -> [ObjectIdentifier: LoomRowMotionOrigin] {
        var blocks: [ObjectIdentifier: LoomRowMotionOrigin] = [:]
        for m in snapshots {
            let fe = m.list, s = m.scroll
            guard let layer = s.renderObject as? ScrollLayer, let places = m.placesNow else { continue }
            var anchor: Int?
            if let held = heldScrolls[ObjectIdentifier(s)], held.movesRows {
                anchor = held.row.index ?? runtime.lazyIndex(of: held.row.key, in: fe, hint: nil)
            }
            guard let origin = m.origin(to: places, anchor: anchor) else { continue }
            blocks[ObjectIdentifier(fe)] = origin
            if let (old, key) = m.resizedAnchor(of: origin) { renderer.ghostRow(old, key: key) }
            layer.extendTrail(places.scroll + origin.reach.low, places.scroll + origin.reach.high, until: m.until)
        }
        return blocks
    }

    private struct HeldScroll {
        weak var scroll: Element?
        var row: LoomHeldRow
        var movesRows = false
    }
    private var heldScrolls: [ObjectIdentifier: HeldScroll] = [:]
    var loadMore = LoomLoadMoreTracker()
    var geometryTargets: [LoomGeometryTarget] = []
    var scrollRequests: [LoomScrollRequest] = []
    var hapticState: LoomHapticState?
    var storedHapticBudget: LoomHapticBudget?
    public var routesKeys = false
    public var routesShortcutKeys = false
    public var textFieldInset: CGFloat = 8
    var storedPacesHostedStartsWhileScrolling = false
    public var pacesHostedStartsWhileScrolling: Bool {
        get { storedPacesHostedStartsWhileScrolling }
        set { storedPacesHostedStartsWhileScrolling = newValue }
    }
    var lastHostedScrollAt: CFTimeInterval = 0
    var hostedScrollOffset: CGPoint?
    var hostedScrollSpeed: CGFloat = 0
    var hostedScrollVelocity = CGPoint.zero
    var hostedStartRetryScheduled = false
    var nextScrollObserver = 0
    var layerScroll: LoomLayerScrollMotion?
    var liveScrollObservers: [(id: Int, observer: (Element, Bool) -> Void)] = []
    public var nativesFollowAncestorScale = false
    public var hostedViewsFollowScroll = true {
        didSet {
            guard hostedViewsFollowScroll != oldValue, committed else { return }
            syncFields()
        }
    }
    public var scrollElasticity: LoomScrollElasticity = .automatic
    public var scrollerInsets = NSEdgeInsets() {
        didSet {
            renderer.scrollerInsets = scrollerInsets
            let insets = scrollerInsets
            func inset(_ e: Element) {
                guard e.kind == .scroll, e.styleScrollerInsets == nil, let l = e.renderObject as? ScrollLayer else { return }
                l.scrollerInsets = insets
                l.apply(offset: e.scrollOffset, contentSize: e.contentSize)
            }
            inset(runtime.root)
            runtime.root.forEachDescendant(inset)
        }
    }
    public func flashScrollIndicators() {
        func flash(_ e: Element) { (e.renderObject as? ScrollLayer)?.flashIndicator() }
        flash(runtime.root)
        runtime.root.forEachDescendant(flash)
    }
    public var shouldScroll: ((NSEvent) -> Bool)?
    public var onGlidePath: ((Element) -> Void)?
    public var nativeParagraphText: LoomCoreTextBackend.Label?
    var usesNativeParagraphTextInteraction: Bool { nativeParagraphText != nil }
    public var pointerCursor: ((CGPoint) -> NSCursor?)?
    private var scrollLatched = false
    private weak var latchedStrip: Element?
    private var stripUndecided = false
    var bufferedStripEvents: [NSEvent] = []
    var releasedStripEvents: [NSEvent] = []
    private var segmentsWheel = LoomSegmentsWheel<NSEvent>()
    private weak var stripsChecked: LoomRuntime?
    private var hasStrips = false
    var tooltipNodes: Set<Int32>?
    var hasTooltips: Bool { tooltipNodes != nil }
    var tooltipRects: [CGRect] = []
    var tooltipOwners: [NSView.ToolTipTag: NSMutableString] = [:]
    var tooltipTags: [NSView.ToolTipTag] = []
    var scrollMotionStep = false
    var tooltipSyncDue: CFTimeInterval = 0
    var tooltipSyncScheduled = false
    weak var pagerTarget: Element?
    var revealsHeldLayouts = false
    var paging = LoomPaging()

    private var scrollInsets: (top: CGFloat, bottom: CGFloat)?
    var footerInset: CGFloat = 0 {
        didSet {
            if footerInset != oldValue, committed, applyScrollInsets(reset: oldValue > 0) { update(force: true) }
        }
    }

    public func setScrollInsets(top: CGFloat, bottom: CGFloat) {
        scrollInsets = (top, bottom)
        if committed, applyScrollInsets() { update(force: true) }
    }

    @discardableResult
    private func applyScrollInsets(reset: Bool = false) -> Bool {
        guard scrollInsets != nil || footerInset > 0 || reset, let scroll = firstScroll(), !scroll.hasStyleContentInsets else { return false }
        let top = scrollInsets?.top ?? 0
        let bottom = (scrollInsets?.bottom ?? 0) + footerInset
        guard scroll.contentInsetTop != top || scroll.contentInsetBottom != bottom else { return false }
        scroll.contentInsetTop = top
        scroll.contentInsetBottom = bottom
        scroll.invalidateLayout()
        scroll.forEachDescendant { $0.touched = true }
        return true
    }
    private var scheduled = false
    private var pendingHostTextLayout: [ObjectIdentifier: Element] = [:]
    private var handling = 0
    var updating = false
    public var isUpdating: Bool { updating }
    var inlinePlaybackScheduled = false
    var inlinePlaybackRuns = 0
    var inlinePlaybackScheduledRuns = 0
    var pendingReveal: LoomPendingReveal? {
        didSet { oldValue?.leave(for: pendingReveal) }
    }
    public internal(set) var isPlacingMinimalReveal = false
    var pendingRevealScheduled = false
    private var minimalRevealAlignment: LoomMinimalRevealAlignment?
    weak var swipeTarget: Element?
    var pointerLockState: LoomPointerLock?
    public var inputCaptureHint: String?
    var captureHintPill: LoomCaptureHintPill?
    package var gestures = LoomGestureState()
    var windowInputMonitor: Any?
    public weak var documentLiveScroll: Element?
    public var documentLiveScrollOffset: CGFloat = 0
    var lazyAppearances: LoomLazyAppearances?
    var flushingFlights = false
    public internal(set) var windowOverlays: [LoomWindowOverlay] = []
    var keyframeMirrors: [LoomKeyframeMirror] = []
    var pendingChildViews: [ObjectIdentifier: LoomPendingChildView] = [:]
    var swipeDeltaX: CGFloat = 0
    var frameClock: LoomFrameClock?
    private(set) var fields: [ObjectIdentifier: NSTextField] = [:]
    private var multilineFields: Set<ObjectIdentifier> = []
    private var boundFieldTexts: [ObjectIdentifier: String] = [:]
    private(set) var pressed: Element?
    public internal(set) var focused: Element?
    let focusRing: CALayer = {
        let l = CALayer()
        l.borderWidth = 2
        l.isHidden = true
        return l
    }()
    private var dragging: Element?
    private struct SliderScrub {
        weak var layer: BarLayer?
        let action: Int32
        let rowKey: Value?
    }
    private var sliderScrub: SliderScrub?
    private var sliderTrack: (start: CGPoint, span: CGFloat, scale: CGFloat)?

    private func sliderPoint(_ point: CGPoint, in layer: CALayer) -> CGPoint {
        if let window, let track = sliderTrack, track.scale != renderer.interfaceScale, track.span != 0 {
            let fraction = (window.convertPoint(toScreen: point).x - track.start.x) / track.span
            return CGPoint(x: layer.bounds.minX + fraction * layer.bounds.width, y: layer.bounds.midY)
        }
        return layer.convert(convert(point, from: nil), from: content)
    }
    private var knobGrab: CGPoint?
    private var sliderPending: (id: ObjectIdentifier, fraction: Double)?
    private var segmentsTracking: Element?
    private var colorPickerTracking: Element?
    var editedKeyFields: [LoomLayer] = []
    weak var keyEntryTracking: KeyEntryLayer?
    weak var tokenFieldTracking: LoomTokenizedView?
    var tokenFieldControls = 0
    weak var searchFieldTracking: LoomSearchField?
    var searchFieldControls = 0
    private var stepSliderTracking: Element?
    private var chartPreviewTracking: Element?
    private var chartScrubTracking: (element: Element, dragged: Bool)?
    private var chartLegendPressed: ChartLegendPress?
    private weak var hoveredNativeChart: Element?
    private var firedOnPress = false
    private(set) weak var hovered: Element?
    private weak var hoveredSegments: SegmentsLayer?
    private weak var hoverHandler: Element?
    private var lastHoverPoint: CGPoint = .zero
    private weak var scrubHover: Element?
    private var scrubHoverValue: Double?
    var dropSession: LoomDropSession?
    var dropRegistered = false
    public weak var hostDrop: LoomHostDropTarget? {
        didSet { if let types = hostDrop?.dropTypes, !types.isEmpty { registerForDraggedTypes(types) } }
    }
    var dropShield: LoomDropShieldView?
    var scheduleScrollCompletion: (Double, @escaping () -> Void) -> Void = { duration, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func chartLegend(of e: Element, at windowPoint: CGPoint) -> ChartLegendPress.Place? {
        guard let layer = e.renderObject as? ChartLegendLayer, layer.owner === e else { return nil }
        return (layer, layer.convert(convert(windowPoint, from: nil), from: content))
    }

    private final class WindowPointerPress {
        weak var window: NSWindow?
        let checksWindowHit: Bool
        private let windowOrigin: CGPoint?
        private let start: CGPoint
        private var didDrag = false
        private var moveObserver: NSObjectProtocol?

        init(window: NSWindow?, start: CGPoint, checksWindowHit: Bool) {
            self.window = window
            self.start = start
            self.checksWindowHit = checksWindowHit
            windowOrigin = window?.frame.origin
            if let window {
                moveObserver = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak self] _ in
                    guard let self, self.window?.frame.origin != self.windowOrigin else { return }
                    self.didDrag = true
                }
            }
        }

        deinit {
            if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) }
        }

        var hasDragged: Bool {
            didDrag || window?.frame.origin != windowOrigin
        }

        func trackDrag(to point: CGPoint, threshold: CGFloat) {
            guard !didDrag, point != start else { return }
            let dx = point.x - start.x
            let dy = point.y - start.y
            didDrag = dx * dx + dy * dy >= threshold * threshold
        }
    }

    private var windowPointerPress: WindowPointerPress?
    private var longPress: DispatchWorkItem?
    private var firedLongPress = false
    public private(set) weak var activeElement: Element?
    public private(set) var activationEvent: NSEvent?
    public static var buttonPointer = false
    public static var buttonFeedback = false
    public static var buttonHoverFallback = true
    public static var allowsPressScaling = true
    var busyAnnouncement = LoomBusyAnnouncement()
    public var busyAnnouncer: ((String) -> Void)?

    public var backgroundToken = "background" {
        didSet { content.backgroundColor = appliedTheme.colorOrNil(.token(backgroundToken)) }
    }

    #if DEBUG
    private var liveTheme: ((LoomTheme) -> LoomTheme)?
    private var liveAppearance: LoomLiveRevisions.Subscription?
    private var baseLiveTheme: LoomTheme?
    #endif

    private struct PresentationUpdate {
        var theme: LoomTheme?
        var rebuilds = false
        var renders = false
        var force = false
    }

    private var presentationUpdate: PresentationUpdate?
    private var scrollOffsetsToPreserve: Set<ObjectIdentifier> = []

    public var preservesTextSelectionOnThemeChange = false

    public var theme: LoomTheme {
        get { presentationUpdate?.theme ?? pendingTheme ?? tokenBase ?? appliedTheme }
        set { setTheme(newValue) }
    }

    public func performPresentationUpdate(_ changes: () -> Void) {
        guard presentationUpdate == nil else {
            changes()
            return
        }
        presentationUpdate = PresentationUpdate()
        changes()
        guard let pending = presentationUpdate else { return }
        presentationUpdate = nil
        let fullRenders = themeStats.full
        if let theme = pending.theme {
            setTheme(theme, force: true, rebuilds: pending.rebuilds, defersHidden: true)
        }
        if pending.renders, !pendingThemeForced, themeStats.full == fullRenders {
            update(force: pending.force)
        }
    }

    private func setTheme(_ requested: LoomTheme, force: Bool = false, rebuilds: Bool = false, defersHidden: Bool = false) {
        if presentationUpdate != nil {
            presentationUpdate?.theme = requested
            if rebuilds { presentationUpdate?.rebuilds = true }
            return
        }
        guard !runtime.isPreparingLazyRowResource, !retiringLazyRuntime else { return }
        #if DEBUG
        let next: LoomTheme
        if let liveTheme {
            baseLiveTheme = requested
            next = liveTheme(requested)
        } else {
            next = requested
        }
        #else
        let next = requested
        #endif
        themeStats.switches += 1
        if !force, Self.isReplacingAppearance {
            if pendingTheme == nil || themeUpdateScheduled { Self.afterAppearanceChange { [weak self] in self?.applyPendingTheme() } }
            pendingTheme = next
        } else if !force || defersHidden, (joinedWindow && window == nil) || isHiddenOrHasHiddenAncestor {
            deferTheme(next, force: force, rebuilds: rebuilds)
        } else {
            let forced = force || pendingThemeForced
            let rebuilt = rebuilds || pendingThemeRebuilds
            pendingTheme = nil
            pendingThemeForced = false
            pendingThemeRebuilds = false
            applyTheme(next, force: forced, rebuilds: rebuilt)
        }
    }

    public struct ThemeStats {
        public var switches = 0
        public var skipped = 0
        public var recolored = 0
        public var full = 0
        public var boundLayers = 0
        public var boundProperties = 0
        public var reshaped = 0
        public var natives = 0
        public var contextRefreshes = 0
    }

    public private(set) var themeStats = ThemeStats()
    public var layoutMeasures: Int { layoutEngine.measureCount }
    public var textShapings: Int { textSystem.layouts }

    #if DEBUG
    @_spi(LoomDiagnostics)
    public func installedTextForLab(_ element: Element) -> (route: String, id: String?, generation: UInt64?, palette: Int?, lines: [CTLine], origins: [CGPoint], size: CGSize, text: String, submitted: Bool, output: Bool, scale: CGFloat)? {
        guard let layer = element.renderObject as? TextLayer, let box = layer.box,
              (element.textLayout as? TextBox) === box, layer.superlayer != nil else { return nil }
        let live = layer.sublayers?.compactMap { $0 as? LiveTextLayer }.first
        let identity = box.key.host
        let submitted: Bool
        if let live {
            submitted = live.box === box && live.key?.box == box.serial
        } else {
            submitted = layer.renderedKey?.box == box.serial
        }
        return (live == nil ? "raster" : "live", identity?.id, identity?.generation, identity?.paletteIdentity,
                box.lines, box.origins, box.size, box.string as String, submitted,
                live.map { $0.contents != nil } ?? (layer.image != nil || layer.hasTiles || !layer.bands.isEmpty), layer.contentsScale)
    }
    #endif
    private let contextInk: LoomContextInk.DisplayList?
    private var contextualPaint: LoomContextPaint?

    public func setContextualPaint(_ paint: LoomContextPaint?) {
        guard contextInk != nil else { return }
        contextualPaint = paint
        needsDisplay = true
    }

    public func setContextualPaint(_ paint: LoomContextPaint?, invalidating rect: CGRect) {
        guard contextInk != nil else { return }
        contextualPaint = paint
        if !rect.isNull, !rect.isEmpty { setNeedsDisplay(rect) }
    }
    private var contextInkSize = CGSize.zero
    private var contextInkRenderPasses = 0

    public var renderPasses: Int { contextInk == nil ? renderer.renders : contextInkRenderPasses }
    public var layerDetaches: Int { renderer.detaches }
    public var themeBindingCount: Int {
        renderer.themeBindings.reduce(0) { count, layer in
            guard let layer, !layer.themeBits.isEmpty, layer.owner != nil else { return count }
            return count + 1
        }
    }
    private var appliedTheme: LoomTheme
    let themeListeners = LoomThemeListeners()
    private var pendingTheme: LoomTheme?
    private var tokenBase: LoomTheme?
    private var tokens: LoomDocumentTokenState
    private var caretObserver: NSObjectProtocol?
    private var pendingThemeForced = false
    private var pendingThemeRebuilds = false
    private var themeUpdateScheduled = false
    private(set) var joinedWindow = false

    public func replaceTheme(_ next: LoomTheme) {
        setTheme(next, force: true)
    }

    public func update(theme context: LoomUIContext) {
        previewNative = makeNative != nil ? context.previewNativeControl : nil
        theme = context.theme
    }

    private func deferTheme(_ next: LoomTheme, force: Bool, rebuilds: Bool) {
        pendingTheme = next
        if force { pendingThemeForced = true }
        if rebuilds { pendingThemeRebuilds = true }
        guard !themeUpdateScheduled else { return }
        themeUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.themeUpdateScheduled = false
            self.applyPendingTheme()
        }
    }

    private func applyPendingTheme() {
        guard let next = pendingTheme else { return }
        let force = pendingThemeForced, rebuilds = pendingThemeRebuilds
        pendingTheme = nil
        pendingThemeForced = false
        pendingThemeRebuilds = false
        applyTheme(next, force: force, rebuilds: rebuilds)
    }

    private func refreshAfterReveal(_ refresh: () -> Void) {
        guard pendingTheme != nil, !isHiddenOrHasHiddenAncestor else {
            refresh()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyPendingTheme()
        if scheduled, committed, !updating { update(force: false) }
        refresh()
        CATransaction.commit()
    }

    private func applyTheme(_ requested: LoomTheme, force: Bool = false, rebuilds: Bool = false) {
        tokens.read(from: runtime)
        let next = requested.applyingDocumentTokens(runtime.document.meta, state: tokens.value)
        tokenBase = LoomTheme.usesDocumentTokens(runtime.document.meta) ? requested : nil
        let old = appliedTheme
        if let environment = runtime.environment as? ContextEnvironment {
            environment.theme = next
            if !next.sameFonts(old) { runtime.refreshEnvironment() }
        }
        defer { if !themeListeners.isEmpty, appliedTheme.identity != old.identity || appliedTheme.isDark != old.isDark { notifyThemeListeners() } }
        if contextInk != nil {
            appliedTheme = next
            themeStats.full += 1
            update(force: true)
            return
        }
        let resizedImages = textSystem.themedImagesResized(under: next)
        let readsImageSizes = runtime.readsImageSizes
        if !force, resizedImages.isEmpty, !readsImageSizes {
            let sameWallpaper = next.wallpaper == old.wallpaper && next.wallpaperPhase == old.wallpaperPhase && (!renderer.readsThemeWallpaper || (next.wallpaperProvider == nil && old.wallpaperProvider == nil))
            if next.samePalette(old), next.hostTextContentFilter?.id == old.hostTextContentFilter?.id, sameWallpaper, renderer.screenWallpapers.count == 0 {
                themeStats.skipped += 1
                return
            }
        }
        appliedTheme = next
        defer {
            if preservesTextSelectionOnThemeChange { refreshSelectionColor() }
            if readsImageSizes { runtime.refreshEnvironment() }
        }
        for element in resizedImages { element.invalidateLayout() }
        let change = LoomThemeChange(from: old, to: next)
        switch change.step(sameIdentity: next.identity == old.identity, force: force, rebuilds: rebuilds) {
        case .recolor:
            themeStats.recolored += 1
            if recolor() || !resizedImages.isEmpty { update(force: true) }
        case .redraw:
            themeStats.full += 1
            forgetWarmRanges()
            _ = recolor()
            update(force: true)
        case let .rebuild(keepsLayout):
            themeStats.full += 1
            let wasRescaling = renderer.rescaling
            renderer.rescaling = wasRescaling || !change.sameImageScale
            defer { renderer.rescaling = wasRescaling }
            pipeline.retheme(next, runtime: runtime, keepsLayout: keepsLayout, beforeRenderer: forgetWarmRanges)
            content.backgroundColor = next.colorOrNil(.token(backgroundToken))
            update(force: true)
        }
    }

    func forceFullRender() {
        guard !runtime.isPreparingLazyRowResource, !retiringLazyRuntime else { return }
        themeStats.switches += 1
        let next = theme
        pendingTheme = nil
        pendingThemeForced = false
        pendingThemeRebuilds = false
        applyTheme(next, force: true, rebuilds: true)
    }

    private func recolor() -> Bool {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.backgroundColor = appliedTheme.colorOrNil(.token(backgroundToken))
        let result = pipeline.recolor(appliedTheme, root: runtime.root)
        let press = renderer.pressTarget
        if let hovered {
            applyStateBackground(hovered, pressed: press === hovered, animated: false)
        }
        if let press, press !== hovered, press.style.pressColor != nil {
            applyStateBackground(press, pressed: true, animated: false)
        }
        recolorNatives()
        CATransaction.commit()
        themeStats.boundLayers += result.layers
        themeStats.boundProperties += result.properties
        themeStats.reshaped += result.reshaped
        return result.reshaped > 0
    }

    private func recolorNatives() {
        for (id, n) in natives {
            guard let e = renderer.controls[id] else { continue }
            n.update(e, theme: appliedTheme, animated: false)
            themeStats.natives += 1
        }
        for (id, field) in fields {
            guard let e = renderer.controls[id] else { continue }
            let font = appliedTheme.font(e.effectiveFont)
            LoomCoreTextBackend.Label(e.style.placeholder, font: font, color: appliedTheme.color(nil, default: "secondary")).applyPlaceholder(to: field)
            field.textColor = NSColor(cgColor: appliedTheme.color(e.effectiveForeground, default: "text"))
            applyCaretColor(e, field)
            themeStats.natives += 1
        }
        for (id, e) in renderer.controls where e.kind == .textField && natives[id] == nil && fields[id] == nil {
            if renderer.nativeKinds.contains(e.kind), let l = e.renderObject as? FieldLayer, l.previewKey != nil {
                l.previewKey = nil
                _ = showPreview(e)
            }
        }
        if !spriteViews.isEmpty { syncSprites() }
    }

    public convenience init(document: Document, context: LoomUIContext, initialState: [String: Value] = [:], frame: NSRect = .zero, images: LoomImageSource? = nil, models: LoomModelAssetSource? = nil, media: LoomNativeControlFactory? = nil, layers: LoomHostedLayerFactory? = nil, trust: LoomTrust = .untrusted, startsSources: Bool = true, rendersInitially: Bool = true, hostTextRegistry: LoomHostText? = nil) {
        self.init(document: document, theme: context.theme, environment: ContextEnvironment(context), initialState: initialState, frame: frame, native: context, images: images, models: models, media: media, layers: layers, trust: trust, startsSources: startsSources, rendersInitially: rendersInitially, hostTextRegistry: hostTextRegistry)
    }

    public let models: LoomModelAssetSource?
    public var sounds: LoomAudioAssetSource?

    public var spatialAudioSources: [LoomSpatialAudioSource] {
        plugins.compactMap { $0 as? LoomSpatialAudioSource }
    }

    public var images: LoomImageSource? {
        didSet {
            guard images !== oldValue else { return }
            renderer.images = images
            textSystem.images = images
            if runtime.readsImageSizes { runtime.refreshEnvironment() }
            guard committed else { return }
            renderer.detach(runtime.root)
            invalidateLayout(runtime.root)
            update(force: true)
        }
    }

    private var makeNative: LoomNativeControlFactory?
    var focusedFieldObservation: NSKeyValueObservation?
    var publishedFocusedField = ""
    private var previewNative: LoomNativeControlPreview?
    struct NativeStamp: Equatable {
        let style: UInt32
        let theme: Int
        let size: CGSize
        var listRow: ObjectIdentifier? = nil
    }
    private(set) var natives: [ObjectIdentifier: LoomNativeControl] = [:]
    var pointerObservers: [Int: () -> Void] = [:]
    var nextPointerObserver = 0
    private var retiredControls: [AnyObject] = []
    var clipOwners: [ObjectIdentifier: [ObjectIdentifier]] = [:]
    var secretFields: [String: LoomSecretField] = [:]
    var fallbackSecrets: [ObjectIdentifier: LoomFieldSecretInput] = [:]
    let followedOpacity = LoomFollowedOpacity()
    let followedTargets = LoomFollowTargets()
    let viewportFollowers = NSHashTable<NSView>.weakObjects()
    var followSuppressed: [ObjectIdentifier: CFTimeInterval] = [:]
    var cubeFollowers = Set<ObjectIdentifier>()
    private(set) var nativeStamps: [ObjectIdentifier: NativeStamp] = [:]
    var nativeSnapshots: [ObjectIdentifier: LoomNativeSnapshotState] = [:]
    var overlayState: LoomOverlayEffects?
    public var overlayEffects: LoomOverlayEffectFactory?
    private var mediaRects: [ObjectIdentifier: CGRect] = [:]
    private(set) var followFast: [ObjectIdentifier: ObjectIdentifier] = [:]
    private var spareWalkedControls = Set<ObjectIdentifier>()
    private var nativeExits: [ObjectIdentifier: LoomNativeMotion] = [:]
    private var hostSlots: [ObjectIdentifier: CGRect] = [:]
    let releasedNatives = NSHashTable<Element>.weakObjects()
    var controlTimelines: [ObjectIdentifier: LoomControlTimeline] = [:]
    var adoptedNatives: [String: LoomNativeControl] = [:]
    var adoptedNativeIds = Set<ObjectIdentifier>()
    var controlTimelineStop: (() -> Void)?
    private var lastLiveNatives = Set<ObjectIdentifier>()
    private var nativeAppearSuppressed = false
    private var eventPassed = false
    private var reusableMedia: [String: [LoomNativeControl]] = [:]
    private var nativeOrder: [ObjectIdentifier: Int]?
    var spriteViews: [ObjectIdentifier: LoomSpriteView] = [:]

    public var childDocuments: [String: LoomChildDocument] = [:] {
        didSet { childDocumentsChanged(from: oldValue) }
    }

    public var media: LoomNativeControlFactory? {
        didSet {
            if media != nil || !childDocuments.isEmpty { renderer.nativeKinds.insert(.media) } else { renderer.nativeKinds.remove(.media) }
            NotificationCenter.default.removeObserver(self, name: LoomMediaData.didChange, object: nil)
            if media != nil || !childDocuments.isEmpty { NotificationCenter.default.addObserver(self, selector: #selector(mediaDataChanged(_:)), name: LoomMediaData.didChange, object: nil) }
            var hasMedia = false
            runtime.root.forEachDescendant { if $0.kind == .media { hasMedia = true } }
            guard hasMedia, committed else { return }
            nativeAppearSuppressed = true
            renderer.detach(runtime.root)
            update(force: true)
        }
    }

    public var hostedLayers: LoomHostedLayerFactory? {
        get { renderer.hostedLayers }
        set {
            renderer.hostedLayers = newValue
            var hasMedia = false
            runtime.root.forEachDescendant { if $0.kind == .media { hasMedia = true } }
            guard hasMedia, committed else { return }
            renderer.detach(runtime.root)
            update(force: true)
        }
    }

    public var hostedLayerFilter: LoomHostedLayerFilter? {
        get { renderer.hostedLayerFilter }
        set {
            renderer.hostedLayerFilter = newValue
            guard renderer.hostedLayers != nil else { return }
            var hasMedia = false
            runtime.root.forEachDescendant { if $0.kind == .media { hasMedia = true } }
            guard hasMedia, committed else { return }
            renderer.detach(runtime.root)
            update(force: true)
        }
    }

    public var mediaMeasure: LoomNativeControlMeasure? {
        get { textSystem.measureMedia }
        set {
            textSystem.measureMedia = newValue
            invalidateMedia { _ in true }
        }
    }

    public func invalidateMedia(_ matching: (String) -> Bool) {
        var found = false
        runtime.root.forEachDescendant { e in
            guard e.kind == .media, matching(e.style.image) else { return }
            e.invalidateLayout()
            found = true
        }
        if found, committed { update(force: true) }
    }

    @objc private func mediaDataChanged(_ notification: Notification) {
        guard let id = notification.userInfo?[LoomMediaData.changedIDKey] as? String else { return }
        for (key, e) in renderer.controls where e.kind == .media {
            guard let control = natives[key], LoomMediaSource(e.style.image)?.dataID == id else { continue }
            control.update(e, theme: appliedTheme, animated: true)
        }
    }

    private func mediaPlaybackEvent(_ e: Element, _ event: Value) {
        guard let a = e.style.onChange else { return }
        runtime.perform(action: a, on: e, arguments: [event])
    }

    private func makeControl(_ e: Element, _ changed: @escaping (Value) -> Void) -> LoomNativeControl? {
        if e.kind == .searchField { return makeNative?(e, changed) ?? LoomSearchFieldControl(e, theme: appliedTheme, changed: changed) }
        if e.kind == .tokenField { return makeNative?(e, changed) ?? LoomTokenFieldControl(e, theme: appliedTheme, changed: changed) }
        guard e.kind == .media else { return makeNative?(e, changed) }
        if !childDocuments.isEmpty, let child = makeChildDocumentControl(e) { return child }
        if var list = reusableMedia[e.style.image], let reused = list.popLast() {
            reusableMedia[e.style.image] = list.isEmpty ? nil : list
            return reused
        }
        return media?(e, changed)
    }
    public var fractionalLayerFrameIDs: Set<String> {
        get { renderer.fractionalLayerFrameIDs }
        set {
            let changed = renderer.fractionalLayerFrameIDs.symmetricDifference(newValue)
            guard !changed.isEmpty else { return }
            renderer.fractionalLayerFrameIDs = newValue
            guard committed else { return }
            var affected = false
            runtime.root.forEachDescendant { element in
                guard changed.contains(element.style.id) else { return }
                element.invalidateLayout()
                element.dirty.insert(.layout)
                affected = true
            }
            if affected { update(force: true) }
        }
    }

    public var usesAccessibilityRowProxy: ((Element) -> Bool)?
    var storedAccessibilityRowProxyPolicy: (() -> (id: String, includes: Bool, model: AnyObject?))?
    public var accessibilityRowProxyPolicy: (() -> (id: String, includes: Bool, model: AnyObject?))? {
        get { storedAccessibilityRowProxyPolicy }
        set {
            var value = newValue
            swap(&value, &storedAccessibilityRowProxyPolicy)
            accessibilityGroupContext = nil
        }
    }
    weak var heldVirtualAccessibilityRowProxy: LoomAccessibilityElement?
    weak var heldVisibleAccessibilityRowProxy: LoomAccessibilityElement?
    var accessibilityElements: [ObjectIdentifier: LoomAccessibilityElement] = [:]
    var accessibilityGroupContext: LoomAccessibilityGroupContext?
    var reorder: LoomReorder?
    var revealSession: LoomSwipeSession? {
        didSet { noteRevealChange() }
    }
    var closingReveals: [LoomSwipeSession] = [] {
        didSet { noteRevealChange() }
    }
    public var onRevealChange: ((String?) -> Void)?
    private var revealedId: String?

    private func noteRevealChange() {
        guard let onRevealChange else { return }
        let id = (revealSession ?? closingReveals.last)?.element?.style.id
        guard id != revealedId else { return }
        revealedId = id
        onRevealChange(id)
    }
    var revealWheel = LoomSwipeWheel<LoomSwipeHeldEvent>()
    var swipeDrag: LoomSwipeDragSession?
    weak var revealWheelCandidate: Element?
    public var allowsRevealDirection: ((CGFloat) -> Bool)?
    public var requiresHorizontalRevealStart = false
    public var onClaimedRevealScroll: ((NSEvent) -> Void)?
    public var revealScrollInverted: (() -> Bool)?
    var revealSampleClock: () -> CFTimeInterval = { CACurrentMediaTime() }
    public var makeRevealIcon: LoomRevealIconFactory?

    private func flushingNow(_ body: () -> Void) {
        guard handling == 0, !updating, committed else { return body() }
        handling += 1
        body()
        handling -= 1
        if scheduled { update(force: false, offMainShaping: shapesOffMain) }
    }

    @discardableResult
    func stepSlider(_ e: Element, by delta: Int) -> Bool {
        guard e.kind == .stepSlider, isInteractive(e), let l = e.renderObject as? StepSliderLayer, let index = l.step(delta) else { return false }
        nativeChanged(e, .int(index))
        return true
    }

    func nativeChanged(_ e: Element, _ value: Value) {
        if e.kind == .searchField || e.kind == .keyEntry {
            flushingNow { applyNative(e, value) }
        } else {
            applyNative(e, value)
        }
    }

    private func applyNative(_ e: Element, _ value: Value) {
        if !e.style.secretField.isEmpty {
            performSecretEdit(e, value)
            return
        }
        if e.kind == .tokenField, case let .record(fields) = value, let removed = fields["removed"] {
            if let a = e.style.onRemove { runtime.perform(action: a, on: e, arguments: [removed]) }
            return
        }
        if e.kind == .codeField, case let .record(fields) = value, let code = fields["code"] {
            if e.style.binding != nil {
                runtime.writeBinding(e, code, newValue: value)
            } else if let a = e.style.onChange {
                runtime.perform(action: a, on: e, arguments: [value])
            }
            return
        }
        if e.kind == .textField, case let .record(fields) = value, let text = fields["text"] {
            if e.style.binding != nil {
                runtime.writeBinding(e, text, newValue: value)
            } else if let a = e.style.onChange {
                runtime.perform(action: a, on: e, arguments: [value])
            }
            return
        }
        if e.style.binding != nil {
            runtime.writeBinding(e, value)
            return
        }
        if let a = e.style.onChange {
            runtime.perform(action: a, on: e, arguments: [value])
            return
        }
        if e.kind == .toggle || e.kind == .segments, let a = e.style.onTap {
            runtime.perform(action: a, on: e, arguments: e.kind == .toggle ? tapPointArguments(e, nil) : [value])
            return
        }
        var p = e.parent
        while let x = p {
            if let a = x.style.onTap {
                runtime.perform(action: a, on: x, arguments: tapPointArguments(x, nil))
                return
            }
            p = x.parent
        }
    }

    @discardableResult
    public func handle(_ name: String, _ arguments: [Value] = [], directInput: Bool = false) -> Bool {
        handling += 1
        let handled = runtime.handle(name, arguments, directInput: directInput)
        handling -= 1
        if handled { updateNow() }
        return handled
    }

    private var retiringLazyRuntime = false
    private var lazyRowRetirementDepth = 0
    private var requiresMainThreadHostText = false
    private var deferredContextUpdates: [(context: LoomUIContext, document: Document?, binder: ((LoomView) -> Void)?)] = []
    private var drainingContextUpdates = false

    private func finishLazyRowRemovals(_ removed: [Element]) -> Bool {
        guard requiresMainThreadHostText else { return true }
        let runtime = runtime
        lazyRowRetirementDepth += 1
        runtime.finishLazyRowRemovals(removed)
        lazyRowRetirementDepth -= 1
        syncLazyRowHostTextPolicy()
        drainDeferredContextUpdates()
        return self.runtime === runtime
    }

    private func drainDeferredContextUpdates() {
        guard lazyRowRetirementDepth == 0, !drainingContextUpdates, !deferredContextUpdates.isEmpty else { return }
        drainingContextUpdates = true
        defer { drainingContextUpdates = false }
        while !deferredContextUpdates.isEmpty {
            let updates = deferredContextUpdates
            deferredContextUpdates = []
            for request in updates {
                update(context: request.context, document: request.document, bindLazyRowResources: request.binder)
            }
        }
    }

    private func syncLazyRowHostTextPolicy() {
        let required = runtime.hasLazyRowResources || retiringLazyRuntime || lazyRowRetirementDepth > 0
        guard requiresMainThreadHostText != required else { return }
        requiresMainThreadHostText = required
        textSystem.setRequiresMainThreadHostText(required)
        forgetWarmRanges()
    }

    private func canShapeInBackground(_ key: TextKey) -> Bool {
        !requiresMainThreadHostText || (key.host == nil && LoomHostText.id(key.spans) == nil)
    }

    @discardableResult
    public func bindLazyRowResources(to list: Element, prepare: @escaping (LoomLazyRowLifetime, Value) -> Void,
                                     retire: @escaping (LoomLazyRowLifetime) -> Void) -> Bool {
        guard !retiringLazyRuntime, trust == .app,
              runtime.bindLazyRowResources(to: list, prepare: prepare, retire: retire) else { return false }
        syncLazyRowHostTextPolicy()
        return true
    }

    public func reload(context: LoomUIContext, document: Document, bindLazyRowResources: ((LoomView) -> Void)? = nil) {
        guard runtime.document != document else {
            if Self.isReplacingAppearance { update(theme: context); applyPendingTheme(); updateNow() }
            return
        }
        let field = focusedFieldId
        let selection = field == nil ? nil : (window?.firstResponder as? NSText)?.selectedRange
        let first = firstScroll()
        let position = first.flatMap { scrollPosition(of: $0) }
        let offset = first?.scrollOffset
        let others = renderer.scrolls.values.compactMap { scroll -> (String, CGPoint)? in
            guard scroll !== first, !scroll.style.id.isEmpty, scroll.scrollOffset != .zero else { return nil }
            return (scroll.style.id, scroll.scrollOffset)
        }
        var strips: [(String, CGFloat)] = []
        runtime.root.forEachDescendant { strip in
            guard strip.kind == .hscroll, !strip.isPager, !strip.style.id.isEmpty, !strip.isInactiveAlternative else { return }
            let offset = strip.leadingScrollOffset(strip.scrollOffset.x)
            if offset != 0 { strips.append((strip.style.id, offset)) }
        }
        if let position { setScrollPosition(position, updateImmediately: false) }
        update(context: context, document: document, bindLazyRowResources: bindLazyRowResources)
        updateNow()
        if position != nil {
            setScrollPosition(nil)
        } else if let offset, let scroll = firstScroll() {
            self.scroll(scroll, byX: offset.x - scroll.scrollOffset.x)
            self.scroll(scroll, by: offset.y - scroll.scrollOffset.y)
        }
        for (id, offset) in others {
            guard let scroll = scrollElement(id: id) else { continue }
            self.scroll(scroll, byX: offset.x - scroll.scrollOffset.x)
            self.scroll(scroll, by: offset.y - scroll.scrollOffset.y)
        }
        for (id, offset) in strips {
            guard let strip = element(id: id), strip.kind == .hscroll else { continue }
            self.scroll(strip, byX: strip.leadingScrollOffset(offset) - strip.scrollOffset.x)
        }
        if let field, focusField(id: field), let selection, let editor = window?.firstResponder as? NSText,
           NSMaxRange(selection) <= editor.string.utf16.count { editor.selectedRange = selection }
    }

    public func update(context: LoomUIContext, document: Document? = nil) {
        update(context: context, document: document, bindLazyRowResources: nil)
    }

    public func update(context: LoomUIContext, document: Document?, bindLazyRowResources: ((LoomView) -> Void)?) {
        guard !runtime.isPreparingLazyRowResource, !retiringLazyRuntime else { return }
        if lazyRowRetirementDepth > 0 {
            deferredContextUpdates.append((context, document, bindLazyRowResources))
            return
        }
        if document == nil || document == runtime.document {
            if document != nil, !keepsTimers { runtime.cancelScheduledActions() }
            refresh(context: context)
            return
        }
        cancelReorder(revert: false)
        var state: [String: Value] = [:]
        let secrets = runtime.secretSlotNames
        for s in runtime.document.state where !secrets.contains(s.name) { if let v = runtime.value(of: s.name) { state[s.name] = v } }
        recycleNatives()
        nativeAppearSuppressed = true
        let retired = runtime
        if retired.hasLazyRowResources {
            retiringLazyRuntime = true
            retired.delegate = nil
            retired.endLazyRowResources(detach: { renderer.detach($0) })
            retired.stopSources()
            retiringLazyRuntime = false
            heldUpdate = nil
            heldPins = nil
            pendingHostTextLayout.removeAll()
        } else {
            retired.stopSources()
            renderer.detach(retired.root)
        }
        focus(nil)
        if let document, document != runtime.document { pendingReveal = nil }
        textMenu = context.textMenu
        copyText = context.copyText
        copyAttributedText = context.copyAttributedText
        installNativeKinds(context)
        renderer.glassFactory = context.makeGlass
        renderer.glassGroupFactory = context.makeGlassGroup
        makeNative = context.makeNativeControl
        previewNative = context.makeNativeControl != nil ? context.previewNativeControl : nil
        textSystem.measureNativeControl = context.makeNativeControl != nil ? context.measureNativeControl : nil
        retired.cancelPendingAwaits()
        if let document { LoomVectorRender.carryPreparation(from: retired.document.vectors, to: document.vectors) }
        runtime = LoomRuntime(document: document ?? retired.document, environment: ContextEnvironment(context), initialState: LoomAccessibilityDisplay.seeded(state, for: document ?? retired.document), lazy: context.virtualizesLists, libraries: context.libraries, trust: trust, maximumElements: context.maximumElements, profiler: context.profiler ?? retired.profiler, imageSizes: { [weak textSystem] name in textSystem?.naturalImageSize(name) })
        (runtime.environment as? ContextEnvironment)?.textSystem = textSystem
        hitTestDepthContainerID = runtime.document.meta["hitTestDepthContainer"]?.asString
        hitDepthOrder = LoomHitDepthOrder()
        textInteractionOccluderID = runtime.document.meta["textInteractionOccluder"]?.asString
        layoutEngine.fractionalFrames = runtime.document.meta["pixelSnap"] != nil
        renderer.fractionalFrames = layoutEngine.fractionalFrames
        retired.replacement = runtime
        forgetWarmRanges()
        runtime.delegate = self
        performPresentationUpdate {
            theme = context.theme
            if trust == .app { bindLazyRowResources?(self) }
            syncLazyRowHostTextPolicy()
            runtime.actionTimerClock = retired.actionTimerClock
            if playbackActive { runtime.activateSources() }
            syncShaderLibrary()
            if !plugins.isEmpty || !LoomPlugins.factories.isEmpty { attachPlugins() }
        }
    }

    public func install(libraries: LoomLibraries) {
        runtime.libraries = libraries
        updateNow()
    }

    private func installNativeKinds(_ context: LoomUIContext) {
        let hasMedia = media != nil || !childDocuments.isEmpty
        renderer.nativeKinds = (context.makeNativeControl != nil ? context.nativeControls : []).union(hasMedia ? [.media, .searchField, .tokenField] : [.searchField, .tokenField])
    }

    private func recycleNatives(keepingChildDocuments: Bool = false) {
        var kept: [ObjectIdentifier: LoomNativeControl] = [:]
        for (id, n) in natives {
            if keepingChildDocuments, n is LoomChildDocumentControl {
                kept[id] = n
            } else if n.view.superview === self, let e = renderer.controls[id], e.kind == .media {
                reusableMedia[e.style.image, default: []].append(n)
            } else {
                n.view.removeFromSuperview()
                retire(n)
            }
        }
        natives = kept
        clipOwners = [:]
        nativeStamps = [:]
        mediaRects = [:]
        hostSlots = [:]
        followFast.removeAll()
    }

    private func refresh(context: LoomUIContext) {
        let restored = focused.flatMap { holdsFirstResponder(for: $0) ? $0 : nil }
        if let r = reorder, r.landing { landReorder(r, emit: true) } else { cancelReorder(revert: true) }
        recycleNatives(keepingChildDocuments: true)
        installNativeKinds(context)
        renderer.glassFactory = context.makeGlass
        renderer.glassGroupFactory = context.makeGlassGroup
        makeNative = context.makeNativeControl
        previewNative = context.makeNativeControl != nil ? context.previewNativeControl : nil
        textSystem.measureNativeControl = context.makeNativeControl != nil ? context.measureNativeControl : nil
        textMenu = context.textMenu
        copyText = context.copyText
        copyAttributedText = context.copyAttributedText
        let environment = ContextEnvironment(context)
        environment.textSystem = textSystem
        runtime.environment = environment
        runtime.adopt(libraries: context.libraries)
        runtime.refreshEnvironment()
        runtime.invalidateAllLayout()
        syncShaderLibrary()
        themeStats.contextRefreshes += 1
        setTheme(context.theme, force: true, rebuilds: true)
        guard let e = focused else { return }
        if e === restored { _ = takeFirstResponder(for: e) }
        if !focusRing.isHidden { drawFocusRing(around: e) }
    }

    func syncShaderLibrary() {
        let shaders = LoomShaderCode.shaders(in: runtime.document.meta)
        if shaders.isEmpty || trust != .app || !LoomShaders.isAvailable {
            renderer.shaderLibrary = nil
        } else {
            renderer.shaderLibrary = LoomShaders.library(for: runtime.document.meta, shaders: shaders) { [weak self] in
                guard let self else { return }
                self.renderer.detach(self.runtime.root)
                self.update(force: true)
            }
        }
    }

    public init(document: Document, theme: LoomTheme = .light, environment: LoomEnvironment? = nil, initialState: [String: Value] = [:], frame: NSRect = .zero, native: LoomUIContext? = nil, images: LoomImageSource? = nil, models: LoomModelAssetSource? = nil, media: LoomNativeControlFactory? = nil, layers: LoomHostedLayerFactory? = nil, trust: LoomTrust = .untrusted, startsSources: Bool = true, rendersInitially: Bool = true, hostTextRegistry: LoomHostText? = nil, usesContextInk: Bool = false) {
        contextInk = usesContextInk && trust == .app ? LoomContextInk.DisplayList() : nil
        #if DEBUG
        _ = LoomMainStall.installed
        if let appearance = native?.liveAppearance {
            liveTheme = appearance.theme
            baseLiveTheme = theme
        }
        let theme = liveTheme?(theme) ?? theme
        #endif
        _ = LoomView.installScrollLibrary
        _ = LoomHaptics.installed
        _ = LoomView.installEffectsLibrary
        let tokens = LoomDocumentTokenState(document: document, initialState: initialState)
        let tokenTheme = theme.applyingDocumentTokens(document.meta, state: tokens.value)
        self.tokenBase = LoomTheme.usesDocumentTokens(document.meta) ? theme : nil
        self.tokens = tokens
        self.appliedTheme = tokenTheme
        self.images = images
        self.models = models
        storedTrust = trust
        let usesScreenScale = (native != nil || images != nil) && (theme.images == nil || theme.imageScale != nil)
        let pipeline = LoomPipeline(document: document, theme: tokenTheme, renderer: Renderer(theme: tokenTheme, root: content), trust: trust, images: images, hostedLayers: layers,
                                    hostTextRegistry: hostTextRegistry, fractionalFrames: contextInk != nil,
                                    scale: usesScreenScale ? NSScreen.main?.backingScaleFactor ?? 2 : nil, pagers: false)
        self.pipeline = pipeline
        self.textSystem = pipeline.textSystem
        self.layoutEngine = pipeline.layoutEngine
        self.renderer = pipeline.renderer
        let initialRuntime = LoomRuntime(document: document, environment: environment, initialState: LoomAccessibilityDisplay.seeded(initialState, for: document), lazy: native?.virtualizesLists ?? true, libraries: native?.libraries ?? .standard, trust: trust, maximumElements: native?.maximumElements ?? LoomRuntimeLimits.elements, profiler: native?.profiler, imageSizes: { [weak textSystem = pipeline.textSystem] name in textSystem?.naturalImageSize(name) })
        storedRuntime = initialRuntime
        self.hitTestDepthContainerID = document.meta["hitTestDepthContainer"]?.asString
        self.textInteractionOccluderID = document.meta["textInteractionOccluder"]?.asString
        self.publishedRuntime = initialRuntime
        if let environment = environment as? ContextEnvironment {
            environment.theme = tokenTheme
            environment.textSystem = pipeline.textSystem
        }
        self.startsWithColdTextCache = pipeline.textSystem.sharedBoxes?.count == 0
        pipeline.renderer.pagers = initialRuntime.hasPagers
        pipeline.layoutEngine.holdsHiddenPages = initialRuntime.hasPagers && !initialRuntime.hasGeometryBindings
        super.init(frame: frame)
        LoomAccessibilityDisplay.adopt(initialRuntime)
        registerLayoutDirection()
        refreshTooltipDocument()
        renderer.hostView = self
        renderer.onMediaPlaybackEvent = { [weak self] element, event in self?.mediaPlaybackEvent(element, event) }
        textSystem.onHostLayoutInvalidated = { [weak self] e in
            guard let self else { return }
            self.pendingHostTextLayout[ObjectIdentifier(e)] = e
            self.loomRuntimeNeedsFlush(self.runtime)
        }
        renderer.glassFactory = native?.makeGlass
        renderer.glassGroupFactory = native?.makeGlassGroup
        renderer.onInlineMedia = { [weak self] in self?.scheduleInlinePlayback() }
        renderer.onPagerSettled = { [weak self] e in self?.pagerSettled(e) }
        renderer.raisedHost = { [weak self] in self?.raisedLayerHost().content }
        renderer.loweredHost = { [weak self] in self?.raisedLayerHost(below: true).content }
        renderer.scrollRaisedHost = { [weak self] in self?.scrollRaisedLayerHost($0) }
        textMenu = native?.textMenu
        copyText = native?.copyText
        copyAttributedText = native?.copyAttributedText
        if let native = native, native.makeNativeControl != nil {
            renderer.nativeKinds = native.nativeControls.union([.searchField, .tokenField])
            makeNative = native.makeNativeControl
            previewNative = native.previewNativeControl
            textSystem.measureNativeControl = native.measureNativeControl
        }
        if let media {
            self.media = media
            renderer.nativeKinds.insert(.media)
        }
        wantsLayer = true
        if contextInk == nil {
            layerUsesCoreImageFilters = true
            layerContentsRedrawPolicy = .never
        }
        Renderer.prepareContentLayer(content)
        content.backgroundColor = appliedTheme.colorOrNil(.token(backgroundToken))
        if contextInk == nil { layer?.addSublayer(content) }
        runtime.delegate = self
        if let margin = document.meta["lazyMargin"]?.asDouble, margin.isFinite, margin >= 0 { lazyMargin = CGFloat(margin) }
        if let margin = document.meta["lazyGridMargin"]?.asDouble, margin.isFinite, margin >= 0 { lazyGridMargin = CGFloat(margin) }
        syncShaderLibrary()
        if !LoomPlugins.factories.isEmpty { attachPlugins() }
        if native?.usesFrameTimers == true {
            runtime.actionTimerClock = { [weak self] _, interval, fire in
                if self?.keepsTimers == true { return nil }
                var elapsed = 0.0
                return self?.loomFrames(maxFps: min(30, max(1, 1 / interval))) { dt in
                    elapsed += dt
                    if elapsed + 0.001 >= interval {
                        elapsed = elapsed < interval ? 0 : elapsed.truncatingRemainder(dividingBy: interval)
                        fire()
                    }
                }
            }
        }
        if startsSources { runtime.activateSources() }
        #if DEBUG
        liveAppearance = native?.liveAppearance?.observe { [weak self] in
            guard let self, let base = self.baseLiveTheme else { return }
            self.runtime.refreshEnvironment()
            self.theme = base
        }
        #endif
        if rendersInitially { update(force: true) }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let caretObserver { NotificationCenter.default.removeObserver(caretObserver) }
        if let windowInputMonitor { NSEvent.removeMonitor(windowInputMonitor) }
        if keepsTimers {
            let kept = runtime
            if Thread.isMainThread { kept.cancelScheduledActions() } else { DispatchQueue.main.async { kept.cancelScheduledActions() } }
        }
        if renderLayerHost != nil {
            let content = content
            if Thread.isMainThread {
                content.removeFromSuperlayer()
            } else {
                DispatchQueue.main.async { content.removeFromSuperlayer() }
            }
        }
        imageReleaseTimer?.invalidate()
        visibleRects.removeObservers()
        DispatchQueue.main.async { TextRasterizer.shared.removeOrphans() }
        if let placed = pendingReveal?.takePlacementCompletion() {
            if Thread.isMainThread { placed() } else { DispatchQueue.main.async(execute: placed) }
        }
        guard textSystem.requiresMainThreadHostText else { return }
        let runtime = runtime
        let renderer = renderer
        let teardown = {
            if runtime.endLazyRowResources(detach: { renderer.detach($0) }) {
                runtime.delegate = nil
                runtime.stopSources()
            }
        }
        if Thread.isMainThread {
            teardown()
        } else {
            DispatchQueue.main.async(execute: teardown)
        }
    }

    public func startSources() {
        runtime.activateSources()
    }

    public func cancelPendingAwaits() {
        runtime.cancelPendingAwaits()
    }

    public func publish(_ name: String, _ value: Value) {
        if Thread.isMainThread {
            runtime.set(name, value)
        } else {
            LoomView.runtimeLock.lock()
            let current = publishedRuntime
            LoomView.runtimeLock.unlock()
            current.publish(name, value)
        }
    }

    public override var isFlipped: Bool { true }

    public override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        guard raisedView != nil, subview !== raisedView, subview !== reorder?.lift?.host else { return }
        if let child = subview.layer, (layer as? LoomRootLayer)?.isPinned(child) == true { return }
        raiseAboveNatives()
    }

    public override func makeBackingLayer() -> CALayer {
        if contextInk != nil { return super.makeBackingLayer() }
        return LoomRootLayer()
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let contextInk, let context = NSGraphicsContext.current?.cgContext else { return }
        contextInk.draw(in: context, dirtyRect: dirtyRect)
        contextualPaint?.draw(in: context, dirtyRect: dirtyRect)
    }

    public var onWindowWillChange: ((NSWindow?) -> Void)?
    public var onWindowChange: ((LoomWindowChange) -> Void)?
    weak var anchoredPopover: LoomModalView?
    public var onHostLayout: (() -> Void)?
    public var onHostHide: (() -> Void)?
    public var onHostAppearanceChange: (() -> Void)?
    public var onHostUnhide: (() -> Void)?
    public var onHostScrollWheel: ((NSEvent) -> Bool)?
    public var onUnconsumedScrollWheel: ((NSEvent) -> Bool)?
    public var onHostMagnify: ((NSEvent) -> Bool)?
    public var onHostPointerMove: ((CGPoint?) -> Void)?
    public var onVisibleRectChange: ((CGRect) -> Void)? {
        didSet { observeVisibleRect() }
    }
    private var visibleRects = LoomVisibleRectObservation()

    private func observeVisibleRect() {
        let center = NotificationCenter.default
        guard visibleRects.restart(attached: window != nil, hasCallback: onVisibleRectChange != nil) else { return }
        let report: (Notification) -> Void = { [weak self] _ in self?.reportVisibleRect() }
        visibleRects.observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: self, queue: nil, using: report))
        var ancestor = superview
        while let view = ancestor {
            visibleRects.observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: nil, using: report))
            if let clip = view as? NSClipView {
                clip.postsBoundsChangedNotifications = true
                visibleRects.observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil, using: report))
            }
            ancestor = view.superview
        }
        reportVisibleRect()
    }

    private func reportVisibleRect() {
        guard let callback = onVisibleRectChange, window != nil else { return }
        let rect = visibleRect
        if visibleRects.update(rect) { callback(rect) }
    }

    public var usesAppKitAccessibility = false
    public var hostAccessibilityChildren: ((() -> [Any]?) -> [Any]?)?
    public var hostAccessibilityParent: ((() -> Any?) -> Any?)?
    public var hostAccessibilityIsElement: (() -> Bool)?
    public var hostAccessibilityActions: [Selector: () -> Bool] = [:]
    public var hostAccessibilityHitTest: ((NSPoint, () -> Any?) -> Any?)?
    public var accessibilityHitFallback: ((NSPoint) -> Any?)?

    public override func layout() {
        super.layout()
        onHostLayout?()
    }

    weak var scaleController: LoomWindowScale?

    func prepareScale(_ metrics: LoomInterfaceScale) -> Bool {
        let changed = renderer.interfaceScale != metrics.factor
        if changed { layerScroll?.stopGlide(touching: true, reason: "scale") }
        renderer.interfaceScale = metrics.factor
        layoutEngine.interfaceScale = metrics.factor
        let raster = pipeline.setScale(metrics.density, root: runtime.root)
        guard raster || changed else { return false }
        if !raster { runtime.root.invalidateSubtreeLayout() }
        if runtime.readsImageSizes { runtime.refreshEnvironment() }
        return true
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let space = LoomRasterSpace.of(window)
        let respaces = space !== renderer.space
        renderer.space = space
        let rescales = window.map { prepareScale((scaleController ?? .shared).metrics(for: $0)) } ?? false
        if rescales { update(force: true) }
        if respaces { renderer.respace(runtime.root) }
        if rescales { notifyThemeListeners() }
        if let window { onWindowChange?(.backingProperties(window)) }
    }

    @_spi(LoomTools) public func setDeveloperRasterScale(_ factor: CGFloat?) {
        let scale = factor ?? window.map { LoomWindowScale.shared.metrics(for: $0).density } ?? 2
        guard pipeline.setScale(scale, root: runtime.root) else { return }
        if runtime.readsImageSizes { runtime.refreshEnvironment() }
        update(force: true)
        notifyThemeListeners()
    }

    @_spi(LoomTools) public func renderDeveloperFrame() {
        update(force: true)
    }

    public func adoptBacking(of window: NSWindow?) {
        guard !committed, let window = window ?? NSApp?.keyWindow ?? NSApp?.mainWindow else { return }
        _ = prepareScale(LoomWindowScale.shared.metrics(for: window))
        renderer.space = LoomRasterSpace.of(window)
    }

    private var liveResizing = false
    private var resizedWidthDuringLiveResize = false
    private var frameSizeUpdateRequiresForce = false
    public var onFrameSizeChange: ((_ previous: NSSize, _ current: NSSize) -> Void)?
    public var onLiveResize: ((LoomLiveResizeEvent) -> Void)?
    public var isLiveResizing: Bool { liveResizing || inLiveResize || window?.inLiveResize == true }

    public override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        liveResizing = true
        renderer.liveResizing = true
        resizedWidthDuringLiveResize = false
        layoutEngine.visibleResizeOnly = true
        layoutEngine.resizeMargin = max(250, renderer.createMargin + 50)
        textSystem.setLiveResizing(true)
        onLiveResize?(.began)
    }

    public override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        endLiveResizeState(relayout: true)
        onLiveResize?(.ended)
    }

    package func deferOffscreenRows() {
        let scrolls = runtime.lazyForEaches.compactMap { fe -> ScrollLayer? in
            var node = fe.layoutParent
            while let e = node, e.kind != .scroll { node = e.layoutParent }
            return node?.renderObject as? ScrollLayer
        }
        if scrolls.allSatisfy({ $0.glideTrack == nil && $0.revealFrom == nil && $0.activeTrail == nil && !$0.hasResiduals }) {
            layoutEngine.visibleReflowOnly = true
        } else {
            settleOffscreenRows()
        }
    }

    func settleOffscreenRows() {
        guard layoutEngine.visibleReflowOnly else { return }
        layoutEngine.visibleReflowOnly = false
        if layoutEngine.takeDeferredResize(), committed { update(force: true) }
    }

    private func endLiveResizeState(relayout: Bool) {
        layoutEngine.visibleReflowOnly = false
        liveResizing = false
        renderer.liveResizing = false
        layoutEngine.visibleResizeOnly = false
        textSystem.setLiveResizing(false)
        let hadDeferred = layoutEngine.takeDeferredResize()
        if resizedWidthDuringLiveResize {
            resizedWidthDuringLiveResize = false
            textSystem.forgetWidths()
            textSystem.dropSizedBoxes()
            forgetWarmRanges()
        }
        guard relayout else { return }
        if hadDeferred, committed {
            update(force: true)
        } else {
            if hasTooltips { syncTooltips() }
            schedulePrefetch()
        }
    }

    public override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        anchoredPopover?.refreshAnchor(settled: false)
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let previous = frame.size
        if isLiveResizing {
            layoutEngine.visibleResizeOnly = true
            layoutEngine.resizeMargin = max(250, renderer.createMargin + 50)
        }
        if newSize.width != previous.width {
            if isLiveResizing {
                if !resizedWidthDuringLiveResize {
                    resizedWidthDuringLiveResize = true
                    textSystem.setLiveResizing(true)
                }
            } else if !keepsLayoutOnResize {
                textSystem.forgetWidths()
                textSystem.dropSizedBoxes()
                forgetWarmRanges()
            }
        }
        super.setFrameSize(newSize)
        if newSize != previous {
            if renderer.screenWallpapers.count > 0 {
                for e in renderer.screenWallpapers.allObjects {
                    e.dirty.insert(.paint)
                    e.uniformPaint = false
                    var p: Element? = e
                    while let x = p { x.touched = true; p = x.parent }
                }
            }
            let meta = runtime.document.meta
            if let slot = meta["widthState"]?.asString {
                runtime.set(slot, .int(Int(newSize.width)))
            }
            if let slot = meta["heightState"]?.asString {
                runtime.set(slot, .int(Int(newSize.height)))
            }
            frameSizeUpdateRequiresForce = frameSizeUpdateRequiresForce || !keepsLayoutOnResize || !committed
            let passes = renderPasses
            onFrameSizeChange?(previous, newSize)
            if onFrameSizeChange == nil || renderPasses == passes {
                update(force: false)
            }
            frameSizeUpdateRequiresForce = false
            frameClock?.refresh()
        }
    }

    private static func undrawnContainers(_ moved: [Element]) -> [Element]? {
        let undrawn = moved.allSatisfy { e in
            e.renderObject == nil && (e.kind.isTransparent || e.kind == .zstack || e.kind == .vstack || e.kind == .hstack)
        }
        return undrawn ? moved : nil
    }

    private func invalidateThemedText(_ root: Element, identity: Int) {
        LoomPipeline.invalidateThemedText(root, identity: identity)
    }

    private func settleMotionMarks(_ changed: [Element]) {
        for e in changed {
            var p = e.parent
            while let x = p, x.touched {
                x.touched = false
                p = x.parent
            }
        }
    }

    private func invalidateLayout(_ e: Element) {
        LoomPipeline.touchSubtree(e)
    }

    private func invalidateTrustDependentText() -> Bool {
        var changed = false
        func invalidate(_ e: Element) {
            guard e.kind == .text, e.style.counter.isEmpty else { return }
            if LoomHostText.id(e.style.spans) == nil {
                guard let layer = e.renderObject as? TextLayer,
                      TextRasterizer.tallBitmap(size: layer.bounds.size, scale: layer.contentsScale) != nil else { return }
                e.dirty.insert(.paint)
            }
            e.invalidateLayout()
            e.dirty.insert(.layout)
            changed = true
        }
        invalidate(runtime.root)
        runtime.root.forEachDescendant(invalidate)
        return changed
    }

    public func setSecretText(_ text: String?, for name: String) {
        let isShown = LoomSecretText.change(name, in: runtime.root, stored: textSystem.setSecretText(text, for: name)) {
            pendingHostTextLayout[ObjectIdentifier($0)] = $0
        }
        if isShown { loomRuntimeNeedsFlush(runtime) }
    }

    public func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        onEmit?(name, args)
    }

    public func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {
        let center = NotificationCenter.default
        let name = NSWindow.willCloseNotification
        center.removeObserver(self, name: name, object: nil)
        center.addObserver(self, selector: #selector(timerWindowWillClose(_:)), name: name, object: nil)
    }

    @objc private func timerWindowWillClose(_ notification: Notification) {
        if let closing = notification.object as? NSWindow, closing === window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
            if !keepsTimers { runtime.cancelScheduledActions() }
        }
    }

    public func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {
        guard !scheduled else { return }
        scheduled = true
        guard committed else { return }
        guard handling == 0 else { return }
        scheduleFlush()
    }

    private func scheduleFlush() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.scheduled else { return }
            self.update(force: false, offMainShaping: self.shapesOffMain)
        }
    }

    public var shapesOffMain = true
    private var shapingInFlight = false
    private var heldUpdate: UpdateResult?
    private var heldPins: [LoomScrollPin]?
    private(set) var committed = false
    private static var shapingQueue: DispatchQueue { LoomPipeline.shapingQueue }

    public var hasPendingUpdate: Bool {
        scheduled || shapingInFlight || heldUpdate != nil || runtime.hasPendingChanges || runtime.hasPendingLazyRowRemovals
    }

    private func completeHeldUpdate() {
        if heldUpdate != nil || (committed && runtime.hasPendingChanges) { update(force: false) }
    }

    private struct RasterGuess {
        let key: TextKey
        let width: CGFloat
        let color: CGColor
        let size: CGSize
        let padW: CGFloat?
        let padH: CGFloat?
        let scale: CGFloat
        let inset: Insets
        let align: Align
        let space: CGColorSpace
    }

    private func shapeOffMain(_ result: UpdateResult) -> Bool {
        guard committed, window != nil else { return false }
        if shapingInFlight {
            heldUpdate = result
            return true
        }
        var jobs: [(key: TextKey, widths: [CGFloat])] = []
        var guesses: [RasterGuess] = []
        func collect(_ e: Element) {
            guard e.touched, !e.style.hidden else { return }
            if e.kind == .text, e.style.counter.isEmpty, let k = textSystem.needsShaping(e), canShapeInBackground(k) {
                let old = e.textLayout as? TextBox
                var widths = textSystem.learnedWidths(e.node)
                if let w = old?.width, w < .greatestFiniteMagnitude, !widths.contains(w) { widths.append(w) }
                if !textSystem.isCached(k, width: old?.width ?? .greatestFiniteMagnitude) { jobs.append((k, widths)) }
                if let old, let layer = e.renderObject as? TextLayer, let spec = layer.speculation() {
                    let inset = e.style.padding
                    let b = spec.size
                    guesses.append(RasterGuess(key: k, width: old.width, color: appliedTheme.color(e.effectiveForeground, default: "text"), size: b,
                                               padW: abs(b.width - old.size.width - inset.horizontal) < 0.001 ? inset.horizontal : nil,
                                               padH: abs(b.height - old.size.height - inset.vertical) < 0.001 ? inset.vertical : nil,
                                               scale: spec.scale, inset: inset, align: e.style.textAlign, space: spec.space))
                }
            }
            (e.isPager ? layoutEngine.pagesToShape(in: e) : e.children).forEach(collect)
        }
        layoutEngine.holdHiddenPages(runtime.root)
        collect(runtime.root)
        guard !jobs.isEmpty else { return false }
        heldUpdate = result
        shapingInFlight = true
        let text = textSystem
        let generation = text.currentGeneration
        LoomView.shapingQueue.async { [weak self] in
            text.warm(jobs, generation: generation)
            var images: [(key: TextRasterizer.Key, image: CGImage, box: TextBox)] = []
            for g in guesses {
                guard let box = text.cachedBox(g.key, width: g.width, generation: generation), box.spoilers.isEmpty, box.emojis.isEmpty, !box.rastersOnMain, !TextLayer.drawsLive(box, color: g.color, space: g.space) else { continue }
                let size = CGSize(width: g.padW.map { box.size.width + $0 } ?? g.size.width, height: g.padH.map { box.size.height + $0 } ?? g.size.height)
                let plan = TextRasterizer.plan(box, color: g.color, size: size, scale: g.scale, inset: g.inset, align: g.align, space: g.space)
                guard let image = TextRasterizer.raster(plan, box: box, color: g.color, scale: g.scale) else { continue }
                images.append((plan.key, image, box))
            }
            DispatchQueue.main.async {
                for i in images { TextRasterizer.shared.store(i.key, i.image, box: i.box) }
                guard let self else { return }
                self.shapingInFlight = false
                if self.heldUpdate != nil || self.runtime.hasPendingChanges { self.update(force: false) }
            }
        }
        return true
    }

    public func updateNow() { update(force: !committed) }

    package func updateIfPending() {
        guard runtime.hasPendingChanges || heldUpdate != nil || !committed else { return }
        updateNow()
    }

    public func updateNow(movingRows duration: Double) {
        guard committed, duration > 0 else {
            updateNow()
            return
        }
        rowMotion = duration
        renderer.lingeringMotions.removeAll()
        renderer.resetMotionReference()
        renderer.quietAppears = true
        update(force: false, animation: duration, curve: nil)
        renderer.quietAppears = false
        let start = CACurrentMediaTime()
        let curve = LoomCurve(kind: .timing("easeOut"), duration: duration, delay: 0)
        for (list, origin) in renderer.rowMotionOrigins {
            renderer.lingeringMotions[list] = LoomRowMotionLinger(origin: origin, start: start, end: start + duration, curve: curve)
        }
        renderer.rowMotionOrigins.removeAll()
        renderer.dropPendingGhosts()
        renderer.applyGhostClips(for: duration)
        rowMotion = nil
    }

    public func updateNow(quietAppears: Bool) {
        guard quietAppears, committed else {
            updateNow()
            return
        }
        let wasQuiet = renderer.quietAppears
        renderer.quietAppears = true
        updateNow()
        renderer.quietAppears = wasQuiet
    }

    public func updateNow(preservingScrollOffsetOf scroll: Element) {
        scrollOffsetsToPreserve.insert(ObjectIdentifier(scroll))
        updateNow()
    }

    func updateForMinimalReveal() {
        if !committed || hasPendingUpdate { updateNow() }
    }

    func updateForReorder(animation: Double, curve: LoomCurve?) { update(force: false, animation: animation, curve: curve) }

    private func flushRuntime() -> UpdateResult {
        let result = runtime.flush()
        if !result.removed.isEmpty, let focused, !isAttached(focused) { focus(nil) }
        return result
    }

    func update(force requestedForce: Bool, animation reorderAnimation: Double? = nil, curve: LoomCurve? = nil, offMainShaping: Bool = false) {
        guard !runtime.isPreparingLazyRowResource, !retiringLazyRuntime else { return }
        let force = requestedForce || frameSizeUpdateRequiresForce || renderer.rescaling
        frameSizeUpdateRequiresForce = false
        if presentationUpdate != nil {
            presentationUpdate?.renders = true
            if force { presentationUpdate?.force = true }
            return
        }
        listScrollWindow = nil
        accessibilityGroupContext = nil
        scheduled = false
        if let contextInk {
            updateContextInk(contextInk, force: force)
            return
        }
        if !updating, tokens.isStale(in: runtime) {
            applyTheme(tokenBase ?? appliedTheme)
        }
        let first = !committed
        let wasUpdating = updating
        defer { if !wasUpdating, !scrollRequests.isEmpty { performScrollRequests() } }
        defer { if !wasUpdating, lazyAppearances?.enabled != false { flushLazyAppearances() } }
        defer { if !wasUpdating, !LoomFlights.pending.isEmpty || !LoomFlights.landings.isEmpty { flushFlights() } }
        updating = true
        defer {
            updating = wasUpdating
            if renderer.tracksHostedGlass { renderer.hostedGlassChecked = nil }
            if renderer.hasPlayableMedia || renderer.parkedHostedGlass.count > 0 { scheduleInlinePlayback() }
        }
        let t0 = CACurrentMediaTime()
        let preservedOffsets = scrollOffsetsToPreserve
        scrollOffsetsToPreserve.removeAll(keepingCapacity: true)
        traceGlideUpdate("begin")
        let resumes = suspendNavigations()
        let pins = heldPins?.compactMap { heldPin in
            guard !preservedOffsets.contains(ObjectIdentifier(heldPin.scroll)) else { return nil }
            var pin = heldPin
            pin.offset = pin.scroll.scrollOffset.y
            return pin
        } ?? capturePins(excluding: preservedOffsets)
        heldPins = nil
        let motion = rowMotion.map { captureRowMotion(duration: $0) } ?? []
        let counts = pins.isEmpty ? [] : runtime.lazyForEaches.map { ($0, $0.rowCount) }
        let revealLists: [(Element, UInt32)]?
        if pendingReveal?.isMinimal == true {
            revealLists = runtime.lazyForEaches.map { ($0, $0.styleStamp) }
        } else {
            revealLists = nil
        }
        let listGeneration = runtime.lazyListGeneration
        let settled = !runtime.root.touched && heldUpdate == nil
        var result = flushRuntime()
        if let e = colorPickerTracking, e.style.disabled || (runtime.hasBusy && e.isInBusySubtree) {
            (e.renderObject as? ColorPickerLayer)?.cancelTracking()
        }
        if let revealLists, reorderAnimation != nil || runtime.lazyListGeneration != listGeneration || revealLists.contains(where: { $0.0.styleStamp != $0.1 }) {
            recheckPendingMinimalReveal()
        }
        if let held = heldUpdate {
            heldUpdate = nil
            var merged = held
            merged.merge(result)
            result = merged
        }
        if runtime.mergeLazyRowRemovals(into: &result.removed) { result.needsLayout = true }
        if revealsHeldLayouts {
            revealsHeldLayouts = false
            result.needsLayout = true
        }
        let textsAlone = !force && !offMainShaping && pendingHostTextLayout.isEmpty && result.repaintsText
        if !pendingHostTextLayout.isEmpty {
            for e in pendingHostTextLayout.values {
                e.invalidateLayout()
                e.dirty.insert(.layout)
            }
            pendingHostTextLayout.removeAll(keepingCapacity: true)
            result.needsLayout = true
        }
        if offMainShaping, !force, result.needsLayout, shapeOffMain(result) {
            heldPins = pins
            scrollOffsetsToPreserve.formUnion(preservedOffsets)
            return
        }
        let insetsChanged = applyScrollInsets()
        let t1 = CACurrentMediaTime()
        let size = bounds.size
        let contentFrame = CGRect(origin: .zero, size: size)
        let contentResized = content.frame != contentFrame
        var removed = result.removed
        let movedRows = Set(result.lazyRowMoves.compactMap { $0.row.map(ObjectIdentifier.init) })
        let listMoves = captureListMoves(result.lazyRowMoves)
        layoutEngine.rowsResized = false
        let scope = LoomUpdateScope(isForced: force, isResized: contentResized, insetsChanged: insetsChanged)
        let resizesRootAlone = scope.onlyResizes && committed && !requestedForce && !renderer.rescaling && result.isEmpty
            && pins.isEmpty && motion.isEmpty && reorderAnimation == nil && curve == nil && !runtime.hasGeometryBindings
            && !layoutEngine.hasDeferredResize && renderer.presentations.isEmpty && renderer.screenWallpapers.count == 0
            && natives.values.allSatisfy { $0.view.autoresizingMask.isEmpty || $0.view.superview?.autoresizesSubviews == false }
        if scope.laysOut(result) {
            if textsAlone || resizesRootAlone { layoutEngine.recordMoves() }
            realizeRevealedRows()
            if committed, !force, !contentResized, reorderAnimation == nil, result.animation == 0, motion.isEmpty { removed += releaseOutdatedRows() }
            layoutShapingInParallel(CGSize(width: size.width, height: size.height))
            applyPins(pins, keep: true, excluding: movedRows)
            applyHeldPosition()
            if !motion.isEmpty { renderer.rowMotionOrigins = rowMotionBlocks(motion) }
            removed += settleLazyRows(excludingAnchors: preservedOffsets)
            settleAnchors.removeAll()
            runtime.endInsertions()
            if heldPosition != nil { rebaseHeldPosition() }
            if !heldScrolls.isEmpty { rebaseHeldScrolls() }
        }
        runtime.mergeLazyRowRemovals(into: &removed)
        if runtime.hasGeometryBindings {
            var passes = 0
            while passes < 2, publishSettlingGeometry() {
                passes += 1
                let again = flushRuntime()
                scheduled = runtime.hasPendingChanges
                result.merge(again)
                removed += again.removed
                if again.needsLayout {
                    layoutShapingInParallel(CGSize(width: size.width, height: size.height))
                    applyPins(pins, keep: true, excluding: movedRows)
                    applyHeldPosition()
                    removed += settleLazyRows(excludingAnchors: preservedOffsets)
                    settleAnchors.removeAll()
                    runtime.endInsertions()
                    if heldPosition != nil { rebaseHeldPosition() }
                    if !heldScrolls.isEmpty { rebaseHeldScrolls() }
                }
                runtime.mergeLazyRowRemovals(into: &removed)
            }
        }
        renderer.liveResizing = isLiveResizing
        if renderer.suppressesLayoutAnimations {
            result.animation = 0
            result.animationCurve = nil
            if renderer.rescaling, let slider = dragging, let track = sliderTrack, let window {
                let center = convert(window.convertPoint(fromScreen: track.start), from: nil)
                anchorDuringScale(slider, at: center.y)
            }
        }
        let moved = textsAlone ? layoutEngine.takeMoves() : nil
        let resizedContainers = resizesRootAlone && !layoutEngine.hasDeferredResize ? layoutEngine.takeMoves(keepingOrigins: true).flatMap(LoomView.undrawnContainers) : nil
        recordShifts(pins)
        defer {
            renderer.clearRowShifts()
            renderer.contentResiduals.removeAll(keepingCapacity: true)
        }
        let t2 = CACurrentMediaTime()
        let change = LoomUpdateChange(result, isForced: force, rowsChanged: layoutEngine.rowsResized || counts.contains { $0.0.rowCount != $0.1 }, fieldsChanged: fieldHeightsChanged(),
                                      holdsStill: renderer.suppressesLayoutAnimations, requested: reorderAnimation, structuralDuration: structuralAnimation)
        let structural = change.isStructural, animation = change.duration
        let crossfades = animation > 0 && tracksListMoveRows && reorder == nil ? listMoveCrossfades(listMoves) : []
        retireListMoveNatives(crossfades)
        let liftsMoves = animation > 0 && !crossfadesListMoves && listMoveBackdrop != nil && !result.lazyRowMoves.isEmpty
        let groupsControls = liftsMoves || !natives.isEmpty
        if !natives.isEmpty { LoomLayerTransaction.joinRunLoopCommit() }
        if groupsControls { CATransaction.begin() }
        renderer.slideCurve = renderer.suppressesLayoutAnimations ? nil : curve
        for r in resumes { renderer.setPinOffset(ObjectIdentifier(r.scroll), r.paused.destination) }
        let textsPlaced = moved != nil && !insetsChanged && !contentResized && !layoutEngine.hasDeferredResize
        let drawing = LoomUpdateDrawing(scope: scope, change: change, needsLayout: result.needsLayout, removesRows: !removed.isEmpty, hasCurve: curve != nil)
        if let resizedContainers {
            renderer.resizeRoot(contentFrame)
            settleMotionMarks(resizedContainers)
            for e in resizedContainers { e.touched = false }
        } else if drawing.walksTree(textsPlaced: textsPlaced) || !renderer.renderMotion(result.changed, root: runtime.root, moved: textsPlaced ? moved : nil) {
            #if DEBUG || LOOM_DIAGNOSTICS
            if let trace = runtime.diagnostics?.onRender {
                for reason in drawing.reasons(changesElements: !result.changed.isEmpty) { trace(reason.rawValue) }
            }
            #endif
            renderer.holdsRowPlacement = (heldPositionMoved && !heldScrollsMoveRows) || suppressesRowMotion
            renderer.render(runtime.root, removed: removed, animation: animation, explicit: reorderAnimation == nil && result.animation > 0, flushCurve: reorderAnimation == nil ? result.animationCurve : nil,
                            rootFrame: contentResized ? contentFrame : nil, crossfades: crossfades)
            renderer.holdsRowPlacement = false
            heldPositionMoved = false
        } else if settled {
            settleMotionMarks(result.changed)
            if textsPlaced, let moved { settleMotionMarks(moved) }
            LoomShaders.refreshElementInputs(after: renderer)
        }
        if heldScrollsMoveRows { releaseRowMovingHolds() }
        if runtime.dropTargets, !dropRegistered { registerDropTypesIfNeeded() }
        if !interactionHidden.isEmpty { applyInteractionHidden() }
        renderer.slideCurve = nil
        if !resumes.isEmpty { renderer.clearPinOffsets() }
        if !plugins.isEmpty { for p in plugins { p.didRender(self) } }
        traceFrame?(self)
        if hasTooltips, !isLiveResizing { syncTooltips() }
        placeFocusRing()
        if raisedView != nil || !renderer.raised.isEmpty || !scrollRaisedViews.isEmpty { syncRaisedView(animation: animation) }
        if belowView != nil || !renderer.lowered.isEmpty { syncRaisedView(animation: animation, below: true) }
        if resizedContainers == nil { syncFields(animation: animation, resizeOnly: result.changed.isEmpty && isLiveResizing) }
        if !renderer.presentations.isEmpty { syncPresentationHostFrames(animation: reorderAnimation == nil ? result.animation : 0, curve: result.animationCurve) }
        if runtime.dropTargets, dropShield != nil || !renderer.raised.isEmpty { syncDropShield() }
        if !keyframeMirrors.isEmpty { syncKeyframeMirrors() }
        clearFocusOutsideSelection()
        if animation > 0 {
            if tracksListMoveRows { fadeInListMoves(crossfades, duration: animation) }
            if !crossfadesListMoves {
                if !fadesOffscreenListMoves { animateEnteringListMoves(listMoves, duration: animation) }
                if liftsMoves { liftListMoves(result.lazyRowMoves) }
            }
        }
        if inactivePaused { syncInactivePause() }
        if groupsControls { CATransaction.commit() }
        if reorder != nil { syncReorder() }
        if revealSession != nil || !closingReveals.isEmpty { syncReveal() }
        schedulePrefetch()
        if structural && !accessibilityElements.isEmpty { NSAccessibility.post(element: self, notification: .layoutChanged) }
        if runtime.hasBusy, structural || runtime.busyGeneration != busyAnnouncement.seenGeneration { syncBusyAnnouncement() }
        let t3 = CACurrentMediaTime()
        metrics.lastFlush = (t1 - t0) * 1000
        metrics.lastLayout = (t2 - t1) * 1000
        metrics.lastRender = (t3 - t2) * 1000
        metrics.elements = runtime.liveElements
        metrics.evaluations = runtime.stats.evaluations
        metrics.liveLayers = renderer.liveLayers
        metrics.createdLayers = renderer.createdLayers
        metrics.textLayouts = textSystem.layouts
        metrics.measures = layoutEngine.measureCount
        if !resumes.isEmpty {
            renderer.clearRowShifts()
            renderer.contentResiduals.removeAll(keepingCapacity: true)
            resumeNavigations(resumes)
        }
        if pendingReveal != nil { schedulePendingReveal() }
        traceGlideUpdate("end resumed=\(resumes.count)")
        committed = true
        if first, scheduled { scheduleFlush() }
        guard finishLazyRowRemovals(removed) else { return }
        anchoredPopover?.refreshAnchor(settled: !contentResized)
        onUpdate?(metrics)
        checkLoadMore()
    }

    private func updateContextInk(_ ink: LoomContextInk.DisplayList, force: Bool) {
        let first = !committed
        let result = flushRuntime()
        let size = bounds.size
        let relayout = first || size != contextInkSize || result.needsLayout
        if relayout || force {
            layoutEngine.layout(runtime.root, in: size)
            clearFocusOutsideSelection()
            contextInkSize = size
        }
        if relayout || force || !result.changed.isEmpty || !result.removed.isEmpty {
            let textSystem = textSystem
            ink.prepare(root: runtime.root, theme: appliedTheme, font: { textSystem.cachedFont($0) })
            contextInkRenderPasses += 1
            needsDisplay = true
        }
        committed = true
        if first, scheduled { scheduleFlush() }
        metrics.elements = runtime.liveElements
        metrics.evaluations = runtime.stats.evaluations
        metrics.measures = layoutEngine.measureCount
        anchoredPopover?.refreshAnchor()
        onUpdate?(metrics)
    }

    @discardableResult
    func publishSettlingGeometry() -> Bool {
        runtime.publishGeometry(feedback: .heldFor(seconds: 0.25, now: ProcessInfo.processInfo.systemUptime))
    }

    private func realizeRevealedRows() {
        for fe in runtime.lazyForEaches where fe.layoutParentKind == .hlist {
            var p = fe.layoutParent?.layoutParent
            while let x = p, x.kind != .hscroll { p = x.layoutParent }
            if let strip = p, let id = strip.unrealisedRevealId { _ = runtime.realizeRow(withId: id, in: fe) }
        }
    }

    private func layoutShapingInParallel(_ size: CGSize, minimum: Int = TextSystem.parallelMinimum) {
        var jobs: [(key: TextKey, widths: [CGFloat])] = []
        var exact: Set<Int> = []
        var owners: [Element] = []
        func collect(_ e: Element) {
            guard e.touched, !e.style.hidden else { return }
            if e.kind == .text, let k = textSystem.needsShaping(e), canShapeInBackground(k) {
                let widths = textSystem.learnedWidths(e.node)
                if !isLiveResizing, widths.count == 1, !layoutEngine.asksNaturalWidth(e) { exact.insert(jobs.count) }
                jobs.append((k, widths))
                owners.append(e)
            }
            (e.isPager ? layoutEngine.pagesToShape(in: e) : e.children).forEach(collect)
        }
        layoutEngine.holdHiddenPages(runtime.root)
        collect(runtime.root)
        guard jobs.count >= minimum else {
            layoutEngine.layout(runtime.root, in: size)
            return
        }
        textSystem.prepare(jobs, exact: exact, attach: owners)
        textSystem.deferring = true
        layoutEngine.layout(runtime.root, in: size)
        textSystem.deferring = false
        let misses = textSystem.takeDeferred()
        guard !misses.isEmpty else { return }
        var asked: [TextKey: Set<CGFloat>] = [:]
        for m in misses { asked[m.key, default: []].insert(m.width) }
        let single = Set(misses.indices.filter { asked[misses[$0].key]?.count == 1 })
        textSystem.prepare(misses.map { ($0.key, [$0.width]) }, exact: single)
        for m in misses {
            textSystem.learnWrappedWidth(m.element.node, m.key, m.width)
            m.element.invalidateLayout()
        }
        layoutEngine.layout(runtime.root, in: size)
    }

    func syncNativesAfterPluginMove() {
        guard !natives.isEmpty || !fields.isEmpty else { return }
        syncFields(resizeOnly: true)
    }

    private func hasStableFollowedMediaGeometry(_ e: Element, id: ObjectIdentifier) -> Bool {
        if e.renderObject == nil { return renderer.contentFrame(e) != nil }
        guard let layer = e.renderObject as? LoomLayer, layer.hosted == nil,
              CATransform3DIsIdentity(layer.transform), layer.pressTransform == nil,
              composer?.hasTween(for: id) != true, revealSession?.row !== layer,
              !closingReveals.contains(where: { $0.row === layer }) else { return false }
        return layer.animationKeys() == nil || layer.animation(forKey: LoomGlassTouch.key) == nil
    }

    private func hostedPlace(_ parent: NSView?) -> LoomHostedPlace {
        guard let parent, parent !== self else { return .screen }
        if parent is LoomPresentationHost { return .presentation }
        if parent === raisedView || (!scrollRaisedViews.isEmpty && parent is LoomRaisedView) { return .raised }
        return parent is LoomMediaScrollContainer.Document ? .scrolledDocument : .screen
    }

    private func syncFields(animation: Double = 0, resizeOnly: Bool = false, allowFollowedMediaSkip: Bool = false) {
        defer { accessibilityGroupContext = nil }
        var walked = Set<ObjectIdentifier>()
        swap(&walked, &spareWalkedControls)
        swap(&walked, &renderer.walkedControls)
        defer {
            walked.removeAll(keepingCapacity: true)
            swap(&walked, &spareWalkedControls)
        }
        syncSprites()
        if !editedKeyFields.isEmpty { resyncEditedKeyFields() }
        guard !renderer.controls.isEmpty || !natives.isEmpty || !fields.isEmpty || !mediaContainers.isEmpty || !reusableMedia.isEmpty || !lastLiveNatives.isEmpty else {
            renderer.followHub.deactivate()
            nativeAppearSuppressed = false
            return
        }
        let skipFollowedMedia = allowFollowedMediaSkip && !isLiveResizing
        var live = Set<ObjectIdentifier>()
        var liveNative = Set<ObjectIdentifier>()
        if !committed, natives.isEmpty, media != nil || makeNative != nil {
            let count = min(renderer.controls.count, 256)
            liveNative.reserveCapacity(count)
            natives.reserveCapacity(count)
            nativeStamps.reserveCapacity(count)
            mediaRects.reserveCapacity(count)
        } else {
            liveNative.reserveCapacity(natives.count)
        }
        var placedContainers = Set<ObjectIdentifier>()
        if nativesFollowPaintOrder {
            let order = nativePaintOrder()
            orderNatives(order, in: self)
            nativeOrder = order
        }
        defer { nativeOrder = nil }
        var presentedChanged = !resizeOnly
        var representatives: [ObjectIdentifier: Element] = [:]
        if !renderer.scrollRaised.isEmpty || mediaContainers.values.contains(where: { $0.document.raised != nil }) { syncScrollRaised(animation: animation) }
        if !pressedGlass.isEmpty { dropReleasedGlass() }
        for (id, e) in renderer.controls where renderer.nativeKinds.contains(e.kind) {
            if renderer.lifted != nil, renderer.isLifted(e) {
                liveNative.insert(id)
                continue
            }
            let presentationHost = renderer.presentationHost(for: e)
            if presentationHost == nil, skipFollowedMedia, mediaFollowsScroll, raisedView == nil, scrollRaisedViews.isEmpty, e.kind == .media, let control = natives[id],
               !walked.contains(id), let scrollId = followFast[id], let container = mediaContainers[scrollId],
               control.view.superview === container.document, hasStableFollowedMediaGeometry(e, id: id) {
                liveNative.insert(id)
                if representatives[scrollId] == nil { representatives[scrollId] = e }
                continue
            }
            let raisedParent = (presentationHost as NSView?) ?? (raisedView == nil && scrollRaisedViews.isEmpty ? nil : raisedParent(for: e))
            let container = (mediaFollowsScroll || hostedViewsFollowScroll) && raisedParent == nil ? mediaContainer(for: e, placed: &placedContainers) : nil
            let raisedSpace = presentationHost?.layer ?? (raisedParent as? LoomRaisedView)?.space
            guard e.kind == .media || e.kind.isFieldInput || makeNative != nil else { continue }
            let layerlessFrame = if let container {
                renderer.contentFrame(e, in: container.content)
            } else if let raisedSpace {
                renderer.contentFrame(e, convertedTo: raisedSpace)
            } else {
                renderer.contentFrameInRoot(e)
            }
            guard let measured = layerlessFrame ?? container.flatMap({ renderer.layerFrame(e, in: $0.content) }) ?? raisedSpace.flatMap({ renderer.layerFrame(e, in: $0) }) ?? renderer.layerFrameInRoot(e) else { continue }
            let pressedBy = pressedGlass.isEmpty ? nil : pressedGlass(over: e)
            var rect = pressedBy.map { unpressedFrame(measured, by: $0, in: container?.content) } ?? measured
            let scalesNative = nativesFollowAncestorScale && container == nil && raisedSpace == nil && raisedParent == nil && e.kind == .media && hasStaticScale(from: e)
            let turnsWithCube = e.kind == .media && container == nil && raisedSpace == nil && raisedParent == nil && LoomView.cubeFace(of: e) != nil
            if scalesNative || turnsWithCube { rect = unposedFrameInRoot(e) }
            if natives[id] == nil, showPreview(e) { continue }
            if releasedNatives.count > 0, natives[id] == nil, releasedNatives.contains(e) { continue }
            liveNative.insert(id)
            let control: LoomNativeControl
            let created: Bool
            if let n = natives[id] {
                control = n
                created = false
            } else {
                guard LoomHostedField.admits(replacing: false, trusted: trust == .app, count: natives.count) else { continue }
                guard let n = attachNative(e, id: id, into: container?.view.document ?? raisedParent) else { continue }
                control = n
                created = true
                noteFollowCandidate(id, control)
            }
            if let presentationHost, created || control.view.superview !== presentationHost { presentedChanged = true }
            if let container {
                if control.view.superview !== container.view.document {
                    noteFollowCandidate(id, control)
                    container.view.document.addMedia(control.view)
                }
            } else if let raisedParent {
                if control.view.superview !== raisedParent { raisedParent.addSubview(control.view) }
            } else {
                switch hostedPlace(control.view.superview).returnToScreen(hasRaisedView: raisedView != nil) {
                case .onTop: addSubview(control.view)
                case .belowRaisedView: addSubview(control.view, positioned: .below, relativeTo: raisedView)
                case nil: break
                }
            }
            let followsTransforms = control.followsAncestorTransforms && e.kind == .media && container == nil && raisedSpace == nil && raisedParent == nil
            if followsTransforms { rect = unposedFrameInRoot(e) }
            let stampSize = layerlessFrame?.size ?? (e.kind == .media ? e.frame.size : .zero)
            let stamp = NativeStamp(style: e.styleStamp, theme: appliedTheme.identity, size: stampSize,
                                    listRow: tracksListMoveRows ? listMoveRowOwner(e) : nil)
            let refresh = LoomHostedRefresh(isStale: created || nativeStamps[id] != stamp, resizeOnly: resizeOnly)
            let placed = e.kind == .media && refresh.measuresPlace ? self.rect(of: e) : nil
            if refresh.updates(place: placed, last: mediaRects[id]) {
                nativeStamps[id] = stamp
                if let placed { mediaRects[id] = placed }
                control.update(e, theme: appliedTheme, animated: !created && !renderer.suppressesLayoutAnimations)
            }
            if control is LoomNativeSnapshotControl { syncNativeSnapshot(control, e, id: id) }
            if let animated = control as? LoomNativeAnimatedControl { syncControlTimeline(animated, e, id: id) }
            let frame = control.frame(for: rect)
            if let framed = control as? LoomHostFramedControl {
                if !nativeExits.isEmpty { nativeExits[id] = nil }
                if created || hostSlots[id] != frame {
                    hostSlots[id] = frame
                    framed.slotChanged(frame)
                }
                if let tokens = control as? LoomTokenFieldControl, let layer = e.renderObject as? CALayer { tokens.field.attach(to: layer, in: control.view.superview ?? self) }
                if let search = control as? LoomSearchFieldControl, let layer = e.renderObject as? CALayer { search.search.attach(to: layer, in: control.view.superview ?? self) }
                if turnsWithCube || cubeFollowers.contains(id) { followCube(control, e, id: id) }
                continue
            }
            let motion = runtime.hasTransitions && e.kind == .media && (container == nil || control.followsAncestorOpacity) ? LoomNativeMotion.owner(e) : nil
            let moveMotion = container == nil && !renderer.suppressesLayoutAnimations ? motion : nil
            if let motion, motion.exit != nil {
                nativeExits[id] = motion
            } else if !nativeExits.isEmpty {
                nativeExits[id] = nil
            }
            if created {
                if control.followsAncestorOpacity { followStaticOpacity(control, e, container?.view) } else { followedOpacity.reset(control.view) }
                if !control.followsAncestorMotion, let layer = control.view.layer { followedTargets.apply(LoomFollowedAnimations(), to: layer, ownsFilters: layer is LoomLayer) }
            }
            let entrance = LoomHostedEntrance(isCommitted: committed, isSuppressed: nativeAppearSuppressed, isQuiet: renderer.quietAppears, holdsStill: renderer.suppressesLayoutAnimations)
            if let motion, entrance.plays(created: created, wasAdopted: adoptedNativeIds.contains(id), isShown: container == nil || LoomView.drawsAppear(e), wasLive: lastLiveNatives.contains(id),
                                          isShared: natives.contains(where: { $0.key != id && $0.value.view === control.view })) {
                control.view.frame = frame
                motion.appear(control, springPivot: nativeAppearanceSpringPivot?(e, control.view))
            } else {
                let move = LoomHostedMove.next(moved: control.view.frame != frame, created: created,
                                               takesCurve: e.kind == .media && container == nil && (nativeMovesFollowCurve || control is LoomNativeMotionControl),
                                               holdsStill: renderer.tracking || renderer.suppressesLayoutAnimations, animation: animation, flushCurve: renderer.flushCurve,
                                               transitionCurve: moveMotion?.curve, transitionDuration: moveMotion?.duration)
                if let pause = move.followPause { suppressFollow(id, for: pause) }
                switch move {
                case .stay: break
                case .place: control.view.frame = frame
                case let .follow(curve): LoomNativeMotion.move(control, to: frame, curve: curve)
                case .transition: moveMotion?.move(control.view, to: frame)
                case let .ease(duration):
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = duration
                        ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        ctx.allowsImplicitAnimation = true
                        control.view.animator().frame = frame
                    }
                }
            }
            if turnsWithCube || cubeFollowers.contains(id) {
                followCube(control, e, id: id)
            } else if followsTransforms {
                followAncestorTransforms(control, e)
            } else if nativesFollowAncestorScale, container == nil, raisedSpace == nil, raisedParent == nil, e.kind == .media {
                if control.view.layer == nil { control.view.wantsLayer = true }
                applyStaticScale(scalesNative ? e : nil, to: control.view)
            }
            if !adoptedNativeIds.isEmpty { adoptedNativeIds.remove(id) }
            if let pressedBy {
                pressedBy.views.add(control.view)
                followPress(control.view, pressedBy, spring: nil)
            }
            let keyframeMask = control.followsAncestorMotion && e.kind == .media ? LoomKeyframeGeometry.detachMask(from: control.view.layer) : nil
            if e.kind == .media {
                clipToAncestors(control, e, frame, in: presentationHost?.layer ?? container?.content, followsScroll: container != nil, unposed: followsTransforms)
            }
            if control.followsAncestorMotion, e.kind == .media, (e.renderObject as? LoomLayer)?.keyframes?.lists["maskRect"] != nil {
                LoomKeyframeGeometry.syncMask(from: e, to: control.view, rootFlipped: isFlipped, detached: keyframeMask)
            }
            if e.kind == .media, mediaFollowsScroll, raisedView == nil, scrollRaisedViews.isEmpty, let container,
               control.view.superview === container.view.document {
                var ancestor = e.parent
                while let parent = ancestor, parent.kind != .scroll, parent.renderObject == nil { ancestor = parent.parent }
                if let scroll = ancestor, scroll.kind == .scroll, mediaContainers[ObjectIdentifier(scroll)] === container.view,
                   hasStableFollowedMediaGeometry(e, id: id) {
                    followFast[id] = ObjectIdentifier(scroll)
                    continue
                }
            }
            followFast[id] = nil
        }
        for (scrollId, e) in representatives where !placedContainers.contains(scrollId) {
            if mediaContainer(for: e, placed: &placedContainers) == nil {
                followFast = followFast.filter { $0.value != scrollId }
                syncFields(animation: 0)
                return
            }
        }
        if presentedChanged, !renderer.presentations.isEmpty { orderPresentedNatives() }
        if !renderer.cubeSettles.isEmpty { renderer.cubeSettles.removeAll() }
        if !cubeFollowers.isEmpty { cubeFollowers.formIntersection(liveNative) }
        var liveNativeViews: Set<ObjectIdentifier>?
        for (id, n) in natives where !liveNative.contains(id) {
            let exit = nativeExits.removeValue(forKey: id)
            if liveNativeViews == nil {
                liveNativeViews = Set(natives.lazy.filter { liveNative.contains($0.key) }.map { ObjectIdentifier($0.value.view) })
            }
            if !controlTimelines.isEmpty { controlTimelines[id] = nil }
            if liveNativeViews?.contains(ObjectIdentifier(n.view)) == true {
                retire(natives.removeValue(forKey: id))
                clipOwners[id] = nil
                followSuppressed[id] = nil
                nativeStamps[id] = nil
                if !mediaRects.isEmpty { mediaRects[id] = nil }
                if !hostSlots.isEmpty { hostSlots[id] = nil }
                followFast[id] = nil
                continue
            }
            n.view.layer?.removeAnimation(forKey: LoomView.pressFollowKey)
            if retainsFollowedMedia, n.view.superview is LoomMediaScrollContainer.Document, retainsFollowedMediaControl?(n) ?? true {
                followedOpacity.reset(n.view)
                dropFollowMirrors(n.view, live: liveNative)
                n.view.isHidden = true
            } else if let exit, committed, !renderer.quietAppears, !renderer.suppressesLayoutAnimations, leavesVisibly(n.view), !natives.contains(where: { liveNative.contains($0.key) && $0.value.view === n.view }) {
                exit.leave(n.view, live: { [weak self] view in self?.natives.values.contains { $0.view === view } ?? false })
            } else {
                followedOpacity.reset(n.view)
                dropFollowMirrors(n.view, live: liveNative)
                n.view.removeFromSuperview()
            }
            retire(natives.removeValue(forKey: id))
            clipOwners[id] = nil
            followSuppressed[id] = nil
            nativeStamps[id] = nil
            dropNativeSnapshot(id)
            if !mediaRects.isEmpty { mediaRects[id] = nil }
            if !hostSlots.isEmpty { hostSlots[id] = nil }
            followFast[id] = nil
        }
        lastLiveNatives = liveNative
        nativeAppearSuppressed = false
        if !scrollRaisedViews.isEmpty { placeScrollRaisedViews(&placedContainers) }
        syncNativeMotion()
        if !mediaContainers.isEmpty {
            let unused = mediaContainers.close(outside: placedContainers) { $0.document.subviews.isEmpty }
            for container in unused { container.removeFromSuperview() }
        }
        if !reusableMedia.isEmpty {
            for (_, list) in reusableMedia {
                for control in list {
                    control.view.removeFromSuperview()
                    retire(control)
                }
            }
            reusableMedia = [:]
        }
        for (id, e) in renderer.controls where e.kind == .textField && !renderer.nativeKinds.contains(e.kind) {
            let presentationHost = renderer.presentationHost(for: e)
            let raisedParent = (presentationHost as NSView?) ?? (raisedView == nil && scrollRaisedViews.isEmpty ? nil : raisedParent(for: e))
            let raisedSpace = presentationHost?.layer ?? (raisedParent as? LoomRaisedView)?.space
            let container = hostedViewsFollowScroll && raisedParent == nil ? mediaContainer(for: e, placed: &placedContainers) : nil
            guard let rect = container.flatMap({ renderer.layerFrame(e, in: $0.content) }) ?? raisedSpace.flatMap({ renderer.layerFrame(e, in: $0) }) ?? renderer.layerFrameInRoot(e) else { continue }
            live.insert(id)
            let field: NSTextField
            let created: Bool
            var selection: NSRange?
            let previous = fields[id]
            if let f = previous, !e.style.secure || f is NSSecureTextField {
                field = f
                created = false
            } else {
                guard LoomHostedField.admits(replacing: previous != nil, trusted: trust == .app, count: fields.count) else { continue }
                field = e.style.secure ? LoomSecureTextInputField() : LoomTextInputField()
                if let previous {
                    field.stringValue = previous.stringValue
                    selection = previous.currentEditor()?.selectedRange
                    if selection != nil { _ = previous.abortEditing() }
                    previous.removeFromSuperview()
                    multilineFields.remove(id)
                }
                field.isBordered = false
                field.drawsBackground = false
                field.focusRingType = .none
                field.delegate = self
                field.cell?.usesSingleLineMode = true
                field.cell?.isScrollable = true
                retire(fields.updateValue(field, forKey: id))
                created = true
                attachFallbackSecret(e, field, id: id)
            }
            if let cell = field.cell, (cell is NSSecureTextFieldCell) != e.style.secure {
                if let editor = field.currentEditor() {
                    selection = editor.selectedRange
                    field.stringValue = editor.string
                    _ = field.abortEditing()
                }
                LoomSecureField.configure(field, secure: e.style.secure)
                nativeStamps[id] = nil
            }
            let multiline = LoomMultilineField.applies(e)
            if multiline != multilineFields.contains(id) {
                LoomMultilineField.configure(field, multiline: multiline)
                if multiline { multilineFields.insert(id) } else { multilineFields.remove(id) }
            }
            let parent: NSView = raisedParent ?? container?.view.document ?? self
            if field.superview !== parent {
                if let editor = field.currentEditor() {
                    selection = editor.selectedRange
                    field.stringValue = editor.string
                    _ = field.abortEditing()
                }
                if parent === self, let raisedView { addSubview(field, positioned: .below, relativeTo: raisedView) } else { parent.addSubview(field) }
            }
            let stamp = NativeStamp(style: e.styleStamp, theme: appliedTheme.identity, size: .zero)
            let updatedField = created || !resizeOnly || nativeStamps[id] != stamp
            if updatedField {
                nativeStamps[id] = stamp
                let enabled = !e.style.disabled
                if field.isEnabled != enabled {
                    if !enabled, field.currentEditor() != nil { _ = field.abortEditing() }
                    field.isEnabled = enabled
                }
                field.identifier = NSUserInterfaceItemIdentifier(String(UInt(bitPattern: id.hashValue)))
                ((field as? LoomTextInputField)?.filter ?? (field as? LoomSecureTextInputField)?.filter)?.pattern = e.style.allow
                let font = appliedTheme.font(e.effectiveFont)
                LoomCoreTextBackend.Label(e.style.placeholder, font: font, color: appliedTheme.color(nil, default: "secondary")).applyPlaceholder(to: field)
                field.font = font
                field.textColor = NSColor(cgColor: appliedTheme.color(e.effectiveForeground, default: "text"))
                let alignment: NSTextAlignment = !e.rightToLeft ? .natural : (e.style.textAlign == .center ? .center : (e.style.textAlign == .start ? .left : .right))
                if field.alignment != alignment { field.alignment = alignment }
                if e.style.secretField.isEmpty { showBoundText(boundText(e), in: field, id: id) }
                LoomTextContentType.apply(e.style.contentType, to: field)
                applyCaretColor(e, field)
            }
            let r: CGRect
            if multiline {
                r = LoomMultilineField.frame(in: rect)
            } else {
                let height = LoomHostedField.height(current: field.frame.height, updated: updatedField, natural: field.intrinsicContentSize.height)
                r = LoomHostedField.frame(in: rect, height: height, inset: textFieldInset)
            }
            if field.frame != r { field.frame = r }
            if let selection {
                field.selectText(nil)
                field.currentEditor()?.selectedRange = selection
                applyCaretColor(e, field)
            }
        }
        for (id, f) in fields where !live.contains(id) {
            f.removeFromSuperview()
            retire(fields.removeValue(forKey: id))
            fallbackSecrets[id] = nil
            nativeStamps[id] = nil
            multilineFields.remove(id)
            boundFieldTexts[id] = nil
        }
    }

    private func boundText(_ e: Element) -> String {
        e.style.binding.map { runtime.slots[Int($0)].text } ?? e.style.text
    }

    private func showBoundText(_ text: String, in field: NSTextField, id: ObjectIdentifier) {
        let changed = boundFieldTexts.updateValue(text, forKey: id) != text
        guard let editor = field.currentEditor() as? NSTextView else {
            if field.stringValue != text { field.stringValue = text }
            return
        }
        if changed, !editor.hasMarkedText(), field.stringValue != text { replaceEditedText(text, in: field, editor: editor) }
    }

    private func replaceEditedText(_ text: String, in control: NSControl, editor: NSTextView) {
        let caret = LoomFieldCaret.location(after: text, replacing: editor.string, caret: editor.selectedRange().location..<NSMaxRange(editor.selectedRange()))
        control.stringValue = text
        editor.setSelectedRange(NSRange(location: caret, length: 0))
    }

    func textField(for e: Element) -> NSTextField? { fields[ObjectIdentifier(e)] }

    private func clipToAncestors(_ control: LoomNativeControl, _ e: Element, _ frame: CGRect, in content: CALayer?, followsScroll: Bool, unposed: Bool) {
        let view = control.view
        var plan = HostedClipPlan(frame: frame, flipsY: view.isFlipped != isFlipped, overflows: control.drawsOutsideFrame)
        let viewports = control.clipsToScrollViewport
        var paths: [CGPath] = []
        var owners: [ObjectIdentifier] = []
        var ancestor = e.parent
        while let candidate = ancestor {
            if followsScroll, candidate.kind == .scroll { break }
            ancestor = candidate.parent
            guard let clip = HostedClipPlan.clip(of: candidate, viewports: viewports) else { continue }
            var corners = clip == .viewport ? nil : LoomCornerRadii(candidate.style.corners, fallback: candidate.style.cornerRadius)
            let maximum = clip == .viewport ? 0 : corners.map { max($0.topLeading, $0.topTrailing, $0.bottomLeading, $0.bottomTrailing) } ?? candidate.style.cornerRadius
            guard let rect = unposed ? unposedFrameInRoot(candidate) : content.flatMap({ renderer.layerFrame(candidate, in: $0) }) ?? renderer.layerFrameInRoot(candidate) else { continue }
            if case let .record(spec) = candidate.style.mask, spec["path"]?.asString != nil,
               let mask = (candidate.renderObject as? CALayer)?.mask as? LoomPathMask, mask.lineWidth == 0, let path = mask.path {
                let place = plan.place(rect)
                var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: place.scaleY, tx: place.origin.x, ty: place.origin.y)
                if let localPath = path.copy(using: &transform) {
                    plan.addPath()
                    paths.append(localPath)
                    owners.append(ObjectIdentifier(candidate))
                }
            }
            let uniform = corners.map { $0.topLeading == $0.topTrailing && $0.topLeading == $0.bottomLeading && $0.topLeading == $0.bottomTrailing } ?? true
            let radius = HostedClipPlan.radius(maximum, in: rect.size, unlimited: corners?.masked == true)
            guard let local = plan.addBounds(rect, radius: radius, uniform: uniform, continuous: corners?.continuous ?? false) else { continue }
            if plan.flipsY, var flipped = corners {
                (flipped.topLeading, flipped.bottomLeading) = (flipped.bottomLeading, flipped.topLeading)
                (flipped.topTrailing, flipped.bottomTrailing) = (flipped.bottomTrailing, flipped.topTrailing)
                corners = flipped
            }
            paths.append(corners?.path(local) ?? CGPath(roundedRect: local, cornerWidth: radius, cornerHeight: radius, transform: nil))
            owners.append(ObjectIdentifier(candidate))
        }
        clipOwners[ObjectIdentifier(e)] = owners.isEmpty ? nil : owners

        let maskName = LoomNativeFollow.clipMaskName
        if let layer = view.layer, layer.masksToBounds, plan.isDrawn(byCornerRadius: layer.cornerRadius) { paths = [] }
        guard !paths.isEmpty else {
            if view.layer?.mask?.name == maskName { view.layer?.mask = nil }
            return
        }
        view.wantsLayer = true
        guard let layer = view.layer, layer.mask == nil || layer.mask?.name == maskName else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var parent = layer
        for path in paths {
            let mask = (parent.mask as? CAShapeLayer) ?? CAShapeLayer()
            if parent.mask !== mask {
                mask.name = maskName
                parent.mask = mask
            }
            mask.frame = CGRect(origin: .zero, size: frame.size)
            if let continuous = plan.continuous, LoomView.shapesContinuousClip(mask, continuous.rect, radius: continuous.radius) {
                if mask.path != nil { mask.path = nil }
            } else {
                LoomView.shapesContinuousClip(mask, nil, radius: 0)
                if mask.path != path { mask.path = path }
            }
            parent = mask
        }
        if parent.mask?.name == maskName { parent.mask = nil }
        CATransaction.commit()
    }

    @discardableResult
    static func shapesContinuousClip(_ mask: CAShapeLayer, _ rect: CGRect?, radius: CGFloat) -> Bool {
        let existing = mask.sublayers?.first { $0.name == continuousClipName }
        guard let rect, #available(macOS 10.15, *) else {
            existing?.removeFromSuperlayer()
            return false
        }
        let shape = existing ?? CALayer()
        if existing == nil {
            shape.name = continuousClipName
            shape.backgroundColor = CGColor(gray: 0, alpha: 1)
            shape.cornerCurve = .continuous
            mask.addSublayer(shape)
        }
        if shape.frame != rect { shape.frame = rect }
        if shape.cornerRadius != radius { shape.cornerRadius = radius }
        return true
    }

    static let continuousClipName = "loom.clip.continuous"

    private func retire(_ control: AnyObject?) {
        guard let control else { return }
        if let tokens = control as? LoomTokenFieldControl {
            tokens.field.detach()
            tokenFieldControls -= 1
        }
        if let search = control as? LoomSearchFieldControl {
            search.search.detach()
            searchFieldControls -= 1
        }
        if retiredControls.isEmpty {
            if !LoomFrameCommit.deferWork({ [weak self] in self?.releaseRetiredControls() }) {
                DispatchQueue.main.async { [weak self] in self?.releaseRetiredControls() }
            }
        }
        retiredControls.append(control)
    }

    private func releaseRetiredControls() {
        let released = retiredControls
        retiredControls = []
        withExtendedLifetime(released) {}
    }

    private func attachNative(_ e: Element, id: ObjectIdentifier, into container: NSView? = nil) -> LoomNativeControl? {
        guard let n = takeAdoptedNative(e) ?? makeControl(e, { [weak self, weak e] value in
            guard let self = self, let e = e else { return }
            self.nativeChanged(e, value)
        }) else { return nil }
        retire(natives.updateValue(n, forKey: id))
        accessibilityGroupContext = nil
        if let player = n as? LoomMediaPlaybackControl {
            player.onPlaybackEvent = { [weak self, weak e] event in
                guard let self, let e else { return }
                self.mediaPlaybackEvent(e, event)
            }
        }
        if let playback = n as? LoomNativePlaybackControl, renderer.nativePlayback[ObjectIdentifier(playback)] == nil {
            if playback.playsInBackgroundWindow { renderer.playsInBackgroundWindow = true }
            let slot = NativePlayback(playback)
            slot.element = e
            renderer.nativePlayback[ObjectIdentifier(playback)] = slot
            renderer.inlineMediaAdded()
        }
        if n is LoomTokenFieldControl { tokenFieldControls += 1 }
        if n is LoomSearchFieldControl { searchFieldControls += 1 }
        if let input = n as? LoomNativeTextInput {
            let takesCommand: (Selector) -> Bool = { [weak self, weak e] selector in
                guard let self, let e else { return false }
                return self.takesFieldKey(selector, e, event: self.ownKeyEvent(NSApp.currentEvent)) || self.movesFocus(selector, from: e)
            }
            (n as? LoomTokenFieldControl)?.field.onCommand = takesCommand
            (n as? LoomSearchFieldControl)?.onCommand = takesCommand
            input.onSubmit = { [weak self, weak e] text in
                guard let self = self, let e = e else { return }
                if !e.style.secretField.isEmpty {
                    self.performSecretSubmit(e, text)
                    return
                }
                guard let a = e.style.onTap else { return }
                self.onFieldSubmit?(e)
                self.runtime.perform(action: a, on: e, arguments: [.string(text)])
            }
            attachSecretField(e, n)
        }
        if let search = n as? LoomSearchFieldControl {
            search.onFocus = { [weak self, weak e] focused, responder, animated in
                guard let self = self, let e = e, let a = e.style.onFocus else { return }
                self.flushingNow { self.runtime.perform(action: a, on: e, arguments: [.bool(focused), .bool(responder), .bool(animated)]) }
            }
        }
        let parent = container ?? self
        if n.view.superview !== parent {
            if let document = parent as? LoomMediaScrollContainer.Document {
                document.addMedia(n.view)
            } else if parent === self, let order = nativeOrder, let index = order[id], let (neighbour, above) = paintNeighbour(index, order: order, excluding: n.view) {
                addSubview(n.view, positioned: above ? .above : .below, relativeTo: neighbour)
            } else {
                parent.addSubview(n.view)
            }
        }
        return n
    }

    private func orderPresentedNatives() {
        for presentation in renderer.presentations.values {
            guard let host = presentation.host, let element = presentation.element else { continue }
            var count = 0
            for native in natives.values where native.view.superview === host { count += 1 }
            if count > 1 { orderNatives(nativePaintOrder(from: element), in: host) }
        }
    }

    private func nativePaintOrder(from root: Element? = nil) -> [ObjectIdentifier: Int] {
        HostedPaintOrder(from: root ?? runtime.root, hosts: { renderer.nativeKinds.contains($0.kind) }, isDrawn: { $0.renderObject != nil }).ranks
    }

    private func forEachPlacedNative(_ order: [ObjectIdentifier: Int], in parent: NSView, excluding: NSView? = nil, _ visit: (Int, NSView) -> Void) {
        var seen = Set<ObjectIdentifier>()
        for (id, native) in natives where native.view.superview === parent && native.view !== excluding {
            guard let index = order[id], seen.insert(ObjectIdentifier(native.view)).inserted else { continue }
            visit(index, native.view)
        }
    }

    private func paintNeighbour(_ index: Int, order: [ObjectIdentifier: Int], excluding: NSView) -> (view: NSView, above: Bool)? {
        var neighbour = HostedPaintOrder.Neighbour<NSView>(of: index)
        forEachPlacedNative(order, in: self, excluding: excluding) { neighbour.add($1, rank: $0) }
        return neighbour.place
    }

    private func orderNatives(_ order: [ObjectIdentifier: Int], in parent: NSView) {
        var hosted: [(rank: Int, view: NSView)] = []
        forEachPlacedNative(order, in: parent) { hosted.append(($0, $1)) }
        guard hosted.count > 1, let ordered = HostedPaintOrder.restacked(parent.subviews, hosted: hosted) else { return }
        parent.subviews = ordered
    }

    private func showPreview(_ e: Element) -> Bool {
        guard e.kind == .textField, let preview = previewNative, let layer = e.renderObject as? FieldLayer else { return false }
        let key = FieldLayer.Key(text: e.style.text, placeholder: e.style.placeholder, secure: e.style.secure, foreground: appliedTheme.color(e.effectiveForeground, default: "text"), size: layer.bounds.size, scale: renderer.scale)
        if layer.previewKey == key { return true }
        guard let p = preview(e, layer.bounds.size, renderer.scale) else {
            if layer.previewKey != nil {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.clearPreview()
                CATransaction.commit()
            }
            return false
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.show(p, key: key)
        CATransaction.commit()
        return true
    }

    @discardableResult
    func materialize(_ e: Element) -> LoomNativeControl? {
        let id = ObjectIdentifier(e)
        if let n = natives[id] { return n }
        guard renderer.nativeKinds.contains(e.kind), makeNative != nil || e.kind.isFieldInput, renderer.controls[id] != nil, let rect = renderer.layerFrameInRoot(e), let n = attachNative(e, id: id) else { return nil }
        n.update(e, theme: appliedTheme, animated: false)
        if let framed = n as? LoomHostFramedControl {
            let frame = n.frame(for: rect)
            hostSlots[id] = frame
            framed.slotChanged(frame)
        } else {
            n.view.frame = n.frame(for: rect)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        (e.renderObject as? FieldLayer)?.clearPreview()
        CATransaction.commit()
        return n
    }

    func materializedInput(_ e: Element) -> LoomNativeTextInput? { materialize(e) as? LoomNativeTextInput }

    func lazyField(at p: CGPoint) -> Element? {
        for (_, e) in renderer.controls where e.kind == .textField {
            guard let layer = e.renderObject as? FieldLayer, let frame = layer.previewFrame else { continue }
            if layer.convert(frame, to: content).contains(p) { return e }
        }
        return nil
    }

    public var hasTextInput: Bool {
        if scheduled { update(force: false) }
        return !fields.isEmpty || renderer.controls.values.contains { ($0.kind == .textField && renderer.nativeKinds.contains(.textField)) || $0.kind.isFieldInput }
    }

    public var hasEnteredText: Bool {
        if scheduled { update(force: false) }
        if fields.values.contains(where: { !$0.stringValue.isEmpty }) { return true }
        return renderer.controls.values.contains { $0.kind == .textField && !$0.style.text.isEmpty }
    }

    private var fieldHeights: [ObjectIdentifier: CGFloat] = [:]

    private func fieldHeightsChanged() -> Bool {
        var changed = false
        for (id, e) in renderer.controls where e.kind == .textField {
            let h = e.frame.height
            if let old = fieldHeights[id], old != h { changed = true }
            fieldHeights[id] = h
        }
        if fieldHeights.count > renderer.controls.count { fieldHeights = fieldHeights.filter { renderer.controls[$0.key] != nil } }
        return changed
    }

    func nativeInput(for e: Element) -> LoomNativeTextInput? { natives[ObjectIdentifier(e)] as? LoomNativeTextInput }

    public func element(id: String) -> Element? {
        element(id: id, within: runtime.root)
    }

    public func element(id: String, within root: Element) -> Element? {
        func visit(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            for child in element.children where element.hostsChosenAlternative(child) {
                if let found = visit(child) { return found }
            }
            return nil
        }
        return visit(root)
    }

    private func textInputElement(id: String) -> Element? {
        element(id: id).flatMap(LoomInputLookup.input)
    }

    @discardableResult
    public func focusField(id: String) -> Bool {
        guard !isPassivePreview else { return false }
        if scheduled { update(force: false) }
        guard let e = textInputElement(id: id), !e.style.disabled else { return false }
        if let responder = keyFieldResponder(e) ?? materializedInput(e)?.responder {
            return window?.makeFirstResponder(responder) ?? false
        }
        if let field = textField(for: e), field.isEnabled {
            guard field.currentEditor() == nil else { return true }
            guard window?.makeFirstResponder(field) == true else { return false }
            field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
            return true
        }
        return false
    }

    public func textInputResponder(id: String) -> NSResponder? {
        guard !isPassivePreview else { return nil }
        if scheduled { update(force: false) }
        if let e = element(id: id), let responder = keyFieldResponder(e) ?? (nativeInput(for: e) ?? materializedInput(e))?.responder { return responder }
        guard let e = textInputElement(id: id) else { return nil }
        return materializedInput(e)?.responder ?? textField(for: e)
    }

    public var focusedFieldId: String? {
        focusedFieldElement.flatMap { fieldId($0) }
    }

    private var focusedFieldElement: Element? {
        guard let first = window?.firstResponder else { return nil }
        let firstView = first as? NSView
        for (id, n) in natives {
            guard let input = n as? LoomNativeTextInput, let e = renderer.controls[id], e.kind == .textField || e.kind == .searchField else { continue }
            if input.responder === first || firstView?.isDescendant(of: input.view) == true { return e }
        }
        for (id, field) in fields where field === first || field.currentEditor() === first {
            if let e = renderer.controls[id] { return e }
        }
        return nil
    }

    func fieldId(_ e: Element) -> String? {
        LoomFocusTraversal.fieldId(e)
    }

    public func passEvent() {
        eventPassed = true
    }

    @discardableResult
    public func handleTaking(_ name: String, _ arguments: [Value] = [], directInput: Bool = false) -> Bool {
        guard runtime.document.handlers.contains(where: { $0.name == name }) else { return false }
        let outer = eventPassed
        eventPassed = false
        let taken = handle(name, arguments, directInput: directInput) && !eventPassed
        eventPassed = outer
        return taken
    }

    public func fieldKey(_ name: String, send: Bool) -> Bool {
        guard runtime.document.handlers.contains(where: { $0.name == "fieldKey" }), let id = focusedFieldId else { return false }
        return handleTaking("fieldKey", [.string(name), .string(id), .bool(send)])
    }

    public func paste(_ text: String) -> Bool {
        guard runtime.document.handlers.contains(where: { $0.name == "paste" }), let id = focusedFieldId else { return false }
        return handleTaking("paste", [.string(id), .string(focusedFieldIsSecret ? "" : text)])
    }

    private var focusedFieldIsSecret: Bool {
        focusedFieldElement.map { !$0.style.secretField.isEmpty } ?? false
    }

    public func firstTextInputResponder() -> NSResponder? {
        guard !isPassivePreview, hasTextInput else { return nil }
        return LoomInputLookup.first(in: runtime.root) { (e: Element) -> NSResponder? in keyFieldResponder(e) ?? materializedInput(e)?.responder ?? textField(for: e) }
    }

    static var beep: () -> Void = { NSSound.beep() }

    public func shake(id: String, silent: Bool = false) {
        if scheduled { update(force: false) }
        guard let e = textInputElement(id: id) else {
            shakeElement(id: id, silent: silent)
            return
        }
        if e.kind == .timePicker {
            if let layer = e.renderObject as? CALayer { LoomView.addShake(to: layer) }
            if !silent { LoomView.beep() }
        } else if e.kind == .keyEntry {
            if !silent { LoomView.beep() }
        } else if e.kind == .codeField, let field = e.renderObject as? CodeFieldLayer {
            field.view = self
            if silent {
                field.focusAndShakeEmpty()
            } else {
                LoomView.addShake(to: field)
                LoomView.beep()
            }
        } else if let input = materializedInput(e) {
            if silent { input.shake(silent: true) } else { input.shake() }
        } else if !silent {
            LoomView.beep()
        }
    }

    private func shakeElement(id: String, silent: Bool) {
        if let layer = element(id: id)?.renderObject as? CALayer {
            LoomView.addShake(to: layer)
        }
        if !silent {
            LoomView.beep()
        }
    }

    public func shakeWhole(id: String) {
        if scheduled { update(force: false) }
        guard let container = element(id: id) else {
            NSSound.beep()
            return
        }
        func shakeLayers(_ e: Element) {
            if let layer = e.renderObject as? CALayer {
                LoomView.addShake(to: layer)
            } else {
                e.children.forEach(shakeLayers)
            }
        }
        shakeLayers(container)
        for (key, control) in natives {
            guard let e = renderer.controls[key] else { continue }
            var p: Element? = e
            while let x = p, x !== container { p = x.parent }
            guard p != nil else { continue }
            if control.view.layer == nil { control.view.wantsLayer = true }
            if let viewLayer = control.view.layer { LoomView.addShake(to: viewLayer) }
        }
        NSSound.beep()
    }

    static func addShake(to layer: CALayer) {
        let a: CGFloat = 3
        let animation = CABasicAnimation(keyPath: "position")
        animation.duration = 0.04
        animation.repeatCount = 4
        animation.autoreverses = true
        animation.isRemovedOnCompletion = true
        animation.fromValue = NSValue(point: NSPoint(x: layer.position.x - a, y: layer.position.y))
        animation.toValue = NSValue(point: NSPoint(x: layer.position.x + a, y: layer.position.y))
        layer.add(animation, forKey: "position")
    }

    private func focusTextInput(near e: Element) -> Bool {
        guard let responder = LoomInputLookup.near(e, open: { (field: Element) -> NSResponder? in keyFieldResponder(field) ?? materializedInput(field)?.responder }) else { return false }
        if window?.firstResponder !== responder { window?.makeFirstResponder(responder) }
        return true
    }

    public static func renderLayerWithoutMask(_ layer: CALayer, in context: CGContext) {
        guard let mask = layer.mask else {
            layer.render(in: context)
            return
        }
        if let layer = layer as? LoomLayer {
            layer.renderWithoutMask(in: context)
        } else {
            layer.mask = nil
            layer.render(in: context)
            layer.mask = mask
        }
    }

    public func nativeView(for e: Element) -> NSView? { natives[ObjectIdentifier(e)]?.view }

    @discardableResult
    public func releaseNative(id: String) -> NSView? {
        guard let e = element(id: id) else { return nil }
        return releaseNative(for: e)
    }

    @discardableResult
    public func releaseNative(for e: Element) -> NSView? {
        releaseNativeControl(for: e)?.view
    }

    @discardableResult
    public func releaseNativeControl(for e: Element) -> LoomNativeControl? {
        let id = ObjectIdentifier(e)
        guard let control = natives.removeValue(forKey: id) else { return nil }
        controlTimelines[id] = nil
        releasedNatives.add(e)
        let view = control.view
        if let layer = view.layer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            followedTargets.release(layer, ownsFilters: layer is LoomLayer)
            layer.removeAnimation(forKey: LoomView.pressFollowKey)
            if layer.mask?.name == LoomNativeFollow.clipMaskName { layer.mask = nil }
            CATransaction.commit()
        }
        followedOpacity.forget(view)
        for pressed in pressedGlass.values { pressed.views.remove(view) }
        if let playback = control as? LoomNativePlaybackControl { renderer.nativePlayback[ObjectIdentifier(playback)] = nil }
        for (key, list) in reusableMedia where list.contains(where: { $0 === control }) {
            reusableMedia[key] = list.filter { $0 !== control }
        }
        nativeExits[id] = nil
        clipOwners[id] = nil
        followSuppressed[id] = nil
        nativeStamps[id] = nil
        mediaRects[id] = nil
        hostSlots[id] = nil
        followFast[id] = nil
        lastLiveNatives.remove(id)
        renderer.followHub.pending.remove(id)
        accessibilityGroupContext = nil
        return control
    }

    func nativeControl(for e: Element) -> LoomNativeControl? { natives[ObjectIdentifier(e)] }

    @discardableResult
    public func releaseNativeControl(id: String) -> LoomNativeControl? {
        element(id: id).flatMap { releaseNativeControl(for: $0) }
    }

    @discardableResult
    public func adoptNative(_ control: LoomNativeControl, forElementId id: String) -> Bool {
        adoptedNatives[id] = control
        guard let e = element(id: id) else { return false }
        if let old = natives[ObjectIdentifier(e)], old !== control {
            releaseNativeControl(for: e)
            old.view.removeFromSuperview()
        }
        releasedNatives.remove(e)
        guard committed else { return false }
        syncFields()
        return natives[ObjectIdentifier(e)] === control
    }

    func takeAdoptedNative(_ e: Element) -> LoomNativeControl? {
        guard !adoptedNatives.isEmpty, !e.style.id.isEmpty, let control = adoptedNatives.removeValue(forKey: e.style.id) else { return nil }
        adoptedNativeIds.insert(ObjectIdentifier(e))
        return control
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        guard let f = obj.object as? NSTextField, let (id, _) = fields.first(where: { $0.value === f }), renderer.controls[id]?.style.caretColor != nil,
              let editor = obj.userInfo?["NSFieldEditor"] as? NSTextView else { return }
        editor.insertionPointColor = .textColor
    }

    private func applyCaretColor(_ e: Element, _ field: NSTextField) {
        guard let caret = e.style.caretColor else { return }
        if caretObserver == nil {
            caretObserver = NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: nil, queue: nil) { [weak self] note in
                guard let self, let editor = note.object as? NSTextView, let field = editor.delegate as? NSTextField,
                      let (id, _) = self.fields.first(where: { $0.value === field }), let e = self.renderer.controls[id], e.style.caretColor != nil else { return }
                self.applyCaretColor(e, field)
            }
        }
        guard let editor = field.currentEditor() as? NSTextView,
              let color = appliedTheme.colorOrNil(caret).flatMap({ NSColor(cgColor: $0) }) else { return }
        if editor.insertionPointColor != color { editor.insertionPointColor = color }
    }

    public func controlTextDidChange(_ obj: Notification) {
        guard let f = obj.object as? NSTextField, let (id, _) = fields.first(where: { $0.value === f }), let e = renderer.controls[id] else { return }
        guard enforceLimit(e, f) else { return }
        if !e.style.secretField.isEmpty {
            performSecretEdit(e, .string(f.stringValue))
            return
        }
        let source = runtime
        if e.style.binding != nil {
            source.writeBinding(e, .string(f.stringValue))
        } else if let change = e.style.onChange {
            source.perform(action: change, on: e, arguments: [.string(f.stringValue)])
        }
        guard runtime === source, fields[id] === f else { return }
        let text = boundText(e)
        boundFieldTexts[id] = text
        if e.style.binding != nil, text != f.stringValue, let editor = f.currentEditor() as? NSTextView, !editor.hasMarkedText() {
            replaceEditedText(text, in: f, editor: editor)
        }
    }

    private func enforceLimit(_ e: Element, _ field: NSTextField) -> Bool {
        let text = field.stringValue
        guard LoomFieldLimit.isExceeded(by: text, in: e), let editor = field.currentEditor() as? NSTextView else { return true }
        switch LoomFieldLimit(text, in: e, composing: editor.hasMarkedText(), caret: editor.selectedRange().location) {
        case .keep: return true
        case .wait: return false
        case let .cut(text, caret):
            field.stringValue = text
            editor.setSelectedRange(NSRange(location: caret, length: 0))
            return true
        }
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if !multilineFields.isEmpty, let (id, _) = fields.first(where: { $0.value === control }), multilineFields.contains(id),
           LoomMultilineField.insertsNewline(selector, modifiers: NSApp.currentEvent?.modifierFlags ?? []) {
            textView.insertNewlineIgnoringFieldEditor(nil)
            return true
        }
        guard let (id, _) = fields.first(where: { $0.value === control }), let e = renderer.controls[id] else { return false }
        let event = ownKeyEvent(NSApp.currentEvent)
        if refreshingEditor(id, e, control, textView, { takesFieldKey(selector, e, event: event) }) { return true }
        if selector == #selector(NSResponder.deleteBackward(_:)), let remove = e.style.onRemove, textView.string.isEmpty {
            refreshingEditor(id, e, control, textView) { runtime.perform(action: remove, on: e, arguments: [.null]) }
            return true
        }
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        if !e.style.secretField.isEmpty {
            performSecretSubmit(e, (control as? NSTextField)?.stringValue ?? "")
            return true
        }
        if let a = e.style.onTap {
            onFieldSubmit?(e)
            refreshingEditor(id, e, control, textView) {
                runtime.perform(action: a, on: e, arguments: [.string((control as? NSTextField)?.stringValue ?? "")],
                                directInput: routesShortcutKeys && event.map { !$0.isARepeat } == true)
            }
        }
        return true
    }

    private func movesFocus(_ selector: Selector, from e: Element) -> Bool {
        let forward = selector == #selector(NSResponder.insertTab(_:))
        guard forward || selector == #selector(NSResponder.insertBacktab(_:)) else { return false }
        focused = e
        moveFocus(forward: forward)
        return true
    }

    private func takesFieldKey(_ selector: Selector, _ e: Element, event: NSEvent?) -> Bool {
        guard routesShortcutKeys, e.style.secretField.isEmpty, let fieldId = fieldId(e),
              let name = LoomView.fieldKeyName(selector, event: event) else { return false }
        return handleTaking("fieldKey", [.string(name), .string(fieldId), .bool(false), LoomView.keyModifiers(event?.eventModifiers ?? [])],
                            directInput: event.map { !$0.isARepeat } == true)
    }

    private func refreshingEditor<T>(_ id: ObjectIdentifier, _ e: Element, _ control: NSControl, _ textView: NSTextView, _ edit: () -> T) -> T {
        let source = runtime
        let slot = e.style.binding.map(Int.init)
        let previous = slot.map { source.slots[$0].text }
        let result = edit()
        if let slot, runtime === source, fields[id] === control,
           control.currentEditor() === textView, !textView.hasMarkedText() {
            let updated = source.slots[slot].text
            if updated != previous && updated != textView.string { replaceEditedText(updated, in: control, editor: textView) }
        }
        return result
    }

    package func isInteractive(_ e: Element) -> Bool {
        e.isInteractive(nativeKinds: renderer.nativeKinds)
    }

    package func hit(_ e: Element, _ p: CGPoint, _ match: (Element) -> Bool) -> (Element, CGPoint)? {
        guard let found = unfilteredHit(e, p, match) else { return nil }
        if runtime.hasBusy, found.0.isInBusySubtree { return nil }
        return found
    }

    private func unfilteredHit(_ e: Element, _ p: CGPoint, _ match: (Element) -> Bool) -> (Element, CGPoint)? {
        if e === runtime.root, pointerHitPoint == p {
            let hits = pointerHits ?? collectPointerHits(at: p)
            pointerHits = hits
            for h in hits where match(h.0) { return h }
            return nil
        }
        let point = e === runtime.root ? projectedPoint(fromView: p) : p
        if hitTransforms { return walkHitMapped(e, point) { x, _ in match(x) } }
        if hitPosing { return walkPosingHit(e, point, true) { x, _ in match(x) } }
        return walkHit(e, point) { x, _ in match(x) }
    }

    private func walkHitMapped(_ e: Element, _ p: CGPoint, _ match: (Element, CGPoint) -> Bool) -> (Element, CGPoint)? {
        if e.style.hidden { return nil }
        var p = p
        if let t = composer?.hitTransform(e) {
            p = LoomView.untransform(p, t, e.frame)
        } else if e.hitFlags & LoomView.hitPosed != 0, !e.kind.isTransparent {
            guard let q = LoomView.unpose(e, p) else { return nil }
            p = q
        }
        if e.kind.isTransparent {
            let pin = e.isLazy ? e.pinnedRow : nil
            if let pin = pin, let r = walkHitMapped(pin.row, CGPoint(x: p.x, y: p.y - pin.dy), match) { return r }
            if e.isLazy, let window = LoomView.lazyHitWindow(e, p), let rows = e.lazyRows {
                for i in window.reversed() { if let c = rows[i], c !== pin?.row, let r = walkHitMapped(c, p, match) { return r } }
                return nil
            }
            for c in e.children.reversed() where c !== pin?.row { if let r = walkHitMapped(c, p, match) { return r } }
            return nil
        }
        let inside = e.frame.contains(p)
        guard inside || LoomView.escapesFrame(e) else { return nil }
        let own = CGPoint(x: p.x - e.frame.minX, y: p.y - e.frame.minY)
        var local = own
        if e.kind.isScroll { local.x += e.scrollOffset.x; local.y += visibleOffsetY(e) }
        if let m = composer?.contentTransform(e) { local = local.applying(m) }
        for c in hitChildren(e).reversed() { if let r = walkHitMapped(c, local, match) { return r } }
        return inside && LoomView.inHitShape(e, own) && match(e, own) ? (e, own) : nil
    }

    @inline(__always) func ordersHitsByDepth(_ element: Element) -> Bool {
        guard let hitTestDepthContainerID, trust == .app else { return false }
        return element.style.id == hitTestDepthContainerID
    }

    @inline(__always) func hitChildren(_ e: Element) -> [Element] {
        let children = renderer.pagers && e.isPager ? e.layoutChildren.filter { e.pageAttached($0) } : e.kind == .fits ? e.children.filter { e.hostsChosenAlternative($0) } : e.children
        return ordersHitsByDepth(e) ? hitChildrenInDepthOrder(children) : children
    }

    private func hitChildrenInDepthOrder(_ children: [Element]) -> [Element] {
        hitDepthOrder.sorted(children)
    }

    private var hitPosing: Bool { runtime.root.hitFlags & LoomView.hitPosedBelow != 0 }

    func activeTextInteractionOccluder() -> String? {
        guard let id = textInteractionOccluderID, !id.isEmpty, trust == .app else { return nil }
        return id
    }

    private var pointerHitPoint: CGPoint?
    private var pointerHits: [(Element, CGPoint)]?

    func withPointerHits(at p: CGPoint, _ body: () -> Void) {
        pointerHitPoint = p
        pointerHits = nil
        body()
        pointerHitPoint = nil
        pointerHits = nil
    }

    private func collectPointerHits(at point: CGPoint) -> [(Element, CGPoint)] {
        let p = projectedPoint(fromView: point)
        var hits: [(Element, CGPoint)] = []
        if hitTransforms {
            _ = walkHitMapped(runtime.root, p) { e, local in
                hits.append((e, local))
                return false
            }
        } else if hitPosing {
            _ = walkPosingHit(runtime.root, p, true) { e, local in
                hits.append((e, local))
                return false
            }
        } else {
            _ = walkHit(runtime.root, p) { e, local in
                hits.append((e, local))
                return false
            }
        }
        return hits
    }

    var pointerCensus: PointerCensus { runtime.pointerCensus }

    private func pressTarget(_ e: Element) -> (CALayer, Float)? {
        if let l = e.renderObject as? CALayer { return (l, Float(e.style.opacity)) }
        return nil
    }

    struct ToggleDrag {
        weak var element: Element?
        let start: CGPoint
        let initial: Bool
        let asked: Bool?
        var dragged = false
    }

    private func liftToggle(at p: CGPoint) {
        guard let (t, _) = hit(runtime.root, p, { $0.kind == .toggle && !$0.style.disabled }), let l = t.renderObject as? ToggleLayer else { return }
        l.setLifted(true)
        liftedToggle = l
        toggleDrag = ToggleDrag(element: t, start: p, initial: l.isOn, asked: l.isOn == (t.style.value != 0) ? nil : l.isOn)
        installToggleEscape()
    }

    private func dropToggle() {
        liftedToggle?.setDragOffset(0, animated: true)
        liftedToggle?.setLifted(false)
        liftedToggle = nil
        toggleDrag = nil
        removeToggleEscape()
    }

    private func dragToggle(to p: CGPoint) -> Bool {
        guard var d = toggleDrag, let l = liftedToggle else { return false }
        let dx = (p.x - d.start.x) * (d.element?.style.flipsForRightToLeft == true ? -1 : 1)
        d.dragged = d.dragged || hypot(dx, p.y - d.start.y) >= 3
        toggleDrag = d
        guard d.dragged else { return true }
        let travel = max(l.travel, 0.001)
        let position = (d.initial ? 1 : 0) + dx / travel
        let snapped = position == 0.5 ? d.initial : position > 0.5
        let displacement = (position - (snapped ? 1 : 0)) * travel
        let limit = 3 * l.unit
        l.setDragOffset(limit > 0 ? displacement / (abs(displacement) + limit) * limit : 0)
        if snapped != l.isOn { l.move(to: snapped, animated: true) }
        return true
    }

    @discardableResult
    func cancelToggleDrag() -> Bool {
        guard let d = toggleDrag, let l = liftedToggle else { return false }
        l.setDragOffset(0)
        if let e = d.element { l.move(to: e.style.value != 0, animated: false) }
        l.setLifted(false, animated: false)
        liftedToggle = nil
        toggleDrag = nil
        removeToggleEscape()
        longPress?.cancel()
        longPress = nil
        if let e = pressed {
            pressed = nil
            firedOnPress = false
            setPressed(e, false)
        }
        return true
    }

    private func installToggleEscape() {
        guard toggleEscape == nil, let window else { return }
        toggleEscape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window, event.keyCode == 53, self.cancelToggleDrag() else { return event }
            return nil
        }
        let center = NotificationCenter.default
        toggleResign = [
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in self?.cancelToggleDrag() },
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.cancelToggleDrag() }
        ]
    }

    private func removeToggleEscape() {
        if let m = toggleEscape {
            NSEvent.removeMonitor(m)
            toggleEscape = nil
        }
        for observer in toggleResign { NotificationCenter.default.removeObserver(observer) }
        toggleResign = []
    }

    private func applyStateBackground(_ e: Element, pressed on: Bool, animated: Bool = true) {
        guard let l = e.renderObject as? CALayer else { return }
        let color = renderer.stateBackground(e, pressed: on, hovered: hovered === e)
        if e.style.hasBoxShape, let l = l as? LoomLayer {
            renderer.fillBox(l, e, with: color, curve: animated && e.style.animation > 0 ? LoomCurve(kind: .timing("easeOut"), duration: e.style.animation, delay: 0) : nil)
            return
        }
        guard l.backgroundColor != color else { return }
        let curve = animated ? LoomCurve(kind: .timing("easeOut"), duration: e.style.animation, delay: 0) : nil
        LoomCurve.update(l, properties: [.backgroundColor], curve: curve) { l.backgroundColor = color }
    }

    private func setHovered(_ e: Element?) {
        guard hovered !== e else { return }
        let old = hovered
        hovered = e
        renderer.hoverBackground = e
        if let old = old, old.renderObject != nil { applyStateBackground(old, pressed: pressed === old) }
        if let e = e { applyStateBackground(e, pressed: pressed === e) }
    }

    private func updateHover(_ p: CGPoint?, scrolled scroll: Element? = nil) {
        renderer.pointerTransforms?.move(to: suspendsPointerTransforms ? nil : p)
        if runtime.hoverHandlers { updateHoverHandler(p, scrolled: scroll) }
        if runtime.scrubHandlers { updateScrubHover(p) }
        updateStateHover(p)
        updateSegmentsHover(p)
        guard let p = p, ((Self.buttonFeedback && Self.buttonHoverFallback) || pointerCensus.contains(.hoverColor)), let (e, _) = hit(runtime.root, p, { !$0.style.disabled && ($0.style.hoverColor != nil || $0.defaultHoverFeedback) }) else {
            setHovered(nil)
            return
        }
        setHovered(e)
    }

    private func updateSegmentsHover(_ p: CGPoint?) {
        guard hoveredSegments != nil || !renderer.metalGlass.controls.isEmpty else { return }
        let found = p.flatMap { hit(runtime.root, $0, { ($0.renderObject as? SegmentsLayer)?.native != nil && !$0.style.disabled }) }
        let layer = found?.0.renderObject as? SegmentsLayer
        if let old = hoveredSegments, old !== layer { old.hover(at: nil) }
        hoveredSegments = layer
        if let layer, let p { layer.hover(at: layer.convert(p, from: content)) }
    }

    func refreshHover(scrolled scroll: Element) {
        guard let point = hoverWindowPoint,
              tracksPointerInActiveApp ? Self.appIsActive() : window?.isKeyWindow != false,
              pointerLockState == nil, !Self.primaryButtonDown(), !isHiddenOrHasHiddenAncestor, !isCoveredByViewAbove(at: point) else { return }
        let local = convert(point, from: nil)
        withPointerHits(at: local) {
            if hit(runtime.root, local, { $0 === scroll }) != nil { updateHover(local, scrolled: scroll) }
        }
    }

    private func updateHoverHandler(_ p: CGPoint?, scrolled scroll: Element? = nil) {
        let found = p.flatMap { hit(runtime.root, $0, { $0.style.onHover != nil && !$0.style.disabled }) }
        let e = found?.0
        guard hoverHandler !== e else {
            if let e, let local = found?.1, e.style.hoverPoint, scroll == nil || local != lastHoverPoint, let action = e.style.onHover {
                runtime.perform(action: action, on: e, arguments: hoverArguments(e, true, local))
            }
            return
        }
        if let old = hoverHandler, let action = old.style.onHover {
            hoverHandler = scroll == nil ? e : nil
            runtime.perform(action: action, on: old, arguments: hoverArguments(old, false, p.map { hoverLocal(old, $0) }))
            if let scroll {
                if hoverHandler == nil { refreshHover(scrolled: scroll) }
                return
            }
        } else {
            hoverHandler = e
        }
        if let e = e, let action = e.style.onHover { runtime.perform(action: action, on: e, arguments: hoverArguments(e, true, found?.1)) }
    }

    private func hoverArguments(_ e: Element, _ hovering: Bool, _ local: CGPoint?) -> [Value] {
        guard e.style.hoverPoint else { return [.bool(hovering)] }
        if let local { lastHoverPoint = local }
        return [.bool(hovering), .double(Double(lastHoverPoint.x)), .double(Double(lastHoverPoint.y))]
    }

    private func hoverLocal(_ e: Element, _ p: CGPoint) -> CGPoint {
        let frame = absoluteFrame(e)
        return CGPoint(x: p.x - frame.minX, y: p.y - frame.minY)
    }

    private func updateStateHover(_ p: CGPoint?) {
        let targets = renderer.statefulTargets
        var target: Element? = nil
        if let p = p, targets.count > 0, let (e, _) = hit(runtime.root, p, { targets.contains($0) && !$0.style.disabled }) { target = e }
        guard renderer.hoverTarget !== target else { return }
        let old = renderer.hoverTarget
        renderer.hoverTarget = target
        renderer.applyStateContent(old)
        renderer.applyStateContent(target)
    }

    private func setPressed(_ e: Element?, _ on: Bool) {
        if !on { endRipple() }
        guard let e = e, e.kind != .toggle, e.kind != .slider else { return }
        if (renderer.pressTarget === e) != on {
            renderer.pressTarget = on ? e : nil
            if renderer.statefulTargets.contains(e) { renderer.applyStateContent(e) }
        }
        let colored = e.style.pressColor != nil || e.style.hoverColor != nil || e.defaultHoverFeedback
        if colored { applyStateBackground(e, pressed: on) }
        if LoomGlassTouch.target(e) != nil { return }
        if e.style.pressScale != 1 {
            if on && !Self.allowsPressScaling { return }
            if scalesHostLayerOnPress, let layer {
                LoomView.pressScale(layer, e.style.pressScale, on, hostBackingScale: renderer.scale)
                return
            }
            if let l = e.renderObject as? CALayer {
                if LoomView.pressScale(l, e.style.pressScale, on) { followPress(of: e, layer: l) }
                if !renderer.liveGlassGroups.isEmpty { renderer.pressGlassGroups(l, scale: e.style.pressScale, on: on) }
                return
            }
        }
        if colored || e.defaultFeedback || e.style.ripple != nil || e.style.pressOpacity >= 1 { return }
        let dim = Float(e.style.pressOpacity)
        guard let (l, base) = pressTarget(e) else {
            for c in e.children { setPressedChildren(c, on) }
            return
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(on ? 0.05 : 0.2)
        l.opacity = on ? base * dim : base
        CATransaction.commit()
    }

    private func beginGlassPress(_ e: Element, _ p: CGPoint) {
        endGlassPress(animated: false)
        switch LoomGlassTouchPlan.answer(to: e) {
        case .nobody:
            return
        case .outside:
            guard let externalGlassPress else { return }
            let touch = LoomGlassTouch(element: e, start: p, external: externalGlassPress)
            if touch.update(p, tracking: true, animated: true) { glassPress = touch }
        case let .glass(glass):
            let touch = LoomGlassTouch(element: glass, start: p)
            touch.view = self
            glassPress = touch
            touch.update(p, tracking: true, animated: true)
        }
    }

    func endGlassPress(animated: Bool) {
        guard let g = glassPress else { return }
        glassPress = nil
        g.update(g.start, tracking: false, animated: animated)
        if let e = g.element { pressedGlass[ObjectIdentifier(e)] = nil }
    }

    private func windowPointerHit(_ target: Element, in press: WindowPointerPress, at location: CGPoint? = nil) -> (cursor: CGPoint, local: CGPoint)? {
        guard let pressWindow = press.window, window === pressWindow, !isHiddenOrHasHiddenAncestor,
              !target.style.disabled, let contentView = pressWindow.contentView else { return nil }
        let cursor = location ?? pressWindow.mouseLocationOutsideOfEventStream
        let point = convert(cursor, from: nil)
        guard visibleRect.contains(point) else { return nil }
        let contentPoint = contentView.superview?.convert(cursor, from: nil) ?? cursor
        guard contentView.hitTest(contentPoint) === self, let local = pressedHit(target, at: point) else { return nil }
        return (cursor, local)
    }

    private func scheduleLongPress(_ e: Element, at p: CGPoint, windowPoint: CGPoint) {
        longPress?.cancel()
        firedLongPress = false
        guard e.style.onLongPress != nil, !e.style.disabled else { longPress = nil; return }
        pressPoint = p
        pointer = p
        let windowPress = windowPointerPress
        let item = DispatchWorkItem { [weak self, weak e, weak windowPress] in
            guard let self, let e, self.pressed === e, let action = e.style.onLongPress, !e.style.disabled, !self.isBusy(e),
                  let windowPress, self.windowPointerPress === windowPress, !windowPress.hasDragged else { return }
            if windowPress.checksWindowHit {
                guard let hit = self.windowPointerHit(e, in: windowPress) else { return }
                let radius = 2 * self.renderer.interfaceScale
                let tolerance = CGRect(x: hit.cursor.x - radius, y: hit.cursor.y - radius, width: 2 * radius, height: 2 * radius)
                guard NSPointInRect(windowPoint, tolerance) else { return }
            } else {
                guard abs(self.pointer.x - self.pressPoint.x) <= 2, abs(self.pointer.y - self.pressPoint.y) <= 2 else { return }
            }
            self.firedLongPress = true
            self.armDragAfterLongPress(e)
            self.runtime.perform(action: action, on: e)
        }
        longPress = item
        LoomView.scheduleLongPressWork(e.style.longPressDelay ?? LoomView.longPressDelay, item)
    }

    public static var longPressDelay: Double = 0.35
    static var scheduleLongPressWork: (TimeInterval, DispatchWorkItem) -> Void = { delay, item in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func cancelPressForReorder() {
        windowPointerPress = nil
        longPress?.cancel()
        longPress = nil
        guard let e = pressed else { return }
        pressed = nil
        firedOnPress = false
        setPressed(e, false)
    }
    private var glassPress: LoomGlassTouch?
    public var externalGlassPress: ((Element, CATransform3D?, LoomGlassPressMotion) -> Bool)?
    private var pressPoint: CGPoint = .zero
    private var pointer: CGPoint = .zero
    var activeRipple: LoomRippleLayer?

    static let pressScaleKey = "loom.pressScale"

    @discardableResult
    static func pressScale(_ l: CALayer, _ scale: CGFloat, _ on: Bool, hostBackingScale: CGFloat? = nil) -> Bool {
        let current = l.animation(forKey: pressScaleKey)
        let down = current.map { !$0.isRemovedOnCompletion } ?? false
        if on == down || (!on && current == nil) { return false }
        if l.edgeAntialiasingMask != [] { l.edgeAntialiasingMask = [] }
        let a = pressSpring(keyPath: hostBackingScale == nil ? "transform.scale" : "transform", on: on)
        let from = on ? 1 : scale
        let to = on ? scale : 1
        if let hostBackingScale {
            let center = CGPoint(
                x: floor(l.bounds.width * hostBackingScale / 2) / hostBackingScale - l.bounds.width * l.anchorPoint.x,
                y: floor(l.bounds.height * hostBackingScale / 2) / hostBackingScale - l.bounds.height * l.anchorPoint.y
            )
            func transform(_ scale: CGFloat) -> NSValue {
                NSValue(caTransform3D: CATransform3DMakeAffineTransform(CGAffineTransform(
                    a: scale, b: 0, c: 0, d: scale, tx: center.x * (1 - scale), ty: center.y * (1 - scale)
                )))
            }
            a.fromValue = transform(from)
            a.toValue = transform(to)
        } else {
            a.fromValue = from
            a.toValue = to
        }
        l.add(a, forKey: pressScaleKey)
        return true
    }

    private func setPressedChildren(_ e: Element, _ on: Bool) {
        if let l = e.renderObject as? CALayer {
            CATransaction.begin()
            CATransaction.setAnimationDuration(on ? 0.05 : 0.2)
            l.opacity = on ? Float(e.style.opacity) * 0.6 : Float(e.style.opacity)
            CATransaction.commit()
            return
        }
        for c in e.children { setPressedChildren(c, on) }
    }

    public internal(set) var menuEvent: NSEvent?
    public var textMenu: LoomTextMenuPresenter?
    public var selectionOnlyTextMenu: ((Element) -> Bool)?
    public var textSelectionColor: ((Element) -> CGColor?)?
    public var permitsTextSelection: (() -> Bool)? {
        didSet {
            if !textSelectionPermitted { clearTextSelection() }
        }
    }
    var textSelectionPermitted: Bool { permitsTextSelection?() != false }
    public var copyText: LoomTextCopier?
    public var copyAttributedText: LoomAttributedTextCopier?
    public var originalTextForCopy: ((Element) -> NSAttributedString?)?
    public var preservesTextSelectionOnPress: ((Element, Element) -> Bool)?
    private weak var liftedToggle: ToggleLayer?
    private var toggleDrag: ToggleDrag?
    private var toggleEscape: Any?
    private var toggleResign: [NSObjectProtocol] = []

    func opensMenu(_ e: Element) -> Bool { e.style.onMenu != nil && !e.style.disabled }

    func menuTarget(_ e: Element) -> Element? {
        var p: Element? = e
        while let x = p {
            if opensMenu(x) { return x }
            p = x.parent
        }
        return nil
    }

    func frameInRoot(_ e: Element) -> CGRect {
        var r = e.frame
        var p = e.parent
        while let x = p {
            if !x.kind.isTransparent {
                r.origin.x += x.frame.minX - (x.kind.isScroll ? x.scrollOffset.x : 0)
                r.origin.y += x.frame.minY - (x.kind.isScroll ? x.scrollOffset.y : 0)
            }
            p = x.parent
        }
        return r
    }

    @discardableResult
    func openMenu(_ e: Element, event: NSEvent) -> Bool {
        guard let a = e.style.onMenu, !isBusy(e) else { return false }
        menuEvent = event
        defer { menuEvent = nil }
        runtime.perform(action: a, on: e, arguments: e.style.menuPoint ? menuPointArguments(e, event) : [])
        return true
    }

    func openMenuForAccessibility(_ e: Element) -> Bool {
        guard let initialTarget = menuTarget(e), window != nil else { return false }
        let target: Element
        if wantsAccessibilityRowProxy(e) {
            guard prepareAccessibilityRowAction(e), let liveTarget = menuTarget(e) else { return false }
            target = liveTarget
        } else {
            target = initialTarget
        }
        let rect = rect(of: target)
        return openMenu(target, at: CGPoint(x: rect.midX, y: rect.midY))
    }

    func openMenu(_ e: Element, at point: CGPoint) -> Bool {
        guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return false }
        return openMenu(e, event: event)
    }

    public override func rightMouseDown(with event: NSEvent) {
        releasePointerLock()
        if let onHostSecondaryPointer, onHostSecondaryPointer(event, convert(event.locationInWindow, from: nil)) { return }
        if !openContextMenu(event, at: convert(event.locationInWindow, from: nil)) {
            super.rightMouseDown(with: event)
        }
    }

    private var pressedLink: (Element, String)?
    private var pressedTextAction: LoomTextActionHit?
    var hoveredTextAction: LoomTextActionHit?
    private weak var pressedSpoiler: TextLayer?
    private var linkCursor = false
    let textSelection = LoomTextSelection()
    var renderedTextState: LoomRenderedTextState?
    var activeTextSearches = 0
    var textVisibilityGeneration: UInt64 = 0
    public var onRenderedTextInvalidated: (() -> Void)?

    func link(at p: CGPoint) -> (Element, String)? {
        textLink(at: p).map { ($0.element, $0.target) }
    }

    public func textLink(at point: CGPoint) -> (element: Element, target: String, frame: CGRect)? {
        guard usesNativeParagraphTextInteraction || pointerCensus.contains(.markupText),
              let (element, _) = hitTextInteraction(at: point, matching: { $0.kind == .text && !$0.style.disabled && TextSystem.hasMarkup($0) }),
              let box = textBox(element), !box.links.isEmpty || !box.quotes.isEmpty else { return nil }
        let local = textPoint(element, box, root: point)
        guard let link = box.linkHit(at: local) else { return nil }
        return (element, link.target, link.frame.offsetBy(dx: point.x - local.x, dy: point.y - local.y))
    }

    public func nativeParagraphLink(at point: CGPoint) -> (target: String, frame: CGRect)? {
        guard usesNativeParagraphTextInteraction, let hit = textLink(at: point) else { return nil }
        return (hit.target, hit.frame)
    }

    func openLink(_ e: Element, _ target: String) {
        var p: Element? = e
        while let x = p {
            if let a = x.style.onLink {
                runtime.perform(action: a, on: x, arguments: [.string(target)])
                return
            }
            p = x.parent
        }
        runtime.handle("link", [.string(target)])
    }

    static func cursor(named name: String) -> NSCursor? { LoomHostCursor.named(name) }
    func textCursor(at p: CGPoint) -> NSCursor? { textCursorName(at: p).flatMap(LoomHostCursor.named) }
    func textActionCursor(at p: CGPoint) -> NSCursor? { textActionCursorName(at: p).flatMap(LoomHostCursor.named) }
    func elementCursor(at p: CGPoint) -> NSCursor? { elementCursorName(at: p).flatMap(LoomHostCursor.named) }

    public func textAction(at point: CGPoint) -> (id: String, payload: Value, frame: CGRect, cursor: NSCursor)? {
        guard let hit = textActionHit(at: point), let e = hit.element else { return nil }
        let origin = rect(of: e).origin
        return (hit.action.id, hit.action.payload, hit.rect.offsetBy(dx: origin.x, dy: origin.y), LoomHostCursor.named(hit.action.cursor) ?? .pointingHand)
    }

    private func resolvedCursor(at p: CGPoint) -> NSCursor? {
        if let cursor = keyEntryCursor(at: p) { return cursor }
        if let pointerCursor { return textActionCursor(at: p) ?? pointerCursor(p) }
        return textCursor(at: p) ?? elementCursor(at: p)
    }

    private func updateLinkCursor(_ p: CGPoint?) {
        if let cursor = p.flatMap({ resolvedCursor(at: $0) }) {
            cursor.set()
            linkCursor = true
        } else if linkCursor {
            NSCursor.arrow.set()
            linkCursor = false
        }
    }

    private var usesTableRowPointerActivation: Bool {
        runtime.document.meta["tableRowPointerActivation"]?.isTruthy == true
    }

    public override func mouseDown(with event: NSEvent) {
        if let r = reorder, r.landing {
            landReorder(r, emit: true)
            updateNow()
        }
        let p = convert(event.locationInWindow, from: nil)
        if colorPickerMouseDown(p) || timePickerMouseDown(p) || codeFieldMouseDown(p) || keyEntryMouseDown(event, p) || tokenFieldMouseDown(p) || searchFieldMouseDown(p) { return }
        if renderer.scrolls.values.contains(where: { ($0.renderObject as? ScrollLayer)?.activeNavigation != nil }),
           let scroll = layerScrollTarget(at: p) { catchNavigation(scroll) }
        if let onHostPrimaryPointer, onHostPrimaryPointer(event, p) { return }
        if !hostedSubviewPressRegions.isEmpty {
            let point = convert(event.locationInWindow, from: nil)
            let press = hostedSubviewPress ?? LoomHostedSubviewPress()
            hostedSubviewPress = press
            press.begin(at: point, in: self)
        }
        windowPointerPress = nil
        if onKeyboardFocus != nil, window?.firstResponder !== self { window?.makeFirstResponder(self) }
        if let stale = pressed {
            pressed = nil
            setPressed(stale, false)
        }
        dropToggle()
        firedOnPress = false
        if pointerLockState == nil, runtime.lookHandlers {
            pointerLockMouseDown(event, at: p)
            if pointerLockState != nil { return }
        }
        if event.modifierFlags.contains(.control),
           hit(runtime.root, p, isInteractive).map({ $0.0.kind == .segments && $0.0.style.overlapping }) != true {
            if !usesNativeParagraphTextInteraction, !preservesResponderForSelectionOnlyMenu(at: p) { takeFocus(at: p) }
            if event.clickCount == 1 { openContextMenu(event, at: p) }
            return
        }
        pressedTextAction = nil
        pressBegin(at: p)
        if event.clickCount != 1, usesTableRowPointerActivation { return }
        if preservesResponderForSelectionOnlyMenu(at: p, passiveOnly: true) {
            if let concealed = spoiler(at: p) {
                clearTextSelection()
                pressedSpoiler = concealed
            } else if let hit = textActionHit(at: p) {
                pressedTextAction = hit
            } else {
                pressedLink = link(at: p)
            }
            return
        }
        if revealMouseDown(p) { return }
        if layerScrollMotion.scrollerMouseDown(at: p) { return }
        if !plugins.isEmpty, plugins.contains(where: { $0.mouseDown(self, at: p, event: event) }) { return }
        if lazyFieldMouseDown(event, p) { return }
        if let s = spoiler(at: p) {
            clearTextSelection()
            takeFocus(at: p)
            pressedSpoiler = s
            return
        }
        let keepsSelection = preservesTextSelectionOnPress != nil && textSelection.hasSelection
            && hit(runtime.root, p, isInteractive).map { preservesSelection(on: $0.0) } == true
        let onText = !keepsSelection && selectionMouseDown(event, p)
        if usesNativeParagraphTextInteraction, !onText, !event.modifierFlags.contains(.shift) {
            window?.makeFirstResponder(nil)
        }
        if let hit = textActionHit(at: p) {
            if !usesNativeParagraphTextInteraction { takeFocus(at: p) }
            pressedTextAction = hit
            return
        }
        if let l = link(at: p) {
            if !usesNativeParagraphTextInteraction { takeFocus(at: p) }
            pressedLink = l
            return
        }
        if onText { return }
        if usesNativeParagraphTextInteraction, hit(runtime.root, p, isInteractive) == nil { return }
        gestureMouseDown(p, time: event.timestamp)
        reorderMouseDown(p)
        guard let (e, local) = hit(runtime.root, p, isInteractive) else {
            if let (target, _) = hit(runtime.root, p, { _ in true }), focusTextInput(near: target) { return }
            takeFocus(at: p)
            return
        }
        takeFocus(at: p)
        if e.kind == .slider {
            let local = sliderLocal(e, p) ?? local
            sliderScrub = nil
            if e.style.knob != nil, e.style.lineWidth == nil, !e.style.vertical {
                if event.clickCount == 2 {
                    setSlider(e, e.style.origin ?? e.style.minValue)
                    return
                }
                dragging = e
                scrub(e, "start", nil)
                slide(e, local)
                return
            }
            dragging = e
            if e.style.vertical {
                knobGrab = verticalKnobHit(e, local) ? p : nil
                return
            }
            if e.style.lineWidth != nil {
                if let window, let layer = e.renderObject as? BarLayer {
                    func screenPoint(_ x: CGFloat) -> CGPoint {
                        let local = layer.convert(CGPoint(x: x, y: layer.bounds.midY), to: content)
                        return window.convertPoint(toScreen: convert(local, to: nil))
                    }
                    let start = screenPoint(layer.bounds.minX)
                    sliderTrack = (start, screenPoint(layer.bounds.maxX).x - start.x, renderer.interfaceScale)
                }
                scrub(e, "start", nil)
            }
            if e.style.lineWidth == nil {
                slide(e, local)
            } else if let l = e.renderObject as? BarLayer, let bar = l.linear, !bar.live {
                bar.scrub(bar.fraction(atX: local.x, bounds: l.bounds, scale: l.contentsScale), bounds: l.bounds, scale: l.contentsScale)
                scrub(e, "move", nil)
            }
            return
        }
        if e.kind == .segments, let l = e.renderObject as? SegmentsLayer {
            segmentsTracking = e
            l.press(at: l.convert(p, from: content))
            return
        }
        if e.kind == .stepSlider, let l = e.renderObject as? StepSliderLayer {
            if l.press(at: l.convert(p, from: content)) { stepSliderTracking = e }
            return
        }
        if e.kind == .chartPreview, let l = e.renderObject as? ChartPreviewLayer {
            chartPreviewTracking = e
            let localPt = l.convert(p, from: content)
            if let nextRange = l.beginDrag(at: localPt, clickCount: event.clickCount) {
                applyChartRange(e, nextRange)
            }
            return
        }
        if e.kind == .chart, let l = e.renderObject as? ChartLayer {
            chartScrubTracking = (e, false)
            l.hover(at: l.convert(p, from: content))
            return
        }
        if e.kind == .chartLegend, let l = e.renderObject as? ChartLegendLayer {
            if let press = ChartLegendPress(on: l, at: l.convert(p, from: content), windowPoint: event.locationInWindow,
                                            find: { [weak self] in self?.chartLegend(of: e, at: $0) }, choose: { [weak self] in self?.applyChartVisible(e, $0) }) {
                chartLegendPressed?.cancel()
                chartLegendPressed = press
                press.waitForSolo()
            }
            return
        }
        pressed = e
        windowPointerPress = WindowPointerPress(window: window, start: event.locationInWindow, checksWindowHit: e.style.windowPointerPress || usesWindowPointerForPressTarget?(e) == true)
        setPressed(e, true)
        beginRipple(e, at: p)
        beginGlassPress(e, p)
        liftToggle(at: p)
        scheduleLongPress(e, at: p, windowPoint: event.locationInWindow)
        if e.style.tapOnPress {
            firedOnPress = true
            LoomOpeningPress.dispatch(event, from: self) {
                activate(e, at: hit(runtime.root, p, { $0 === e })?.1)
            }
        }
    }

    func openingPressDidPresent() {
        longPress?.cancel()
        longPress = nil
        cancelReorder(revert: true)
    }

    func openingPressDidFinish(at screenPoint: NSPoint?) {
        let point = screenPoint.flatMap { point in
            window.map { convert($0.convertPoint(fromScreen: point), from: nil) }
        }
        endDrag()
        dropToggle()
        endGlassPress(animated: true)
        cancelPressForReorder()
        pressEnd(at: point)
    }

    private func lazyFieldMouseDown(_ event: NSEvent, _ p: CGPoint) -> Bool {
        guard let e = lazyField(at: p), let control = materialize(e) else { return false }
        guard let target = control.view.hitTest(p) else { return true }
        if target.acceptsFirstResponder { window?.makeFirstResponder(target) }
        target.mouseDown(with: event)
        return true
    }

    public override func mouseDragged(with event: NSEvent) {
        if keyEntryMouseDragged(event) { return }
        if let e = colorPickerTracking {
            if let l = e.renderObject as? ColorPickerLayer, let hex = l.drag(to: l.convert(convert(event.locationInWindow, from: nil), from: content)) { nativeChanged(e, .string(hex)) }
            return
        }
        if let onHostPrimaryPointer, onHostPrimaryPointer(event, convert(event.locationInWindow, from: nil)) { return }
        if let hostedSubviewPress, hostedSubviewPress.isTracking {
            hostedSubviewPress.move(to: convert(event.locationInWindow, from: nil), in: self)
        }
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if LoomOpeningPress.consume(event, from: self) { return }
        windowPointerPress?.trackDrag(to: event.locationInWindow, threshold: pressSlop * renderer.interfaceScale)
        if gestures.press != nil { gestures.pressedPoint = convert(event.locationInWindow, from: nil) }
        if selectionMouseDragged(event) {
            if textSelection.hasSelection {
                pressedLink = nil
                pressedTextAction = nil
            }
            return
        }
        let p = convert(event.locationInWindow, from: nil)
        if layerScroll?.scrollerMouseDragged(at: p) == true { return }
        if revealMouseDragged(p) { return }
        if !plugins.isEmpty, plugins.contains(where: { $0.mouseDragged(self, at: p) }) { return }
        if let e = dragging, e.style.vertical {
            if let last = knobGrab {
                knobGrab = p
                nudgeVertical(e, by: last.y - p.y)
            }
            return
        }
        if let e = dragging, let l = e.renderObject as? CALayer {
            slide(e, sliderPoint(event.locationInWindow, in: l))
            return
        }
        if let e = segmentsTracking {
            if let l = e.renderObject as? SegmentsLayer { l.drag(to: l.convert(p, from: content)) }
            return
        }
        if let e = stepSliderTracking {
            if let l = e.renderObject as? StepSliderLayer { l.drag(to: l.convert(p, from: content)) }
            return
        }
        if let e = chartPreviewTracking {
            if let l = e.renderObject as? ChartPreviewLayer, let nextRange = l.continueDrag(to: l.convert(p, from: content)) {
                applyChartRange(e, nextRange, dragging: true)
            }
            return
        }
        if let tracking = chartScrubTracking {
            chartScrubTracking?.dragged = true
            if let l = tracking.element.renderObject as? ChartLayer { l.hover(at: l.convert(p, from: content)) }
            return
        }
        if let legend = chartLegendPressed {
            legend.move(to: event.locationInWindow)
            return
        }
        if dragToggle(to: p) { return }
        if gestureMouseDragged(p, time: event.timestamp) {
            dropToggle()
            if let e = pressed { pressed = nil; firedOnPress = false; setPressed(e, false) }
            return
        }
        if reorderMouseDragged(p) {
            if let e = pressed { pressed = nil; firedOnPress = false; setPressed(e, false) }
            return
        }
        glassPress?.update(p, tracking: true, animated: false)
        if let e = pressed {
            pointer = p
            let inside = pressedHit(e, at: p) != nil
            if trackPointerHover(at: event.locationInWindow) { updateHover(p) }
            setPressed(e, inside)
        }
    }

    public override func mouseUp(with event: NSEvent) {
        if keyEntryMouseUp() { return }
        if tokenFieldMouseUp(convert(event.locationInWindow, from: nil)) || searchFieldMouseUp(convert(event.locationInWindow, from: nil)) { return }
        if let e = colorPickerTracking {
            colorPickerTracking = nil
            if let l = e.renderObject as? ColorPickerLayer, let hex = l.release() { nativeChanged(e, .string(hex)) }
            return
        }
        if let onHostPrimaryPointer, onHostPrimaryPointer(event, convert(event.locationInWindow, from: nil)) { return }
        defer { if gestures.pinchMonitor != nil { endPinchRouting() } }
        hostedSubviewPress?.end(in: self)
        if LoomOpeningPress.consume(event, from: self) { return }
        let windowPress = windowPointerPress
        windowPointerPress = nil
        pressEnd(at: convert(event.locationInWindow, from: nil))
        if layerScroll?.scrollerMouseUp(at: convert(event.locationInWindow, from: nil)) == true { return }
        endGlassPress(animated: true)
        if let e = segmentsTracking {
            segmentsTracking = nil
            if isBusy(e) {
                (e.renderObject as? SegmentsLayer)?.cancelTracking()
                return
            }
            if let l = e.renderObject as? SegmentsLayer, let pick = l.release(at: l.convert(convert(event.locationInWindow, from: nil), from: content)) {
                pickSegment(e, pick.index, changed: pick.changed)
            }
            return
        }
        if let e = stepSliderTracking {
            stepSliderTracking = nil
            if isBusy(e) {
                (e.renderObject as? StepSliderLayer)?.cancelTracking()
                return
            }
            (e.renderObject as? StepSliderLayer)?.release { [weak self, weak e] index in
                guard let self, let e, e.renderObject is StepSliderLayer else { return }
                self.nativeChanged(e, .int(index))
            }
            return
        }
        if let e = chartPreviewTracking {
            chartPreviewTracking = nil
            (e.renderObject as? ChartPreviewLayer)?.endDrag()
            return
        }
        if let tracking = chartScrubTracking {
            chartScrubTracking = nil
            let e = tracking.element
            if !tracking.dragged, let l = e.renderObject as? ChartLayer {
                let pt = l.convert(convert(event.locationInWindow, from: nil), from: content)
                switch l.click(at: pt) {
                case let .zoom(x, index):
                    runtime.performChartZoom(e, x: x, index: index)
                case .zoomOut:
                    runtime.performChartZoomOut(e)
                case .internalHandled, .none:
                    break
                }
            }
            return
        }
        if let legend = chartLegendPressed {
            chartLegendPressed = nil
            legend.release(at: event.locationInWindow)
            return
        }
        let started = sliderScrub
        sliderScrub = nil
        if let e = dragging, e.style.disabled, let started {
            dragging = nil
            sliderTrack = nil
            endDisabledScrub(e, started)
        } else if let e = dragging, e.style.vertical {
            let grabbed = knobGrab != nil
            knobGrab = nil
            if !grabbed, let l = e.renderObject as? CALayer {
                let local = l.convert(convert(event.locationInWindow, from: nil), from: content)
                if l.bounds.contains(local) { clickVertical(e, local) }
            }
        } else if let e = dragging, e.style.lineWidth != nil, let l = e.renderObject as? CALayer {
            let local = sliderPoint(event.locationInWindow, in: l)
            scrub(e, "end", nil)
            if let b = l as? BarLayer, let bar = b.linear {
                let f = bar.fraction(atX: local.x, bounds: b.bounds, scale: b.contentsScale)
                if bar.scrubbing != nil { bar.scrub(nil, bounds: b.bounds, scale: b.contentsScale) }
                setSlider(e, e.style.minValue + Double(Float(f)) * (e.style.maxValue - e.style.minValue))
                scrub(e, "move", nil)
            } else {
                slide(e, local)
            }
        } else if let e = dragging, e.style.knob != nil, let l = e.renderObject as? CALayer {
            slide(e, l.convert(convert(event.locationInWindow, from: nil), from: content))
            scrub(e, "end", nil)
        }
        dragging = nil
        sliderTrack = nil
        let toggleDragged = toggleDrag?.dragged == true ? liftedToggle : nil
        let askedSide = toggleDrag?.asked
        let draggedToggle = toggleDragged == nil ? nil : toggleDrag?.element
        let clickedToggle = toggleDragged == nil ? toggleDrag?.element : nil
        dropToggle()
        if let s = pressedSpoiler {
            pressedSpoiler = nil
            if let hit = spoilerHit(at: convert(event.locationInWindow, from: nil)), hit.layer === s { revealSpoiler(hit) }
            return
        }
        let draggedText = textSelection.anchorElement != nil && textSelection.downLocation == nil
        let selecting = pressed.map { preservesSelection(on: $0) } != true && selectionMouseUp(event)
        if let pressedAction = pressedTextAction {
            pressedTextAction = nil
            if event.clickCount == 1, !textSelection.hasSelection, let now = textActionHit(at: convert(event.locationInWindow, from: nil)), now.same(as: pressedAction) {
                performTextAction("tap", now)
            }
            return
        }
        if let (e, target) = pressedLink {
            pressedLink = nil
            let p = convert(event.locationInWindow, from: nil)
            if event.clickCount == 1, !textSelection.hasSelection, let (now, again) = link(at: p), now === e,
               usesNativeParagraphTextInteraction || again == target { openLink(e, again) }
            return
        }
        if usesNativeParagraphTextInteraction, !draggedText, event.clickCount == 1, !event.modifierFlags.contains(.control),
           !textSelection.hasSelection, let (element, target) = link(at: convert(event.locationInWindow, from: nil)) {
            openLink(element, target)
            return
        }
        if selecting { return }
        if revealMouseUp(convert(event.locationInWindow, from: nil)) { return }
        if !plugins.isEmpty, plugins.contains(where: { $0.mouseUp(self, at: convert(event.locationInWindow, from: nil)) }) { return }
        if reorderMouseUp() { return }
        let release = convert(event.locationInWindow, from: nil)
        let dragged = gestureMouseUp(release, time: event.timestamp)
        if !dragged, windowPress?.hasDragged != true {
            doubleTapMouseUp(release, clicks: event.clickCount)
        }
        longPress?.cancel()
        longPress = nil
        guard let e = pressed else { return }
        pressed = nil
        let releasesAfterActivation = Self.allowsPressScaling && scalesHostLayerOnPress && e.style.pressScale != 1
        if !releasesAfterActivation { setPressed(e, false) }
        defer { if releasesAfterActivation { setPressed(e, false) } }
        if dragged {
            firedOnPress = false
            firedLongPress = false
            return
        }
        if firedLongPress {
            firedLongPress = false
            return
        }
        let activatesOnRelease = usesTableRowPointerActivation ? !e.style.tapOnPress : !firedOnPress
        firedOnPress = false
        guard activatesOnRelease else { return }
        let disabledButton = e.kind == .button && e.style.disabled
        if let l = toggleDragged, let t = draggedToggle, t.renderObject === l, e === t || t.isDescendant(of: e) {
            if !disabledButton, l.isOn != askedSide ?? (t.style.value != 0) {
                activate(e, directInput: true, turning: l.isOn)
                updateNow()
            }
            if e.style.disabled || t.style.disabled || t.style.controlled, l.isOn != (t.style.value != 0) { l.move(to: t.style.value != 0, animated: true) }
            return
        }
        guard !disabledButton, windowPress?.hasDragged != true else { return }
        let point: CGPoint?
        if let windowPress, windowPress.checksWindowHit {
            guard !event.modifierFlags.contains(.control) else { return }
            point = windowPointerHit(e, in: windowPress, at: event.locationInWindow)?.local
        } else {
            let release = convert(event.locationInWindow, from: nil)
            point = pressedHit(e, at: release)
        }
        guard let local = point else { return }
        activationEvent = event
        defer { activationEvent = nil }
        if e.kind == .pieChart {
            if let id = (e.renderObject as? PieChartLayer)?.click(at: local), let a = e.style.onChange { runtime.perform(action: a, on: e, arguments: [.string(id)]) }
            return
        }
        if let t = clickedToggle, e === t || t.isDescendant(of: e) {
            activate(e, flipping: t, directInput: true, at: local)
            return
        }
        activate(e, directInput: true, at: local)
    }

    func activate(_ e: Element, flipping t: Element, directInput: Bool = false, at local: CGPoint? = nil) {
        if runtime.hasBusy, e.isInBusySubtree || t.isInBusySubtree { return }
        guard let l = t.renderObject as? ToggleLayer, !t.style.controlled, !t.style.disabled, !e.style.disabled else {
            activate(e, directInput: directInput, at: local)
            return
        }
        let before = l.isOn
        activate(e, directInput: directInput, at: local, turning: !before)
        updateNow()
        if t.renderObject === l, l.isOn == before { l.move(to: !before, animated: true) }
    }

    public func rect(of e: Element) -> CGRect {
        let rect = renderer.contentFrameInRoot(e) ?? renderer.layerFrameInRoot(e) ?? drawnFrameInRoot(e)
        return viewRect(fromProjection: rect)
    }

    func pickSegment(_ e: Element, _ index: Int, changed: Bool) {
        activeElement = e
        if e.style.overlapping, let layer = e.renderObject as? SegmentsLayer {
            let options = LoomSegmentOption.read(e.style.steps)
            if options.indices.contains(index) {
                layer.markAccessibilitySelection(options[index].id)
            }
        }
        if changed, e.style.binding != nil || e.style.onChange != nil || e.style.onTap == nil { nativeChanged(e, .int(index)) }
        if let a = e.style.onTap { runtime.perform(action: a, on: e, arguments: [.int(index)]) }
        onSegmentPick?(e, index)
    }

    public func segmentFrames(id: String) -> [CGRect] {
        guard let e = element(id: id), e.kind == .segments else { return [] }
        if e.style.overlapping, let box = e.textLayout as? SegmentsBox {
            return box.overlappingFrames
        }
        return (e.renderObject as? SegmentsLayer)?.slotFrames ?? []
    }

    func activate(_ e: Element, directInput: Bool = false, action: Int32? = nil, at local: CGPoint? = nil, turning side: Bool? = nil) {
        if e.kind == .button && e.style.disabled || runtime.hasBusy && e.isInBusySubtree { return }
        activeElement = e
        if e.kind == .toggle, !e.style.disabled {
            let newValue = Value.bool(side ?? (e.style.value == 0))
            if e.style.binding != nil {
                runtime.writeBinding(e, newValue)
            } else if action == nil, let a = e.style.onChange {
                runtime.perform(action: a, on: e, arguments: [newValue], directInput: directInput)
                return
            }
        }
        if let a = action ?? e.style.onTap { runtime.perform(action: a, on: e, arguments: action == nil ? tapPointArguments(e, local) : [], directInput: directInput) }
    }

    private func scrub(_ e: Element, _ phase: String, _ value: Double?) {
        guard let a = e.style.onScrub, !e.style.disabled else { return }
        if phase == "start" {
            sliderScrub = SliderScrub(layer: e.renderObject as? BarLayer, action: a, rowKey: lazyRowKey(above: e))
        }
        runtime.perform(action: a, on: e, arguments: [.string(phase), value.map { .double($0) } ?? .null])
    }

    private func endDisabledScrub(_ e: Element, _ started: SliderScrub) {
        guard let layer = started.layer, layer === e.renderObject, layer.owner === e,
              isAttached(e), lazyRowKey(above: e) == started.rowKey else { return }
        if let bar = layer.linear, bar.scrubbing != nil {
            bar.scrub(nil, bounds: layer.bounds, scale: layer.contentsScale)
        }
        if scrubHover === e {
            scrubHover = nil
            scrubHoverValue = nil
        }
        if e.style.onScrub == started.action {
            runtime.perform(action: started.action, on: e, arguments: [.string("end"), .null])
        }
    }

    private func sliderLocal(_ e: Element, _ p: CGPoint) -> CGPoint? {
        e.insetsLayer ? (e.renderObject as? BarLayer)?.convert(projectedPoint(fromView: p), from: content) : nil
    }

    private func scrubValue(_ e: Element, _ local: CGPoint) -> Double {
        let fraction: Double
        if let l = e.renderObject as? BarLayer, let bar = l.linear {
            fraction = bar.scrubFraction(atX: local.x, bounds: l.bounds, scale: l.contentsScale)
        } else if let l = e.renderObject as? BarLayer {
            fraction = Double(Float(l.knobFraction(atX: local.x)))
        } else {
            fraction = Double(Float(max(0, min(1, local.x / max(1, e.frame.width)))))
        }
        return e.style.minValue + fraction * (e.style.maxValue - e.style.minValue)
    }

    private func updateScrubHover(_ p: CGPoint?) {
        let target = p.flatMap { hit(runtime.root, $0, { $0.style.onScrub != nil && $0.kind == .slider && !$0.style.disabled }) }
        if let old = scrubHover, old !== target?.0 {
            scrubHover = nil
            scrubHoverValue = nil
            if let action = old.style.onScrub { runtime.perform(action: action, on: old, arguments: [.string("hover"), .null]) }
        }
        guard let p, let (e, local) = target else { return }
        let v = scrubValue(e, sliderLocal(e, p) ?? local)
        if scrubHover === e, scrubHoverValue == v { return }
        scrubHover = e
        scrubHoverValue = v
        scrub(e, "hover", v)
    }

    private func slide(_ e: Element, _ local: CGPoint) {
        if let l = e.renderObject as? BarLayer, let bar = l.linear {
            let f = bar.fraction(atX: local.x, bounds: l.bounds, scale: l.contentsScale)
            if e.style.onScrub != nil, dragging === e {
                let v = scrubValue(e, local)
                if scrubHover === e, scrubHoverValue != v {
                    scrubHoverValue = v
                    scrub(e, "hover", v)
                }
                if !bar.live { scrub(e, "move", v) }
            }
            if !bar.live, dragging === e {
                bar.scrub(f, bounds: l.bounds, scale: l.contentsScale)
                return
            }
            setSlider(e, e.style.minValue + Double(Float(f)) * (e.style.maxValue - e.style.minValue))
            return
        }
        if e.style.knob != nil, let l = e.renderObject as? BarLayer, l.knobSize != nil {
            setSlider(e, e.style.minValue + Double(l.knobFraction(atX: local.x)) * (e.style.maxValue - e.style.minValue))
            return
        }
        let w = max(1, (e.renderObject as? CALayer)?.bounds.width ?? e.frame.width)
        var f = Double(max(0, min(1, local.x / w)))
        if e.style.lineWidth != nil { f = Double(Float(f)) }
        setSlider(e, e.style.minValue + f * (e.style.maxValue - e.style.minValue))
    }

    private func verticalKnobHit(_ e: Element, _ local: CGPoint) -> Bool {
        guard let l = e.renderObject as? BarLayer else { return false }
        return l.knob.frame.contains(local)
    }

    private func nudgeVertical(_ e: Element, by points: CGFloat) {
        guard points != 0, let g = (e.renderObject as? BarLayer)?.verticalGeometry(), g.length > 0 else { return }
        let span = e.style.maxValue - e.style.minValue
        guard span > 0 else { return }
        let id = ObjectIdentifier(e)
        let current = sliderPending.flatMap { $0.id == id && runtime.hasPendingChanges ? $0.fraction : nil } ?? (e.style.value - e.style.minValue) / span
        let f = max(0, min(1, current + Double(points / g.length)))
        sliderPending = (id, f)
        setSlider(e, e.style.minValue + f * span)
    }

    private func clickVertical(_ e: Element, _ local: CGPoint) {
        guard let g = (e.renderObject as? BarLayer)?.verticalGeometry(), g.length > 0 else { return }
        let span = e.style.maxValue - e.style.minValue
        var fromTop = Double((local.y - g.top) / g.length)
        if let step = e.style.step, step > 0, span > 0 {
            let unit = step / span
            fromTop = (fromTop / unit).rounded() * unit
        }
        setSlider(e, e.style.minValue + max(0, min(1, 1 - fromTop)) * span)
    }

    private func verticalSliderWheel(_ event: NSEvent, at p: CGPoint) -> Bool {
        guard renderer.hasVerticalSlider, let (e, _) = hit(runtime.root, p, { $0.kind == .slider && $0.style.vertical && self.isInteractive($0) }) else { return false }
        if !e.style.disabled { nudgeVertical(e, by: event.scrollingDeltaY) }
        return true
    }

    func setSlider(_ e: Element, _ value: Double) {
        guard !e.style.disabled else { return }
        if e.style.binding != nil {
            runtime.writeBinding(e, .double(value))
        } else if let a = e.style.onChange {
            runtime.perform(action: a, on: e, arguments: [.double(value)])
        }
    }

    func sliderStep(_ e: Element) -> Double {
        e.style.step ?? (e.style.maxValue - e.style.minValue) / 20
    }

    public override func scrollWheel(with event: NSEvent) {
        if tokenFieldScrollWheel(event) { return }
        if onHostScrollWheel?(event) == true { return }
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        scrollWheel(with: event, at: convert(event.locationInWindow, from: nil))
    }

    public override func magnify(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if !gestureMagnify(event, at: convert(event.locationInWindow, from: nil)), onHostMagnify?(event) != true { super.magnify(with: event) }
    }

    public func routeGameKey(_ event: NSEvent, down: Bool) {
        if down, event.keyCode == 53 { releasePointerLock() }
        if plugins.contains(where: { down ? $0.keyDown(self, event: event) : $0.keyUp(self, event: event) }) { return }
        let name = LoomPlugins.keyName(event)
        if down {
            if focusTakesKey(name) { keyDown(with: event) }
            else { _ = handle("key", [.string(name), LoomView.keyModifiers(event.modifierFlags), .bool(event.isARepeat)]) }
        } else {
            _ = handle("keyUp", [.string(name)])
        }
    }

    public override func keyUp(with event: NSEvent) {
        if !plugins.isEmpty, plugins.contains(where: { $0.keyUp(self, event: event) }) { return }
        super.keyUp(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        if let documentTextInput {
            if !hasMarkedText(), documentTextInput.handleKey(event) { return }
            if inputContext?.handleEvent(event) != true { super.keyDown(with: event) }
            return
        }
        if event.keyCode == 53 { releasePointerLock() }
        if !plugins.isEmpty, plugins.contains(where: { $0.keyDown(self, event: event) }) { return }
        if routesKeys, let name = LoomView.keyName(event) ?? (routesShortcutKeys ? LoomView.shortcutKeyName(event) : nil), !focusTakesKey(name),
           handleTaking("key", [.string(name), LoomView.keyModifiers(event.modifierFlags), .bool(event.isARepeat)], directInput: routesShortcutKeys && !event.isARepeat) { return }
        if focused == nil, layerScrollMotion.keyDown(event) { return }
        switch event.keyCode {
        case 48:
            moveFocus(forward: !event.modifierFlags.contains(.shift))
        case 49, 36, 76:
            if let e = focused, e.kind == .toggle {
                activate(e, flipping: e, directInput: !event.isARepeat)
            } else if let e = focused { activate(e, directInput: !event.isARepeat) } else { super.keyDown(with: event) }
        case 123, 124:
            if let e = focused, isBusy(e) { return }
            let towardsMaximum = (event.keyCode == 124) != (focused?.style.flipsForRightToLeft == true)
            if let e = focused, e.kind == .slider {
                let step = sliderStep(e)
                setSlider(e, max(e.style.minValue, min(e.style.maxValue, e.style.value + (towardsMaximum ? step : -step))))
            } else if let e = focused, e.kind == .stepSlider {
                stepSlider(e, by: towardsMaximum ? 1 : -1)
            } else { super.keyDown(with: event) }
        case 125, 126:
            if let e = focused, e.kind == .slider, e.style.vertical {
                if isBusy(e) { return }
                let step = event.keyCode == 126 ? sliderStep(e) : -sliderStep(e)
                setSlider(e, max(e.style.minValue, min(e.style.maxValue, e.style.value + step)))
            } else { super.keyDown(with: event) }
        case 53:
            focus(nil)
        default:
            super.keyDown(with: event)
        }
    }

    public override func smartMagnify(with event: NSEvent) {
        if onHostMagnify?(event) != true { super.smartMagnify(with: event) }
    }

    public override func rotate(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if !gestureRotate(event, at: convert(event.locationInWindow, from: nil)) { super.rotate(with: event) }
    }

    public func scrollWheel(with event: NSEvent, scrolling e: Element) {
        if e.rendered, shouldScroll?(event) ?? true, layerScrollMotion.wheel(event, at: .zero, scrolling: e) { return }
        scrollWheel(with: event)
    }

    public func scrollWheel(with event: NSEvent, at p: CGPoint) {
        pendingReveal = nil
        if runtime.hasSwallowsScroll, !paging.isPaging, topmostHit(at: p, hasGuard: { $0.style.swallowsScroll }) { return }
        if runtime.scrollHandlers, gestureScroll(event, at: p) { return }
        if handleRevealScrollWheel(event, at: p) {
            if event.phase == .mayBegin, shouldScroll?(event) ?? true { _ = layerScrollMotion.wheel(event, at: p, scrolling: nil) }
            return
        }
        scrollWheelAfterReveal(event, at: p)
    }

    func scrollWheelAfterReveal(_ event: NSEvent, at p: CGPoint) {
        if !plugins.isEmpty, plugins.contains(where: { $0.scrollWheel(self, at: p, event: event) }) { return }
        if verticalSliderWheel(event, at: p) { return }
        if swipeScrollWheel(event, at: p) { return }
        if pagerScrollWheel(event, at: p) { return }
        if segmentsScrollWheel(event, at: p) { return }
        scrollWheelPastSegments(event, at: p)
    }

    private func segmentsLayer(at p: CGPoint) -> SegmentsLayer? {
        guard renderer.segmentsCount > 0, let (e, _) = hit(runtime.root, p, { $0.kind == .segments }) else { return nil }
        return e.renderObject as? SegmentsLayer
    }

    private func segmentsScrollWheel(_ event: NSEvent, at p: CGPoint) -> Bool {
        switch segmentsWheel.route(event, target: { segmentsLayer(at: p) }) {
        case .consumed:
            return true
        case let .passes(earlier):
            for event in earlier { scrollWheelPastSegments(event, at: p) }
            return false
        }
    }

    private func scrollWheelPastSegments(_ event: NSEvent, at p: CGPoint) {
        if let strip = horizontalTarget(event, at: p) {
            guard shouldScroll?(event) ?? true else { return }
            let previous = strip.scrollOffset.x
            scroll(strip, byX: LoomLayerScrolling.wheelDistance(event, strip: strip))
            if strip.scrollOffset.x != previous { refreshHover(scrolled: strip) }
            return
        }
        if !releasedStripEvents.isEmpty {
            let events = releasedStripEvents
            releasedStripEvents.removeAll()
            for earlier in events where shouldScroll?(earlier) ?? true { _ = layerScrollMotion.wheel(earlier, at: p, scrolling: nil) }
        }
        guard shouldScroll?(event) ?? true else { return }
        if layerScrollMotion.wheel(event, at: p, scrolling: nil) { return }
        if onUnconsumedScrollWheel?(event) == true { return }
        super.scrollWheel(with: event)
    }

    func swipeScrollWheel(_ event: LoomInputEvent, at p: CGPoint) -> Bool {
        switch event.eventPhase {
        case .began:
            swipeDeltaX = 0
            let vertical = abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)
            swipeTarget = vertical ? nil : hit(runtime.root, p, { $0.style.onSwipe != nil && !$0.style.disabled })?.0
            return swipeTarget != nil && event.scrollingDeltaY == 0
        case .changed:
            guard swipeTarget != nil else { return false }
            if swipeDeltaX == 0, abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) {
                swipeTarget = nil
                return false
            }
            swipeDeltaX += event.scrollingDeltaX
            return swipeDeltaX != 0
        case .ended:
            guard let e = swipeTarget else { return false }
            swipeTarget = nil
            let dx = swipeDeltaX
            swipeDeltaX = 0
            guard abs(dx) > 50, !e.style.disabled, let action = e.style.onSwipe else { return true }
            runtime.perform(action: action, on: e, arguments: [.int((dx > 0) != e.rightToLeft ? -1 : 1)])
            return true
        case .cancelled:
            swipeTarget = nil
            swipeDeltaX = 0
            return false
        default:
            return false
        }
    }

    private let warmQueue = DispatchQueue(label: "loom.text.warm", qos: .userInitiated)
    private struct WarmTemplate {
        let expr: Expr
        let key: TextKey
        let widths: [CGFloat]
        let spansInk: ColorRef?
    }
    private struct WarmState {
        var upTo: [ObjectIdentifier: Int] = [:]
        var downTo: [ObjectIdentifier: Int] = [:]
        var widths: [ObjectIdentifier: [CGFloat]] = [:]
        var inputs: [ObjectIdentifier: (row: ObjectIdentifier, version: Int)] = [:]
        var templates: [ObjectIdentifier: [WarmTemplate]] = [:]

        func viewportsAhead(_ id: ObjectIdentifier) -> Int {
            templates[id]?.contains { $0.spansInk != nil } == true ? 3 : 4
        }
    }
    private var warm = WarmState()

    func waitForTextWarming() { warmQueue.sync {} }

    public func waitForBackgroundWork() {
        warmQueue.sync {}
        LoomView.shapingQueue.sync {}
        FlatRasterizer.shared.waitForPending()
        TextRasterizer.shared.waitForPending()
    }

    private func forgetWarmRanges() {
        var fresh = WarmState()
        swap(&fresh, &warm)
    }

    private func warmTexts(_ fe: Element, around index: Int, viewportRows: Int) {
        guard let row = fe.children.first else { return }
        let id = ObjectIdentifier(fe)
        var w = WarmState()
        swap(&w, &warm)
        defer { swap(&w, &warm) }
        let slack = viewportRows / 2
        let sameInputs = w.inputs[id].map { $0.row == ObjectIdentifier(row) && $0.version == textSystem.learnedVersion } ?? false
        if sameInputs, let up = w.upTo[id], let down = w.downTo[id], up >= index + viewportRows * w.viewportsAhead(id) - slack, down <= max(0, index - viewportRows * 3 + slack) { return }
        let templates: [WarmTemplate]
        if sameInputs, let cached = w.templates[id] {
            templates = cached
        } else {
            var found: [WarmTemplate] = []
            row.forEachDescendant { d in
                guard d.locals.count == row.locals.count else { return }
                if let x = runtime.spansExpr(of: d) {
                    if let box = d.textLayout as? TextBox, box.wrapped, box.key.host == nil, box.width < .greatestFiniteMagnitude {
                        textSystem.learn(d.node, box.width)
                    }
                    let widths = textSystem.learnedWidths(d.node)
                    guard widths.count == 1, d.style.counter.isEmpty, d.style.secretText.isEmpty else { return }
                    let ink: ColorRef = d.effectiveForeground ?? .token("text")
                    found.append(WarmTemplate(expr: x, key: TextSystem.key(text: "", like: d), widths: widths, spansInk: ink))
                    return
                }
                guard let x = runtime.textExpr(of: d) else { return }
                let key = TextSystem.key(text: "", like: d)
                guard canShapeInBackground(key) else { return }
                found.append(WarmTemplate(expr: x, key: key, widths: textSystem.learnedWidths(d.node), spansInk: nil))
            }
            w.inputs[id] = (ObjectIdentifier(row), textSystem.learnedVersion)
            w.templates[id] = found
            templates = found
        }
        guard !templates.isEmpty else { return }
        var signature: [CGFloat] = []
        for t in templates {
            signature += t.widths
            signature.append(-1)
        }
        if w.widths[id] != signature {
            w.widths[id] = signature
            w.upTo[id] = nil
            w.downTo[id] = nil
        }
        let ahead = index + viewportRows * w.viewportsAhead(id)
        let behind = max(0, index - viewportRows * 3)
        let up = w.upTo[id] ?? index
        let down = w.downTo[id] ?? index
        var ranges: [Range<Int>] = []
        if ahead > up { ranges.append(max(up, index)..<ahead) }
        if behind < down { ranges.append(behind..<min(down, index)) }
        guard !ranges.isEmpty else { return }
        w.upTo[id] = max(up, ahead)
        w.downTo[id] = min(down, behind)
        var jobs: [([Value], [[Value]])] = []
        for r in ranges { if let src = runtime.rowTextSources(fe, range: r) { jobs.append((src.slots, src.rows)) } }
        let env = runtime.environment
        let program = runtime.document.exprs
        let text = textSystem
        let generation = text.currentGeneration
        warmQueue.async {
            var keys: [(key: TextKey, widths: [CGFloat])] = []
            var wrapped: [(key: TextKey, width: CGFloat)] = []
            for (slots, rows) in jobs {
                for locals in rows {
                    for t in templates {
                        let value = VM.eval(t.expr, slots: slots, locals: locals, env: env, program: program)
                        guard let ink = t.spansInk else {
                            var key = t.key
                            key.text = value.text
                            keys.append((key, t.widths))
                            continue
                        }
                        guard !value.isNull, LoomHostText.id(value) == nil, LoomSpans.parse(value).images.isEmpty else { continue }
                        let key = TextSystem.key(spans: value, from: t.key, ink: ink)
                        for width in t.widths { wrapped.append((key, width)) }
                    }
                }
            }
            text.warm(keys, generation: generation)
            text.warmWrapped(wrapped, generation: generation)
        }
    }

    private var lazyGridMargin: CGFloat?
    var storedLazyMargin: CGFloat = 1.5
    public var lazyMargin: CGFloat {
        get { storedLazyMargin }
        set { storedLazyMargin = newValue }
    }
    var storedPrewarmsListText: Bool = true
    public var prewarmsListText: Bool {
        get { storedPrewarmsListText }
        set { storedPrewarmsListText = newValue }
    }
    public var prefersSharedTextRasters: Bool {
        get { renderer.prefersSharedTextRasters }
        set { renderer.prefersSharedTextRasters = newValue }
    }
    public func preferLayerBackedListRendering() {
        renderer.flattenRows = false
        renderer.flattenDrawnBoxes = false
        renderer.prefersSharedTextRasters = false
    }
    var storedLazyViewportPadding: CGFloat = 0.25
    public var lazyViewportPadding: CGFloat {
        get { storedLazyViewportPadding }
        set { storedLazyViewportPadding = newValue.isFinite ? min(max(0, newValue), 0.25) : 0.25 }
    }
    public var mediaFollowsScroll = false {
        didSet {
            guard oldValue != mediaFollowsScroll else { return }
            renderer.followsMedia = mediaFollowsScroll
            guard committed else { return }
            renderer.detach(runtime.root)
            update(force: true)
        }
    }
    public var retainsFollowedMedia = false
    public var retainsFollowedMediaControl: ((LoomNativeControl) -> Bool)?
    public var liftsContentOverMedia = false {
        didSet {
            guard oldValue != liftsContentOverMedia else { return }
            renderer.liftsOverMedia = liftsContentOverMedia && LoomOverMediaMark.enabled
            renderer.overMedia.removeAll()
            guard committed else { return }
            renderer.detach(runtime.root)
            update(force: true)
        }
    }
    public var pausesWhenInactive = false {
        didSet {
            guard oldValue != pausesWhenInactive else { return }
            syncInactivePause()
        }
    }
    public var inactivePauseRootId: String? {
        didSet {
            guard oldValue != inactivePauseRootId else { return }
            resetInactivePause()
            syncInactivePause()
        }
    }
    var inactivePaused = false
    var pressedGlass: [ObjectIdentifier: LoomPressedGlass] = [:]
    var inactivePausedLayers: NSHashTable<CALayer> { renderer.pausedLayers }
    public var mediaScrollOverlay: NSView? {
        didSet {
            guard oldValue !== mediaScrollOverlay else { return }
            oldValue?.removeFromSuperview()
            installMediaScrollOverlay()
        }
    }
    var mediaContainers = LoomMediaContainers<LoomMediaScrollContainer>()
    public var renderMargins: (create: CGFloat, keep: CGFloat) {
        get { (renderer.createMargin, renderer.keepMargin) }
        set {
            renderer.createMargin = newValue.create
            renderer.keepMargin = max(newValue.create, newValue.keep)
            renderer.prefetchSlack = min(Renderer.defaultPrefetchSlack, max(0, renderer.keepMargin - newValue.create))
        }
    }
    var storedLazyRefill: CGFloat = 1
    public var lazyRefill: CGFloat {
        get { storedLazyRefill }
        set { storedLazyRefill = newValue }
    }
    var storedLazyKeep: CGFloat = 4
    public var lazyKeep: CGFloat {
        get { storedLazyKeep }
        set { storedLazyKeep = newValue }
    }
    var storedLazyGridKeep: CGFloat = 1.5
    public var lazyGridKeep: CGFloat {
        get { storedLazyGridKeep }
        set { storedLazyGridKeep = newValue }
    }
    var storedPrefetchBudget: Int = 6
    public var prefetchBudget: Int {
        get { storedPrefetchBudget }
        set { storedPrefetchBudget = newValue }
    }
    public var prefetchSlice: Double = 0.001
    var storedCoalescesListScrollUpdates = true
    public var coalescesListScrollUpdates: Bool {
        get { storedCoalescesListScrollUpdates }
        set {
            storedCoalescesListScrollUpdates = newValue
            listScrollWindow = nil
        }
    }
    public var animatesEnteringListMoves = false
    public var crossfadesListMoves = false
    public var fadesOffscreenListMoves = false
    private var tracksListMoveRows: Bool { crossfadesListMoves || fadesOffscreenListMoves }
    public var listMoveBackdrop: String?

    public var rigidListRows: Bool {
        get { renderer.rigidListRows }
        set { renderer.rigidListRows = newValue }
    }

    private var prefetchScheduled = false
    private var prefetchPending = false
    private var prefetchSettled = false
    var hasPendingPrefetch: Bool { prefetchPending || prefetchScheduled }
    private var listScrollWindow: (scroll: ObjectIdentifier, offsets: Range<CGFloat>)?

    private func schedulePrefetch() {
        guard prefetchPending, !prefetchScheduled, !isLiveResizing else { return }
        prefetchScheduled = true
        let pass: () -> Void = { [weak self] in self?.prefetchPass() }
        let requestsFrame = prefetchSettled
        if LoomFrameCommit.deferWork(requestsFrame: requestsFrame, pass) { return }
        RunLoop.main.perform(inModes: [.common]) {
            if LoomFrameCommit.deferWork(requestsFrame: requestsFrame, pass) { return }
            pass()
        }
    }

    private func prefetchPass() {
        prefetchScheduled = false
        completeHeldUpdate()
        let t0 = CACurrentMediaTime()
        defer {
            let ms = (CACurrentMediaTime() - t0) * 1000
            metrics.idleWork += ms
            if ms > 2 { metrics.idlePassesOver2ms += 1 }
            if ms > 4 { metrics.idlePassesOver4ms += 1 }
        }
        metrics.idlePasses += 1
        let offsets = scrollOffsetsBeforeSettle()
        let glide = glideScrollPath()
        var removed = settleLazyRows(prefetch: true)
        let compensated = compensateSettle(offsets, removed: &removed, prefetch: true)
        runtime.mergeLazyRowRemovals(into: &removed)
        defer { if compensated { renderer.clearRowShifts() }; renderer.compensateShifts = false }
        if let glide, !compensated, !runtime.hasPendingChanges, prefetchNear || layersPending || removed.contains(where: hasRowProjection),
           renderer.detachesInPlace(removed),
           let layer = glide.scroll.renderObject as? ScrollLayer, layer.glideTrack != nil,
           onlyScrollTouched(glide.scroll, glide.path), let scoped = renderer.scopedScrollHost(glide.scroll) {
            listScrollWindow = nil
            layersPending = false
            metrics.idleRenders += 1
            let r0 = CACurrentMediaTime()
            renderGlideScroll(glide.scroll, layer, host: scoped.host, offset: scoped.offset, path: glide.path, removed: removed, asyncText: true)
            metrics.idleRender += (CACurrentMediaTime() - r0) * 1000
            if coalescesListScrollUpdates, listWindowEligible, let offsets = listScrollOffsets(glide.scroll) {
                listScrollWindow = (ObjectIdentifier(glide.scroll), offsets)
            }
        } else if !compensated, !runtime.hasPendingChanges, prefetchNear || layersPending || removed.contains(where: hasRowProjection),
                  let plain = glideScrollPath(requiresGlide: false), renderer.detachesInPlace(removed),
                  let layer = plain.scroll.renderObject as? ScrollLayer,
                  onlyScrollTouched(plain.scroll, plain.path), let scoped = renderer.scopedScrollHost(plain.scroll) {
            listScrollWindow = nil
            layersPending = false
            metrics.idleRenders += 1
            let r0 = CACurrentMediaTime()
            renderGlideScroll(plain.scroll, layer, host: scoped.host, offset: scoped.offset, path: plain.path, removed: removed, asyncText: true)
            metrics.idleRender += (CACurrentMediaTime() - r0) * 1000
            if coalescesListScrollUpdates, listWindowEligible, let offsets = listScrollOffsets(plain.scroll) {
                listScrollWindow = (ObjectIdentifier(plain.scroll), offsets)
            }
        } else if compensated || prefetchNear || runtime.hasPendingChanges || layersPending || removed.contains(where: hasRowProjection) {
            listScrollWindow = nil
            layersPending = false
            metrics.idleRenders += 1
            let scroll = firstScroll()
            if let scroll { var p: Element? = scroll; while let x = p { x.touched = true; p = x.parent } }
            let r0 = CACurrentMediaTime()
            renderer.render(runtime.root, removed: removed, animation: 0, asyncText: true)
            if !interactionHidden.isEmpty { applyInteractionHidden() }
            if inactivePaused { syncInactivePause() }
            metrics.idleRender += (CACurrentMediaTime() - r0) * 1000
            syncFields(resizeOnly: !updatesNativeContentOnScroll, allowFollowedMediaSkip: true)
            if coalescesListScrollUpdates, listWindowEligible, let scroll, let offsets = listScrollOffsets(scroll) {
                listScrollWindow = (ObjectIdentifier(scroll), offsets)
            }
        }
        guard finishLazyRowRemovals(removed) else { return }
        if !prefetchPending { prefetchSettled = true }
        schedulePrefetch()
    }

    private func hasRowProjection(_ root: Element) -> Bool {
        root.rendered || root.renderObject != nil || root.children.contains(where: hasRowProjection)
    }

    private var prefetchNear = false
    private var layersPending = false

    public struct LoomScrollPosition: Equatable {
        public var key: Value
        public var offset: CGFloat
        public init(key: Value, offset: CGFloat) {
            self.key = key
            self.offset = offset
        }
    }

    private var heldPosition: LoomHeldRow?
    private var heldPositionMoved = false

    public func scrollPosition() -> LoomScrollPosition? {
        guard let s = firstScroll() else { return nil }
        return scrollPosition(of: s)
    }

    public func scrollPosition(of s: Element) -> LoomScrollPosition? {
        for fe in runtime.lazyForEaches {
            guard let (sc, top) = verticalListTop(fe), sc === s else { continue }
            if let (key, offset) = LoomRowSearch.firstShown(in: fe, from: s.scrollOffset.y - top, height: s.frame.height, key: { runtime.rowKey(of: $0) }) {
                return LoomScrollPosition(key: key, offset: top + offset - s.scrollOffset.y)
            }
        }
        return nil
    }

    public func scrollPosition(id: String) -> LoomScrollPosition? {
        scrollElement(id: id).flatMap { scrollPosition(of: $0) }
    }

    public func setScrollPosition(_ position: LoomScrollPosition?) {
        setScrollPosition(position, updateImmediately: true)
    }

    public func setScrollPosition(_ position: LoomScrollPosition?, updateImmediately: Bool) {
        #if DEBUG
        if LoomView.anchorLog { NSLog("loom.anchor hold %@ offset %.1f", position.map { "\($0)" } ?? "release", firstScroll()?.scrollOffset.y ?? -1) }
        #endif
        heldPosition = position.map { LoomHeldRow(key: $0.key, offset: $0.offset) }
        guard updateImmediately, position != nil, committed else { return }
        update(force: false)
    }

    public func setScrollPosition(_ position: LoomScrollPosition?, in scroll: Element, updateImmediately: Bool = true) {
        let key = ObjectIdentifier(scroll)
        if let position {
            heldScrolls[key] = HeldScroll(scroll: scroll, row: LoomHeldRow(key: position.key, offset: position.offset))
        } else {
            heldScrolls[key] = nil
        }
        guard updateImmediately, position != nil, committed else { return }
        update(force: false)
    }

    @discardableResult
    public func setScrollPosition(_ position: LoomScrollPosition?, inScrollWithID id: String, updateImmediately: Bool = true) -> Bool {
        guard let scroll = scrollElement(id: id) else { return false }
        setScrollPosition(position, in: scroll, updateImmediately: updateImmediately)
        return true
    }

    public func anchorNextUpdate(_ position: LoomScrollPosition, in scroll: Element) {
        heldScrolls[ObjectIdentifier(scroll)] = HeldScroll(scroll: scroll, row: LoomHeldRow(key: position.key, offset: position.offset), movesRows: true)
    }

    private var heldScrollsMoveRows: Bool {
        !heldScrolls.isEmpty && heldScrolls.values.contains { $0.movesRows }
    }

    private func releaseRowMovingHolds() {
        heldScrolls = heldScrolls.filter { !$0.value.movesRows }
    }

    @inline(__always) func heldBlocksFastPath(_ scroll: Element) -> Bool {
        (heldPosition != nil && scroll === firstScroll()) || (!heldScrolls.isEmpty && heldScrolls[ObjectIdentifier(scroll)] != nil)
    }

    func releaseHeldPositionForNavigation(_ scroll: Element? = nil) {
        if heldPosition != nil, scroll == nil || scroll === firstScroll() { releaseHeldPosition() }
        guard !heldScrolls.isEmpty else { return }
        if let scroll { heldScrolls[ObjectIdentifier(scroll)] = nil } else { heldScrolls.removeAll() }
    }

    private func releaseHeldPosition() {
        heldPosition = nil
    }

    private func rebaseHeldPosition() {
        guard let held = heldPosition, let s = firstScroll(), let offset = held.settledOffset(in: s, of: runtime) else { return }
        heldPosition?.offset = offset
    }

    private func rebaseHeldScrolls() {
        for (key, held) in heldScrolls {
            guard let s = held.scroll else {
                heldScrolls[key] = nil
                continue
            }
            if let offset = held.row.settledOffset(in: s, of: runtime) { heldScrolls[key]?.row.offset = offset }
        }
    }

    @discardableResult
    private func applyHeldPosition() -> Bool {
        var applied = false
        if let held = heldPosition, let s = firstScroll(), let place = held.place(in: s, of: runtime) {
            heldPosition?.index = place.index
            if let target = place.target {
                setAnchoredOffset(s, target)
                applied = true
            }
        }
        if !heldScrolls.isEmpty, applyHeldScrolls() { applied = true }
        if applied { heldPositionMoved = true }
        return applied
    }

    private func applyHeldScrolls() -> Bool {
        var applied = false
        for (key, held) in heldScrolls {
            guard let s = held.scroll else {
                heldScrolls[key] = nil
                continue
            }
            guard let place = held.row.place(in: s, of: runtime) else { continue }
            heldScrolls[key]?.row.index = place.index
            if let target = place.target {
                setAnchoredOffset(s, target)
                applied = true
            }
        }
        return applied
    }

    private var settleAnchors: [ObjectIdentifier: Element] = [:]

    func verticalListTop(_ fe: Element) -> (scroll: Element, top: CGFloat)? { fe.verticalListPlace }

    private var scrollListsCache: (generation: Int, scroll: ObjectIdentifier, lists: [Element])?

    private func lazyLists(in s: Element) -> [Element] {
        let generation = runtime.lazyListGeneration
        if let c = scrollListsCache, c.generation == generation, c.scroll == ObjectIdentifier(s) { return c.lists }
        let lists = runtime.lazyForEaches.filter { verticalListTop($0)?.scroll === s }
        scrollListsCache = (runtime.lazyListGeneration, ObjectIdentifier(s), lists)
        return lists
    }

    func capturePins(limit: Int = LoomScrollPin.rowLimit, only: Element? = nil, excluding: Set<ObjectIdentifier> = []) -> [LoomScrollPin] {
        guard !renderer.scrolls.isEmpty else { return [] }
        var pins: [LoomScrollPin] = []
        for s in only.map({ [$0] }) ?? Array(renderer.scrolls.values) where s.kind == .scroll && s.rendered && !excluding.contains(ObjectIdentifier(s)) {
            pins.append(LoomScrollPin(s, held: (heldPosition != nil && s === firstScroll()) || (!heldScrolls.isEmpty && heldScrolls[ObjectIdentifier(s)] != nil)))
        }
        guard !pins.isEmpty else { return pins }
        for fe in only.map({ lazyLists(in: $0) }) ?? runtime.lazyForEaches {
            guard LoomScrollPin.hasPlacedRows(fe), let (s, top) = verticalListTop(fe), let k = pins.firstIndex(where: { $0.scroll === s }), pins[k].takesRows else { continue }
            var shown = pins[k].offset
            if let l = s.renderObject as? ScrollLayer, l.hasResiduals { shown += l.residualOffsetY() }
            pins[k].pinRows(of: fe, top: top, shownOffset: shown, settled: settleAnchors.isEmpty ? nil : settleAnchors[ObjectIdentifier(s)], limit: limit)
        }
        for k in pins.indices { pins[k].sortRows() }
        return pins
    }

    #if DEBUG
    static let anchorLog = ProcessInfo.processInfo.environment["TG_LOOM_ANCHOR_LOG"] == "1"

    private func logAnchor(_ phase: String, _ p: LoomScrollPin, row: Element?, old: CGFloat?, new: CGFloat?, target: CGFloat?) {
        let key = row.flatMap { runtime.rowKey(of: $0)?.text } ?? "-"
        let index = row?.locals.last?.asInt.map(String.init) ?? "-"
        func f(_ v: CGFloat?) -> String { v.map { String(format: "%.1f", $0) } ?? "-" }
        let delta = old.flatMap { o in new.map { $0 - o } }
        NSLog("loom.anchor %@ layer row %@ #%@ y %@ -> %@ pin delta %@ offset %@ -> %@ (correction %@) content %@ edge %d held %d", phase, key, index, f(old), f(new), f(delta), f(p.offset), f(target ?? p.scroll.scrollOffset.y), f(target.map { $0 - p.scroll.scrollOffset.y }), f(p.scroll.contentSize.height), p.edge ? 1 : 0, p.held ? 1 : 0)
    }

    #endif

    @discardableResult
    func applyPins(_ pins: [LoomScrollPin], keep: Bool = false, excluding movedRows: Set<ObjectIdentifier> = []) -> Bool {
        var moved = false
        #if DEBUG
        if LoomView.anchorLog { for p in pins where p.edge || p.rows.isEmpty { logAnchor(keep ? "update" : "layout", p, row: nil, old: nil, new: nil, target: nil) } }
        #endif
        for p in pins where !p.edge && !p.rows.isEmpty {
            let s = p.scroll
            guard let (index, y) = p.survivor(excluding: movedRows) else {
                #if DEBUG
                if LoomView.anchorLog { logAnchor(keep ? "update-lost" : "layout-lost", p, row: p.rows.first?.row, old: p.rows.first?.y, new: nil, target: nil) }
                #endif
                continue
            }
            let anchor = p.rows[index]
            if keep { settleAnchors[ObjectIdentifier(s)] = anchor.row }
            let target = p.target(keeping: index, at: y)
            #if DEBUG
            if LoomView.anchorLog { logAnchor(keep ? "update" : "layout", p, row: anchor.row, old: anchor.y, new: y, target: target) }
            #endif
            guard target != s.scrollOffset.y else { continue }
            setAnchoredOffset(s, target)
            moved = true
        }
        return moved
    }

    private typealias ListMove = LoomListMove

    private func captureListMoves(_ moves: [LoomLazyRowMove]) -> [ListMove] {
        guard (animatesEnteringListMoves || tracksListMoveRows), !moves.isEmpty else { return [] }
        var seen: [ObjectIdentifier: Set<Value>] = [:]
        return moves.compactMap { move in
            guard seen[ObjectIdentifier(move.list), default: []].insert(move.key).inserted,
                  tracksListMoveRows || move.row.map(hasRowProjection) != true,
                  let (scroll, top) = verticalListTop(move.list) else { return nil }
            return ListMove(move, in: scroll, top: top)
        }
    }

    private func listMoveCrossfades(_ moves: [ListMove]) -> [LoomListRowCrossfade] {
        moves.compactMap { move in
            guard let (scroll, top) = verticalListTop(move.list),
                  let index = runtime.lazyIndex(of: move.key, in: move.list, hint: move.oldRow?.locals.last?.asInt),
                  let travel = move.travel(to: index, in: scroll, top: top), travel.crossfades(whenSeenThroughout: crossfadesListMoves) else { return nil }
            return LoomListRowCrossfade(outgoing: move.oldRow, incoming: travel.endsOnScreen ? move.list.lazyRows?[index] : nil,
                                         visibleOrigin: travel.startsOnScreen, scrollShift: scroll.scrollOffset.y - move.oldScrollOffset)
        }
    }

    private func listMoveRowOwner(_ element: Element) -> ObjectIdentifier? {
        var child = element
        while let parent = child.parent {
            if parent.isLazy { return ObjectIdentifier(child) }
            child = parent
        }
        return nil
    }

    private func retireListMoveNatives(_ moves: [LoomListRowCrossfade]) {
        guard !moves.isEmpty, !natives.isEmpty else { return }
        func projectedLayer(_ element: Element) -> CALayer? {
            if let layer = element.renderObject as? CALayer, layer.superlayer != nil { return layer }
            for child in element.children {
                if let layer = projectedLayer(child) { return layer }
            }
            return nil
        }
        var byRow: [ObjectIdentifier: LoomListRowCrossfade] = [:]
        for move in moves {
            if let row = move.outgoing { byRow[ObjectIdentifier(row)] = move }
        }
        for (id, stamp) in nativeStamps {
            guard let rowID = stamp.listRow, let move = byRow[rowID], let native = natives.removeValue(forKey: id) else { continue }
            nativeStamps.removeValue(forKey: id)
            dropNativeSnapshot(id)
            mediaRects.removeValue(forKey: id)
            clipOwners.removeValue(forKey: id)
            nativeExits.removeValue(forKey: id)
            followFast.removeValue(forKey: id)
            hostSlots.removeValue(forKey: id)
            if move.visibleOrigin, let row = move.outgoing, let target = projectedLayer(row),
               let layer = native.view.layer, let host = layer.superlayer,
               let pixels = LoomCardFlip.snapshot(layer) {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                let snapshot = CALayer()
                snapshot.frame = host.convert(layer.presentation()?.frame ?? layer.frame, to: target)
                snapshot.contents = pixels
                snapshot.contentsScale = layer.contentsScale
                target.addSublayer(snapshot)
                CATransaction.commit()
            }
            native.view.removeFromSuperview()
        }
    }

    private func fadeInListMoves(_ moves: [LoomListRowCrossfade], duration: Double) {
        guard !moves.isEmpty else { return }
        let curve = LoomCurve(kind: .timing("easeOut"), duration: duration, delay: 0)
        var layers: [CALayer] = []
        func collect(_ element: Element, insideLayer: Bool = false) {
            let layer = element.renderObject as? CALayer
            let attached = layer?.superlayer != nil
            if !insideLayer, let layer, attached { layers.append(layer) }
            if let native = natives[ObjectIdentifier(element)]?.view, native.superview != nil,
               let layer = native.layer { layers.append(layer) }
            for child in element.children { collect(child, insideLayer: insideLayer || attached) }
        }
        for move in moves {
            if let row = move.incoming { collect(row) }
        }
        let fadingLayers = Set(layers.map(ObjectIdentifier.init))
        for layer in layers {
            var parent = layer.superlayer
            while let ancestor = parent, !fadingLayers.contains(ObjectIdentifier(ancestor)) { parent = ancestor.superlayer }
            if parent == nil { Renderer.fadeInListMove(layer, curve: curve) }
        }
    }

    static let listMoveBackdropKey = "loom.listMove.backdrop"
    static let listMoveRaiseKey = "loom.listMove.raise"

    private func liftListMoves(_ moves: [LoomLazyRowMove]) {
        guard !moves.isEmpty, let token = listMoveBackdrop, let color = appliedTheme.colorOrNil(.token(token)) else { return }
        var seen: [ObjectIdentifier: Set<Value>] = [:]
        func slide(of layer: CALayer) -> CAAnimation? {
            var longest: CAAnimation?
            for key in layer.animationKeys() ?? [] {
                guard let motion = layer.animation(forKey: key) as? CAPropertyAnimation, motion.keyPath == "position" else { continue }
                if longest.map({ $0.duration < motion.duration }) ?? true { longest = motion }
            }
            return longest
        }
        func lift(_ layer: CALayer) {
            guard let motion = slide(of: layer) else { return }
            let own = layer.backgroundColor?.alpha ?? 0
            if own < 1 {
                let backdrop = CABasicAnimation(keyPath: "backgroundColor")
                backdrop.fromValue = color
                backdrop.toValue = color
                backdrop.beginTime = motion.beginTime
                backdrop.duration = motion.duration
                layer.add(backdrop, forKey: Self.listMoveBackdropKey)
            }
            let raise = CABasicAnimation(keyPath: "zPosition")
            raise.fromValue = layer.zPosition + 1
            raise.toValue = layer.zPosition + 1
            raise.beginTime = motion.beginTime
            raise.duration = motion.duration
            layer.add(raise, forKey: Self.listMoveRaiseKey)
        }
        func liftTop(_ element: Element) {
            if let layer = element.renderObject as? CALayer, layer.superlayer != nil {
                lift(layer)
                return
            }
            for child in element.children { liftTop(child) }
        }
        for move in moves {
            guard seen[ObjectIdentifier(move.list), default: []].insert(move.key).inserted else { continue }
            let row = move.row.flatMap { $0.parent === move.list ? $0 : nil }
                ?? move.list.children.first { runtime.rowKey(of: $0) == move.key }
            if let row { liftTop(row) }
        }
    }

    private func animateEnteringListMoves(_ moves: [ListMove], duration: Double) {
        guard !moves.isEmpty else { return }
        let curve = LoomCurve(kind: .timing("easeOut"), duration: duration, delay: 0)
        for move in moves {
            guard let (scroll, top) = verticalListTop(move.list),
                  let row = move.list.children.first(where: { runtime.rowKey(of: $0) == move.key }),
                  let index = row.locals.last?.asInt,
                  move.list.rowOffsets.indices.contains(index),
                  move.list.rowHeightList.indices.contains(index) else { continue }
            let y = top + move.list.rowOffsets[index] - scroll.scrollOffset.y
            let height = move.list.rowHeightList[index]
            guard y < scroll.frame.height, y + height > 0 else { continue }
            let displacement = min(max(-height, move.oldY), scroll.frame.height) - y
            func animateLayer(_ layer: CALayer, by displacement: CGFloat) {
                let position = layer.position
                renderer.addResidual(layer, from: CGPoint(x: position.x, y: position.y + displacement), to: position,
                                     oldSize: layer.bounds.size, newSize: layer.bounds.size, curve: curve)
            }
            func animate(_ element: Element, hasMovingAncestor: Bool = false) {
                let layer = element.renderObject as? CALayer
                let movesWithLayer = layer?.superlayer != nil
                if let layer, movesWithLayer {
                    if !hasMovingAncestor { animateLayer(layer, by: displacement) }
                    if element.style.transition.isEmpty, (layer.animation(forKey: "appear") as? CABasicAnimation)?.keyPath == "opacity" {
                        layer.removeAnimation(forKey: "appear")
                    }
                }
                if let native = natives[ObjectIdentifier(element)]?.view, let layer = native.layer {
                    animateLayer(layer, by: native.superview?.isFlipped == true ? displacement : -displacement)
                }
                for child in element.children { animate(child, hasMovingAncestor: hasMovingAncestor || movesWithLayer) }
            }
            animate(row)
        }
    }

    private func setAnchoredOffset(_ s: Element, _ y: CGFloat) {
        traceGlideShift(s, y - s.scrollOffset.y, source: heldPosition != nil ? "held" : "anchor")
        s.settleScroll(at: y)
        var p: Element? = s
        while let x = p { x.touched = true; p = x.parent }
        onScroll?(s)
        if documentLiveScroll === s { reportLiveScrollStep(s, now: false) }
    }

    private func scrollOffsetsBeforeSettle() -> [(Element, CGFloat)] {
        guard !renderer.scrolls.isEmpty else { return [] }
        return renderer.scrolls.values.compactMap { $0.kind == .scroll ? ($0, $0.scrollOffset.y) : nil }
    }

    private func compensateSettle(_ before: [(Element, CGFloat)], removed: inout [Element], prefetch: Bool = false, only: Element? = nil) -> Bool {
        var any = false
        var start = before
        for round in 0..<2 {
            var trailMoved = false
            for (s, y) in start where s.scrollOffset.y != y {
                let d = s.scrollOffset.y - y
                traceGlideShift(s, d, source: "settle")
                renderer.addRowShift(ObjectIdentifier(s), d)
                s.touchRows(of: runtime.lazyForEaches)
                if let l = s.renderObject as? ScrollLayer {
                    if l.activeTrail != nil { l.shiftTrail(d); trailMoved = true }
                    if let from = l.revealFrom { l.revealFrom = CGPoint(x: from.x, y: from.y + d); trailMoved = true }
                }
                any = true
            }
            guard trailMoved, round == 0 else { break }
            start = before.map { ($0.0, $0.0.scrollOffset.y) }
            removed += settleLazyRows(prefetch: prefetch, only: only)
        }
        renderer.compensateShifts = true
        return any
    }

    private typealias Resume = (scroll: Element, layer: ScrollLayer, paused: LoomPausedScroll)

    private func suspendNavigations() -> [Resume] {
        guard !renderer.scrolls.isEmpty else { return [] }
        var out: [Resume] = []
        for (_, s) in renderer.scrolls where s.kind == .scroll {
            guard let l = s.renderObject as? ScrollLayer, let n = l.activeNavigation else { continue }
            let caught = LoomCaughtScroll(s, residual: l.residualOffsetY())
            l.cancelReveal()
            l.dropResiduals()
            s.settleScroll(at: caught.offset)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            l.apply(offset: s.scrollOffset, contentSize: s.contentSize)
            CATransaction.commit()
            if let overshoot = caught.overshoot { l.addResidual(y: overshoot, curve: Renderer.compensationCurve, offset: caught.offset) }
            var p: Element? = s
            while let x = p { x.touched = true; p = x.parent }
            out.append((s, l, LoomPausedScroll(s, endsAtBottom: n.bottom, target: n.target, end: n.end)))
        }
        return out
    }

    private func resumeNavigations(_ resumes: [Resume]) {
        func navigate(_ s: Element, to target: CGFloat) {
            resumingNavigation = true
            navigateScroll(s, by: target - s.scrollOffset.y)
            resumingNavigation = false
        }
        for (s, l, paused) in resumes {
            switch paused.next(at: l.localTime) {
            case .stay: paused.settle()
            case let .jump(target): navigate(s, to: target)
            case let .fly(target, duration):
                let from = l.content.position.y
                l.extendTrail(s.scrollOffset.y, target, until: paused.end + LoomScrollNavigationPlan.trailPadding)
                navigate(s, to: target)
                installScrollFlight(l, bottom: paused.endsAtBottom, target: s.scrollOffset.y, from: from, to: -target,
                                    duration: duration, timing: .named("easeOut"), deadline: paused.end)
            }
        }
    }

    private func recordShifts(_ pins: [LoomScrollPin]) {
        for p in pins {
            let s = p.scroll
            let d = p.shift
            guard d != 0 else { continue }
            traceGlideShift(s, d, source: heldPosition == nil && p.staysAtBottom ? "pin.contentResidual" : "pin.rowShift")
            let id = ObjectIdentifier(s)
            if heldPosition == nil, p.staysAtBottom {
                renderer.contentResiduals[id] = d
            } else {
                renderer.setRowShift(id, d)
                s.touchRows(of: runtime.lazyForEaches)
                if let l = s.renderObject as? ScrollLayer {
                    l.shiftTrail(d)
                    if let from = l.revealFrom { l.revealFrom = CGPoint(x: from.x, y: from.y + d) }
                }
            }
        }
    }

    private func lazyAnchors() -> [LoomStripAnchor] { runtime.lazyForEaches.compactMap(LoomStripAnchor.init) }

    @discardableResult
    private func keepAnchors(_ anchors: [LoomStripAnchor]) -> Bool {
        var shifted = false
        for a in anchors {
            guard let x = a.target else { continue }
            a.scroll.scrollOffset.x = x
            shifted = true
            var p: Element? = a.scroll
            while let e = p { e.touched = true; p = e.parent }
        }
        return shifted
    }

    private func settleLazyRows(prefetch: Bool = false, only: Element? = nil, excludingAnchors: Set<ObjectIdentifier> = []) -> [Element] {
        var removed: [Element] = []
        let alignment = minimalRevealAlignment.flatMap { $0.scroll === only ? $0 : nil }
        prefetchNear = false
        prefetchPending = false
        let start = CACurrentMediaTime()
        let deadline = prefetch ? start + prefetchSlice : nil
        var speculative = 0
        for round in 0..<6 {
            if let deadline, round > 0, CACurrentMediaTime() > deadline {
                prefetchPending = true
                break
            }
            let t0 = CACurrentMediaTime()
            guard realizeVisible(prefetch: prefetch, deadline: deadline, speculative: &speculative) else { break }
            let r = flushRuntime()
            removed += r.removed
            let t1 = CACurrentMediaTime()
            let anchors = lazyAnchors()
            let pins = alignment == nil ? capturePins(limit: 1, only: only, excluding: excludingAnchors) : []
            if !committed, startsWithColdTextCache {
                layoutShapingInParallel(bounds.size, minimum: 8)
            } else {
                layoutEngine.layout(runtime.root, in: bounds.size)
            }
            if keepAnchors(anchors) { prefetchNear = true }
            if applyPins(pins) { prefetchNear = true }
            if let alignment, let target = alignment.nextOffset {
                setAnchoredOffset(alignment.scroll, target)
                prefetchNear = true
            }
            if applyHeldPosition() { prefetchNear = true }
            if prefetch {
                metrics.idleRealize += (t1 - t0) * 1000
                metrics.idleLayout += (CACurrentMediaTime() - t1) * 1000
            }
        }
        if lazyAppearances?.enabled == true { scheduleLazyAppearances() }
        if !LoomFlights.pending.isEmpty || !LoomFlights.landings.isEmpty { flushFlights() }
        return removed
    }

    private func releaseOutdatedRows() -> [Element] {
        guard !isLiveResizing, reorder == nil, pendingReveal == nil, heldPosition == nil, heldScrolls.isEmpty else { return [] }
        let lists = runtime.lazyForEaches.filter(OutdatedRows.mayRelease)
        guard !lists.isEmpty else { return [] }
        let retained = retainedAccessibilityRow()
        let selected = [focused, textSelection.element].compactMap { $0 }
        var released = false
        for rows in lists {
            guard let list = rows.layoutParent, list.kind == .list, !list.isInactiveAlternative, rows.hiddenPage == nil else { continue }
            var top = -list.style.padding.top
            var node = list
            while let parent = node.layoutParent, node.kind != .scroll {
                top -= node.frame.minY
                node = parent
            }
            guard node.kind == .scroll, let layer = node.renderObject as? ScrollLayer, layer.revealFrom == nil, layer.activeTrail == nil else { continue }
            let pinned = rows.pinnedRow?.row
            let plan = OutdatedRows(viewport: node.frame.height, top: top + node.scrollOffset.y, margin: lazyMargin,
                                    needsShaping: { self.textSystem.needsShaping($0) != nil },
                                    isHeld: { row in row === pinned || selected.contains { $0 === row || $0.isDescendant(of: row) } })
            for index in plan.indices(in: rows) where retained?.list !== rows || retained?.index != index {
                runtime.unrealize(rows, row: index)
                released = true
            }
        }
        return released ? flushRuntime().removed : []
    }

    private func realizeVisible(prefetch: Bool, deadline: CFTimeInterval?, speculative: inout Int) -> Bool {
        let retained = retainedAccessibilityRow()
        var changed = retained?.created == true
        let lists = runtime.lazyForEaches
        if warm.widths.count > lists.count || warm.inputs.count > lists.count {
            let live = Set(lists.map { ObjectIdentifier($0) })
            var w = WarmState()
            swap(&w, &warm)
            w.upTo = w.upTo.filter { live.contains($0.key) }
            w.downTo = w.downTo.filter { live.contains($0.key) }
            w.widths = w.widths.filter { live.contains($0.key) }
            w.inputs = w.inputs.filter { live.contains($0.key) }
            w.templates = w.templates.filter { live.contains($0.key) }
            swap(&w, &warm)
        }
        for fe in lists {
            guard let list = fe.layoutParent, fe.rowCount > 0, fe.rowOffsets.count == fe.rowCount, !list.isInactiveAlternative else { continue }
            if layoutEngine.holdsHiddenPages, fe.hiddenPage != nil { continue }
            let horizontal = list.kind == .hlist
            var offsetY = horizontal ? list.style.logicalPadding.leading : list.style.padding.top
            var node = list
            var scroller: Element?
            while true {
                offsetY += horizontal ? node.frame.minX : node.frame.minY
                guard let parent = node.layoutParent else { break }
                if parent.kind == (horizontal ? .hscroll : .scroll) { scroller = parent; break }
                node = parent
            }
            let viewport = horizontal ? (scroller?.frame.width ?? bounds.width) : (scroller?.frame.height ?? bounds.height)
            var top = (horizontal ? (scroller?.scrollOffset.x ?? 0) : (scroller?.scrollOffset.y ?? 0)) - offsetY
            if horizontal, list.rightToLeft { top = list.frame.width - 2 * list.style.logicalPadding.leading - top - viewport }
            let offsets = fe.rowOffsets
            let grid = fe.isLazyGrid
            let visibleTop = horizontal ? top : scroller.map { visibleOffsetY($0) - offsetY } ?? top
            if !horizontal, layoutEngine.visibleReflowOnly, layoutEngine.revisitRows(of: fe, from: min(top, visibleTop), to: max(top, visibleTop) + viewport) { changed = true }
            if committed, prewarmsListText, !isLiveResizing, !layoutEngine.visibleReflowOnly, let first = LoomRowSearch.nearest(atOrAfter: visibleTop, in: offsets) {
                let rowsPerViewport = max(4, Int(viewport / max(1, fe.rowHeightEstimate)) * (fe.gridGeometry?.columns ?? 1))
                warmTexts(fe, around: first, viewportRows: rowsPerViewport)
            }
            var pinned = -1
            if !horizontal, fe.stickyRows != nil, let (r, _) = fe.stickyHeader(top: top + fe.stickyTopInset) {
                pinned = r
                if !fe.isLazyRowRealized(r), runtime.realize(fe, row: r) != nil { changed = true; prefetchNear = true }
            }
            var needed = LoomRowWindow(top: top, viewport: viewport, padding: lazyViewportPadding)
            if !horizontal, let scroller, let reach = (scroller.renderObject as? ScrollLayer)?.glideAhead(at: scroller.scrollOffset.y) {
                needed.cover(from: reach.lowerBound, to: reach.upperBound, origin: offsetY)
            }
            if prefetch, !horizontal, let l = scroller?.renderObject as? ScrollLayer, l.revealFrom != nil, !l.minimalRevealActive, !l.hasResiduals, !(l.content.animationKeys() ?? []).contains(where: { $0.hasPrefix(LoomRevealMotion.key) }) {
                l.cancelReveal(keepMotion: true)
            }
            if !horizontal {
                let alignedStart = minimalRevealAlignment.flatMap { $0.scroll === scroller ? $0.animationStart()?.offset : nil }
                if let from = alignedStart ?? (scroller?.renderObject as? ScrollLayer)?.revealFrom?.y {
                    needed.cover(from: from, to: from, origin: offsetY, margin: 0.25)
                }
            }
            if !horizontal, let trail = (scroller?.renderObject as? ScrollLayer)?.activeTrail {
                needed.cover(from: trail.lowerBound, to: trail.upperBound, origin: offsetY, margin: 0.25)
            }
            let first = LoomRowSearch.last(before: needed.lower, in: fe, offsets: offsets)
            var probe: Bool?
            var probed = false
            var i = first
            while needed.findMissing(&i, in: fe, offsets: offsets) {
                if probe == nil { probe = !fe.rowHeightList.contains(where: LayoutEngine.measured) }
                runtime.realize(fe, row: i)
                changed = true
                prefetchNear = true
                if probe == true {
                    probed = true
                    break
                }
                i += 1
            }
            if probed { continue }
            var budget = prefetch ? prefetchBudget : 0
            let margin = grid ? (lazyGridMargin ?? lazyMargin) : lazyMargin
            var ahead = LoomRowWindow(top: top, visibleTop: visibleTop, viewport: viewport, padding: margin)
            if prefetch, !horizontal, let scroller, let reach = (scroller.renderObject as? ScrollLayer)?.glideAhead(at: scroller.scrollOffset.y) {
                ahead.cover(from: reach.lowerBound, to: reach.upperBound, origin: offsetY, margin: 0.25)
            }
            if !prefetch, LoomRowWindow(top: top, viewport: viewport, padding: min(lazyRefill, margin)).misses(below: i, above: first - 1, in: fe, offsets: offsets) {
                prefetchPending = true
            }
            let nearLo = top - renderer.keepMargin - viewport * 0.25, nearHi = top + viewport + renderer.keepMargin
            func overBudget() -> Bool {
                guard let deadline, speculative > 0, CACurrentMediaTime() > deadline else { return false }
                prefetchPending = true
                return true
            }
            var spread = LoomRowSpread(below: i, above: first - 1)
            while budget > 0, let (row, isBelow) = spread.next(in: fe, offsets: offsets, within: ahead) {
                if overBudget() { break }
                runtime.realize(fe, row: row)
                budget -= 1
                speculative += 1
                changed = true
                if isBelow ? offsets[row] <= nearHi || row + 1 < fe.renderedRange.upperBound : offsets[row] >= nearLo { prefetchNear = true }
            }
            let keep = needed.kept(viewports: grid ? min(lazyKeep, lazyGridKeep) : lazyKeep, slack: prefetch ? 0 : 0.5)
            let retainedIndex = retained.flatMap { $0.list === fe ? $0.index : nil } ?? -1
            let stale = staleRows(fe, offsets, keepLo: keep.lower, keepHi: keep.upper, pinned: pinned, retained: retainedIndex, limit: prefetch ? prefetchBudget * 2 : 1)
            if prefetch {
                for k in stale.prefix(prefetchBudget * 2) {
                    if overBudget() { break }
                    runtime.unrealize(fe, row: k)
                    speculative += 1
                    changed = true
                }
            } else if !stale.isEmpty {
                prefetchPending = true
            }
        }
        return changed
    }

    private func retainedAccessibilityRow() -> (list: Element, index: Int, created: Bool)? {
        guard trust == .app, let policy = accessibilityRowProxyPolicy?(), let model = policy.model, !policy.id.isEmpty else { return nil }
        if !policy.includes {
            let holdsVirtual = heldVirtualAccessibilityRowProxy?.matchesRowProxyModel(model, id: policy.id) == true
            let holdsVisible = heldVisibleAccessibilityRowProxy?.matchesRowProxyModel(model, id: policy.id) == true
            guard holdsVirtual || holdsVisible else { return nil }
        }
        let existing = element(id: policy.id)
        guard var row = existing ?? runtime.realizeRow(withId: policy.id) else { return nil }
        while let parent = row.parent {
            if parent.isLazy, let index = row.locals.last?.asInt {
                return (parent, index, existing == nil)
            }
            row = parent
        }
        return nil
    }

    func staleRows(_ fe: Element, _ offsets: [CGFloat], keepLo: CGFloat, keepHi: CGFloat, pinned: Int, retained: Int, limit: Int) -> [Int] {
        guard let stale = LoomStaleRows(in: fe, offsets: offsets, lower: keepLo, upper: keepHi) else { return [] }
        var selectedRow: Int?
        if activeTextSearches > 0, textSelection.hasSelection {
            var selected = textSelection.element
            while let element = selected {
                if element.parent === fe { selectedRow = element.locals.last?.asInt; break }
                selected = element.parent
            }
        }
        return stale.indices(in: fe, pinned: pinned, retained: retained, selected: selectedRow, limit: limit)
    }

    private func horizontalTarget(_ event: NSEvent, at p: CGPoint) -> Element? {
        let phase = event.phase, momentum = event.momentumPhase
        if phase.contains(.began) || phase.contains(.mayBegin) {
            let continuing = stripUndecided && phase.contains(.began) && !bufferedStripEvents.isEmpty
            scrollLatched = true
            latchedStrip = horizontalScroll(at: p)
            stripUndecided = latchedStrip?.style.stripWheel == true
            if !continuing || !stripUndecided { bufferedStripEvents.removeAll() }
            releasedStripEvents.removeAll()
            return decideStrip(event)
        }
        if phase.isEmpty && momentum.isEmpty {
            scrollLatched = false
            latchedStrip = nil
            stripUndecided = false
            bufferedStripEvents.removeAll()
            return horizontalScroll(at: p).flatMap { stripTakes(event, $0) }
        }
        guard scrollLatched else { return horizontalScroll(at: p).flatMap { stripTakes(event, $0) } }
        let strip = decideStrip(event)
        if momentum.contains(.ended) || phase.contains(.cancelled) { scrollLatched = false; latchedStrip = nil; stripUndecided = false; bufferedStripEvents.removeAll() }
        guard let e = strip, e.rendered, e.contentSize.width > e.frame.width else { return nil }
        return e
    }

    private func decideStrip(_ event: NSEvent) -> Element? {
        guard let strip = latchedStrip else { return nil }
        guard stripUndecided else { return strip }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        guard dx != 0 || dy != 0 else {
            bufferedStripEvents.append(event)
            return strip
        }
        stripUndecided = false
        guard abs(dx) > abs(dy) else {
            latchedStrip = nil
            releasedStripEvents = bufferedStripEvents
            bufferedStripEvents.removeAll()
            return nil
        }
        bufferedStripEvents.removeAll()
        return strip
    }

    private func stripTakes(_ event: NSEvent, _ strip: Element) -> Element? {
        guard strip.style.stripWheel else { return strip }
        return abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? strip : nil
    }

    func horizontalScroll(at p: CGPoint) -> Element? {
        if stripsChecked !== runtime {
            stripsChecked = runtime
            hasStrips = runtime.document.nodes.contains { $0.kind == .hscroll && $0.prop(.pager) == nil }
        }
        guard hasStrips else { return nil }
        return hit(runtime.root, p, { $0.kind == .hscroll && !$0.style.pager && $0.contentSize.width > $0.frame.width })?.0
    }

    public func scroll(_ e: Element, byX dx: CGFloat) {
        if e.moveStrip(by: dx) { applyScroll(e) }
    }

    public func scroll(_ e: Element, by dy: CGFloat) {
        scrollByUser(e, by: dy)
    }

    func navigateScroll(_ e: Element, by dy: CGFloat, aligning: LoomMinimalRevealAlignment? = nil) {
        layerScroll?.resetGlide(e)
        let previousAlignment = minimalRevealAlignment
        minimalRevealAlignment = aligning
        renderer.navigating = true
        defer {
            renderer.navigating = false
            minimalRevealAlignment = previousAlignment
        }
        moveScroll(e, by: dy)
    }

    func moveScroll(_ e: Element, by dy: CGFloat) {
        if e.moveScroll(by: dy) { applyScroll(e) }
    }

    public func scrollByUser(_ e: Element, by dy: CGFloat) {
        cancelPendingMinimalReveal()
        releaseHeldPositionForNavigation(e)
        guard let l = e.renderObject as? ScrollLayer, l.hasResiduals || l.revealFrom != nil || l.glideTrack != nil else {
            moveScroll(e, by: dy)
            return
        }
        let caught = LoomCaughtScroll(e, residual: l.residualOffsetY())
        l.cancelReveal()
        l.dropResiduals()
        e.scrollOffset.y = caught.offset
        if let overshoot = caught.overshoot { l.addResidual(y: overshoot, curve: Renderer.compensationCurve, offset: caught.offset) }
        moveScroll(e, by: dy)
        if e.scrollOffset.y == caught.offset {
            e.settleScroll(at: caught.offset)
            applyScroll(e)
        }
    }

    private func listScrollOffsets(_ scroll: Element) -> Range<CGFloat>? {
        for list in lazyLists(in: scroll) where list.stickyRows == nil && !list.isLazyGrid {
            guard let (_, origin) = verticalListTop(list), let span = list.realizedSpan,
                  let steady = LoomRowSearch.steadyOffsets(at: scroll.scrollOffset.y, height: scroll.frame.height, origin: origin, offsets: list.rowOffsets, realized: span) else { continue }
            return steady
        }
        return nil
    }

    private var listWindowEligible: Bool {
        !plugins.contains(where: \.blocksScrollFastPath) && !renderer.tracksHostedGlass
            && renderer.controls.isEmpty && tooltipTags.isEmpty && interactionHidden.isEmpty
    }

    private func scrollWithinListWindow(_ scroll: Element) -> Bool {
        guard let window = listScrollWindow, window.scroll == ObjectIdentifier(scroll),
              scroll.scrollOffset.y > window.offsets.lowerBound, window.offsets.contains(scroll.scrollOffset.y),
              !hasPendingUpdate, !isLiveResizing, !heldBlocksFastPath(scroll), minimalRevealAlignment == nil,
              listWindowEligible,
              let layer = scroll.renderObject as? ScrollLayer, layer.revealFrom == nil,
              layer.trail == nil, !layer.hasResiduals, layer.glideReach == 0 else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.apply(offset: scroll.scrollOffset, contentSize: scroll.contentSize)
        CATransaction.commit()
        if !renderer.viewportImages.isEmpty { renderer.placeViewportImages() }
        return true
    }

    public var isApplyingScroll: Bool { applyingScrollDepth > 0 }
    private var applyingScrollDepth = 0
    private var resumingNavigation = false
    public private(set) var scrollAppliedWithinListWindow = false

    func applyScroll(_ e: Element) {
        let hostsViews = !natives.isEmpty
        LoomFrameCommit.frame(bracket: hostsViews, drains: !updating) {
            applyScrollStep(e)
            placeFocusRing()
        }
    }

    private func applyScrollStep(_ e: Element) {
        if !updating { settleOffscreenRows() }
        invalidateRenderedText()
        let entry = LoomGlideTrace.enabled ? CACurrentMediaTime() : 0
        applyingScrollDepth += 1
        defer { applyingScrollDepth -= 1 }
        scrollAppliedWithinListWindow = false
        if pacesHostedStartsWhileScrolling { noteHostedScroll(e.scrollOffset) }
        guard !runtime.isPreparingLazyRowResource, !retiringLazyRuntime else { return }
        defer { if !LoomFlights.pending.isEmpty { flushFlights() } }
        defer { renderer.updatePostponedImages() }
        let scrollRuntime = requiresMainThreadHostText ? runtime : nil
        if renderer.tracksHostedGlass { renderer.noteHostedGlassScroll(e) }
        if let s = e.renderObject as? ScrollLayer, s.horizontal, s.revealFrom != nil, s.revealTarget != e.scrollOffset.x { s.cancelReveal() }
        if e.kind == .scroll {
            onScroll?(e)
            if documentLiveScroll === e { reportLiveScrollStep(e) }
        }
        if e.kind.isScroll {
            checkLoadMore(scrolled: e)
        }
        let publishedGeometry = runtime.publishGeometry(scrolled: e)
        if coalescesListScrollUpdates {
            if e.kind == .scroll, !publishedGeometry, scrollWithinListWindow(e) {
                scrollAppliedWithinListWindow = true
                if hasTooltips { scrollMotionStep ? deferTooltipSync() : syncTooltips() }
                if !scrollObservers.isEmpty, !resumingNavigation { notifyScrollObservers(e, runtime: scrollRuntime) }
                refreshInlinePlayback()
                return
            }
            listScrollWindow = nil
        }
        defer { refreshInlinePlayback() }
        if !plugins.isEmpty { for p in plugins { p.didScroll(self, e) } }
        traceFrame?(self)
        let movable = e.kind == .scroll && !isLiveResizing
            && !heldBlocksFastPath(e) && minimalRevealAlignment == nil
            && interactionHidden.isEmpty
        var canMoveViewport = movable && !e.touched
        let followsNativeContent = !updatesNativeContentOnScroll && hostedViewsFollowScroll
        let layerOnlyScroll = movable && !followsNativeContent && coalescesListScrollUpdates
            && listWindowEligible && !hasPendingUpdate && !publishedGeometry
            && !inactivePaused && revealSession == nil && closingReveals.isEmpty
            && accessibilityRowProxyPolicy?().model == nil
        let layerOnlyList = layerOnlyScroll && !e.touched
        canMoveViewport = canMoveViewport && (followsNativeContent || layerOnlyList)
        let glidesRows = movable && (followsNativeContent || layerOnlyScroll) && !inactivePaused
            && revealSession == nil && closingReveals.isEmpty
            && (e.renderObject as? ScrollLayer)?.glideTrack != nil
        var path: [(Element, CGRect)] = []
        var p: Element? = e.parent
        while let x = p {
            if !x.touched && x.dirty.isEmpty {
                path.append((x, x.frame))
            } else {
                canMoveViewport = false
            }
            x.touched = true
            p = x.parent
        }
        e.touched = true
        completeHeldUpdate()
        if let scrollRuntime, self.runtime !== scrollRuntime { return }
        let t0 = CACurrentMediaTime()
        var removed: [Element] = []
        var compensated = false
        let t1: CFTimeInterval
        defer { if compensated { renderer.clearRowShifts() }; renderer.compensateShifts = false }
        if canMoveViewport, !runtime.hasPendingChanges, !runtime.mergeLazyRowRemovals(into: &removed),
           path.allSatisfy({ $0.0.frame == $0.1 && $0.0.dirty.isEmpty }),
           let (layer, needsPrefetch) = renderer.moveCoveredList(e, padding: lazyViewportPadding, margin: lazyMargin, keep: lazyKeep,
                                                               refill: lazyRefill, layerOnly: layerOnlyList) {
            t1 = t0
            e.touched = false
            for (ancestor, _) in path { ancestor.touched = false }
            if needsPrefetch { prefetchPending = true }
            if let container = mediaContainers[ObjectIdentifier(e)] {
                container.place(frame: container.frame, content: layer.content)
            }
            if hasTooltips { scrollMotionStep ? deferTooltipSync() : syncTooltips() }
        } else if glidesRows, !runtime.hasPendingChanges, removed.isEmpty,
                  path.allSatisfy({ $0.0.frame == $0.1 && $0.0.dirty.isEmpty }),
                  realizeGlideRows(e, path: path, removed: &removed) {
            t1 = CACurrentMediaTime()
        } else {
            let offsets = e.kind == .scroll ? [(e, e.scrollOffset.y)] : []
            removed = settleLazyRows(only: e.kind == .scroll ? e : nil)
            if isLiveResizing && layoutEngine.hasDeferredResize {
                layoutEngine.layout(runtime.root, in: bounds.size)
            }
            compensated = compensateSettle(offsets, removed: &removed, only: e.kind == .scroll ? e : nil)
            runtime.mergeLazyRowRemovals(into: &removed)
            if let alignment = minimalRevealAlignment, alignment.scroll === e, let layer = e.renderObject as? ScrollLayer, let start = alignment.animationStart() {
                if alignment.target.canAnimate {
                    if !start.near { layer.dropResiduals() }
                    layer.revealFrom = CGPoint(x: e.scrollOffset.x, y: start.offset)
                    layer.revealTarget = e.scrollOffset.y
                    layer.minimalRevealActive = true
                } else {
                    layer.dropResiduals()
                }
            }
            t1 = CACurrentMediaTime()
            renderer.scrollPath = path.compactMap { $0.0.frame == $0.1 && $0.0.dirty.isEmpty ? $0.0 : nil }
            #if DEBUG || LOOM_DIAGNOSTICS
            runtime.diagnostics?.onRender?("scroll viewport")
            #endif
            renderer.render(runtime.root, removed: removed, animation: 0)
            renderer.scrollPath = []
            if !interactionHidden.isEmpty { applyInteractionHidden() }
            if inactivePaused { syncInactivePause() }
            if hasTooltips { scrollMotionStep ? deferTooltipSync() : syncTooltips() }
            syncFields(resizeOnly: !updatesNativeContentOnScroll, allowFollowedMediaSkip: true)
            if revealSession != nil || !closingReveals.isEmpty { syncReveal() }
        }
        if renderer.prefetchWanted {
            layersPending = true
            prefetchPending = true
        }
        schedulePrefetch()
        metrics.lastRender = (CACurrentMediaTime() - t1) * 1000
        if entry > 0, CACurrentMediaTime() - entry > 0.003 {
            LoomGlideTrace.log("scroll.apply total=\(String(format: "%.2f", (CACurrentMediaTime() - entry) * 1000)) before=\(String(format: "%.2f", (t0 - entry) * 1000)) layout=\(String(format: "%.2f", (t1 - t0) * 1000)) render=\(String(format: "%.2f", (CACurrentMediaTime() - t1) * 1000)) moved=\(t1 == t0) removed=\(removed.count)")
        }
        metrics.lastFlush = 0
        metrics.lastLayout = (t1 - t0) * 1000
        metrics.elements = runtime.liveElements
        metrics.liveLayers = renderer.liveLayers
        metrics.createdLayers = renderer.createdLayers
        guard finishLazyRowRemovals(removed) else { return }
        anchoredPopover?.refreshAnchor()
        onUpdate?(metrics)
        if coalescesListScrollUpdates, e.kind == .scroll, listWindowEligible, let window = listScrollOffsets(e) {
            listScrollWindow = (ObjectIdentifier(e), window)
        }
        if !scrollObservers.isEmpty, !resumingNavigation, e.kind == .scroll || (e.kind == .hscroll && !e.style.pager) { notifyScrollObservers(e, runtime: scrollRuntime) }
    }

    static let glideRowsPerFrame = 4

    private func realizeGlideRows(_ e: Element, path: [(Element, CGRect)], removed: inout [Element]) -> Bool {
        guard let layer = e.renderObject as? ScrollLayer, let scoped = renderer.scopedScrollHost(e) else { return false }
        let lists = lazyLists(in: e)
        guard onlyScrollTouched(e, path), lists.count == 1, let fe = lists.first, !fe.isLazyGrid, fe.stickyRows == nil,
              fe.rowCount > 0, fe.rowOffsets.count == fe.rowCount, fe.rowHeightList.contains(where: LayoutEngine.measured),
              let (_, origin) = verticalListTop(fe) else { return false }
        var needed = LoomRowWindow(top: e.scrollOffset.y - origin, viewport: e.frame.height, padding: lazyViewportPadding)
        if let reach = layer.glideAhead(at: e.scrollOffset.y) {
            needed.cover(from: reach.lowerBound, to: reach.upperBound, origin: origin)
        }
        let offsets = fe.rowOffsets
        guard let missing = needed.missing(in: fe, offsets: offsets, limit: LoomView.glideRowsPerFrame) else { return false }
        if !missing.isEmpty {
            let anchors = lazyAnchors()
            let pins = capturePins(limit: 1, only: e)
            for k in missing { runtime.realize(fe, row: k) }
            removed += flushRuntime().removed
            layoutEngine.layout(runtime.root, in: bounds.size)
            let anchored = keepAnchors(anchors)
            let pinned = applyPins(pins)
            guard !anchored, !pinned, removed.isEmpty, !runtime.hasPendingChanges, onlyScrollTouched(e, path) else { return false }
        }
        let keep = needed.kept(viewports: lazyKeep, slack: 0.5)
        if !staleRows(fe, offsets, keepLo: keep.lower, keepHi: keep.upper, pinned: -1, retained: -1, limit: 1).isEmpty { prefetchPending = true }
        renderGlideScroll(e, layer, host: scoped.host, offset: scoped.offset, path: path, asyncText: false)
        return true
    }

    private func onlyScrollTouched(_ e: Element, _ path: [(Element, CGRect)]) -> Bool {
        var child = e
        for (x, frame) in path {
            guard x.frame == frame, x.dirty.isEmpty, x.children.allSatisfy({ $0 === child || !$0.touched }) else { return false }
            child = x
        }
        return true
    }

    private func glideScrollPath(requiresGlide: Bool = true) -> (scroll: Element, path: [(Element, CGRect)])? {
        guard let scroll = firstScroll(), !requiresGlide || (scroll.renderObject as? ScrollLayer)?.glideTrack != nil,
              interactionHidden.isEmpty, !inactivePaused, !isLiveResizing else { return nil }
        var path: [(Element, CGRect)] = []
        var node = scroll.parent
        while let x = node {
            path.append((x, x.frame))
            node = x.parent
        }
        return (scroll, path)
    }

    private func renderGlideScroll(_ e: Element, _ layer: ScrollLayer, host: CALayer, offset: CGPoint, path: [(Element, CGRect)], removed: [Element] = [], asyncText: Bool) {
        let controls = renderer.controls.count
        let raised = renderer.scrollRaised.count
        e.touched = true
        renderer.renderScroll(e, host: host, offset: offset, removed: removed, asyncText: asyncText)
        for (ancestor, _) in path { ancestor.touched = false }
        if renderer.controls.count != controls || renderer.scrollRaised.count != raised || !renderer.walkedControls.isEmpty {
            syncFields(resizeOnly: !updatesNativeContentOnScroll, allowFollowedMediaSkip: true)
        } else if let container = mediaContainers[ObjectIdentifier(e)] {
            container.place(frame: container.frame, content: layer.content)
        }
        if hasTooltips { syncTooltips() }
    }

    private func notifyScrollObservers(_ e: Element, runtime: LoomRuntime?) {
        let observers = scrollObservers
        for (_, strips, observer) in observers {
            if let runtime, self.runtime !== runtime { break }
            if e.kind == .hscroll, !strips { continue }
            observer(e)
        }
    }

    public func scrollElement(id: String) -> Element? {
        if scrollsByIDGeneration != runtime.scrollTargetGeneration {
            scrollsByID.removeAll(keepingCapacity: true)
            missingScrolls.removeAll(keepingCapacity: true)
            scrollsByIDGeneration = runtime.scrollTargetGeneration
        } else if let cached = scrollsByID[id] {
            if let element = cached.element, element.style.id == id { return element }
        } else if missingScrolls.contains(id) {
            return nil
        }
        var followsLayout = false
        func visit(_ element: Element) -> Element? {
            if element.kind == .scroll, element.style.id == id { return element }
            if element.kind == .fits { followsLayout = true }
            for child in element.children where element.hostsChosenAlternative(child) {
                if let scroll = visit(child) { return scroll }
            }
            return nil
        }
        let scroll = visit(runtime.root)
        if followsLayout { return scroll }
        if let scroll {
            scrollsByID[id] = CachedScroll(element: scroll)
        } else if committed {
            missingScrolls.insert(id)
        }
        return scroll
    }

    @discardableResult
    public func scroll(id: String, toOffset y: CGFloat, animated: Bool, duration: Double = 0.35, timing: LoomTiming? = nil, completion: ((Bool) -> Void)? = nil) -> Bool {
        guard let scroll = scrollElement(id: id) else { return false }
        self.scroll(scroll, toOffset: y, animated: animated, duration: duration, timing: timing, completion: completion)
        return true
    }

    public func firstScroll() -> Element? {
        if firstScrollGeneration == runtime.scrollTargetGeneration { return cachedFirstScroll }
        var followsLayout = false
        func visit(_ element: Element) -> Element? {
            if element.kind == .scroll { return element }
            if element.kind == .fits { followsLayout = true }
            for child in element.children where element.hostsChosenAlternative(child) {
                if let scroll = visit(child) { return scroll }
            }
            return nil
        }
        let scroll = visit(runtime.root)
        cachedFirstScroll = scroll
        firstScrollGeneration = followsLayout ? -1 : runtime.scrollTargetGeneration
        return scroll
    }

    public private(set) var playbackActive = true

    public func setPlaybackActive(_ active: Bool) {
        guard playbackActive != active else { return }
        playbackActive = active
        if !active { releasePointerLock() }
        if active {
            content.resumeAnimations()
            runtime.activateSources()
        } else {
            content.pauseAnimations()
            runtime.suspendSources()
        }
        frameClock?.refresh()
    }

    public weak var documentTextInput: LoomDocumentTextInput? {
        didSet {
            if let types = documentTextInput?.draggedTypes, !types.isEmpty { registerForDraggedTypes(types) }
            guard documentTextInput == nil else { return }
            documentInputContext = nil
        }
    }
    var documentInputContext: NSTextInputContext?
    public var acceptsFocus = true
    public var preservesPointerFocus: ((CGPoint) -> Bool)?
    public var requiresTopmostPressTarget: ((Element) -> Bool)?
    public var usesWindowPointerForPressTarget: ((Element) -> Bool)?
    public var scalesHostLayerOnPress = false

    public override var acceptsFirstResponder: Bool {
        guard acceptsFocus, !isPassivePreview else { return false }
        guard let event = NSApp?.currentEvent, event.type == .leftMouseDown,
              let window, event.window == nil || event.window === window else { return true }
        let point = convert(event.locationInWindow, from: nil)
        if pointerDeclinesFocus(at: point) || colorPicker(at: point) != nil || timePicker(at: point) != nil || codeField(at: point) != nil || keyEntry(at: point) != nil || tokenField(at: point) != nil || searchField(at: point) != nil { return false }
        guard let preservesPointerFocus else { return true }
        return !preservesPointerFocus(point)
    }

    private func colorPicker(at p: CGPoint) -> ColorPickerLayer? {
        guard renderer.colorPickersCount > 0, let e = hit(runtime.root, p, { $0.kind == .colorPicker })?.0 else { return nil }
        return e.renderObject as? ColorPickerLayer
    }

    private func colorPickerMouseDown(_ p: CGPoint) -> Bool {
        guard let l = colorPicker(at: p), let e = l.owner else { return false }
        colorPickerTracking = e
        if e.style.disabled {
            l.cancelTracking()
            return true
        }
        if let hex = l.press(at: l.convert(p, from: content)) { nativeChanged(e, .string(hex)) }
        return true
    }

    private func takeFocus(at point: CGPoint) {
        if acceptsFocus, !pointerDeclinesFocus(at: point), preservesPointerFocus?(point) != true {
            window?.makeFirstResponder(self)
        }
    }

    private func pressedHit(_ element: Element, at point: CGPoint) -> CGPoint? {
        if requiresTopmostPressTarget?(element) == true {
            guard let (target, local) = hit(runtime.root, point, isInteractive), target === element else { return nil }
            return local
        }
        return hit(runtime.root, point, { $0 === element })?.1
    }

    public var firstMouse: ((NSEvent?) -> Bool)?

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        if let event, event.window == nil || event.window === window {
            let point = convert(event.locationInWindow, from: nil)
            if colorPicker(at: point) != nil { return false }
            if timePicker(at: point) != nil || codeField(at: point) != nil || keyEntry(at: point) != nil { return true }
            if tokenField(at: point) != nil || searchField(at: point) != nil { return false }
        }
        if let firstMouse { return firstMouse(event) }
        return documentTextInput?.acceptsFirstMouse(event) ?? true
    }

    public func hasControl(at point: CGPoint) -> Bool {
        guard !isHidden, bounds.contains(point) else { return false }
        if hit(runtime.root, point, isInteractive) != nil { return true }
        var native = hitTest(superview.map { convert(point, to: $0) } ?? point)
        while let view = native, view !== self {
            if view is NSControl || view is NSText { return true }
            native = view.superview
        }
        return false
    }

    public override var mouseDownCanMoveWindow: Bool {
        guard let window else { return super.mouseDownCanMoveWindow }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return hit(runtime.root, point, isInteractive) == nil && super.mouseDownCanMoveWindow
    }

    public var horizontalScrollClaim: ((NSPoint) -> Bool)?

    public func consumesHorizontalScroll(atWindowPoint windowPoint: NSPoint) -> Bool {
        horizontalScrollClaim?(windowPoint) == true
    }

    public var onKeyboardFocus: ((Bool) -> Void)?
    public var hostedTextSelection: LoomHostedTextSelection?

    public override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onKeyboardFocus?(true) }
        return accepted
    }

    public override func resignFirstResponder() -> Bool {
        documentTextInput?.unmark()
        hostedTextSelection?.clear()
        clearTextSelection()
        let resigned = super.resignFirstResponder()
        if resigned {
            releasePointerLock()
            hideInputCaptureHint()
            onKeyboardFocus?(false)
        }
        return resigned
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            hoverWindowPoint = nil
            resignKeyFieldFocus()
            frameClock?.windowWillChange()
            onWindowWillChange?(newWindow)
            hostedSubviewPress?.end(in: self)
            renderer.pointerTransforms?.reset()
            cancelPressForReorder()
            releasePointerLock()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { LoomWindowScale.shared.attach(self, to: window) }
        #if (DEBUG || LOOM_BENCH) && os(macOS)
        if let window { LoomGPUIHost.attach(window) }
        #endif
        if window == nil, gestures.pinchMonitor != nil { updatePinchRouting() }
        updateWindowInputMonitor()
        if window == nil, !windowOverlays.isEmpty { closeWindowOverlays() }
        accessibilityGroupContext = nil
        noteImageVisibility()
        if window == nil {
            cancelActionsUnlessReattached()
            if runtime.trust < .app { runtime.cancelPendingAwaits() }
            endLiveResizeState(relayout: false)
        } else if !inLiveResize, liveResizing || resizedWidthDuringLiveResize || layoutEngine.visibleResizeOnly {
            endLiveResizeState(relayout: true)
        }
        for plugin in plugins { plugin.windowChanged(self) }
        if window == nil { cancelReorder(revert: true); endGlassPress(animated: false); pressEnd(at: nil); cancelScrollGestures(); layerScroll?.touchedScroll = nil }
        if window == nil { finishAllReveals() }
        if window == nil { endPaging() }
        if window == nil { cancelToggleDrag(); removeToggleEscape() }
        if window == nil { plugin(LoomTabGroupPlugin.self)?.cancelSelection(animated: false) }
        observeKeyWindow(window)
        observeFocusedField(window)
        if window == nil { clearTextSelection(); updateLinkCursor(nil); updateTextActionHover(nil) }
        if window != nil {
            joinedWindow = true
            LoomShaderTicker.shared.wake()
            refreshAfterReveal {
                renderer.reviveAnimations()
                frameClock?.reattach()
                refreshFireTimers()
            }
        } else {
            frameClock?.reattach()
            refreshInlinePlayback()
            refreshFireTimers()
        }
        if window == nil { anchoredPopover?.close(.noneDelayed(0)) }
        onWindowChange?(.attachment(window))
        observeVisibleRect()
    }

    private func cancelActionsUnlessReattached() {
        guard !keepsTimers else { return }
        let left = runtime
        DispatchQueue.main.async { [weak self, weak left] in
            if self?.window == nil, self?.keepsTimers != true { left?.cancelScheduledActions() }
        }
    }

    var keepsTimers: Bool {
        trust == .app && runtime.document.meta["keepsTimers"]?.isTruthy == true
    }

    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if window != nil { observeVisibleRect() }
    }

    @available(macOS 10.14, *)
    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onHostAppearanceChange?()
    }

    public override func viewDidHide() {
        super.viewDidHide()
        anchoredPopover?.close(.noneDelayed(0))
        onHostHide?()
        hostedSubviewPress?.end(in: self)
        renderer.pointerTransforms?.reset()
        noteImageVisibility()
        plugin(LoomTabGroupPlugin.self)?.cancelSelection(animated: false)
        releasePointerLock()
        frameClock?.refresh()
        refreshInlinePlayback()
        refreshFireTimers()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        onHostUnhide?()
        noteImageVisibility()
        refreshAfterReveal {
            frameClock?.refresh()
            refreshInlinePlayback()
            refreshFireTimers()
        }
    }

    func refreshFireTimers() {
        renderer.fireTimersVisible = window != nil && !isHiddenOrHasHiddenAncestor
    }

    public override func responds(to aSelector: Selector!) -> Bool {
        if let aSelector, LoomView.documentTextInputActions.contains(aSelector) {
            return documentTextInput != nil
        }
        if let aSelector, LoomView.documentTextInputOptionalActions.contains(aSelector) {
            return documentTextInput?.allowsCommand(aSelector) != nil
        }
        if aSelector == #selector(copy(_:)), documentTextInput != nil { return true }
        if aSelector == #selector(copy(_:)) { return textSelectionPermitted && (hostedTextSelection != nil || selectedText != nil) }
        return super.responds(to: aSelector)
    }

    private var pointerTrackingAreas: [NSTrackingArea] = []
    private var hoverWindowPoint: CGPoint?

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if pointerTrackingRects != nil || pointerTrackingAreas.isEmpty {
            installPointerTrackingAreas()
        }
    }

    private func installPointerTrackingAreas() {
        for area in pointerTrackingAreas { removeTrackingArea(area) }
        var options: NSTrackingArea.Options = [.mouseMoved, .mouseEnteredAndExited, tracksPointerInActiveApp ? .activeInActiveApp : .activeInKeyWindow]
        if tracksPointerDuringDrag { options.insert(.enabledDuringMouseDrag) }
        if let pointerTrackingRects {
            pointerTrackingAreas = pointerTrackingRects.map { NSTrackingArea(rect: $0, options: options, owner: self, userInfo: nil) }
        } else {
            pointerTrackingAreas = [NSTrackingArea(rect: .zero, options: options.union(.inVisibleRect), owner: self, userInfo: nil)]
        }
        for area in pointerTrackingAreas { addTrackingArea(area) }
    }

    static var primaryButtonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }

    private func trackPointerHover(at windowPoint: CGPoint) -> Bool {
        if isCoveredByViewAbove(at: windowPoint) {
            if hoverWindowPoint != nil { clearPointerHover() }
            return false
        }
        hoverWindowPoint = windowPoint
        return true
    }

    private func isCoveredByViewAbove(at windowPoint: CGPoint) -> Bool {
        let content = window?.contentView
        var child: NSView = self
        while child !== content, let parent = child.superview {
            let siblings = parent.subviews
            if let index = siblings.lastIndex(where: { $0 === child }), index + 1 < siblings.count {
                let pointInParent = parent.convert(windowPoint, from: nil)
                for sibling in siblings[(index + 1)...] where sibling.hitTest(pointInParent) != nil {
                    return true
                }
            }
            child = parent
        }
        return false
    }

    private var lastPointerMove: (timestamp: TimeInterval, location: CGPoint, number: Int, renders: Int)?

    private func isRepeatedPointerMove(_ event: NSEvent) -> Bool {
        let move = (timestamp: event.timestamp, location: event.locationInWindow, number: event.eventNumber, renders: renderer.renders)
        defer { lastPointerMove = move }
        guard move.timestamp > 0, let last = lastPointerMove else { return false }
        return last.timestamp == move.timestamp && last.location == move.location && last.number == move.number && last.renders == move.renders
    }

    public override func mouseMoved(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if let stale = pressed, !LoomView.primaryButtonDown() {
            pressed = nil
            firedOnPress = false
            setPressed(stale, false)
        }
        guard !isRepeatedPointerMove(event) else { return }
        let windowPoint = event.locationInWindow
        guard trackPointerHover(at: windowPoint) else { return }
        let p = convert(windowPoint, from: nil)
        withPointerHits(at: p) {
            updateLinkCursor(p)
            updateTextActionHover(p)
            updateHover(p)
            updateChartHover(p)
            if !renderer.scrolls.isEmpty { layerScrollMotion.hover(at: p) }
        }
        for plugin in plugins { plugin.mouseMoved(self, at: p) }
        onHostPointerMove?(p)
    }

    public override func mouseEntered(with event: NSEvent) {
        let windowPoint = event.locationInWindow
        guard trackPointerHover(at: windowPoint) else { return }
        let p = convert(windowPoint, from: nil)
        if !(tracksPointerDuringDrag && LoomView.primaryButtonDown()) {
            updateHover(p)
            updateChartHover(p)
        }
        onHostPointerMove?(p)
    }

    public override func mouseExited(with event: NSEvent) {
        clearPointerHover()
    }

    private func clearPointerHover() {
        hoverWindowPoint = nil
        updateLinkCursor(nil)
        updateTextActionHover(nil)
        updateHover(nil)
        updateChartHover(nil)
        layerScroll?.hover(at: nil)
        for plugin in plugins { plugin.mouseMoved(self, at: nil) }
        onHostPointerMove?(nil)
    }

    func applyChartRange(_ e: Element, _ range: ClosedRange<Double>, dragging: Bool = false) {
        let chart = ChartSiblings.find(from: e).chart
        if (e.renderObject as? ChartPreviewLayer)?.isPieZoomed == true {
            chart?.applyInteractiveRange(range)
            return
        }
        if let chart,
           chart.owner?.style.chartRangeBinding == e.style.chartRangeBinding {
            chart.applyInteractiveRange(range, dragging: dragging)
        }
        if e.style.chartRangeBinding != nil || e.style.onChange != nil {
            runtime.writeChartRange(e, range)
        }
    }

    func applyChartVisible(_ e: Element, _ ids: [String]) {
        if e.style.chartVisibleBinding != nil || e.style.onChange != nil {
            runtime.writeChartVisible(e, ids)
        }
        if e.style.chartVisibleBinding == nil {
            let siblings = ChartSiblings.find(from: e)
            siblings.chart?.applyInteractiveVisible(ids)
            siblings.preview?.applyInteractiveVisible(ids)
        }
    }

    private func updateChartHover(_ p: CGPoint?) {
        if renderer.pieCharts.count > 0 || hoveredChart != nil {
            let target = p.flatMap { hit(runtime.root, $0) { $0.kind == .pieChart } }
            if let old = hoveredChart, old !== target?.0 { (old.renderObject as? PieChartLayer)?.hover(nil) }
            hoveredChart = target?.0
            if let (e, local) = target { (e.renderObject as? PieChartLayer)?.hover(local) }
        }
        if renderer.charts.count > 0 || hoveredNativeChart != nil {
            let target = p.flatMap { hit(runtime.root, $0) { $0.kind == .chart } }
            if let old = hoveredNativeChart, old !== target?.0 { (old.renderObject as? ChartLayer)?.hover(at: nil) }
            hoveredNativeChart = target?.0
            if let (e, local) = target { (e.renderObject as? ChartLayer)?.hover(at: local) }
        }
        if renderer.chartPreviews.count > 0, let p, let (e, local) = hit(runtime.root, p, { $0.kind == .chartPreview }), let l = e.renderObject as? ChartPreviewLayer, let cursor = l.cursor(at: local) {
            LoomView.cursor(named: cursor)?.set()
        }
    }
}

extension ChartLegendLayer: ChartLegendPressTarget {}

extension LoomControlTimeline {
    static var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

extension LoomView: LoomTextHitHost {}

extension LoomView: LoomControlTimelineHost {
    var reducesControlMotion: Bool { LoomControlTimeline.reducesMotion() }

    var animationLocalTime: CFTimeInterval { animationLocalTime(at: CACurrentMediaTime()) }

    func animationLocalTime(at hostTime: CFTimeInterval) -> CFTimeInterval {
        layer.map { $0.convertTime(hostTime, from: nil) } ?? hostTime
    }

    public func controlParameters(id: String, elapsed: Double) -> [String: Double]? {
        element(id: id)?.style.keyframes?.controlParameters(after: elapsed)
    }
}

public struct LoomTextMenu {
    public let event: NSEvent
    public let text: String
    public let link: String?
    public let attributedText: NSAttributedString?
    public let linkValue: Any?
    public let linkText: String?
    public let selectionRange: NSRange?
    public let selectionOnly: Bool
    public let spans: LoomRichText?

    public init(event: NSEvent, text: String, link: String?, attributedText: NSAttributedString? = nil, linkValue: Any? = nil, linkText: String? = nil, selectionRange: NSRange? = nil, selectionOnly: Bool = false, spans: LoomRichText? = nil) {
        self.event = event
        self.text = text
        self.link = link
        self.attributedText = attributedText
        self.linkValue = linkValue ?? link
        self.linkText = linkText ?? link
        self.selectionRange = selectionRange
        self.selectionOnly = selectionOnly
        self.spans = spans
    }
}

extension LoomView {
    @discardableResult
    func openContextMenu(_ event: NSEvent, at p: CGPoint) -> Bool {
        if let hit = textActionHit(at: p) {
            if let element = hit.element, hasTextSelection(in: element), let box = textBox(element),
               box.selectionRects(textSelection.range).contains(where: { $0.standardized.contains(textPoint(element, box, root: p)) }),
               openTextMenu(element, event: event, at: p) { return true }
            menuEvent = event
            defer { menuEvent = nil }
            return performTextAction("menu", hit)
        }
        guard let e = contextMenuElement(at: p) else { return false }
        if opensMenu(e) { return openMenu(e, event: event) }
        if openTextMenu(e, event: event, at: p) { return true }
        guard let target = menuTarget(e) else { return false }
        return openMenu(target, event: event)
    }

    func openTextMenu(_ e: Element, event: NSEvent, at p: CGPoint) -> Bool {
        guard let present = textMenu, let content = textMenuContent(e, at: p) else { return false }
        let selection = content.selection
        menuEvent = event
        defer { menuEvent = nil }
        present(self, LoomTextMenu(event: event, text: selection.text, link: content.link, attributedText: content.attributed, linkValue: content.linkValue, linkText: selection.linkText,
                                   selectionRange: selection.range, selectionOnly: content.selectionOnly, spans: content.spans))
        return true
    }
}
