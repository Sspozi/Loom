import LoomCore
import LoomGeometry

protocol GlassMountView: LoomHost {
    associatedtype View: AnyObject
    associatedtype Backing: GlassMountLayer
    var superview: View? { get }
    func addSubview(_ view: View)
    func prepareGlassLayer() -> Backing?
}

protocol GlassMountLayer: LoomHostLayer {
    associatedtype Node: AnyObject
    var superlayer: Node? { get }
    var sublayers: [Node]? { get }
    func insertSublayer(_ layer: Node, at index: UInt32)
    func clearGlassClipping()
}

class GlassHostMount<Host: GlassMountView> where Host.View == Host, Host.Backing.Node == Host.Backing {
    private var host: Host?
    private var wrapsSurface = false
    private(set) weak var layer: Host.Backing?

    func mount(surface: Host, providesHost: @autoclosure () -> Bool, wrapper: () -> Host,
               in parent: Host, owner: Host.Backing, pin: (Host.Backing) -> Void) -> Host.Backing? {
        if host == nil {
            wrapsSurface = !providesHost()
            host = wrapsSurface ? wrapper() : surface
        }
        guard let host else { return nil }
        if layer == nil { layer = host.prepareGlassLayer() }
        guard let layer else { return nil }
        if wrapsSurface, surface.superview !== host { host.addSubview(surface) }
        pin(layer)
        if host.superview !== parent { parent.addSubview(host) }
        if layer.superlayer !== owner || owner.sublayers?.first !== layer {
            owner.insertSublayer(layer, at: 0)
        }
        return layer
    }

    func resizeWrapper(_ size: CGSize) {
        if wrapsSurface { host?.frame = CGRect(origin: .zero, size: size) }
    }

    func unmount(unpin: (Host.Backing) -> Void) {
        guard let layer else { return }
        unpin(layer)
        host?.removeFromSuperview()
        layer.removeFromSuperlayer()
        if !wrapsSurface { layer.clearGlassClipping() }
        self.layer = nil
    }
}
