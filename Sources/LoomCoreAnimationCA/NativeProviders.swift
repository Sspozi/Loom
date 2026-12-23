import AppKit
import LoomCore

public protocol LoomViewProvider: AnyObject {
    var view: NSView { get }
}

public protocol LoomNativeHostProvider: LoomViewProvider {
    var nativeHost: LoomHost { get }
}

public extension LoomNativeHostProvider {
    var view: NSView { nativeHost as! NSView }
}

public protocol LoomNativeHostSlot: LoomNativeHostProvider {
    var nativeHost: LoomHost { get set }
}

public extension LoomNativeHostSlot {
    var view: NSView {
        get { nativeHost as! NSView }
        set { nativeHost = newValue }
    }
}

public protocol LoomResponderProvider: AnyObject {
    var responder: NSResponder? { get }
}

public protocol LoomFocusTargetProvider: LoomResponderProvider {
    var focusTarget: LoomFocusTarget? { get }
}

public extension LoomFocusTargetProvider {
    var responder: NSResponder? { focusTarget as? NSResponder }
}

public protocol LoomHostedContent: AnyObject {
    var layer: CALayer { get }
    func hosted(in view: NSView?)
}

public extension LoomHostedContent {
    func hosted(in view: NSView?) {}
}

public protocol LoomNativeContentProvider: LoomHostedContent {
    var nativeContent: LoomHostLayer { get }
    func attached(to host: LoomHost?)
}

public extension LoomNativeContentProvider {
    var layer: CALayer { nativeContent as! CALayer }
    func hosted(in view: NSView?) { attached(to: view) }
    func attached(to host: LoomHost?) {}
}

public protocol LoomAttachedContent: AnyObject {
    var attachedHost: LoomHost? { get }
}

public extension LoomAttachedContent {
    var host: NSView? { attachedHost?.appKitView }
}
