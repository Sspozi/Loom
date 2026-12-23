import AppKit
import LoomCore
import LoomCoreAnimation

public enum LoomHostedKeyframes {
    public static let tracks: [String] = ["x", "y", "width", "height", "cornerRadius", "opacity", "strokeEnd"]
    public static let strokeMaskName = "loom.hostedStrokeMask"

    private static func keyPath(_ track: String) -> String {
        switch track {
        case "x", "y": return "position"
        case "width": return "bounds.size.width"
        case "height": return "bounds.size.height"
        default: return track
        }
    }

    private static func frame(_ value: Double, track: String) -> Any {
        switch track {
        case "x": return NSValue(point: NSPoint(x: value, y: 0))
        case "y": return NSValue(point: NSPoint(x: 0, y: value))
        case "strokeEnd": return NSNumber(value: min(1, max(0, value)))
        default: return NSNumber(value: value)
        }
    }

    @discardableResult
    public static func run(_ value: Value, on layer: CALayer, key: String, timing: CAMediaTimingFunction? = nil, color: ((Double) -> CGColor)? = nil, completion: (() -> Void)? = nil) -> Bool {
        guard case let .record(record) = value, let requested = record["duration"]?.asDouble, requested > 0,
              let frames = LoomKeyframes.parse(value) else { return false }
        var channels: [(track: String, path: String, values: [Any], additive: Bool)] = []
        let absolute = record["absolute"]?.isTruthy == true
        if absolute {
            if let x = frames.values["x"], let y = frames.values["y"], x.count == y.count {
                channels.append(("position", "position", zip(x, y).map { NSValue(point: CGPoint(x: $0, y: $1)) }, false))
            }
            if let w = frames.values["width"], let h = frames.values["height"], w.count == h.count {
                channels.append(("bounds", "bounds", zip(w, h).map { NSValue(rect: CGRect(x: 0, y: 0, width: max(0, $0), height: max(0, $1))) }, false))
            }
        }
        if let matrices = frames.lists["matrix"] {
            let values = matrices.compactMap { CATransform3D(loom: $0).map { NSValue(caTransform3D: $0) } }
            channels.append(("transform", "transform", values, false))
        } else if let scales = frames.values["scale"] {
            channels.append(("transform", "transform", scales.map { NSValue(caTransform3D: CATransform3DMakeScale($0, $0, 1)) }, false))
        }
        for track in tracks {
            if absolute && ["x", "y", "width", "height"].contains(track) { continue }
            guard let numbers = frames.values[track] else { continue }
            channels.append((track, keyPath(track), numbers.map { frame($0, track: track) }, track == "x" || track == "y"))
        }
        if let color, let progress = frames.params["color"] {
            let path = layer is CAShapeLayer ? "fillColor" : "backgroundColor"
            channels.append(("color", path, progress.map(color), false))
        }
        if let gradient = layer as? CAGradientLayer {
            if let x = frames.params["endX"], let y = frames.params["endY"], x.count == y.count {
                let points = zip(x, y).map { NSValue(point: CGPoint(x: $0, y: $1)) }
                channels.append(("endPoint", "endPoint", points, false))
                if let point = points.last { gradient.endPoint = point.pointValue }
            }
            if let stops = frames.lists["gradientStops"], let count = gradient.colors?.count {
                let values = stops.map { ($0.asList ?? []).compactMap { $0.asDouble }.map { NSNumber(value: min(1, max(0, $0))) } }
                if count > 0 && values.allSatisfy({ $0.count == count }) {
                    channels.append(("gradientStops", "locations", values, false))
                    gradient.locations = values.last
                }
            }
        }
        let present = channels.map(\.track)
        guard !present.isEmpty else { return false }
        var mask: CAShapeLayer?
        if present.contains("strokeEnd") {
            guard layer.mask == nil || layer.mask?.name == strokeMaskName, layer.bounds.width > 0, case let .record(spec)? = record["strokeMask"],
                  let data = spec["path"]?.asString, let path = LoomPathData.path(data) else { return false }
            let box = CGFloat(max(1, spec["box"]?.asDouble ?? Double(layer.bounds.width)))
            let scale = layer.bounds.width / box
            let scaled = CGMutablePath()
            scaled.addPath(path, transform: CGAffineTransform(scaleX: scale, y: scale))
            let shape = CAShapeLayer()
            shape.name = strokeMaskName
            shape.frame = layer.bounds
            shape.path = scaled
            shape.fillColor = nil
            shape.strokeColor = CGColor(gray: 0, alpha: 1)
            shape.lineWidth = CGFloat(spec["lineWidth"]?.asDouble ?? 1) * scale
            shape.lineCap = .round
            shape.lineJoin = .round
            mask = shape
        }
        let keep = record["keep"]?.isTruthy == true
        let timeline = timing ?? LoomTiming.parse(record["timelineCurve"]).map(LoomCurve.timingFunction)
        let curves = LoomKeyframeTiming(frames)
        let now = CACurrentMediaTime()
        let isolated = mask != nil || timeline != nil
        if isolated {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if let timeline { CATransaction.setAnimationTimingFunction(timeline) }
        }
        defer { if isolated { CATransaction.commit() } }
        for (track, path, values, additive) in channels {
            let host: CALayer = track == "strokeEnd" ? (mask ?? layer) : layer
            let animation = CAKeyframeAnimation(keyPath: path)
            animation.values = values
            if let times = frames.times, times.count == values.count { animation.keyTimes = times.map { NSNumber(value: $0) } }
            animation.calculationMode = .linear
            animation.timingFunction = timeline
            if timeline == nil { animation.timingFunctions = curves.functions(for: track, values: values.count) }
            animation.isAdditive = additive
            animation.duration = frames.duration
            if frames.delay > 0 || frames.since != nil {
                animation.beginTime = host.convertTime(frames.since ?? now, from: nil) + frames.delay
                animation.fillMode = .backwards
            }
            if keep {
                animation.fillMode = animation.fillMode == .backwards ? .both : .forwards
                animation.isRemovedOnCompletion = false
            }
            let name = !absolute && present.count == 1 ? key : key + "." + track
            if track == present.last, let completion { animation.delegate = LoomAnimationCompletion { _ in completion() } }
            host.add(animation, forKey: name)
        }
        if let mask {
            layer.mask = mask
            if keep, let last = frames.values["strokeEnd"]?.last, last < 1 { return true }
            let release = frames.delay + frames.duration + 0.05
            DispatchQueue.main.asyncAfter(deadline: .now() + release) { [weak layer, weak mask] in
                guard let layer, let mask, layer.mask === mask else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.mask = nil
                CATransaction.commit()
            }
        }
        return true
    }
}

