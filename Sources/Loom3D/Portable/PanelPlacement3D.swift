import Foundation
import LoomSIMD
import LoomCore

struct PanelPlacement {
    let matrix: M4
    let visible: Bool
    let depth: Float
    let behind: Bool
    let texture: Bool
    var hittable: Bool { visible && !behind }

    static let defaultPointsPerUnit: Float = 100

    static func units(panelWidth: Float, width: CGFloat) -> Float {
        panelWidth > 0 ? panelWidth / Float(width) : 1 / defaultPointsPerUnit
    }

    static func panelMatrix(size: CGSize, panelWidth: Float, frame f: CGRect, viewProj: M4, world: M4) -> M4 {
        let w = Float(max(1, size.width)), h = Float(max(1, size.height))
        let units = Self.units(panelWidth: panelWidth, width: max(1, f.width))
        let local = M4(diagonal: F4(units, -units, units, 1))
        let px = Float(f.midX), py = Float(f.midY)
        let viewport = M4(columns: (F4(w / 2, 0, 0, 0), F4(0, -h / 2, 0, 0), F4(0, 0, 0.001, 0), F4(w / 2 - px, h / 2 - py, 0, 1)))
        return viewport * viewProj * world * local
    }

    init(size: CGSize, panelWidth: Float, frame: CGRect, viewProj: M4, world: M4, centre: F3, eye: F3,
         shown: Bool, panelDepth: UInt8, panelMode: UInt8, occluded: (F3, Float) -> Bool) {
        matrix = Self.panelMatrix(size: size, panelWidth: panelWidth, frame: frame, viewProj: viewProj, world: world)
        let units = Self.units(panelWidth: panelWidth, width: max(1, frame.width))
        let corners = viewProj * world
        let hw = Float(frame.width) / 2 * units, hh = Float(frame.height) / 2 * units
        var inView = shown && size.width > 0 && size.height > 0
        for (x, y) in [(-hw, -hh), (hw, -hh), (-hw, hh), (hw, hh)] {
            let w = (corners * F4(x, y, 0, 1)).w
            if !(w > 1e-3) { inView = false }
        }
        visible = inView
        let distance = simd_length(centre - eye)
        depth = distance
        switch panelDepth {
        case 1: behind = false
        case 2: behind = true
        default: behind = inView && occluded(centre, distance)
        }
        texture = panelMode == 1
    }

    static func sortByDepth<T>(_ panels: inout [(T, PanelPlacement)]) {
        panels.sort { $0.1.depth > $1.1.depth }
    }

    struct Slots {
        private var front: CGFloat = 1
        private var back: CGFloat = -1000

        mutating func next(behind: Bool) -> CGFloat {
            if behind {
                defer { back += 1 }
                return back
            }
            defer { front += 1 }
            return front
        }
    }
}
