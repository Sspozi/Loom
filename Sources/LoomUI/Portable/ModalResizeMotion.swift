import Foundation

enum ModalMotionKey: String {
    case position
    case bounds
    case height = "bounds.size.height"
}

enum ModalMotionTrack: Equatable {
    case position(from: CGPoint, to: CGPoint)
    case bounds(from: CGRect, to: CGRect)
    case height(from: CGFloat, to: CGFloat)

    var key: ModalMotionKey {
        switch self {
        case .position: return .position
        case .bounds: return .bounds
        case .height: return .height
        }
    }

    var layerTrack: ModalLayerTrack {
        switch self {
        case let .position(from, to): return ModalLayerTrack(keyPath: key.rawValue, from: .point(from), to: .point(to))
        case let .bounds(from, to): return ModalLayerTrack(keyPath: key.rawValue, from: .rect(from), to: .rect(to))
        case let .height(from, to): return ModalLayerTrack(keyPath: key.rawValue, from: .number(from), to: .number(to))
        }
    }
}

protocol ModalMotionLayer {
    var bounds: CGRect { get }
    var presentedOrigin: CGPoint? { get }
    var presentedSize: CGSize? { get }
    func isAnimating(_ key: ModalMotionKey) -> Bool
    func animate(_ track: ModalMotionTrack, duration: Double)
    func stop(_ key: ModalMotionKey)
}

extension ModalMotionLayer {
    func move(from current: CGRect, to target: CGRect, duration: Double?) {
        guard let duration else {
            stop(.position)
            stop(.bounds)
            stop(.height)
            return
        }
        if target.origin != current.origin {
            let start = isAnimating(.position) ? presentedOrigin : nil
            animate(.position(from: start ?? current.origin, to: target.origin), duration: duration)
        }
        if target.size != current.size { resize(to: target.size, duration: duration) }
    }

    func resize(to size: CGSize, duration: Double) {
        var start = bounds
        if isAnimating(.bounds) || isAnimating(.height), let presentedSize { start.size = presentedSize }
        if start.width == size.width {
            stop(.bounds)
            animate(.height(from: start.height, to: size.height), duration: duration)
        } else {
            stop(.height)
            animate(.bounds(from: start, to: CGRect(origin: .zero, size: size)), duration: duration)
        }
    }
}
