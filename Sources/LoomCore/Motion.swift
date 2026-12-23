import Foundation
import LoomCoreAnimation

public enum LoomTiming: Hashable {
    case named(String)
    case bezier(Double, Double, Double, Double)

    public static func parse(_ v: Value?) -> LoomTiming? {
        switch v {
        case let .string(name)?:
            if LoomCurve.Preset(rawValue: name) != nil { return .named(name) }
            return parseCubicBezier(name)
        case let .list(l)?:
            guard l.count == 4,
                  let a = l[0].asDouble,
                  let b = l[1].asDouble,
                  let c = l[2].asDouble,
                  let d = l[3].asDouble else { return nil }
            return clampedBezier(a, b, c, d)
        default:
            return nil
        }
    }

    static func parseCubicBezier(_ name: String) -> LoomTiming? {
        let utf8 = name.utf8
        guard utf8.count >= 13, utf8.last == 0x29 else { return nil }
        var index = utf8.startIndex
        let cubic: (UInt8, UInt8, UInt8, UInt8, UInt8) = (0x63, 0x75, 0x62, 0x69, 0x63)
        guard matchASCII(utf8, &index, cubic.0),
              matchASCII(utf8, &index, cubic.1),
              matchASCII(utf8, &index, cubic.2),
              matchASCII(utf8, &index, cubic.3),
              matchASCII(utf8, &index, cubic.4) else { return nil }
        if index < utf8.endIndex && utf8[index] == 0x2d {
            utf8.formIndex(after: &index)
        }
        guard matchASCII(utf8, &index, 0x62),
              matchASCII(utf8, &index, 0x65),
              matchASCII(utf8, &index, 0x7a),
              matchASCII(utf8, &index, 0x69),
              matchASCII(utf8, &index, 0x65),
              matchASCII(utf8, &index, 0x72),
              index < utf8.endIndex,
              utf8[index] == 0x28 else { return nil }
        utf8.formIndex(after: &index)
        let end = utf8.index(before: utf8.endIndex)
        var a = 0.0, b = 0.0, c = 0.0, d = 0.0
        var count = 0
        var segmentStart = index
        while segmentStart < end {
            var segmentEnd = segmentStart
            while segmentEnd < end && utf8[segmentEnd] != 0x2c {
                utf8.formIndex(after: &segmentEnd)
            }
            if segmentStart < segmentEnd {
                guard count < 4, let value = parseTrimmedDouble(name, utf8, from: segmentStart, to: segmentEnd) else { return nil }
                switch count {
                case 0: a = value
                case 1: b = value
                case 2: c = value
                default: d = value
                }
                count += 1
            }
            if segmentEnd < end {
                segmentStart = utf8.index(after: segmentEnd)
            } else {
                break
            }
        }
        guard count == 4 else { return nil }
        return clampedBezier(a, b, c, d)
    }

    @inline(__always)
    private static func matchASCII(_ utf8: String.UTF8View, _ index: inout String.UTF8View.Index, _ lower: UInt8) -> Bool {
        guard index < utf8.endIndex, (utf8[index] | 0x20) == lower else { return false }
        utf8.formIndex(after: &index)
        return true
    }

    private static func parseTrimmedDouble(_ source: String, _ utf8: String.UTF8View, from start: String.UTF8View.Index, to end: String.UTF8View.Index) -> Double? {
        var lo = start
        var hi = end
        while lo < hi && (utf8[lo] == 0x20 || utf8[lo] == 0x09) {
            utf8.formIndex(after: &lo)
        }
        while lo < hi {
            let prev = utf8.index(before: hi)
            if utf8[prev] == 0x20 || utf8[prev] == 0x09 {
                hi = prev
            } else {
                break
            }
        }
        var cursor = lo
        while cursor < hi {
            if utf8[cursor] >= 0x80 {
                return Double(source[lo..<hi].trimmingCharacters(in: .whitespaces))
            }
            utf8.formIndex(after: &cursor)
        }
        return Double(source[lo..<hi])
    }

