import Foundation

public protocol LoomControlPlacement: AnyObject {
    func frame(for rect: CGRect) -> CGRect
    var followsAncestorOpacity: Bool { get }
    var followsAncestorMotion: Bool { get }
    var followsAncestorTransforms: Bool { get }
    var hitPolicy: LoomNativeHitPolicy { get }
    var drawsOutsideFrame: Bool { get }
    var clipsToScrollViewport: Bool { get }
}

public extension LoomControlPlacement {
    func frame(for rect: CGRect) -> CGRect { rect }
    var followsAncestorOpacity: Bool { false }
    var followsAncestorMotion: Bool { false }
    var followsAncestorTransforms: Bool { false }
    var hitPolicy: LoomNativeHitPolicy { .view }
    var drawsOutsideFrame: Bool { false }
    var clipsToScrollViewport: Bool { false }
}
