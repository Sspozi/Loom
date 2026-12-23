import Foundation
import LoomCoreAnimation
import LoomGeometry

public extension LoomScrollBend {
    static let depth = LoomScrollBendLayout.depth
    static let lead = LoomScrollBendLayout.lead
    static let fade = LoomScrollBendLayout.fade

    func remove() {
        strips.remove(detach)
    }

    func layout(_ size: CGSize) {
        strips.layout(size) { layout, placeStrips in
            LoomLayerTransaction.still {
                place(layout)
                placeStrips()
            }
        }
    }
}
