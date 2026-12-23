import LoomSIMD
import LoomCore
import LoomUI

extension PanelPlacement {
    static let unreachable = CATransform3D(m11: 0, m12: 0, m13: 0, m14: 0, m21: 0, m22: 0, m23: 0, m24: 0, m31: 0, m32: 0, m33: 1, m34: 0, m41: 0, m42: 0, m43: 0, m44: 1)
    var transform: CATransform3D {
        let c = matrix.columns
        return CATransform3D(
            m11: CGFloat(c.0.x), m12: CGFloat(c.0.y), m13: CGFloat(c.0.z), m14: CGFloat(c.0.w),
            m21: CGFloat(c.1.x), m22: CGFloat(c.1.y), m23: CGFloat(c.1.z), m24: CGFloat(c.1.w),
            m31: CGFloat(c.2.x), m32: CGFloat(c.2.y), m33: CGFloat(c.2.z), m34: CGFloat(c.2.w),
            m41: CGFloat(c.3.x), m42: CGFloat(c.3.y), m43: CGFloat(c.3.z), m44: CGFloat(c.3.w))
    }
}

extension LoomScenePlugin {
    func panelOccluded(_ centre: F3, distance: Float) -> Bool {
        let d = centre - eye
        let l = simd_length(d)
        guard l > 1e-4 else { return false }
        guard let hit = scene.pick(origin: eye, direction: d / l) else { return false }
        return simd_length(hit.point - eye) < distance - 0.02
    }

    func placePanels() {
        guard let view, !scene.panels.isEmpty || !placements.isEmpty else { return }
        var next: [ObjectIdentifier: PanelPlacement] = [:]
        next.reserveCapacity(scene.panels.count)
        var order: [(Element, PanelPlacement)] = []
        var anyBehind = false
        for n in scene.panels {
            guard let e = n.element else { continue }
            let f = e.frame
            guard f.width > 0, f.height > 0 else { continue }
            let p = PanelPlacement(size: size, panelWidth: n.panelWidth, frame: f, viewProj: viewProj, world: n.world,
                                   centre: n.worldPosition, eye: eye, shown: n.shown, panelDepth: n.panelDepth,
                                   panelMode: n.panelMode, occluded: panelOccluded)
            if p.behind && p.visible && n.panelMode == 0 { anyBehind = true }
            next[ObjectIdentifier(e)] = p
            order.append((e, p))
        }
        placements = next
        PanelPlacement.sortByDepth(&order)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var slots = PanelPlacement.Slots()
        var moved = false
        for (e, p) in order {
            guard let l = e.renderObject as? CALayer else { continue }
            let z = slots.next(behind: p.behind)
            if l.zPosition != z { l.zPosition = z }
            let hidden = !p.visible
            if l.isHidden != hidden { l.isHidden = hidden }
            let t = p.texture ? LoomScenePlugin.hiddenPanel : view.composedTransform(e, from: self, p.transform)
            if !CATransform3DEqualToTransform(l.transform, t) { l.transform = t; moved = true }
        }
        panelsBehind = anyBehind
        updateBackdrop()
        CATransaction.commit()
        if moved { view.pluginMovedLayers() }
    }

    func panelTarget(_ view: LoomView, at p: CGPoint) -> Element? {
        guard usesPanels, !placements.isEmpty, let hit = view.interactiveElement(at: p) else { return nil }
        var cursor: Element? = hit
        while let e = cursor, e !== container {
            if e.style.panel3d != .null, case let .record(node) = e.style.node3d {
                return node["hoverable"]?.isTruthy == false ? nil : e
            }
            cursor = e.parent
        }
        return nil
    }