    static func clampedBezier(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> LoomTiming? {
        guard a.isFinite, b.isFinite, c.isFinite, d.isFinite else { return nil }
        return .bezier(min(1, max(0, a)), min(10, max(-10, b)), min(1, max(0, c)), min(10, max(-10, d)))
    }
}

public typealias LoomCurve = LoomAnimationTiming

extension LoomCurve {
    public static func timed(_ timing: LoomTiming, duration: Double, delay: Double) -> LoomCurve {
        switch timing {
        case let .named(n): return LoomCurve(kind: .timing(n), duration: duration, delay: delay)
        case let .bezier(a, b, c, d): return LoomCurve(kind: .bezier(a, b, c, d), duration: duration, delay: delay)
        }
    }

    private static func spread(_ arguments: LoomRecord) -> LoomRecord {
        for key in ["curve", "value"] {
            guard case let .record(call)? = arguments[key] else { continue }
            var rest = arguments
            rest[key] = nil
            return spread(call.merging(rest))
        }
        return arguments
    }

    public static func parse(_ v: Value) -> (Double, LoomCurve?) {
        switch v {
        case .list:
            guard let t = LoomTiming.parse(v) else { return (0, nil) }
            return (0.25, timed(t, duration: 0.25, delay: 0))
        case let .string(name):
            switch name {
            case "spring", "smooth": let c = spring(response: 0.5, bounce: 0); return (c.duration, c)
            case "bouncy": let c = spring(response: 0.5, bounce: 0.3); return (c.duration, c)
            case "snappy": let c = spring(response: 0.3, bounce: 0.15); return (c.duration, c)
            case "interactive": let c = spring(response: 0.15, bounce: 0); return (c.duration, c)
            default:
                if Preset(rawValue: name) != nil { return (0.25, LoomCurve(kind: .timing(name), duration: 0.25, delay: 0)) }
                if let t = LoomTiming.parseCubicBezier(name) { return (0.25, timed(t, duration: 0.25, delay: 0)) }
                return (Double(name) ?? 0, nil)
            }
        case let .record(given):
            let r = spread(given)
            let delay = max(0, r["delay"]?.asDouble ?? 0)
            if let response = r["spring"]?.asDouble ?? r["response"]?.asDouble {
                var c = spring(response: response, bounce: r["bounce"]?.asDouble ?? 0, delay: delay)
                if let duration = r["duration"]?.asDouble {
                    let given = r["springDuration"]?.asDouble
                    guard duration.isFinite, duration > 0, given.map({ $0.isFinite && $0 > 0 }) ?? true else { return (0, nil) }
                    if case let .spring(mass, stiffness, damping, _) = c.kind {
                        c.kind = .spring(mass: mass, stiffness: stiffness, damping: damping, springDuration: given.map { min(10, max(0.001, $0)) } ?? c.duration)
                    }
                    c.duration = min(10, duration)
                }
                return (c.duration, c)
            }
            if let stiffness = r["stiffness"]?.asDouble {
                let mass = min(maximumMass, max(0.01, r["mass"]?.asDouble ?? 1))
                let k = max(0.01, stiffness)
                let damping = max(0, r["damping"]?.asDouble ?? 2 * sqrt(k * mass))
                if let springDuration = r["springDuration"]?.asDouble, let duration = r["duration"]?.asDouble {
                    guard springDuration.isFinite, duration.isFinite, springDuration > 0, duration > 0 else { return (0, nil) }
                    let playback = min(10, max(0.001, duration))
                    let curve = LoomCurve(kind: .spring(mass: mass, stiffness: k, damping: damping,
                                                            springDuration: min(10, max(0.001, springDuration))),
                                          duration: playback, delay: delay)
                    return (playback, curve)
                }
                let d = settling(mass: mass, stiffness: k, damping: damping)
                return (d, LoomCurve(kind: .spring(mass: mass, stiffness: k, damping: damping), duration: d, delay: delay))
            }
            let first = r["value"] ?? r["_0"]
            let durationValue = r["duration"]?.asDouble ?? first?.asDouble
            let duration = durationValue.map { max(0, min(10, $0)) }
            let curveValue = r["curve"] ?? (first?.asDouble == nil ? first : nil) ?? r["case"]
            if let name = curveValue?.asString {
                let preset: LoomCurve?
                switch name {
                case "spring", "smooth": preset = spring(response: 0.5, bounce: r["bounce"]?.asDouble ?? 0, delay: delay)
                case "bouncy": preset = spring(response: 0.5, bounce: 0.3, delay: delay)
                case "snappy": preset = spring(response: 0.3, bounce: 0.15, delay: delay)
                case "interactive": preset = spring(response: 0.15, bounce: 0, delay: delay)
                default: preset = nil
                }
                if var preset {
                    if let duration {
                        guard duration > 0 else { return (0, nil) }
                        if case let .spring(mass, stiffness, damping, _) = preset.kind {
                            preset.kind = .spring(mass: mass, stiffness: stiffness, damping: damping, springDuration: preset.duration)
                        }
                        preset.duration = duration
                    }
                    return (preset.duration, preset)
                }
            }
            let timedDuration = duration ?? 0.25
            return (timedDuration, timed(LoomTiming.parse(curveValue) ?? .named("default"), duration: timedDuration, delay: delay))
        default:
            return (v.asDouble ?? (v.isTruthy ? 0.25 : 0), nil)
        }
    }
}

public struct LoomKeyframeEvent: Hashable {
    public var at: Double
    public var name: String
    public var arguments: [Value]

