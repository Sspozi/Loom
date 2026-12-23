import AppKit
import LoomCore
import LoomNavigation
@_exported import struct LoomNavigation.LoomSectionStack

public protocol TrailingOverlayAdaptable: AnyObject {
    func setTrailingOverlayMode(_ overlay: Bool)
    func dismissTrailingOverlay()
}

public enum SplitViewState: Int {
    case none = -1
    case single = 0
    case dual = 1
    case triple = 2
    case minimisize = 3
}

public protocol WindowTextEditor: AnyObject {
    var isEditable: Bool { get }
}

extension NSTextView: WindowTextEditor {}

extension LoomView: WindowTextEditor {
    public var isEditable: Bool { (documentTextInput as? LoomTextKitEditor)?.isEditable == true }
}

public extension NSWindow {
    var bounds: NSRect { NSRect(origin: .zero, size: frame.size) }
    var hasEditableTextResponder: Bool { (firstResponder as? WindowTextEditor)?.isEditable == true }
    var hasTextResponder: Bool { firstResponder is NSText || firstResponder is NSTextField }
}

public protocol LoomAppearanceView: AnyObject {
    func applyAppearance(_ theme: AnyObject)
}

private func sanitizeViewFrame(_ frame: NSRect) -> NSRect {
    let x = frame.origin.x.isFinite ? frame.origin.x : 0
    let y = frame.origin.y.isFinite ? frame.origin.y : 0
    let w = frame.size.width.isFinite ? max(0, frame.size.width) : 0
    let h = frame.size.height.isFinite ? max(0, frame.size.height) : 0
    return NSMakeRect(x, y, w, h)
}

open class LoomHostView: NSView, LoomAppearanceView, LoomBackgroundColorView, LoomEventTransparentView {
    open override var wantsUpdateLayer: Bool { true }
    open var userInteractionEnabled = true
    open var isEventLess = false
    public var viewDidChangedEffectiveAppearance: (() -> Void)? = nil

    open override func viewDidChangeEffectiveAppearance() {
        viewDidChangedEffectiveAppearance?()
    }

    open var backgroundColor: CGColor = .clear {
        didSet {
            if oldValue != backgroundColor {
                layer?.backgroundColor = backgroundColor
            }
        }
    }

    open override var isFlipped: Bool { true }

    open override func accessibilityParent() -> Any? {
        LoomView.accessibilityTreeEnabled() ? super.accessibilityParent() : nil
    }

    open override func isAccessibilityElement() -> Bool { false }

    open override func accessibilityChildren() -> [Any]? {
        if LoomView.accessibilityTreeEnabled(), window?.contentView === self, let views = LoomDocumentModal.accessibilityChildren(of: self) {
            return NSAccessibility.unignoredChildren(from: views)
        }
        return super.accessibilityChildren().map { LoomView.readingOrder($0, nil) }
    }

    public init() {
        super.init(frame: NSZeroRect)
        initialize()
    }

    override required public init(frame frameRect: NSRect) {
        super.init(frame: sanitizeViewFrame(frameRect))
        assert(Thread.isMainThread)
        initialize()
    }

    private func initialize() {
        acceptsTouchEvents = true
        wantsLayer = true
        layer?.masksToBounds = true
        autoresizesSubviews = false
        layer?.disableActions()
        layer?.backgroundColor = backgroundColor
        layer?.isOpaque = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        if #available(macOS 10.15, *) {
            layer?.cornerCurve = .continuous
        }
    }

    open override var wantsDefaultClipping: Bool { false }

    open override func hitTest(_ point: NSPoint) -> NSView? {
        guard isEventLess else { return super.hitTest(point) }
        let hit = super.hitTest(point)
        if hit === self || (hit as? LoomHostView)?.isEventLess == true {
            return nil
        }
        return hit
    }

    open func applyAppearance(_ theme: AnyObject) {
        for subview in subviews {
            (subview as? LoomAppearanceView)?.applyAppearance(theme)
        }
    }

    open override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        guard let window = event?.window else { return true }
        return LoomView.windowBridge.acceptsFirstMouse(window)
    }

    open override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(NSMakeSize(max(0, newSize.width), max(0, newSize.height)))
    }

    deinit {
        assert(Thread.isMainThread)
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    open override func copy() -> Any {
        let copy = LoomHostView(frame: bounds)
        copy.layer?.contents = layer?.contents
        return copy
    }
}

open class FlippableView: LoomHostView {
    public var flip = true
    open override var isFlipped: Bool { flip }
}

public enum ViewControllerLifecycleHooks {
    public static var willAppear: ((LoomController) -> Void)?
    public static var didAppear: ((LoomController) -> Void)?
    public static var didDisappear: ((LoomController) -> Void)?
    public static var didDeinit: ((ObjectIdentifier) -> Void)?
}

open class LoomController: NSObject {
    public static var makeSignalBox: (() -> AnyObject)?
    public static var onReady: ((LoomController) -> Void)?
    public static var onSizeChange: ((LoomController, NSSize) -> Void)?
    public static var onStageChange: ((LoomController, Bool) -> Void)?
    public static var onKeyWindowChange: ((LoomController, Bool) -> Void)?
    public static var onNavigationChange: ((LoomNavigationHost) -> Void)?
    public static var waitUntilReady: (LoomController, @escaping () -> Void) -> (() -> Void) = { controller, action in
        if controller.didSetReady {
            action()
            return {}
        }
        let id = UUID()
        controller.readyWaiters.append((id, action))
        return { [weak controller] in
            controller?.readyWaiters.removeAll { $0.0 == id }
        }
    }

    public var analyticsScreenId: String?
    public var analyticsPeerType: String?
    public var storedWindow: NSWindow?
    public var signalBox: AnyObject?
    private var _view: NSView?
    private weak var appearanceWindow: NSWindow?
    public var _frameRect: NSRect
    public private(set) var currentSize: NSSize = .zero
    public var onDeinit: (() -> Void)? = nil
    public var didSetReady = false
    private var readyWaiters: [(UUID, () -> Void)] = []

    open var view: NSView {
        if _view == nil { loadView() }
        return _view!
    }

    public override init() {
        _frameRect = NSZeroRect
        super.init()
        signalBox = Self.makeSignalBox?()
    }

    public init(frame frameRect: NSRect) {
        _frameRect = frameRect
        super.init()
        signalBox = Self.makeSignalBox?()
    }

    open func readyOnce() {
        if !didSetReady {
            didSetReady = true
            Self.onReady?(self)
            let waiters = readyWaiters
            readyWaiters.removeAll()
            for (_, action) in waiters { action() }
        }
    }

    @objc private func viewFrameChanged() {
        let size = frame.size
        if currentSize != size {
            viewDidResized(size)
        }
    }

    open func viewDidResized(_ size: NSSize) {
        currentSize = size
        Self.onSizeChange?(self, size)
    }

    open func invokeNavigationBack() -> Bool { true }

    public func loadViewIfNeeded(_ frame: NSRect = NSZeroRect) {
        guard _view != nil else {
            if !NSIsEmptyRect(frame) { _frameRect = frame }
            loadView()
            return
        }
    }

