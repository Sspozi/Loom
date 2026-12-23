import LoomCore
import LoomGeometry

open class LoomHostedArtwork: LoomInlineMedia, LoomLayerProvider, LoomAttachedContent {
    public let nativeContent: LoomHostLayer
    public let playsMedia: Bool
    public let playbackVisibleAncestorID: String?
    public private(set) weak var attachedHost: LoomHost?
    public private(set) var isPlayable = false
    public private(set) var colorSpace = CGColorSpaceCreateDeviceRGB()

    public init(_ layer: LoomHostLayer = SimpleLayer(), playsMedia: Bool = true, visibleAncestor: String? = nil) {
        (nativeContent, self.playsMedia, playbackVisibleAncestorID) = (layer, playsMedia, visibleAncestor)
    }

    open func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme: LoomTheme) {}
    open func hostChanged() {}
    open func playbackChanged() {}

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        colorSpace = space
        arrange(element, size: size, scale: scale, theme: theme)
    }

    public func attached(to host: LoomHost?) {
        attachedHost = host
        hostChanged()
    }

    public func setPlayable(_ playable: Bool) {
        isPlayable = playable
        playbackChanged()
    }

    public func containsPointer(exposed: Bool = true) -> Bool {
        guard let host, let window = host.window, let root = host.layer, layer.superlayer != nil else { return false }
        let location = window.mouseLocationOutsideOfEventStream, point = host.convert(location, from: nil)
        guard host.visibleRect.contains(point), layer.convert(layer.bounds, to: root).contains(point) else { return false }
        return !exposed || window.contentView?.hitTest(location)?.isDescendant(of: host) == true
    }
}

public extension Element {
    var isMounted: Bool { (renderObject as? LoomHostLayer)?.appKitLayer?.superlayer != nil }
}

open class LoomHostedControl: LoomHostProvider, LoomNativeHostSlot {
    public var nativeHost: LoomHost
    public let followsAncestorOpacity: Bool, followsAncestorMotion: Bool, followsAncestorTransforms: Bool
    private let keepsSize: Bool
    private let apply: ((Element) -> Void)?

    public init(_ view: LoomHost, opacity: Bool = false, motion: Bool = false, transforms: Bool = false, keepsSize: Bool = false, apply: ((Element) -> Void)? = nil) {
        (nativeHost, followsAncestorOpacity, followsAncestorMotion, followsAncestorTransforms) = (view, opacity, motion, transforms)
        (self.keepsSize, self.apply) = (keepsSize, apply)
    }

    open var hitPolicy: LoomNativeHitPolicy { .view }
    open func frame(for rect: CGRect) -> CGRect { keepsSize ? CGRect(origin: rect.origin, size: nativeHost.frame.size) : rect }
    open func update(_ element: Element, theme: LoomTheme, animated: Bool) { apply?(element) }
}