    public init(at: Double, name: String, arguments: [Value] = []) {
        self.at = at
        self.name = name
        self.arguments = arguments
    }
}

public struct LoomKeyframeTimeline: Hashable {
    public var since: Double
    public var from: Double
    public var to: Double
    public var duration: Double
    public var curve: LoomTiming

    public init(since: Double, from: Double, to: Double, duration: Double, curve: LoomTiming) {
        self.since = since
        self.from = from
        self.to = to
        self.duration = duration
        self.curve = curve
    }

    static func parse(_ v: Value?) -> LoomKeyframeTimeline? {
        guard case let .record(r)? = v, let since = r["since"]?.asDouble, since.isFinite, since > 0,
              let duration = r["duration"]?.asDouble, duration.isFinite, duration > 0 else { return nil }
        let from = r["from"]?.asDouble ?? 0, to = r["to"]?.asDouble ?? duration
        guard from.isFinite, to.isFinite, to > from else { return nil }
        return LoomKeyframeTimeline(since: since, from: from, to: to, duration: min(duration, 3600), curve: LoomTiming.parse(r["curve"]) ?? .named("linear"))
    }
}

enum LoomKeyframeFall {
    static func number(_ r: LoomRecord, _ name: String, _ fallback: Double) -> Double {
        guard let v = r[name]?.asDouble, v.isFinite else { return fallback }
        return v
    }

    static func grid(_ from: Double, _ to: Double, _ step: Double, limit: Int = LoomKeyframes.maxFrames) -> [Double] {
        guard from.isFinite, to.isFinite, step.isFinite, step > 0, limit > 0 else { return [] }
        let first = (from / step).rounded(.down)
        let last = (to / step).rounded(.up)
        let raw = last - first - 1
        let cap = Double(limit)
        let count = first.isFinite && last.isFinite && raw > 0 ? (raw >= cap ? limit : Int(raw)) : 0
        var out = [from]
        if out.count < limit {
            let interior = min(count, limit - out.count)
            for i in 0 ..< interior { out.append((first + 1 + Double(i)) * step) }
        }
        if out.count < limit { out.append(to) }
        return out
    }

