import AppKit
import LoomCore
import LoomCoreAnimation

public final class LoomNavigationController<Screen: AnyObject> {
    public let stage: LoomNavigationStage
    private var stack: ScreenStack<Screen>
    public var screens: [Screen] { stack.screens }
    public private(set) var displayed: Screen
    public var previous: Screen? { screens.dropLast().last }
    public var locked = false
    private var generation = 0
    private let swipe = LoomSwipeBack()
    private var interaction: (active: LoomPage, previous: LoomPage)?
    public var onDisplay: ((Screen) -> Void)?

    private final class Focus {
        weak var view: NSView?

        init(_ view: NSView) {
            self.view = view
        }
    }

    private var focus: [ObjectIdentifier: Focus] = [:]

    public init(root: Screen) {
        stack = ScreenStack(root: root)
        displayed = root
        stage = LoomNavigationStage(frame: .zero)
    }

    public func setRoot(_ screen: Screen) {
        if let root = screens.first, root !== screen { remove(root) }
        insert(screen, at: 0)
    }

    public func insert(_ screen: Screen, at index: Int) {
        stack.insert(screen, at: index)
    }

    @discardableResult
    public func remove(_ screen: Screen) -> Bool {
        guard stack.remove(screen) else { return false }
        forgetFocus(for: screen)
        return true
    }

    @discardableResult
    public func truncate(to count: Int) -> [Screen] {
        let removed = stack.truncate(to: count)
        for screen in removed { forgetFocus(for: screen) }
        return removed
    }

    public func push(_ screen: Screen) {
        insert(screen, at: screens.count)
    }

    @discardableResult
    public func pop() -> Screen? {
        guard let screen = stack.pop() else { return nil }
        forgetFocus(for: screen)
        return screen
    }

    @discardableResult
    public func replace(with screen: Screen, above root: Screen) -> [Screen] {
        let removed = stack.replace(with: screen, above: root)
        for screen in removed { forgetFocus(for: screen) }
        return removed
    }

    @discardableResult
    public func popToRoot() -> [Screen] { truncate(to: 1) }

    public func beginSwipe(active: LoomPage, previous: LoomPage, distanceThreshold: Bool) {
        locked = true
        stage.swipeBackUsesDistanceThreshold = distanceThreshold
        interaction = (active, previous)
        swipe.begin(on: stage, active: active, previous: previous)
    }

    public func trackSwipe(_ delta: CGFloat, geometry: LoomStageGeometry) -> CGFloat {
        guard let pair = interaction else { return 0 }
        return swipe.update(on: stage, delta: delta, geometry: geometry, active: pair.active.view, activeMetrics: pair.active.metrics,
                            previous: pair.previous.view, previousMetrics: pair.previous.metrics)
    }

    public func cancelSwipe(geometry: LoomStageGeometry, duration: CFTimeInterval, curve: CAMediaTimingFunctionName?, animated: Bool) {
        guard let pair = interaction else { return }
        interaction = nil
        locked = false
        let hidden = previous
        swipe.cancel(on: stage, geometry: geometry, active: pair.active.view, activeMetrics: pair.active.metrics,
                     previous: pair.previous.view, previousMetrics: pair.previous.metrics, duration: duration, curve: curve,
                     animated: animated, previousStillHidden: { [weak self, weak hidden] in self?.displayed !== hidden })
    }

    public var interactiveX: CGFloat? { interaction.map { stage.logicalX(of: $0.previous.view) } }