    func updateBackdrop() {
        guard let c = container, let host = c.renderObject as? CALayer else { return }
        guard panelsBehind, (config.background >> 24) & 255 > 0 else {
            hostStorage.backdrop?.removeFromSuperlayer()
            hostStorage.backdrop = nil
            return
        }
        let b = hostStorage.backdrop ?? CALayer()
        hostStorage.backdrop = b
        if b.superlayer !== host { host.addSublayer(b) }
        b.zPosition = -10000
        b.frame = host.bounds
        let bg = config.background
        b.backgroundColor = CGColor.loomSRGB(red: CGFloat(bg & 255) / 255, green: CGFloat((bg >> 8) & 255) / 255, blue: CGFloat((bg >> 16) & 255) / 255, alpha: CGFloat((bg >> 24) & 255) / 255)
    }
}

final class ScenePluginHostStorage {
    var fallback: CATextLayer?
    var backdrop: CALayer?
    let windowWatch = SceneWindowWatch()
    var panelContentsObserver: NSObjectProtocol?
    let offscreenRelease = SceneOffscreenRelease<SceneRenderer>()

    deinit {
        if let panelContentsObserver {
            NotificationCenter.default.removeObserver(panelContentsObserver)
            LoomPanelContents.unwatch()
        }
    }
}

extension LoomScenePlugin {
    func mediaTime() -> Double { CACurrentMediaTime() }

    func windowScale(_ view: LoomView?) -> CGFloat {
        ScenePluginPolicy.backingScale(windowScale: view?.window.map { Double($0.backingScaleFactor) }, screenScale: nil)
    }

    private func backingScale(_ view: LoomView) -> CGFloat {
        ScenePluginPolicy.backingScale(windowScale: view.window.map { Double($0.backingScaleFactor) }, screenScale: LoomMainScreen.scale.map { Double($0) })
    }

    func focusIfNeeded(_ view: LoomView) {
        if index == 0, !focused, view.onKeyboardFocus == nil, view.playbackActive, handlers.contains("key"), let w = view.window, w.firstResponder === w || w.firstResponder == nil {
            focused = true
            w.makeFirstResponder(view)
        }
    }

    func focusOnPress(_ view: LoomView) {
        if view.window?.firstResponder !== view { view.window?.makeFirstResponder(view) }
    }

    func stopObservingWindow() {
        hostStorage.offscreenRelease.cancel()
        observeWindow(nil)
    }

    func removeLayers() {
        hostStorage.backdrop?.removeFromSuperlayer()
        renderer?.layer.removeFromSuperlayer()
        hostStorage.fallback?.removeFromSuperlayer()
    }

    public func windowChanged(_ view: LoomView) {
        observeWindow(view.window)
        visibilityChanged()
        for extra in extras { extra.windowChanged(view) }
    }

    private func observeWindow(_ window: LoomHostWindow?) {
        hostStorage.windowWatch.follow(window) { window in
            LoomPlatformScreens.observeVisibility(of: window) { [weak self] in self?.visibilityChanged() }
        }
    }

    private var isShown: Bool {
        view?.window.map { $0.occlusionState.contains(.visible) && !$0.isMiniaturized } ?? false
    }

