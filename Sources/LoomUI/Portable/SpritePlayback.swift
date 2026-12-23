import Foundation
import LoomCore

struct LoomSpriteFieldPlan {
    enum Kind: String {
        case vortex, noise, turbulence, radialGravity, drag, gravity
    }

    let kind: Kind
    let strength: Float

    init?(_ value: Value) {
        let fields = value.spriteFields
        guard let name = fields?["field"]?.text, let kind = Kind(rawValue: name) else { return nil }
        self.kind = kind
        strength = min(max(Float(fields?["strength"]?.asDouble ?? 1), -100), 100)
    }
}

struct LoomSpritePlayback {
    struct Change: Equatable {
        let reset: Bool
        let birthRate: CGFloat
    }

    var birthRate: CGFloat = 0
    private var playing = true

    mutating func update(_ value: Value, particleCount: Int, archived: Bool) -> Change? {
        let fields = value.spriteFields
        let next = fields?["playing"]?.isTruthy ?? true
        guard next != playing else { return nil }
        playing = next
        let reset = next && particleCount > 0 && ((fields?["count"]?.asDouble ?? 0) > 0 || archived)
        return Change(reset: reset, birthRate: next ? birthRate : 0)
    }
}

private extension Value {
    var spriteFields: LoomRecord? {
        guard case let .record(fields) = self else { return nil }
        return fields
    }
}
