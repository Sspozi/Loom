import AppKit
import LoomCore

package protocol LoomRaisedOwner: LoomHost {
    func takesRaisedPress(at point: CGPoint, in content: CALayer) -> Bool
    func takesRaisedPress(at point: CGPoint, over scroll: Element) -> Bool
}

package final class LoomRaisedView: NSView {
    package enum Plane { case below, overMedia, above }
    package static let belowPlaneZ: CGFloat = -1000

    package let plane: Plane
    package weak var owner: LoomRaisedOwner?
    package weak var scroll: Element?
    package weak var space: CALayer?
    package let content = CALayer()

    package init(frame frameRect: NSRect, plane: Plane = .above) {
        self.plane = plane
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        if plane != .overMedia { layer?.masksToBounds = true }
        if plane == .below {
            autoresizingMask = [.width, .height]
            layer?.zPosition = Self.belowPlaneZ
        }
        content.anchorPoint = .zero
        content.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
        layer?.addSublayer(content)
    }

    required init?(coder: NSCoder) { fatalError() }

    package override var isFlipped: Bool { true }
    package override var wantsUpdateLayer: Bool { true }
    package override func updateLayer() {}
    package override func isAccessibilityElement() -> Bool { false }
    package override func accessibilityChildren() -> [Any]? { plane == .below ? nil : super.accessibilityChildren() }
    package override func menu(for event: NSEvent) -> NSMenu? { plane == .below ? nil : super.menu(for: event) }

    package override func hitTest(_ point: NSPoint) -> NSView? {
        guard plane != .below, let owner, !isHidden else { return nil }
        if plane == .overMedia {
            guard let scroll else { return nil }
            return owner.takesRaisedPress(at: convert(point, from: superview), over: scroll) ? owner.appKitView : nil
        }
        if let v = super.hitTest(point), v !== self { return v }
        let p = convert(point, from: superview)
        return owner.takesRaisedPress(at: p, in: content) ? owner.appKitView : nil
    }

    package func fit(_ bounds: CGRect) {
        if frame != bounds { frame = bounds }
        let inner = CGRect(origin: .zero, size: bounds.size)
        if content.frame != inner {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            content.frame = inner
            CATransaction.commit()
        }
    }
}

public final class LoomMediaDocumentView: NSView, LoomMediaStackHost {
    public override var isFlipped: Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self ? nil : view
    }
    public override func isAccessibilityElement() -> Bool { false }

    package weak var overlay: NSView?
    package var raised: LoomRaisedView?
    private let stack = LoomMediaScrollStack()

    package var stackedItems: [NSView] { subviews }
    package var raisedItem: NSView? { raised }
    package var overlayItem: NSView? { overlay }
    package func holds(_ view: NSView) -> Bool { view.superview === self }
    package func isRaised(_ view: NSView) -> Bool { view is LoomRaisedView }
    package func isAbove(_ view: NSView) -> Bool { (view as? LoomRaisedView)?.plane == .above }

    package func place(_ view: NSView, below ceiling: NSView?) {
        addSubview(view, positioned: ceiling == nil ? .above : .below, relativeTo: ceiling)
    }

    package func addMedia(_ view: NSView) {
        autoreleasepool { stack.add(media: view, to: self) }
    }

    package func raisedLayer(owner: LoomRaisedOwner, scroll: Element) -> CALayer {
        if let raised, holds(raised) {
            raised.scroll = scroll
            return raised.content
        }
        let v = raised ?? LoomRaisedView(frame: bounds, plane: .overMedia)
        v.owner = owner
        v.scroll = scroll
        v.fit(bounds)
        raised = v
        stack.raise(v, in: self)
        return v.content
    }

    package func follow(_ content: CALayer) {
        guard let followed = LoomMediaScrollContainerPolicy.follow(contentOrigin: content.position, contentSize: content.bounds.size, currentFrame: frame) else { return }
        frame = followed
        raised?.fit(bounds)
    }

    package func pruneRaised(live: Bool) {
        guard let v = raised, LoomMediaScrollPolicy.pruneRaisedDecision(live: live, empty: v.content.sublayers?.isEmpty != false) else { return }
        v.removeFromSuperview()
        raised = nil
    }

    public override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        stack.added(subview, to: self)
    }
}

package final class LoomMediaScrollContainer: NSView {
    package typealias Document = LoomMediaDocumentView

    package let document = Document()
    package var followedOpacity: Float?

    package override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        document.wantsLayer = true
        document.clipsToBounds = false
        document.layer?.masksToBounds = false
        addSubview(document)
    }

    required init?(coder: NSCoder) { fatalError() }

    package override var isFlipped: Bool { true }
    package override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self ? nil : view
    }
    package override func isAccessibilityElement() -> Bool { false }

    package var raisedBounds: CGRect {
        LoomMediaScrollGeometry.raisedBounds(documentBounds: document.bounds, containerBounds: bounds)
    }

    private var visibleMask: CALayer?

    package func place(frame: CGRect, content: CALayer) {
        if LoomMediaScrollMaskPlan.shouldUpdateFrame(current: self.frame, next: frame) { self.frame = frame }
        document.follow(content)
        document.raised?.fit(document.bounds)
    }

    package func clip(to geometry: LoomMediaScrollGeometry) {
        guard let layer else { return }
        let visible = geometry.visibleClipMask(in: layer.bounds)
        guard LoomMediaScrollMaskPlan.shouldKeepMask(visibleRect: visible), let visible else {
            if layer.mask != nil { layer.mask = nil }
            visibleMask = nil
            return
        }
        let mask = visibleMask ?? CALayer()
        visibleMask = mask
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.backgroundColor = CGColor(gray: 0, alpha: 1)
        mask.frame = visible
        if layer.mask !== mask { layer.mask = mask }
        CATransaction.commit()
    }
}

package extension NSView {
    func restack(_ view: NSView, below ceiling: NSView?) {
        let views = subviews
        guard let index = views.firstIndex(of: view) else { return }
        let limit = ceiling.flatMap { views.firstIndex(of: $0) }
        guard ceiling == nil || limit != nil, let move = LoomScrollPlane.move(from: index, below: limit, count: views.count) else { return }
        switch move {
        case let .below(neighbour): addSubview(view, positioned: .below, relativeTo: views[neighbour])
        case .top: addSubview(view, positioned: .above, relativeTo: nil)
        }
    }
}
