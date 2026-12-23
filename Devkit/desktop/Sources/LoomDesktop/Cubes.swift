import Foundation
import LoomCore
import LoomGeometry

final class Cubes {
    struct Face {
        let cube: LoomCubeState
        let index: Int
        let container: CGSize
        let offset: CGPoint
        var turn: Double
        var fade: Double

        init?(_ e: Element) {
            guard let parent = e.layoutParent, let cube = LoomCubeState(parent.style.cube), let index = Self.faces(of: parent).firstIndex(where: { $0 === e }) else { return nil }
            (self.cube, self.index, container) = (cube, index, parent.frame.size)
            offset = CGPoint(x: e.style.offsetX, y: e.style.offsetY)
            (turn, fade) = (Double(cube.progress), Double(cube.progress))
        }

        var opacity: Double { Double(cube.faceOpacity(index, at: CGFloat(fade))) }

        func pose(_ frame: CGRect) -> Affine {
            let frame = frame.offsetBy(dx: offset.x, dy: offset.y)
            let turned = LoomCubeGeometry.transform(state: cube, face: index, at: CGFloat(turn), around: cube.box ?? frame, in: cube.box ?? CGRect(origin: .zero, size: container))
            return Affine.translation(Double(frame.minX), Double(frame.minY)).then(Affine(flat: turned.flattened(around: CGPoint(x: frame.midX, y: frame.midY))))
        }

        func shows(_ pose: Affine) -> Bool { opacity > 0 && !pose.isMirrored && pose.inverse != nil }

        private static func faces(of container: Element) -> [Element] {
            var faces: [Element] = []
            func collect(_ e: Element) {
                for child in e.children where faces.count < 2 {
                    if child.kind.isTransparent { collect(child) } else { faces.append(child) }
                }
            }
            collect(container)
            return faces
        }
    }

    private final class Motion {
        weak var element: Element?
        let link: ElementLink
        var paint: Int
        var turn: Track<Double>
        var fade: Track<Double>

        init(_ e: Element, _ progress: Double, paint: Int) {
            element = e
            link = e.link
            self.paint = paint
            turn = Track(progress)
            fade = Track(progress)
        }
    }

    private static let turning = LoomCurve(kind: .timing("easeInOut"), duration: LoomCubeGeometry.settleDuration, delay: 0)
    private static let fading = LoomCurve(kind: .timing("easeOut"), duration: LoomCubeGeometry.settleDuration, delay: 0)

    private let nodes: Set<Int32>
    private var motions: [ObjectIdentifier: Motion] = [:]
    private var paint = 0
    private var time = 0.0

    init(_ document: Document) {
        nodes = Set(document.nodes.indices.lazy.filter { document.nodes[$0].props.contains { $0.key == .cube } }.map(Int32.init))
    }

    func begin(at time: Double) {
        guard !nodes.isEmpty else { return }
        motions = motions.filter { $0.value.paint == paint }
        paint += 1
        self.time = time
    }

    func rest(_ e: Element) -> Face? {
        guard !nodes.isEmpty, let parent = e.layoutParent, nodes.contains(parent.node) else { return nil }
        return Face(e)
    }

    func face(_ e: Element) -> (face: Face, moving: Bool)? {
        guard var face = rest(e), let parent = e.layoutParent else { return nil }
        let id = ObjectIdentifier(parent), progress = face.turn
        guard let motion = motions[id], motion.element === parent, motion.link === parent.link else {
            motions[id] = Motion(parent, progress, paint: paint)
            return (face, false)
        }
        motion.paint = paint
        let settles = face.cube.shouldSettle(from: CGFloat(motion.turn.target))
        if !face.cube.settle, motion.turn.running {
            motion.turn = Track(progress)
            motion.fade = Track(progress)
        }
        face.turn = motion.turn.aim(progress, settles ? Self.turning : nil, at: time)
        face.fade = motion.fade.aim(progress, settles ? Self.fading : nil, at: time)
        return (face, motion.turn.running)
    }
}
