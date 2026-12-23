import Foundation

public enum LoomJSON {
    static let byteLimit = 65_536
    static let depthLimit = 24
    static let nodeLimit = 8_192

    package static func parse(_ text: String) -> Value? {
        guard text.utf8.count <= byteLimit else { return nil }
        var reader = LoomJSONReader(Array(text.utf8), nodes: nodeLimit)
        return reader.read(depth: depthLimit)
    }

    public static func decodeUTF8(_ bytes: Data, maxBytes: Int, maxNodes: Int, maxDepth: Int = 24, uniqueKeys: Bool = false, strict: Bool = false) -> Value? {
        guard bytes.count <= maxBytes, (1...2_000_000).contains(maxNodes), (1...48).contains(maxDepth),
              let string = String(data: bytes, encoding: .utf8) else { return nil }
        var reader = LoomJSONReader(string.utf8, nodes: maxNodes, uniqueKeys: uniqueKeys || strict, strict: strict)
        return reader.read(depth: maxDepth)
    }

    package static func encode(_ value: Value) -> String? {
        if case let .list(items) = value, (32..<nodeLimit).contains(items.count), let size = flatScalarArraySize(items) {
            guard size <= byteLimit else { return nil }
            return encodeFlatScalars(items, size: size)
        }
        var remaining = byteLimit
        var nodes = nodeLimit
        var doubles = false
        guard let object = object(value, depth: depthLimit, nodes: &nodes, remaining: &remaining, doubles: &doubles),
              let data = try? JSONSerialization.data(withJSONObject: [object], options: [.sortedKeys]),
              data.count <= byteLimit + 2 else { return nil }
        #if canImport(Darwin)
        if doubles { return shortestDoubles(data.dropFirst().dropLast()) }
        #endif
        return String(decoding: data.dropFirst().dropLast(), as: UTF8.self)
    }

