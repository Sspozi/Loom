import Foundation
import LoomCore

struct LoomBackdropPlan: Equatable {
    let blur: CGFloat
    let saturation: CGFloat
    let brightness: CGFloat

    init?(_ value: Value, limit: CGFloat) {
        guard value != .null else { return nil }
        if case let .record(fields) = value {
            guard fields["material"] == nil else { return nil }
            blur = min(limit, CGFloat(fields["blur"]?.asDouble ?? fields["value"]?.asDouble ?? 20))
            saturation = CGFloat(fields["saturation"]?.asDouble ?? 1)
            brightness = CGFloat(fields["brightness"]?.asDouble ?? 0)
        } else {
            blur = min(limit, CGFloat(value.asDouble ?? 20))
            saturation = 1
            brightness = 0
        }
    }

    var adjustsColor: Bool { saturation != 1 || brightness != 0 }
}

struct LoomPinnedLayers {
    private var ids = Set<ObjectIdentifier>()

    mutating func insert(_ id: ObjectIdentifier) { ids.insert(id) }
    mutating func remove(_ id: ObjectIdentifier) { ids.remove(id) }

    func contains(_ layer: AnyObject) -> Bool {
        !ids.isEmpty && ids.contains(ObjectIdentifier(layer))
    }

    func unpinned<Layer: AnyObject>(_ layers: [Layer]?) -> [Layer]? {
        guard !ids.isEmpty, let layers, let first = layers.firstIndex(where: contains) else { return layers }
        var kept = Array(layers[..<first])
        for layer in layers.dropFirst(first + 1) where !contains(layer) {
            kept.append(layer)
        }
        return kept
    }
}