    func visibilityChanged() {
        let shown = isShown, target = renderer
        hostStorage.offscreenRelease.update(visible: shown, resources: target.flatMap { $0.releasedOffscreen ? nil : $0 }, schedule: { release in
            let work = DispatchWorkItem(block: release)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.releaseHiddenAfter, execute: work)
            return { work.cancel() }
        }, release: { [weak self] target in
            guard let self, self.renderer === target, !self.isShown else { return }
            target.releaseOffscreenMemory()
        })
        if shown, target?.releasedOffscreen == true {
            needsDraw = true
            schedule()
        }
    }

    public func transform(for element: Element) -> CATransform3D? {
        guard element.style.panel3d != .null, element.style.node3d != .null else { return nil }
        guard let p = placements[ObjectIdentifier(element)] else { return LoomScenePlugin.hiddenPanel }
        return p.texture ? LoomScenePlugin.hiddenPanel : p.transform
    }

    public func hitTransform(for element: Element) -> CATransform3D? {
        guard element.style.panel3d != .null, element.style.node3d != .null else { return nil }
        guard let p = placements[ObjectIdentifier(element)] else { return PanelPlacement.unreachable }
        return p.hittable ? p.transform : PanelPlacement.unreachable
    }

    func attachLayer(_ c: Element) {
        guard let host = c.renderObject as? CALayer else { return }
        if !triedMetal {
            triedMetal = true
            renderer = Loom3D.headless ? nil : SceneRenderer()
            stats.metal = renderer != nil
            if renderer != nil { enterLive() }
            if renderer == nil && !Loom3D.headless {
                let t = CATextLayer()
                t.string = "3D needs Metal"
                t.fontSize = 13
                t.alignmentMode = .center
                t.foregroundColor = CGColor.loomSecondaryLabel
                t.contentsScale = windowScale(view)
                hostStorage.fallback = t
            }
        }
        let layer: CALayer? = renderer?.layer ?? hostStorage.fallback
        guard let l = layer else { return }
        if l.superlayer !== host {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            host.addSublayer(l)
            CATransaction.commit()
            needsDraw = true
        }
        let frame = l === hostStorage.fallback ? CGRect(x: 0, y: max(0, host.bounds.height / 2 - 9), width: host.bounds.width, height: 18) : host.bounds
        if l.frame != frame {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            l.frame = frame
            CATransaction.commit()
            needsDraw = true
        }
    }

    @_spi(LoomTools) public func withSnapshot<T>(_ capture: () -> T) -> T? {
        guard let still = still() else { return nil }
        let extraStills = extras.compactMap { $0.still() }
        defer {
            still.removeFromSuperlayer()
            extraStills.forEach { $0.removeFromSuperlayer() }
        }
        return capture()
    }

    func still() -> CALayer? {
        guard let renderer, let view, let parent = renderer.layer.superlayer else { return nil }
        renderer.setLinear(scene.linear)
        let scale = backingScale(view)
        let dimensions = renderer.resize(size, scale: scale, textureCap: scene.limits.textureBytes, tiltShift: config.tiltShift != nil)
        guard dimensions.width > 0, dimensions.height > 0 else { return nil }
        let (width, height) = ScenePluginPolicy.textureSize(width: dimensions.width, height: dimensions.height)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: renderer.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .managed
        guard let texture = renderer.metal.device.makeTexture(descriptor: descriptor) else { return nil }
        let draws = stats.draws
        render(dt: 0, snapshot: texture)
        let rowBytes = LoomBitmap.rowBytes(width)
        guard stats.draws > draws,
              let total = LoomTexturePixels.bufferSize(height: height, bytesPerRow: rowBytes),
              let buffer = renderer.metal.queue.makeCommandBuffer(),
              let blit = buffer.makeBlitCommandEncoder() else { return nil }
        blit.synchronize(resource: texture)
        blit.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        guard buffer.status == .completed else { return nil }
        var pixels = [UInt8](repeating: 0, count: total)
        texture.getBytes(&pixels, bytesPerRow: rowBytes, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                                  space: space, bitmapInfo: CGBitmapInfo(rawValue: LoomBitmap.bgra),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        let still = CALayer()
        still.frame = renderer.layer.frame
        still.contents = image
        parent.insertSublayer(still, above: renderer.layer)
        return still
    }

    func render(dt: Double, updated: Bool = false, snapshot: MTLTexture? = nil) {
        needsDraw = false
        guard container != nil, size.width >= 1, size.height >= 1 else { return }
        if !updated { scene.update() }
        updateCamera(dt: dt)
        if usesPanels { placePanels() }
        if hoverPoint != nil, let view, handlers.contains("hover3d") { updateHover(view, deferred: true) }
        guard let r = renderer, let view else { return }
        r.stats.drawableWaitMs = 0
        r.setLinear(scene.linear)
        let scale = backingScale(view)
        let ascii = (scene.linear || r.asciiUnavailable ? nil : config.ascii).map { AsciiFrame(config: $0, background: config.background, fogColor: config.fogColor ?? config.background, time: Float(scene.time), scale: Float(r.layer.contentsScale)) }
        guard r.resize(size, scale: scale, textureCap: scene.limits.textureBytes, ascii: ascii != nil, tiltShift: config.tiltShift != nil) != .zero else { return }
        let shadows = uniforms.lightDir.w > 0.5
        if shadows { r.ensureShadowMap(LoomScenePlugin.shadowMapSize) }
        let bg = panelsBehind ? 0 : config.background
        let color = ScenePluginPolicy.premultipliedClearRGBA(packedBGRA: bg)
        let clear = MTLClearColor(red: color.r, green: color.g, blue: color.b, alpha: color.a)
        let panels = usesPanels ? panelDraws(scale: scale) : []
        if usesPanels { stats.panelTextureBytes = panelTextures.values.reduce(0) { $0 + $1.bytes } }
        var frame = ascii
        frame?.scale = Float(r.layer.contentsScale)
        if frame != nil {
            let (rects, level) = asciiDetailRects()
            frame?.fineRects = rects
            frame?.fineLevel = level
        }
        let targetWidth = snapshot.map { CGFloat($0.width) } ?? r.layer.drawableSize.width
        let tiltShift = config.tiltShift.map { TiltShiftFrame(effect: $0, pixelsPerPoint: Float(targetWidth / size.width)) }
        r.relaysDrawables = stopFrames != nil
        let drew = r.draw(scene, uniforms: &uniforms, planes: planes, clear: clear, shadows: shadows, triangleCap: scene.limits.triangles, panels: panels, snapshot: snapshot, ascii: frame, textureCap: scene.limits.textureBytes, tiltShift: tiltShift)
        if drew { stats.draws += 1 }
        if r.relaysDrawables {
            let skipped = !drew && r.drawablePending
            skippedFrames = skippedFrames << 1 | (skipped ? 1 : 0)
            if skipped, skippedFrames.nonzeroBitCount >= Self.sustainedSkips { view.noteSkippedFrame() }
        }
        if r.resourcesPending, stopFrames == nil, snapshot == nil {
            needsDraw = true
            schedule()
        }
        let s = r.stats
        stats.nodes = scene.nodes.count
        stats.drawCalls = s.drawCalls
        stats.instances = s.instances
        stats.triangles = s.triangles
        stats.culled = s.culled
        stats.skipped = s.skipped
        stats.gpuMs = s.gpuMs
        stats.drawableBytes = s.drawableBytes
        stats.drawableWaitMs = s.drawableWaitMs
    }

    @_spi(Benchmark) public var uploadedMeshBytes: Int { renderer?.metal.uploadedMeshBytes ?? 0 }

    private func makeBenchmarkTexture(_ renderer: SceneRenderer) -> MTLTexture? {
        let size = renderer.layer.drawableSize
        let (width, height) = ScenePluginPolicy.textureSize(width: size.width, height: size.height)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: renderer.pixelFormat, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        return renderer.metal.device.makeTexture(descriptor: d)
    }

    @_spi(Benchmark) public func gpuThroughput(frames: Int) -> (msPerFrame: Double, gpuMs: [Double]) {
        guard let renderer, frames > 0, let target = makeBenchmarkTexture(renderer) else { return (0, []) }
        var gpu: [Double] = []
        renderer.waitIdle()
        let t0 = mediaTime()
        for _ in 0..<frames {
            render(dt: 1.0 / 120, snapshot: target)
            gpu.append(renderer.lastGPUMs)
        }
        renderer.waitIdle()
        return (ScenePluginPolicy.msPerFrame(elapsed: mediaTime() - t0, frames: frames), gpu)
    }

    @_spi(Benchmark) public func gpuMemory() -> String {
        var modelGPU = 0, modelCPU = 0, textureGPU = 0, textureCPU = 0, meshGPU = 0, meshCPU = 0
        var assets = Set<ObjectIdentifier>(), meshes = Set<ObjectIdentifier>()
        var perAsset: [(String, Int)] = []
        for n in scene.nodes {
            if let a = n.modelAsset, assets.insert(ObjectIdentifier(a)).inserted {
                var bytes = 0
                for s in a.submeshes {
                    modelCPU += s.vertices.capacity * MemoryLayout<ModelVertex3D>.stride + s.indices.capacity * MemoryLayout<UInt32>.stride
                    if let g = s.gpu { bytes += g.vertices.allocatedSize + g.indices.allocatedSize }
                }
                for t in a.textures {
                    textureCPU += t.pixels.count
                    if let g = t.gpu { textureGPU += g.allocatedSize; bytes += g.allocatedSize }
                }
                modelGPU += bytes
                perAsset.append((a.id, bytes))
            }
            if let m = n.mesh, meshes.insert(ObjectIdentifier(m)).inserted {
                meshCPU += (m.data?.vertices.capacity ?? 0) * MemoryLayout<Vertex3D>.stride + (m.data?.indices.capacity ?? 0) * MemoryLayout<UInt32>.stride + (m.terrainWords?.capacity ?? 0) * 4
                if let g = m.gpu { meshGPU += g.vertices.allocatedSize + g.indices.allocatedSize }
            }
        }
        let panels = panelTextures.values.reduce(0) { $0 + $1.bytes }
        let parts = (renderer?.gpuBytes() ?? []) + [("models", modelGPU - textureGPU), ("modelTextures", textureGPU), ("meshes", meshGPU), ("panels", panels)]
        let top = perAsset.sorted { $0.1 > $1.1 }.prefix(6).map { "\($0.0)=\($0.1 >> 10)K" }.joined(separator: " ")
        return parts.map { "\($0.0) \($0.1 >> 10)K" }.joined(separator: ", ") + " | cpu models \(modelCPU >> 10)K textures \(textureCPU >> 10)K meshes \(meshCPU >> 10)K | nodes \(scene.nodes.count) assets \(assets.count) meshes \(meshes.count) | top \(top) | deviceAllocated \((renderer?.metal.device.currentAllocatedSize ?? 0) >> 10)K"
    }

    @_spi(Benchmark) public func terrainMemory() -> String {
        var cpuVertices = 0, cpuIndices = 0, bufferBytes = 0, allocated = 0
        var buffers = Set<ObjectIdentifier>(), meshes = Set<ObjectIdentifier>()
        var countedIndices = false, countedQuads = false
        var heights = 0, ranges = 0, chunkObjects = 0
        var owners = Set<ObjectIdentifier>()
        for owner in scene.terrains {
            guard let terrain = owner.terrain else { continue }
            if owners.insert(ObjectIdentifier(terrain.asset)).inserted {
                heights += (terrain.grid.samples?.heights.capacity ?? 0) * MemoryLayout<Float>.stride
                ranges += (terrain.asset.initialRanges?.capacity ?? 0) * MemoryLayout<SIMD2<Float>>.stride
            }
            chunkObjects += terrain.chunks.count * class_getInstanceSize(Node3D.self)
            for tile in terrain.chunks.compactMap(\.mesh) + Array(terrain.asset.meshes.values) {
                let entry = tile.terrainPage ?? tile
                guard meshes.insert(ObjectIdentifier(entry)).inserted else { continue }
                cpuVertices += (entry.terrainWords?.capacity ?? 0) * MemoryLayout<UInt32>.stride
                if let data = entry.data {
                    cpuVertices += data.vertices.capacity * MemoryLayout<Vertex3D>.stride
                    if !entry.sharedTerrainIndices { cpuIndices += data.indices.capacity * MemoryLayout<UInt32>.stride }
                }
                if entry.sharedTerrainIndices && !countedIndices {
                    countedIndices = true
                    cpuIndices += TerrainTile.stripIndices.capacity * MemoryLayout<UInt16>.stride
                }
                if entry.packedQuads && !countedQuads {
                    countedQuads = true
                    cpuIndices += TerrainTile.quadIndices.capacity * MemoryLayout<UInt16>.stride
                }
                if let gpu = entry.gpu {
                    for buffer in [gpu.vertices, gpu.indices] where buffers.insert(ObjectIdentifier(buffer)).inserted {
                        bufferBytes += buffer.length
                        allocated += buffer.allocatedSize
                    }
                }
            }
        }
        return "cpuVertices \(cpuVertices) cpuIndices \(cpuIndices) gpuBuffers \(buffers.count) gpuLengths \(bufferBytes) gpuAllocated \(allocated) deviceAllocated \(renderer?.metal.device.currentAllocatedSize ?? 0) drawableBytes \(stats.drawableBytes) sampleBytes \(heights) rangeBytes \(ranges) chunkObjects \(chunkObjects) worldBytes \(physics?.world.memoryBytes ?? 0)"
    }

    func local(_ p: CGPoint, _ view: LoomView) -> CGPoint? {
        guard let c = container, let l = c.renderObject as? CALayer else { return nil }
        let q = l.convert(p, from: view.contentLayer)
        guard l.bounds.contains(q) else { return nil }
        return CGPoint(x: q.x - l.bounds.minX, y: q.y - l.bounds.minY)
    }
}

