import Foundation
import LoomGeometry

public struct ModalContainerLayout: Equatable {
    public let container: CGRect
    package let clip: CGRect
    public let footer: CGRect

    package var content: CGRect { CGRect(origin: .zero, size: clip.size) }

    public init(container: CGRect, bordered: Bool, footerHeight: CGFloat) {
        self.container = container
        clip = ModalContainerLayout.clip(in: container.size, bordered: bordered)
        footer = ModalContainerLayout.footer(footerHeight, in: clip.size)
    }

    package static func contentSize(_ requested: CGSize) -> CGSize {
        CGSize(width: max(requested.width, 2), height: max(requested.height, 2))
    }

    package static func containerSize(_ content: CGSize, bordered: Bool) -> CGSize {
        bordered ? CGSize(width: content.width + 2, height: content.height + 2) : content
    }

    package static func clip(in container: CGSize, bordered: Bool) -> CGRect {
        let bounds = CGRect(origin: .zero, size: container)
        return bordered ? bounds.insetBy(dx: 1, dy: 1) : bounds
    }

    package static func footer(_ requested: CGFloat, in clip: CGSize) -> CGRect {
        let height = min(requested, clip.height)
        return CGRect(x: 0, y: clip.height - height, width: clip.width, height: height)
    }

    public static func centered(_ size: CGSize, in bounds: CGSize) -> CGRect {
        size.centered(in: bounds)
    }
}