    open func viewDidLoad() {
        viewDidResized(view.frame.size)
    }

    open func viewWillAppear(_ animated: Bool) {
        ViewControllerLifecycleHooks.willAppear?(self)
        Self.onStageChange?(self, true)
    }

    deinit {
        let currentWindow = hostWindow
        if let currentWindow { LoomView.windowBridge.removeAllHandlers(currentWindow, self) }
        if let appearanceWindow, appearanceWindow !== currentWindow {
            LoomView.windowBridge.removeAllHandlers(appearanceWindow, self)
        }
        NotificationCenter.default.removeObserver(self)
        assert(Thread.isMainThread)
        onDeinit?()
        ViewControllerLifecycleHooks.didDeinit?(ObjectIdentifier(self))
    }

    open func viewWillDisappear(_ animated: Bool) {
        let window = hostWindow ?? appearanceWindow
        if canBecomeResponder, let window {
            LoomView.windowBridge.removeObserver(window, self)
        }
        if hasNextResponder, let window {
            LoomView.windowBridge.removeKeyHandler(window, self, 48)
        }
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        Self.onKeyWindowChange?(self, false)
        Self.onStageChange?(self, false)
    }

    public func isLoaded() -> Bool { _view != nil }

    open func viewDidAppear(_ animated: Bool) {
        ViewControllerLifecycleHooks.didAppear?(self)
        let observedWindow = hostWindow
        appearanceWindow = observedWindow
        if hasNextResponder, let observedWindow {
            LoomView.windowBridge.setKeyHandler(observedWindow, self, 48, responderPriority, nil) { [weak self] _ in
                guard let self else { return .rejected }
                _ = self.hostWindow?.makeFirstResponder(self.nextResponder())
                return .invoked
            }
        }
        if canBecomeResponder, let observedWindow {
            LoomView.windowBridge.setResponder(observedWindow, self, responderPriority) { [weak self] in
                self?.firstResponder() as? NSResponder
            }
            if let become = becomeFirstResponder(), become {
                LoomView.windowBridge.applyResponderIfNeeded(observedWindow)
            } else {
                _ = observedWindow.makeFirstResponder(observedWindow.firstResponder)
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidBecomeKey), name: NSWindow.didBecomeKeyNotification, object: observedWindow)
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidResignKey), name: NSWindow.didResignKeyNotification, object: observedWindow)
        if let observedWindow {
            Self.onKeyWindowChange?(self, observedWindow.isKeyWindow)
        }
    }

    @objc open func windowDidBecomeKey() {
        Self.onKeyWindowChange?(self, true)
    }

    @objc open func windowDidResignKey() {
        Self.onKeyWindowChange?(self, false)
    }

    open var canBecomeResponder: Bool { true }
    open func escapeKeyAction() -> KeyHandlerResult { .rejected }
    open func returnKeyAction() -> KeyHandlerResult { .rejected }
    open func viewDidDisappear(_ animated: Bool) { ViewControllerLifecycleHooks.didDisappear?(self) }
    open func becomeFirstResponder() -> Bool? { false }
    open var hostWindow: NSWindow? { storedWindow ?? _view?.window }
    open func firstResponder() -> LoomFocusTarget? { nil }
    open func nextResponder() -> NSResponder? { nil }
    open var hasNextResponder: Bool { false }
    open var responderPriority: HandlerPriority { .low }

    public var frame: NSRect {
        get { isLoaded() ? view.frame : _frameRect }
        set { view.frame = newValue }
    }

    public func removeFromSuperview() {
        if isLoaded() { view.removeFromSuperview() }
    }

    open var bounds: NSRect {
        isLoaded() ? view.bounds : NSRect(origin: .zero, size: _frameRect.size)
    }

    open func loadView() {
        guard !isLoaded() else { return }
        installView(defaultInitializer(), autoresizingMask: [.width, .height])
        viewDidLoad()
    }

    open func defaultInitializer() -> NSView {
        let viewType = viewClass() as! NSView.Type
        return viewType.init(frame: _frameRect)
    }

    open func viewClass() -> AnyClass { NSView.self }

    public final func installView(_ view: NSView, wantsLayer: Bool? = nil, autoresizingMask: NSView.AutoresizingMask? = nil) {
        if let previous = _view {
            NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: previous)
        }
        _view = view
        if let wantsLayer { view.wantsLayer = wantsLayer }
        if let autoresizingMask { view.autoresizingMask = autoresizingMask }
        NotificationCenter.default.addObserver(self, selector: #selector(viewFrameChanged), name: NSView.frameDidChangeNotification, object: view)
        currentSize = view.frame.size
        Self.onSizeChange?(self, currentSize)
    }

    open func dismiss() {}
    open func backKeyAction() -> KeyHandlerResult { .rejected }
    open func nextKeyAction() -> KeyHandlerResult { .invokeNext }
}

public protocol NavigationBackdropSurface: LoomHostView {
    var backgroundMode: TableBackgroundMode { get set }
    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition)
}

public enum NavigationBackdropHost {
    public static var make: ((NSRect) -> any NavigationBackdropSurface)?
}

public extension ContainerLayout {
    static func install(tokens: [String: Int]) {
        adopt(tokens)
        LoomNavigationStage.installLayoutTokens(tokens)
        LoomDocumentModal.installLayoutTokens(tokens)
    }

    static func curve(_ field: String) -> CAMediaTimingFunctionName {
        switch motionCurve(field) {
        case .easeOut: return .easeOut
        case .easeInOut: return .easeInEaseOut
        case .linear: return .linear
        case .spring: return .spring
        }
    }
}

public enum NavigationBarStyle {}

public struct NavigationBarSlots {
    public var center: LoomNativeControl?
    public var trailing: LoomNativeControl?
    public var updateCenter: ((Value) -> Void)?

    public init(center: LoomNativeControl? = nil, trailing: LoomNativeControl? = nil) {
        self.center = center
        self.trailing = trailing
    }
}

public extension NavigationBarStyle {
    static var makeContext: (() -> LoomUIContext)?
    static var skinned: ((Document, LoomScreenHost?) -> Document?)?
    static var loadBundled: (() -> Document)?
    static var blurEnabled: () -> Bool = { false }
    private static let views = NSHashTable<LoomView>.weakObjects()
    private static let owners = NSMapTable<LoomView, LoomScreenHost>.weakToWeakObjects()
    private static var cachedBundled: Document?
    private static var bundled: Document {
        if let cachedBundled { return cachedBundled }
        guard let document = loadBundled?() else { return ContainerLayout.document }
        cachedBundled = document
        return document
    }

    static func refresh() {
        let base = bundled
        for view in views.allObjects {
            let document = skinned?(base, owners.object(forKey: view)) ?? base
            view.update(context: context(), document: document)
            view.updateNow()
        }
    }

    static func context() -> LoomUIContext {
        var context = makeContext?() ?? LoomUIContext(theme: .light, localize: { $0 })
        context.theme.colors["listBackground"] = LoomView.defaultListBackgroundColor()
        return context
    }

