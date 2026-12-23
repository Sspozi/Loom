import Foundation
import LoomGeometry

public struct LoomRowMotionPlan {
    public var slides = false
    public var resizes = false
    public var fadeIn: Set<AnyHashable> = []
    public var fadeOut: Set<AnyHashable> = []
    public var enterOffset: [AnyHashable: CGFloat] = [:]
    public var follows = false
    public var anchor: AnyHashable?
    public var clips: Set<AnyHashable> = []

    public init(slides: Bool = false, resizes: Bool = false, fadeIn: Set<AnyHashable> = [], fadeOut: Set<AnyHashable> = [], enterOffset: [AnyHashable: CGFloat] = [:], follows: Bool = false, anchor: AnyHashable? = nil, clips: Set<AnyHashable> = []) {
        self.slides = slides
        self.resizes = resizes
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
        self.enterOffset = enterOffset
        self.follows = follows
        self.anchor = anchor
        self.clips = clips
    }

    public mutating func merge(_ other: LoomRowMotionPlan) {
        slides = slides || other.slides
        follows = follows || other.follows
        anchor = anchor ?? other.anchor
        resizes = resizes || other.resizes
        fadeIn.formUnion(other.fadeIn)
        fadeOut.formUnion(other.fadeOut)
        enterOffset.merge(other.enterOffset) { _, new in new }
        clips.formUnion(other.clips)
    }

    public var isEmpty: Bool {
        !slides && !resizes && fadeIn.isEmpty && fadeOut.isEmpty && enterOffset.isEmpty
    }
}

extension LoomRowMotionPlan {
    package var transition: Int { (slides ? 1 : 0) | (resizes ? 2 : 0) }
}

public struct LoomRowMotionPolicy {
    public let duration: Double
    public let curveName: String
    public let resizeTolerance: CGFloat
    public let entryDirectives: [Int]
    public let clippingDirectives: [Bool]

    public init(document: Document?) {
        duration = document?.meta["duration"]?.asDouble ?? 0.2
        curveName = Self.curveName(document?.meta["curve"]?.asString ?? "easeOut")
        resizeTolerance = CGFloat(document?.meta["resizeTolerance"]?.asDouble ?? 0.5)
        let entry = document?.state.first { $0.name == "entryDirectives" }?.initial.asList?.compactMap(\.asInt) ?? []
        entryDirectives = entry.count == 128 ? entry : [Int](repeating: 0, count: 128)
        let clipping = document?.state.first { $0.name == "clippingDirectives" }?.initial.asList?.map(\.isTruthy) ?? []
        clippingDirectives = clipping.count == 32 ? clipping : [Bool](repeating: false, count: 32)
    }

    private static func curveName(_ name: String) -> String {
        switch name {
        case "linear", "easeIn", "easeOut", "easeInEaseOut": return name
        case "easeInOut": return "easeInEaseOut"
        default: return "default"
        }
    }

    package func entry(of id: AnyHashable, in plan: LoomRowMotionPlan, captured: Bool, hosted: Bool) -> LoomRowEntry {
        let fadesIn = plan.fadeIn.contains(id)
        let facts = plan.transition | (captured ? 4 : 0) | (plan.enterOffset[id] != nil ? 8 : 0) | (hosted ? 16 : 0)
            | (fadesIn ? 32 : 0) | (fadesIn && plan.fadeOut.contains(id) ? 64 : 0)
        return LoomRowEntry(rawValue: entryDirectives[facts])
    }

    package func clips(_ id: AnyHashable, in plan: LoomRowMotionPlan, wasClipping: Bool, hosted: Bool) -> Bool {
        clippingDirectives[3 | (hosted ? 4 : 0) | (wasClipping ? 8 : 0) | (plan.clips.contains(id) ? 16 : 0)]
    }

    package func reshapes(_ old: CGRect, to new: CGRect) -> Bool {
        abs(old.height - new.height) > resizeTolerance || abs(old.width - new.width) > resizeTolerance
    }
}

package struct LoomRowEntry: OptionSet {
    package let rawValue: Int

    package init(rawValue: Int) { self.rawValue = rawValue }

    package static let stays = LoomRowEntry(rawValue: 1)
    package static let enters = LoomRowEntry(rawValue: 2)
    package static let fades = LoomRowEntry(rawValue: 4)

    package func start(captured: CGRect?, target: CGRect, offset: CGFloat?, down: CGFloat) -> CGRect? {
        if contains(.stays) { return captured }
        guard contains(.enters), let offset else { return nil }
        return target.offsetBy(dx: 0, dy: offset * down)
    }
}

package struct LoomRowKeepMargin {
    private var current: (original: CGFloat, raised: CGFloat)?
    private var generation = 0

    package init() {}

    package mutating func raise(_ keep: CGFloat, to height: CGFloat) -> CGFloat? {
        generation &+= 1
        guard keep < height else { return nil }
        let original = current.flatMap { $0.raised == keep ? $0.original : nil } ?? keep
        current = (original, height)
        return height
    }

    package mutating func scheduleRestore() -> Int? {
        guard current != nil else { return nil }
        generation &+= 1
        return generation
    }

    package mutating func finish(_ restore: Int, keep: CGFloat?) -> CGFloat? {
        guard restore == generation, let current else { return nil }
        self.current = nil
        return keep == current.raised ? current.original : nil
    }
}
