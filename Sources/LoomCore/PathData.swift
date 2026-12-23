import Foundation

public protocol LoomPathSink: AnyObject {
    func pathMove(_ point: CGPoint)
    func pathLine(_ point: CGPoint)
    func pathCurve(_ point: CGPoint, control1: CGPoint, control2: CGPoint)
    func pathQuad(_ point: CGPoint, control: CGPoint)
    func pathClose()
}

public enum LoomPathData {
    public static func parse(_ data: String, into path: LoomPathSink) -> Bool {
        guard data.utf8.count <= 64 << 10 else { return false }
        var scanner = SVGPathScanner(Array(data.utf8))
        var isEmpty = true
        var command: UInt8 = 0
        var point = CGPoint.zero
        var start = CGPoint.zero
        var cubicControl: CGPoint?
        var quadControl: CGPoint?
        var closed = false
        while scanner.skipSeparators() {
            if let letter = scanner.command() {
                command = letter
            } else if command == 0 || command == UInt8(ascii: "Z") || command == UInt8(ascii: "z") {
                return false
            }
            let relative = command >= UInt8(ascii: "a")
            let kind = relative ? command - 32 : command
            func pair() -> CGPoint? {
                guard let x = scanner.number(), let y = scanner.number() else { return nil }
                return relative ? CGPoint(x: point.x + x, y: point.y + y) : CGPoint(x: x, y: y)
            }
            if kind == UInt8(ascii: "M") {
                guard let p = pair() else { return false }
                path.pathMove(p)
                isEmpty = false
                point = p
                start = p
                closed = false
                cubicControl = nil
                quadControl = nil
                command = relative ? UInt8(ascii: "l") : UInt8(ascii: "L")
                continue
            }
            if kind == UInt8(ascii: "Z") {
                guard !isEmpty else { return false }
                path.pathClose()
                point = start
                closed = true
                cubicControl = nil
                quadControl = nil
                continue
            }
            guard !isEmpty else { return false }
            if closed {
                path.pathMove(point)
                closed = false
            }
            var nextCubic: CGPoint?
            var nextQuad: CGPoint?
            switch kind {
            case UInt8(ascii: "L"):
                guard let p = pair() else { return false }
                path.pathLine(p)
                point = p
            case UInt8(ascii: "H"):
                guard let x = scanner.number() else { return false }
                point = CGPoint(x: relative ? point.x + x : x, y: point.y)
                path.pathLine(point)
            case UInt8(ascii: "V"):
                guard let y = scanner.number() else { return false }
                point = CGPoint(x: point.x, y: relative ? point.y + y : y)
                path.pathLine(point)
            case UInt8(ascii: "C"):
                guard let c1 = pair(), let c2 = pair(), let p = pair() else { return false }
                path.pathCurve(p, control1: c1, control2: c2)
                point = p
                nextCubic = c2
            case UInt8(ascii: "S"):
                let c1 = cubicControl.map { CGPoint(x: 2 * point.x - $0.x, y: 2 * point.y - $0.y) } ?? point
                guard let c2 = pair(), let p = pair() else { return false }
                path.pathCurve(p, control1: c1, control2: c2)
                point = p
                nextCubic = c2
            case UInt8(ascii: "Q"):
                guard let c = pair(), let p = pair() else { return false }
                path.pathQuad(p, control: c)
                point = p
                nextQuad = c
            case UInt8(ascii: "T"):
                let c = quadControl.map { CGPoint(x: 2 * point.x - $0.x, y: 2 * point.y - $0.y) } ?? point
                guard let p = pair() else { return false }
                path.pathQuad(p, control: c)
                point = p
                nextQuad = c
            case UInt8(ascii: "A"):
                guard let rx = scanner.number(), let ry = scanner.number(), let rotation = scanner.number(),
                      let large = scanner.flag(), let sweep = scanner.flag(), let p = pair() else { return false }
                addArc(to: path, from: point, radii: CGSize(width: rx, height: ry), rotation: rotation, large: large, sweep: sweep, end: p)
                point = p
            default:
                return false
            }
            cubicControl = nextCubic
            quadControl = nextQuad
        }
        return !isEmpty
    }