    internal static func surface(document: Document = ContainerLayout.document, frame: NSRect = .zero) -> LoomView {
        let view = LoomView(document: document, context: context(), frame: frame, trust: .app, rendersInitially: false)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        if document == ContainerLayout.document {
            view.hostAccessibilityChildren = { [weak view] _ in NSAccessibility.unignoredChildren(from: view?.subviews ?? []) }
        }
        return view
    }

    static func make(owner: LoomScreenHost? = nil, slots: @escaping () -> NavigationBarSlots?) -> LoomView {
        let base = bundled
        let view = surface(document: skinned?(base, owner) ?? base)
        views.add(view)
        if let owner { owners.setObject(owner, forKey: view) }
        view.media = { element, _ in
            switch element.style.image {
            case "navigation:center": return slots()?.center
            case "navigation:trailing": return slots()?.trailing
            default: return nil
            }
        }
        view.onEmit = { [weak owner] name, args in
            if name == "navigationBack" { owner?.executeReturn() }
            if name == "navigationAction", let id = args.first?.asString { owner?.performNavigationBarAction(id) }
        }
        return view
    }
}

public extension LoomView {
    func setNavigationBar(_ bar: Value, slots: NavigationBarSlots, previous: NavigationBarSlots) {
        runtime.set("bar", bar)
        if slots.center !== previous.center || slots.trailing !== previous.trailing {
            let revisions = NavigationBarPlan.revisions(center: runtime.value(of: "center"), trailing: runtime.value(of: "trailing"),
                                                        hasCenter: slots.center != nil, hasTrailing: slots.trailing != nil)
            runtime.set("center", .int(revisions.center))
            runtime.set("trailing", .int(revisions.trailing))
        }
        runtime.set("trailingWidth", .double(Double(slots.trailing?.view.frame.width ?? 0)))
        if let update = slots.updateCenter {
            var state = LoomRecord()
            for slot in runtime.document.state { state[slot.name] = runtime.value(of: slot.name) }
            update(.record(state))
        }
    }

    func frame(ofElement id: String) -> NSRect? { element(id: id).map { rect(of: $0) } }

    var actionsLeadingEdge: CGFloat? {
        NavigationBarPlan.actionsLeadingEdge(runtime.value(of: "bar")) { frame(ofElement: $0) }
    }
}

open class LoomScreenHost: LoomController {
    public internal(set) var page: LoomPage?
    weak var pageContent: LoomView? {
        didSet {
            navigationBarSurface = nil
            trailingPane = nil
            trailingInset = nil
            mountedSlots = NavigationBarSlots()
        }
    }

    func applyPageCorners() {
        let radius = containerCornerRadius
        pageContent?.layer?.cornerRadius = radius
        pageContent?.layer?.masksToBounds = radius > 0
    }

    weak var trailingPane: LoomView?
    var trailingInset: CGFloat?
    public internal(set) weak var navigationBarSurface: LoomView?
    var mountedSlots = NavigationBarSlots()
    var splitSlot: LoomSplitSlot?
    var slotInsets: (leading: CGFloat, trailing: CGFloat) = (0, 0)
    weak var tied: LoomScreenHost?
    public var barTitle: String? { didSet { if oldValue != barTitle { navigationBarContentDidChange() } } }
    public var barStatus: String? { didSet { if oldValue != barStatus { navigationBarContentDidChange() } } }
    public var barSlots = NavigationBarSlots() {
        didSet {
            if oldValue.center !== barSlots.center || oldValue.trailing !== barSlots.trailing { navigationBarContentDidChange() }
        }
    }
    public var hostedTransitionLock: ((Bool) -> Void)?
    public var hostedNavigation: ((LoomNavigationHost?) -> Void)?
    public var hostedHeaderOverflow: ((CGFloat, ContainedViewLayoutTransition) -> Void)?
    public var hostedSwipe: ((LoomSwipeTracker, LoomScreenHost, Bool) -> Void)?
    public var hostedTransition: ((LoomScreenHost, ViewControllerStyle, Bool) -> Void)?
    public var hostedNavigationBackdrop: LoomNativeControl?
    public var ableToNextController: (LoomScreenHost, @escaping (LoomScreenHost, Bool) -> Void) -> Void = { $1($0, true) }
    public var dismissPopover: (() -> Void)?
    public var modal: LoomDocumentModal?
    public var insets = NSEdgeInsets()
    public private(set) var containerContentInsets = NSEdgeInsets()
    public private(set) var bgMode: TableBackgroundMode?
    public var barHeight = ContainerLayout.metric("bar")
    public var onNavigationBarContentChange: (() -> Void)?

    public weak var navigationController: LoomNavigationHost? {
        didSet {
            guard oldValue !== navigationController else { return }
            page?.view.removeFromSuperview()
            page = nil
            pageContent = nil
            hostedNavigation?(navigationController)
        }
    }

    open override func viewClass() -> AnyClass { LoomHostView.self }

    open override func loadView() {
        guard !isLoaded() else { return }
        if barTitle == nil { barTitle = defaultBarTitle }
        barSlots = loadBarSlots()
        super.loadView()
    }

    public override var bounds: NSRect {
        isLoaded() ? view.bounds : ContainerLayout.controller(CGRect(origin: .zero, size: _frameRect.size), bar: barHeight)
    }

    open override func dismiss() {
        if navigationController?.controller === self { navigationController?.back() }
    }

    open func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        containerContentInsets = insets
    }

    open func updateFrame(_ frame: NSRect, inset: CGFloat, transition: ContainedViewLayoutTransition) {
        updateFrame(frame, transition: transition)
    }

    open func applyAppearance(_ theme: AnyObject) {
        (view as? LoomAppearanceView)?.applyAppearance(theme)
    }

    open func updateBackgroundColor(_ mode: TableBackgroundMode) {
        bgMode = mode
        switch mode {
        case .background, .gradient: backgroundColor = .clear
        case let .color(color): backgroundColor = color
        default: backgroundColor = LoomView.defaultBackgroundColor()
        }
        (navigationController?.existingContainerOf(self)?.backdrop as? any NavigationBackdropSurface)?.backgroundMode = mode
    }

    open var agentScreen: LoomScreenReport {
        let title = defaultBarTitle
        return LoomScreenReport(kind: LoomScreenReport.kind(of: self), title: title == localizedString(className) ? nil : title, visibleText: isLoaded() ? LoomScreenReport.visibleTexts(in: view) : [])
    }

    open var containerCornerRadius: CGFloat { ContainerLayout.metric("corner") }
    open var backdorColor: CGColor { LoomView.defaultListBackgroundColor() }
    open var isOpaque: Bool { true }
    open var barIsReal: Bool { false }
    open var defaultBarTitle: String { localizedString(className) }
    open var enableBack: Bool { false }
    open var showsNavigationBack: Bool { enableBack }
    open var navigationBackKind: String { "back" }
    open var navigationBarActions: [Value]? { barSlots.trailing == nil ? [] : nil }
    open var navigationIdentity: String { className }
    open var stake: (keepLeft: CGFloat, keepTop: () -> CGFloat) { (0, { 0 }) }
    open var supportSwipes: Bool { true }
    open var commandBackKeyPassThrough: Bool { false }
    open var swipeBackUsesDistanceThreshold: Bool { false }
    open var committedSwipeBackBypassesBackHandler: Bool { false }
    open var extendsBehindNavigationHeaders: Bool { false }
    open var absorbsNavigationHeaderOverflow: Bool { false }
    open var prefersImmediateStackReplacement: Bool { false }
    open var abolishWhenNavigationSame: Bool { false }
    open var fullSlideAnimation: Bool { false }
    open var removeAfterDisapper: Bool { false }
    open var isAutoclosePopover: Bool { true }
    open var popoverBackgroundColor: CGColor { LoomView.defaultBackgroundColor() }
    open func loadBarSlots() -> NavigationBarSlots { NavigationBarSlots() }
    open func performNavigationBarAction(_ id: String) {}
    open var navigationBackTitle: String? { nil }
    open func executeReturn() { navigationController?.back() }
    open func readyToDetach() {}
    open func didRemovedFromStack() {}
    open func scrollup(force: Bool = false) {}
    open func focusSearch(animated: Bool, text: String? = nil) {}
}

