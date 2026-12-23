struct LoomKeyframeChain<Track: AnyObject> {
    let bubble: Track?
    let row: Track?

    init<Layer: AnyObject>(from layer: Layer, to stop: Layer, row: Layer?, parent: (Layer) -> Layer?, track: (Layer) -> Track?) {
        var first = track(layer), last = first
        var current = parent(layer)
        while let candidate = current, candidate !== stop {
            if let found = track(candidate) {
                if first == nil { first = found }
                last = found
            }
            if candidate === row { break }
            current = parent(candidate)
        }
        if let row {
            bubble = first !== row ? first : nil
            self.row = track(row)
        } else {
            bubble = first
            self.row = first !== last ? last : nil
        }
    }
}
