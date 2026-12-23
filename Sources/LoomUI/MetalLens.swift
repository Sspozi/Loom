import Foundation
import LoomCore

final class LoomMetalLens {
    private static var lenses = LoomWeakSet<LoomMetalLens>()

    static func drawAll() {
        for lens in lenses.live { lens.draw() }
    }

    let pill = LoomLensLayers.plain()
    let output = LoomMetalGlassLayer()
    private var link: LoomFrameLink?
    private var surfaces = LoomSurfaceRing<LoomGlassSurface>()
    private(set) var inFlight = 0
    private var springs = LoomGlassLensSprings()
    private var dark = false
    private(set) var draws = 0
    private(set) var lastSeconds = 0.0
    var scale: CGFloat = 2

    init(in host: LoomHostLayer) {
        output.anchorPoint = .zero
        output.contentsGravity = .resize
        pill.isHidden = true
        for l in [pill, output] { host.appKitLayer?.addSublayer(l) }
        LoomMetalLens.lenses.insert(self)
    }

    deinit { link?.invalidate() }

    var progress: CGFloat { CGFloat(springs.progress(at: LoomMetalLens.now(), grid: LoomMetalLens.grid)) }

    static func now() -> Double { LoomMetalGlass.clock?() ?? LoomScreenFrames.shared.modelTime }

    private static var grid: MetalGlassSegmentedLens.FrameGrid? {
        LoomMetalGlass.clock == nil ? LoomScreenFrames.shared.frameGrid : LoomMetalGlass.frameGrid
    }

    private func startQueued(waiting: Bool) {
        springs.startQueued(replaying: LoomMetalGlass.clock != nil, grid: LoomMetalLens.grid, timerTime: waiting ? nil : LoomMetalLens.now())
    }

    func update(frame: CGRect, progress: CGFloat, scale: CGFloat, restingTint: CGColor?, animation: LoomLensAnimation) {
        self.scale = scale
        if let c = restingTint?.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil)?.components, c.count >= 3 {
            dark = (c[0] + c[1] + c[2]) / 3 > 0.5
        }
        if !springs.isPlaced || animation.duration <= 0 || LoomMetalGlass.stills {
            springs.place(frame, progress: Double(progress))
        } else {
            springs.move(to: frame, progress: Double(progress), receipt: LoomMetalGlass.clock?() ?? LoomScreenFrames.shared.hostTime())
            startQueued(waiting: true)
        }
        DispatchQueue.main.async { [weak self] in self?.draw() }
        guard link == nil, !LoomMetalGlass.stills else { return }
        link = LoomScreenFrames.shared.link(maxFps: 0) { [weak self] _ in
            guard let self else { return }
            self.startQueued(waiting: false)
            DispatchQueue.main.async { [weak self] in self?.draw() }
            if self.springs.isSettled(at: LoomMetalLens.now()), self.inFlight == 0 {
                self.link?.invalidate()
                self.link = nil
                DispatchQueue.main.async { [weak self] in self?.draw() }
            }
        }
    }

    func remove() {
        link?.invalidate()
        link = nil
        for l in [pill, output] {
            l.removeAllAnimations()
            l.removeFromSuperlayer()
        }
        output.contents = nil
        surfaces.clear()
        springs.remove()
    }

    func draw() {
        guard #available(macOS 10.14, *), let host = output.superlayer, let pipelines = LoomMetalGlassPipelines.shared, springs.isPlaced else { return }
        let t = LoomMetalGlass.stills ? (LoomMetalGlass.clock?() ?? LoomHostClock.now + 10) : LoomMetalLens.now()
        let grid = LoomMetalLens.grid
        let progress = springs.progress(at: t, grid: grid)
        let frame = springs.frame(at: t, grid: grid)
        guard frame.width >= 2, frame.height >= 2 else {
            output.contents = nil
            return
        }
        if !LoomMetalGlass.stills, inFlight >= 2 { return }
        let root = LoomMetalGlassLayer.captureRoot(for: host)
        let start = LoomHostClock.now
        let rect = host.convert(frame, to: root)
        let canvas = [Double(root.bounds.width), Double(root.bounds.height)]
        guard var lens = MetalGlassControlScenes.lens(frame: rect, canvas: canvas, scale: Double(scale)) else { return }
        lens.renderOptions.targetGamma = 2.2
        guard let plan = LoomMetalGlassGroup.plan(lens, pad: 4),
              let copy = LoomLayerCopy(root, presentation: !LoomMetalGlass.stills, limit: LoomLayerCopyLimit(stop: output, skipped: [], clip: plan.canvas)),
              let backdrop = pipelines.capture(copy, origin: plan.canvas.origin, width: plan.width, height: plan.height, scale: scale,
                                               background: root.backgroundColor ?? CGColor(gray: 1, alpha: 1), space: LoomRasterSpace.sRGB, owner: self) else { return }
        guard let surface = surfaces.current(fits: { $0.width == plan.width && $0.height == plan.height },
                                             make: { LoomShaders.shared.makeStillTarget(width: plan.width, height: plan.height)?.0 }),
              let target = pipelines.device.makeTexture(descriptor: LoomMetalGlassPipelines.surfaceDescriptor(plan.width, plan.height), iosurface: surface, plane: 0) else { return }
        let content = pipelines.lensContent(plan, rect: rect, canvas: canvas, scale: Double(scale), progress: progress, dark: dark)
        surfaces.advance()
        let place = { [weak self, weak host] in
            guard let self, let host else { return }
            let f = host.convert(plan.canvas, from: root)
            if self.output.frame != f { self.output.frame = f }
            if self.output.contentsScale != self.scale { self.output.contentsScale = self.scale }
            if self.output.opacity != 1 { self.output.opacity = 1 }
        }
        if LoomMetalGlass.stills {
            guard pipelines.renderControl(plan, backdrop: backdrop, overlay: target, keepComposite: true, content: content) != nil else { return }
            output.contents = LoomShaders.readBack(target)
            place()
        } else {
            inFlight += 1
            guard pipelines.renderControl(plan, backdrop: backdrop, overlay: target, keepComposite: false, content: content, completion: { [weak self] ok, _ in
                guard let self else { return }
                self.inFlight -= 1
                guard ok else { return }
                LoomLayerTransaction.still {
                    self.output.contents = surface
                    place()
                }
            }) != nil else {
                inFlight -= 1
                return
            }
        }
        draws += 1
        lastSeconds = LoomHostClock.now - start
    }
}