public extension LoomScreenHost {
    var slotLeadingInset: CGFloat {
        get { slotInsets.leading }
        set { setSlotInsets(leading: newValue, trailing: slotTrailingInset) }
    }

    internal var slotTrailingInset: CGFloat { slotInsets.trailing }

    private func setSlotInsets(leading: CGFloat, trailing: CGFloat, relayout: Bool = true) {
        guard leading != slotLeadingInset || trailing != slotTrailingInset else { return }
        slotInsets = (leading, trailing)
        if relayout, isLoaded() { viewDidResized(view.frame.size) }
    }

    func updateFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        if isLoaded() { transition.updateFrame(view: view, frame: frame) }
    }

    var backgroundColor: CGColor {
        get { view.background }
        set { view.background = newValue }
    }

    var isOnScreen: Bool { navigationController?.controller === self && LoomDocumentModal.presented.isEmpty }
    func closePopover() { dismissPopover?() }
    func navigationBarContentDidChange() {
        onNavigationBarContentChange?()
        syncNavigationBar()
    }

    internal func syncNavigationBar() {
        guard let bar = navigationBarSurface else { return }
        bar.isHidden = barHeight <= 0 || navigationController?.hidesBarChrome(of: self) == true
        let previous = mountedSlots
        mountedSlots = bar.isHidden ? NavigationBarSlots() : barSlots
        bar.runtime.set("blurEnabled", .bool(NavigationBarStyle.blurEnabled()))
        bar.runtime.set("barLeading", .double(Double(navigationController?.navigationBarLeftPosition ?? 0)))
        let content: Value = bar.isHidden ? .null : NavigationBarPlan.content(
            back: showsNavigationBack, kind: navigationBackKind, label: showsNavigationBack ? navigationBackLabel : "",
            hostsCenter: barSlots.center != nil, title: barTitle, status: barStatus, actions: navigationBarActions)
        bar.setNavigationBar(content, slots: mountedSlots, previous: previous)
    }

    internal var pageTraits: NavigationPageTraits {
        NavigationPageTraits(left: insets.left, top: insets.top, right: insets.right, bottom: insets.bottom, keepLeft: stake.keepLeft,
                             barHeight: barHeight, barIsReal: barIsReal, extendsBehindHeaders: extendsBehindNavigationHeaders,
                             absorbsHeaderOverflow: absorbsNavigationHeaderOverflow)
    }

    var navigationBackLabel: String {
        let back = localizedString("VoiceOver.Common.Back")
        if let navigationBackTitle { return navigationBackTitle }
        guard let navigation = navigationController, let index = navigation.stack.firstIndex(of: self), index > 0 else {
            return back
        }
        let previous = navigation.stack[index - 1]
        guard let title = NavigationBarPlan.backTitle((previous.isLoaded() ? previous.barTitle : nil) ?? previous.defaultBarTitle, identity: previous.className) else {
            return back
        }
        return String(format: localizedString("VoiceOver.Common.BackTo"), title)
    }
}

extension LoomScreenHost: LoomSplitPane {
    public var splitPaneSlot: LoomSplitSlot {
        if let slot = splitSlot, slot.view === view { return slot }
        let slot = LoomSplitSlot(view)
        splitSlot = slot
        return slot
    }
    public var splitPaneIsLoaded: Bool { isLoaded() }
    public var splitPaneInsets: NSEdgeInsets { insets }
    public func splitPanePrepare(frame: NSRect) { _frameRect = frame }
    public func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat) {
        setSlotInsets(leading: leading, trailing: trailing, relayout: true)
    }
    public func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat, relayout: Bool) {
        setSlotInsets(leading: leading, trailing: trailing, relayout: relayout)
    }
    public func splitPaneWillAppear(_ animated: Bool) { viewWillAppear(animated) }
    public func splitPaneDidAppear(_ animated: Bool) { viewDidAppear(animated) }
    public func splitPaneWillDisappear(_ animated: Bool) { viewWillDisappear(animated) }
    public func splitPaneDidDisappear(_ animated: Bool) { viewDidDisappear(animated) }
    public func splitPaneSetOverlayMode(_ overlay: Bool) { (self as? TrailingOverlayAdaptable)?.setTrailingOverlayMode(overlay) }
    public func splitPaneDismissOverlay() { (self as? TrailingOverlayAdaptable)?.dismissTrailingOverlay() }
}

extension LoomScreenHost: LoomSplitTrailingOwner {
    public var splitOwnerIsCovered: Bool {
        guard let navigation = navigationController, navigation.stack.firstIndex(of: self) != nil else { return false }
        return navigation.controller !== self
    }
    public var splitOwnerNavigationMinY: CGFloat { navigationController?.view.frame.minY ?? 0 }
    public func splitTrailingHost(reservedWidth: CGFloat?) -> LoomView? {
        guard let navigation = navigationController, navigation.stack.firstIndex(of: self) != nil else { return nil }
        return navigation.trailingContentHost(for: self, reservedWidth: reservedWidth)
    }
}

open class LoomNavigationHost: LoomScreenHost {
    let navigation: LoomNavigationController<LoomScreenHost>
    public var containerView: LoomNavigationStage { navigation.stage }
    public var stack: [LoomScreenHost] { navigation.screens }
    public var controller: LoomScreenHost { navigation.displayed }
    public var previousController: LoomScreenHost? { navigation.previous }
    public var hasPageMotion: Bool { stageGeometry.motion(base: ContainerLayout.metric("motion")).duration > 0 }
    public var isLocked: Bool { navigation.locked }
    public var isMainStack: Bool { isPrimary != nil }
    private let isPrimary: ((LoomScreenHost) -> Bool)?
    private var cancelPendingPush: (() -> Void)?
    public var applyAppearOnLoad = true
    public var alwaysAnimate = false
    public var pushInterceptor: ((LoomScreenHost) -> Bool)?
    public var defaultEmpty: LoomScreenHost
    public var controllerDidChange: (() -> Void)? = nil
    public var hidesBarChrome = false
    public var hidesBarChromeAboveRoot = false

