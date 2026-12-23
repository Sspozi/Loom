import Foundation

package protocol OverlayWindowHost: AnyObject {
    associatedtype Content: AnyObject
    associatedtype Target: AnyObject
    var contentView: Content? { get set }
    func disableScreenUpdatesUntilFlush()
    func orderFrontRegardless()
    func orderOverlay(above window: Target)
    func takeOverlayKey()
}

package final class OverlayPresentation<View: LoomHost, Window: OverlayWindowHost>
where Window.Content == View, Window.Target == Window {
    package let content: View
    package let window: Window
    private let parent: (View) -> View?
    private let children: (View) -> [View]
    private let owner: (View) -> Window?
    private let placeholder: (View) -> View
    private let attach: (View, View) -> Void
    private let restore: (View, View, View?) -> Void
    private var borrowed = BorrowedViews<View, Window>()

    package init(
        content: View, window: Window,
        parent: @escaping (View) -> View?,
        children: @escaping (View) -> [View],
        owner: @escaping (View) -> Window?,
        placeholder: @escaping (View) -> View,
        attach: @escaping (View, View) -> Void,
        restore: @escaping (View, View, View?) -> Void
    ) {
        self.content = content
        self.window = window
        self.parent = parent
        self.children = children
        self.owner = owner
        self.placeholder = placeholder
        self.attach = attach
        self.restore = restore
    }

    package func show(above target: Window?, takesKey: Bool) {
        window.disableScreenUpdatesUntilFlush()
        if let target { window.orderOverlay(above: target) }
        else { window.orderFrontRegardless() }
        if takesKey { window.takeOverlayKey() }
    }

    package func borrow(_ hosted: View, at frame: CGRect) {
        if !borrowed.contains(hosted) {
            let contentWindow = owner(hosted).flatMap { $0.contentView === hosted ? $0 : nil }
            let home = parent(hosted)
            borrowed.borrow(hosted, frame: hosted.frame, home: home, siblings: home.map(children) ?? [], window: contentWindow)
            if let contentWindow { contentWindow.contentView = placeholder(hosted) }
        }
        if parent(hosted) !== content { attach(hosted, content) }
        hosted.frame = frame
    }

    package var lastFirst: [View] { borrowed.lastFirst }

    package func release(_ hosted: View) {
        if borrowed.release(hosted) { hosted.removeFromSuperview() }
    }

    package func giveBack(_ hosted: View) {
        guard let (place, frame) = borrowed.giveBack(hosted, siblings: children) else { return }
        switch place {
        case let .content(window):
            window.disableScreenUpdatesUntilFlush()
            hosted.removeFromSuperview()
            window.contentView = hosted
            return
        case .nowhere:
            hosted.removeFromSuperview()
            return
        case let .above(sibling, home): restore(hosted, home, sibling)
        case let .bottom(home): restore(hosted, home, nil)
        }
        hosted.frame = frame
    }
}