    #if canImport(Darwin)
    private static func shortestDoubles(_ json: Data) -> String {
        let bytes = [UInt8](json)
        let digits = UInt8(ascii: "0")...UInt8(ascii: "9")
        var result: [UInt8] = []
        var copied = 0
        var index = 0
        var quoted = false
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            if quoted {
                if byte == UInt8(ascii: "\\") { index += 1 } else if byte == UInt8(ascii: "\"") { quoted = false }
                continue
            }
            if byte == UInt8(ascii: "\"") { quoted = true }
            guard byte == UInt8(ascii: "-") || digits.contains(byte) else { continue }
            let start = index - 1
            var fractional = false
            while index < bytes.count {
                let next = bytes[index]
                if next == UInt8(ascii: ".") || next == UInt8(ascii: "e") || next == UInt8(ascii: "E") {
                    fractional = true
                } else if next != UInt8(ascii: "+") && next != UInt8(ascii: "-") && !digits.contains(next) {
                    break
                }
                index += 1
            }
            guard fractional, let number = Double(String(decoding: bytes[start..<index], as: UTF8.self)) else { continue }
            var shortest = number.description
            if shortest.hasSuffix(".0") { shortest.removeLast(2) }
            if result.isEmpty { result.reserveCapacity(bytes.count) }
            result += bytes[copied..<start]
            result += shortest.utf8
            copied = index
        }
        if copied == 0 { return String(decoding: bytes, as: UTF8.self) }
        result += bytes[copied...]
        return String(decoding: result, as: UTF8.self)
    }
    #endif

    private static func flatScalarArraySize(_ items: [Value]) -> Int? {
        var size = items.count + 1
        for item in items {
            switch item {
            case let .int(number): size += decimalSize(number)
            case let .bool(flag): size += flag ? 4 : 5
            case .null: size += 4
            case let .string(text):
                let bytes = text.utf8
                guard bytes.count <= byteLimit - size - 2 else { return byteLimit + 1 }
                guard bytes.allSatisfy({ byte in
                    (32...126).contains(byte) && byte != UInt8(ascii: "\"") && byte != UInt8(ascii: "/") && byte != UInt8(ascii: "\\")
                }) else { return nil }
                size += bytes.count + 2
            default: return nil
            }
        }
        return size
    }

    private static func decimalSize(_ number: Int) -> Int {
        var size = number < 0 ? 2 : 1
        var magnitude = number.magnitude
        while magnitude >= 10_000 {
            magnitude /= 10_000
            size += 4
        }
        if magnitude >= 1_000 { return size + 3 }
        if magnitude >= 100 { return size + 2 }
        if magnitude >= 10 { return size + 1 }
        return size
    }

    private static func encodeFlatScalars(_ items: [Value], size: Int) -> String? {
        var result = "["
        result.reserveCapacity(size)
        for (index, item) in items.enumerated() {
            if index > 0 { result.append(",") }
            switch item {
            case let .int(number): result.append(String(number))
            case let .bool(flag): result.append(flag ? "true" : "false")
            case .null: result.append("null")
            case let .string(text):
                result.append("\"")
                result.append(text)
                result.append("\"")
            default: return nil
            }
        }
        result.append("]")
        return result
    }

    public static func boundedObject(_ value: Value) -> Any? {
        var remaining = 256 * 1024
        var nodes = 32768
        var doubles = false
        return object(value, depth: depthLimit, nodes: &nodes, remaining: &remaining, doubles: &doubles)
    }

    private static func object(_ value: Value, depth: Int, nodes: inout Int, remaining: inout Int, doubles: inout Bool) -> Any? {
        guard depth >= 0, nodes > 0, remaining > 0 else { return nil }
        nodes -= 1
        remaining -= 1
        switch value {
        case .null: return NSNull()
        case let .bool(value): return value
        case let .int(value): return value
        case let .double(value):
            doubles = true
            return value.isFinite ? value : nil
        case let .string(value):
            remaining -= value.utf8.count
            return remaining >= 0 ? value : nil
        case let .list(items):
            guard depth > 0, items.count <= nodes else { return nil }
            if depth == depthLimit, items.count >= 32, items.allSatisfy({ $0.asString != nil }) {
                var strings: [String] = []
                strings.reserveCapacity(items.count)
                for case let .string(text) in items {
                    remaining -= text.utf8.count + 1
                    guard remaining >= 0 else { return nil }
                    strings.append(text)
                }
                nodes -= items.count
                return strings
            }
            var result: [Any] = []
            for item in items {
                guard let entry = object(item, depth: depth - 1, nodes: &nodes, remaining: &remaining, doubles: &doubles) else { return nil }
                result.append(entry)
            }
            return result
        case let .record(fields):
            guard depth > 0, fields.count <= nodes else { return nil }
            var result: [String: Any] = [:]
            for (key, item) in fields {
                remaining -= key.utf8.count
                guard let entry = object(item, depth: depth - 1, nodes: &nodes, remaining: &remaining, doubles: &doubles) else { return nil }
                result[key] = entry
            }
            return result
        case .spans: return nil
        }
    }

    static func matches(_ value: Value, schema: Value, depth: Int = depthLimit) -> Bool {
        guard depth >= 0 else { return false }
        if let name = schema.asString {
            switch (name, value) {
            case ("any", _), ("value", _), ("int", .int), ("double", .double), ("number", .int), ("number", .double),
                 ("double", .int), ("string", .string), ("bool", .bool), ("record", .record): return true
            case ("date", .record): return LoomDate.instant(value) != nil
            default: return false
            }
        }
        guard let parts = schema.asList, parts.count == 2, let kind = parts[0].asString else { return false }
        let member = parts[1]
        switch kind {
        case "optional":
            return value.isNull || matches(value, schema: member, depth: depth - 1)
        case "list":
            return value.asList?.allSatisfy { matches($0, schema: member, depth: depth - 1) } ?? false
        case "dictionary":
            return value.jsonRecord?.values.allSatisfy { matches($0, schema: member, depth: depth - 1) } ?? false
        case "enum":
            guard let definition = member.jsonRecord else { return false }
            if value.asString != nil { return definition["bare"]?.asList?.contains(value) ?? false }
            guard let record = value.jsonRecord, record.count == 3, record["$enum"] == definition["name"],
                  let tag = record["$case"]?.asString, let payload = record["$payload"],
                  let type = definition["payloads"]?.jsonRecord?[tag] else { return false }
            return matches(payload, schema: type, depth: depth - 1)
        case "record":
            guard let fields = member.jsonRecord, let values = value.jsonRecord else { return false }
            if values.shape === fields.shape {
                for i in fields.values.indices {
                    guard matches(values.values[i], schema: fields.values[i], depth: depth - 1) else { return false }
                }
                return true
            }
            guard values.keys.allSatisfy({ fields[$0] != nil }) else { return false }
            return fields.allSatisfy { key, type in
                guard let value = values[key] else { return type.asList?.first?.asString == "optional" }
                return matches(value, schema: type, depth: depth - 1)
            }
        default: return false
        }
    }
}

