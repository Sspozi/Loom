@_exported import LoomGlassHosting
import LoomCore
import LoomCoreAnimationCA

public protocol LoomNativeControl: LoomControlPlacement, LoomViewProvider {
    func update(_ element: Element, theme: LoomTheme, animated: Bool)
}

public protocol LoomMediaPlaybackControl: LoomNativeControl {
    var onPlaybackEvent: ((Value) -> Void)? { get set }
}

public protocol LoomNativePlaybackControl: LoomNativeControl {
    func setPlayable(_ playable: Bool)
    var playsInBackgroundWindow: Bool { get }
}

public extension LoomNativePlaybackControl {
    var playsInBackgroundWindow: Bool { false }
}

public protocol LoomNativeMotionControl: LoomNativeControl {
    var appearanceSpringPivot: CGPoint? { get }
    func move(to frame: CGRect, curve: LoomCurve?)
}

public extension LoomNativeMotionControl {
    var appearanceSpringPivot: CGPoint? { nil }
}

public protocol LoomNativeSlot: LoomNativeMotionControl {}

public extension LoomNativeSlot {
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        applySlot(element)
    }

    func applySlot(_ element: Element) { LoomSlotSurface.apply(element, to: view) }

    func move(to frame: CGRect, curve: LoomCurve?) {
        guard let curve, curve.duration > 0, let layer = view.layer else {
            view.frame = frame
            return
        }
        LoomCurve.update(layer, properties: [.position, .bounds], curve: curve) { view.frame = frame }
    }
}

public final class LoomViewSlot: LoomNativeSlot, LoomNativeHostProvider {
    public var hitPolicy: LoomNativeHitPolicy = .view
    public var onUpdate: ((Element) -> Void)?
    public let nativeHost: LoomHost
    public let owner: AnyObject?

    public init(_ view: LoomHost, owner: AnyObject? = nil) {
        self.owner = owner
        nativeHost = view
    }

    public func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        applySlot(element)
        onUpdate?(element)
    }
}

public protocol LoomHostFramedControl: LoomNativeControl {
    func slotChanged(_ frame: CGRect)
}

public extension LoomHostFramedControl {
    func slotChanged(_ frame: CGRect) {}
}

public protocol LoomNativeTextInput: LoomNativeControl, LoomResponderProvider {
    var onSubmit: ((String) -> Void)? { get set }
    func shake()
    func shake(silent: Bool)
}

public extension LoomNativeTextInput {
    func shake(silent: Bool) { shake() }
}

public typealias LoomNativeControlFactory = (_ element: Element, _ changed: @escaping (Value) -> Void) -> LoomNativeControl?
public typealias LoomNativeControlMeasure = (_ element: Element, _ maxWidth: CGFloat) -> CGSize?

public struct LoomNativePreview {
    public var frame: CGRect
    public var image: CGImage?

    public init(frame: CGRect, image: CGImage?) {
        self.frame = frame
        self.image = image
    }
}

public typealias LoomNativeControlPreview = (_ element: Element, _ size: CGSize, _ scale: CGFloat) -> LoomNativePreview?

extension LoomView {
    var ownHit: AnyObject { self }
    var isHosted: Bool { superview != nil }

    func routedHit(_ point: CGPoint, standard: () -> LoomHost?) -> LoomHost? {
        let hit = routeHit(at: convert(point, from: superview), overflowing: { overflowingChildHit(point) },
                           native: { resolveNativeHit(standard(), point: point, root: self, rootHit: self) })
        return hit as? LoomHost
    }

    private func overflowingChildHit(_ point: CGPoint) -> LoomHost? {
        guard !childDocuments.isEmpty else { return nil }
        for control in natives.values {
            guard let control = control as? LoomChildDocumentControl, control.drawsOutsideFrame, control.hitPolicy != .none else { continue }
            let child = control.child
            guard let host = child.superview, !child.isHiddenOrHasHiddenAncestor else { continue }
            let inHost = host.convert(point, from: superview)
            guard !child.frame.contains(inHost) else { continue }
            let local = child.convert(inHost, from: host)
            for sub in child.subviews.reversed() where !sub.isHidden {
                if let hit = sub.hitTest(local) { return hit }
            }
            if control.hitPolicy == .view, child.interactiveElement(at: local) != nil { return child }
        }
        return nil
    }

    func resolveNativeHit(_ hit: LoomHost?, point: CGPoint, root: LoomHost, rootHit: LoomHost?) -> LoomHost? {
        guard let hit, hit !== root, !natives.isEmpty else { return hit }
        guard let hit = hit.appKitView, let root = root.appKitView else { return nil }
        let outer = root.superview, clippedAt = root === self && !clipOwners.isEmpty ? convert(point, from: superview) : nil
        return LoomNativeHitWalk(
            root: root, rootHit: rootHit?.appKitView, owner: self,
            parent: { $0.superview },
            children: { $0.subviews },
            passes: { view, isHitItself in
                self.natives.first { $0.value.view === view }.map { self.passesHits($0.key, $0.value.hitPolicy, isHitItself: isHitItself, clippedAt: clippedAt) }
            },
            hit: { $0.hitTest($1.convert(point, from: outer)) },
            raisedHit: { view in
                guard let raised = view as? LoomRaisedView, let owner = raised.owner as? LoomView, !raised.isHidden else { return nil }
                return owner.renderer.raisedHit(raised.convert(point, from: outer), in: raised.content) ? owner : nil
            }
        ).resolve(hit)
    }
}