    public func display(_ screen: Screen, page: LoomPage, replacing outgoing: LoomPage?, push: Bool,
                        geometry: LoomStageGeometry, duration: CFTimeInterval, interactiveX: CGFloat?,
                        updateHeaders: () -> Void, departed: @escaping () -> Void, arrived: @escaping () -> Void,
                        cleanup: @escaping () -> Void) {
        generation &+= 1
        let ticket = generation
        let previous = displayed
        locked = true
        let commit = {
            self.displayed = screen
            self.onDisplay?(screen)
        }
        let finish = { [weak self] in
            defer { cleanup() }
            guard let self, self.generation == ticket, self.displayed === screen else { return }
            arrived()
            if self.generation == ticket { self.locked = false }
        }
        defer {
            if interaction != nil {
                interaction = nil
                swipe.removeUnderlays()
            }
        }
        guard let outgoing else {
            stage.addSubview(page.view)
            commit()
            departed()
            finish()
            updateHeaders()
            return
        }
        let plan = LoomTransitionPlan(isPush: push, geometry: geometry, incoming: page.metrics, outgoing: outgoing.metrics,
                                      outgoingX: stage.logicalX(of: outgoing.view), interactiveX: interactiveX)
        stage.transition(isPush: push, incoming: page, outgoing: outgoing, plan: plan, motion: geometry.motion(base: duration),
                         interactive: interactiveX != nil, commit: commit, updateHeaders: updateHeaders,
                         outgoingFinished: { [weak self] _ in
                             guard let self, self.displayed !== previous else { return }
                             departed()
                         }, incomingFinished: { _ in finish() })
    }

    public func rememberFocus(for screen: Screen, in page: NSView, window: NSWindow) {
        var view = window.firstResponder as? NSView
        if let editor = view as? NSTextView, editor.isFieldEditor {
            view = editor.delegate as? NSView
        }
        guard let view, view.isDescendant(of: page), view !== page else { return }
        focus[ObjectIdentifier(screen)] = Focus(view)
    }

    public func forgetFocus(for screen: Screen) {
        focus.removeValue(forKey: ObjectIdentifier(screen))
    }

    @discardableResult
    public func restoreFocus(for screen: Screen, in page: NSView, window: NSWindow) -> Bool {
        guard let view = focus.removeValue(forKey: ObjectIdentifier(screen))?.view,
              view.window === window, !view.isHiddenOrHasHiddenAncestor, view.isDescendant(of: page) else { return false }
        return window.makeFirstResponder(view)
    }
}

extension LoomNavigationController {
    public func push(contentsOf pages: [Screen], display: (Screen) -> Void = { _ in }) {
        guard let last = pages.last else { return }
        for page in pages { push(page) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        display(last)
        CATransaction.commit()
    }
}

public struct LoomSectionMotion: Equatable {
    public var duration: CFTimeInterval
    public var timing: CAMediaTimingFunction
    public var shift: CGFloat?