public extension LoomHostedKeyframes {
    static func clip(_ layer: CALayer, size: CGSize, style: LoomRecord) {
        guard let value = style["corners"], let corners = LoomCornerRadii(value, fallback: 0) else { return }
        let mask = layer.mask as? LoomPathMask ?? LoomPathMask()
        let box = CGRect(origin: .zero, size: size)
        let path = corners.path(box)
        let (duration, curve) = LoomCurve.parse(style["animation"] ?? .null)
        if path == mask.path && duration > 0 { return }
        let from = mask.presentation()?.path ?? mask.path
        mask.removeAnimation(forKey: "path")
        mask.path = path
        if layer.mask !== mask { layer.mask = mask }
        if let from, from != path, duration > 0, let curve {
            mask.add(curve.animation(keyPath: "path", from: from, to: path), forKey: "path")
        }
    }

    static func transition(_ spec: LoomRecord, on layer: CALayer, key: String) {
        guard spec["transition"]?.asString == "fade", let duration = spec["duration"]?.asDouble, duration > 0 else { return }
        let transition = CATransition()
        transition.type = .fade
        transition.duration = min(duration, 60)
        transition.timingFunction = LoomTiming.parse(spec["curve"]).map(LoomCurve.timingFunction)
        layer.add(transition, forKey: key)
    }

    static func sequence(_ spec: LoomRecord, frames: [CGImage], on layer: CALayer, key: String) {
        layer.removeAnimation(forKey: key)
        guard !frames.isEmpty else { layer.contents = nil; return }
        let index = min(frames.count - 1, max(0, spec["frame"]?.asInt ?? 0))
        layer.contents = frames[index]
        guard frames.count > 1, let duration = spec["duration"]?.asDouble, duration.isFinite, duration > 0 else { return }
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = frames
        animation.calculationMode = .discrete
        animation.duration = duration
        if spec["repeat"]?.isTruthy == true {
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
        }
        if let since = spec["since"]?.asDouble, since.isFinite {
            animation.beginTime = layer.convertTime(since, from: nil)
        }
        if let offset = spec["offset"]?.asDouble, offset.isFinite { animation.timeOffset = offset }
        layer.add(animation, forKey: key)
    }
}

public extension LoomModifierFlags {
    init(_ flags: NSEvent.ModifierFlags) { self.init(rawValue: flags.rawValue) }
}

public extension LoomEventPhase {
    init(_ phase: NSEvent.Phase) { self.init(rawValue: phase.rawValue) }
}

public extension LoomEventKind {
    private var policyCode: Int {
        switch self {
        case .primaryDown: return 0
        case .primaryDragged: return 1
        case .primaryUp: return 2
        case .secondaryDown: return 3
        case .secondaryDragged: return 4
        case .secondaryUp: return 5
        case .otherDown: return 6
        case .otherDragged: return 7
        case .otherUp: return 8
        case .moved: return 9
        case .entered: return 10
        case .exited: return 11
        case .scroll: return 12
        case .magnify: return 13
        case .smartMagnify: return 14
        case .rotate: return 15
        case .swipe: return 16
        case .keyDown: return 17
        case .keyUp: return 18
        case .modifiersChanged: return 19
        case .other: return 20
        }
    }

    init(_ type: NSEvent.EventType) {
        switch LoomInputEventsPolicy.kindCode(rawValue: Int(type.rawValue)) {
        case 0: self = .primaryDown
        case 1: self = .primaryDragged
        case 2: self = .primaryUp
        case 3: self = .secondaryDown
        case 4: self = .secondaryDragged
        case 5: self = .secondaryUp
        case 6: self = .otherDown
        case 7: self = .otherDragged
        case 8: self = .otherUp
        case 9: self = .moved
        case 10: self = .entered
        case 11: self = .exited
        case 12: self = .scroll
        case 13: self = .magnify
        case 14: self = .smartMagnify
        case 15: self = .rotate
        case 16: self = .swipe
        case 17: self = .keyDown
        case 18: self = .keyUp
        case 19: self = .modifiersChanged
        default: self = .other
        }
    }

    static func mask(_ wanted: Set<LoomEventKind>) -> NSEvent.EventTypeMask {
        let codes = Set(wanted.map(\.policyCode))
        return LoomInputEventsPolicy.eventTypes(for: codes).reduce(into: NSEvent.EventTypeMask()) {
            if let type = NSEvent.EventType(rawValue: UInt($1)) { $0.insert(NSEvent.EventTypeMask(type: type)) }
        }
    }
}

extension NSEvent: LoomInputEvent {
    public var eventKind: LoomEventKind { LoomEventKind(type) }
    public var eventWindow: LoomHostWindow? { window }
    public var eventPhase: LoomEventPhase { LoomEventPhase(phase) }
    public var eventMomentum: LoomEventPhase { LoomEventPhase(momentumPhase) }
    public var eventModifiers: LoomModifierFlags { LoomModifierFlags(modifierFlags) }

    public var rawScrollDelta: (x: Double, y: Double, count: Int) {
        guard let source = cgEvent else { return (Double(scrollingDeltaX), Double(scrollingDeltaY), 0) }
        return LoomInputEventsPolicy.rawScrollDelta(axis2: source.getIntegerValueField(.scrollWheelEventPointDeltaAxis2), axis1: source.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), count: source.getIntegerValueField(.scrollWheelEventScrollCount), fallbackX: Double(scrollingDeltaX), fallbackY: Double(scrollingDeltaY))
    }
}

private final class EventMonitor: LoomEventMonitor {
    private var token: Any?

    init(_ token: Any?) { self.token = token }

    func cancel() {
        guard let token else { return }
        self.token = nil
        NSEvent.removeMonitor(token)
    }

    deinit { cancel() }
}

