import LoomCore

struct ViewClock {
    private var speed: Double
    private var offset: Double
    private var delay: Double
    private var local: Double
    private var anchor: Double
    private var hold: Double

    init(_ style: ElementStyle, at time: Double) {
        (speed, offset, delay) = Self.settings(style)
        (local, anchor, hold) = (time, time, delay)
    }

    func time(at time: Double) -> Double {
        let passed = time - anchor
        return local + (passed <= 0 ? passed : max(0, passed - hold)) * speed
    }

    mutating func follow(_ style: ElementStyle, at time: Double) {
        let (speed, offset, delay) = Self.settings(style)
        guard speed != self.speed || offset != self.offset || delay != self.delay else { return }
        local = self.time(at: time) + offset - self.offset
        hold = delay == self.delay ? max(0, hold - max(0, time - anchor)) : delay
        anchor = time
        (self.speed, self.offset, self.delay) = (speed, offset, delay)
    }

    static func stands(_ style: ElementStyle) -> Bool { style.speed <= 0 }

    private static func settings(_ style: ElementStyle) -> (Double, Double, Double) {
        (min(100, max(0, Double(style.speed))), Double(style.timeOffset), max(0, Double(style.beginTime)))
    }
}
