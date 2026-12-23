import Foundation
import LoomCore

package extension LoomBackdropFilters {
    init?(_ layer: CALayer) {
        self.init(layer.backgroundFilters ?? [], name: LoomBackdropFilter.name, value: LoomBackdropFilter.value)
    }
}
