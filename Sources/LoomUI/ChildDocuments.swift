import Foundation
import LoomCore

public final class LoomChildDocument {
    public let document: Document
    public var trust: LoomTrust
    public var context: LoomUIContext?
    public var images: LoomImageSource?
    public var media: LoomNativeControlFactory?
    public var layers: LoomHostedLayerFactory?
    public var initialState: [String: Value]
    public var configure: ((LoomView) -> Void)?
    public var followsAncestorOpacity = false
    public var followsAncestorMotion = false
    public var followsAncestorTransforms = false
    public var drawsOutsideFrame = false
    public var hitPolicy: LoomNativeHitPolicy = .view

    public init(document: Document, trust: LoomTrust = .user, context: LoomUIContext? = nil, images: LoomImageSource? = nil,
                media: LoomNativeControlFactory? = nil, layers: LoomHostedLayerFactory? = nil, initialState: [String: Value] = [:],
                configure: ((LoomView) -> Void)? = nil) {
        self.document = document
        self.trust = trust
        self.context = context
        self.images = images
        self.media = media
        self.layers = layers
        self.initialState = initialState
        self.configure = configure
    }

    func makeView(parentTrust: LoomTrust, theme: LoomTheme, state: Value) -> LoomView {
        let trust = LoomChildDocumentPolicy.trust(self.trust, parent: parentTrust)
        let initial = LoomChildDocumentPolicy.initialState(initialState, state: state)
        let view: LoomView
        if var context {
            context.theme = theme
            view = LoomView(document: document, context: context, initialState: initial, images: images, media: media, layers: layers, trust: trust)
        } else {
            view = LoomView(document: document, theme: theme, initialState: initial, images: images, media: media, layers: layers, trust: trust)
        }
        configure?(view)
        return view
    }
}

final class LoomChildDocumentControl: LoomHostProvider {
    let child: LoomView
    let nativeHost: LoomHost
    let followsAncestorOpacity: Bool
    let followsAncestorMotion: Bool
    let followsAncestorTransforms: Bool
    let drawsOutsideFrame: Bool
    let hitPolicy: LoomNativeHitPolicy
    private var state: Value
    private var themeIdentity: Int?

    init(child: LoomView, state: Value, spec: LoomChildDocument) {
        self.child = child
        self.state = state
        followsAncestorOpacity = spec.followsAncestorOpacity
        followsAncestorMotion = spec.followsAncestorMotion
        followsAncestorTransforms = spec.followsAncestorTransforms
        drawsOutsideFrame = spec.drawsOutsideFrame
        hitPolicy = spec.hitPolicy
        nativeHost = child.makeChildDocumentHost(drawsOutsideFrame: spec.drawsOutsideFrame)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if LoomChildDocumentPolicy.shouldApplyTheme(previous: themeIdentity, next: theme.identity) {
            child.theme = theme
        }
        themeIdentity = theme.identity
        write(element.style.embedState)
    }

    func write(_ next: Value) {
        guard next != state else { return }
        let previous = state
        state = next
        let changed = LoomChildDocumentPolicy.writeChanges(from: previous, to: next) { name, value in
            child.runtime.set(name, value)
        }
        if changed { child.updateNow() }
    }
}

extension LoomView {
    public func childView(id: String) -> LoomView? {
        guard let e = element(id: id) else { return nil }
        return (natives[ObjectIdentifier(e)] as? LoomChildDocumentControl)?.child
    }

    func childDocumentsChanged(from old: [String: LoomChildDocument]) {
        if let register = LoomChildDocumentPolicy.mediaRegistration(hasDocuments: !childDocuments.isEmpty, hasFactory: media != nil) {
            if register { renderer.nativeKinds.insert(.media) } else { renderer.nativeKinds.remove(.media) }
        }
        textSystem.measureChildDocument = childDocuments.isEmpty ? nil : { [weak self] element, maxWidth in self?.measureChildDocument(element, maxWidth: maxWidth) }
        let changes = LoomChildDocumentChanges.compare(old, childDocuments)
        guard !changes.isEmpty else { return }
        var affected = false
        runtime.root.forEachDescendant { e in
            guard e.kind == .media, let change = changes[e.style.image] else { return }
            pendingChildViews.take(for: e)
            if change == .replaced, let control = releaseNativeControl(for: e) {
                control.removeHostedView()
                releasedNatives.remove(e)
            }
            e.invalidateLayout()
            affected = true
        }
        guard affected, committed else { return }
        renderer.detach(runtime.root)
        update(force: true)
    }

    func makeChildDocumentControl(_ e: Element) -> LoomNativeControl? {
        guard let spec = childDocuments[e.style.image] else { return nil }
        if let pending = pendingChildViews.take(for: e) { return pending }
        return LoomChildDocumentControl(child: spec.makeView(parentTrust: trust, theme: theme, state: e.style.embedState), state: e.style.embedState, spec: spec)
    }

    func measureChildDocument(_ e: Element, maxWidth: CGFloat) -> CGSize? {
        guard let spec = childDocuments[e.style.image] else { return nil }
        let control: LoomChildDocumentControl
        if let made = natives[ObjectIdentifier(e)] as? LoomChildDocumentControl ?? pendingChildViews.control(for: e) {
            control = made
        } else {
            control = LoomChildDocumentControl(child: spec.makeView(parentTrust: trust, theme: theme, state: e.style.embedState), state: e.style.embedState, spec: spec)
            pendingChildViews.hold(control, for: e)
        }
        control.write(e.style.embedState)
        let child = control.child
        let width = LoomChildDocumentPolicy.measurementWidth(maxWidth)
        return child.layoutEngine.size(child.runtime.root, CGSize(width: width, height: .infinity))
    }
}