private final class NotificationMonitor: LoomEventMonitor {
    private let center: NotificationCenter
    private var tokens: [NSObjectProtocol] = []
    private var restore: (() -> Void)?

    init(_ center: NotificationCenter = .default, restore: (() -> Void)? = nil) { (self.center, self.restore) = (center, restore) }

    func observe(_ names: [Notification.Name], of object: AnyObject? = nil, on queue: OperationQueue? = nil, _ action: @escaping (Notification) -> Void) {
        tokens += names.map { center.addObserver(forName: $0, object: object, queue: queue, using: action) }
    }

    func cancel() {
        tokens.forEach(center.removeObserver)
        tokens = []
        restore?()
        restore = nil
    }

    deinit { cancel() }
}

public extension LoomPointerCapture {
    static let system = LoomPointerCapture(lock: {
        NSCursor.hide()
        _ = CGAssociateMouseAndMouseCursorPosition(0)
    }, unlock: {
        _ = CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
    })
}

public enum LoomHostCursor {
    public static func named(_ name: String) -> NSCursor? {
        switch name {
        case "arrow": return .arrow
        case "pointingHand", "pointer": return .pointingHand
        case "iBeam", "text": return .iBeam
        case "iBeamVertical": return .iBeamCursorForVerticalLayout
        case "crosshair": return .crosshair
        case "openHand": return .openHand
        case "closedHand": return .closedHand
        case "resizeLeftRight": return .resizeLeftRight
        case "resizeUpDown": return .resizeUpDown
        case "resizeLeft": return .resizeLeft
        case "resizeRight": return .resizeRight
        case "resizeUp": return .resizeUp
        case "resizeDown": return .resizeDown
        case "operationNotAllowed": return .operationNotAllowed
        case "dragCopy": return .dragCopy
        case "dragLink": return .dragLink
        case "contextualMenu": return .contextualMenu
        case "disappearingItem": return .disappearingItem
        case "resizeNorthWestSouthEast": return system("_windowResizeNorthWestSouthEastCursor")
        case "resizeNorthEastSouthWest": return system("_windowResizeNorthEastSouthWestCursor")
        default: return nil
        }
    }

    private static func system(_ selector: String) -> NSCursor? {
        let sel = NSSelectorFromString(selector)
        guard NSCursor.responds(to: sel) else { return nil }
        return NSCursor.perform(sel)?.takeUnretainedValue() as? NSCursor
    }
}

public enum LoomHostPasteboard {
    public static func copy(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.declareTypes([.string], owner: nil)
        board.setString(text, forType: .string)
    }
}

public struct LoomAppKitInput: LoomInputHost {
    public init() {}

    public var modifiers: LoomModifierFlags { LoomModifierFlags(NSEvent.modifierFlags) }

    public var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    public var reducesTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }

    public func onAccessibilityChange(_ action: @escaping () -> Void) -> LoomEventMonitor {
        let monitor = NotificationMonitor(NSWorkspace.shared.notificationCenter)
        monitor.observe([NSWorkspace.accessibilityDisplayOptionsDidChangeNotification], on: .main) { _ in action() }
        return monitor
    }

    public var isActive: Bool { NSApp?.isActive == true }
    public var eventTime: TimeInterval { NSApp?.currentEvent?.timestamp ?? LoomHostClock.now }

    public func hasModal(over window: LoomHostWindow) -> Bool {
        (window as? NSWindow)?.attachedSheet != nil || NSApp?.modalWindow != nil
    }

    public func capturePointer(in window: LoomHostWindow, lost: @escaping () -> Void) -> LoomEventMonitor {
        let window = window as? NSWindow, enablesMoves = window?.acceptsMouseMovedEvents == false
        if enablesMoves { window?.acceptsMouseMovedEvents = true }
        let monitor = NotificationMonitor { [weak window] in if LoomInputEventsPolicy.restoresMouseMovedEvents(wasDisabled: enablesMoves) { window?.acceptsMouseMovedEvents = false } }
        monitor.observe([NSWindow.didResignKeyNotification, NSWindow.willBeginSheetNotification, NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification],
                        of: window, on: .main) { notification in
            if LoomInputEventsPolicy.losesCapture(windowResignedKey: notification.name == NSWindow.didResignKeyNotification,
                                                  sheetWillBegin: notification.name == NSWindow.willBeginSheetNotification,
                                                  windowWillClose: notification.name == NSWindow.willCloseNotification,
                                                  windowMiniaturized: notification.name == NSWindow.didMiniaturizeNotification,
                                                  windowVisible: true, applicationResigned: false, applicationWillTerminate: false) { lost() }
        }
        monitor.observe([NSWindow.didChangeOcclusionStateNotification], of: window, on: .main) { [weak window] _ in
            if LoomInputEventsPolicy.losesCapture(windowResignedKey: false, sheetWillBegin: false, windowWillClose: false,
                                                  windowMiniaturized: false, windowVisible: window?.occlusionState.contains(.visible) == true,
                                                  applicationResigned: false, applicationWillTerminate: false) { lost() }
        }
        monitor.observe([NSApplication.willResignActiveNotification, NSApplication.didResignActiveNotification, NSApplication.willTerminateNotification], on: .main) { notification in
            if LoomInputEventsPolicy.losesCapture(windowResignedKey: false, sheetWillBegin: false, windowWillClose: false, windowMiniaturized: false,
                                                  windowVisible: true, applicationResigned: notification.name == NSApplication.willResignActiveNotification || notification.name == NSApplication.didResignActiveNotification,
                                                  applicationWillTerminate: notification.name == NSApplication.willTerminateNotification) { lost() }
        }
        return monitor
    }

    public func onDeactivation(_ action: @escaping () -> Void) -> LoomEventMonitor {
        let monitor = NotificationMonitor()
        monitor.observe([NSApplication.didResignActiveNotification]) { _ in action() }
        return monitor
    }

    public func onKeyLoss(of window: LoomHostWindow, _ action: @escaping () -> Void) -> LoomEventMonitor {
        let monitor = NotificationMonitor()
        monitor.observe([NSWindow.didResignKeyNotification], of: window, on: .main) { _ in action() }
        return monitor
    }

    public func monitor(_ kinds: Set<LoomEventKind>, _ consumes: @escaping (LoomInputEvent) -> Bool) -> LoomEventMonitor {
        EventMonitor(NSEvent.addLocalMonitorForEvents(matching: LoomEventKind.mask(kinds)) { consumes($0) ? nil : $0 })
    }
}

