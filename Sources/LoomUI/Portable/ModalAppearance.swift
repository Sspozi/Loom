import Foundation
import LoomCore
import LoomGeometry

public enum LoomModalAppear: Equatable {
    case bottomToCenter
    case scaleCenter
    case scaleFrom(CGRect)
    case alpha
    case none
    case animateBackground

    var planKind: String {
        switch self {
        case .bottomToCenter: return "bottom"
        case .scaleCenter: return "scale"
        case .scaleFrom: return "rect"
        case .alpha: return "alpha"
        case .none: return "none"
        case .animateBackground: return "background"
        }
    }

    var planSource: Value {
        guard case let .scaleFrom(rect) = self else { return .null }
        return LoomDocumentModal.rectValue(rect)
    }
}

enum ModalTrackValue: Equatable {
    case number(CGFloat)
    case point(CGPoint)
    case rect(CGRect)
}

struct ModalLayerTrack: Equatable {
    let keyPath: String
    let from: ModalTrackValue
    let to: ModalTrackValue
}

struct ModalGrowth {
    static let spring = (mass: CGFloat(5), stiffness: CGFloat(900), damping: CGFloat(88))
    static let start: CGFloat = 0.5
    static let duration = 0.35

    let from: LoomTransform3D
    let to: LoomTransform3D

    init(size: CGSize, scale: CGFloat) {
        let pivot = PixelPivot(size: size, scale: scale)
        from = pivot.scaled(Self.start)
        to = pivot.scaled(1)
    }
}

struct ModalLayerAnimation: Equatable {
    enum Change: Equatable {
        case opacity(from: CGFloat, to: CGFloat)
        case position(from: CGPoint, to: CGPoint)
        case scaleX(from: CGFloat, to: CGFloat)
        case scaleY(from: CGFloat, to: CGFloat)

        var track: ModalLayerTrack {
            switch self {
            case let .opacity(from, to): return ModalLayerTrack(keyPath: "opacity", from: .number(from), to: .number(to))
            case let .position(from, to): return ModalLayerTrack(keyPath: "position", from: .point(from), to: .point(to))
            case let .scaleX(from, to): return ModalLayerTrack(keyPath: "transform.scale.x", from: .number(from), to: .number(to))
            case let .scaleY(from, to): return ModalLayerTrack(keyPath: "transform.scale.y", from: .number(from), to: .number(to))
            }
        }
    }

    let change: Change
    let duration: Double
    let springs: Bool

    static func fade(from: CGFloat, to: CGFloat, duration: Double, springs: Bool = false) -> ModalLayerAnimation {
        ModalLayerAnimation(change: .opacity(from: from, to: to), duration: duration, springs: springs)
    }

    static func spring(_ change: Change, duration: Double) -> ModalLayerAnimation {
        ModalLayerAnimation(change: change, duration: duration, springs: true)
    }

    static func curve(duration: Double, springs: Bool) -> LoomCurve {
        LoomCurve(kind: springs ? .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5) : .timing("easeOut"), duration: duration, delay: 0)
    }
}

struct ModalEntrance: Equatable {
    static let backdrop = ModalLayerAnimation.fade(from: 0, to: 1, duration: 0.15)
    static let contentBelow = ModalLayerAnimation.fade(from: 0.1, to: 1, duration: 0.4, springs: true)

    let container: [ModalLayerAnimation]
    let effect: ModalLayerAnimation?
    let grows: Bool

    init(_ appear: LoomModalAppear, to frame: CGRect, fullScreen: Bool) {
        let fade = ModalLayerAnimation.fade(from: 0.1, to: 1, duration: 0.25, springs: true)
        switch appear {
        case .alpha, .animateBackground:
            container = []
        case .bottomToCenter where !fullScreen:
            let lifted = CGPoint(x: frame.origin.x, y: frame.origin.y + 100)
            container = [fade, .spring(.position(from: lifted, to: frame.origin), duration: 0.2)]
        case let .scaleFrom(rect) where !fullScreen:
            let scale = ModalExit.scale(of: rect, in: frame)
            container = [
                .fade(from: 0.1, to: 1, duration: 0.15, springs: true),
                .spring(.position(from: rect.origin, to: frame.origin), duration: 0.3),
                .spring(.scaleX(from: scale.x, to: 1), duration: 0.3),
                .spring(.scaleY(from: scale.y, to: 1), duration: 0.3)
            ]
        case .bottomToCenter, .scaleCenter, .scaleFrom, .none:
            container = [fade]
        }
        effect = appear == .animateBackground ? .fade(from: 0, to: 1, duration: 0.2) : nil
        grows = appear == .scaleCenter && !fullScreen
    }
}

enum ModalExit {
    static let fade = ModalLayerAnimation.fade(from: 1, to: 0, duration: 0.25)

    static func flight(from frame: CGRect, to target: CGRect) -> [ModalLayerAnimation] {
        let scale = scale(of: target, in: frame)
        return [
            .spring(.position(from: frame.origin, to: target.origin), duration: 0.25),
            .spring(.scaleX(from: 1, to: scale.x), duration: 0.25),
            .spring(.scaleY(from: 1, to: scale.y), duration: 0.25)
        ]
    }

    static func scale(of rect: CGRect, in frame: CGRect) -> CGPoint {
        CGPoint(x: rect.width / max(1, frame.width), y: rect.height / max(1, frame.height))
    }
}