    public func hidesBarChrome(of page: LoomScreenHost?) -> Bool {
        guard let page else { return false }
        return hidesBarChrome || (hidesBarChromeAboveRoot && stack.first !== page)
    }

    public var empty: LoomScreenHost {
        didSet {
            empty.navigationController = self
            let prev = stack.last
            navigation.setRoot(empty)
            empty.loadViewIfNeeded(bounds)
            if prev === oldValue {
                show(empty, .none)
            } else if !stack.contains(where: { $0 === oldValue }) {
                discardContainer(for: oldValue)
            }
        }
    }

    open override var agentScreen: LoomScreenReport {
        controller === self ? super.agentScreen : controller.agentScreen
    }

    open override var backdorColor: CGColor { .clear }
    public typealias HeaderSlot = NavigationHeaderSlot
    public var headerOwners: [HeaderSlot: AnyObject] = [:]
    private var headers = NavigationHeaders<NSView>()

    public init(_ empty: LoomScreenHost, _ window: NSWindow?, isPrimary: ((LoomScreenHost) -> Bool)? = nil) {
        self.empty = empty
        self.defaultEmpty = empty
        self.isPrimary = isPrimary
        navigation = LoomNavigationController(root: empty)
        super.init()
        storedWindow = window
        navigation.onDisplay = { [weak self] screen in
            guard let self else { return }
            screen.updateContainerContentInsets(self.containerContentInsets, transition: .immediate)
            self.controllerDidChange?()
            LoomController.onNavigationChange?(self)
        }
    }

    public convenience init(_ primaryType: AnyClass, _ empty: LoomScreenHost, _ window: NSWindow) {
        self.init(empty, window) { type(of: $0) == primaryType }
    }

    deinit {
        cancelPendingPush?()
        for screen in stack where screen.navigationController == nil {
            screen.page = nil
            screen.pageContent = nil
            screen.removeFromSuperview()
        }
    }

    func existingContainerOf(_ screen: LoomScreenHost) -> LoomPage? {
        guard screen.navigationController === self, var page = screen.page, screen.pageContent?.superview === page.view else { return nil }
        page.metrics = LoomPageMetrics(keepLeft: screen.stake.keepLeft, insetLeft: screen.insets.left, fullSlide: screen.fullSlideAnimation, opaque: screen.isOpaque)
        return page
    }

    private func containerOf(_ screen: LoomScreenHost) -> LoomPage {
        if let page = existingContainerOf(screen), let content = screen.pageContent {
            if screen.view.superview !== content {
                content.addSubview(screen.view, positioned: .below, relativeTo: screen.navigationBarSurface)
                screen.view.frame = content.bounds
            }
            return page
        }
        screen.navigationController = self
        let root = NavigationBarStyle.surface(frame: NavigationPageFrame.initial(in: bounds, left: screen.insets.left, top: screen.insets.top))
        let content = NavigationBarStyle.surface()
        screen.pageContent = content
        root.autoresizesSubviews = false
        root.layer?.masksToBounds = false
        content.autoresizesSubviews = false
        if #available(macOS 10.15, *) { content.layer?.cornerCurve = .continuous }
        let page = LoomPage(view: root, backdrop: NavigationBackdropHost.make?(.zero) ?? NavigationBarStyle.surface(), opaque: screen.isOpaque)
        screen.page = page
        page.backdrop.background = screen.backdorColor
        if let mode = screen.bgMode { (page.backdrop as? any NavigationBackdropSurface)?.backgroundMode = mode }
        if let custom = screen.hostedNavigationBackdrop { page.backdrop.addSubview(custom.view) }
        root.addSubview(page.backdrop)
        root.addSubview(content)
        content.addSubview(screen.view)
        root.hostHitTest = { [weak screen, weak root] point, fallback in
            guard let root, !root.isHidden, root.alphaValue > 0 else { return nil }
            return screen?.trailingPane?.hitTest(root.convert(point, from: root.superview)) ?? fallback()
        }
        content.hostAccessibilityChildren = { [weak screen, weak content] _ in
            guard let screen, let content else { return nil }
            let bar = screen.navigationBarSurface
            let children = NSAccessibility.unignoredChildren(from: content.subviews.filter { $0 !== bar })
            guard let bar, bar.superview === content else { return children }
            let header = NSAccessibility.unignoredChildren(from: [bar])
            guard !bar.isHidden, let window = bar.window, !header.isEmpty else { return header + children }
            return LoomView.readingOrder(children, (header, window.convertToScreen(bar.convert(bar.bounds, to: nil))))
        }
        return existingContainerOf(screen) ?? page
    }

    private func pageFrame(for screen: LoomScreenHost, _ mode: NavigationPageMode, top: CGFloat = 0, fullSlide: Bool = false) -> NavigationPageFrame {
        let stage = NavigationStageMetrics(size: containerView.frame.size, hostWidth: frame.width, headerInset: barInset, headerOverflow: headerOverflow)
        return NavigationPageFrame(mode, stage: stage, page: screen.pageTraits, top: top, fullSlide: fullSlide)
    }

    @discardableResult private func place(_ screen: LoomScreenHost, _ plan: NavigationPageFrame, updating existing: LoomPage? = nil,
                                          transition: ContainedViewLayoutTransition = .immediate) -> LoomPage {
        let page = existing ?? containerOf(screen)
        let rect = plan.placed(over: existing?.view.frame) {
            LoomNavigationStage.pageX($0.minX, width: $0.width, in: containerView.frame.width)
        }
        containerView.setPageFrame(rect, for: page.view, animated: transition.isAnimated)
        let layout = NavigationPageLayout(page: rect, offset: plan.offset, traits: screen.pageTraits, columns: columns(for: screen, body: true))
        transition.updateFrame(view: page.backdrop, frame: layout.backdrop)
        (page.backdrop as? any NavigationBackdropSurface)?.updateLayout(size: layout.backdrop.size, transition: transition)
        if let custom = screen.hostedNavigationBackdrop { transition.updateFrame(view: custom.view, frame: CGRect(origin: .zero, size: layout.backdrop.size)) }
        if let trailing = screen.trailingPane { transition.updateFrame(view: trailing, frame: layout.trailing) }
        if let content = screen.pageContent {
            transition.updateFrame(view: content, frame: page.view.bounds)
            screen.applyPageCorners()
            let install = screen.navigationBarSurface == nil && layout.showsBar
            if install {
                let bar = NavigationBarStyle.make(owner: screen) { [weak screen] in screen?.mountedSlots }
                content.addSubview(bar)
                screen.navigationBarSurface = bar
            }
            if let bar = screen.navigationBarSurface {
                if bar.frame != layout.surface { (install ? ContainedViewLayoutTransition.immediate : transition).updateFrame(view: bar, frame: layout.surface) }
                for (key, value) in layout.chrome { bar.runtime.set(key, value) }
                screen.syncNavigationBar()
                if install { bar.updateNow() }
            }
        }
        if existing == nil { screen.view.frame = layout.owner }
        else { screen.updateFrame(layout.owner, inset: rect.minY, transition: transition) }
        screen.hostedHeaderOverflow?(plan.offset, transition)
        return page
    }