extension LoomSlide {
    package static func fadeTiming(spring: Bool, timing: CAMediaTimingFunction) -> CAMediaTimingFunction {
        spring ? CAMediaTimingFunction(name: .easeOut) : timing
    }

    package static func position(from: CGPoint, to: CGPoint, spring: Bool, duration: Double, timing: CAMediaTimingFunction) -> CABasicAnimation {
        let a = spring ? LoomNativeMotion.gentleSpring("position", duration: duration) : LoomNativeMotion.basic("position", duration: duration, timing: timing)
        a.isAdditive = true
        a.fromValue = NSValue(point: from)
        a.toValue = NSValue(point: to)
        return a
    }
}

package struct LoomNativeMotion {
    private let enter: LoomTransition.Side
    package let exit: LoomTransition.Side?
    private let owner: Element

    private init(_ owner: Element) {
        self.owner = owner
        let transition = LoomTransition(owner.style.transition)
        enter = transition.enter
        exit = transition.exit
    }

    package static func owner(_ e: Element) -> LoomNativeMotion? { LoomHostedMotion.owner(of: e).map(LoomNativeMotion.init) }

    package var duration: Double { LoomSideMotion.duration(owner.style.animation) }

    package var curve: LoomCurve? { LoomHostedMotion.moveCurve(of: owner) }

    package func move(_ view: NSView, to frame: CGRect) {
        Self.animate(view, to: frame, duration: duration, timing: LoomCurve.timingFunction(LoomSideMotion.timing(ofView: owner.style.animationCurve)))
    }

    fileprivate static func basic(_ keyPath: String, duration: Double, timing: CAMediaTimingFunction) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: keyPath)
        a.duration = duration
        a.timingFunction = timing
        return a
    }

    fileprivate static func gentleSpring(_ keyPath: String, duration: Double) -> CABasicAnimation {
        let s = CASpringAnimation(keyPath: keyPath)
        s.mass = 3
        s.stiffness = 1000
        s.damping = 500
        s.duration = 0.5
        s.timingFunction = CAMediaTimingFunction(name: .linear)
        s.speed = Float(0.5 / max(0.001, duration))
        return s
    }

    private static func bouncySpring(_ keyPath: String, duration: Double) -> CABasicAnimation {
        let s = CASpringAnimation(keyPath: keyPath)
        s.mass = 5
        s.stiffness = 900
        s.damping = 88
        s.duration = s.settlingDuration
        s.speed = Float(s.settlingDuration / duration)
        return s
    }

    private static func animation(_ keyPath: String, _ pace: LoomHostedMotion.Pace, duration: Double, from: NSValue, to: NSValue) -> CABasicAnimation {
        let a: CABasicAnimation
        switch pace {
        case let .timing(timing): a = basic(keyPath, duration: duration, timing: timing.function)
        case .gentleSpring: a = gentleSpring(keyPath, duration: duration)
        case .bouncySpring: a = bouncySpring(keyPath, duration: duration)
        }
        a.fromValue = from
        a.toValue = to
        return a
    }

    private static func scaled(_ scale: CGFloat, in layer: CALayer, pivot: CGPoint? = nil) -> CATransform3D {
        let c = LoomHostedMotion.center(of: layer.bounds.size, anchor: layer.anchorPoint, pivot: pivot)
        return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(c.x, c.y, 0), scale, scale, 1), -c.x, -c.y, 0)
    }

    private static func opacity(from: Float, to: Float, _ fade: LoomHostedMotion.Fade) -> CABasicAnimation {
        let o = basic("opacity", duration: fade.duration, timing: fade.timing.function)
        o.fromValue = from
        o.toValue = to
        return o
    }

    package static func softFade(from: Float, to: Float) -> CABasicAnimation { opacity(from: from, to: to, LoomHostedMotion.softFade) }

    private static func isFlipped(_ view: NSView) -> Bool { view.superview?.isFlipped ?? true }

    package func appear(_ view: NSView, springPivot: () -> CGPoint?) {
        guard let motion = LoomHostedMotion(entering: enter, of: owner, size: view.bounds.size, flipped: Self.isFlipped(view)) else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        if let slide = motion.slide {
            let move = Self.animation("position", slide.pace, duration: motion.duration, from: NSValue(point: slide.offset), to: NSValue(point: .zero))
            move.isAdditive = true
            layer.add(move, forKey: "loom.appear")
        }
        if let scale = motion.scale {
            let from = Self.scaled(scale.factor, in: layer, pivot: scale.aroundPivot ? springPivot() : nil)
            layer.add(Self.animation("transform", scale.pace, duration: motion.duration, from: NSValue(caTransform3D: from), to: NSValue(caTransform3D: layer.transform)), forKey: "loom.appear")
        }
        if let fade = motion.fade { layer.add(Self.opacity(from: 0, to: layer.opacity, fade), forKey: "loom.appearOpacity") }
    }

    package static func move(_ view: NSView, to frame: CGRect, curve: LoomCurve?) {
        guard let curve, curve.duration > 0 else {
            view.frame = frame
            return
        }
        switch curve.kind {
        case .spring:
            view.wantsLayer = true
            guard let layer = view.layer else {
                view.frame = frame
                return
            }
            let from = layer.presentation() ?? layer
            let position = from.position
            let bounds = from.bounds
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            view.frame = frame
            CATransaction.commit()
            layer.add(curve.animation(keyPath: "position", from: NSValue(point: position), to: NSValue(point: layer.position)), forKey: "position")
            layer.add(curve.animation(keyPath: "bounds", from: NSValue(rect: bounds), to: NSValue(rect: layer.bounds)), forKey: "bounds")
        case let .timing(name):
            animate(view, to: frame, duration: curve.duration, timing: curve.timingFunction(name))
        case let .bezier(a, b, c, d):
            animate(view, to: frame, duration: curve.duration, timing: CAMediaTimingFunction(controlPoints: Float(a), Float(b), Float(c), Float(d)))
        }
    }

    private static func animate(_ view: NSView, to frame: CGRect, duration: Double, timing: CAMediaTimingFunction) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = timing
            ctx.allowsImplicitAnimation = true
            view.animator().frame = frame
        }
    }

    package func leave(_ view: NSView, live: @escaping (NSView) -> Bool) {
        guard let exit, let layer = view.layer else {
            view.removeFromSuperview()
            return
        }
        let motion = LoomHostedMotion(leaving: exit, of: owner, size: view.bounds.size, flipped: Self.isFlipped(view))
        func retire(_ animation: CABasicAnimation, _ key: String) {
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: key)
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak view] in
            guard let view else { return }
            if !live(view) { view.removeFromSuperview() }
            view.layer?.removeAnimation(forKey: "loom.retire")
            view.layer?.removeAnimation(forKey: "loom.retireScale")
            view.layer?.removeAnimation(forKey: "loom.retireSlide")
        }
        if let slide = motion.slide {
            let move = Self.animation("position", slide.pace, duration: motion.duration, from: NSValue(point: .zero), to: NSValue(point: slide.offset))
            move.isAdditive = true
            retire(move, "loom.retireSlide")
        }
        if let fade = motion.fade { retire(Self.opacity(from: layer.presentation()?.opacity ?? layer.opacity, to: 0, fade), "loom.retire") }
        if let scale = motion.scale {
            retire(Self.animation("transform", scale.pace, duration: motion.duration, from: NSValue(caTransform3D: layer.transform), to: NSValue(caTransform3D: Self.scaled(scale.factor, in: layer))), "loom.retireScale")
        }
        CATransaction.commit()
    }
}