final class PanelTexture {
    var surfaces: [IOSurface] = []
    var textures: [MTLTexture] = []
    var current = -1
    var pixelWidth = 0
    var pixelHeight = 0
    var scale: CGFloat = 0
    var dirty = true
    var animateUntil: Double = 0
    var rasters = 0

    var bytes: Int { pixelWidth * pixelHeight * 4 * surfaces.count }

    func ensure(width: Int, height: Int, device: MTLDevice) -> Bool {
        guard (1...16_384).contains(width), (1...16_384).contains(height) else { return false }
        if width == pixelWidth && height == pixelHeight && surfaces.count == 2 { return true }
        surfaces = []
        textures = []
        current = -1
        pixelWidth = width
        pixelHeight = height
        dirty = true
        for _ in 0..<2 {
            let props: [IOSurfacePropertyKey: Any] = [.width: width, .height: height, .bytesPerElement: 4, .pixelFormat: UInt32(0x4247_5241)]
            guard let s = IOSurface(properties: props) else { return false }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
            d.usage = .shaderRead
            guard let t = device.makeTexture(descriptor: d, iosurface: s, plane: 0) else { return false }
            surfaces.append(s)
            textures.append(t)
        }
        return true
    }

    func raster(_ layer: CALayer, size: CGSize, presentation: Bool) {
        guard surfaces.count == 2 else { return }
        let next = (current + 1) % 2
        let s = surfaces[next]
        guard s.width == pixelWidth, s.height == pixelHeight, s.bytesPerElement == 4,
              s.bytesPerRow >= pixelWidth * 4, pixelHeight <= s.allocationSize / s.bytesPerRow,
              s.lock(options: [], seed: nil) == 0 else { return }
        defer { s.unlock(options: [], seed: nil) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: s.baseAddress, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: s.bytesPerRow, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        ctx.clear(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
        ctx.scaleBy(x: CGFloat(pixelWidth) / max(1, size.width), y: -CGFloat(pixelHeight) / max(1, size.height))
        let source = presentation ? (layer.presentation() ?? layer) : layer
        source.render(in: ctx)
        current = next
        rasters += 1
    }
}

extension LoomScenePlugin {
    static let panelAnimationSeconds = 0.45
    static var panelRasterBudget: CFTimeInterval = 0.004
    static let panelTextureCap: [LoomTrust: Int] = [.untrusted: 8 << 20, .user: 32 << 20, .app: 64 << 20]
    static let hiddenPanel = CATransform3DMakeScale(0, 0, 1)

    func markTouchedPanels(_ view: LoomView) {
        let touched = view.takeTouchedPanels3D()
        guard !touched.isEmpty, !panelTextures.isEmpty else { return }
        let now = CACurrentMediaTime()
        for e in touched {
            guard let t = panelTextures[ObjectIdentifier(e)] else { continue }
            t.dirty = true
            t.animateUntil = now + LoomScenePlugin.panelAnimationSeconds
        }
    }

    func panelContentsChanged() {
        guard !panelTextures.isEmpty else { return }
        for t in panelTextures.values { t.dirty = true }
        needsDraw = true
        schedule()
    }

    static func layerTreeAnimates(_ root: CALayer) -> Bool {
        var stack = [root]
        var visited = 0
        while let layer = stack.popLast() {
            if let keys = layer.animationKeys(), !keys.isEmpty { return true }
            visited += 1
            if visited > 4096 { return true }
            if let mask = layer.mask { stack.append(mask) }
            if let sublayers = layer.sublayers { stack.append(contentsOf: sublayers) }
        }
        return false
    }

    var panelAnimating: Bool {
        guard !panelTextures.isEmpty else { return false }
        if panelRastersDeferred { return true }
        let now = CACurrentMediaTime()
        return panelTextures.values.contains { $0.animateUntil > now }
    }

    func panelDraws(scale backing: CGFloat) -> [PanelDraw] {
        guard let r = renderer, let view else { return [] }
        let textured = scene.panels.filter { $0.panelMode == 1 && $0.shown }
        if textured.isEmpty {
            if !panelTextures.isEmpty { panelTextures.removeAll() }
            return []
        }
        var area: CGFloat = 0
        for n in textured { if let e = n.element { area += e.frame.width * e.frame.height } }
        let cap = CGFloat(LoomScenePlugin.panelTextureCap[view.trust] ?? (8 << 20))
        var s = backing.isFinite ? min(max(0.25, backing), 8) : 1
        if area * s * s * 8 > cap { s = max(0.25, (cap / max(1, area * 8)).squareRoot()) }
        let now = CACurrentMediaTime()
        var out: [PanelDraw] = []
        var live = Set<ObjectIdentifier>()
        var ready: [(node: Node3D, element: Element, layer: CALayer, texture: PanelTexture)] = []
        for n in textured {
            guard let e = n.element, let l = e.renderObject as? CALayer, e.frame.width >= 1, e.frame.height >= 1 else { continue }
            let id = ObjectIdentifier(e)
            live.insert(id)
            let t = panelTextures[id] ?? PanelTexture()
            panelTextures[id] = t
            let width = (e.frame.width * s).rounded(.up), height = (e.frame.height * s).rounded(.up)
            guard width >= 1, width <= 16_384, height >= 1, height <= 16_384, width * height * 8 <= cap else { continue }
            guard t.ensure(width: Int(width), height: Int(height), device: r.metal.device) else { continue }
            ready.append((n, e, l, t))
        }
        var rastered = 0
        panelRastersDeferred = false
        for item in ready.sorted(by: { ($0.texture.current < 0 ? 0 : 1) < ($1.texture.current < 0 ? 0 : 1) }) {
            let t = item.texture
            guard t.dirty || t.current < 0 || t.animateUntil > now else { continue }
            guard rastered == 0 || CACurrentMediaTime() - now < LoomScenePlugin.panelRasterBudget else {
                panelRastersDeferred = true
                continue
            }
            let animating = t.animateUntil > now && LoomScenePlugin.layerTreeAnimates(item.layer)
            t.raster(item.layer, size: item.element.frame.size, presentation: animating)
            t.dirty = false
            if !animating { t.animateUntil = 0 }
            rastered += 1
        }
        for (n, e, _, t) in ready {
            guard t.current >= 0 else { continue }
            let units = PanelPlacement.units(panelWidth: n.panelWidth, width: e.frame.width)
            var m = n.world
            m.columns.0 *= Float(e.frame.width) * units
            m.columns.1 *= Float(e.frame.height) * units
            let params = UInt32(n.material == 0 ? 0 : 1) | (n.castShadow ? 4 : 0) | (n.receiveShadow ? 8 : 0) | UInt32(n.roughness) << 8 | UInt32(n.asciiStyle) << 28 | r.asciiBits(n)
            let bevel = n.panelBevel > 0 ? min(0.5, n.panelBevel / max(1e-6, Float(e.frame.width) * units)) : 0
            out.append(PanelDraw(instance: Instance3D(m: m, color: n.color, params: params), texture: t.textures[t.current], bevel: bevel, shade: n.panelShade))
        }
        if live.count != panelTextures.count { panelTextures = panelTextures.filter { live.contains($0.key) } }
        return out
    }
}
