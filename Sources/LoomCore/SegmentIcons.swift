import LoomGeometry

public enum LoomSegmentIcons {
    public static let entrance = 0.2
    public static let exit = 0.25
    static let smallest = 0.01

    public static func reuse(_ current: [String], for wanted: [String]) -> (kept: [Int?], unused: [Int]) {
        var unused = Array(current.indices)
        let kept = wanted.map { name -> Int? in
            guard let place = unused.firstIndex(where: { current[$0] == name }) else { return nil }
            return unused.remove(at: place)
        }
        return (kept, unused)
    }
}

public struct LoomSegmentIconStrip {
    public struct Pose: Equatable {
        public let name: String
        public let frame: CGRect
        public let opacity: Double
    }

    private struct Icon {
        let name: String
        var frame = CGRect.zero
        var waits = false
        var since: Double?
        var isShown = false
    }

    private var icons: [Icon] = []
    private var leaving: [Icon] = []

    public init() {}

    public var names: [String] { icons.map(\.name) }

    public mutating func update(_ wanted: [String], animated: Bool, at time: Double) {
        guard !icons.lazy.map(\.name).elementsEqual(wanted) else { return }
        let (kept, unused) = LoomSegmentIcons.reuse(names, for: wanted)
        if animated {
            leaving += unused.lazy.map { [icons] in icons[$0] }.filter(\.isShown).map { Icon(name: $0.name, frame: $0.frame, since: time) }
        }
        icons = zip(wanted, kept).map { [icons] name, place in place.map { icons[$0] } ?? Icon(name: name, waits: animated) }
    }

    public mutating func poses(at time: Double, isReady: (String) -> Bool, frame: (Int) -> CGRect) -> (icons: [Pose], moves: Bool) {
        var poses: [Pose] = [], moves = false
        leaving.removeAll { icon in icon.since.map { time - $0 >= LoomSegmentIcons.exit } ?? true }
        for icon in leaving {
            poses.append(Self.pose(icon, 1 - (time - (icon.since ?? time)) / LoomSegmentIcons.exit))
            moves = true
        }
        for index in icons.indices {
            icons[index].frame = frame(index)
            if !icons[index].isShown, isReady(icons[index].name) {
                icons[index].isShown = true
                if icons[index].waits { icons[index].since = time }
            }
            var progress = icons[index].waits && !icons[index].isShown ? 0 : 1.0
            if let since = icons[index].since {
                progress = (time - since) / LoomSegmentIcons.entrance
                if progress >= 1 { icons[index].since = nil } else { moves = true }
            }
            poses.append(Self.pose(icons[index], progress))
        }
        return (poses, moves)
    }

    private static func pose(_ icon: Icon, _ progress: Double) -> Pose {
        let progress = min(1, max(0, progress)), scale = CGFloat(LoomSegmentIcons.smallest + (1 - LoomSegmentIcons.smallest) * progress)
        guard progress < 1 else { return Pose(name: icon.name, frame: icon.frame, opacity: 1) }
        let frame = icon.frame.insetBy(dx: icon.frame.width * (1 - scale) / 2, dy: icon.frame.height * (1 - scale) / 2)
        return Pose(name: icon.name, frame: frame, opacity: progress)
    }
}