public protocol LoomRowMotionHost: NSView {
    var renderMargins: (create: CGFloat, keep: CGFloat) { get set }
    var isRescaling: Bool { get }

    func rect(of element: Element) -> CGRect
    func nativeView(for element: Element) -> NSView?
    func rowImage(of layers: [CALayer], in frame: CGRect, relativeTo root: CALayer) -> CGImage?
}

public extension LoomRowMotionPolicy {
    var curve: CAMediaTimingFunctionName { CAMediaTimingFunctionName(rawValue: curveName) }
    var timing: CAMediaTimingFunction { CAMediaTimingFunction(name: curve) }
}

public final class LoomRowMotion {
    public typealias Policy = LoomRowMotionPolicy

    public static let positionKey = LoomRowMotionRuntimePlan.positionKey
    public static let boundsKey = LoomRowMotionRuntimePlan.boundsKey
    public static let enterKey = LoomRowMotionRuntimePlan.enterKey
    public static let clipKey = LoomRowMotionRuntimePlan.clipKey
    public static let innerKey = LoomRowMotionRuntimePlan.innerKey
    package static let fadeKey = LoomRowMotionRuntimePlan.fadeKey

    public let policy: Policy
    public var isActive: Bool { depth > 0 }

    public struct Target {
        public let layers: [CALayer]
        public var frame: CGRect
        public let isLayerless: Bool
        public let natives: [CALayer]
        public var hostedView: NSView?
        public var isClipping: Bool

        public init(layers: [CALayer], frame: CGRect, isLayerless: Bool, natives: [CALayer], hostedView: NSView? = nil, isClipping: Bool = false) {
            self.layers = layers
            self.frame = frame
            self.isLayerless = isLayerless
            self.natives = natives
            self.hostedView = hostedView
            self.isClipping = isClipping
        }
    }

    private var depth = 0
    private var captured: [AnyHashable: LoomRowCapture] = [:]
    private var ghosts: [AnyHashable: (image: CGImage, frame: CGRect)] = [:]
    private var fading: [AnyHashable: CALayer] = [:]
    private var pending = LoomRowMotionPlan()
    private var keepMargin = LoomRowKeepMargin()
    public var scheduleRestore: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    public init(policy: Policy) {
        self.policy = policy
    }

    public func begin<Host: LoomRowMotionHost>(view: Host?, removing: Set<AnyHashable> = [], reshaping: Set<AnyHashable> = [], targets: (Host, CALayer) -> [AnyHashable: Target]) {
        depth += 1
        guard depth == 1 else { return }
        captured.removeAll(keepingCapacity: true)
        ghosts.removeAll(keepingCapacity: true)
        pending = LoomRowMotionPlan()
        guard let view, !view.isRescaling, let root = view.layer else { return }
        let targets = targets(view, root)
        if !targets.isEmpty {
            let margins = view.renderMargins
            if let raised = keepMargin.raise(margins.keep, to: view.bounds.height) {
                view.renderMargins = (margins.create, raised)
            }
        }
        for (id, target) in targets {
            var drawnFrames: [ObjectIdentifier: CGRect] = [:]
            if target.hostedView == nil {
                for layer in target.layers where LoomRowMotionRuntimePlan.shouldCaptureDrawnLayer(isLayerless: target.isLayerless, isFirst: layer === target.layers.first) {
                    if let frame = Self.frame(of: layer, presented: true, in: root) {
                        drawnFrames[ObjectIdentifier(layer)] = frame
                    }
                }
            }
            var nativeFrames: [ObjectIdentifier: CGRect] = [:]
            for layer in target.natives {
                if let frame = Self.frame(of: layer, presented: true, in: root) {
                    nativeFrames[ObjectIdentifier(layer)] = frame
                }
            }
            var inner: [ObjectIdentifier: CGFloat] = [:]
            if target.hostedView == nil, reshaping.contains(id) {
                let motion = Self.innerMotion(presented: true, root: root)
                for layer in target.layers { motion.capture(layer, into: &inner) }
            }
            captured[id] = LoomRowCapture(frame: target.frame, wasClipping: target.isClipping, drawnFrames: drawnFrames, nativeFrames: nativeFrames, inner: inner)
            if removing.contains(id), let image = Self.snapshot(target, root: root, in: view) {
                ghosts[id] = (image, target.frame)
            }
        }
    }