    static func expand(_ r: LoomRecord) -> LoomRecord {
        guard case let .record(f)? = r["fall"], let spans = f["spans"]?.asList, !spans.isEmpty else { return r }
        let step = max(0.0001, number(f, "step", 0.015))
        let start = number(f, "start", 0), fall = max(0.0001, number(f, "duration", 1))
        let travel = number(f, "travel", 0), limit = number(f, "limit", .infinity), line = number(f, "line", 0)
        let scale = number(f, "scale", 1), enter = max(0.0001, number(f, "enter", 1)), head = number(f, "head", 1), base = number(f, "base", 0)
        let path = (f["path"]?.asList ?? []).compactMap { $0.asDouble }, speed = (f["speed"]?.asList ?? []).compactMap { $0.asDouble }
        let c3 = path.count > 0 ? path[0] : 0, c2 = path.count > 1 ? path[1] : 0
        let s2 = speed.count > 0 ? speed[0] : 0, s1 = speed.count > 1 ? speed[1] : 0
        let above = number(f, "above", 1), firstCopy = number(f, "first", 2), per = max(0.0001, number(f, "per", 1)), most = number(f, "most", 14)
        let glyphs = (f["glyphs"]?.asList ?? []).map { $0.asString ?? "" }
        let tick = max(0.0001, number(f, "tick", 1)), firstTick = number(f, "firstTick", 0), length = max(0.0001, number(f, "length", 1))
        let maxTimes = LoomKeyframes.maxFrames - 3
        var times: [Double] = []
        for span in spans {
            guard times.count < maxTimes else { break }
            guard let pair = span.asList, pair.count == 2,
                  let from = pair[0].asDouble, from.isFinite,
                  let to = pair[1].asDouble, to.isFinite else { continue }
            times += grid(from, to, step, limit: maxTimes - times.count)
        }
        guard !times.isEmpty else { return r }
        var ys: [Double] = [], lengths: [Double] = [], counts: [Double] = [], alphas: [Double] = [], texts: [String] = []
        for t in times {
            let u = (t - start) / fall
            let p = 1 + c3 * (u - 1) * (u - 1) * (u - 1) + c2 * (u - 1) * (u - 1)
            let l = min(max(s2 * (u - 1) * (u - 1) + s1 * (u - 1), 0) * travel / fall * scale, limit)
            let e = line > 0 ? min(max(travel * p / line, 0), 1) : min(max(u, 0) / enter, 1)
            ys.append(travel * (p - 1))
            lengths.append(l)
            counts.append(l > above ? min(firstCopy + (l / per).rounded(.down), most) : 1)
            alphas.append(line > 0 ? e * e : e)
            let rawIndex = (t / tick + 0.0001).rounded(.down) - firstTick
            texts.append(rawIndex >= 0 && rawIndex < Double(glyphs.count) ? glyphs[Int(rawIndex)] : "")
        }
        let moments = times.map { min(1, max(0, $0 / length)) }
        var d: [String: Value] = [:]
        for (key, value) in r where key != "fall" { d[key] = value }
        d["text"] = .list([.string("")] + texts.map { .string($0) } + [.string(""), .string("")])
        d["y"] = .list(([ys[0] + base] + ys.map { $0 + base } + [base, base]).map { .double($0) })
        d["opacity"] = .list(([0] + alphas.map { $0 * head } + [0, 0]).map { .double($0) })
        d["times"] = .list(([0] + moments + [moments[moments.count - 1], 1]).map { .double($0) })
        if case let .record(c)? = r["copies"] {
            var copies: [String: Value] = [:]
            for (key, value) in c { copies[key] = value }
            copies["count"] = .double(max(1, (counts.max() ?? 1) - 1))
            copies["spacing"] = .list(([lengths[0]] + lengths + [0, 0]).map { .double($0) })
            copies["counts"] = .list(([counts[0]] + counts + [0, 0]).map { .double($0) })
            copies["alpha"] = .list(([0] + alphas + [0, 0]).map { .double($0) })
            d["copies"] = .record(LoomRecord(copies))
        }
        return LoomRecord(d)
    }
}

public struct LoomKeyframeCopies: Hashable {
    public var count: Int
    public var spacing: [Double]
    public var counts: [Double]
    public var alpha: [Double]
    public var weights: [[Double]]
    public var color: Value