    public init(duration: CFTimeInterval, timing: CAMediaTimingFunction, shift: CGFloat? = nil) {
        self.duration = max(0, duration)
        self.timing = timing
        self.shift = shift.map { max(0, $0) }
    }
}

public protocol LoomStageDropTarget: AnyObject {
    func enter(_ sender: NSDraggingInfo)
    func updateDrop(at location: NSPoint)
    func performDrop(at location: NSPoint) -> Bool
    func endDrop()
}

public final class LoomNavigationStage: NSView {
    public weak var dropTarget: LoomStageDropTarget?

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { dropTarget != nil || super.acceptsFirstMouse(for: event) }
    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let dropTarget else { return [] }
        dropTarget.enter(sender)
        return .copy
    }
    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let dropTarget else { return [] }
        dropTarget.updateDrop(at: sender.draggingLocation)
        return .copy
    }
    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { dropTarget?.performDrop(at: sender.draggingLocation) ?? false }
    public override func draggingExited(_ sender: NSDraggingInfo?) { dropTarget?.endDrop() }
    public override func draggingEnded(_ sender: NSDraggingInfo?) { dropTarget?.endDrop() }

    private static let positionKey = "position"
    private static let opacityKey = "opacity"
    public static var standardHeaderMotion: LoomSectionMotion { LoomSectionMotion(duration: NavigationLayout.metrics.dimension("header"), timing: CAMediaTimingFunction(name: .init(rawValue: NavigationLayout.metrics.layoutName("headerCurve")))) }
    public static var headerMotion = standardHeaderMotion

    private final class AnimationCompletion: NSObject, CAAnimationDelegate {
        var completion: ((Bool) -> Void)?

        init(_ completion: @escaping (Bool) -> Void) {
            self.completion = completion
        }

        func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
            completion?(flag)
        }
    }

    public var swipeBackUsesDistanceThreshold = false

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        autoresizesSubviews = false
    }

    required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { true }
    public override var wantsDefaultClipping: Bool { false }

    public func prepareTransition(to incoming: NSView, from outgoing: NSView, isPush: Bool, updateHeaders: () -> Void) -> () -> Void {
        let layer = incoming.layer
        let detached = layer?.superlayer == nil
        let opacity = layer?.opacity ?? 1
        if detached { layer?.opacity = 0 }
        addSubview(incoming, positioned: isPush ? .above : .below, relativeTo: outgoing.superview === self ? outgoing : nil)
        updateHeaders()
        if detached { CATransaction.flush() }
        return {
            if detached { layer?.opacity = opacity }
        }
    }

    public struct Header {
        public let view: NSView
        public let height: CGFloat
        public let realHeight: CGFloat

        public init(view: NSView, height: CGFloat, realHeight: CGFloat) {
            self.view = view
            self.height = height
            self.realHeight = realHeight
        }
    }

    @discardableResult
    public func layoutHeaders(_ headers: [Header], x: CGFloat, width: CGFloat, place: (NSView, NSRect) -> Void) -> CGFloat {
        var rows = LoomHeaderRows()
        for header in headers {
            let top = rows.add(height: header.height, realHeight: header.realHeight)
            let dismissal = header.view.layer?.animation(forKey: Self.positionKey)?.delegate as? AnimationCompletion
            dismissal?.completion = nil
            if header.view.superview !== self {
                addSubview(header.view)
            }
            place(header.view, NSRect(x: x, y: top, width: width, height: header.realHeight))
            if let dismissal, header.view.layer?.animation(forKey: Self.positionKey)?.delegate === dismissal {
                header.view.layer?.removeAnimation(forKey: Self.positionKey)
            }
        }
        return rows.overflow
    }

    public static func dismissHeader(_ view: NSView, height: CGFloat, animated: Bool) {
        let motion = headerMotion
        guard animated, motion.duration > 0, let layer = view.layer,
              let travel = LoomHeaderRows.dismissal(top: view.frame.minY, height: height) else {
            view.removeFromSuperview()
            return
        }
        let from = layer.position
        let to = NSPoint(x: from.x, y: from.y - travel)
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = NSValue(point: from)
        animation.toValue = NSValue(point: to)
        animation.duration = motion.duration
        animation.timingFunction = motion.timing
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        animation.delegate = AnimationCompletion { [weak view] _ in
            view?.removeFromSuperview()
        }
        layer.add(animation, forKey: Self.positionKey)
    }

    public func raiseHeaders(_ headers: [Header]) {
        for header in headers {
            addSubview(header.view, positioned: .above, relativeTo: nil)
        }
    }

    public func setPageFrame(_ frame: NSRect, for page: NSView, animated: Bool) {
        guard page.frame != frame else { return }
        guard animated, let layer = page.layer else {
            page.layer?.removeAnimation(forKey: "loom.header.position")
            page.layer?.removeAnimation(forKey: "loom.header.bounds")
            page.frame = frame
            return
        }
        let presentation = layer.presentation() ?? layer
        let y = presentation.position.y
        let bounds = presentation.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        page.frame = frame
        if y != layer.position.y {
            Self.animate(layer, key: "loom.header.position", keyPath: "position.y", from: y, to: layer.position.y, duration: Self.headerMotion.duration, curve: nil, timing: Self.headerMotion.timing)
        }
        if bounds.size != layer.bounds.size {
            Self.animate(layer, key: "loom.header.bounds", keyPath: "bounds", from: NSValue(rect: bounds), to: NSValue(rect: layer.bounds), duration: Self.headerMotion.duration, curve: nil, timing: Self.headerMotion.timing)
        }
        CATransaction.commit()
    }

    public static let directionDidChange = Notification.Name("LoomNavigationStageDirectionDidChange")

    public static var rightToLeft = false {
        didSet {
            guard rightToLeft != oldValue else { return }
            NotificationCenter.default.post(name: directionDidChange, object: nil)
        }
    }

    public static func pageX(_ x: CGFloat, width: CGFloat, in containerWidth: CGFloat) -> CGFloat {
        NavigationLayout.pageX(x, width: width, in: containerWidth, rightToLeft: rightToLeft)
    }

    public static var sectionMotion: LoomSectionMotion?

    public static func retreat(width: CGFloat, fullSlide: Bool) -> CGFloat {
        NavigationLayout.retreat(width: width, fullSlide: fullSlide, shift: sectionMotion?.shift)
    }

    public static func swipePosition(delta: CGFloat, width: CGFloat, activeX: CGFloat, previousX: CGFloat, fullSlide: Bool) -> (position: CGFloat, previous: CGFloat, opacity: Float) {
        NavigationLayout.swipePosition(delta: delta, width: width, activeX: activeX, previousX: previousX, fullSlide: fullSlide)
    }

    public static func move(_ view: NSView, to x: CGFloat, duration: CFTimeInterval, animated: Bool = true, curve: CAMediaTimingFunctionName? = nil, timing: CAMediaTimingFunction? = nil, completion: ((Bool) -> Void)? = nil) {
        guard x.isFinite else {
            completion?(false)
            return
        }
        let origin = view.frame.origin
        let target = NSPoint(x: x, y: origin.y)
        guard let layer = view.layer else {
            view.setFrameOrigin(target)
            completion?(true)
            return
        }
        let change = LoomStageChange(from: Double(origin.x), to: Double(x), running: layer.animation(forKey: positionKey) != nil,
                                     shown: layer.presentation().map { Double($0.frame.minX) }, duration: duration, animated: animated)
        if case .stop = change { layer.removeAnimation(forKey: positionKey) }
        view.setFrameOrigin(target)
        guard case let .run(plan) = change else {
            completion?(true)
            return
        }
        let offset = NSPoint(x: CGFloat(plan.from - plan.to), y: 0)
        animate(layer, key: positionKey, from: NSValue(point: offset), to: NSValue(point: .zero), duration: plan.duration, curve: curve, timing: timing, additive: true, completion: completion)
    }

    public static func fade(_ view: NSView, to value: Float, duration: CFTimeInterval, animated: Bool = true, curve: CAMediaTimingFunctionName? = nil, timing: CAMediaTimingFunction? = nil) {
        guard value.isFinite, let layer = view.layer else { return }
        let target = min(1, max(0, value))
        switch LoomStageChange(from: Double(layer.opacity), to: Double(target), running: layer.animation(forKey: opacityKey) != nil,
                               shown: layer.presentation().map { Double($0.opacity) }, duration: duration, animated: animated) {
        case let .run(plan):
            animate(layer, key: opacityKey, from: Float(plan.from), to: Float(plan.to), duration: plan.duration, curve: curve, timing: timing)
        case .stop:
            layer.removeAnimation(forKey: opacityKey)
        case .keep:
            break
        }
        layer.opacity = target
    }

    private static func animate(_ layer: CALayer, key: String, keyPath: String? = nil, from: Any, to: Any, duration: CFTimeInterval, curve: CAMediaTimingFunctionName?, timing: CAMediaTimingFunction? = nil, additive: Bool = false, completion: ((Bool) -> Void)? = nil) {
        let animation: CABasicAnimation
        if let timing = timing ?? curve.map(CAMediaTimingFunction.init(name:)) {
            animation = CABasicAnimation(keyPath: keyPath ?? key)
            animation.duration = duration
            animation.timingFunction = timing
        } else {
            animation = CASpringAnimation.navigation(keyPath: keyPath ?? key, duration: duration)
        }
        animation.fromValue = from
        animation.toValue = to
        animation.fillMode = .forwards
        animation.delegate = completion.map(AnimationCompletion.init)
        animation.isAdditive = additive
        layer.add(animation, forKey: key)
    }
}