    public func end<Host: LoomRowMotionHost>(_ motion: LoomRowMotionPlan, view: Host?, targets: (Host, CALayer) -> [AnyHashable: Target]) {
        pending.merge(motion)
        depth -= 1
        guard depth == 0 else { return }
        defer {
            if let view { restoreKeepMargin(in: view) }
            captured.removeAll(keepingCapacity: true)
            ghosts.removeAll(keepingCapacity: true)
            pending = LoomRowMotionPlan()
        }
        let motion = pending
        guard LoomRowMotionRuntimePlan.shouldRunEnd(hasMotion: !motion.isEmpty, hasFading: !fading.isEmpty, rescaling: view?.isRescaling == true), let view, let root = view.layer else { return }
        var targets = targets(view, root)
        if !fading.isEmpty {
            for id in targets.keys {
                fading.removeValue(forKey: id)?.removeFromSuperlayer()
            }
            guard !motion.isEmpty else { return }
        }
        let down = LoomRowMotionRuntimePlan.verticalDirection(isFlipped: view.isFlipped)
        let held = motion.anchor.flatMap { anchor in
            targets[anchor].flatMap { target in
                captured[anchor]?.heldShift(to: target.frame, drawnBy: target.isLayerless && target.hostedView == nil ? target.layers : nil) {
                    Self.frame(of: $0, presented: false, in: root)
                }
            }
        } ?? 0
        if held != 0 {
            targets = targets.mapValues { target in
                var shown = target
                shown.frame = LoomRowMotionRuntimePlan.shiftedFrame(target.frame, held: held)
                return shown
            }
        }
        func settled(_ layer: CALayer) -> CGRect? {
            Self.frame(of: layer, presented: false, in: root)?.offsetBy(dx: 0, dy: held)
        }
        CATransaction.begin()
        for (id, target) in targets {
            let previous = captured[id]
            let isHosted = target.hostedView != nil
            let entry = policy.entry(of: id, in: motion, captured: previous != nil, hosted: isHosted)
            let entering = entry.contains(.enters)
            let old = entry.start(captured: previous?.frame, target: target.frame, offset: motion.enterOffset[id], down: down)
            let fades = entry.contains(.fades)
            let reshaped = previous.map { policy.reshapes($0.frame, to: target.frame) } ?? false
            for layer in target.layers {
                if let old {
                    if let from = previous?.drawnFrames[ObjectIdentifier(layer)],
                       let to = settled(layer) {
                        moveDrawnLayer(layer, from: from, to: to, in: root, resizes: motion.resizes)
                    } else {
                        animate(layer, from: old, to: target.frame, root: root, entering: entering, resizes: motion.resizes)
                    }
                    if let previous, LoomRowMotionRuntimePlan.shouldHoldInner(reshaped: reshaped, entering: entering, hasInner: !previous.inner.isEmpty), let to = settled(layer) {
                        let start = previous.innerStart(of: layer, from: old, to: target.frame, settled: to)
                        holdInner(layer, start: start, end: to.minY, captured: previous.inner, root: root, shift: held)
                    }
                }
                if fades {
                    fadeIn(layer)
                }
            }
            if motion.resizes, reshaped, let previous {
                if policy.clips(id, in: motion, wasClipping: previous.wasClipping, hosted: isHosted) {
                    let row = LoomRowMotionRuntimePlan.shiftedFrame(target.frame, held: -held)
                    for layer in target.layers {
                        clip(layer, row: row, from: previous.frame.height, down: down, root: root)
                    }
                }
            }
            for layer in target.natives {
                if let old {
                    if !entering, let from = previous?.nativeFrames[ObjectIdentifier(layer)], let to = settled(layer) {
                        move(layer, from: from, to: to, root: root)
                    } else {
                        animate(layer, from: old, to: target.frame, root: root, entering: entering, resizes: false)
                    }
                }
                if fades {
                    fadeIn(layer)
                }
            }
        }
        for id in motion.fadeOut where targets[id] == nil {
            guard let ghost = ghosts[id] else { continue }
            let layer = CALayer()
            layer.contents = ghost.image
            layer.contentsGravity = .resize
            layer.frame = ghost.frame
            layer.zPosition = 1
            fading.updateValue(layer, forKey: id)?.removeFromSuperlayer()
            root.addSublayer(layer)
            layer.opacity = 0
            fadeOutGhost(layer, id: id)
        }
        CATransaction.commit()
    }

    private func fadeIn(_ layer: CALayer) {
        layer.add(Self.opacity(from: 0, to: layer.opacity, duration: policy.duration), forKey: Self.fadeKey)
    }

    package static func cancelEntrance(of element: Element, in view: some LoomRowMotionHost) {
        let layers = renderLayers(in: element)
        for layer in layers + nativeLayers(in: element, view: view, rowLayers: layers) {
            for key in [fadeKey, positionKey, enterKey, boundsKey] { layer.removeAnimation(forKey: key) }
        }
    }

    private func fadeOutGhost(_ layer: CALayer, id: AnyHashable) {
        let animation = Self.opacity(from: 1, to: 0, duration: policy.duration)
        animation.delegate = LoomAnimationCompletion { [weak self, weak layer] _ in
            layer?.removeFromSuperlayer()
            if let self, self.fading[id] === layer { self.fading.removeValue(forKey: id) }
        }
        layer.add(animation, forKey: Self.fadeKey)
    }