    static func parse(_ v: Value?) -> LoomKeyframeCopies? {
        guard case let .record(r)? = v, let count = r["count"]?.asDouble, count.isFinite, count >= 2 else { return nil }
        func numbers(_ name: String) -> [Double]? {
            guard let list = r[name]?.asList else { return nil }
            let values = list.prefix(LoomKeyframes.maxFrames).compactMap { $0.asDouble }.filter { $0.isFinite }
            return values.count == list.count ? values : nil
        }
        guard let spacing = numbers("spacing"), let counts = numbers("counts"), let alpha = numbers("alpha"),
              spacing.count == counts.count, counts.count == alpha.count, spacing.count >= 2 else { return nil }
        let weights = (r["weights"]?.asList ?? []).prefix(64).map { ($0.asList ?? []).prefix(64).map { $0.asDouble ?? 0 } }
        return LoomKeyframeCopies(count: Int(min(64, count)), spacing: spacing, counts: counts, alpha: alpha, weights: weights, color: r["color"] ?? .string("secondary"))
    }
}

public struct LoomKeyframes: Hashable {
    public static let tracks = ["opacity", "scale", "rotation", "x", "y", "width", "height", "scaleX", "scaleY", "shadowOpacity", "blur", "strokeStart", "strokeEnd", "lineDashPhase", "reveal", "lineWidth", "startAngle", "cornerRadius", "maskWidth", "maskHeight", "maskRadius", "maskX", "maskY"]
    public static let maskTracks: Set<String> = ["maskWidth", "maskHeight", "maskRadius", "maskX", "maskY"]
    public static let shapeTracks: Set<String> = ["strokeStart", "strokeEnd", "lineDashPhase", "lineWidth"]
    public static let colorTracks = ["background", "foreground"]
    public static let listTracks = ["path", "gradientColors", "gradientStops", "text", "matrix", "maskRect"]
    public static let maxFrames = 512
    public static let options: Set<String> = {
        let named = tracks + colorTracks + listTracks + ["dashPhase", "color"]
        return Set(named + named.map { $0 + "Curve" } + ["maskCurve", "params", "events", "fall", "copies", "timeline", "times", "duration", "delay", "curve", "curves", "repeat", "autoreverse",
                                                       "restart", "since", "phase", "offset", "settle", "sampled", "maskInvert"])
    }()

    public var values: [String: [Double]]
    public var colors: [String: [Value]] = [:]
    public var lists: [String: [Value]] = [:]
    public var params: [String: [Double]] = [:]
    public var events: [LoomKeyframeEvent] = []
    public var restart: Value = .null
    public var since: Double?
    public var globalPhase = false
    public var offset: Double = 0
    public var settle: Double = 0
    public var times: [Double]?
    public var duration: Double
    public var repeatCount: Float
    public var autoreverse: Bool
    public var delay: Double
    public var timing: LoomTiming
    public var curves: [LoomTiming]?
    public var trackCurves: [String: LoomTiming] = [:]
    public var maskContinuous = false
    public var sampled = false
    public var timeline: LoomKeyframeTimeline?
    public var copies: LoomKeyframeCopies?
    public var maskCircular = false
    public var maskInverted = false

    public var curve: String {
        if case let .named(n) = timing { return n }
        return "bezier"
    }

    public var trackCount: Int { values.count + colors.count + lists.count + params.count }

    private static let memoLock = NSLock()
    private static var memo: (Value, LoomKeyframes?)?

    public static func parse(_ v: Value) -> LoomKeyframes? {
        guard case .record = v else { return nil }
        memoLock.lock()
        if let memo, memo.0 == v {
            memoLock.unlock()
            return memo.1
        }
        memoLock.unlock()
        let parsed = parseRecord(v)
        memoLock.lock()
        memo = (v, parsed)
        memoLock.unlock()
        return parsed
    }

