import Foundation
@_exported import struct LoomGlassHosting.System
import LoomCore
@_exported import LoomCoreAnimationCA
@_exported import LoomGeometry
@_exported import protocol LoomCore.LoomFocusTarget
@_exported import protocol LoomCore.LoomHost
@_exported import protocol LoomCore.LoomHostLayer
@_exported import protocol LoomCore.LoomHostWindow
@_exported import enum LoomCore.LoomEventKind
@_exported import struct LoomCore.LoomEventPhase
@_exported import protocol LoomCore.LoomInputEvent
@_exported import struct LoomCore.LoomModifierFlags

final class LoomRendererHost {
    weak var view: LoomHost?
    weak var mediaView: LoomHost?
}

extension Renderer {
    var hostView: LoomHost? {
        get { nativeHost.view }
        set { nativeHost.view = newValue }
    }

    var mediaVisibilityView: LoomHost? {
        get { nativeHost.mediaView }
        set { nativeHost.mediaView = newValue }
    }

    var mediaOwnerView: LoomHost? { mediaVisibilityView ?? hostView }
}

public extension LoomDrawerMotion {
    func move(_ host: LoomHost, to frame: CGRect) { host.move(to: frame, duration: duration, timing: enter) }
}

public extension LoomView {
    @_spi(LoomTools) static var input: LoomInputHost = LoomAppKitInput()

    static var scrollInverted: () -> Bool = { System.isScrollInverted }
    static var isScrollInverted: Bool { scrollInverted() }

    var pressTapEvent: LoomInputEvent? { LoomOpeningPress.event(for: self) }

    internal static func fieldKeyName(_ selector: Selector, event: LoomInputEvent?) -> String? {
        LoomFieldCommand.keyName(selector) ?? event.flatMap { $0.keyCode == 53 ? "escape" : shortcutKeyName($0) }
    }

    func announceLayoutChange(focusingFirst: Bool = false) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard focusingFirst else { return self.postLayoutChange() }
            guard self.window?.isVisible == true, let first = self.accessibilityChildren()?.first else { return }
            self.postLayoutChange(focusing: first)
        }
    }
}

public extension LoomDocumentModal.Region {
    init(host: LoomHost, rect: CGRect, cornerRadius: CGFloat = 0, onHold: ((Bool) -> Void)? = nil, landing: (() -> LoomHostLayer?)? = nil) {
        self.init(view: host.appKitView!, rect: rect, cornerRadius: cornerRadius, onHold: onHold, landingLayer: landing.map { layer in { layer()?.appKitLayer } })
    }
}

extension LoomNativeControl {
    func removeHostedView() { view.removeFromSuperview() }
}

public protocol LoomHostProvider: LoomNativeControl, LoomNativeHostProvider {}

public protocol LoomFocusProvider: LoomNativeTextInput, LoomFocusTargetProvider {}

public protocol LoomLayerProvider: LoomHostedLayer, LoomNativeContentProvider {}

extension LoomSpinnerBinding {
    public static var presentToast: ((LoomHostWindow, Bool, @escaping () -> Void) -> (() -> Void)?)?
}

extension LoomView {
    func moveActions(for e: Element) -> [LoomAccessibilityAction] {
        guard let (group, actions) = reorderActions(for: e) else { return [] }
        return actions.map { action in
            LoomAccessibilityAction(name: action.name) { [weak self, weak group] in
                guard let self, let group else { return false }
                return self.accessibilityMove(group, by: action.offset)
            }
        }
    }
}

extension LoomRasterSpace {
    static func of(_ window: LoomHostWindow?) -> CGColorSpace {
        guard let window else { return sRGB }
        return canonical(window.displayColorSpace)
    }
}

extension LoomShaderState {
    var displaySpace: CGColorSpace { LoomLayerWindow.displaySpace(of: owner) ?? LoomRasterSpace.sRGB }
}

public extension LoomHost {
    func shake(beep: Bool = true) {
        hostLayer?.shakeSideways()
        if beep { LoomModalMorph.beep() }
    }
}

public func floorToScreenPixels(_ value: CGFloat) -> CGFloat {
    floorToScreenPixels(System.backingScale, value)
}

public extension CGSize {
    func multipliedByScreenScale() -> CGSize {
        let scale = System.backingScale
        return CGSize(width: width * scale, height: height * scale)
    }
}

public extension CGPoint {
    var toScreenPixel: CGPoint {
        CGPoint(x: floorToScreenPixels(x), y: floorToScreenPixels(y))
    }
}

public extension CGRect {
    var toScreenPixel: CGRect {
        CGRect(x: floorToScreenPixels(origin.x), y: floorToScreenPixels(origin.y), width: floorToScreenPixels(width), height: floorToScreenPixels(height))
    }
}