    private static func opacity(from: Float, to: Float, duration: Double) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = NSNumber(value: from)
        animation.toValue = NSNumber(value: to)
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        animation.isRemovedOnCompletion = true
        animation.fillMode = .forwards
        return animation
    }

    private func clip(_ layer: CALayer, row: CGRect, from old: CGFloat, down: CGFloat, root: CALayer) {
        let reused = layer.mask?.name == Self.clipKey ? layer.mask : nil
        guard layer.mask == nil || reused != nil, abs(old - row.height) > policy.resizeTolerance else { return }
        func region(_ height: CGFloat) -> CGRect {
            layer.convert(LoomRowCapture.clipRegion(of: row, height: height, down: down), from: root)
        }
        let start = region(old)
        let end = region(row.height)
        let mask = reused ?? CALayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.name = Self.clipKey
        mask.backgroundColor = NSColor.black.cgColor
        mask.frame = end
        layer.mask = mask
        CATransaction.commit()
        let bounds = Self.boundsAnimation(from: CGRect(origin: .zero, size: start.size), to: CGRect(origin: .zero, size: end.size))
        let position = Self.positionAnimation(from: CGPoint(x: start.midX, y: start.midY), to: CGPoint(x: end.midX, y: end.midY))
        let group = CAAnimationGroup()
        group.animations = [bounds, position]
        group.duration = policy.duration
        group.timingFunction = policy.timing
        group.isRemovedOnCompletion = true
        group.delegate = LoomAnimationCompletion { [weak layer, weak mask] finished in
            guard let layer, let mask, layer.mask === mask else { return }
            if finished || mask.animation(forKey: LoomRowMotion.clipKey) == nil { layer.mask = nil }
        }
        mask.removeAnimation(forKey: Self.clipKey)
        mask.add(group, forKey: Self.clipKey)
    }

    private func restoreKeepMargin(in view: some LoomRowMotionHost) {
        guard let restore = keepMargin.scheduleRestore() else { return }
        scheduleRestore(policy.duration) { [weak self, weak view] in
            guard let self, let keep = self.keepMargin.finish(restore, keep: view?.renderMargins.keep), let view else { return }
            view.renderMargins = (view.renderMargins.create, keep)
        }
    }

    private func animate(_ layer: CALayer, from old: CGRect, to new: CGRect, root: CALayer, entering: Bool, resizes: Bool) {
        guard let superlayer = layer.superlayer else { return }
        let sign = Self.axisSign(from: root, to: superlayer)
        let delta = (old.minY - new.minY) * sign
        move(layer, delta: NSMakePoint(0, delta), entering: entering)
        if resizes, !entering, layer.delegate is NSView, abs(old.height - new.height) > 0.25 {
            layer.removeAnimation(forKey: Self.boundsKey)
            let bounds = Self.boundsAnimation(from: NSMakeRect(layer.bounds.minX, layer.bounds.minY, layer.bounds.width, old.height), to: layer.bounds)
            bounds.duration = policy.duration
            bounds.timingFunction = policy.timing
            bounds.isRemovedOnCompletion = true
            layer.add(bounds, forKey: Self.boundsKey)
        }
    }

    public func move(_ layer: CALayer, from old: CGRect, to new: CGRect, root: CALayer) {
        guard let superlayer = layer.superlayer else { return }
        let a = superlayer.convert(old, from: root).origin
        let b = superlayer.convert(new, from: root).origin
        move(layer, delta: CGPoint(x: a.x - b.x, y: a.y - b.y))
    }

    private func moveDrawnLayer(_ layer: CALayer, from old: CGRect, to new: CGRect, in root: CALayer, resizes: Bool) {
        guard let superlayer = layer.superlayer else { return }
        let animatesBounds = resizes && layer.animation(forKey: "bounds") != nil
        let from = superlayer.convert(CGPoint(x: old.midX, y: animatesBounds ? old.midY : old.minY), from: root)
        let to = superlayer.convert(CGPoint(x: new.midX, y: animatesBounds ? new.midY : new.minY), from: root)
        if resizes {
            layer.removeAnimation(forKey: "position")
        }
        move(layer, delta: CGPoint(x: resizes ? from.x - to.x : 0, y: from.y - to.y))
    }

    private func move(_ layer: CALayer, delta: CGPoint, entering: Bool = false) {
        layer.removeAnimation(forKey: Self.positionKey)
        layer.removeAnimation(forKey: Self.enterKey)
        guard abs(delta.x) > 0.25 || abs(delta.y) > 0.25 else { return }
        layer.add(Self.slide(from: delta, duration: policy.duration, timing: policy.timing), forKey: entering ? Self.enterKey : Self.positionKey)
    }

    private static func boundsAnimation(from start: CGRect, to end: CGRect) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "bounds")
        animation.fromValue = NSValue(rect: start)
        animation.toValue = NSValue(rect: end)
        return animation
    }

    public static func positionAnimation(from start: CGPoint, to end: CGPoint) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = NSValue(point: start)
        animation.toValue = NSValue(point: end)
        return animation
    }

    public static func slide(from offset: CGPoint, duration: Double, timing: CAMediaTimingFunction) -> CABasicAnimation {
        let animation = positionAnimation(from: offset, to: .zero)
        animation.isAdditive = true
        animation.duration = duration
        animation.timingFunction = timing
        return animation
    }

    public static func verticalKeyframes(values: [NSValue], keyTimes: [NSNumber], duration: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "position")
        animation.values = values
        animation.keyTimes = keyTimes
        animation.calculationMode = .linear
        animation.isAdditive = true
        animation.duration = duration
        return animation
    }

    public static func glide(values: [CGFloat], keyTimes: [NSNumber], beginTime: Double, duration: Double) -> CAKeyframeAnimation {
        let animation = verticalKeyframes(values: values.map { NSValue(point: NSMakePoint(0, $0)) }, keyTimes: keyTimes, duration: duration)
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        animation.beginTime = beginTime
        return animation
    }

    private static func innerMotion(presented: Bool, root: CALayer, shift: CGFloat = 0) -> LoomRowInnerMotion<CALayer> {
        LoomRowInnerMotion(children: { $0.sublayers ?? [] }, top: { (frame(of: $0, presented: presented, in: root)?.minY).map { $0 + shift } })
    }

    private static func movesItself(_ layer: CALayer) -> Bool {
        for key in layer.animationKeys() ?? [] where key != innerKey && key != positionKey && key != enterKey {
            guard let animation = layer.animation(forKey: key) as? CAPropertyAnimation, let path = animation.keyPath else { continue }
            if LoomRowLayers.movesLayer(path) { return true }
        }
        return false
    }

    private func holdInner(_ layer: CALayer, start: CGFloat, end: CGFloat, captured: [ObjectIdentifier: CGFloat], root: CALayer, shift: CGFloat) {
        Self.innerMotion(presented: false, root: root, shift: shift).hold(layer, start: start, end: end, captured: captured) { child, parent, distance in
            guard !Self.movesItself(child) else { return }
            child.removeAnimation(forKey: Self.innerKey)
            guard distance != 0 else { return }
            child.add(Self.slide(from: NSMakePoint(0, distance * Self.axisSign(from: root, to: parent)), duration: policy.duration, timing: policy.timing), forKey: Self.innerKey)
        }
    }

    private static func axisSign(from root: CALayer, to target: CALayer) -> CGFloat {
        let a = target.convert(CGPoint(x: 0, y: 0), from: root)
        let b = target.convert(CGPoint(x: 0, y: 1), from: root)
        return b.y - a.y >= 0 ? 1 : -1
    }

    public static func frame(of layer: CALayer, presented: Bool, in root: CALayer) -> CGRect? {
        guard let superlayer = layer.superlayer else { return nil }
        if presented, LoomLayerPresentation.evaluatesAnimations {
            return LoomLayerPresentation.frame(of: layer, in: root, through: gliding(above: layer, below: root))
        }
        if presented, let presentation = layer.presentation(), let ancestor = root.presentation() {
            if let content = gliding(above: layer, below: root), let moving = content.presentation() {
                return root.convert(presentation.convert(presentation.bounds, to: moving), from: content)
            }
            return presentation.convert(presentation.bounds, to: ancestor)
        }
        return root.convert(layer.frame, from: superlayer)
    }

    private static func gliding(above layer: CALayer, below root: CALayer) -> CALayer? {
        let key = LoomRowMotionRuntimePlan.glideKey
        var node = layer.superlayer
        while let current = node, current !== root {
            if current.animation(forKey: key) != nil { return current }
            node = current.superlayer
        }
        return nil
    }

    public static func hostedTarget(_ view: NSView, root: CALayer, presented: Bool) -> Target? {
        guard view.superview != nil, let layer = view.layer, let frame = frame(of: layer, presented: presented, in: root) else { return nil }
        return Target(layers: [layer], frame: frame, isLayerless: false, natives: [], hostedView: view)
    }

    public static func drawnTarget(of element: Element, view: some LoomRowMotionHost, root: CALayer, presented: Bool) -> Target? {
        let layers = renderLayers(in: element)
        let natives = nativeLayers(in: element, view: view, rowLayers: layers)
        let rowLayer = element.renderObject as? CALayer
        var frame = rowLayer.flatMap { Self.frame(of: $0, presented: presented, in: root) } ?? view.rect(of: element)
        var isClipping = false
        if presented {
            if rowLayer == nil,
               let moving = (layers + natives).first(where: { $0.animation(forKey: positionKey) != nil || $0.animation(forKey: enterKey) != nil }),
               let from = Self.frame(of: moving, presented: true, in: root), let to = Self.frame(of: moving, presented: false, in: root) {
                frame.origin.y += from.minY - to.minY
            }
            if let layer = layers.first(where: { $0.mask?.name == clipKey }), let mask = layer.mask, let shown = LoomLayerPresentation.shownBounds(of: mask) {
                frame.size.height = layer.convert(CGRect(origin: .zero, size: shown.size), to: root).height
                isClipping = true
            }
        }
        guard !layers.isEmpty || !natives.isEmpty else { return nil }
        return Target(layers: layers, frame: frame, isLayerless: rowLayer == nil, natives: natives, isClipping: isClipping)
    }

    public static func renderLayers(in element: Element) -> [CALayer] {
        LoomRowLayers.drawn(in: element, parent: \.superlayer)
    }

    public static func nativeLayers(in element: Element, view: some LoomRowMotionHost, rowLayers: [CALayer]) -> [CALayer] {
        LoomRowLayers.hosted(in: element, outside: rowLayers, parent: \.superlayer) { view.nativeView(for: $0)?.layer }
    }

    private static func snapshot(_ target: Target, root: CALayer, in host: some LoomRowMotionHost) -> CGImage? {
        let layers = target.layers + target.natives
        guard layers.contains(where: { !$0.isHidden }) else { return nil }
        if let view = target.hostedView, !view.isHidden, view.bounds.width >= 1, view.bounds.height >= 1,
           let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            return rep.cgImage
        }
        return host.rowImage(of: layers, in: target.frame, relativeTo: root)
    }
}