extension LoomSwipeTracker {
    public init?(_ event: NSEvent, inverted: Bool) {
        guard event.type == .scrollWheel, event.phase == .began, Self.begins(scrollingDeltaX: event.scrollingDeltaX, scrollingDeltaY: event.scrollingDeltaY) else { return nil }
        self.init(fingerDelta: Self.fingerDelta(scrollingDeltaX: event.scrollingDeltaX, inverted: inverted, rightToLeft: LoomNavigationStage.rightToLeft), at: event.timestamp)
    }

    public func advanced(by event: NSEvent?, inverted: Bool, width: CGFloat, flings: Bool) -> Self? {
        guard let event, event.type == .scrollWheel else { return aborted }
        if event.phase == .ended || event.phase == .cancelled {
            return ending(width: width, at: event.timestamp, cancelled: event.phase == .cancelled, flings: flings)
        }
        guard event.phase == .changed else { return nil }
        var result = self
        result.track(fingerDelta: Self.fingerDelta(scrollingDeltaX: event.scrollingDeltaX, inverted: inverted, rightToLeft: LoomNavigationStage.rightToLeft), at: event.timestamp)
        return result
    }
}

public extension LoomNavigationStage {
    static func installLayoutTokens(_ tokens: [String: Int]) {
        NavigationLayout.install(tokens)
    }
}

