enum GlassSurfaceMode {
    case none, baked, metal, hosted, legacy

    init(glass: Bool, baked: @autoclosure () -> Bool, metal: @autoclosure () -> Bool, hosted: @autoclosure () -> Bool) {
        if !glass { self = .none }
        else if baked() { self = .baked }
        else if metal() { self = .metal }
        else { self = hosted() ? .hosted : .legacy }
    }

    enum Cleanup: Equatable {
        case baked, metal, legacy, hosted, tracking
    }

    func clearUnused(_ clear: (Cleanup) -> Void) {
        if self != .baked { clear(.baked) }
        if self == .metal { clear(.tracking) } else { clear(.metal) }
        if self != .legacy { clear(.legacy) }
        if self != .hosted { clear(.hosted) }
        if self == .baked { clear(.tracking) }
    }
}
