import Foundation
import LoomCore

public struct LoomPageMetrics: Equatable {
    public var keepLeft: CGFloat
    public var keepIn: Bool
    public var insetLeft: CGFloat
    public var fullSlide: Bool
    public var opaque: Bool

    public init(keepLeft: CGFloat = 0, keepIn: Bool = false, insetLeft: CGFloat = 0, fullSlide: Bool = false, opaque: Bool = true) {
        self.keepLeft = keepLeft
        self.keepIn = keepIn
        self.insetLeft = insetLeft
        self.fullSlide = fullSlide
        self.opaque = opaque
    }

    public func keptLeft(in width: CGFloat) -> CGFloat {
        NavigationLayout.evaluate("anchor", [.double(width), .double(keepLeft)]).dimension("x")
    }
}

public struct LoomStageGeometry: Equatable {
    public var width: CGFloat
    public var exitX: CGFloat
    public var slotLeading: CGFloat
    public var slotTrailing: CGFloat

    public init(width: CGFloat, exitX: CGFloat? = nil, slotLeading: CGFloat = 0, slotTrailing: CGFloat = 0) {
        self.width = width
        self.exitX = exitX ?? width
        self.slotLeading = slotLeading
        self.slotTrailing = slotTrailing
    }

    private var layout: LoomRecord {
        NavigationLayout.evaluate("stage", [.double(width), .double(slotLeading), .double(slotTrailing)])
    }

    public var slotWidth: CGFloat { layout.dimension("slot") }

    public func scaled(_ base: TimeInterval) -> TimeInterval {
        base * Double(layout.dimension("durationScale"))
    }
}

struct LoomTransitionStaging: Equatable {
    enum Page { case incoming, outgoing }

    struct Fade: Equatable {
        let page: Page
        let opacity: Float
        let duration: TimeInterval
    }

    let incomingBackdrop: Float?
    let outgoingBackdrop: Float?
    let fade: Fade
    private let isPush: Bool

    init(isPush: Bool, interactive: Bool, duration: TimeInterval) {
        self.isPush = isPush
        incomingBackdrop = interactive ? nil : isPush ? 0 : 1
        outgoingBackdrop = interactive ? nil : 1
        fade = Fade(page: isPush ? .incoming : .outgoing, opacity: isPush ? 1 : 0, duration: duration / 3)
    }

    func parksBeforeAttach(isAttached: Bool) -> Bool { isPush && !isAttached }
}

struct LoomPageFrameChange: Equatable {
    enum Step: Equatable {
        case keep
        case place
        case animate
    }

    let slidesFrom: CGFloat?
    let growsFrom: CGRect?

    static func step(from current: CGRect, to target: CGRect, animated: Bool, hasLayer: Bool) -> Step {
        guard current != target else { return .keep }
        return animated && hasLayer ? .animate : .place
    }

    init(shownY: CGFloat, shownBounds: CGRect, placedY: CGFloat, placedBounds: CGRect) {
        slidesFrom = shownY == placedY ? nil : shownY
        growsFrom = shownBounds.size == placedBounds.size ? nil : shownBounds
    }
}

public struct LoomTransitionPlan: Equatable {
    public var incomingFrom: CGFloat
    public var incomingTo: CGFloat
    public var outgoingFrom: CGFloat
    public var outgoingTo: CGFloat

    public init(incomingFrom: CGFloat, incomingTo: CGFloat, outgoingFrom: CGFloat, outgoingTo: CGFloat) {
        self.incomingFrom = incomingFrom
        self.incomingTo = incomingTo
        self.outgoingFrom = outgoingFrom
        self.outgoingTo = outgoingTo
    }

    init(isPush: Bool, geometry: LoomStageGeometry, incoming: LoomPageMetrics, outgoing: LoomPageMetrics, outgoingX: CGFloat, interactiveX: CGFloat?, shift: CGFloat?) {
        let plan = NavigationLayout.evaluate("transition", [.bool(isPush), .double(geometry.width), .double(geometry.exitX),
            .double(geometry.slotWidth), .double(incoming.keepLeft), .double(outgoing.keepLeft), .double(incoming.insetLeft),
            .double(outgoingX), interactiveX.map { .double($0) } ?? .null, .bool(isPush ? incoming.fullSlide : outgoing.fullSlide),
            shift.map { .double($0) } ?? .null])
        incomingFrom = plan.dimension("start")
        incomingTo = plan.dimension("end")
        outgoingFrom = plan.dimension("origin")
        outgoingTo = plan.dimension("target")
    }
}

struct LoomSwipeBackPlan {
    struct Frame: Equatable {
        let activeX: CGFloat
        let previousX: CGFloat
        let activeOpacity: Float
        let travelled: CGFloat
    }

    let activeRestX: CGFloat
    let coversPrevious: Bool
    var previousRestX: CGFloat { previousStart + previousInset }
    private let width: CGFloat
    private let previousStart: CGFloat
    private let previousInset: CGFloat
    private let fullSlide: Bool

    init(geometry: LoomStageGeometry, active: LoomPageMetrics, previous: LoomPageMetrics, shift: CGFloat?) {
        let keptLeft = active.keptLeft(in: geometry.width)
        width = geometry.width
        fullSlide = active.fullSlide
        previousInset = previous.insetLeft
        activeRestX = keptLeft + active.insetLeft
        coversPrevious = keptLeft == 0
        previousStart = keptLeft > 0 ? 0 : NavigationLayout.retreat(width: geometry.slotWidth, fullSlide: active.fullSlide, shift: shift)
    }

    func frame(at delta: CGFloat) -> Frame {
        let swipe = NavigationLayout.swipePosition(delta: delta, width: width, activeX: activeRestX, previousX: previousStart, fullSlide: fullSlide)
        return Frame(activeX: swipe.position, previousX: swipe.previous + previousInset, activeOpacity: swipe.opacity,
                     travelled: swipe.position - activeRestX)
    }
}