    public func trailingContentHost(for owner: LoomScreenHost, reservedWidth: CGFloat?) -> LoomView {
        let page = containerOf(owner)
        if owner.trailingInset != reservedWidth {
            owner.trailingInset = reservedWidth
            if owner === controller { updateActiveControllerLayout(transition: .immediate) }
        }
        if let trailing = owner.trailingPane { return trailing }
        var frame = page.backdrop.frame
        frame.size.height = max(0, frame.height)
        let trailing = NavigationBarStyle.surface(frame: frame)
        trailing.passesThroughUnpainted = true
        page.view.addSubview(trailing)
        owner.trailingPane = trailing
        return trailing
    }

    private func columns(for page: LoomScreenHost, body: Bool = false) -> NavigationColumns {
        NavigationColumns(width: containerView.bounds.width, leading: slotLeadingInset, trailing: slotTrailingInset, keepLeft: page.stake.keepLeft,
                          rightToLeft: LoomNavigationStage.rightToLeft, reserved: body ? page.trailingInset : nil,
                          hosted: stack.first(where: { $0.pageContent != nil && $0.trailingInset != nil })?.trailingInset)
    }

    var stageGeometry: LoomStageGeometry {
        LoomStageGeometry(width: frame.width, exitX: frame.maxX, slotLeading: slotLeadingInset, slotTrailing: slotTrailingInset)
    }

    private func updateActiveControllerLayout(transition: ContainedViewLayoutTransition) {
        layoutLoomHeaders(for: controller, transition: transition)
        let active = containerOf(controller)
        place(controller, pageFrame(for: controller, .update, top: controller.stake.keepTop()), updating: active, transition: transition)
        for owner in stack where owner !== controller {
            guard let page = existingContainerOf(owner), page.view.superview === containerView else { continue }
            place(owner, pageFrame(for: owner, .update, top: owner.stake.keepTop()), updating: page, transition: transition)
        }
    }

    private(set) var headerOverflow: CGFloat = 0

    private var loomHeaders: [LoomNavigationStage.Header] {
        headers.ordered.map { .init(view: $0.surface, height: $0.height, realHeight: $0.realHeight) }
    }

    public func hasHeader(_ slot: HeaderSlot) -> Bool { headers.contains(slot) }

    public func showHeader(_ slot: HeaderSlot, view: LoomView, height: CGFloat, realHeight: CGFloat? = nil) {
        let actual = realHeight ?? height
        switch headers.show(view, in: slot, height: height, realHeight: actual) {
        case .unchanged: return
        case .resized: updateActiveControllerLayout(transition: .immediate)
        case let .entered(replacing: previous):
            if let previous { LoomNavigationStage.dismissHeader(previous.surface, height: previous.realHeight, animated: true) }
            view.frame = columns(for: controller).enteringHeader(height: actual)
            navigationHeadersDidChange(animated: true, raise: true)
        }
    }

    public func hideHeader(_ slot: HeaderSlot, animated: Bool = true) {
        headerOwners[slot] = nil
        guard let previous = headers.hide(slot) else { return }
        LoomNavigationStage.dismissHeader(previous.surface, height: previous.realHeight, animated: animated)
        navigationHeadersDidChange(animated: animated, raise: false)
    }

