import Foundation

public struct LoomTimeValue: Equatable {
    public var hours: Int
    public var minutes: Int
    public var seconds: Int?

    public init(hours: Int, minutes: Int, seconds: Int? = nil) {
        self.hours = hours
        self.minutes = minutes
        self.seconds = seconds
    }

    public init(_ value: Value) {
        guard case let .record(r) = value else {
            self.init(hours: 0, minutes: 0)
            return
        }
        let seconds = r["seconds"] ?? .null
        self.init(hours: r["hours"]?.asInt ?? 0, minutes: r["minutes"]?.asInt ?? 0, seconds: seconds == .null ? nil : seconds.asInt)
    }

    public static func limit(_ field: Int) -> Int { field == 0 ? 23 : 59 }

    public var value: Value {
        .record(["hours": .int(hours), "minutes": .int(minutes), "seconds": seconds.map { .int($0) } ?? .null])
    }

    public var fields: [Int] { [hours, minutes] + (seconds.map { [$0] } ?? []) }

    public var digits: [String] { fields.map { $0 < 10 ? "0\($0)" : "\($0)" } }

    public func field(at index: Int) -> Int? { fields.indices.contains(index) ? fields[index] : nil }

    public func setting(_ field: Int, _ v: Int) -> LoomTimeValue {
        var t = self
        switch field {
        case 0: t.hours = v
        case 1: t.minutes = v
        default: t.seconds = v
        }
        return t
    }
}

public struct LoomTimePickerState {
    public enum Key: Equatable {
        case digit(Int)
        case move(right: Bool)
        case leave
        case ignored
    }

    public struct Entry: Equatable {
        public let time: LoomTimeValue
        public let advances: Bool

        package init(time: LoomTimeValue, advances: Bool) {
            self.time = time
            self.advances = advances
        }
    }

    private static let tab: UInt16 = 48, escape: UInt16 = 53

    public private(set) var time = LoomTimeValue(hours: 0, minutes: 0)
    public private(set) var focusedField: Int?
    private var replaces = false

    public init() {}

    public static func key(_ code: UInt16, shift: Bool, busy: Bool) -> Key {
        if busy, code != tab, code != escape { return .ignored }
        if let digit = LoomKeyNames.digit(code) { return .digit(digit) }
        switch code {
        case tab: return .move(right: !shift)
        case 124: return .move(right: true)
        case 123: return .move(right: false)
        case escape: return .leave
        default: return .ignored
        }
    }

    public mutating func show(_ next: LoomTimeValue) -> Bool {
        guard next != time else { return false }
        if let field = focusedField, next.field(at: field) != time.field(at: field) { replaces = true }
        apply(next)
        return true
    }

    public mutating func apply(_ next: LoomTimeValue) {
        time = next
        focusedField = focusedField.map { min($0, next.fields.count - 1) }
    }

    public mutating func aim(at field: Int?) { focusedField = field }

    public mutating func select(_ field: Int) -> Bool {
        guard field != focusedField else { return false }
        begin(at: field)
        return true
    }

    public mutating func begin(at field: Int? = nil) {
        focusedField = field ?? focusedField ?? 0
        replaces = true
    }

    public mutating func end() {
        focusedField = nil
        replaces = false
    }

    public func neighbor(right: Bool) -> Int {
        let count = time.fields.count, current = focusedField ?? 0
        return right ? (current + 1 < count ? current + 1 : 0) : (current > 0 ? current - 1 : count - 1)
    }

    public mutating func type(_ digit: Int) -> Entry? {
        guard let field = focusedField, let current = time.field(at: field) else { return nil }
        guard !replaces, current > 0, current < 10 else {
            replaces = false
            return Entry(time: time.setting(field, digit), advances: false)
        }
        return Entry(time: time.setting(field, min(current * 10 + digit, LoomTimeValue.limit(field))), advances: true)
    }

    public mutating func adjust(_ field: Int, up: Bool) -> LoomTimeValue? {
        guard let value = time.field(at: field) else { return nil }
        if field == focusedField { replaces = true }
        let limit = LoomTimeValue.limit(field)
        return time.setting(field, up ? (value >= limit ? 0 : value + 1) : (value <= 0 ? limit : value - 1))
    }

    public mutating func enter(_ value: Double, in field: Int) -> LoomTimeValue? {
        guard value.isFinite, let held = time.field(at: field) else { return nil }
        let entered = Int(max(0, min(Double(LoomTimeValue.limit(field)), value)).rounded())
        guard entered != held else { return nil }
        if field == focusedField { replaces = true }
        return time.setting(field, entered)
    }
}

public struct LoomTimePickerLayout: Equatable {
    public let fields: [CGRect]
    public let separators: [CGRect]

    public init?(size: CGSize, fields sizes: [CGSize], separator: CGSize) {
        guard sizes.count >= 2 else { return nil }
        func frame(_ s: CGSize, x: CGFloat) -> CGRect { CGRect(x: x, y: ((size.height - s.height) / 2).rounded(), width: s.width, height: s.height) }
        let hours = sizes[0], minutes = sizes[1]
        let x = sizes.count < 3 ? size.width - minutes.width - 30 : ((size.width - minutes.width) / 2).rounded()
        let seconds = sizes.dropFirst(2).map { frame($0, x: x + minutes.width + separator.width + 5) }
        fields = [frame(hours, x: x - hours.width - separator.width - 5), frame(minutes, x: x)] + seconds
        separators = [frame(separator, x: x - separator.width - 2), frame(separator, x: x + minutes.width + 3)]
    }

    public func field(at point: CGPoint) -> Int? { fields.firstIndex { $0.contains(point) } }
}
