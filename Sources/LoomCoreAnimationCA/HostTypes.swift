import AppKit
import LoomCore
@_exported import QuartzCore

extension NSResponder: LoomFocusTarget {}
extension NSView: LoomHost {
    public var childHosts: [LoomHost] { subviews }
}
extension NSView: LoomKeyframeTarget {
    public func applyKeyframes(_ k: LoomKeyframes, _ options: LoomKeyframeMirrorOptions, completion: (() -> Void)?) {
        if layer == nil { wantsLayer = true }
        guard let layer else { return }
        LoomKeyframeMirroring.apply(k, to: layer, flippedParent: superview?.isFlipped ?? false, flipped: isFlipped, options, completion: completion)
    }

    public func removeKeyframes() {
        if let layer { LoomKeyframeMirroring.remove(from: layer) }
    }
}
extension NSWindow: LoomHostWindow {
    public var focusTarget: LoomFocusTarget? { firstResponder }
}
extension CALayer: LoomHostLayer {}

public enum LoomColorPickerPalette {
    private static func deviceColor(_ value: UInt32, alpha: CGFloat) -> NSColor {
        NSColor(deviceRed: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255, blue: CGFloat(value & 0xff) / 255, alpha: alpha)
    }

    public static func components(_ value: UInt32) -> (hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        let color = deviceColor(value, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &v, alpha: nil)
        return (h, s, v)
    }

    public static func rgb(_ value: UInt32, alpha: CGFloat) -> CGColor {
        deviceColor(value, alpha: alpha).cgColor
    }

    public static func background(_ brightness: CGFloat) -> CGColor {
        NSColor(white: brightness, alpha: 1).cgColor
    }

    public static var white: CGColor { NSColor.white.cgColor }
    public static var black: CGColor { NSColor.black.cgColor }
    public static var clear: CGColor { NSColor.clear.cgColor }
}

public enum LoomMainScreen {
    public static var scale: CGFloat? { NSScreen.main?.backingScaleFactor }
}

public enum LoomMotionPreferences {
    public static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

public extension LoomHost {
    var appKitView: NSView? { self as? NSView }
}

public extension LoomHostLayer {
    var appKitLayer: CALayer? { self as? CALayer }
}

public extension Element {
    var appKitLayer: CALayer? { renderObject as? CALayer }
}

public extension NSWindow {
    @_disfavoredOverload @discardableResult
    func makeFirstResponder(_ target: LoomFocusTarget?) -> Bool { makeFirstResponder(target as? NSResponder) }
}

public final class LoomOffscreenWindow {
    private let window: NSWindow

    public init(size: CGSize) {
        NSApplication.shared.setActivationPolicy(.accessory)
        window = NSWindow(contentRect: CGRect(x: -12000, y: -12000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
    }

    public func show() { window.orderFrontRegardless() }
    public func close() { window.close() }

    public func host(_ view: LoomHost?, size: CGSize? = nil) {
        if let size { window.setContentSize(size) }
        window.contentView = view?.appKitView
    }
}

public enum LoomGrabCursor {
    public static func push() { NSCursor.closedHand.push() }
    public static func pop() { NSCursor.pop() }
}

public enum LoomApplicationFocus {
    public static let gained = [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification]
    public static let lost = [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification]
    public static let activityChanges = [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification]
    public static var isActive: Bool { NSApp?.isActive == true }
}

public enum LoomPhysicsColor {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    public static func components(of color: CGColor) -> [CGFloat]? {
        guard let parts = color.converted(to: space, intent: .defaultIntent, options: nil)?.components, parts.count >= 3 else { return nil }
        return Array(parts.prefix(3))
    }
}

public final class LoomRopeShape {
    public let layer = CAShapeLayer()

    public init(width: CGFloat, color: CGColor?, in host: CALayer) {
        layer.fillColor = nil
        layer.lineWidth = width
        layer.lineCap = .round
        layer.lineJoin = .round
        layer.strokeColor = color ?? CGColor(gray: 0.5, alpha: 1)
        layer.frame = host.bounds
        layer.zPosition = -1
        LoomLayerTransaction.still { host.insertSublayer(layer, at: 0) }
    }

    public var isDrawn: Bool { layer.path != nil }

    public func draw(_ points: [CGPoint]) {
        let path = CGMutablePath()
        path.addLines(between: points)
        if let host = layer.superlayer, layer.frame != host.bounds { layer.frame = host.bounds }
        layer.path = path
    }

    public func remove() { layer.removeFromSuperlayer() }
}

public final class LoomDeformableShape {
    private weak var maskedLayer: CALayer?
    private var priorMask: CALayer?
    private weak var hiddenLayer: CALayer?
    public let clipping = CAShapeLayer()
    public let drawing = CAShapeLayer()

    public init() {}

    public func contains(_ point: CGPoint) -> Bool { drawing.path?.contains(point) == true }

    public func intersects(_ rect: CGRect) -> Bool { drawing.path?.boundingBox.intersects(rect) == true }

    public func remove(opacity: Float?) {
        if let layer = maskedLayer, layer.mask === clipping { layer.mask = priorMask }
        maskedLayer = nil
        priorMask = nil
        if let opacity, let layer = hiddenLayer { layer.opacity = opacity }
        hiddenLayer = nil
        drawing.removeFromSuperlayer()
    }

    public func drawBody(_ outline: [CGPoint], clip: [CGPoint], transform: CATransform3D, of layer: CALayer) {
        if layer.mask !== clipping {
            priorMask = layer.mask
            layer.mask = clipping
            maskedLayer = layer
        }
        clipping.path = Self.closed(clip)
        layer.transform = transform
        drawing.fillColor = layer.backgroundColor
        drawing.path = Self.closed(outline)
    }

    public func drawEdges(_ edges: [(CGPoint, CGPoint)], width: CGFloat, of layer: CALayer) {
        let path = CGMutablePath()
        for (from, to) in edges {
            path.move(to: from)
            path.addLine(to: to)
        }
        drawing.strokeColor = color(of: layer)
        drawing.fillColor = nil
        drawing.lineCap = .round
        drawing.lineWidth = width
        hide(layer)
        drawing.path = path
    }

    public func drawParticles(_ centers: [CGPoint], radius: CGFloat, of layer: CALayer) {
        let path = CGMutablePath()
        for p in centers { path.addEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius)) }
        drawing.fillColor = color(of: layer)
        hide(layer)
        drawing.path = path
    }

    public func show(in host: CALayer, opacity: Float) {
        if drawing.superlayer !== host { host.insertSublayer(drawing, at: 0) }
        drawing.opacity = opacity
    }

    private func color(of layer: CALayer) -> CGColor {
        layer.backgroundColor ?? drawing.fillColor ?? NSColor.systemTeal.cgColor
    }

    private func hide(_ layer: CALayer) {
        layer.opacity = 0
        hiddenLayer = layer
    }

    private static func closed(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points)
        path.closeSubpath()
        return path
    }
}
