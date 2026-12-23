import Foundation

struct ReorderDrag {
    enum Phase {
        case waiting
        case dragging
        case landing
    }

    static let gridSlop: CGFloat = 4
    static let holdSlop: CGFloat = 2

    let from: Int
    let range: ClosedRange<Int>
    let rowTop: CGFloat
    let rowBottom: CGFloat
    let horizontal: Bool
    let grid: Bool
    let lazy: Bool
    let hold: Bool
    private(set) var phase = Phase.waiting
    private(set) var hole: Int
    private(set) var down: CGPoint
    private(set) var pointer: CGPoint
    private(set) var origin: CGPoint = .zero
    private var followed = false

    init(from: Int, range: ClosedRange<Int>, down: CGPoint, row: CGRect, horizontal: Bool, hold: Bool, grid: Bool, lazy: Bool) {
        self.from = from
        self.range = range
        self.horizontal = horizontal
        self.hold = hold
        self.grid = grid
        self.lazy = lazy
        rowTop = horizontal ? row.minX : row.minY
        rowBottom = horizontal ? row.maxX : row.maxY
        hole = from
        pointer = down
        self.down = down
    }

    var isActive: Bool { phase != .waiting }
    var isLanding: Bool { phase == .landing }
    var hasMoved: Bool { hole != from }

    mutating func startsLift(at point: CGPoint) -> Bool {
        if hold {
            pointer = point
            return false
        }
        if grid { return hypot(point.x - down.x, point.y - down.y) > Self.gridSlop }
        let main = horizontal ? point.x : point.y
        return main < rowTop || main >= rowBottom
    }

    mutating func finishHold() -> Bool {
        guard abs(pointer.x - down.x) <= Self.holdSlop, abs(pointer.y - down.y) <= Self.holdSlop else { return false }
        down = pointer
        return true
    }

    mutating func lift(at origin: CGPoint) {
        self.origin = origin
        phase = .dragging
    }

    mutating func land() { phase = .landing }

    mutating func moveHole(to index: Int) { hole = index }

    func position(at point: CGPoint, from current: CGPoint, contentStart: CGFloat?) -> CGPoint {
        if grid { return CGPoint(x: (origin.x + point.x - down.x).rounded(), y: (origin.y + point.y - down.y).rounded()) }
        if horizontal { return CGPoint(x: max(contentStart ?? -.infinity, (rowTop + point.x - down.x).rounded()), y: current.y) }
        return CGPoint(x: current.x, y: max(contentStart ?? 0, (rowTop + point.y - down.y).rounded()))
    }

    mutating func springsToPointer() -> Bool {
        defer { followed = true }
        return !followed && !grid && !(horizontal && hold)
    }

    func autoscroll(at point: CGPoint, in frame: CGRect) -> CGFloat {
        let (main, start, end) = horizontal ? (point.x, frame.minX, frame.maxX) : (point.y, frame.minY, frame.maxY)
        return main < start ? main - start : max(0, main - end)
    }

    func destination(_ index: Int, isMovable: (Int) -> Bool) -> Int {
        let target = min(max(index, range.lowerBound), range.upperBound)
        guard lazy else { return target }
        let step = target < hole ? -1 : 1
        var reached = hole
        while reached != target, isMovable(reached + step) { reached += step }
        return reached
    }
}

struct ReorderLiftShape: Equatable {
    let card: CGRect?
    let radius: CGFloat

    init(slot: CGRect, card frame: CGRect?, cornerRadius: CGFloat) {
        guard let frame else {
            card = nil
            radius = 0
            return
        }
        let inner = frame.offsetBy(dx: -slot.minX, dy: -slot.minY)
        let radius = min(cornerRadius, inner.width / 2, inner.height / 2)
        let coversSlot = inner.minX <= 0 && inner.maxX >= slot.width && inner.minY <= -radius && inner.maxY >= slot.height + radius
        card = coversSlot ? nil : inner
        self.radius = radius
    }
}

enum ReorderMove: CaseIterable {
    case back
    case forward

    var offset: Int { self == .back ? -1 : 1 }

    func title(horizontal: Bool) -> (key: String, fallback: String) {
        switch (self, horizontal) {
        case (.back, true): ("VoiceOver.Common.MoveEarlier", "Move Earlier")
        case (.back, false): ("VoiceOver.Common.MoveUp", "Move Up")
        case (.forward, true): ("VoiceOver.Common.MoveLater", "Move Later")
        case (.forward, false): ("VoiceOver.Common.MoveDown", "Move Down")
        }
    }

    struct Action {
        let name: String
        let offset: Int
    }

    static func actions(from index: Int, in range: ClosedRange<Int>, horizontal: Bool, localize: (String) -> String?) -> [Action] {
        available(from: index, in: range).map { move in
            let title = move.title(horizontal: horizontal)
            let name = localize(title.key) ?? title.key
            return Action(name: name == title.key ? title.fallback : name, offset: move.offset)
        }
    }

    static func available(from index: Int, in range: ClosedRange<Int>) -> [ReorderMove] {
        allCases.filter { destination(from: index, by: $0.offset, in: range) != nil }
    }

    static func destination(from index: Int, by offset: Int, in range: ClosedRange<Int>) -> Int? {
        let target = index + offset
        return range.contains(target) ? target : nil
    }
}