    private static func parseRecord(_ v: Value) -> LoomKeyframes? {
        guard case let .record(given) = v else { return nil }
        let r = LoomKeyframeFall.expand(given)
        var values: [String: [Double]] = [:]
        var count = 0
        for track in tracks {
            guard let list = (r[track] ?? (track == "lineDashPhase" ? r["dashPhase"] : nil))?.asList else { continue }
            let numbers = list.prefix(maxFrames).compactMap { $0.asDouble }
            if numbers.count >= 2 {
                values[track] = numbers
                if numbers.count > count { count = numbers.count }
            }
        }
        var colors: [String: [Value]] = [:]
        for track in colorTracks {
            guard let list = (r[track] ?? (track == "foreground" ? r["color"] : nil))?.asList else { continue }
            let items = list.prefix(maxFrames).filter { $0.asString != nil }
            if items.count >= 2 {
                colors[track] = items
                if items.count > count { count = items.count }
            }
        }
        var lists: [String: [Value]] = [:]
        for track in listTracks {
            guard let list = r[track]?.asList else { continue }
            let items = list.prefix(maxFrames).filter { LoomKeyframes.isFrame($0, of: track) }
            if items.count >= 2 {
                lists[track] = items
                if items.count > count { count = items.count }
            }
        }
        var params: [String: [Double]] = [:]
        if case let .record(fields)? = r["params"] {
            for (name, value) in fields {
                let numbers = (value.asList ?? []).prefix(maxFrames).compactMap { $0.asDouble }.filter { $0.isFinite }
                if numbers.count >= 2 {
                    params[name] = numbers
                    if numbers.count > count { count = numbers.count }
                }
            }
        }
        let events: [LoomKeyframeEvent] = (r["events"]?.asList ?? []).prefix(maxFrames).compactMap { item in
            guard case let .record(e) = item, let name = e["name"]?.asString else { return nil }
            return LoomKeyframeEvent(at: min(1, max(0, e["at"]?.asDouble ?? 0)), name: name, arguments: e["args"]?.asList ?? e["arguments"]?.asList ?? [])
        }.sorted { $0.at < $1.at }
        let timeline = LoomKeyframeTimeline.parse(r["timeline"])
        guard count > 0 || !events.isEmpty || timeline != nil else { return nil }
        var times: [Double]?
        if let t = r["times"]?.asList?.compactMap({ $0.asDouble }), t.count == count {
            times = t.map { min(1, max(0, $0)) }
        }
        var repeatCount: Float = 0
        switch r["repeat"] {
        case let .bool(b)?: repeatCount = b ? .infinity : 0
        case let x?: repeatCount = Float(max(0, min(1_000_000, x.asDouble ?? 0)))
        case nil: break
        }
        var curves: [LoomTiming]?
        if let list = r["curves"]?.asList, !list.isEmpty {
            curves = list.prefix(maxFrames).map { LoomTiming.parse($0) ?? .named("linear") }
        }
        var k = LoomKeyframes(values: values, times: times, duration: max(0.01, min(60, r["duration"]?.asDouble ?? 1)), repeatCount: repeatCount, autoreverse: r["autoreverse"]?.isTruthy ?? false, delay: max(0, r["delay"]?.asDouble ?? 0), timing: LoomTiming.parse(r["curve"]) ?? .named("linear"), curves: curves)
        k.colors = colors
        k.lists = lists
        k.params = params
        k.events = events
        func addTrackCurve(_ track: String) {
            let named = track == "lineDashPhase" && r["lineDashPhaseCurve"] == nil ? "dashPhaseCurve" : (track == "foreground" && r["foregroundCurve"] == nil ? "colorCurve" : track + "Curve")
            if let raw = r[named], let timing = LoomTiming.parse(raw) { k.trackCurves[track] = timing }
        }
        for track in values.keys { addTrackCurve(track) }
        for track in colors.keys { addTrackCurve(track) }
        for track in lists.keys { addTrackCurve(track) }
        k.restart = r["restart"] ?? .null
        k.maskContinuous = r["maskCurve"]?.asString == "continuous"
        k.sampled = r["sampled"]?.isTruthy ?? false
        k.timeline = timeline
        k.copies = LoomKeyframeCopies.parse(r["copies"])
        k.maskCircular = r["maskCurve"]?.asString == "circular"
        k.maskInverted = r["maskInvert"]?.isTruthy ?? false
        if let since = r["since"]?.asDouble, since.isFinite, since > 0 { k.since = since }
        k.globalPhase = k.since == nil && r["phase"]?.asString == "global"
        if let offset = r["offset"]?.asDouble, offset.isFinite, offset > 0 { k.offset = min(offset, 3600) }
        if let settle = r["settle"]?.asDouble, settle.isFinite, settle > 0 { k.settle = min(settle, 60) }
        return k
    }

