import Foundation
import LoomCore

extension LoomGlassWaveSpec {
    func color(at index: Int) -> Value {
        index < colors.count ? colors[index] : colors.first ?? .null
    }
}

enum GlassWavePass: Equatable {
    case content, multiply, mask, displacement

    static func shown(withGlass glass: Bool) -> [GlassWavePass] {
        glass ? [.content, .multiply, .mask, .displacement] : [.content]
    }
}

struct LoomGlassWaveRaster: Equatable {
    let width: Int
    let height: Int
    let maskWidth: Int

    init?(size: CGSize, scale: CGFloat, disc: Bool) {
        guard size.width > 0, size.height > 0, scale > 0 else { return nil }
        width = Int(ceil(size.width * scale))
        height = Int(ceil(size.height * scale))
        maskWidth = disc ? width : Int(ceil(size.width))
        guard width <= 8192, height <= 8192 else { return nil }
    }

    func size(of pass: GlassWavePass) -> (width: Int, height: Int) {
        switch pass {
        case .content, .multiply: return (width, height)
        case .mask, .displacement: return (maskWidth, height)
        }
    }
}

struct GlassWaveDrawing: Equatable {
    struct Draw: Equatable {
        let pass: GlassWavePass
        let viewport: CGRect
        let uniforms: [Float]
    }

    static let shapes = 3
    static let heights = shapes * LoomGlassDiscModel.sampleCount

    let parameters: [Float]
    let disc: Bool
    let clears: Bool
    let draws: [Draw]

    var samples: Int { disc ? LoomGlassDiscModel.sampleCount : LoomGlassWaveLayout.sampleCount }

    init(_ passes: [GlassWavePass], in slots: [LoomGlassWaveSlot], parameters: [Float], colors: [Float], size: CGSize, mode: LoomGlassWaveMode, dark: Bool, crests: Int, disc: Bool, clears: Bool) {
        self.parameters = parameters
        self.disc = disc
        self.clears = clears
        let edge = LoomGlassWaveLayout.edge
        draws = zip(passes, slots).map { pass, slot in
            Draw(pass: pass, viewport: CGRect(x: slot.x - edge, y: slot.y - edge, width: slot.width + 2 * edge, height: slot.height + 2 * edge),
                 uniforms: LoomGlassWaveLayout.uniforms(colors: colors, size: size, slot: slot, mode: mode, dark: dark, crests: crests, disc: disc))
        }
    }
}

struct LoomGlassWaveCycle {
    private let slots: [[LoomGlassWaveSlot]]
    private var phase = 0
    private(set) var isFresh = true

    init(_ slots: [[LoomGlassWaveSlot]]) {
        self.slots = slots
    }

    var current: [LoomGlassWaveSlot] { slots[phase] }

    mutating func advance() {
        phase = (phase + 1) % slots.count
        isFresh = false
    }
}

struct GlassWaveAtlas<Space: AnyObject, Target> {
    let target: Target
    private let sizes: [(width: Int, height: Int)]
    private let space: Space
    private let extent: (width: Int, height: Int)
    private var cycle: LoomGlassWaveCycle

    init?(_ sizes: [(width: Int, height: Int)], space: Space, make: (_ width: Int, _ height: Int, _ space: Space) -> Target?) {
        let layout = LoomGlassWaveLayout.atlasLayout(sizes)
        guard layout.width <= LoomGlassWaveLayout.largestSide, layout.height <= LoomGlassWaveLayout.largestSide,
              let target = make(layout.width, layout.height, space) else { return nil }
        self.target = target
        self.sizes = sizes
        self.space = space
        extent = (layout.width, layout.height)
        cycle = LoomGlassWaveCycle(layout.slots)
    }

    var isFresh: Bool { cycle.isFresh }
    var slots: [LoomGlassWaveSlot] { cycle.current }

    func fits(_ sizes: [(width: Int, height: Int)], space: Space) -> Bool {
        space === self.space && LoomGlassWaveLayout.sizesMatch(self.sizes, sizes)
    }

    mutating func advance() { cycle.advance() }

    func rect(_ slot: LoomGlassWaveSlot) -> CGRect {
        LoomGlassWaveLayout.slotRect(slot, textureWidth: extent.width, textureHeight: extent.height)
    }
}

struct LoomGlassWaveMaskLayout: Equatable {
    static let coverage: [CGFloat] = [0, 0, 1, 1, 0, 0]

    let bar: CGRect
    let cornerRadius: CGFloat
    let overflow: CGRect
    let stops: [Double]

    init(size: CGSize, spec: LoomGlassWaveSpec) {
        bar = CGRect(x: 0, y: 0, width: size.width, height: spec.rest)
        cornerRadius = min(spec.rest, size.width) / 2
        overflow = CGRect(x: 0, y: spec.rest, width: size.width, height: max(0, size.height - spec.rest))
        let edge = Double(spec.edgeInset(width: size.width))
        stops = [0, edge * 0.5, edge, 1 - edge, 1 - edge * 0.5, 1]
    }
}