public struct LoomPageMotion {
    public var duration: CFTimeInterval
    public var timing: CAMediaTimingFunction?

    public init(duration: CFTimeInterval, timing: CAMediaTimingFunction?) {
        self.duration = duration
        self.timing = timing
    }
}

extension LoomStageGeometry {
    public func motion(base: CFTimeInterval) -> LoomPageMotion {
        if let section = LoomNavigationStage.sectionMotion {
            return LoomPageMotion(duration: section.duration, timing: section.timing)
        }
        return LoomPageMotion(duration: scaled(base), timing: nil)
    }
}

extension LoomTransitionPlan {
    public init(isPush: Bool, geometry: LoomStageGeometry, incoming: LoomPageMetrics, outgoing: LoomPageMetrics, outgoingX: CGFloat, interactiveX: CGFloat?) {
        self.init(isPush: isPush, geometry: geometry, incoming: incoming, outgoing: outgoing, outgoingX: outgoingX,
                  interactiveX: interactiveX, shift: LoomNavigationStage.sectionMotion?.shift)
    }
}

public struct LoomPage {
    public let view: NSView
    public let backdrop: NSView
    public var metrics: LoomPageMetrics
    public var opaque: Bool { metrics.opaque }

    public init(view: NSView, backdrop: NSView, opaque: Bool) {
        self.view = view
        self.backdrop = backdrop
        self.metrics = LoomPageMetrics(opaque: opaque)
    }
}

extension LoomNavigationStage {
    public func logicalX(of page: NSView) -> CGFloat {
        Self.pageX(page.frame.minX, width: page.frame.width, in: frame.width)
    }

    func place(_ page: NSView, at x: CGFloat) {
        page.setFrameOrigin(NSPoint(x: Self.pageX(x, width: page.frame.width, in: frame.width), y: page.frame.minY))
    }

    func slide(_ page: NSView, to x: CGFloat, duration: CFTimeInterval, animated: Bool = true, curve: CAMediaTimingFunctionName? = nil, timing: CAMediaTimingFunction? = nil, completion: ((Bool) -> Void)? = nil) {
        Self.move(page, to: Self.pageX(x, width: page.frame.width, in: frame.width), duration: duration, animated: animated, curve: curve, timing: timing, completion: completion)
    }

    func underlay(in page: NSView) -> CALayer? {
        guard let host = page.layer else { return nil }
        let underlay = CALayer()
        underlay.frame = NSRect(x: frame.minX, y: -page.frame.minY, width: frame.width, height: frame.height)
        host.insertSublayer(underlay, at: 0)
        return underlay
    }