public final class LoomGlideFollower {
    public enum Outcome {
        case installed
        case shifted
        case kept
        case stopped
    }

    private struct Installed {
        weak var layer: CALayer?
        let trail: LoomGlideTrail
    }

    public let key: String
    private let shiftKey: String
    private var installed: [ObjectIdentifier: Installed] = [:]

    public init(key: String) {
        self.key = key
        shiftKey = key + ".shift"
    }

    public var isEmpty: Bool { installed.isEmpty }

    @discardableResult
    public func follow(_ layer: CALayer, times: [CFTimeInterval], values: [CGFloat], base: CGFloat, content: CALayer) -> Outcome {
        let id = ObjectIdentifier(layer)
        let current = installed[id].flatMap { $0.layer === layer && layer.animation(forKey: key) != nil ? $0.trail : nil }
        switch LoomGlideTrail.step(from: current, times: times, values: values, base: base, begin: { layer.convertTime($0, from: content) }) {
        case .stop:
            stop(layer)
            return .stopped
        case .keep:
            if layer.animation(forKey: shiftKey) != nil { layer.removeAnimation(forKey: shiftKey) }
            return .kept
        case let .shift(shift, trail):
            let offset = CGPoint(x: 0, y: shift)
            let animation = LoomRowMotion.positionAnimation(from: offset, to: offset)
            animation.isAdditive = true
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            animation.beginTime = trail.begin
            animation.duration = trail.span
            layer.add(animation, forKey: shiftKey)
            return .shifted
        case let .install(trail):
            layer.removeAnimation(forKey: shiftKey)
            if installed.count > 64 { installed = installed.filter { $0.value.layer != nil } }
            installed[id] = Installed(layer: layer, trail: trail)
            layer.add(LoomRowMotion.glide(values: values, keyTimes: trail.keyTimes.map { NSNumber(value: $0) }, beginTime: trail.begin, duration: trail.span), forKey: key)
            return .installed
        }
    }

    public func stop(_ layer: CALayer) {
        guard !installed.isEmpty, installed.removeValue(forKey: ObjectIdentifier(layer)) != nil else { return }
        layer.removeAnimation(forKey: key)
        layer.removeAnimation(forKey: shiftKey)
    }

    public func stopAll() {
        guard !installed.isEmpty else { return }
        for entry in installed.values {
            entry.layer?.removeAnimation(forKey: key)
            entry.layer?.removeAnimation(forKey: shiftKey)
        }
        installed.removeAll()
    }

    public func forgetAll() {
        installed.removeAll()
    }
}
