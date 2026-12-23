import Foundation
import LoomCore
import LoomGeometry

public enum LoomTextPathLayout {
    public static let maxClusters = 2000
    public static let animationKey = "loom.alongPath"
    public static let rotationAnimationKey = "loom.alongPath.rotation"

    public struct PenKey: Hashable {
        public let line: Int
        public let location: Int

        public init(line: Int, location: Int) {
            self.line = line
            self.location = location
        }
    }

    public struct Pen: Equatable {
        public let x: CGFloat
        public let advance: CGFloat
        public let lineStart: CGFloat

        public init(x: CGFloat, advance: CGFloat, lineStart: CGFloat) {
            self.x = x
            self.advance = advance
            self.lineStart = lineStart
        }
    }

    public struct GlyphInput: Equatable {
        public let line: Int
        public let location: Int
        public let frame: CGRect
        public let origin: CGPoint

        public init(line: Int, location: Int, frame: CGRect, origin: CGPoint) {
            self.line = line
            self.location = location
            self.frame = frame
            self.origin = origin
        }
    }

    public struct ClusterLayout: Equatable {
        public let glyphIndex: Int
        public let copy: Int
        public let center: CGPoint
        public let anchorPoint: CGPoint
        public let distance: CGFloat

        public init(glyphIndex: Int, copy: Int, center: CGPoint, anchorPoint: CGPoint, distance: CGFloat) {
            self.glyphIndex = glyphIndex
            self.copy = copy
            self.center = center
            self.anchorPoint = anchorPoint
            self.distance = distance
        }
    }

    public struct ClusterSpec: Equatable {
        public let distance: CGFloat
        public let copy: Int

        public init(distance: CGFloat, copy: Int) {
            self.distance = distance
            self.copy = copy
        }
    }

    public struct StaticPlacement: Equatable {
        public let point: CGPoint
        public let angle: CGFloat

        public init(point: CGPoint, angle: CGFloat) {
            self.point = point
            self.angle = angle
        }
    }

    public struct AnimationPlan: Equatable {
        public let steps: Int
        public let duration: Double
        public let points: [CGPoint]
        public let angles: [Double]
        public let keyTimes: [Double]
        public let timeOffsets: [Double]

        public init(steps: Int, duration: Double, points: [CGPoint], angles: [Double], keyTimes: [Double], timeOffsets: [Double]) {
            self.steps = steps
            self.duration = duration
            self.points = points
            self.angles = angles
            self.keyTimes = keyTimes
            self.timeOffsets = timeOffsets
        }
    }

    public struct PlacementPlan: Equatable {
        public let carried: CGFloat
        public let placements: [StaticPlacement]
        public let animation: AnimationPlan?

        public init(carried: CGFloat, placements: [StaticPlacement], animation: AnimationPlan?) {
            self.carried = carried
            self.placements = placements
            self.animation = animation
        }
    }

    public static func clusterLayouts(lineCount: Int, boxHeight: CGFloat, atlasOrigin: CGPoint, pens: [PenKey: Pen], glyphs: [GlyphInput], centered: Bool, copies: Int, tracking: CGFloat) -> [ClusterLayout] {
        guard copies > 0 else { return [] }
        let lineBox = lineCount == 0 ? 0 : boxHeight / CGFloat(lineCount)
        let ordered = pens.sorted { ($0.value.lineStart + $0.value.x, $0.key.location) < ($1.value.lineStart + $1.value.x, $1.key.location) }
        var rank: [PenKey: Int] = [:]
        rank.reserveCapacity(ordered.count)
        for (k, pen) in ordered.enumerated() { rank[pen.key] = k }
        var result: [ClusterLayout] = []
        result.reserveCapacity(glyphs.count * copies)
        for copy in 0..<copies {
            for (glyphIndex, g) in glyphs.enumerated() {
                let key = PenKey(line: g.line, location: g.location)
                guard let pen = pens[key], g.frame.width > 0, g.frame.height > 0 else { continue }
                let y = centered ? atlasOrigin.y + CGFloat(g.line) * lineBox + lineBox / 2 : atlasOrigin.y + g.origin.y
                let center = CGPoint(x: atlasOrigin.x + g.origin.x + pen.x + pen.advance / 2, y: y)
                let anchorPoint = CGPoint(x: (center.x - g.frame.minX) / g.frame.width, y: (center.y - g.frame.minY) / g.frame.height)
                let distance = pen.lineStart + pen.x + pen.advance / 2 + tracking * (CGFloat(rank[key] ?? 0) + 0.5)
                result.append(ClusterLayout(glyphIndex: glyphIndex, copy: copy, center: center, anchorPoint: anchorPoint, distance: distance))
            }
        }
        return result
    }

