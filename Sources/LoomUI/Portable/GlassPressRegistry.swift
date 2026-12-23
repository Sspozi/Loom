import LoomCore

final class GlassPressEntry<Source: AnyObject, Layer: AnyObject, Transform, View: AnyObject> {
    weak var element: Source?
    weak var layer: Layer?
    var press: Transform
    var views = LoomWeakSet<View>()

    init(element: Source, layer: Layer, press: Transform) {
        self.element = element
        self.layer = layer
        self.press = press
    }

    static func update(_ entries: inout [ObjectIdentifier: GlassPressEntry], element: Source, layer: Layer?, press: Transform?,
                       collect: (GlassPressEntry) -> Void) -> (entry: GlassPressEntry?, views: [View])? {
        let id = ObjectIdentifier(element)
        guard let press, let layer else {
            guard let removed = entries.removeValue(forKey: id) else { return nil }
            return (nil, removed.views.live)
        }
        let entry: GlassPressEntry
        if let existing = entries[id], existing.element === element {
            entry = existing
            entry.layer = layer
            entry.press = press
        } else {
            entry = GlassPressEntry(element: element, layer: layer, press: press)
            collect(entry)
            entries[id] = entry
        }
        return (entry, entry.views.live)
    }

    var released: Bool { element == nil || layer == nil }
}
