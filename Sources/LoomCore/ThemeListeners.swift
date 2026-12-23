public final class LoomThemeListeners {
    private var listeners: [Int: () -> Void] = [:]
    private var next = 0

    public init() {}

    public var isEmpty: Bool { listeners.isEmpty }
    public var count: Int { listeners.count }

    public func add(_ changed: @escaping () -> Void) -> () -> Void {
        let id = next
        next += 1
        listeners[id] = changed
        return { [weak self] in self?.listeners[id] = nil }
    }

    public func notify() {
        for id in listeners.keys.sorted() { listeners[id]?() }
    }
}

public enum LoomThemeComponents {
    public static let mostColorsAtOnce = 64

    public static func value(of color: Value, resolve: (ColorRef) -> [Double]?) -> Value {
        guard case let .list(colors) = color else { return components(color, resolve) }
        guard colors.count <= mostColorsAtOnce else { return .null }
        return .list(colors.map { components($0, resolve) })
    }

    private static func components(_ color: Value, _ resolve: (ColorRef) -> [Double]?) -> Value {
        guard let ref = color == .string("clear") ? .rgba(0) : ColorRef(color), let components = resolve(ref) else { return .null }
        return .list(components.map(Value.double))
    }
}