    public func transition(isPush: Bool, incoming: LoomPage, outgoing: LoomPage, plan: LoomTransitionPlan, motion: LoomPageMotion, interactive: Bool, commit: () -> Void, updateHeaders: () -> Void, outgoingFinished: @escaping (Bool) -> Void, incomingFinished: @escaping (Bool) -> Void) {
        if !interactive {
            incoming.backdrop.layer?.opacity = isPush ? 0 : 1
            outgoing.backdrop.layer?.opacity = 1
        }
        commit()

        let incomingUnderlay = incoming.opaque ? nil : underlay(in: incoming.view)
        let outgoingUnderlay = outgoing.opaque ? nil : underlay(in: outgoing.view)

        let parkBeforeAttach = isPush && incoming.view.superview == nil
        if parkBeforeAttach {
            place(incoming.view, at: plan.incomingFrom)
        }
        let reveal = prepareTransition(to: incoming.view, from: outgoing.view, isPush: isPush, updateHeaders: updateHeaders)

        CATransaction.begin()
        defer {
            reveal()
            CATransaction.commit()
        }
        place(outgoing.view, at: plan.outgoingFrom)
        if !parkBeforeAttach {
            place(incoming.view, at: plan.incomingFrom)
        }

        if isPush {
            Self.fade(incoming.backdrop, to: 1, duration: motion.duration / 3, animated: true, curve: nil, timing: motion.timing)
        }
        slide(outgoing.view, to: plan.outgoingTo, duration: motion.duration, timing: motion.timing, completion: { [weak outgoingUnderlay] finished in
            outgoingUnderlay?.removeFromSuperlayer()
            outgoingFinished(finished)
        })
        slide(incoming.view, to: plan.incomingTo, duration: motion.duration, timing: motion.timing, completion: { [weak incomingUnderlay] finished in
            incomingUnderlay?.removeFromSuperlayer()
            incomingFinished(finished)
        })
        if !isPush {
            Self.fade(outgoing.backdrop, to: 0, duration: motion.duration / 3, animated: true, curve: nil, timing: motion.timing)
        }
    }
}

public final class LoomSwipeBack {
    private final class Underlay {
        weak var layer: CALayer?

        init(_ layer: CALayer) {
            self.layer = layer
        }
    }

    private var underlays: [Underlay] = []

    public init() {}

    public func removeUnderlays() {
        let views = underlays
        underlays.removeAll()
        for underlay in views {
            underlay.layer?.removeFromSuperlayer()
        }
    }

    public func begin(on stage: LoomNavigationStage, active: LoomPage, previous: LoomPage) {
        stage.addSubview(previous.view, positioned: .below, relativeTo: active.view)
        removeUnderlays()
        if !previous.opaque, let underlay = stage.underlay(in: previous.view) {
            underlays.append(Underlay(underlay))
        }
        if !active.opaque, let underlay = stage.underlay(in: active.view) {
            underlays.append(Underlay(underlay))
        }
    }

    public func update(on stage: LoomNavigationStage, delta: CGFloat, geometry: LoomStageGeometry, active: NSView, activeMetrics: LoomPageMetrics, previous: NSView, previousMetrics: LoomPageMetrics) -> CGFloat {
        let plan = LoomSwipeBackPlan(geometry: geometry, active: activeMetrics, previous: previousMetrics, shift: LoomNavigationStage.sectionMotion?.shift)
        let frame = plan.frame(at: delta)
        stage.place(active, at: frame.activeX)
        stage.place(previous, at: frame.previousX)
        active.layer?.opacity = frame.activeOpacity
        return frame.travelled
    }

    public func cancel(on stage: LoomNavigationStage, geometry: LoomStageGeometry, active: NSView, activeMetrics: LoomPageMetrics, previous: NSView, previousMetrics: LoomPageMetrics, duration: CFTimeInterval, curve: CAMediaTimingFunctionName?, animated: Bool, previousStillHidden: @escaping () -> Bool) {
        let plan = LoomSwipeBackPlan(geometry: geometry, active: activeMetrics, previous: previousMetrics, shift: LoomNavigationStage.sectionMotion?.shift)
        let motion = geometry.motion(base: duration)
        stage.slide(active, to: plan.activeRestX, duration: motion.duration, animated: animated, curve: curve, timing: motion.timing)
        LoomNavigationStage.fade(active, to: 1, duration: motion.duration / 2, animated: animated, curve: .easeOut, timing: motion.timing)
        stage.slide(previous, to: plan.previousRestX, duration: motion.duration, animated: animated, curve: curve, timing: motion.timing, completion: { [weak self, weak previous] completed in
            if completed {
                self?.removeUnderlays()
            }
            if completed, plan.coversPrevious, previousStillHidden() {
                previous?.removeFromSuperview()
            }
        })
    }
}

