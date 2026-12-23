import Foundation

package enum LoomGlassTierChoice: Equatable {
    case join(Int)
    case make
    case refuse

    package static let limit = 3

    package static func next(blends: Bool, tiers: Int, limit: Int, hasRoom: (Int) -> Bool, takes: (Int) -> Bool = { _ in true }, isCovered: () -> Bool) -> Self {
        if blends { return tiers > 0 ? .join(0) : .make }
        let above = (0..<tiers).last { !hasRoom($0) }.map { $0 + 1 } ?? 0
        let free = (above..<tiers).first(where: takes)
        if free == nil && tiers >= limit || isCovered() { return .refuse }
        return free.map { .join($0) } ?? .make
    }

    package static func hasRoom<Members: Sequence>(for frame: CGRect, beside members: Members, spacing: CGFloat, placed: (Members.Element) -> CGRect) -> Bool {
        let gap = spacing + 0.5
        return !members.contains { member in
            let other = placed(member)
            return !other.isNull && other.insetBy(dx: -gap, dy: -gap).intersects(frame)
        }
    }
}

public struct LoomGlassTiers<Member> {
    public private(set) var tiers: [[Member]] = []
    private var frames: [[CGRect]] = []
    private var content: [CGRect] = []

    public init() {}

    public mutating func cover(_ frame: CGRect) {
        if !frame.isEmpty { content.append(frame) }
    }

    public mutating func add(_ member: Member, frame: CGRect, capacity: Int, sharesPass: (Member) -> Bool) -> Bool {
        let choice = LoomGlassTierChoice.next(blends: false, tiers: tiers.count, limit: LoomGlassTierChoice.limit, hasRoom: { index in
            LoomGlassTierChoice.hasRoom(for: frame, beside: frames[index], spacing: 0) { $0 }
        }, takes: { index in
            frames[index].count < capacity && sharesPass(tiers[index][0])
        }, isCovered: {
            content.contains { $0.minX < frame.maxX && frame.minX < $0.maxX && $0.minY < frame.maxY && frame.minY < $0.maxY }
        })
        switch choice {
        case .refuse:
            cover(frame)
            return false
        case let .join(index):
            tiers[index].append(member)
            frames[index].append(frame)
        case .make:
            tiers.append([member])
            frames.append([frame])
        }
        return true
    }
}
