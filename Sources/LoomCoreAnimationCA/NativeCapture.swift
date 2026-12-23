import AppKit
import LoomCore

package enum LoomNativeCapture {
    package static func render<T>(material: Int, dark: Bool, behindWindow: Bool, inactive: Bool, side: CGFloat, read: (CALayer?) -> T?) -> T? {
        guard let material = NSVisualEffectView.Material(rawValue: material) else { return nil }
        let rect = NSRect(x: 0, y: 0, width: side, height: side)
        let window = offscreenWindow(rect)
        window.appearance = NSAppearance.loom(dark: dark)
        let view = NSVisualEffectView(frame: rect)
        view.wantsLayer = true
        view.material = material
        view.blendingMode = behindWindow ? .behindWindow : .withinWindow
        view.state = inactive ? .inactive : .active
        return shown(view, in: window, display: { view.displayIfNeeded() }, read: read)
    }

    package static func renderGlass<T>(bounds: CGRect, cornerRadius: CGFloat, dark: Bool, adaptiveAppearance: Int, tint: [CGFloat], read: (CALayer?) -> T?) -> T? {
        guard let cls = NSClassFromString("NSGlassEffectView") as? NSView.Type else { return nil }
        let origin = (NSApp?.keyWindow?.screen ?? NSScreen.main)?.frame.origin ?? .zero
        let window = offscreenWindow(bounds.offsetBy(dx: origin.x, dy: origin.y))
        window.colorSpace = .sRGB
        let glass = cls.init(frame: bounds)
        glass.setValue(cornerRadius, forKey: "cornerRadius")
        if #available(macOS 10.14, *) {
            glass.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        }
        let adaptive = Selector(("set_adaptiveAppearance:"))
        if glass.responds(to: adaptive) {
            glass.setValue(adaptiveAppearance, forKey: "_adaptiveAppearance")
        }
        if tint.count == 4 {
            glass.setValue(NSColor(srgbRed: tint[0], green: tint[1], blue: tint[2], alpha: tint[3]), forKey: "tintColor")
        }
        return shown(glass, in: window, display: { window.displayIfNeeded() }, read: read)
    }

    private static func offscreenWindow(_ rect: NSRect) -> NSWindow {
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    private static func shown<T>(_ view: NSView, in window: NSWindow, display: () -> Void, read: (CALayer?) -> T?) -> T? {
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        display()
        defer { window.contentView = nil }
        return read(view.layer)
    }
}

package extension LoomBackdropFilters {
    static func name(_ filter: Any) -> String { (filter as? String) ?? (filter as? CIFilter)?.name ?? "" }
}

package struct LoomNativeSurface {
    private let value: IOSurface

    package init?(_ contents: AnyObject) {
        guard let value = contents as? IOSurface else { return nil }
        self.value = value
    }

    package var generation: UInt64 { UInt64(value.seed) + 1 }
    package var pixels: CGSize { CGSize(width: value.width, height: value.height) }

    package static func imageSize(_ contents: AnyObject) -> CGSize? { (contents as? NSImage)?.size }
}

package extension NSView {
    var loomHostWindow: LoomHostWindow? { window }

    func loomWindowState<T>(_ read: (_ isKey: Bool, _ isMain: Bool, _ appActive: Bool, _ canBecomeKey: Bool) -> T) -> T? {
        window.map { read($0.isKeyWindow, $0.isMainWindow, NSApplication.shared.isActive, $0.canBecomeKey) }
    }
}

package enum LoomNativeWindowChanges {
    package static var occlusion: Notification.Name { NSWindow.didChangeOcclusionStateNotification }

    package static func names<Change>(key: Change, main: Change, application: Change, occlusion: Change) -> [Notification.Name: Change] {
        [
            NSWindow.didBecomeKeyNotification: key,
            NSWindow.didResignKeyNotification: key,
            NSWindow.didBecomeMainNotification: main,
            NSWindow.didResignMainNotification: main,
            NSApplication.didBecomeActiveNotification: application,
            NSApplication.didResignActiveNotification: application,
            Self.occlusion: occlusion
        ]
    }
}

package typealias LoomNativeView = NSView

package final class LoomGlassHostLayer: CALayer {}

package final class LoomGlassHostView: NSView {
    package override var isFlipped: Bool { true }
    package override func makeBackingLayer() -> CALayer { LoomGlassHostLayer() }
    package override var wantsUpdateLayer: Bool { true }
    package override func updateLayer() {}
    package override func hitTest(_ point: NSPoint) -> NSView? { nil }
    package override func menu(for event: NSEvent) -> NSMenu? { nil }
    package override func isAccessibilityElement() -> Bool { false }
    package override func accessibilityChildren() -> [Any]? { nil }
}

package extension NSView {
    func prepareGlassLayer() -> CALayer? {
        if #available(macOS 14.0, *) { clipsToBounds = false }
        wantsLayer = true
        layer?.masksToBounds = false
        layerContentsRedrawPolicy = .never
        autoresizesSubviews = false
        return layer
    }
}

package extension LoomFont {
    var hasItalicDescriptor: Bool { native.fontDescriptor.symbolicTraits.contains(.italic) }
}

package enum LoomNativeColors {
    package static var genericRGB: CGColorSpace? { NSColorSpace.genericRGB.cgColorSpace }
    package static var unsupportedBorder: CGColor { NSColor.magenta.cgColor }

    package static func system(dark: Bool) -> (blue: CGColor, teal: CGColor, orange: CGColor, yellow: CGColor) {
        func resolve() -> (blue: CGColor, teal: CGColor, orange: CGColor, yellow: CGColor) {
            func color(_ color: NSColor) -> CGColor { (color.usingColorSpace(.sRGB) ?? color).cgColor }
            return (color(.systemBlue), color(.systemTeal), color(.systemOrange), color(.systemYellow))
        }
        guard #available(macOS 10.14, *), let appearance = NSAppearance.loom(dark: dark) else { return resolve() }
        var resolved: (blue: CGColor, teal: CGColor, orange: CGColor, yellow: CGColor)?
        if #available(macOS 11.0, *) {
            appearance.performAsCurrentDrawingAppearance { resolved = resolve() }
        } else {
            let saved = NSAppearance.current
            NSAppearance.current = appearance
            resolved = resolve()
            NSAppearance.current = saved
        }
        return resolved ?? resolve()
    }

    package static func deviceRGB(_ c: CGColor) -> CGColor? {
        NSColor(cgColor: c)?.usingColorSpace(.deviceRGB)?.cgColor
    }

    package static func adjustingBrightness(_ c: CGColor, _ adjust: (CGFloat) -> CGFloat) -> CGColor? {
        guard let color = NSColor(cgColor: c)?.usingColorSpace(.deviceRGB) else { return nil }
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return NSColor(hue: hue, saturation: saturation, brightness: adjust(brightness), alpha: alpha).cgColor
    }

    package static func components(_ color: CGColor) -> SIMD4<Double>? {
        guard let n = NSColor(cgColor: color)?.usingType(.componentBased), n.numberOfComponents >= 3 else { return nil }
        return SIMD4(Double(n.redComponent), Double(n.greenComponent), Double(n.blueComponent), Double(n.alphaComponent))
    }
}