extension CASpringAnimation {
    static func navigation(keyPath: String, duration: TimeInterval) -> CASpringAnimation {
        let plan = NavigationLayout.spring(duration: duration)
        let spring = CASpringAnimation(keyPath: keyPath)
        spring.mass = 3
        spring.stiffness = plan.stiffness
        spring.damping = plan.damping
        spring.initialVelocity = 0
        spring.duration = plan.duration
        spring.speed = plan.speed
        spring.timingFunction = CAMediaTimingFunction(name: .init(rawValue: plan.curve))
        return spring
    }
}

extension LoomModalTransition {
    public struct Settings {
        let reduceMotion: () -> Bool
        let durationScale: () -> Double
        let snapshot: (NSView) -> CGImage?
        let configureMask: (CAShapeLayer) -> Void
        let prepareViews: ([NSView], () -> Void) -> () -> Void
        let makeDelegate: (@escaping (Bool) -> Void) -> CAAnimationDelegate

        public init(reduceMotion: @escaping () -> Bool, durationScale: @escaping () -> Double,
                    snapshot: @escaping (NSView) -> CGImage?, configureMask: @escaping (CAShapeLayer) -> Void,
                    prepareViews: @escaping ([NSView], () -> Void) -> () -> Void,
                    makeDelegate: @escaping (@escaping (Bool) -> Void) -> CAAnimationDelegate) {
            self.reduceMotion = reduceMotion
            self.durationScale = durationScale
            self.snapshot = snapshot
            self.configureMask = configureMask
            self.prepareViews = prepareViews
            self.makeDelegate = makeDelegate
        }
    }