    private func navigationHeadersDidChange(animated: Bool, raise: Bool) {
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: LoomNavigationStage.headerMotion.duration, curve: ContainerLayout.curve("headerCurve")) : .immediate
        updateActiveControllerLayout(transition: transition)
        if raise {
            navigation.stage.raiseHeaders(loomHeaders)
        }
    }

    private func layoutLoomHeaders(for controller: LoomScreenHost, transition: ContainedViewLayoutTransition) {
        let slot = columns(for: controller)
        headerOverflow = navigation.stage.layoutHeaders(
            loomHeaders, x: slot.headerX, width: slot.headerWidth,
            place: { transition.updateFrame(view: $0, frame: $1) }
        )
    }

    private static func release(_ container: LoomPage, of controller: LoomScreenHost) {
        container.view.removeFromSuperview()
        if controller.isLoaded(), controller.view.superview?.superview === container.view {
            controller.view.removeFromSuperview()
        }
    }

    func discardContainer(for controller: LoomScreenHost, afterCommit: Bool = false) {
        guard controller.navigationController === self, let container = controller.page else { return }
        controller.page = nil
        controller.pageContent = nil
        guard afterCommit else { return Self.release(container, of: controller) }
        container.view.isHidden = true
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, false, 2000001) { _, _ in
            autoreleasepool { Self.release(container, of: controller) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private func removeFromStack(_ screen: LoomScreenHost, replacingWith motion: ViewControllerStyle? = nil) {
        switch NavigationRelease(isShown: screen === controller, replacedWith: motion) {
        case .now: discardContainer(for: screen)
        case .afterCommit: discardContainer(for: screen, afterCommit: true)
        case .afterTransition: break
        }
        screen.didRemovedFromStack()
    }

    public override func defaultInitializer() -> LoomNavigationStage {
        barHeight = 0
        containerView.frame = _frameRect
        return containerView
    }

    public var navigationBarLeftPosition: CGFloat = 0 {
        didSet {
            guard controller.isLoaded() else { return }
            controller.syncNavigationBar()
        }
    }

    open override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(interfaceDirectionDidChange), name: LoomNavigationStage.directionDidChange, object: nil)
        controller._frameRect = pageFrame(for: controller, .load).rect
        if applyAppearOnLoad {
            controller.viewWillAppear(false)
        }
        controller.navigationController = self
        containerView.addSubview(place(controller, pageFrame(for: controller, .load)).view)
        if applyAppearOnLoad {
            DispatchQueue.main.async {
                self.controller.viewDidAppear(false)
            }
        }
    }

    public var barInset: CGFloat { headers.inset }

    open override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
        let top = controller.stake.keepTop()
        layoutLoomHeaders(for: controller, transition: .immediate)
        guard controller.isLoaded() else { return }
        let active = place(controller, pageFrame(for: controller, .resize, top: top))
        if let tied = controller.tied {
            containerView.addSubview(containerOf(tied).view, positioned: .below, relativeTo: active.view)
            place(tied, pageFrame(for: tied, .tied))
        }
    }

    open override var canBecomeResponder: Bool { false }

    open override func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        super.updateContainerContentInsets(insets, transition: transition)
        for screen in stack.reversed() { screen.updateContainerContentInsets(insets, transition: transition) }
    }

    public func stackInsert(_ controller: LoomScreenHost, at: Int) {
        controller.navigationController = self
        controller.loadViewIfNeeded(bounds)
        navigation.insert(controller, at: at)
    }

    public func push(_ controller: LoomScreenHost, _ animated: Bool = true, style: ViewControllerStyle? = nil, clearStack: Bool = false, while shouldPresent: @escaping () -> Bool = { true }) {
        assert(Thread.isMainThread)
        guard shouldPresent(), pushInterceptor?(controller) != true else { return }
        if controller.abolishWhenNavigationSame, controller.navigationIdentity == self.controller.navigationIdentity { return }
        controller.navigationController = self
        if isMainStack {
            controller.loadViewIfNeeded(headers.mainPage(in: bounds.size, leading: slotLeadingInset, trailing: slotTrailingInset))
        } else {
            controller.loadViewIfNeeded(bounds)
        }
        self.controller.readyToDetach()
        let present = { [weak self] (page: LoomScreenHost, allowed: Bool) in
            guard let self, allowed, shouldPresent() else { return }
            self.cancelPendingPush?()
            self.cancelPendingPush = LoomController.waitUntilReady(page) { [weak self] in
                guard let self, shouldPresent() else { return }
                let plan = NavigationPush(requested: style, animated: animated, depth: self.stack.count, clearsStack: clearStack,
                                          showsDefault: self.controller === self.defaultEmpty, immediate: self.controller.prefersImmediateStackReplacement,
                                          always: self.alwaysAnimate, opensPrimary: self.isPrimary?(page) == true, isMain: self.isMainStack)
                if plan.replacesStack {
                    for removed in self.navigation.replace(with: page, above: self.empty) {
                        self.removeFromStack(removed, replacingWith: plan.style)
                    }
                } else {
                    self.navigation.push(page)
                }
                self.show(page, plan.style)
            }
        }
        if isMainStack { self.controller.ableToNextController(controller, present) }
        else { present(controller, true) }
    }

    func show(_ controller: LoomScreenHost, _ requestedStyle: ViewControllerStyle) {
        navigation.locked = true
        let window = hostWindow
        let transition = NavigationTransition(requestedStyle, attached: window != nil, swiping: window.map { LoomView.windowBridge.inLiveSwiping($0) } == true,
                                              leavesStack: self.controller.removeAfterDisapper, keepLeft: self.controller.stake.keepLeft)
        let animated = transition.animated
        let style = transition.style
        if let window, transition.abortsSwipe {
            LoomView.windowBridge.abortSwiping(window)
            navigation.locked = true
        }
        let top = controller.stake.keepTop()
        let previous: LoomScreenHost = self.controller
        controller.navigationController = self
        if let window, previous !== controller, stack.contains(where: { $0 === previous }) {
            navigation.rememberFocus(for: previous, in: containerOf(previous).view, window: window)
        }
        previous.hostedTransition?(controller, style, true)
        controller.hostedTransition?(previous, style, false)
        if previous === controller {
            previous.viewWillDisappear(false)
            previous.viewDidDisappear(false)
            controller.viewWillAppear(false)
            controller.viewDidAppear(false)
            _ = controller.becomeFirstResponder()
            navigation.locked = false
            return
        }
        layoutLoomHeaders(for: controller, transition: .immediate)
        let plan = pageFrame(for: controller, .show, top: top)
        let keepLeft = plan.keep
        controller.tied = keepLeft > 0 ? previous : nil
        previous.tied = nil
        let popInteractiveInset = navigation.interactiveX
        let incoming = place(controller, plan)
        let outgoing = animated ? containerOf(previous) : existingContainerOf(previous)
        let lock = animated ? controller.hostedTransitionLock : nil
        lock?(true)
        if !animated { CATransaction.begin() }
        previous.viewWillDisappear(animated)
        if !animated { outgoing?.view.removeFromSuperview() }
        if transition.removesPrevious { navigation.remove(previous) }
        if animated { controller.viewWillAppear(true) }
        navigation.display(controller, page: incoming, replacing: animated ? outgoing : nil,
            push: style == .push, geometry: stageGeometry, duration: ContainerLayout.metric("motion"), interactiveX: popInteractiveInset,
            updateHeaders: { [weak self] in
                guard let self else { return }
                self.containerView.raiseHeaders(self.loomHeaders)
            }, departed: { [weak self, weak outgoing = outgoing?.view] in
                guard let self else { return }
                if !animated { controller.viewWillAppear(false) }
                switch NavigationDeparture(isInStack: self.stack.contains(where: { $0 === previous }), animated: animated, keepLeft: keepLeft,
                                           previousKeepLeft: previous.stake.keepLeft) {
                case .release: self.discardContainer(for: previous)
                case .detach:
                    outgoing?.layer?.opacity = 1
                    outgoing?.removeFromSuperview()
                case .stay: return
                }
                previous.viewDidDisappear(animated)
            }, arrived: { [weak self, weak incoming = incoming.view] in
                guard let self else { return }
                controller.viewDidAppear(animated)
                guard let incoming, let window = self.hostWindow, !self.navigationIsCovered(in: window) else { return }
                _ = controller.becomeFirstResponder()
                self.navigation.restoreFocus(for: controller, in: incoming, window: window)
            }, cleanup: { lock?(false) })
        if !animated { CATransaction.commit() }
    }

    @objc private func interfaceDirectionDidChange() {
        guard isLoaded() else { return }
        for owner in stack where owner.isLoaded() {
            owner.navigationBarContentDidChange()
        }
        viewDidResized(view.frame.size)
    }

    open override func applyAppearance(_ theme: AnyObject) {
        super.applyAppearance(theme)
        (headerOwners[.call] as? LoomAppearanceView)?.applyAppearance(theme)
        for owner in stack {
            guard let page = existingContainerOf(owner) else { continue }
            (page.backdrop as? LoomAppearanceView)?.applyAppearance(theme)
            page.backdrop.background = owner.backdorColor
            owner.applyPageCorners()
            owner.navigationBarSurface?.update(context: NavigationBarStyle.context())
            owner.syncNavigationBar()
        }
    }

    public func back(animated: Bool = true, forceAnimated: Bool = false, animationStyle: ViewControllerStyle = .pop, checkHandler: Bool = true) {
        guard !isLocked, let last = stack.last, !checkHandler || last.invokeNavigationBack() else { return }
        guard let target = navigation.previous else {
            doSomethingOnEmptyBack?()
            return
        }
        let style = ContainerLayout.back(animationStyle, animated: animated, empty: isMainStack && target === defaultEmpty, always: alwaysAnimate, forced: forceAnimated)
        navigation.pop()?.didRemovedFromStack()
        show(target, style)
    }

    public var doSomethingOnEmptyBack: (() -> Void)? = nil

    private func destination(_ action: NavigationTarget.Action, _ index: Int? = nil) -> NavigationTarget {
        NavigationTarget(action, index: index, depth: stack.count, locked: isLocked, showsRoot: controller == empty)
    }

    public func to(index: Int? = nil) {
        switch destination(.index, index) {
        case .root: popLoomToRoot(false)
        case .stay: return
        case let .screen(index):
            let target = stack[index]
            for screen in navigation.truncate(to: index + 1) { removeFromStack(screen) }
            show(target, .none)
        }
    }

    public func gotoEmpty(_ animated: Bool = true) {
        if destination(.empty) == .root { popLoomToRoot(animated) }
    }

    public func close(animated: Bool = true) {
        if destination(.close) == .root { popLoomToRoot(animated) }
    }

    private func popLoomToRoot(_ animated: Bool) {
        if stack.first !== empty { navigation.insert(empty, at: 0) }
        for removed in navigation.popToRoot().reversed() { removeFromStack(removed, replacingWith: .pop) }
        show(empty, ContainerLayout.back(.pop, animated: animated))
    }

    public func removeImmediately(_ controller: LoomScreenHost, upNext: Bool = true) {
        switch NavigationRemoval(index: stack.firstIndex(where: { $0 === controller }), depth: stack.count, isRoot: controller === empty, opensNext: upNext) {
        case .ignore: return
        case .returnToRoot: popLoomToRoot(false)
        case let .remove(showsPrevious):
            if showsPrevious, let previousController { show(previousController, .none) }
            navigation.remove(controller)
            removeFromStack(controller)
        }
    }

    public func removeUntil(_ controllerType: LoomScreenHost.Type) {
        let name = NSStringFromClass(controllerType)
        removeUntil { $0.className == name }
    }

    public func removeUntil(_ matches: (LoomScreenHost) -> Bool) {
        for page in navigation.truncate(to: NavigationRemoval.kept(through: stack.firstIndex(where: matches))).reversed() { removeFromStack(page) }
        if let top = stack.last, top !== controller { show(top, .none) }
    }

    public func removeAll() {
        for page in navigation.truncate(to: 0) { discardContainer(for: page) }
    }

    func navigationIsCovered(in window: NSWindow) -> Bool {
        if !window.sheets.isEmpty || LoomView.windowBridge.blocksNavigationSwipe(window) || LoomMenuPresenter.isShown { return true }
        let presented = LoomDocumentModal.presented
        if let modal, presented.last(where: { $0.presentingWindow === window && $0.content != nil }) === modal { return false }
        return presented.contains { $0.isPresented(in: window) }
    }

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let bridge = LoomView.windowBridge
        if let window = hostWindow {
            let main = isMainStack
            bridge.setKeyHandler(window, self, NavigationKey.commandBack.rawValue, responderPriority, [.command]) { [weak self] _ in
                guard let self, self.acceptsNavigationKey else { return .rejected }
                if self.controller.commandBackKeyPassThrough { return .invokeNext }
                return self.isMainStack ? self.backKeyAction() : self.invokeEmbeddedBack(self.controller.backKeyAction())
            }
            for key in NavigationKey.plain(inMainStack: main) {
                bridge.setKeyHandler(window, self, key.rawValue, key.priority(inMainStack: main, own: responderPriority), nil) { [weak self] _ in
                    guard let self else { return .rejected }
                    if main { return self.perform(key) }
                    guard self.acceptsNavigationKey else { return .rejected }
                    return self.invokeEmbeddedBack(self.controller.escapeKeyAction())
                }
            }
        }
        containerView.onHorizontalSwipe(in: hostWindow) { [weak self] state, animated in
            guard let self, let window = self.hostWindow else { return false }
            return state.navigate(SwipeStage(host: self, window: window), animated: animated)
        }
    }

    private struct SwipeStage: NavigationSwipeStage {
        let host: LoomNavigationHost
        let window: NSWindow

        var pageIsMoving: Bool { host.containerOf(host.controller).view.layer?.animationKeys() != nil }
        var isCovered: Bool { host.navigationIsCovered(in: window) }
        var pointerIsClaimed: Bool {
            let point = window.mouseLocationOutsideOfEventStream
            let hit = window.contentView.flatMap { $0.hitTest($0.convert(point, from: nil)) }
            return LoomSwipeTracker.isConsumed(at: point, startingAt: hit, parent: \.superview)
        }
        var canGoBack: Bool { host.previousController != nil && host.controller.supportSwipes && !host.isLocked }
        var hasOpenSwipe: Bool { host.navigation.interactiveX != nil }

        func announce(_ swipe: LoomSwipeTracker) {
            host.controller.hostedSwipe?(swipe, host.controller, false)
            host.previousController?.hostedSwipe?(swipe, host.controller, true)
        }

        func begin() {
            guard let previous = host.previousController else { return }
            let destination = host.place(previous, host.pageFrame(for: previous, .swipe, fullSlide: host.controller.fullSlideAnimation))
            host.navigation.beginSwipe(active: host.containerOf(host.controller), previous: destination,
                                       distanceThreshold: host.controller.swipeBackUsesDistanceThreshold)
        }

        func track(_ distance: CGFloat) -> CGFloat { host.navigation.trackSwipe(distance, geometry: host.stageGeometry) }
        func unlock() { host.navigation.locked = false }
        func goBack() { host.back(forceAnimated: true, checkHandler: !host.controller.committedSwipeBackBypassesBackHandler) }
        func abort() { LoomView.windowBridge.abortSwiping(window) }

        func settle(animated: Bool) {
            let curve = ContainerLayout.curve("navigationCurve")
            host.navigation.cancelSwipe(geometry: host.stageGeometry, duration: ContainerLayout.metric("motion"), curve: curve == .spring ? nil : curve, animated: animated)
        }
    }

    private func perform(_ key: NavigationKey) -> KeyHandlerResult {
        switch key {
        case .escape: return escapeKeyAction()
        case .submit: return returnKeyAction()
        case .back, .commandBack: return backKeyAction()
        case .next: return nextKeyAction()
        }
    }

    private var acceptsNavigationKey: Bool {
        guard let window = hostWindow, view.window === window else { return false }
        return !view.isHiddenOrHasHiddenAncestor && !navigationIsCovered(in: window)
    }

    private func invokeEmbeddedBack(_ result: KeyHandlerResult) -> KeyHandlerResult {
        NavigationKeyRoute.embedded(result, depth: stack.count) { back() }
    }

    open override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let window = hostWindow {
            LoomView.windowBridge.removeAllHandlers(window, self)
            LoomView.windowBridge.removeAllHandlers(window, containerView)
        }
    }

    private var keyRoute: NavigationKeyRoute {
        NavigationKeyRoute(locked: isLocked, covered: hostWindow.map { navigationIsCovered(in: $0) } ?? false, depth: stack.count)
    }

    open override func backKeyAction() -> KeyHandlerResult {
        isMainStack ? keyRoute.back({ controller.backKeyAction() }, goBack: { back() }) : super.backKeyAction()
    }

    open override func escapeKeyAction() -> KeyHandlerResult {
        isMainStack ? keyRoute.back({ controller.escapeKeyAction() }, goBack: { back() }) : super.escapeKeyAction()
    }

    open override func nextKeyAction() -> KeyHandlerResult {
        isMainStack ? keyRoute.next { controller.nextKeyAction() } : super.nextKeyAction()
    }

    open override func returnKeyAction() -> KeyHandlerResult {
        isMainStack ? controller.returnKeyAction() : super.returnKeyAction()
    }
}