package enum LoomDate {
    static let firstSecond: Double = -62_135_596_800
    static let lastSecond: Double = 253_402_300_799.999
    static let utc = TimeZone(secondsFromGMT: 0) ?? .current
    private static let parsingCalendar: Calendar = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = utc
        return calendar
    }()

    static func instant(_ value: Value) -> Date? {
        guard let record = value.jsonRecord, record.count == 1, let timestamp = record["seconds"] else { return nil }
        let seconds: Double
        switch timestamp {
        case let .int(value): seconds = Double(value)
        case let .double(value): seconds = value
        default: return nil
        }
        guard seconds >= firstSecond, seconds <= lastSecond else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    static func value(_ date: Date) -> Value {
        let seconds = date.timeIntervalSince1970
        guard seconds >= firstSecond, seconds <= lastSecond else { return .null }
        return .record(["seconds": .double(seconds)])
    }

    static func zone(_ value: Value) -> TimeZone? {
        if value.isNull { return utc }
        guard let name = value.asString, name.utf8.count <= 64,
              name.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [43, 45, 47, 95].contains($0) }) else { return nil }
        guard let zone = TimeZone(identifier: name), abs(zone.secondsFromGMT()) < 54_000 else { return nil }
        return zone
    }

    private static let commonYearMonthOffsets = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334, 365]

    private static func leapYears(before year: Int) -> Int {
        let last = year - 1
        return last / 4 - last / 100 + last / 400
    }

    package static func parse(_ text: String) -> Value {
        guard (20...29).contains(text.utf8.count) else { return .null }
        let bytes = Array(text.utf8)
        guard bytes[4] == 45, bytes[7] == 45, bytes[10] == 84, bytes[13] == 58, bytes[16] == 58 else { return .null }
        func number(_ start: Int, _ count: Int) -> Int? {
            var value = 0
            for byte in bytes[start..<(start + count)] {
                guard (48...57).contains(byte) else { return nil }
                value = value * 10 + Int(byte - 48)
            }
            return value
        }
        guard let year = number(0, 4), year >= 1, let month = number(5, 2), (1...12).contains(month),
              let day = number(8, 2), (1...31).contains(day), let hour = number(11, 2), hour < 24,
              let minute = number(14, 2), minute < 60, let second = number(17, 2), second < 60 else { return .null }
        var zoneStart = 19
        var fraction = 0.0
        if bytes[zoneStart] == 46 {
            zoneStart += 1
            let start = zoneStart
            while zoneStart < bytes.count, (48...57).contains(bytes[zoneStart]) { zoneStart += 1 }
            let digits = zoneStart - start
            guard (1...3).contains(digits), let value = number(start, digits) else { return .null }
            let scale: Double = digits == 1 ? 10 : digits == 2 ? 100 : 1000
            fraction = Double(value) / scale
        }
        guard zoneStart < bytes.count else { return .null }
        var offset = 0
        if bytes.count == zoneStart + 1 {
            guard bytes[zoneStart] == 90 else { return .null }
        } else {
            guard bytes.count == zoneStart + 6, [43, 45].contains(bytes[zoneStart]), bytes[zoneStart + 3] == 58,
                  let hours = number(zoneStart + 1, 2), hours < 24, let minutes = number(zoneStart + 4, 2), minutes < 60 else { return .null }
            offset = (hours * 3600 + minutes * 60) * (bytes[zoneStart] == 45 ? -1 : 1)
        }
        let date: Date
        if year > 1582 {
            let leap = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
            let monthStart = commonYearMonthOffsets[month - 1]
            let monthLength = commonYearMonthOffsets[month] - monthStart + (leap && month == 2 ? 1 : 0)
            guard day <= monthLength else { return .null }
            let daysBeforeYear = (year - 1970) * 365 + leapYears(before: year) - leapYears(before: 1970)
            let days = daysBeforeYear + monthStart + (leap && month > 2 ? 1 : 0) + day - 1
            let seconds = Double(days) * 86400 + Double(hour * 3600 + minute * 60 + second)
            date = Date(timeIntervalSince1970: seconds)
        } else {
            let calendar = parsingCalendar
            let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
            guard let parsed = calendar.date(from: parts) else { return .null }
            if (year == 1582 || day > 28) && calendar.component(.day, from: parsed) != day { return .null }
            date = parsed
        }
        return value(date.addingTimeInterval(fraction - Double(offset)))
    }

    static func format(_ date: Date, in zone: TimeZone) -> Value {
        let fractional = date.timeIntervalSince1970.rounded(.towardZero) != date.timeIntervalSince1970
        return .string(LoomFormatters.formatISO8601(date, in: zone, fractionalSeconds: fractional))
    }

    static func dayRange(_ date: Date, in zone: TimeZone) -> Value {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = zone
        guard let interval = calendar.dateInterval(of: .day, for: date) else { return .null }
        let start = value(interval.start), end = value(interval.end)
        guard !start.isNull, !end.isNull else { return .null }
        return .list([start, end])
    }
}

private extension Value {
    var jsonRecord: LoomRecord? {
        if case let .record(record) = self { return record }
        return nil
    }
}
