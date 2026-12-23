import LoomCore

struct SettlingKeyframes {
    private let settle: LoomKeyframeSettle
    private let opacity: Double
    private let turn: Turn
    private let since: Double

    init?(leaving frames: LoomKeyframes, shown: Shown, at time: Double) {
        guard let settle = LoomKeyframeSettle(leaving: frames) else { return nil }
        self.settle = settle
        (opacity, turn, since) = (shown.opacity, shown.turn, time)
    }

    func apply(to look: inout Shown, at time: Double) -> Bool {
        guard let share = settle.share(after: time - since) else { return false }
        for track in settle.tracks {
            switch track {
            case "opacity": look.opacity = opacity.blended(look.opacity, share)
            case "x": look.turn.x = turn.x.blended(look.turn.x, share)
            case "y": look.turn.y = turn.y.blended(look.turn.y, share)
            case "rotation": look.turn.angle = LoomKeyframeSettle.degrees(from: turn.angle, to: look.turn.angle, share: share)
            default: break
            }
        }
        if settle.moves("scale") || settle.moves("scaleX") { look.turn.sx = turn.sx.blended(look.turn.sx, share) }
        if settle.moves("scale") || settle.moves("scaleY") { look.turn.sy = turn.sy.blended(look.turn.sy, share) }
        return true
    }
}
