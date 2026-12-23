import Foundation

public struct RadialRequests<Paint: Equatable> {
    public enum Change: Equatable {
        case none
        case repaint
        case show(animated: Bool)
    }

    private struct Key: Equatable {
        let names: [String]
        let progress: CGFloat
        let force: Bool
        let updateID: Int?
    }

    public var paint: Paint?
    public var isConfigured: Bool { key != nil }
    private var key: Key?

    public init() {}

    public mutating func apply(_ state: RadialState, named names: [String], updateID: Int? = nil, paint next: Paint, animated: Bool) -> Change {
        let next = (key: Key(names: names, progress: state.progress, force: state.force, updateID: updateID), paint: next)
        let shows = next.key != key, repaints = next.paint != paint, moves = isConfigured && animated
        (key, paint) = next
        return shows ? .show(animated: moves) : repaints ? .repaint : .none
    }
}

extension RadialState {
    public init(_ kind: String, icon: String, progress: Double, force: Bool) {
        self.init(glyph: RadialGlyph(kind, icon: icon), progress: CGFloat(max(0, min(1, progress))), force: force)
    }
}
