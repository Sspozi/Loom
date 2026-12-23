import Foundation
import LoomGeometry

package protocol LoomScrollBendPortal {
    func place(_ strip: LoomScrollBendStrip)
    func disconnect()
}

package final class LoomScrollBendStrips<Portal: LoomScrollBendPortal> {
    private let portals: [Portal]
    private var size = CGSize.zero

    package init(make: () -> Portal) {
        portals = (0 ..< LoomScrollBendLayout.stripCount).map { _ in make() }
    }

    package func layout(_ size: CGSize, apply: (LoomScrollBendLayout, () -> Void) -> Void) {
        guard self.size != size else { return }
        self.size = size
        let layout = LoomScrollBendLayout(size: size)
        apply(layout) {
            for (portal, strip) in zip(portals, layout.strips) { portal.place(strip) }
        }
    }

    package func remove(_ detach: () -> Void) {
        for portal in portals { portal.disconnect() }
        detach()
    }
}
