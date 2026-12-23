import Foundation
import LoomGeometry

public enum LoomCubeGeometry {
    public static let settleDuration = 0.25

    public static let perspective: LoomTransform3D = {
        var t = LoomTransform3D.identity
        t.m34 = 1.0 / -3500
        return t
    }()

    public static func faceTransform(index: Int, width: CGFloat, direction: CGFloat) -> LoomTransform3D {
        guard index == 1 else { return .identity }
        var t = LoomTransform3D.identity
        if direction > 0 {
            t = t.translatedBy(x: -width, y: 0, z: 0)
            t = t.rotatedBy(angle: -.pi / 2, x: 0, y: 1, z: 0)
        } else {
            t = t.rotatedBy(angle: .pi / 2, x: 0, y: 1, z: 0)
            t = t.translatedBy(x: width, y: 0, z: 0)
        }
        let d = width / 2
        return LoomTransform3D.identity
            .translatedBy(x: -d, y: 0, z: 0)
            .concatenating(t)
            .concatenating(LoomTransform3D.identity.translatedBy(x: d, y: 0, z: 0))
    }

    public static func sublayerTransform(progress: CGFloat, direction: CGFloat, half: CGFloat) -> LoomTransform3D {
        let rotation = LoomTransform3D(rotationAngle: direction * (.pi / 2) * progress, x: 0, y: 1, z: 0)
        let translation = LoomTransform3D.identity.translatedBy(x: direction * half * progress, y: 0, z: -half * progress)
        return rotation.concatenating(translation).concatenating(perspective)
    }

    public static func pivoted(_ t: LoomTransform3D, dx: CGFloat, dy: CGFloat) -> LoomTransform3D {
        guard dx != 0 || dy != 0 else { return t }
        return LoomTransform3D.identity
            .translatedBy(x: -dx, y: -dy, z: 0)
            .concatenating(t)
            .concatenating(LoomTransform3D.identity.translatedBy(x: dx, y: dy, z: 0))
    }

    public static func transform(state: LoomCubeState, face index: Int, at progress: CGFloat, in box: CGRect) -> LoomTransform3D {
        transform(state: state, face: index, at: progress, around: box, in: box)
    }

    public static func transform(state: LoomCubeState, face index: Int, at progress: CGFloat, around face: CGRect, in cube: CGRect) -> LoomTransform3D {
        pivoted(faceTransform(index: index, width: face.width, direction: state.direction), dx: face.midX, dy: face.midY)
            .concatenating(pivoted(sublayerTransform(progress: progress, direction: state.direction, half: cube.width / 2), dx: cube.midX, dy: cube.midY))
    }

    public static func boxOffset(_ state: LoomCubeState, center: CGPoint) -> (dx: CGFloat, dy: CGFloat) {
        guard let box = state.box else { return (0, 0) }
        return (box.midX - center.x, box.midY - center.y)
    }
}