    static func isFrame(_ v: Value, of track: String) -> Bool {
        switch track {
        case "path", "text": return v.asString != nil
        case "matrix":
            guard let numbers = v.asList, numbers.count == 6 || numbers.count == 16 else { return false }
            return numbers.allSatisfy { $0.asDouble?.isFinite == true }
        case "maskRect":
            guard let numbers = v.asList, numbers.count == 4 else { return false }
            return numbers.allSatisfy { $0.asDouble?.isFinite == true }
        default: return v.asList != nil
        }
    }

    public init(values: [String: [Double]], times: [Double]? = nil, duration: Double, repeatCount: Float = 0, autoreverse: Bool = false, delay: Double = 0, timing: LoomTiming = .named("linear"), curves: [LoomTiming]? = nil) {
        self.values = values
        self.times = times
        self.duration = duration
        self.repeatCount = repeatCount
        self.autoreverse = autoreverse
        self.delay = delay
        self.timing = timing
        self.curves = curves
    }
}

public struct LoomTimingCurve {
    let x1: Double, y1: Double, x2: Double, y2: Double

    public init(_ timing: LoomTiming) {
        switch timing {
        case let .bezier(a, b, c, d): (x1, y1, x2, y2) = (a, b, c, d)
        case let .named(name): (x1, y1, x2, y2) = (LoomCurve.Preset(rawValue: name) ?? .linear).controlPoints
        }
    }

    public func value(at progress: Double) -> Double {
        let x = min(1, max(0, progress))
        if x == 0 || x == 1 || (x1 == y1 && x2 == y2) { return x }
        return LoomCurve.bezier(x1, y1, x2, y2, x)
    }
}

public struct LoomSpringCurve: Hashable {
    public let omega: Double
    public let damping: Double

    public init(omega: Double, damping: Double) {
        self.omega = omega.isFinite ? max(0, omega) : 0
        self.damping = damping.isFinite ? max(0, damping) : 1
    }

    public func remaining(at time: Double) -> Double {
        guard time.isFinite else { return 0 }
        if damping < 1 {
            let dampedOmega = omega * (1 - damping * damping).squareRoot()
            guard dampedOmega > 0 else { return 1 }
            return exp(-damping * omega * time) * (cos(dampedOmega * time) + damping * omega / dampedOmega * sin(dampedOmega * time))
        }
        return (1 + omega * time) * exp(-omega * time)
    }

    public func impulse(at time: Double) -> Double {
        guard damping < 1, time.isFinite else { return 0 }
        let dampedOmega = omega * (1 - damping * damping).squareRoot()
        guard dampedOmega > 0 else { return 0 }
        let peak = atan(dampedOmega / (damping * omega)) / dampedOmega
        let scale = sin(dampedOmega * peak)
        guard scale != 0 else { return 0 }
        return exp(-damping * omega * (time - peak)) * sin(dampedOmega * time) / scale
    }

    public func settlingTime(distance: Double, tolerance: Double, rate: Double = 120, limit: Double = 2) -> Double {
        guard distance.isFinite, tolerance.isFinite, rate.isFinite, limit.isFinite, rate > 0, limit > 0 else { return 0 }
        let distance = abs(distance)
        guard distance > tolerance else { return 0 }
        let step = 1 / max(1, min(1000, rate))
        let limit = min(limit, 60)
        var time = limit
        while time > 0, distance * abs(remaining(at: time)) <= tolerance {
            time -= step
        }
        return min(limit, max(0, time + step))
    }
}