    public static func animationSteps(pathLength: CGFloat) -> Int {
        guard pathLength > 0 else { return 8 }
        return max(8, min(4096, Int((pathLength / 2).rounded(.up))))
    }

    public static func wrappedStartOffset(rawOffset: CGFloat, pathLength: CGFloat) -> CGFloat {
        guard pathLength > 0 else { return 0 }
        var start = rawOffset.truncatingRemainder(dividingBy: pathLength)
        if start < 0 { start += pathLength }
        return start == 0 ? 0 : start
    }

    public struct State: Equatable {
        public private(set) var placed: LoomTextPathSpec?
        public private(set) var carried: CGFloat = 0
        public private(set) var animatedFrom: Double?

        public init() {}

        public func travelled(spec: LoomTextPathSpec, now: Double) -> CGFloat? {
            guard placed == spec, spec.speed > 0, let from = animatedFrom else { return nil }
            return carried + CGFloat(now - from) * spec.speed
        }

        public mutating func place(spec: LoomTextPathSpec, bounds: CGRect, animate: Bool, carried incomingCarried: CGFloat, now: @autoclosure () -> Double, clusters: [ClusterSpec]) -> PlacementPlan? {
            guard placed != spec else { return nil }
            let path = LoomRoundedRectPath(rect: spec.rect ?? CGRect(origin: .zero, size: bounds.size), radius: spec.radius)
            let moving = animate && spec.speed > 0 && path.length > 0
            placed = spec
            self.carried = moving ? incomingCarried.truncatingRemainder(dividingBy: max(1, path.length)) : 0
            animatedFrom = nil
            let spacing = spec.copies > 0 ? path.length / CGFloat(spec.copies) : 0
            var placements: [StaticPlacement] = []
            placements.reserveCapacity(clusters.count)
            for c in clusters {
                let at = path.point(at: c.distance + spec.offset + self.carried + CGFloat(c.copy) * spacing, inset: spec.inset)
                placements.append(StaticPlacement(point: at.point, angle: at.angle))
            }
            var animation: AnimationPlan?
            if moving {
                let steps = LoomTextPathLayout.animationSteps(pathLength: path.length)
                var points: [CGPoint] = []
                var angles: [Double] = []
                var times: [Double] = []
                points.reserveCapacity(steps + 1)
                angles.reserveCapacity(steps + 1)
                times.reserveCapacity(steps + 1)
                for (step, at) in path.unwrappedAngles(steps: steps, inset: spec.inset).enumerated() {
                    points.append(at.point)
                    angles.append(Double(at.angle))
                    times.append(Double(step) / Double(steps))
                }
                let begin = now()
                animatedFrom = begin
                let duration = Double(path.length / spec.speed)
                var timeOffsets: [Double] = []
                timeOffsets.reserveCapacity(clusters.count)
                for c in clusters {
                    let start = LoomTextPathLayout.wrappedStartOffset(rawOffset: c.distance + spec.offset + self.carried + CGFloat(c.copy) * spacing, pathLength: path.length)
                    timeOffsets.append(Double(start / spec.speed))
                }
                animation = AnimationPlan(steps: steps, duration: duration, points: points, angles: angles, keyTimes: times, timeOffsets: timeOffsets)
            }
            return PlacementPlan(carried: self.carried, placements: placements, animation: animation)
        }
    }
}