    private static func addArc(to path: LoomPathSink, from p0: CGPoint, radii: CGSize, rotation: CGFloat, large: Bool, sweep: Bool, end p1: CGPoint) {
        guard p0 != p1 else { return }
        var rx = abs(radii.width), ry = abs(radii.height)
        guard rx > 0, ry > 0 else {
            path.pathLine(p1)
            return
        }
        let phi = rotation * .pi / 180
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy
        let y1 = -sinPhi * dx + cosPhi * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 {
            let k = lambda.squareRoot()
            rx *= k
            ry *= k
        }
        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var coefficient = denominator > 0 ? max(0, numerator / denominator).squareRoot() : 0
        if large == sweep { coefficient = -coefficient }
        let cx1 = coefficient * rx * y1 / ry
        let cy1 = -coefficient * ry * x1 / rx
        let cx = cosPhi * cx1 - sinPhi * cy1 + (p0.x + p1.x) / 2
        let cy = sinPhi * cx1 + cosPhi * cy1 + (p0.y + p1.y) / 2
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let ux = (x1 - cx1) / rx, uy = (y1 - cy1) / ry
        let vx = (-x1 - cx1) / rx, vy = (-y1 - cy1) / ry
        let theta = angle(1, 0, ux, uy)
        var delta = angle(ux, uy, vx, vy)
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }
        guard delta.isFinite else {
            path.pathLine(p1)
            return
        }
        let segments = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / CGFloat(segments)
        let t = 4 / 3 * tan(step / 4)
        func map(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: cx + rx * cosPhi * x - ry * sinPhi * y, y: cy + rx * sinPhi * x + ry * cosPhi * y)
        }
        for index in 0..<segments {
            let a1 = theta + CGFloat(index) * step
            let a2 = a1 + step
            let c1 = map(cos(a1) - t * sin(a1), sin(a1) + t * cos(a1))
            let c2 = map(cos(a2) + t * sin(a2), sin(a2) - t * cos(a2))
            let to = index == segments - 1 ? p1 : map(cos(a2), sin(a2))
            path.pathCurve(to, control1: c1, control2: c2)
        }
    }
}

private struct SVGPathScanner {
    private let bytes: [UInt8]
    private var index = 0

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    private static func isSeparator(_ c: UInt8) -> Bool {
        c == UInt8(ascii: " ") || c == UInt8(ascii: ",") || c == UInt8(ascii: "\n") || c == UInt8(ascii: "\t") || c == UInt8(ascii: "\r") || c == 0x0C
    }

    private static func isDigit(_ c: UInt8) -> Bool {
        c >= UInt8(ascii: "0") && c <= UInt8(ascii: "9")
    }

    private static let commands = Set("MmLlHhVvCcSsQqTtAaZz".utf8)

    mutating func skipSeparators() -> Bool {
        while index < bytes.count, Self.isSeparator(bytes[index]) { index += 1 }
        return index < bytes.count
    }

    mutating func command() -> UInt8? {
        guard index < bytes.count, Self.commands.contains(bytes[index]) else { return nil }
        index += 1
        return bytes[index - 1]
    }

    mutating func flag() -> Bool? {
        _ = skipSeparators()
        guard index < bytes.count else { return nil }
        switch bytes[index] {
        case UInt8(ascii: "0"):
            index += 1
            return false
        case UInt8(ascii: "1"):
            index += 1
            return true
        default:
            return nil
        }
    }

    mutating func number() -> CGFloat? {
        _ = skipSeparators()
        let begin = index
        if index < bytes.count, bytes[index] == UInt8(ascii: "-") || bytes[index] == UInt8(ascii: "+") { index += 1 }
        var digits = 0
        while index < bytes.count, Self.isDigit(bytes[index]) {
            index += 1
            digits += 1
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
            index += 1
            while index < bytes.count, Self.isDigit(bytes[index]) {
                index += 1
                digits += 1
            }
        }
        guard digits > 0 else {
            index = begin
            return nil
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
            var exponent = index + 1
            if exponent < bytes.count, bytes[exponent] == UInt8(ascii: "-") || bytes[exponent] == UInt8(ascii: "+") { exponent += 1 }
            if exponent < bytes.count, Self.isDigit(bytes[exponent]) {
                index = exponent
                while index < bytes.count, Self.isDigit(bytes[index]) { index += 1 }
            }
        }
        guard let text = String(bytes: bytes[begin..<index], encoding: .ascii), let value = Double(text),
              value.isFinite, abs(value) <= 1e9 else { return nil }
        return CGFloat(value)
    }
}
