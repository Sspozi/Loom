import Foundation

struct ModalWindowRoute<Window, Parent, Overlay> {
    typealias Target = (window: Window, parent: Parent?, inset: CGFloat, overlay: Overlay?)

    let window: Window
    let parent: Parent
    let inset: CGFloat
    let overlay: Overlay?
    let activate: Bool

    init?(_ requested: Window, preserveFocus: Bool, inset: CGFloat,
          custom: (Window) -> Target?, redirect: (Window) -> Window?,
          resolveOverlay: (Window) -> Overlay?, overlayWindow: (Overlay) -> Window,
          redirectParent: (Window) -> Parent?, content: (Window) -> Parent?) {
        let target: Target
        if preserveFocus {
            target = (requested, nil, inset, nil)
        } else if let resolved = custom(requested) {
            target = resolved
        } else {
            let redirected = redirect(requested) ?? requested
            let overlay = resolveOverlay(redirected)
            let destination = overlay.map(overlayWindow) ?? redirected
            target = (destination, redirectParent(destination), inset, overlay)
        }
        guard let parent = target.parent ?? content(target.window) else { return nil }
        self.window = target.window
        self.parent = parent
        self.inset = target.inset
        self.overlay = target.overlay
        self.activate = !preserveFocus
    }
}