    @discardableResult
    public static func open(host: NSView, realView: NSView?, liveContent: NSView?, restoreLiveContent: ((NSView) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalTransition.allCorners, from controlRect: NSRect, to modalRect: NSRect, settings: Settings, completion: @escaping () -> Void) -> LoomModalTransition? {
        run(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent, controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor, borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius, controlCornerRadius: controlCornerRadius, controlCorners: controlCorners, control: controlRect, modal: modalRect, opening: true, settings: settings, completion: completion)
    }

    @discardableResult
    public static func close(host: NSView, realView: NSView?, liveContent: NSView?, restoreLiveContent: ((NSView) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalTransition.allCorners, to controlRect: NSRect, from modalRect: NSRect, liveControl: (layer: CALayer, host: NSView)? = nil, startingFrame: NSRect? = nil, settings: Settings, completion: @escaping () -> Void) -> LoomModalTransition? {
        run(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent, controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor, borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius, controlCornerRadius: controlCornerRadius, controlCorners: controlCorners, control: controlRect, modal: modalRect, opening: false, liveControl: liveControl, startingFrame: startingFrame, settings: settings, completion: completion)
    }

    private static func run(host: NSView, realView: NSView?, liveContent: NSView?, restoreLiveContent: ((NSView) -> Void)?, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat, borderColor: CGColor?, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask, control: NSRect, modal: NSRect, opening: Bool, liveControl: (layer: CALayer, host: NSView)? = nil, startingFrame: NSRect? = nil, settings: Settings, completion: @escaping () -> Void) -> LoomModalTransition? {
        let content = liveContent.flatMap { ModalMorphRun.movesContent(of: $0.frame.size) ? $0 : nil }
        let image = content == nil ? modalImage ?? realView.flatMap(settings.snapshot) : nil
        guard ModalMorphRun.canStart(reducesMotion: settings.reduceMotion(), hasContent: content != nil || image != nil, control: control, modal: modal),
              let views = ModalMorphViews(host: host, modal: modal, realView: realView, content: content, restore: restoreLiveContent, landing: liveControl?.host) else {
            completion()
            return nil
        }
        let skin = Skin(contents: image, controlImage: controlImage, backgroundColor: backgroundColor, borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius, controlCornerRadius: controlCornerRadius, controlCorners: controlCorners)
        let transition = LoomModalTransition(views, skin: skin, control: control, opening: opening, landingLayer: liveControl?.layer, settings: settings, completion: completion)
        transition.start(to: modal, from: startingFrame)
        return transition
    }

    public static func displayedBounds(_ view: NSView) -> NSRect {
        let bounds = view.bounds
        guard let layer = view.layer else {
            return bounds
        }
        let transform = (layer.presentation() ?? layer).transform
        guard CATransform3DIsAffine(transform) else {
            return bounds
        }
        return ModalMotion.displayedBounds(bounds, layerSize: layer.bounds.size, anchor: layer.anchorPoint, transform: CATransform3DGetAffineTransform(transform))
    }
}

final class ModalMorphViews {
    private struct Home {
        let superview: NSView?
        var frame: NSRect
        let autoresizing: NSView.AutoresizingMask
    }

    let bubble: CALayer
    let shadow: CALayer
    let scale: CGFloat
    private let host: NSView
    private let bubbleView: NSView
    private let shadowView: NSView
    private weak var realView: NSView?
    private var content: NSView?
    private var restore: ((NSView) -> Void)?
    private let landing: NSView?
    private var home: Home?

    init?(host: NSView, modal: NSRect, realView: NSView?, content: NSView?, restore: ((NSView) -> Void)?, landing: NSView?) {
        bubbleView = NSView(frame: modal)
        bubbleView.wantsLayer = true
        shadowView = NSView(frame: modal)
        shadowView.wantsLayer = true
        guard let bubble = bubbleView.layer, let shadow = shadowView.layer else { return nil }
        shadow.shadowColor = NSColor.black.cgColor
        self.bubble = bubble
        self.shadow = shadow
        self.host = host
        self.realView = realView
        self.content = content
        self.restore = restore
        self.landing = landing
        scale = host.window?.backingScaleFactor ?? 2
    }

    var hostLayer: CALayer? { host.layer }
    var contentLayer: CALayer? { content?.layer }
    var contentSize: CGSize? { content?.frame.size }

    func attach(_ control: CALayer, prepare: (([NSView], () -> Void) -> () -> Void)?) -> () -> Void {
        let attach = {
            self.host.addSubview(self.shadowView)
            self.host.addSubview(self.bubbleView)
            self.bubble.addSublayer(control)
        }
        if let prepare { return prepare([shadowView, bubbleView], attach) }
        attach()
        return {}
    }

    func holdContent(_ size: CGSize) {
        guard let content else { return }
        home = Home(superview: content.superview, frame: content.frame, autoresizing: content.autoresizingMask)
        content.autoresizingMask = []
        content.frame = CGRect(origin: .zero, size: size)
        bubbleView.addSubview(content)
    }

    func resize(to modal: NSRect, contentSize: CGSize) {
        bubbleView.frame = modal
        shadowView.frame = modal
        guard let content else { return }
        content.frame = CGRect(origin: .zero, size: contentSize)
        home?.frame.size = contentSize
        content.layoutSubtreeIfNeeded()
    }

    func returnContent() {
        guard let content, let home else { return }
        content.autoresizingMask = home.autoresizing
        content.frame = home.frame
        if let restore { restore(content) } else { home.superview?.addSubview(content) }
        self.content = nil
        self.home = nil
        restore = nil
    }

    func landing(of control: NSRect) -> ModalMorphLanding? {
        landing.map { ModalMorphLanding(frame: $0.convert(control, from: host), viewport: $0.visibleRect) }
    }

    func landingPoint(_ center: NSPoint) -> NSPoint { landing?.convert(center, from: host) ?? center }

    func hideModal() { realView?.isHidden = true }

    func showModal() { realView?.isHidden = false }

    func remove() {
        bubbleView.removeFromSuperview()
        shadowView.removeFromSuperview()
    }
}
