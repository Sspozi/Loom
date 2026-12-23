package enum LoomOpacityFollow {
    package static func next(_ value: Float, shown: @autoclosure () -> Float, held: inout Float?) -> Float? {
        guard value != 1 || held != nil else { return nil }
        held = value == 1 ? nil : value
        return shown() == value ? nil : value
    }
}
