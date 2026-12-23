import Foundation
import LoomCore
import LoomUI
import QuartzCore
import LoomSIMD

extension MeshEntry {
    var gpu: GPUMesh? { upload as? GPUMesh }
}

extension TerrainBaseVertices {
    var buffer: MTLBuffer? { (upload as? GPUMesh)?.vertices }
}

extension LoomMaterialTextures: MaterialInputs3D {}

extension ModelTexture3D {
    var gpu: MTLTexture? {
        get { gpuStorage as? MTLTexture }
        set { gpuStorage = newValue }
    }
}

final class GPUMesh: TerrainUpload3D {
    let vertices: MTLBuffer
    let indices: MTLBuffer
    let indexCount: Int

    let primitive: MTLPrimitiveType
    let indexType: MTLIndexType

    var vertexBytes: Int { vertices.length }

    init?(_ entry: MeshEntry, device: MTLDevice, indices sharedIndices: MTLBuffer?) {
        guard entry.triangles > 0 else { return nil }
        let vertexBuffer: MTLBuffer?
        if let words = entry.terrainWords {
            vertexBuffer = device.makeBuffer(bytes: words, length: words.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        } else if let data = entry.data, data.isValidForUpload {
            let vertices = data.vertices
            vertexBuffer = device.makeBuffer(bytes: vertices, length: vertices.count * MemoryLayout<Vertex3D>.stride, options: .storageModeShared)
        } else { return nil }
        let indexBuffer: MTLBuffer?
        if let sharedIndices { indexBuffer = sharedIndices }
        else if let indices = entry.data?.indices, !indices.isEmpty {
            indexBuffer = device.makeBuffer(bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        } else { return nil }
        let count = entry.sharedTerrainIndices ? TerrainTile.stripIndices.count : entry.triangles * 3
        let stride = sharedIndices == nil ? MemoryLayout<UInt32>.stride : MemoryLayout<UInt16>.stride
        guard let v = vertexBuffer, let i = indexBuffer, count <= i.length / stride else { return nil }
        vertices = v
        indices = i
        primitive = entry.sharedTerrainIndices ? .triangleStrip : .triangle
        indexType = sharedIndices == nil ? .uint32 : .uint16
        indexCount = count
    }
}

final class GPUSkinnedMesh: ModelUpload3D {
    let vertices: MTLBuffer
    let indices: MTLBuffer
    let indexCount: Int

    init?(_ submesh: ModelSubmesh3D, device: MTLDevice) {
        guard !submesh.indices.isEmpty, !submesh.vertices.isEmpty,
              let v = device.makeBuffer(bytes: submesh.vertices, length: submesh.vertices.count * MemoryLayout<ModelVertex3D>.stride, options: .storageModeShared),
              let i = device.makeBuffer(bytes: submesh.indices, length: submesh.indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared) else { return nil }
        vertices = v
        indices = i
        indexCount = submesh.indices.count
    }
}

final class ParticleHeightTexture3D {
    let field = ParticleHeights3D()
    private(set) var texture: MTLTexture?
    private var uploaded = false

    func update(scene: Scene3DModel, center: SIMD2<Float>, extent: Float, device: MTLDevice) -> MTLTexture? {
        let side = ParticleHeights3D.side
        if field.update(scene: scene, center: center, extent: extent) { uploaded = false }
        if texture == nil {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: side, height: side, mipmapped: false)
            d.usage = .shaderRead
            d.storageMode = .managed
            texture = device.makeTexture(descriptor: d)
            uploaded = false
        }
        if !uploaded, let texture {
            texture.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: field.heights, bytesPerRow: side * 4)
            uploaded = true
        }
        return texture
    }
}

extension ModelSubmesh3D {
    var gpu: GPUSkinnedMesh? { upload as? GPUSkinnedMesh }
}

struct Instance3D {
    var m: M4
    var color: UInt32
    var params: UInt32
    var boneOffset: UInt32 = 0
    var boneCount: UInt32 = 0
}

struct PanelDraw {
    var instance: Instance3D
    var texture: MTLTexture
    var bevel: Float = 0
    var shade: Float = 1
}

struct Uniforms3D {
    var viewProj = M4(diagonal: F4(1, 1, 1, 1))
    var lightViewProj = M4(diagonal: F4(1, 1, 1, 1))
    var camPos = F4(0, 0, 0, 0)
    var lightDir = F4(0, -1, 0, 0)
    var lightColor = F4(0, 0, 0, 0)
    var ambient = F4(0, 0, 0, 0)
    var fogColor = F4(0, 0, 0, 0)
    var fog = F4(0, 0, 0, 0)
    var pointPos: (F4, F4, F4, F4) = (.zero, .zero, .zero, .zero)
    var pointColor: (F4, F4, F4, F4) = (.zero, .zero, .zero, .zero)
    var clock = F4.zero
    var ripples: (F4, F4, F4, F4) = (.zero, .zero, .zero, .zero)
    var shadow = F4(0, 0.0015, 0.65, 1)
    var occluders = SIMD64<Float>()
    var pushers = SIMD16<Float>()
    var camRight = F4(1, 0, 0, 0)
    var camUp = F4(0, 1, 0, 0)
    var wind = F4.zero
    var weather = F4(0, 0, 1, 0)
    var clouds = F4.zero
    var cloudDrift = F4.zero
    var phases = F4.zero
}

public struct Frame3DStats {
    public var drawCalls = 0
    public var instances = 0
    public var culled = 0
    public var triangles = 0
    public var skipped = 0
    public var gpuMs: Double = 0
    public var drawableBytes = 0
    public var drawableWaitMs: Double = 0
}

struct GlyphResources {
    let atlas: GlyphAtlas3D
    let pipelines: GlyphPipelineSet?
    let grassGBuffer: MTLRenderPipelineState?
    let vignette: MTLRenderPipelineState?
    let particles: MTLRenderPipelineState?
    let particlesGBuffer: MTLRenderPipelineState?
    let shadowCutout: MTLRenderPipelineState?
    let shadowCutoutModel: MTLRenderPipelineState?
}

struct GlyphPipelineSet {
    let main: MTLRenderPipelineState
    let model: MTLRenderPipelineState?
    let terrain: MTLRenderPipelineState?
    let grass: MTLRenderPipelineState?
}

struct ScenePipelineSet {
    let main: MTLRenderPipelineState
    let terrain: MTLRenderPipelineState?
    let panel: MTLRenderPipelineState?
    let model: MTLRenderPipelineState?
}

struct AsciiFrame {
    var config: Ascii3DConfig
    var background: UInt32
    var fogColor: UInt32
    var time: Float
    var scale: Float
    var fineRects: [SIMD4<Float>] = []
    var fineLevel = 2
}

struct AsciiNodeSets {
    static let defaults = F4(1, 0, 0, 1)
    static let capacity = 8
    private(set) var sets: [F4] = [AsciiNodeSets.defaults]
    private(set) var tints: [F4] = [.zero]

    mutating func bits(_ key: F4, tint: F4 = .zero) -> UInt32 {
        guard key != AsciiNodeSets.defaults || tint != .zero else { return 0 }
        var index = -1
        for i in sets.indices where sets[i] == key && tints[i] == tint { index = i; break }
        if index < 0 {
            guard sets.count < AsciiNodeSets.capacity else { return 0 }
            index = sets.count
            sets.append(key)
            tints.append(tint)
        }
        return UInt32(index & 3) << 26 | UInt32((index >> 2) & 1) << 31
    }

    mutating func reset() {
        sets = [AsciiNodeSets.defaults]
        tints = [.zero]
    }
}

final class Metal3D {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let main: MTLRenderPipelineState
    let shadow: MTLRenderPipelineState
    let depthLess: MTLDepthStencilState
    let compareSampler: MTLSamplerState
    let memoryless: Bool
    let library: MTLLibrary

    static func supportsMemoryless(_ device: MTLDevice) -> Bool {
        if #available(macOS 10.15, *) { return device.supportsFamily(.apple1) }
        return false
    }

    static func attachmentStorage(memoryless: Bool) -> MTLStorageMode {
        if #available(macOS 11.0, *), memoryless { return .memoryless }
        return .private
    }

    private var preparingTerrain = false
    private let terrainPipelineLock = NSLock()
    private var terrainPipeline: MTLRenderPipelineState?
    var terrainMain: MTLRenderPipelineState? { terrainPipelineLock.withLock { terrainPipeline } }

    private var clearShadowPipeline: MTLRenderPipelineState?
    var shadowClear: MTLRenderPipelineState? { terrainPipelineLock.withLock { clearShadowPipeline } }
    lazy var blankHeights: MTLTexture? = {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: 1, height: 1, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .managed
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [Float(0)], bytesPerRow: 4)
        return t
    }()
    lazy var ignoreDepth: MTLDepthStencilState? = {
        let descriptor = MTLDepthStencilDescriptor()
        descriptor.depthCompareFunction = .always
        descriptor.isDepthWriteEnabled = false
        return device.makeDepthStencilState(descriptor: descriptor)
    }()
    lazy var overwriteDepth: MTLDepthStencilState? = {
        let descriptor = MTLDepthStencilDescriptor()
        descriptor.depthCompareFunction = .always
        descriptor.isDepthWriteEnabled = true
        return device.makeDepthStencilState(descriptor: descriptor)
    }()

    func prepareTerrainPipeline() {
        guard !preparingTerrain else { return }
        preparingTerrain = true
        let clear = MTLRenderPipelineDescriptor()
        clear.vertexFunction = library.makeFunction(name: "loom3dClearShadow")
        clear.depthAttachmentPixelFormat = .depth32Float
        device.makeRenderPipelineState(descriptor: clear) { [weak self] pipeline, _ in
            guard let self else { return }
            self.terrainPipelineLock.withLock { self.clearShadowPipeline = pipeline }
        }
        guard let vertex = library.makeFunction(name: "loom3dTerrainVertex"),
              let fragment = library.makeFunction(name: "loom3dTerrainFragment") else { return }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.depthAttachmentPixelFormat = .depth32Float
        descriptor.rasterSampleCount = Metal3D.sampleCount
        device.makeRenderPipelineState(descriptor: descriptor) { [weak self] pipeline, _ in
            guard let self else { return }
            self.terrainPipelineLock.withLock { self.terrainPipeline = pipeline }
        }
    }

    lazy var panel: MTLRenderPipelineState? = {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "loom3dPanelVertex")
        d.fragmentFunction = library.makeFunction(name: "loom3dPanelFragment")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        d.colorAttachments[0].isBlendingEnabled = true
        d.colorAttachments[0].sourceRGBBlendFactor = .one
        d.colorAttachments[0].sourceAlphaBlendFactor = .one
        d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        d.depthAttachmentPixelFormat = .depth32Float
        d.rasterSampleCount = Metal3D.sampleCount
        return try? device.makeRenderPipelineState(descriptor: d)
    }()
    lazy var modelMain: MTLRenderPipelineState? = {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "loom3dModelVertex")
        d.fragmentFunction = library.makeFunction(name: "loom3dModelFragment")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        d.depthAttachmentPixelFormat = .depth32Float
        d.rasterSampleCount = Metal3D.sampleCount
        return try? device.makeRenderPipelineState(descriptor: d)
    }()
    lazy var modelShadow: MTLRenderPipelineState? = {
        let s = MTLRenderPipelineDescriptor()
        s.vertexFunction = library.makeFunction(name: "loom3dModelShadowVertex")
        s.fragmentFunction = nil
        s.depthAttachmentPixelFormat = .depth32Float
        return try? device.makeRenderPipelineState(descriptor: s)
    }()
    lazy var gbufferPipelines: ScenePipelineSet? = {
        func make(_ vertex: String, _ fragment: String, blend: Bool = false) -> MTLRenderPipelineState? {
            guard let v = library.makeFunction(name: vertex), let f = library.makeFunction(name: fragment) else { return nil }
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = v
            d.fragmentFunction = f
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            d.colorAttachments[1].pixelFormat = .rgba8Unorm
            if blend {
                d.colorAttachments[0].isBlendingEnabled = true
                d.colorAttachments[0].sourceRGBBlendFactor = .one
                d.colorAttachments[0].sourceAlphaBlendFactor = .one
                d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            d.depthAttachmentPixelFormat = .depth32Float
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        guard let main = make("loom3dVertex", "loom3dFragmentG") else { return nil }
        return ScenePipelineSet(main: main, terrain: make("loom3dTerrainVertex", "loom3dTerrainFragmentG"),
                                panel: make("loom3dPanelVertex", "loom3dPanelFragmentG", blend: true), model: make("loom3dModelVertex", "loom3dModelFragmentG"))
    }()
    private let glyphLock = NSLock()
    private var glyphBuilt: GlyphResources?
    private var glyphBuilding = false
    private var glyphFailed = false
    var glyphsUnavailable: Bool { glyphLock.withLock { glyphFailed } }

    var builtGlyphAtlasBytes: Int { glyphLock.withLock { glyphBuilt?.atlas.texture.allocatedSize ?? 0 } }

    static let extraAtlasCacheLimit = 4
    private var extraAtlases: [GlyphAtlas3D] = []
    private var extraBuilding: [UInt32] = []
    private var extraFailed: [UInt32] = []

    func extraGlyphsFailed(_ scalars: [UInt32]) -> Bool { glyphLock.withLock { !extraFailed.isEmpty && extraFailed == scalars } }

    var cachedExtraAtlasBytes: Int { glyphLock.withLock { extraAtlases.reduce(0) { $0 + $1.texture.allocatedSize } } }

    lazy var blankGlyphs: MTLTexture? = {
        let d = MTLTextureDescriptor()
        d.textureType = .type2DArray
        d.pixelFormat = .r8Unorm
        d.width = 1
        d.height = 1
        d.arrayLength = 1
        d.usage = .shaderRead
        d.storageMode = .managed
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, slice: 0, withBytes: [UInt8(0)], bytesPerRow: 1, bytesPerImage: 1)
        return t
    }()

    func extraGlyphAtlas(_ scalars: [UInt32], wait: Bool) -> GlyphAtlas3D? {
        guard !scalars.isEmpty, scalars.count <= LoomGlyphScalars.maxPerScene else { return nil }
        let cached = glyphLock.withLock { () -> GlyphAtlas3D? in
            guard let index = extraAtlases.firstIndex(where: { $0.scalars == scalars }) else { return nil }
            let hit = extraAtlases.remove(at: index)
            extraAtlases.append(hit)
            return hit
        }
        if let cached { return cached }
        func store(_ atlas: GlyphAtlas3D) {
            if let index = extraAtlases.firstIndex(where: { $0.scalars == atlas.scalars }) { extraAtlases.remove(at: index) }
            extraAtlases.append(atlas)
            if extraAtlases.count > Self.extraAtlasCacheLimit { extraAtlases.removeFirst(extraAtlases.count - Self.extraAtlasCacheLimit) }
        }
        if wait {
            guard let built = GlyphAtlas3D(device: device, scalars: scalars) else {
                glyphLock.withLock { extraFailed = scalars }
                return nil
            }
            glyphLock.withLock { store(built) }
            return built
        }
        let starts = glyphLock.withLock { () -> Bool in
            guard extraBuilding.isEmpty, extraFailed != scalars else { return false }
            extraBuilding = scalars
            return true
        }
        if starts {
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                let built = GlyphAtlas3D(device: device, scalars: scalars)
                glyphLock.withLock {
                    if let built { store(built) } else { extraFailed = scalars }
                    extraBuilding = []
                }
            }
        }
        return nil
    }

    func glyphResources(wait: Bool) -> GlyphResources? {
        if let ready = glyphLock.withLock({ glyphBuilt }) { return ready }
        if wait {
            let built = makeGlyphResources()
            return glyphLock.withLock {
                if glyphBuilt == nil { glyphBuilt = built }
                if built == nil { glyphFailed = true }
                return glyphBuilt
            }
        }
        let starts = glyphLock.withLock { () -> Bool in
            guard !glyphBuilding, !glyphFailed else { return false }
            glyphBuilding = true
            return true
        }
        if starts {
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                let built = makeGlyphResources()
                glyphLock.withLock {
                    if glyphBuilt == nil { glyphBuilt = built }
                    if built == nil { glyphFailed = true }
                    glyphBuilding = false
                }
            }
        }
        return nil
    }

    private func makeGlyphResources() -> GlyphResources? {
        guard let atlas = GlyphAtlas3D(device: device) else { return nil }
        func makeShadow(_ vertex: String) -> MTLRenderPipelineState? {
            guard let v = library.makeFunction(name: vertex), let f = library.makeFunction(name: "loom3dShadowFragmentGlyph") else { return nil }
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = v
            d.fragmentFunction = f
            d.depthAttachmentPixelFormat = .depth32Float
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        func make(_ vertex: String, _ fragment: String, gbuffer: Bool = false) -> MTLRenderPipelineState? {
            guard let v = library.makeFunction(name: vertex), let f = library.makeFunction(name: fragment) else { return nil }
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = v
            d.fragmentFunction = f
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            if gbuffer { d.colorAttachments[1].pixelFormat = .rgba8Unorm } else { d.rasterSampleCount = Metal3D.sampleCount }
            d.depthAttachmentPixelFormat = .depth32Float
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        let pipelines = make("loom3dVertexGlyph", "loom3dFragmentGlyph").map {
            GlyphPipelineSet(main: $0, model: make("loom3dModelVertexGlyph", "loom3dModelFragmentGlyph"),
                             terrain: make("loom3dTerrainVertex", "loom3dTerrainFragmentGlyph"), grass: make("loom3dGrassVertex", "loom3dGrassFragment"))
        }
        if pipelines == nil { NSLog("Loom3D: the glyph material shaders don't compile, so glyph materials draw as lambert") }
        var vignette: MTLRenderPipelineState?
        if let v = library.makeFunction(name: "loom3dVignetteVertex"), let f = library.makeFunction(name: "loom3dVignetteFragment") {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = v
            d.fragmentFunction = f
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            d.colorAttachments[0].isBlendingEnabled = true
            d.colorAttachments[0].sourceRGBBlendFactor = .zero
            d.colorAttachments[0].destinationRGBBlendFactor = .sourceColor
            d.colorAttachments[0].sourceAlphaBlendFactor = .zero
            d.colorAttachments[0].destinationAlphaBlendFactor = .one
            d.depthAttachmentPixelFormat = .depth32Float
            d.rasterSampleCount = Metal3D.sampleCount
            vignette = try? device.makeRenderPipelineState(descriptor: d)
        }
        return GlyphResources(atlas: atlas, pipelines: pipelines, grassGBuffer: make("loom3dGrassVertex", "loom3dGrassFragmentG", gbuffer: true), vignette: vignette,
                              particles: make("loom3dParticlesVertex", "loom3dGrassFragment"), particlesGBuffer: make("loom3dParticlesVertex", "loom3dGrassFragmentG", gbuffer: true),
                              shadowCutout: makeShadow("loom3dShadowVertexGlyph"), shadowCutoutModel: makeShadow("loom3dModelShadowVertexGlyph"))
    }
    lazy var linearSampler: MTLSamplerState? = {
        let d = MTLSamplerDescriptor()
        d.minFilter = .linear
        d.magFilter = .linear
        d.sAddressMode = .clampToEdge
        d.tAddressMode = .clampToEdge
        return device.makeSamplerState(descriptor: d)
    }()
    lazy var repeatSampler: MTLSamplerState? = {
        let d = MTLSamplerDescriptor()
        d.minFilter = .linear
        d.magFilter = .linear
        d.sAddressMode = .repeat
        d.tAddressMode = .repeat
        return device.makeSamplerState(descriptor: d)
    }()
    lazy var whiteTexture: MTLTexture? = {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        var px: UInt32 = 0xFFFF_FFFF
        t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &px, bytesPerRow: 4)
        return t
    }()
    lazy var card: MeshEntry = MeshEntry(Primitives.card())
    lazy var bevelCard: MeshEntry = MeshEntry(Primitives.cardGrid(40))
    static let sampleCount = 4

    static var sharedState: Metal3D?
    static var failed = false
    public static var disabled = false

    static func shared() -> Metal3D? {
        if let s = sharedState { return s }
        if failed || disabled { return nil }
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { failed = true; return nil }
        do {
            var interpolation: String?
            if #available(macOS 11.0, *), device.supportsFamily(.apple7), device.supportsShaderBarycentricCoordinates {
                interpolation = "#define TERRAIN_BARYCENTRICS 1\n"
            }
            let library: MTLLibrary
            if let interpolation, let specialized = try? device.makeLibrary(source: interpolation + Metal3D.source, options: nil) {
                library = specialized
            } else {
                library = try device.makeLibrary(source: Metal3D.source, options: nil)
            }
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: "loom3dVertex")
            d.fragmentFunction = library.makeFunction(name: "loom3dFragment")
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            d.depthAttachmentPixelFormat = .depth32Float
            d.rasterSampleCount = sampleCount
            let main = try device.makeRenderPipelineState(descriptor: d)
            let s = MTLRenderPipelineDescriptor()
            s.vertexFunction = library.makeFunction(name: "loom3dShadowVertex")
            s.fragmentFunction = nil
            s.depthAttachmentPixelFormat = .depth32Float
            let shadow = try device.makeRenderPipelineState(descriptor: s)
            let ds = MTLDepthStencilDescriptor()
            ds.depthCompareFunction = .less
            ds.isDepthWriteEnabled = true
            guard let depthLess = device.makeDepthStencilState(descriptor: ds) else { failed = true; return nil }
            let sd = MTLSamplerDescriptor()
            sd.minFilter = .linear
            sd.magFilter = .linear
            sd.compareFunction = .less
            sd.sAddressMode = .clampToEdge
            sd.tAddressMode = .clampToEdge
            guard let sampler = device.makeSamplerState(descriptor: sd) else { failed = true; return nil }
            let r = Metal3D(device: device, queue: queue, main: main, shadow: shadow, depthLess: depthLess, compareSampler: sampler, memoryless: Metal3D.supportsMemoryless(device), library: library)
            sharedState = r
            return r
        } catch {
            failed = true
            return nil
        }
    }

    init(device: MTLDevice, queue: MTLCommandQueue, main: MTLRenderPipelineState, shadow: MTLRenderPipelineState, depthLess: MTLDepthStencilState, compareSampler: MTLSamplerState, memoryless: Bool, library: MTLLibrary) {
        self.library = library
        self.device = device
        self.queue = queue
        self.main = main
        self.shadow = shadow
        self.depthLess = depthLess
        self.compareSampler = compareSampler
        self.memoryless = memoryless
    }

    private var terrainIndices: MTLBuffer?
    private var quadIndices: MTLBuffer?
    var uploadedMeshBytes = 0

    private var materialPipelines: [String: MTLRenderPipelineState] = [:]
    private var materialFailures: Set<String> = []

    func materialPipeline(_ name: String, library key: Int?) -> MTLRenderPipelineState? {
        let cacheKey = "\(key ?? 0):\(name)"
        if let p = materialPipelines[cacheKey] { return p }
        guard !materialFailures.contains(cacheKey), let fragment = LoomShaders.materialFunction(name, library: key),
              let vertex = library.makeFunction(name: "loom3dVertex") else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = vertex
        d.fragmentFunction = fragment
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        d.depthAttachmentPixelFormat = .depth32Float
        d.rasterSampleCount = Metal3D.sampleCount
        guard let p = try? device.makeRenderPipelineState(descriptor: d) else {
            materialFailures.insert(cacheKey)
            return nil
        }
        materialPipelines[cacheKey] = p
        return p
    }

    func gpu(_ m: MeshEntry) -> GPUMesh? {
        if let g = m.gpu { return g }
        let needsIndices = m.sharedTerrainIndices && terrainIndices == nil
        if needsIndices {
            let indices = TerrainTile.stripIndices
            terrainIndices = device.makeBuffer(bytes: indices, length: indices.count * MemoryLayout<UInt16>.stride, options: .storageModeShared)
            guard let terrainIndices else { return nil }
            uploadedMeshBytes += terrainIndices.length
        }
        if m.packedQuads && quadIndices == nil {
            let indices = TerrainTile.quadIndices
            quadIndices = device.makeBuffer(bytes: indices, length: indices.count * MemoryLayout<UInt16>.stride, options: .storageModeShared)
            guard let quadIndices else { return nil }
            uploadedMeshBytes += quadIndices.length
        }
        let indices = m.sharedTerrainIndices ? terrainIndices : m.packedQuads ? quadIndices : nil
        guard let g = GPUMesh(m, device: device, indices: indices) else { return nil }
        if m.terrainUpload { m.data = nil; m.terrainWords = nil }
        uploadedMeshBytes += g.vertices.length + (indices == nil ? g.indices.length : 0)
        m.upload = g
        return g
    }

    func gpu(_ s: ModelSubmesh3D) -> GPUSkinnedMesh? {
        if let g = s.gpu { return g }
        guard let g = GPUSkinnedMesh(s, device: device) else { return nil }
        s.upload = g
        return g
    }

    func gpu(_ t: ModelTexture3D) -> MTLTexture? {
        if let g = t.gpu { return g }
        guard t.width > 0, t.height > 0, t.width <= Int.max / 4 / t.height,
              t.pixels.count == t.width * t.height * 4 else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: t.width, height: t.height, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: d) else { return nil }
        t.pixels.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress else { return }
            tex.replace(region: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0, withBytes: ptr, bytesPerRow: t.width * 4)
        }
        t.gpu = tex
        return tex
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct V { packed_float3 p; char4 n; uchar4 c; };
    struct ModelV { float4 posU; float4 normV; float4 weights; ushort4 joints; uint2 pad; };
    struct Inst { float4x4 m; uint color; uint params; uint boneOffset; uint boneCount; };
    struct U {
        float4x4 viewProj; float4x4 lightViewProj; float4 camPos; float4 lightDir; float4 lightColor; float4 ambient;
        float4 fogColor; float4 fog; float4 pointPos[4]; float4 pointColor[4]; float4 clock; float4 ripples[4]; float4 shadow; float4 occluders[16]; float4 pushers[4]; float4 camRight; float4 camUp; float4 wind; float4 weather; float4 clouds; float4 cloudDrift; float4 phases;
    };

    constant float loom3dWrap = 4096.0;
    constant float loom3dGustW1 = 6.2831853 * 847.0 / 4096.0;
    constant float loom3dGustW2 = 6.2831853 * 1890.0 / 4096.0;

    struct LoomPhase { uint whole; float part; };

    static LoomPhase loom3dPhase(float wraps, float lo, float rate, float extra) {
        float scaled = loom3dWrap * rate;
        float n = floor(scaled);
        float wf = wraps * (scaled - n);
        float m = floor(wf);
        float x = (wf - m) + lo * rate + extra;
        float fx = floor(x);
        LoomPhase p;
        p.whole = uint(wraps) * uint(n) + uint(m) + uint(int(fx));
        p.part = x - fx;
        return p;
    }

    static uint loom3dHashCell(int2 c) {
        uint h = uint(c.x) * 0x8da6b343u + uint(c.y) * 0xd8163841u;
        h ^= h >> 15; h *= 0x2c1b3c6du; h ^= h >> 12; h *= 0x297a2d39u; h ^= h >> 15;
        return h;
    }

    static float loom3dValueNoise(float2 p) {
        float2 i = floor(p), f = fract(p);
        float2 s = f * f * (3.0 - 2.0 * f);
        int2 c = int2(i);
        float a = float(loom3dHashCell(c) & 0xffffu) / 65535.0;
        float b = float(loom3dHashCell(c + int2(1, 0)) & 0xffffu) / 65535.0;
        float d = float(loom3dHashCell(c + int2(0, 1)) & 0xffffu) / 65535.0;
        float e = float(loom3dHashCell(c + int2(1, 1)) & 0xffffu) / 65535.0;
        return mix(mix(a, b, s.x), mix(d, e, s.x), s.y);
    }

    static float loom3dCloud(float3 world, constant U &u) {
        if (u.clouds.x <= 0.0 || u.clouds.w <= 0.0) { return 1.0; }
        float2 p = (world.xz + u.cloudDrift.xy) / max(u.clouds.y, 0.5);
        float n = loom3dValueNoise(p) * 0.65 + loom3dValueNoise(p * 2.13 + 17.3) * 0.35;
        float edge = mix(0.02, 0.3, u.clouds.z);
        float mask = smoothstep(1.0 - u.clouds.x - edge, 1.0 - u.clouds.x + edge, n);
        return 1.0 - u.clouds.w * mask;
    }

    static float loom3dShadowAt(float3 world, float3 N, constant U &u, depth2d<float> shadowMap, sampler ss) {
        float4 lp = u.lightViewProj * float4(world + N * u.shadow.x * 1.5, 1.0);
        float3 p = lp.xyz / lp.w;
        float2 uv = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
        if (any(uv <= float2(0.0)) || any(uv >= float2(1.0)) || p.z >= 1.0) { return 1.0; }
        float z = p.z - u.shadow.y;
        float2 edge = min(uv, 1.0 - uv);
        float fade = saturate(min(edge.x, edge.y) * 24.0);
        float o = 0.75 / u.fog.w;
        float sum = shadowMap.sample_compare(ss, uv + float2(-o, -o), z) + shadowMap.sample_compare(ss, uv + float2(o, -o), z)
                  + shadowMap.sample_compare(ss, uv + float2(-o, o), z) + shadowMap.sample_compare(ss, uv + float2(o, o), z);
        return mix(1.0, sum * 0.25, fade);
    }

    static float loom3dCapsuleOcclusion(float3 p, float3 n, constant U &u) {
        float keep = 1.0;
        int count = int(u.clock.w);
        for (int k = 0; k < count; k++) {
            float3 a = u.occluders[2 * k].xyz, b = u.occluders[2 * k + 1].xyz;
            float r = u.occluders[2 * k].w;
            float3 ba = b - a;
            float reach = length(ba) * 0.5 + r * 5.0;
            float3 m = p - (a + b) * 0.5;
            if (dot(m, m) > reach * reach) { continue; }
            float h = saturate(dot(p - a, ba) / max(dot(ba, ba), 1e-6));
            float3 d = a + ba * h - p;
            float l = length(d);
            if (l < 1e-4 || l > r * 6.0) { continue; }
            keep *= 1.0 - saturate(max(dot(n, d / l), 0.0) * min(r * r / (l * l), 1.0)) * 0.8;
        }
        return keep;
    }

    static float loom3dCapsuleShadow(float3 p, float3 dir, float reach, constant U &u) {
        float lightKeep = 1.0;
        int count = int(u.clock.w);
        for (int k = 0; k < count; k++) {
            float3 a = u.occluders[2 * k].xyz, b = u.occluders[2 * k + 1].xyz;
            float r = u.occluders[2 * k].w;
            float3 ba = b - a, oa = p - a;
            float span = length(ba) * 0.5 + r * 12.0;
            float3 m = p - (a + b) * 0.5;
            if (dot(m, m) > span * span) { continue; }
            float baba = dot(ba, ba), bard = dot(ba, dir), baoa = dot(ba, oa), rdoa = dot(dir, oa);
            float denom = baba - bard * bard;
            float s = denom > 1e-6 ? saturate((baoa - rdoa * bard) / denom) : 0.0;
            float3 oc = p - (a + ba * s);
            float bb = dot(oc, dir);
            float c = dot(oc, oc) - r * r;
            float h = bb * bb - c;
            float t = -bb - sqrt(max(h, 0.0));
            if (t <= 0.0 || t > reach) { continue; }
            float d = sqrt(max(0.0, r * r - h)) - r;
            lightKeep *= smoothstep(0.0, 1.0, 2.5 * 3.0 * d / t);
        }
        return lightKeep;
    }
    struct VO { float4 position [[position]]; float3 world; float3 normal; float4 color; float4 lightPos; uint params [[flat]]; };

    struct TerrainV { float height; char4 n; uchar4 c; };

    struct PackedTerrainV { ushort lo, hi; packed_char3 n; packed_uchar3 c; };
    static_assert(sizeof(PackedTerrainV) == 10, "Terrain vertex layout");

    static TerrainV terrainSample(const device uint *vertices, uint vid) {
        PackedTerrainV v = reinterpret_cast<const device PackedTerrainV *>(vertices)[vid];
        return {as_type<float>(ushort2(v.lo, v.hi)), char4(v.n, 0), uchar4(v.c, 255)};
    }

    static V terrainVertex(const device V *raw, Inst i, uint vid) {
        const device uint *tile = reinterpret_cast<const device uint *>(raw) + i.boneOffset;
        TerrainV v = terrainSample(tile + 66, vid);
        V out;
        out.p = packed_float3(as_type<float>(tile[vid % 33]), v.height, as_type<float>(tile[33 + vid / 33]));
        out.n = v.n;
        out.c = v.c;
        return out;
    }

    static V terrainEdit(const device V *raw, const device V *original, Inst i, uint vid) {
        const device uint *edit = reinterpret_cast<const device uint *>(raw) + i.boneOffset;
        i.boneOffset = edit[0];
        V v = terrainVertex(original, i, vid);
        uint x = vid % 33, z = vid / 33, row = edit[1 + z], first = row & 63u, end = (row >> 6) & 63u;
        if (x >= first && x < end) {
            uint firstVertex = (33 * z + first) & ~1u;
            TerrainV updated = terrainSample(edit + (row >> 12), vid - firstVertex);
            v.p = packed_float3(v.p[0], updated.height, v.p[2]);
            v.n = updated.n;
            v.c = updated.c;
        }
        return v;
    }

    static V blockVertex(const device V *raw, uint vid) {
        const device uint *tile = reinterpret_cast<const device uint *>(raw);
        const device uint *quad = tile + 68 + (vid >> 2) * 2;
        uint coords = quad[0], face = coords >> 24, corner = vid & 3u;
        bool opposite = corner >= 2;
        uint x = (coords >> ((face == 0 ? opposite : corner == 1 || corner == 2) ? 12 : 0)) & 63u;
        uint z = (coords >> (corner == 1 || corner == 2 ? 18 : 6)) & 63u;
        uint levels = quad[1], top = levels & 2047u, bottom = (levels >> 11) & 2047u;
        const device uint *palette = tile + tile[67];
        uint color = palette[3 * top + (face == 0 ? 1 : 2)], level = (levels >> (24 + corner * 2)) & 3u;
        uint normal = face == 0 ? 0x7f00u : face == 1 ? 0x7fu : face == 2 ? 0x81u : face == 3 ? 0x7f0000u : 0x810000u;
        V out;
        out.p = packed_float3(as_type<float>(tile[x]), as_type<float>(palette[3 * (opposite ? bottom : top)]), as_type<float>(tile[33 + z]));
        out.n = as_type<char4>(normal);
        out.c = as_type<uchar4>((color & 0xffffffu) | (((tile[66] >> (level * 8)) & 255u) << 24));
        return out;
    }

    static V sceneVertex(const device V *vertices, const device V *original, Inst i, uint vid) {
        if ((i.params & (1u << 25)) != 0u) { return terrainEdit(vertices, original, i, vid); }
        if ((i.params & 64u) != 0u) { return terrainVertex(vertices, i, vid); }
        if ((i.params & (1u << 24)) != 0u) { return blockVertex(vertices, vid); }
        return vertices[vid];
    }

    static VO loom3dMake(V v, Inst i, constant U &u) {
        float4 w = i.m * float4(float3(v.p), 1.0);
        float3 c0 = i.m[0].xyz, c1 = i.m[1].xyz, c2 = i.m[2].xyz;
        float3 s2 = max(float3(dot(c0, c0), dot(c1, c1), dot(c2, c2)), float3(1e-8));
        float3 n = float3(v.n.xyz) / 127.0;
        VO o;
        o.position = u.viewProj * w;
        o.world = w.xyz;
        o.normal = float3x3(c0, c1, c2) * (n / s2);
        float4 vc = float4(v.c) / 255.0;
        float4 ic = unpack_unorm4x8_to_float(i.color);
        o.color = float4(vc.rgb * ic.rgb, vc.a);
        o.lightPos = u.lightViewProj * w;
        o.params = i.params;
        return o;
    }

    vertex VO loom3dVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device V *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]], const device V *original [[buffer(3)]]) {
        Inst i = inst[iid];
        return loom3dMake(sceneVertex(verts, original, i, vid), i, u);
    }

    vertex float4 loom3dShadowVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device V *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]], const device V *original [[buffer(3)]]) {
        Inst i = inst[iid];
        if ((i.params & 4u) == 0u) { return float4(0.0, 0.0, -2.0, 1.0); }
        float3 p = float3(sceneVertex(verts, original, i, vid).p);
        return u.lightViewProj * (i.m * float4(p, 1.0));
    }

    vertex float4 loom3dClearShadow(uint vid [[vertex_id]]) {
        return float4(vid == 1 ? 3 : -1, vid == 2 ? 3 : -1, 1, 1);
    }

    static float3 loom3dShade(VO in, float3 base, float ao, constant U &u, depth2d<float> shadowMap, sampler ss) {
        uint mat = in.params & 3u;
        float3 col;
        if (mat == 0u) {
            col = base;
        } else {
            float3 N = normalize(in.normal);
            float3 L = -u.lightDir.xyz;
            float ndl = max(dot(N, L), 0.0);
            float sh = 1.0;
            bool receives = u.lightDir.w > 0.5 && (in.params & 8u) != 0u;
            if (receives && ndl > 0.0) { sh = loom3dShadowAt(in.world, N, u, shadowMap, ss); }
            float ambientKeep = receives ? mix(u.shadow.w, 1.0, sh * smoothstep(0.0, 0.2, ndl)) : 1.0;
            float contact = u.clock.w > 0.5 ? loom3dCapsuleOcclusion(in.world, N, u) : 1.0;
            float hemi = 0.8 + 0.2 * N.y;
            float cloud = loom3dCloud(in.world, u);
            float3 lit = u.ambient.rgb * hemi * ao * ambientKeep * contact + u.lightColor.rgb * ndl * mix(1.0 - u.shadow.z, 1.0, sh) * mix(0.75, 1.0, ao) * cloud;
            int count = int(u.ambient.w);
            for (int k = 0; k < count; k++) {
                float3 d = u.pointPos[k].xyz - in.world;
                float dist = length(d);
                float att = saturate(1.0 - dist / u.pointPos[k].w);
                float diffuse = max(dot(N, d / max(dist, 1e-4)), 0.0) * att * att;
                if (diffuse > 0.0 && u.clock.w > 0.5 && (in.params & 8u) != 0u) { diffuse *= loom3dCapsuleShadow(in.world, d / max(dist, 1e-4), dist, u) * contact; }
                lit += u.pointColor[k].rgb * diffuse;
            }
            col = base * lit;
            if (mat == 2u) {
                float rough = float((in.params >> 8) & 255u) / 255.0;
                float metal = float((in.params >> 16) & 255u) / 255.0;
                float3 V = normalize(u.camPos.xyz - in.world);
                float3 H = normalize(V + L);
                float shin = exp2(10.0 * (1.0 - rough) + 1.0);
                float spec = pow(max(dot(N, H), 0.0), shin) * (shin + 8.0) / 25.0 * ndl * sh;
                float3 F0 = mix(float3(0.04), base, metal);
                float3 F = F0 + (1.0 - F0) * pow(1.0 - max(dot(N, V), 0.0), 5.0) * (1.0 - rough) * 0.5;
                col = base * (1.0 - metal) * lit + F * (spec * u.lightColor.rgb + u.ambient.rgb * 0.5 * ao);
            }
        }
        if (u.fog.z > 0.5) {
            float d = distance(u.camPos.xyz, in.world);
            float f = saturate((d - u.fog.x) / max(u.fog.y - u.fog.x, 1e-3));
            col = mix(col, u.fogColor.rgb, f);
        }
        if (u.weather.x > 0.0) {
            col = mix(col, u.fogColor.rgb, u.weather.x * 0.4 * exp(-max(in.world.y, 0.0) * 1.2));
        }
        return col;
    }

    fragment float4 loom3dFragment(VO in [[stage_in]], constant U &u [[buffer(0)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]]) {
        return float4(loom3dShade(in, in.color.rgb, in.color.a, u, shadowMap, ss), 1.0);
    }

    struct GOut { float4 color [[color(0)]]; float4 g [[color(1)]]; };

    static float4 loom3dGBuffer(float3 world, float3 normal, uint params, constant U &u) {
        float d = distance(u.camPos.xyz, world);
        uint style = (params >> 28) & 7u;
        float3 n = normal * rsqrt(max(dot(normal, normal), 1e-8));
        uint set = ((params >> 26) & 3u) | ((params >> 29) & 4u);
        return float4(d / (d + 8.0), float(min(style, 7u)) / 7.0, float((set << 1) | (style == 3u ? 1u : 0u)) / 15.0, dot(n, float3(0.36, 0.8, 0.48)) * 0.5 + 0.5);
    }

    fragment GOut loom3dFragmentG(VO in [[stage_in]], constant U &u [[buffer(0)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]]) {
        GOut o;
        o.color = float4(loom3dShade(in, in.color.rgb, in.color.a, u, shadowMap, ss), 1.0);
        o.g = loom3dGBuffer(in.world, in.normal, in.params, u);
        return o;
    }

    struct GlyphMat { float4 cellFillGrain; float4 countSparseInk; uint4 codes; float4 extra; float4 live; };

    static float loom3dFogFactor(float3 world, constant U &u) {
        if (u.fog.z < 0.5) { return 0.0; }
        return saturate((distance(u.camPos.xyz, world) - u.fog.x) / max(u.fog.y - u.fog.x, 1e-3));
    }

    static float3 loom3dWeathered(float3 albedo, float ink, float3 n, constant U &u) {
        if (u.weather.y <= 0.0 && u.weather.w <= 0.0) { return albedo; }
        float up = saturate(normalize(n).y * 1.5 - 0.3);
        if (u.weather.y > 0.0) { albedo = mix(albedo, float3(0.92), u.weather.y * up * ink); }
        if (u.weather.w > 0.0) { albedo *= 1.0 - 0.28 * u.weather.w * (0.4 + 0.6 * up); }
        return albedo;
    }

    static float3 loom3dWetSheen(float3 lit, float3 world, float3 n, constant U &u) {
        if (u.weather.w <= 0.0) { return lit; }
        float3 N = normalize(n);
        float3 V = normalize(u.camPos.xyz - world);
        float spec = pow(max(dot(reflect(-V, N), -u.lightDir.xyz), 0.0), 40.0);
        float3 sheen = u.lightColor.rgb * spec * 0.3 * u.weather.w * saturate(N.y);
        float3 capped = min(sheen, lit * 0.3);
        float3 room = saturate(1.0 - lit);
        return lit + capped * room / max(room + capped, float3(1e-3));
    }

    static float3 loom3dInkFloor(float3 lit, float3 stroke, float ink, GlyphMat g, float3 world, constant U &u) {
        if (g.extra.y <= 0.0 || ink <= 0.0) { return lit; }
        float3 floorColor = mix(stroke * g.extra.y, u.fogColor.rgb, loom3dFogFactor(world, u));
        return max(lit, floorColor * ink);
    }
    constant float2 loom3dGlyphSlot = float2(40.0, 64.0);

    static uint loom3dHash2(int2 c) {
        uint h = uint(c.x) * 0x8da6b343u + uint(c.y) * 0xd8163841u;
        h ^= h >> 15; h *= 0x2c1b3c6du; h ^= h >> 12; h *= 0x297a2d39u; h ^= h >> 15;
        return h;
    }

    static float loom3dGlyphInk(texture2d_array<float> atlas, texture2d_array<float> extra, sampler gs, float2 uv, uint code, uint weight, float2 dx, float2 dy) {
        float a;
        if (code >= 128u) {
            uint glyphs = extra.get_array_size() / 3u;
            if (code - 128u >= glyphs) { return 0.0; }
            a = extra.sample(gs, uv, code - 128u + min(weight, 2u) * glyphs, gradient2d(dx, dy)).r;
        } else {
            if (code <= 32u || code >= 127u) { return 0.0; }
            a = atlas.sample(gs, uv, code - 33u + min(weight, 2u) * 94u, gradient2d(dx, dy)).r;
        }
        float texels = max(length(dx * loom3dGlyphSlot), length(dy * loom3dGlyphSlot));
        float sharp = saturate((a - 0.45) * 1.6 / clamp(texels, 0.04, 1.0) + 0.5);
        return mix(sharp, saturate(a * 1.25), saturate(texels - 1.5));
    }

    static float loom3dGust(float3 world, constant U &u) {
        if (u.wind.z <= 0.0) { return 0.0; }
        float phase = dot(world.xz, u.wind.xy) * 0.8;
        return u.wind.z * u.weather.z * saturate(0.55 + 0.3 * sin(u.clock.x * loom3dGustW1 - phase) + 0.15 * sin(u.clock.x * loom3dGustW2 - phase * 1.7 + world.x * 0.3));
    }

    static uint loom3dGlyphPick(uint h, uint count) {
        return min(((h & 0xffffu) * count) >> 16, count - 1u);
    }

    static uint loom3dPick(uint h, uint slot, uint count) {
        uint x = h ^ (slot * 0x9e3779b9u);
        x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15;
        return loom3dGlyphPick(x, count);
    }

    static float loom3dGustWave(float3 world, constant U &u) {
        if (u.wind.z <= 0.0) { return 0.0; }
        float phase = dot(world.xz, u.wind.xy) * 0.8;
        float t = u.clock.x;
        return u.wind.z * u.weather.z * (-0.3 / loom3dGustW1 * cos(loom3dGustW1 * t - phase) - 0.15 / loom3dGustW2 * cos(loom3dGustW2 * t - phase * 1.7 + world.x * 0.3));
    }

    static float loom3dLightLevel(float3 world, float3 n, constant U &u, depth2d<float> shadowMap, sampler ss) {
        float3 N = normalize(n);
        float ndl = max(dot(N, -u.lightDir.xyz), 0.0);
        float sh = 1.0;
        if (u.lightDir.w > 0.5 && ndl > 0.0) {
            float4 lp = u.lightViewProj * float4(world + N * u.shadow.x * 1.5, 1.0);
            float3 p = lp.xyz / lp.w;
            float2 uv = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
            if (all(uv > float2(0.0)) && all(uv < float2(1.0)) && p.z < 1.0) { sh = shadowMap.sample_compare(ss, uv, p.z - u.shadow.y); }
        }
        float luminance = dot(u.lightColor.rgb, float3(0.3, 0.5, 0.2));
        return 8.0 * ndl * sh * loom3dCloud(world, u) * min(luminance, 2.0) + 2.0 * dot(u.ambient.rgb, float3(0.3, 0.5, 0.2));
    }

    static float2 loom3dGlyphPlane(float3 lp, float3 ln, GlyphMat g) {
        float3 an = abs(ln);
        float2 plane;
        if (an.y >= an.x && an.y >= an.z) {
            plane = float2(lp.x, ln.y >= 0.0 ? lp.z : -lp.z);
        } else if (an.x >= an.z) {
            plane = float2(ln.x >= 0.0 ? -lp.z : lp.z, -lp.y);
        } else {
            plane = float2(ln.z >= 0.0 ? lp.x : -lp.x, -lp.y);
        }
        return plane / max(g.cellFillGrain.xy, float2(1e-3));
    }

    static float loom3dGlyphInkAt(float3 lp, float3 ln, GlyphMat g, texture2d_array<float> atlas, texture2d_array<float> extra, sampler gs) {
        float2 q = loom3dGlyphPlane(lp, ln, g);
        float2 dx = dfdx(q), dy = dfdy(q);
        float2 cell = floor(q);
        uint h = loom3dHash2(int2(cell));
        if (float((h >> 16) & 255u) / 255.0 < g.countSparseInk.y) { return 0.0; }
        uint count = clamp(uint(g.countSparseInk.x), 1u, 16u);
        uint k = loom3dGlyphPick(h, count);
        return loom3dGlyphInk(atlas, extra, gs, q - cell, (g.codes[k >> 2] >> ((k & 3u) * 8u)) & 255u, uint(g.countSparseInk.w) & 3u, dx, dy);
    }

    static float loom3dCardInk(float2 uv, uint card, GlyphMat g, texture2d_array<float> atlas, texture2d_array<float> extra, sampler gs) {
        uint count = clamp(uint(g.countSparseInk.x), 1u, 16u);
        uint k = loom3dGlyphPick(card, count);
        return loom3dGlyphInk(atlas, extra, gs, uv, (g.codes[k >> 2] >> ((k & 3u) * 8u)) & 255u, uint(g.countSparseInk.w) & 3u, dfdx(uv), dfdy(uv));
    }

    static float3 loom3dGlyphAlbedo(float3 base, float3 lp, float3 ln, GlyphMat g, texture2d_array<float> atlas, texture2d_array<float> extra, sampler gs, thread float &inkOut, thread float3 &stroke, float3 world, float motion, float lightLevel, constant U &u) {
        float2 q = loom3dGlyphPlane(lp, ln, g);
        float2 dx = dfdx(q), dy = dfdy(q);
        float2 cell = floor(q);
        uint h = loom3dHash2(int2(cell));
        uint count = clamp(uint(g.countSparseInk.x), 1u, 16u);
        uint weight = uint(g.countSparseInk.w) & 3u;
        uint k = loom3dGlyphPick(h, count);
        float ink = 0.0;
        if (float((h >> 16) & 255u) / 255.0 >= g.countSparseInk.y) {
            if (g.live.w > 0.5) {
                LoomPhase idle = loom3dPhase(u.phases.x, u.clock.x, g.live.x, float((h >> 8) & 255u) / 255.0);
                LoomPhase driven = loom3dPhase(u.phases.y, u.phases.z, g.live.z, g.live.z * loom3dGustWave(world, u) + g.live.y * motion + g.extra.z * lightLevel + float((h >> 12) & 255u) / 255.0);
                uint s = idle.whole + driven.whole * 7919u;
                uint now = loom3dPick(h, s, count);
                uint before = loom3dPick(h, s - 1u, count);
                float fade = clamp(g.live.x * 0.06, 0.0, 0.5);
                float t = idle.part;
                ink = loom3dGlyphInk(atlas, extra, gs, q - cell, (g.codes[now >> 2] >> ((now & 3u) * 8u)) & 255u, weight, dx, dy);
                if (t < fade && before != now) {
                    float old = loom3dGlyphInk(atlas, extra, gs, q - cell, (g.codes[before >> 2] >> ((before & 3u) * 8u)) & 255u, weight, dx, dy);
                    ink = mix(old, ink, t / fade);
                }
            } else {
                ink = loom3dGlyphInk(atlas, extra, gs, q - cell, (g.codes[k >> 2] >> ((k & 3u) * 8u)) & 255u, weight, dx, dy);
            }
        }
        float grain = 1.0 + (float(h >> 24) / 255.0 - 0.5) * g.cellFillGrain.w;
        inkOut = ink;
        stroke = base * grain;
        return base * grain * mix(g.cellFillGrain.z, g.countSparseInk.z, ink);
    }

    static float loom3dStreak(float3 r, float3 l, float jitter) {
        float2 rh = r.xz, lh = l.xz;
        float lateral = dot(rh, rh) > 1e-6 && dot(lh, lh) > 1e-6 ? 1.0 - dot(normalize(rh), normalize(lh)) : 1.0;
        float vertical = r.y - l.y + jitter;
        return exp(-lateral / 0.0012) * exp(-(vertical * vertical) / 0.05);
    }

    static float3 loom3dWater(float3 world, float3 base, GlyphMat g, constant U &u, texture2d_array<float> atlas, texture2d_array<float> extra, sampler gs, depth2d<float> shadowMap, sampler ss) {
        float t = u.clock.x;
        uint weight = uint(g.countSparseInk.w) & 3u;
        float3 v = normalize(u.camPos.xyz - world);
        float sh = u.lightDir.w > 0.5 ? loom3dShadowAt(world, float3(0.0, 1.0, 0.0), u, shadowMap, ss) : 1.0;
        float ambientKeep = u.lightDir.w > 0.5 ? mix(u.shadow.w, 1.0, sh) : 1.0;
        float fresnel = pow(1.0 - saturate(v.y), 4.0);
        float3 col = (base * (u.ambient.rgb * 0.5 + 0.08) + u.fogColor.rgb * fresnel * 0.3) * ambientKeep;
        float2 drift = float2(u.phases.x * (loom3dWrap * 0.12) + t * 0.12, 0.0);
        float2 size = max(g.cellFillGrain.xy, float2(1e-3));
        float2 q = (world.xz + drift) / size;
        float2 dx = dfdx(q), dy = dfdy(q);
        float2 cell = floor(q);
        float2 centre = (cell + 0.5) * size - drift;
        float3 cw = float3(centre.x, world.y, centre.y);
        float3 cv = normalize(u.camPos.xyz - cw);
        float3 r = float3(-cv.x, cv.y, -cv.z);
        uint h = loom3dHash2(int2(cell));
        float jitter = (float(h >> 24) / 255.0 - 0.5) * 0.06;
        float cloud = loom3dCloud(world, u);
        col *= mix(1.0, 0.7, 1.0 - cloud);
        float3 glow = u.lightColor.rgb * loom3dStreak(r, -u.lightDir.xyz, jitter) * sh * cloud;
        int count = int(u.ambient.w);
        for (int k = 0; k < count; k++) {
            float3 d = u.pointPos[k].xyz - cw;
            float dist = length(d);
            float att = saturate(1.0 - dist / (u.pointPos[k].w * 2.5));
            glow += u.pointColor[k].rgb * loom3dStreak(r, d / max(dist, 1e-4), jitter) * att;
        }
        float level = max(glow.r, max(glow.g, glow.b));
        uint glyphCount = clamp(uint(g.countSparseInk.x), 1u, 16u);
        uint k = min(((h & 0xffffu) * glyphCount) >> 16, glyphCount - 1u);
        if (g.live.w > 0.5) {
            LoomPhase idle = loom3dPhase(u.phases.x, t, g.live.x, float((h >> 8) & 255u) / 255.0 + g.live.z * loom3dGustWave(world, u));
            LoomPhase gust = loom3dPhase(u.phases.y, u.phases.z, g.live.z, idle.part);
            k = loom3dPick(h, idle.whole + gust.whole, glyphCount);
        }
        uint code = level > 0.55 ? 61u : (level > 0.18 ? 45u : (g.codes[k >> 2] >> ((k & 3u) * 8u)) & 255u);
        float ink = loom3dGlyphInk(atlas, extra, gs, q - cell, code, weight, dx, dy);
        if (level > 0.18) {
            col += glow / max(level, 1e-4) * ink * (level > 0.55 ? 1.4 : 0.8);
        } else {
            float waves = sin(world.z * 14.0 + sin(world.x * 3.0 + t * (6.2831853 * 652.0 / 4096.0)) * 1.2 + t * (6.2831853 * 717.0 / 4096.0));
            float glints = pow(max(0.0, waves), 28.0) * 0.5 * sh;
            float marks = step(0.65, sin(world.z * 3.0 + world.x * 0.9 + t * (6.2831853 * 196.0 / 4096.0)));
            float rings = 0.0;
            int ripples = int(u.clock.z);
            for (int i = 0; i < ripples; i++) {
                float dist = length(world.xz - u.ripples[i].xz);
                rings += pow(max(0.0, sin(dist * 20.0 - t * (6.2831853 * 2282.0 / 4096.0))), 22.0) * exp(-dist * 0.65) * u.ripples[i].w;
            }
            if (u.wind.w > 0.0) {
                float2 rcell = floor(world.xz / 0.7);
                uint rh = loom3dHash2(int2(rcell) + int2(9001, 77));
                float life = fract(t * (5325.0 / 4096.0) + float(rh & 0xffffu) / 65535.0);
                float2 drop = (rcell + 0.25 + 0.5 * float2(float((rh >> 16) & 255u), float(rh >> 24)) / 255.0) * 0.7;
                float gap = abs(length(world.xz - drop) - life * 0.3);
                float live = float((rh >> 8) & 255u) / 255.0 < u.wind.w ? 1.0 : 0.0;
                rings += saturate(1.0 - gap / 0.025) * (1.0 - life) * live;
            }
            float3 tint = mix(base, float3(1.0), 0.35) + u.lightColor.rgb * 0.15;
            col += tint * ink * (marks * 0.25 * g.countSparseInk.z + glints + saturate(rings) * 0.9) * ambientKeep;
        }
        if (u.fog.z > 0.5) {
            float f = saturate((distance(u.camPos.xyz, world) - u.fog.x) / max(u.fog.y - u.fog.x, 1e-3));
            col = mix(col, u.fogColor.rgb, f);
        }
        return col;
    }

    struct VOG { float4 position [[position]]; float3 world; float3 normal; float4 color; float4 lightPos; uint params [[flat]]; float3 local; float3 localNormal; float2 uv; uint card [[flat]]; };

    static VO loom3dFromGlyph(VOG in) {
        VO v;
        v.position = in.position; v.world = in.world; v.normal = in.normal; v.color = in.color; v.lightPos = in.lightPos; v.params = in.params;
        return v;
    }

    static float3 loom3dInstanceScale(Inst i) {
        return float3(length(i.m[0].xyz), length(i.m[1].xyz), length(i.m[2].xyz));
    }

    vertex VOG loom3dVertexGlyph(uint vid [[vertex_id]], uint iid [[instance_id]], const device V *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]], const device V *original [[buffer(3)]]) {
        Inst i = inst[iid];
        V v = sceneVertex(verts, original, i, vid);
        VO b = loom3dMake(v, i, u);
        VOG o;
        o.position = b.position; o.world = b.world; o.normal = b.normal; o.color = b.color; o.lightPos = b.lightPos; o.params = b.params;
        o.local = float3(v.p) * loom3dInstanceScale(i);
        o.localNormal = float3(v.n.xyz) / 127.0;
        o.uv = float2(0.0);
        o.card = 0u;
        return o;
    }

    fragment float4 loom3dFragmentGlyph(VOG in [[stage_in]], constant U &u [[buffer(0)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]],
            constant GlyphMat *glyphs [[buffer(3)]], texture2d_array<float> atlas [[texture(2)]], texture2d_array<float> extra [[texture(3)]], sampler gs [[sampler(2)]]) {
        float3 base = in.color.rgb;
        if ((in.params & 3u) == 3u) {
            GlyphMat g = glyphs[(in.params >> 8) & 127u];
            if (g.countSparseInk.w > 3.5) { return float4(loom3dWater(in.world, base, g, u, atlas, extra, gs, shadowMap, ss), 1.0); }
            float ink = 0.0;
            float3 stroke = base;
            float light = g.extra.z > 0.0 ? loom3dLightLevel(in.world, in.normal, u, shadowMap, ss) : 0.0;
            float3 albedo = loom3dWeathered(loom3dGlyphAlbedo(base, in.local, in.localNormal, g, atlas, extra, gs, ink, stroke, in.world, float((in.params >> 16) & 255u) / 8.0, light, u), ink, in.normal, u);
            if (g.extra.x > 0.0 && ink < g.extra.x) { discard_fragment(); }
            float3 lit = loom3dWetSheen(loom3dShade(loom3dFromGlyph(in), albedo, in.color.a, u, shadowMap, ss), in.world, in.normal, u);
            return float4(loom3dInkFloor(lit, stroke, ink, g, in.world, u), 1.0);
        }
        return float4(loom3dShade(loom3dFromGlyph(in), base, in.color.a, u, shadowMap, ss), 1.0);
    }

    struct VignetteOut { float4 position [[position]]; float2 uv; };

    vertex VignetteOut loom3dVignetteVertex(uint vid [[vertex_id]]) {
        VignetteOut o;
        float2 p = float2(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0);
        o.position = float4(p, 0.0, 1.0);
        o.uv = p * 0.5 + 0.5;
        return o;
    }

    fragment float4 loom3dVignetteFragment(VignetteOut in [[stage_in]], constant U &u [[buffer(0)]]) {
        float k = 1.0 - smoothstep(0.3, 0.79, length((in.uv - 0.5) * float2(1.0, 1.12))) * u.clock.y;
        return float4(k, k, k, 1.0);
    }

    struct Card { float x, y, z, height; uint color; uint glyph; };
    struct GO { float4 position [[position]]; float3 world; float4 color; float4 lightPos; float2 uv; uint glyph [[flat]]; uint params [[flat]]; };

    struct GrassLive { float4 rates; uint4 codes; };

    vertex GO loom3dGrassVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device Card *cards [[buffer(0)]], constant Inst &i [[buffer(1)]], constant U &u [[buffer(2)]], constant GrassLive &live [[buffer(3)]]) {
        Card c = cards[iid];
        uint corner = vid % 6u;
        float2 k = float2(corner == 1u || corner == 2u || corner == 4u ? 1.0 : 0.0, corner == 2u || corner == 4u || corner == 5u ? 1.0 : 0.0);
        float3 root = (i.m * float4(c.x, c.y, c.z, 1.0)).xyz;
        float scale = length(i.m[1].xyz);
        float h = c.height * scale;
        float3 toCamera = u.camPos.xyz - root;
        float3 viewDir = length(toCamera) > 1e-4 ? normalize(toCamera) : float3(0.0, 0.0, 1.0);
        float3 right = cross(float3(0.0, 1.0, 0.0), viewDir);
        right = length(right) > 1e-3 ? normalize(right) : float3(1.0, 0.0, 0.0);
        float3 up = normalize(cross(viewDir, right));
        float phase = float(c.glyph >> 24) / 255.0 * 6.2831;
        float sway = sin(u.phases.w + root.x * 0.7 + root.z * 0.4 + phase) * k.y * h * 0.12 * as_type<float>(i.boneOffset) * u.weather.z;
        float3 world = root + right * ((k.x - 0.5) * h * 0.625 + sway) + up * (k.y * h);
        float2 bend = float2(0.0);
        float lower = 0.0;
        for (int p = 0; p < 4; p++) {
            float r = u.pushers[p].w;
            if (r <= 0.0) { continue; }
            float2 d = root.xz - u.pushers[p].xz;
            float dist = length(d);
            if (dist >= r || dist < 1e-3) { continue; }
            float f = 1.0 - dist / r;
            bend += d / dist * f * f;
            lower += f * f;
        }
        world += float3(bend.x, -min(lower, 1.0) * 0.45, bend.y) * (k.y * h);
        GO o;
        o.position = u.viewProj * float4(world, 1.0);
        o.world = world;
        o.color = unpack_unorm4x8_to_float(c.color) * unpack_unorm4x8_to_float(i.color);
        o.lightPos = u.lightViewProj * float4(world, 1.0);
        o.uv = float2(k.x, 1.0 - k.y);
        uint code = c.glyph & 255u;
        if (live.rates.w > 0.5) {
            float cardPhase = float(c.glyph >> 24) / 255.0 * 6.2831;
            float turns = loom3dPhase(u.phases.x, u.clock.x, live.rates.x, 0.0).part + loom3dPhase(u.phases.y, u.phases.z, live.rates.z * 1.5 / 6.2831853, 0.0).part;
            float wave = sin(6.2831853 * turns + live.rates.z * 1.5 * loom3dGustWave(root, u) + live.rates.y * (length(bend) + lower) * 3.0 + cardPhase);
            world += up * (k.y * h * 0.08 * wave);
            o.position = u.viewProj * float4(world, 1.0);
            o.world = world;
            o.lightPos = u.lightViewProj * float4(world, 1.0);
            o.color.rgb *= 1.0 + 0.12 * wave;
        }
        o.glyph = code | (min(i.boneCount, 2u) << 8);
        o.params = i.params;
        return o;
    }

    static float4 loom3dGrassColor(GO in, constant U &u, depth2d<float> shadowMap, sampler ss, texture2d_array<float> atlas, texture2d_array<float> extra, sampler gs) {
        float ink = loom3dGlyphInk(atlas, extra, gs, in.uv, in.glyph & 255u, in.glyph >> 8, dfdx(in.uv), dfdy(in.uv));
        if (ink < 0.4) { discard_fragment(); }
        VO v;
        v.position = in.position; v.world = in.world; v.normal = float3(0.0, 1.0, 0.0); v.color = in.color; v.lightPos = in.lightPos; v.params = in.params;
        return float4(loom3dShade(v, in.color.rgb * (0.7 + (1.0 - in.uv.y) * 0.4), 1.0, u, shadowMap, ss), 1.0);
    }

    fragment float4 loom3dGrassFragment(GO in [[stage_in]], constant U &u [[buffer(0)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]], texture2d_array<float> atlas [[texture(2)]], texture2d_array<float> extra [[texture(3)]], sampler gs [[sampler(2)]]) {
        return loom3dGrassColor(in, u, shadowMap, ss, atlas, extra, gs);
    }

    fragment GOut loom3dGrassFragmentG(GO in [[stage_in]], constant U &u [[buffer(0)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]], texture2d_array<float> atlas [[texture(2)]], texture2d_array<float> extra [[texture(3)]], sampler gs [[sampler(2)]]) {
        GOut o;
        o.color = loom3dGrassColor(in, u, shadowMap, ss, atlas, extra, gs);
        o.g = loom3dGBuffer(in.world, float3(0.0, 1.0, 0.0), in.params, u);
        return o;
    }

    struct ParticleSpec {
        float4 box; float4 boxSize; float4 velocityLow; float4 velocityHigh; float4 accel; float4 life; float4 size;
        float4 colorStart; float4 colorEnd; float4 spin; float4 grid; float4 wind; uint4 codes; uint4 splashCodes; uint4 counts;
    };

    static float loom3dRand(uint h, uint salt) {
        uint x = h ^ (salt * 0x9e3779b9u);
        x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16;
        return float(x & 0xffffffu) / 16777216.0;
    }

    static float loom3dParticleGround(texture2d<float> heights, constant ParticleSpec &s, float2 xz) {
        int2 c = clamp(int2(floor((xz - s.grid.xy) / max(s.grid.z, 1e-3))), int2(0), int2(47));
        return heights.read(uint2(c)).r;
    }

    static uint loom3dCode(uint4 codes, uint count, float r) {
        uint n = clamp(count, 1u, 16u);
        uint k = min(uint(r * float(n)), n - 1u);
        return (codes[k >> 2] >> ((k & 3u) * 8u)) & 255u;
    }

    static float3 loom3dParticleAt(constant ParticleSpec &s, float3 p0, float3 v0, float age, float wanderPhase) {
        float k = s.velocityLow.w;
        float3 a = s.accel.xyz;
        float3 p = k > 1e-3 ? p0 + a / k * age + (v0 - a / k) * (1.0 - exp(-k * age)) / k : p0 + v0 * age + 0.5 * a * age * age;
        if (s.accel.w > 0.0) {
            p += float3(sin(age * 1.7 + wanderPhase), sin(age * 1.3 + wanderPhase * 1.9) * 0.6, sin(age * 1.1 + wanderPhase * 2.7)) * s.accel.w;
        }
        return p;
    }

    static float3 loom3dParticleVelocity(constant ParticleSpec &s, float3 v0, float age) {
        float k = s.velocityLow.w;
        float3 a = s.accel.xyz;
        return k > 1e-3 ? a / k + (v0 - a / k) * exp(-k * age) : v0 + a * age;
    }

    static float3 loom3dParticleWrap(constant ParticleSpec &s, float3 p) {
        float span = s.boxSize.w;
        if (span <= 0.0) { return p; }
        float2 xz = s.box.xz + (fract((p.xz - s.box.xz) / span + 0.5) - 0.5) * span;
        return float3(xz.x, p.y, xz.y);
    }

    vertex GO loom3dParticlesVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant ParticleSpec &s [[buffer(1)]], constant U &u [[buffer(2)]], texture2d<float> heights [[texture(0)]]) {
        GO o;
        o.position = float4(0.0, 0.0, -2.0, 1.0);
        o.world = float3(0.0); o.color = float4(0.0); o.lightPos = float4(0.0); o.uv = float2(0.0); o.glyph = 0u; o.params = 0u;
        uint count = s.counts.y;
        uint splashes = s.counts.z & 255u;
        bool splash = iid >= count;
        uint i = splash ? (iid - count) / max(splashes, 1u) : iid;
        uint piece = splash ? (iid - count) % max(splashes, 1u) : 0u;
        if (i >= count) { return o; }
        uint h = loom3dHash2(int2(int(i), int(s.counts.w)));
        float r[10];
        for (uint k = 0; k < 10; k++) { r[k] = loom3dRand(h, k + 1u); }
        float lifeSpan = mix(s.life.x, s.life.y, r[0]);
        float cycle = max(lifeSpan, mix(s.life.z, s.life.w, r[1]));
        float age = fract(u.phases.x * fract(loom3dWrap / cycle) + u.clock.x / cycle + r[2]) * cycle;
        float3 base;
        if (s.boxSize.w > 0.0) {
            base = float3(r[3] * s.boxSize.w, s.box.y + (r[4] - 0.5) * s.boxSize.y, r[5] * s.boxSize.w);
        } else {
            base = s.box.xyz + (float3(r[3], r[4], r[5]) - 0.5) * s.boxSize.xyz;
        }
        float3 v0 = mix(s.velocityLow.xyz, s.velocityHigh.xyz, float3(r[6], r[7], r[8])) + s.wind.xyz;
        float phase = r[9] * 6.2831;
        bool collide = s.grid.w > 0.5;
        float hit = -1.0;
        if (collide) {
            float3 end = loom3dParticleWrap(s, loom3dParticleAt(s, base, v0, lifeSpan, phase));
            if (end.y < loom3dParticleGround(heights, s, end.xz)) {
                float lo = 0.0, hi = lifeSpan;
                for (int k = 0; k < 10; k++) {
                    float mid = (lo + hi) * 0.5;
                    float3 q = loom3dParticleWrap(s, loom3dParticleAt(s, base, v0, mid, phase));
                    if (q.y < loom3dParticleGround(heights, s, q.xz)) { hi = mid; } else { lo = mid; }
                }
                hit = hi;
            }
        }
        float3 p;
        float3 velocity;
        float sizeNow;
        float bright = 1.0;
        uint code;
        bool streak = s.size.z > 0.0;
        float spin = 0.0;
        if (!splash) {
            if (age > lifeSpan) { return o; }
            float shown = age;
            float hop = 0.0;
            if (hit >= 0.0 && age > hit) {
                float since = age - hit;
                if (s.colorEnd.w <= 0.0 || since > 0.35) { return o; }
                shown = hit;
                hop = s.colorEnd.w * 0.5 * sin(3.14159 * since / 0.35);
                streak = false;
            }
            p = loom3dParticleWrap(s, loom3dParticleAt(s, base, v0, shown, phase));
            p.y += hop;
            velocity = loom3dParticleVelocity(s, v0, shown);
            float t = saturate(age / lifeSpan);
            sizeNow = mix(s.size.x, s.size.y, t);
            code = loom3dCode(s.codes, s.counts.x, r[9]);
            spin = mix(s.spin.x, s.spin.y, r[6]) * age;
            o.color = float4(mix(s.colorStart.rgb, s.colorEnd.rgb, t), 1.0);
        } else {
            if (hit < 0.0) { return o; }
            float since = age - hit;
            if (since < 0.0 || since > s.spin.w) { return o; }
            float3 q = loom3dParticleWrap(s, loom3dParticleAt(s, base, v0, hit, phase));
            float angle = (float(piece) + r[4]) * 2.094;
            float spread = since / s.spin.w;
            p = float3(q.x + cos(angle) * spread * 0.12 * float(splashes > 1u), loom3dParticleGround(heights, s, q.xz) + 0.02 + spread * 0.04, q.z + sin(angle) * spread * 0.12 * float(splashes > 1u));
            velocity = float3(0.0);
            sizeNow = s.spin.z * (0.6 + 0.6 * spread);
            code = loom3dCode(s.splashCodes, s.counts.z >> 8, loom3dRand(h, 20u + piece));
            bright = 1.0 - spread * 0.6;
            streak = false;
            o.color = float4(s.colorStart.rgb, 1.0);
        }
        uint corner = vid % 6u;
        float2 k = float2(corner == 1u || corner == 2u || corner == 4u ? 1.0 : 0.0, corner == 2u || corner == 4u || corner == 5u ? 1.0 : 0.0);
        float3 toCamera = u.camPos.xyz - p;
        float dist = length(toCamera);
        float far = saturate((dist - 3.0) / 25.0) * s.size.w;
        float3 right = u.camRight.xyz, up = u.camUp.xyz;
        float width = sizeNow, len = sizeNow;
        float speed = length(velocity);
        if (streak && speed > 1e-3) {
            float3 axis = velocity / speed;
            float3 side = cross(axis, toCamera / max(dist, 1e-4));
            if (length(side) > 1e-3) {
                right = normalize(side);
                up = axis;
                len = sizeNow + speed * s.size.z * (1.0 - 0.6 * far);
            }
        } else if (spin != 0.0) {
            float c = cos(spin), sn = sin(spin);
            float3 r0 = right;
            right = r0 * c + up * sn;
            up = up * c - r0 * sn;
        }
        bright *= 1.0 - 0.65 * far;
        float3 world = p + right * ((k.x - 0.5) * width) + up * ((k.y - 0.5) * len);
        o.position = u.viewProj * float4(world, 1.0);
        o.world = world;
        o.lightPos = u.lightViewProj * float4(world, 1.0);
        o.color.rgb *= bright;
        bool narrow = len > width * 2.5;
        o.uv = float2(narrow ? 0.5 + (k.x - 0.5) * 0.35 : k.x, 1.0 - k.y);
        o.glyph = code;
        o.params = s.colorStart.w > 0.5 ? 1u : 0u;
        return o;
    }

    #ifdef TERRAIN_BARYCENTRICS
    struct TerrainOut {
        float4 position [[position]];
        uint instance [[flat]];
    };

    vertex TerrainOut loom3dTerrainVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device V *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]]) {
        Inst i = inst[iid];
        TerrainOut o;
        o.position = u.viewProj * (i.m * float4(float3(terrainVertex(verts, i, vid).p), 1));
        o.instance = iid;
        return o;
    }

    static float4 loom3dTerrainSurface(TerrainOut in, uint primitive, float3 weight, constant U &u, const device V *verts, const device Inst *instances, thread VO &v, thread float3 &local, thread float3 &localNormal) {
        Inst i = instances[in.instance];
        uint x = (primitive / 512) * 8 + (primitive % 16) / 2, z = primitive / 16 % 32;
        uint base = z * 33 + x;
        bool upper = (primitive & 1) != 0;
        const device uint *tile = reinterpret_cast<const device uint *>(verts) + i.boneOffset;
        const device uint *vertices = tile + 66;
        TerrainV a = terrainSample(vertices, base + (upper ? 33 : 0));
        TerrainV b = terrainSample(vertices, base + (upper ? 34 : 33));
        TerrainV c = terrainSample(vertices, base + 1);
        float2 low = float2(as_type<float>(tile[x]), as_type<float>(tile[33 + z]));
        float2 high = float2(as_type<float>(tile[x + 1]), as_type<float>(tile[34 + z]));
        float2 xz = mix(low, high, upper ? float2(1 - weight.x, 1 - weight.z) : weight.zy);
        float3 p = float3(xz.x, a.height * weight.x + b.height * weight.y + c.height * weight.z, xz.y);
        float3 n = (float3(a.n.xyz) * weight.x + float3(b.n.xyz) * weight.y + float3(c.n.xyz) * weight.z) / 127.0;
        float4 vc = (float4(a.c) * weight.x + float4(b.c) * weight.y + float4(c.c) * weight.z) / 255.0;
        float3 c0 = i.m[0].xyz, c1 = i.m[1].xyz, c2 = i.m[2].xyz;
        float3 s2 = max(float3(dot(c0, c0), dot(c1, c1), dot(c2, c2)), float3(1e-8));
        if ((i.params & 128u) != 0u) {
            v.world = p;
            v.normal = n;
        } else {
            v.world = (i.m * float4(p, 1)).xyz;
            v.normal = float3x3(c0, c1, c2) * (n / s2);
        }
        v.lightPos = u.lightViewProj * float4(v.world, 1);
        v.params = i.params;
        local = p * sqrt(s2);
        localNormal = n;
        return float4(vc.rgb * unpack_unorm4x8_to_float(i.color).rgb, vc.a);
    }

    static float4 loom3dTerrainColor(TerrainOut in, uint primitive, float3 weight, constant U &u, const device V *verts, const device Inst *instances, depth2d<float> shadowMap, sampler ss, thread VO &v) {
        float3 local, localNormal;
        float4 base = loom3dTerrainSurface(in, primitive, weight, u, verts, instances, v, local, localNormal);
        return float4(loom3dShade(v, base.rgb, base.a, u, shadowMap, ss), 1);
    }

    fragment float4 loom3dTerrainFragmentGlyph(TerrainOut in [[stage_in]], uint primitive [[primitive_id]],
            float3 weight [[barycentric_coord]],
            constant U &u [[buffer(0)]], const device V *verts [[buffer(1)]], const device Inst *instances [[buffer(2)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]],
            constant GlyphMat *glyphs [[buffer(3)]], texture2d_array<float> atlas [[texture(2)]], texture2d_array<float> extra [[texture(3)]], sampler gs [[sampler(2)]]) {
        VO v;
        float3 local, localNormal;
        float4 base = loom3dTerrainSurface(in, primitive, weight, u, verts, instances, v, local, localNormal);
        float3 albedo = base.rgb;
        if ((v.params & 3u) == 3u) {
            GlyphMat g = glyphs[(v.params >> 8) & 127u];
            if (g.countSparseInk.w > 3.5) { return float4(loom3dWater(v.world, albedo, g, u, atlas, extra, gs, shadowMap, ss), 1); }
            float ink = 0.0;
            float3 stroke = albedo;
            float light = g.extra.z > 0.0 ? loom3dLightLevel(v.world, v.normal, u, shadowMap, ss) : 0.0;
            albedo = loom3dWeathered(loom3dGlyphAlbedo(albedo, local, localNormal, g, atlas, extra, gs, ink, stroke, v.world, 0.0, light, u), ink, v.normal, u);
            if (g.extra.x > 0.0 && ink < g.extra.x) { discard_fragment(); }
            return float4(loom3dInkFloor(loom3dWetSheen(loom3dShade(v, albedo, base.a, u, shadowMap, ss), v.world, v.normal, u), stroke, ink, g, v.world, u), 1);
        }
        return float4(loom3dShade(v, albedo, base.a, u, shadowMap, ss), 1);
    }

    fragment float4 loom3dTerrainFragment(TerrainOut in [[stage_in]], uint primitive [[primitive_id]],
            float3 weight [[barycentric_coord]],
            constant U &u [[buffer(0)]], const device V *verts [[buffer(1)]], const device Inst *instances [[buffer(2)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]]) {
        VO v;
        return loom3dTerrainColor(in, primitive, weight, u, verts, instances, shadowMap, ss, v);
    }

    fragment GOut loom3dTerrainFragmentG(TerrainOut in [[stage_in]], uint primitive [[primitive_id]],
            float3 weight [[barycentric_coord]],
            constant U &u [[buffer(0)]], const device V *verts [[buffer(1)]], const device Inst *instances [[buffer(2)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]]) {
        VO v;
        GOut o;
        o.color = loom3dTerrainColor(in, primitive, weight, u, verts, instances, shadowMap, ss, v);
        o.g = loom3dGBuffer(v.world, v.normal, v.params, u);
        return o;
    }
    #endif

    struct PO { float4 position [[position]]; float3 world; float3 normal; float4 color; float4 lightPos; uint params [[flat]]; float2 uv; float3 axisX [[flat]]; float3 axisY [[flat]]; float3 axisZ [[flat]]; float3 centre [[flat]]; float4 bevel [[flat]]; float shade [[flat]]; };

    vertex PO loom3dPanelVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device V *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]], constant float4 &shape [[buffer(3)]]) {
        V v = verts[vid];
        Inst i = inst[iid];
        VO b = loom3dMake(v, i, u);
        PO o;
        o.position = b.position; o.world = b.world; o.normal = b.normal; o.color = b.color; o.lightPos = b.lightPos; o.params = b.params;
        o.uv = float2(float(v.p[0]) + 0.5, 0.5 - float(v.p[1]));
        o.axisX = float3(0.0); o.axisY = float3(0.0); o.axisZ = float3(0.0); o.centre = float3(0.0); o.bevel = float4(0.0); o.shade = shape.y;
        if (shape.x > 0.0) {
            float3 c0 = i.m[0].xyz, c1 = i.m[1].xyz, c2 = i.m[2].xyz;
            float w = max(length(c0), 1e-6), h = max(length(c1), 1e-6), d = max(length(c2), 1e-6);
            float depth = w * 0.5;
            float r = min(shape.x * w, min(w, h) * 0.5);
            float2 inner = float2(w * 0.5 - r, h * 0.5 - r);
            float2 flatShare = inner / (inner + r * 1.5707963);
            float2 a = float2(float(v.p[0]), float(v.p[1])) * 2.0;
            float2 m = min(abs(a), float2(1.0));
            float2 side = float2(a.x < 0.0 ? -1.0 : 1.0, a.y < 0.0 ? -1.0 : 1.0);
            float2 bend = float2(m.x <= flatShare.x ? 0.0 : (m.x - flatShare.x) / max(1.0 - flatShare.x, 1e-6), m.y <= flatShare.y ? 0.0 : (m.y - flatShare.y) / max(1.0 - flatShare.y, 1e-6)) * 1.5707963;
            float2 run = float2(m.x <= flatShare.x ? m.x / max(flatShare.x, 1e-6) * inner.x : inner.x, m.y <= flatShare.y ? m.y / max(flatShare.y, 1e-6) * inner.y : inner.y);
            float2 out = r * sin(bend);
            float reach = length(out);
            if (reach > r) { out *= r / reach; reach = r; }
            float lift = sqrt(max(r * r - reach * reach, 0.0));
            float3 q = float3(side * (run + out), depth - r + lift);
            float3 n = float3(side * out, lift) / max(r, 1e-6);
            float4 world = i.m * float4(q.x / w, q.y / h, (q.z - depth) / d, 1.0);
            o.position = u.viewProj * world;
            o.world = world.xyz;
            o.normal = c0 / w * n.x + c1 / h * n.y + c2 / d * n.z;
            o.lightPos = u.lightViewProj * world;
            o.uv = float2(q.x / w + 0.5, 0.5 - q.y / h);
            o.axisX = c0 / w; o.axisY = c1 / h; o.axisZ = c2 / d;
            o.centre = i.m[3].xyz - o.axisZ * depth;
            o.bevel = float4(inner, depth - r, r);
        }
        return o;
    }

    static bool loom3dPanelBevel(thread PO &in, constant U &u) {
        if (in.bevel.w <= 0.0) { return true; }
        float3 rel = in.world - in.centre;
        float3 local = float3(dot(rel, in.axisX), dot(rel, in.axisY), dot(rel, in.axisZ));
        float3 core = clamp(local, -in.bevel.xyz, in.bevel.xyz);
        float3 ln = local - core;
        float len = length(ln);
        float3 n = len > 1e-6 ? ln / len : float3(0.0, 0.0, 1.0);
        float3 normal = in.axisX * n.x + in.axisY * n.y + in.axisZ * n.z;
        in.normal = normal;
        float3 view = normalize(u.camPos.xyz - in.world);
        float own = n.z + dot(in.axisZ, view);
        float3 others[4] = { in.axisX, -in.axisX, in.axisY, -in.axisY };
        float reachOf[4] = { n.x, -n.x, n.y, -n.y };
        for (int k = 0; k < 4; k++) {
            if (reachOf[k] > 0.0005 && reachOf[k] + dot(others[k], view) > own + 0.008) { return false; }
        }
        return true;
    }

    static float4 loom3dPanelColor(PO in, bool front, constant U &u, depth2d<float> shadowMap, sampler ss, float4 t) {
        VO v;
        v.position = in.position; v.world = in.world; v.normal = front ? in.normal : -in.normal; v.color = in.color; v.lightPos = in.lightPos; v.params = in.params;
        float3 albedo = t.rgb / t.a * in.color.rgb;
        float3 col = loom3dShade(v, albedo, 1.0, u, shadowMap, ss);
        col = mix(albedo, col, saturate(in.shade));
        return float4(col * t.a, t.a);
    }

    fragment float4 loom3dPanelFragment(PO in [[stage_in]], bool front [[front_facing]], constant U &u [[buffer(0)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]], texture2d<float> panel [[texture(1)]], sampler ls [[sampler(1)]]) {
        PO p = in;
        if (!loom3dPanelBevel(p, u)) { discard_fragment(); }
        float4 t = panel.sample(ls, p.uv);
        if (t.a < 0.004) { discard_fragment(); }
        return loom3dPanelColor(p, front, u, shadowMap, ss, t);
    }

    fragment GOut loom3dPanelFragmentG(PO in [[stage_in]], bool front [[front_facing]], constant U &u [[buffer(0)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]], texture2d<float> panel [[texture(1)]], sampler ls [[sampler(1)]]) {
        PO p = in;
        if (!loom3dPanelBevel(p, u)) { discard_fragment(); }
        float4 t = panel.sample(ls, p.uv);
        if (t.a < 0.004) { discard_fragment(); }
        GOut o;
        o.color = loom3dPanelColor(p, front, u, shadowMap, ss, t);
        o.g = loom3dGBuffer(p.world, p.normal, p.params, u);
        return o;
    }

    static float4x4 loom3dSkinMatrix(ModelV v, Inst i, const device float4x4 *bones) {
        uint maxJ = i.boneCount - 1u;
        return bones[i.boneOffset + min(uint(v.joints.x), maxJ)] * v.weights.x
             + bones[i.boneOffset + min(uint(v.joints.y), maxJ)] * v.weights.y
             + bones[i.boneOffset + min(uint(v.joints.z), maxJ)] * v.weights.z
             + bones[i.boneOffset + min(uint(v.joints.w), maxJ)] * v.weights.w;
    }

    static PO loom3dModelMake(ModelV v, Inst i, constant U &u, const device float4x4 *bones) {
        float3 lp = v.posU.xyz;
        float3 ln = v.normV.xyz;
        if (i.boneCount > 0u) {
            float4x4 s = loom3dSkinMatrix(v, i, bones);
            lp = (s * float4(lp, 1.0)).xyz;
            ln = float3x3(s[0].xyz, s[1].xyz, s[2].xyz) * ln;
        }
        float4 w = i.m * float4(lp, 1.0);
        if (v.pad.x != 0u) {
            float2 off = float2(as_type<short2>(v.pad.x)) / 1024.0 * length(i.m[0].xyz);
            w.xyz += u.camRight.xyz * off.x + u.camUp.xyz * off.y;
        }
        float3 c0 = i.m[0].xyz, c1 = i.m[1].xyz, c2 = i.m[2].xyz;
        float3 s2 = max(float3(dot(c0, c0), dot(c1, c1), dot(c2, c2)), float3(1e-8));
        PO o;
        o.position = u.viewProj * w;
        o.world = w.xyz;
        o.normal = float3x3(c0, c1, c2) * (ln / s2);
        o.color = unpack_unorm4x8_to_float(i.color);
        o.lightPos = u.lightViewProj * w;
        o.params = i.params;
        o.uv = float2(v.posU.w, 1.0 - v.normV.w);
        o.axisX = float3(0.0); o.axisY = float3(0.0); o.axisZ = float3(0.0); o.centre = float3(0.0); o.bevel = float4(0.0); o.shade = 1.0;
        if ((i.params & 64u) != 0u) { o.position = float4(0.0, 0.0, -2.0, 1.0); }
        return o;
    }

    vertex PO loom3dModelVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device ModelV *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]], const device float4x4 *bones [[buffer(3)]]) {
        return loom3dModelMake(verts[vid], inst[iid], u, bones);
    }

    vertex VOG loom3dModelVertexGlyph(uint vid [[vertex_id]], uint iid [[instance_id]], const device ModelV *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]], const device float4x4 *bones [[buffer(3)]]) {
        ModelV v = verts[vid];
        Inst i = inst[iid];
        PO p = loom3dModelMake(v, i, u, bones);
        VOG o;
        o.position = p.position; o.world = p.world; o.normal = p.normal; o.color = p.color; o.lightPos = p.lightPos; o.params = p.params; o.uv = p.uv;
        o.local = v.posU.xyz * loom3dInstanceScale(i);
        o.localNormal = v.normV.xyz;
        o.card = 0u;
        if (v.pad.x != 0u) {
            short2 corner = as_type<short2>(v.pad.x);
            o.local = float3(corner.x > 0 ? 1.0 : 0.0, corner.y > 0 ? 0.0 : 1.0, 0.0);
            o.card = loom3dHashCell(int2(as_type<int>(v.posU.x), as_type<int>(v.posU.z) ^ as_type<int>(v.posU.y))) | 1u;
        }
        return o;
    }

    fragment float4 loom3dModelFragmentGlyph(VOG in [[stage_in]], bool front [[front_facing]], constant U &u [[buffer(0)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]], texture2d<float> albedo [[texture(1)]], sampler ms [[sampler(1)]],
            constant GlyphMat *glyphs [[buffer(3)]], texture2d_array<float> atlas [[texture(2)]], texture2d_array<float> extra [[texture(3)]], sampler gs [[sampler(2)]]) {
        float3 base = in.color.rgb;
        if ((in.params & 16u) != 0u) { base *= albedo.sample(ms, in.uv).rgb; }
        float ink = 0.0;
        float3 stroke = base;
        GlyphMat g = glyphs[(in.params >> 8) & 127u];
        bool glyph = (in.params & 3u) == 3u;
        if (glyph) {
            if (g.countSparseInk.w > 3.5) { return float4(loom3dWater(in.world, base, g, u, atlas, extra, gs, shadowMap, ss), 1.0); }
            if (in.card != 0u) {
                ink = loom3dCardInk(in.local.xy, in.card, g, atlas, extra, gs);
                float grain = 1.0 + (float(in.card >> 24) / 255.0 - 0.5) * g.cellFillGrain.w;
                stroke = base * grain;
                base = loom3dWeathered(base * grain * mix(g.cellFillGrain.z, g.countSparseInk.z, ink), ink, in.normal, u);
            } else {
                float light = g.extra.z > 0.0 ? loom3dLightLevel(in.world, in.normal, u, shadowMap, ss) : 0.0;
                base = loom3dWeathered(loom3dGlyphAlbedo(base, in.local, in.localNormal, g, atlas, extra, gs, ink, stroke, in.world, float((in.params >> 16) & 255u) / 8.0, light, u), ink, in.normal, u);
            }
            if (g.extra.x > 0.0 && ink < g.extra.x) { discard_fragment(); }
        }
        VO v = loom3dFromGlyph(in);
        v.normal = (front || (in.params & 32u) == 0u) ? in.normal : -in.normal;
        float3 lit = loom3dShade(v, base, 1.0, u, shadowMap, ss);
        if (glyph) { lit = loom3dWetSheen(lit, in.world, v.normal, u); }
        return float4(glyph ? loom3dInkFloor(lit, stroke, ink, g, in.world, u) : lit, 1.0);
    }

    static float4 loom3dShadowCard(ModelV v, Inst i, constant U &u, float4 w) {
        if (v.pad.x == 0u) { return w; }
        float2 off = float2(as_type<short2>(v.pad.x)) / 1024.0 * length(i.m[0].xyz);
        float3 L = normalize(u.lightDir.xyz);
        float3 right = cross(float3(0.0, 1.0, 0.0), L);
        right = length(right) > 1e-3 ? normalize(right) : float3(1.0, 0.0, 0.0);
        float3 up = cross(L, right);
        return float4(w.xyz + right * off.x + up * off.y, w.w);
    }

    vertex float4 loom3dModelShadowVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device ModelV *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]], const device float4x4 *bones [[buffer(3)]]) {
        Inst i = inst[iid];
        if ((i.params & 4u) == 0u || (i.params & 64u) != 0u) { return float4(0.0, 0.0, -2.0, 1.0); }
        ModelV v = verts[vid];
        float3 lp = v.posU.xyz;
        if (i.boneCount > 0u) {
            float4x4 s = loom3dSkinMatrix(v, i, bones);
            lp = (s * float4(lp, 1.0)).xyz;
        }
        return u.lightViewProj * loom3dShadowCard(v, i, u, i.m * float4(lp, 1.0));
    }

    struct SGO { float4 position [[position]]; float3 local; float3 localNormal; uint params [[flat]]; uint card [[flat]]; };

    vertex SGO loom3dShadowVertexGlyph(uint vid [[vertex_id]], uint iid [[instance_id]], const device V *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]], const device V *original [[buffer(3)]]) {
        Inst i = inst[iid];
        SGO o;
        o.params = i.params; o.card = 0u; o.local = float3(0.0); o.localNormal = float3(0.0, 1.0, 0.0);
        if ((i.params & 4u) == 0u) { o.position = float4(0.0, 0.0, -2.0, 1.0); return o; }
        V v = sceneVertex(verts, original, i, vid);
        o.position = u.lightViewProj * (i.m * float4(float3(v.p), 1.0));
        o.local = float3(v.p) * loom3dInstanceScale(i);
        o.localNormal = float3(v.n.xyz) / 127.0;
        return o;
    }

    vertex SGO loom3dModelShadowVertexGlyph(uint vid [[vertex_id]], uint iid [[instance_id]], const device ModelV *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]], const device float4x4 *bones [[buffer(3)]]) {
        Inst i = inst[iid];
        SGO o;
        o.params = i.params; o.card = 0u; o.local = float3(0.0); o.localNormal = float3(0.0, 1.0, 0.0);
        if ((i.params & 4u) == 0u || (i.params & 64u) != 0u) { o.position = float4(0.0, 0.0, -2.0, 1.0); return o; }
        ModelV v = verts[vid];
        float3 lp = v.posU.xyz;
        if (i.boneCount > 0u) {
            float4x4 s = loom3dSkinMatrix(v, i, bones);
            lp = (s * float4(lp, 1.0)).xyz;
        }
        o.position = u.lightViewProj * loom3dShadowCard(v, i, u, i.m * float4(lp, 1.0));
        o.local = v.posU.xyz * loom3dInstanceScale(i);
        o.localNormal = v.normV.xyz;
        if (v.pad.x != 0u) {
            short2 corner = as_type<short2>(v.pad.x);
            o.local = float3(corner.x > 0 ? 1.0 : 0.0, corner.y > 0 ? 0.0 : 1.0, 0.0);
            o.card = loom3dHashCell(int2(as_type<int>(v.posU.x), as_type<int>(v.posU.z) ^ as_type<int>(v.posU.y))) | 1u;
        }
        return o;
    }

    fragment void loom3dShadowFragmentGlyph(SGO in [[stage_in]], constant GlyphMat *glyphs [[buffer(3)]], texture2d_array<float> atlas [[texture(2)]], texture2d_array<float> extra [[texture(3)]], sampler gs [[sampler(2)]]) {
        if ((in.params & 3u) != 3u) { return; }
        GlyphMat g = glyphs[(in.params >> 8) & 127u];
        if (g.extra.x <= 0.0) { return; }
        float ink = in.card != 0u ? loom3dCardInk(in.local.xy, in.card, g, atlas, extra, gs) : loom3dGlyphInkAt(in.local, in.localNormal, g, atlas, extra, gs);
        if (ink < g.extra.x) { discard_fragment(); }
    }

    static float4 loom3dModelColor(PO in, bool front, constant U &u, depth2d<float> shadowMap, sampler ss, texture2d<float> albedo, sampler ms);

    fragment float4 loom3dModelFragment(PO in [[stage_in]], bool front [[front_facing]], constant U &u [[buffer(0)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]], texture2d<float> albedo [[texture(1)]], sampler ms [[sampler(1)]]) {
        return loom3dModelColor(in, front, u, shadowMap, ss, albedo, ms);
    }

    fragment GOut loom3dModelFragmentG(PO in [[stage_in]], bool front [[front_facing]], constant U &u [[buffer(0)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]], texture2d<float> albedo [[texture(1)]], sampler ms [[sampler(1)]]) {
        GOut o;
        o.color = loom3dModelColor(in, front, u, shadowMap, ss, albedo, ms);
        o.g = loom3dGBuffer(in.world, in.normal, in.params, u);
        return o;
    }

    static float4 loom3dModelColor(PO in, bool front, constant U &u, depth2d<float> shadowMap, sampler ss, texture2d<float> albedo, sampler ms) {
        float3 base = in.color.rgb;
        if ((in.params & 16u) != 0u) {
            float4 t = albedo.sample(ms, in.uv);
            base *= t.rgb;
        }
        VO v;
        v.position = in.position;
        v.world = in.world;
        v.normal = (front || (in.params & 32u) == 0u) ? in.normal : -in.normal;
        v.color = in.color;
        v.lightPos = in.lightPos;
        v.params = in.params;
        return float4(loom3dShade(v, base, 1.0, u, shadowMap, ss), 1.0);
    }
    """
}

final class TiltShiftPipelines {
    let down: MTLRenderPipelineState
    let up: MTLRenderPipelineState

    private static let lock = NSLock()
    private static var built: [ObjectIdentifier: TiltShiftPipelines] = [:]
    private static var building: Set<ObjectIdentifier> = []
    private static var failed: Set<ObjectIdentifier> = []

    static func unavailable(on device: MTLDevice) -> Bool {
        lock.withLock { failed.contains(ObjectIdentifier(device)) }
    }

    static func shared(_ device: MTLDevice, wait: Bool) -> TiltShiftPipelines? {
        let id = ObjectIdentifier(device)
        let state = lock.withLock { () -> (ready: TiltShiftPipelines?, usable: Bool, starts: Bool) in
            if let ready = built[id] { return (ready, true, false) }
            if failed.contains(id) { return (nil, false, false) }
            if wait || building.contains(id) { return (nil, true, false) }
            building.insert(id)
            return (nil, true, true)
        }
        if let ready = state.ready { return ready }
        guard state.usable else { return nil }
        if wait { return finish(TiltShiftPipelines(device: device), id) }
        if state.starts {
            DispatchQueue.global(qos: .userInitiated).async { _ = finish(TiltShiftPipelines(device: device), id) }
        }
        return nil
    }

    private static func finish(_ made: TiltShiftPipelines?, _ id: ObjectIdentifier) -> TiltShiftPipelines? {
        lock.withLock {
            building.remove(id)
            if let made {
                if built[id] == nil { built[id] = made }
            } else if built[id] == nil {
                failed.insert(id)
            }
            return built[id]
        }
    }

    init?(device: MTLDevice) {
        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: TiltShiftPipelines.source, options: nil)
        } catch {
            NSLog("Loom3D: the tilt-shift shaders don't compile, so scenes draw without it: %@", "\(error)")
            return nil
        }
        guard let vertex = library.makeFunction(name: "loom3dTiltShiftVertex"),
              let downFragment = library.makeFunction(name: "loom3dTiltShiftDown"),
              let upFragment = library.makeFunction(name: "loom3dTiltShiftUp") else { return nil }
        let downDescriptor = MTLRenderPipelineDescriptor()
        downDescriptor.vertexFunction = vertex
        downDescriptor.fragmentFunction = downFragment
        downDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        let upDescriptor = MTLRenderPipelineDescriptor()
        upDescriptor.vertexFunction = vertex
        upDescriptor.fragmentFunction = upFragment
        let blend = upDescriptor.colorAttachments[0]!
        blend.pixelFormat = .bgra8Unorm
        blend.isBlendingEnabled = true
        blend.sourceRGBBlendFactor = .sourceAlpha
        blend.destinationRGBBlendFactor = .oneMinusSourceAlpha
        blend.sourceAlphaBlendFactor = .zero
        blend.destinationAlphaBlendFactor = .one
        guard let down = try? device.makeRenderPipelineState(descriptor: downDescriptor),
              let up = try? device.makeRenderPipelineState(descriptor: upDescriptor) else { return nil }
        self.down = down
        self.up = up
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct TiltShiftOut { float4 position [[position]]; float2 uv; };

    constant float loom3dTiltLevelSigma[7] = { 0.0, 2.0, 4.47, 9.17, 18.44, 36.93, 73.9 };

    vertex TiltShiftOut loom3dTiltShiftVertex(uint vid [[vertex_id]]) {
        TiltShiftOut o;
        float2 p = float2(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0);
        o.position = float4(p, 0.0, 1.0);
        o.uv = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
        return o;
    }

    float loom3dTiltLevel(float y, float4 shape) {
        float focus = shape.x, band = shape.y;
        float offset = y - focus;
        float distance = offset < 0.0 ? (-offset - band) / max(focus - band, 1e-4) : (offset - band) / max(1.0 - focus - band, 1e-4);
        float sigma = shape.z * smoothstep(0.0, 1.0, distance);
        float level = 0.0;
        for (int k = 0; k < 6; k++) {
            float lo = loom3dTiltLevelSigma[k], hi = loom3dTiltLevelSigma[k + 1];
            if (sigma > lo) { level = float(k) + saturate((sigma * sigma - lo * lo) / (hi * hi - lo * lo)); }
        }
        return min(level, shape.w);
    }

    fragment float4 loom3dTiltShiftDown(TiltShiftOut in [[stage_in]], texture2d<float> source [[texture(0)]], sampler linear [[sampler(0)]]) {
        float2 texel = 1.0 / float2(source.get_width(), source.get_height());
        const float3 weights = float3(6.0, 20.0, 6.0) / 32.0;
        float4 sum = float4(0.0);
        for (int y = 0; y < 3; y++) {
            for (int x = 0; x < 3; x++) {
                float2 offset = float2(float(x - 1), float(y - 1)) * (5.0 / 3.0) * texel;
                sum += source.sample(linear, in.uv + offset) * (weights[x] * weights[y]);
            }
        }
        return sum;
    }

    fragment float4 loom3dTiltShiftUp(TiltShiftOut in [[stage_in]], texture2d<float> coarse [[texture(0)]], sampler linear [[sampler(0)]], constant float4 *params [[buffer(0)]]) {
        float2 texel = 1.0 / float2(coarse.get_width(), coarse.get_height());
        const float3 weights = float3(0.25, 0.5, 0.25);
        float3 sum = float3(0.0);
        for (int y = 0; y < 3; y++) {
            for (int x = 0; x < 3; x++) {
                sum += coarse.sample(linear, in.uv + float2(float(x - 1), float(y - 1)) * texel).rgb * (weights[x] * weights[y]);
            }
        }
        float weight = saturate(loom3dTiltLevel(in.uv.y, params[0]) - params[1].x);
        float noise = fract(52.9829189 * fract(dot(in.position.xy, float2(0.06711056, 0.00583715))));
        return float4(sum + (noise - 0.5) * params[1].y / 255.0, weight);
    }
    """
}

final class TiltShiftPass {
    private(set) var levels: [MTLTexture] = []
    private(set) var pending = false
    private var targetSize = SIMD2<Int>(0, 0)
    private let pass = MTLRenderPassDescriptor()
    static let bytesPerTargetPixel = 4.0 / 3.0

    init() {
        pass.colorAttachments[0].storeAction = .store
    }

    var textureBytes: Int { levels.reduce(0) { $0 + $1.width * $1.height * 4 } }

    func release() {
        levels = []
        targetSize = .zero
        pending = false
    }

    private func prepare(device: MTLDevice, size: SIMD2<Int>, count: Int) -> Bool {
        if size != targetSize {
            levels = []
            targetSize = size
        }
        if levels.count > count { levels.removeLast(levels.count - count) }
        var w = size.x, h = size.y
        for k in 0 ..< count {
            w = (w + 1) / 2
            h = (h + 1) / 2
            guard k >= levels.count else { continue }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            guard let texture = device.makeTexture(descriptor: d) else {
                release()
                return false
            }
            levels.append(texture)
        }
        return levels.count == count
    }

    func encode(_ commands: MTLCommandBuffer, target: MTLTexture, frame: TiltShiftFrame, device: MTLDevice, sampler: MTLSamplerState, wait: Bool) -> Int {
        pending = false
        guard target.usage.contains(.shaderRead), target.pixelFormat == .bgra8Unorm, target.sampleCount == 1 else { return 0 }
        let effect = frame.effect
        let sigma = effect.blur * frame.pixelsPerPoint
        let count = TiltShift3D.levelCount(sigma: sigma, width: target.width, height: target.height)
        guard count > 0 else { return 0 }
        guard let pipelines = TiltShiftPipelines.shared(device, wait: wait) else {
            pending = !TiltShiftPipelines.unavailable(on: device)
            return 0
        }
        guard prepare(device: device, size: SIMD2(target.width, target.height), count: count) else { return 0 }
        var calls = 0
        var source = target
        for level in levels {
            pass.colorAttachments[0].texture = level
            pass.colorAttachments[0].loadAction = .dontCare
            guard let enc = commands.makeRenderCommandEncoder(descriptor: pass) else { return calls }
            enc.setRenderPipelineState(pipelines.down)
            enc.setFragmentTexture(source, index: 0)
            enc.setFragmentSamplerState(sampler, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            calls += 1
            source = level
        }
        let shape = F4(effect.focus, effect.band, sigma, Float(count))
        for k in stride(from: count - 1, through: 0, by: -1) {
            let destination = k == 0 ? target : levels[k - 1]
            pass.colorAttachments[0].texture = destination
            pass.colorAttachments[0].loadAction = .load
            guard let enc = commands.makeRenderCommandEncoder(descriptor: pass) else { return calls }
            enc.setRenderPipelineState(pipelines.up)
            enc.setFragmentTexture(levels[k], index: 0)
            enc.setFragmentSamplerState(sampler, index: 0)
            let params: [F4] = [shape, F4(Float(k), k == 0 ? 1 : 0, 0, 0)]
            enc.setFragmentBytes(params, length: params.count * MemoryLayout<F4>.stride, index: 0)
            for rows in effect.blurredRows(height: destination.height) {
                enc.setScissorRect(MTLScissorRect(x: 0, y: rows.lowerBound, width: destination.width, height: rows.count))
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                calls += 1
            }
            enc.endEncoding()
        }
        return calls
    }
}

private struct ModelBatch {
    let submesh: ModelSubmesh3D
    let texture: ModelTexture3D?
    let material: ModelMaterial3D
    var indexStart = 0
    var indexCount = -1
    var doubleSided: Bool { material.isDoubleSided }
    var start = 0
    var count = 0
}

private struct ModelAssetDraw {
    let batches: Range<Int>
    var count = 0
}

typealias DrawableRelay3D = FrameRelay3D<CAMetalDrawable>

extension FrameRelay3D where Frame == CAMetalDrawable {
    static var patience: TimeInterval { 0.0015 }

    func take(_ layer: CAMetalLayer, patience: TimeInterval) -> Take {
        let width = Int(layer.drawableSize.width), height = Int(layer.drawableSize.height)
        return take(patience: patience) {
            $0.texture.width == width && $0.texture.height == height && $0.texture.isFramebufferOnly == layer.framebufferOnly
        }
    }

    func prefetch(_ layer: CAMetalLayer) { prefetch { layer.nextDrawable() } }
}

final class SceneRenderer {
    let metal: Metal3D
    let layer = CAMetalLayer()
    static let framesInFlight = 3
    var buffers: [MTLBuffer] = []
    var instanceCapacity = 0
    var boneBuffers: [MTLBuffer] = []
    var boneCapacity = 0
    var frame = 0
    let inFlight = DispatchSemaphore(value: SceneRenderer.framesInFlight)
    var msaaColor: MTLTexture?
    var msaaDepth: MTLTexture?
    var shadowMap: MTLTexture?
    var shadowSize = 0
    let pass = MTLRenderPassDescriptor()
    let shadowPass = MTLRenderPassDescriptor()
    private let terrainShadows = TerrainShadows()
    private var cullCamera: M4?
    private var cullMargin: Float = 0
    var stats = Frame3DStats()
    var lastGPUMs: Double = 0
    var asciiSets = AsciiNodeSets()
    let tiltShiftPass = TiltShiftPass()

    func asciiBits(_ n: Node3D) -> UInt32 {
        if n.asciiExposure == 1 && n.asciiFill == 0 && n.asciiEdges && n.asciiDetail == 1 && n.asciiTint.w == 0 { return 0 }
        return asciiSets.bits(F4(n.asciiExposure, n.asciiFill, n.asciiEdges ? 0 : 1, n.asciiDetail), tint: n.asciiTint)
    }
    private var visiblePrimitives: [Node3D] = []
    private var visibleGrass: [Node3D] = []
    private(set) var glyphsPending = false
    var resourcesPending: Bool { glyphsPending || tiltShiftPass.pending || drawablePending }
    let drawables = DrawableRelay3D()
    var relaysDrawables = false
    private(set) var drawablePending = false
    private var dustCards: [GrassCard] = []
    private let particleHeights = ParticleHeightTexture3D()
    private var glyphBuffer: MTLBuffer?
    private var glyphBufferVersion = -1
    private var extraAtlas: GlyphAtlas3D?
    private(set) var particleDraws: [(node: Node3D, rank: Float)] = []

    func extraGlyphTexture(_ scene: Scene3DModel, wait: Bool) -> (texture: MTLTexture?, pending: Bool) {
        let wanted = scene.glyphCodes.scalars
        guard !wanted.isEmpty else { return (metal.blankGlyphs, false) }
        if extraAtlas?.scalars.count != wanted.count || extraAtlas?.scalars != wanted {
            if let built = metal.extraGlyphAtlas(wanted, wait: wait) {
                extraAtlas = built
            } else {
                return (extraAtlas?.texture ?? metal.blankGlyphs, !metal.extraGlyphsFailed(wanted))
            }
        }
        return (extraAtlas?.texture ?? metal.blankGlyphs, false)
    }

    func rankParticles(_ scene: Scene3DModel, camera: F3, planes: [F4]) {
        particleDraws.removeAll(keepingCapacity: true)
        let wind = scene.sceneWindVelocity * scene.gust
        for n in scene.particleNodes where n.shown {
            guard let spec = n.particles, spec.count > 0 else { continue }
            let rank: Float
            if spec.followCamera {
                rank = -1
            } else {
                let box = spec.bounds(centre: n.worldPosition + spec.at, windVelocity: wind)
                guard Scene3DModel.visible(planes, box.lo, box.hi, margin: 0) else { continue }
                rank = simd_length(simd_clamp(camera, box.lo, box.hi) - camera)
            }
            var k = particleDraws.count
            if k >= ParticlesSpec3D.maxSystems {
                guard let last = particleDraws.last, rank < last.rank else { continue }
                particleDraws.removeLast()
                k -= 1
            }
            particleDraws.append((n, rank))
            while k > 0 && particleDraws[k - 1].rank > rank {
                particleDraws.swapAt(k - 1, k)
                k -= 1
            }
        }
    }

    func glyphTableBuffer(_ scene: Scene3DModel) -> MTLBuffer? {
        if glyphBufferVersion != scene.glyphTableVersion || glyphBuffer == nil {
            let table = scene.glyphTable.isEmpty ? [GlyphGPU()] : Array(scene.glyphTable.prefix(GlyphMaterial3D.maxPerScene))
            glyphBuffer = metal.device.makeBuffer(bytes: table, length: table.count * MemoryLayout<GlyphGPU>.stride, options: .storageModeShared)
            glyphBufferVersion = scene.glyphTableVersion
        }
        return glyphBuffer
    }

    static func surfaceParams(_ n: Node3D, material: UInt8, roughness: UInt8, metalness: UInt8, glyphIndex: Int? = nil) -> UInt32 {
        let glyph = glyphIndex ?? n.glyphIndex
        if material == 3 { return glyph >= 0 ? 3 | UInt32(glyph) << 8 | UInt32(min(255, max(0, Int(n.livePhase * 8)))) << 16 : 1 | 128 << 8 }
        return UInt32(material) | UInt32(roughness) << 8 | UInt32(metalness) << 16
    }
    private var shadowFringe: [Node3D] = []
    private var visibleModels: [(node: Node3D, assetDraw: Int, instance: Int)] = []
    private var modelBatches: [ModelBatch] = []
    private var modelAssetDraws: [ModelAssetDraw] = []
    private var modelAssetDrawIndex: [ObjectIdentifier: Int] = [:]
    static let uniformBytes = 1024
    static let instanceStride = MemoryLayout<Instance3D>.stride
    static let boneStride = MemoryLayout<M4>.stride
    private static let maxModelInstances = 65_536
    private static let maxBoneMatrices = 65_536

    init?() {
        guard let m = Metal3D.shared() else { return nil }
        metal = m
        layer.device = m.device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        if #available(macOS 10.13.2, *) { layer.maximumDrawableCount = SceneRenderer.framesInFlight }
        layer.allowsNextDrawableTimeout = true
        layer.isOpaque = false
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "contentsScale": NSNull()]
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        shadowPass.depthAttachment.loadAction = .clear
        shadowPass.depthAttachment.storeAction = .store
        shadowPass.depthAttachment.clearDepth = 1
    }

    func resize(_ size: CGSize, scale: CGFloat, textureCap: Int, ascii: Bool = false, tiltShift: Bool = false) -> CGSize {
        guard size.width >= 1, size.width <= 16_384,
              size.height >= 1, size.height <= 16_384 else { return .zero }
        releasedOffscreen = false
        if layer.framebufferOnly == tiltShift { layer.framebufferOnly = !tiltShift }
        if !tiltShift { tiltShiftPass.release() }
        var s = scale.isFinite ? min(max(1, scale), 8) : 1
        let perPixel = Double(4 * SceneRenderer.framesInFlight + (ascii ? 3 : metal.memoryless ? 0 : 8 * Metal3D.sampleCount)) + (tiltShift ? TiltShiftPass.bytesPerTargetPixel : 0)
        let bytes = Double(size.width * size.height) * perPixel
        let budget = Double(max(1 << 20, textureCap - shadowSize * shadowSize * 4))
        if bytes * Double(s * s) > budget { s = CGFloat((budget / bytes).squareRoot()) }
        let drawable = CGSize(width: min(16_384, max(1, floor(size.width * s))),
                              height: min(16_384, max(1, floor(size.height * s))))
        if layer.contentsScale != s { layer.contentsScale = s }
        if layer.drawableSize != drawable {
            layer.drawableSize = drawable
            msaaColor = nil
            msaaDepth = nil
        }
        if ascii {
            msaaColor = nil
            msaaDepth = nil
        } else if msaaColor == nil {
            let w = Int(drawable.width), h = Int(drawable.height)
            let c = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            c.textureType = .type2DMultisample
            c.sampleCount = Metal3D.sampleCount
            c.usage = .renderTarget
            c.storageMode = Metal3D.attachmentStorage(memoryless: metal.memoryless)
            msaaColor = metal.device.makeTexture(descriptor: c)
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
            d.textureType = .type2DMultisample
            d.sampleCount = Metal3D.sampleCount
            d.usage = .renderTarget
            d.storageMode = Metal3D.attachmentStorage(memoryless: metal.memoryless)
            msaaDepth = metal.device.makeTexture(descriptor: d)
        }
        stats.drawableBytes = Int(Double(drawable.width * drawable.height) * perPixel) + shadowSize * shadowSize * 4
        return drawable
    }

    private(set) var releasedOffscreen = false

    func releaseOffscreenMemory() {
        drawables.reset()
        layer.drawableSize = CGSize(width: 1, height: 1)
        msaaColor = nil
        msaaDepth = nil
        shadowMap = nil
        shadowSize = 0
        tiltShiftPass.release()
        terrainShadows.invalidate()
        releasedOffscreen = true
    }

    func ensureShadowMap(_ size: Int) {
        guard shadowSize != size || shadowMap == nil else { return }
        terrainShadows.invalidate()
        if size == 0 { shadowMap = nil; shadowSize = 0; return }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: size, height: size, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        shadowMap = metal.device.makeTexture(descriptor: d)
        shadowSize = size
    }

    func ensureCapacity(_ n: Int) -> Bool {
        guard n > instanceCapacity || buffers.isEmpty else { return true }
        let c = max(n, instanceCapacity * 2, 256)
        let length = SceneRenderer.uniformBytes + c * SceneRenderer.instanceStride
        let made = (0..<SceneRenderer.framesInFlight).compactMap { _ in metal.device.makeBuffer(length: length, options: .storageModeShared) }
        guard made.count == SceneRenderer.framesInFlight else { return false }
        buffers = made
        instanceCapacity = c
        return true
    }

    func ensureBoneCapacity(_ n: Int) -> Bool {
        guard n > 0 else { return true }
        guard n <= Self.maxBoneMatrices else { return false }
        guard n > boneCapacity || boneBuffers.isEmpty else { return true }
        let c = min(Self.maxBoneMatrices, max(n, boneCapacity * 2, 256))
        let length = c * SceneRenderer.boneStride
        let made = (0..<SceneRenderer.framesInFlight).compactMap { _ in metal.device.makeBuffer(length: length, options: .storageModeShared) }
        guard made.count == SceneRenderer.framesInFlight else { return false }
        boneBuffers = made
        boneCapacity = c
        return true
    }

    private(set) var ascii: AsciiRenderer?
    private var asciiFailed = false
    var asciiUnavailable: Bool { asciiFailed || metal.gbufferPipelines == nil }

    private func prepareAscii(_ frame: AsciiFrame?, target: SIMD2<Int>, textureCap: Int) -> AsciiRenderer? {
        guard let frame, !asciiFailed, metal.gbufferPipelines != nil else {
            if frame == nil { ascii = nil }
            return nil
        }
        if ascii == nil {
            ascii = AsciiRenderer(metal: metal)
            if ascii == nil { asciiFailed = true }
        }
        guard let a = ascii else { return nil }
        let budget = max(1 << 20, textureCap - target.x * target.y * 4 * SceneRenderer.framesInFlight - shadowSize * shadowSize * 4)
        return a.prepare(drawable: target, scale: frame.scale, config: frame.config, budget: budget) ? a : nil
    }

    func bindMaterial(_ enc: MTLRenderCommandEncoder, _ shader: SceneMaterialShader, scene: Scene3DModel, uniforms: Uniforms3D, target: SIMD2<Int>) {
        var values: [Float] = [uniforms.camPos.x, uniforms.camPos.y, uniforms.camPos.z, 1, -uniforms.lightDir.x, -uniforms.lightDir.y, -uniforms.lightDir.z, uniforms.lightDir.w,
                               Float(target.x), Float(target.y), Float(scene.time.truncatingRemainder(dividingBy: 3600)), scene.scale]
        values += LoomShaders.pack(shader.args, theme: .light)
        enc.setFragmentBytes(&values, length: values.count * MemoryLayout<Float>.size, index: 4)
        let inputs = shader.textures.flatMap { scene.materialTextures[$0] } as? LoomMaterialTextures
        let textures = inputs?.textures ?? []
        let samplers = inputs?.samplers ?? []
        for i in 0..<2 {
            enc.setFragmentTexture((i < textures.count ? textures[i] : nil) ?? LoomShaders.placeholderTexture, index: 5 + i)
            enc.setFragmentSamplerState((i < samplers.count ? samplers[i] : nil) ?? LoomShaders.placeholderSampler, index: 4 + i)
        }
        enc.setFragmentTexture(LoomShaders.placeholderTexture, index: 7)
    }

    func draw(_ scene: Scene3DModel, uniforms: inout Uniforms3D, planes: [F4], clear: MTLClearColor, shadows: Bool, triangleCap: Int, panels: [PanelDraw] = [], snapshot: MTLTexture? = nil, ascii asciiFrame: AsciiFrame? = nil, textureCap: Int = 0, tiltShift: TiltShiftFrame? = nil) -> Bool {
        defer { asciiSets.reset() }
        var relayed: CAMetalDrawable?
        var relayWait: CFTimeInterval = 0
        if snapshot == nil {
            let takeStart = CACurrentMediaTime()
            let take = drawables.take(layer, patience: relaysDrawables ? DrawableRelay3D.patience : 0)
            relayWait = CACurrentMediaTime() - takeStart
            switch take {
            case let .ready(d): relayed = d
            case .fetching where relaysDrawables:
                drawablePending = true
                stats.skipped += 1
                stats.drawableWaitMs = relayWait * 1000
                return false
            default: break
            }
            drawablePending = false
        }
        let nodes = scene.nodes
        let targetSize = snapshot.map { SIMD2($0.width, $0.height) } ?? SIMD2(Int(layer.drawableSize.width), Int(layer.drawableSize.height))
        let asciiRenderer = prepareAscii(asciiFrame, target: targetSize, textureCap: textureCap)
        let pipes = asciiRenderer == nil ? nil : metal.gbufferPipelines
        if let asciiRenderer, snapshot == nil {
            stats.drawableBytes = targetSize.x * targetSize.y * 4 * SceneRenderer.framesInFlight + shadowSize * shadowSize * 4 + asciiRenderer.textureBytes + tiltShiftPass.textureBytes
        }
        if scene.batchesDirty { scene.rebuildBatches(); terrainShadows.invalidate() }
        visiblePrimitives.removeAll(keepingCapacity: true)
        visibleGrass.removeAll(keepingCapacity: true)
        shadowFringe.removeAll(keepingCapacity: true)
        visibleModels.removeAll(keepingCapacity: true)
        modelBatches.removeAll(keepingCapacity: true)
        modelAssetDraws.removeAll(keepingCapacity: true)
        modelAssetDrawIndex.removeAll(keepingCapacity: true)

        var visible = 0, culled = 0, triangles = 0
        var fringeTriangles = 0
        var totalModelInstances = 0
        var totalBones = 0
        var grassCards = 0
        let grassBudget = GlyphGrass3D.cardBudget(scene.trust)
        let batchCount = scene.batches.count
        for b in 0..<batchCount {
            scene.batches[b].count = 0
            scene.batches[b].mainCount = 0
            scene.batches[b].shadowDirty = false
        }
        let margin: Float = shadows ? 2 : 0
        let reuseCull = !scene.hasCrossAttachments && cullMargin == margin && cullCamera.map { simd_equal($0, uniforms.viewProj) } == true
        cullCamera = scene.hasCrossAttachments ? nil : uniforms.viewProj
        cullMargin = margin
        guard planes.count == 6 else { return false }
        for n in nodes where n.hasBounds && n.visible {
            if n.batch >= 0 {
                var fringe = false
                if n.meshFlags != 0 {
                    if !reuseCull || n.terrainVisibility == .unknown {
                        n.terrainVisibility = TerrainVisibility(planes: planes, lo: n.lo, hi: n.hi, margin: margin)
                    }
                    if n.terrainVisibility == .hidden { culled += 1; continue }
                    fringe = n.terrainVisibility == .shadow
                } else if !M3D.boxVisible(planes, n.lo, n.hi, margin: margin) { culled += 1; continue }
                let t = scene.batches[n.batch].mesh.triangles
                if triangles + t > triangleCap { culled += 1; continue }
                triangles += t
                scene.batches[n.batch].count += 1
                if fringe {
                    shadowFringe.append(n)
                    scene.batches[n.batch].mainCount -= 1
                    fringeTriangles += t
                } else {
                    visiblePrimitives.append(n)
                }
                visible += 1
            } else if n.kind == .model, let asset = n.modelAsset {
                if !M3D.boxVisible(planes, n.lo, n.hi, margin: margin) { culled += 1; continue }
                let part = n.partName.isEmpty ? nil : n.modelPart
                if !n.partName.isEmpty && part == nil { culled += 1; continue }
                let t = part?.triangles ?? asset.totalTriangles
                let pieces = part?.pieces.count ?? asset.submeshes.count
                let jointCount = asset.skeleton?.joints.count ?? 0
                guard t <= triangleCap - triangles,
                      pieces <= Self.maxModelInstances - totalModelInstances,
                      jointCount <= Self.maxBoneMatrices - totalBones else { culled += 1; continue }
                triangles += t
                totalModelInstances += pieces
                totalBones += jointCount
                let id = part.map { ObjectIdentifier($0) } ?? ObjectIdentifier(asset)
                let draw: Int
                if let index = modelAssetDrawIndex[id] {
                    draw = index
                } else {
                    draw = modelAssetDraws.count
                    modelAssetDrawIndex[id] = draw
                    let start = modelBatches.count
                    if let part {
                        for piece in part.pieces where piece.submesh < asset.submeshes.count {
                            let sub = asset.submeshes[piece.submesh]
                            let mat = asset.material(at: sub.materialIndex)
                            let tex = asset.textures.indices.contains(mat.textureIndex) ? asset.textures[mat.textureIndex] : nil
                            modelBatches.append(ModelBatch(submesh: sub, texture: tex, material: mat, indexStart: piece.indexStart, indexCount: piece.indexCount))
                        }
                    } else {
                        for sub in asset.submeshes {
                            let mat = asset.material(at: sub.materialIndex)
                            let tex = asset.textures.indices.contains(mat.textureIndex) ? asset.textures[mat.textureIndex] : nil
                            modelBatches.append(ModelBatch(submesh: sub, texture: tex, material: mat))
                        }
                    }
                    modelAssetDraws.append(ModelAssetDraw(batches: start..<modelBatches.count))
                }
                visibleModels.append((n, draw, modelAssetDraws[draw].count))
                modelAssetDraws[draw].count += 1
            } else if n.kind == .grass, let grass = n.grass {
                guard M3D.boxVisible(planes, n.lo, n.hi, margin: 0), grass.cards.count <= grassBudget - grassCards else { culled += 1; continue }
                grassCards += grass.cards.count
                visibleGrass.append(n)
            }
        }

        let neededInstances = visible + totalModelInstances + panels.count
        guard ensureCapacity(max(neededInstances, scene.authoredNodes.count + panels.count)) else { return false }
        guard ensureBoneCapacity(totalBones) else { return false }
        guard inFlight.wait(timeout: .now()) == .success else { stats.skipped += 1; return false }
        let slot = frame % buffers.count
        let buffer = buffers[slot]
        let boneBuffer = totalBones > 0 ? boneBuffers[slot % boneBuffers.count] : nil
        frame += 1

        var start = 0
        for b in 0..<batchCount {
            scene.batches[b].start = start
            scene.batches[b].mainCount += scene.batches[b].count
            start += scene.batches[b].count
            scene.batches[b].count = 0
        }
        for draw in modelAssetDraws {
            for b in draw.batches {
                modelBatches[b].start = start
                modelBatches[b].count = draw.count
                start += draw.count
            }
        }
        let panelStart = start

        guard panelStart + panels.count <= instanceCapacity,
              buffer.length >= SceneRenderer.uniformBytes,
              instanceCapacity <= (buffer.length - SceneRenderer.uniformBytes) / SceneRenderer.instanceStride,
              totalBones <= (boneBuffer?.length ?? 0) / SceneRenderer.boneStride else {
            inFlight.signal()
            return false
        }
        let cameraViewProj = uniforms.viewProj
        if let asciiRenderer { uniforms.viewProj = asciiRenderer.projection(view: targetSize) * cameraViewProj }
        defer { uniforms.viewProj = cameraViewProj }
        let base = buffer.contents()
        base.storeBytes(of: uniforms, as: Uniforms3D.self)
        let out = (base + SceneRenderer.uniformBytes).bindMemory(to: Instance3D.self, capacity: instanceCapacity)
        let placed = visiblePrimitives.count + shadowFringe.count
        func writeInstance(_ n: Node3D) {
            let k = scene.batches[n.batch].start + scene.batches[n.batch].count
            scene.batches[n.batch].count += 1
            let params = Self.surfaceParams(n, material: n.material, roughness: n.roughness, metalness: n.metalness) | (n.castShadow ? 4 : 0) | (n.receiveShadow ? 8 : 0) | UInt32(n.asciiStyle) << 28 | asciiBits(n)
            let flags = n.meshFlags
            let identity: UInt32 = flags & 64 != 0 && simd_equal(n.instance, M3D.identity) ? 128 : 0
            out[k] = Instance3D(m: n.instance, color: n.color, params: params | flags | identity, boneOffset: n.meshOffset)
        }

        for n in visiblePrimitives { writeInstance(n) }
        for n in shadowFringe { writeInstance(n) }

        let boneOut = boneBuffer?.contents().bindMemory(to: M4.self, capacity: max(1, boneCapacity))
        var boneCursor: UInt32 = 0
        var placedModels = 0
        var modelGlyphs = false
        for entry in visibleModels {
            let n = entry.node
            guard let asset = n.modelAsset else { continue }
            var nodeBoneOffset: UInt32 = 0
            var nodeBoneCount: UInt32 = 0
            if let skel = asset.skeleton, !skel.joints.isEmpty, let boneOut {
                n.ensurePoseEvaluated()
                let jc = skel.joints.count
                nodeBoneOffset = boneCursor
                nodeBoneCount = UInt32(jc)
                if let player = n.animPlayer, player.skinMatrices.count == jc {
                    for j in 0..<jc {
                        boneOut[Int(boneCursor) + j] = player.skinMatrices[j]
                    }
                } else {
                    for j in 0 ..< jc {
                        boneOut[Int(boneCursor) + j] = M3D.identity
                    }
                }
                boneCursor += UInt32(jc)
            }
            for b in modelAssetDraws[entry.assetDraw].batches {
                let batch = modelBatches[b]
                let mat = batch.material
                let k = batch.start + entry.instance
                let matKind: UInt8 = n.hasMaterialOverride ? n.material : mat.materialKind
                let rough: UInt8 = n.hasMaterialOverride ? n.roughness : mat.roughness
                let metalVal: UInt8 = n.hasMaterialOverride ? n.metalness : mat.metalness
                let materialIndex = batch.submesh.materialIndex
                let own = n.materialTints.indices.contains(materialIndex) ? n.materialTints[materialIndex] : .none
                let overridden = own.flags & MaterialTint3D.overrides != 0
                let tint = overridden ? own.packed(material: mat.packedColor, node: n.hasColorOverride ? n.color : nil) : (n.hasColorOverride ? SceneColor3D.multiplied(mat.packedColor, n.color) : mat.packedColor)
                let hasTexFlag: UInt32 = batch.texture != nil && own.flags & MaterialTint3D.dropsTexture == 0 ? 16 : 0
                let doubleSidedFlag: UInt32 = mat.isDoubleSided ? 32 : 0
                let hiddenFlag: UInt32 = !n.hiddenSubmeshes.isEmpty && n.hiddenSubmeshes.contains(ObjectIdentifier(batch.submesh)) ? 64 : 0
                let glyphIndex = n.glyphMaterialSlots.indices.contains(batch.submesh.materialIndex) ? n.glyphMaterialSlots[batch.submesh.materialIndex] : n.glyphIndex
                if matKind == 3 && glyphIndex >= 0 { modelGlyphs = true }
                let params = Self.surfaceParams(n, material: matKind, roughness: rough, metalness: metalVal, glyphIndex: glyphIndex) | (n.castShadow ? 4 : 0) | (n.receiveShadow ? 8 : 0) | hasTexFlag | doubleSidedFlag | hiddenFlag | UInt32(n.asciiStyle) << 28 | asciiBits(n)
                let useBones = batch.submesh.isSkinned ? nodeBoneCount : 0
                out[k] = Instance3D(m: n.instance, color: tint, params: params, boneOffset: nodeBoneOffset, boneCount: useBones)
                placedModels += 1
            }
        }

        for (i, p) in panels.enumerated() { out[panelStart + i] = p.instance }
        let card = panels.isEmpty ? nil : metal.gpu(metal.card)
        let bevelCard = panels.contains(where: { $0.bevel > 0 }) ? metal.gpu(metal.bevelCard) : nil
        guard let commands = metal.queue.makeCommandBuffer() else { inFlight.signal(); return false }
        var calls = 0
        var shadowRect: TerrainShadowRect?
        let clearPipeline = scene.terrains.isEmpty ? nil : metal.shadowClear
        if shadows && placed > 0 && shadowMap != nil && !scene.hasTerrainWork && !scene.terrains.isEmpty && visibleModels.isEmpty && panels.isEmpty
            && !visiblePrimitives.contains(where: { $0.deformedMesh != nil }) && clearPipeline != nil && metal.overwriteDepth != nil {
            shadowRect = terrainShadows.update(main: visiblePrimitives, fringe: shadowFringe, light: uniforms.lightViewProj, size: shadowSize, scene: scene)
        } else {
            terrainShadows.invalidate()
        }
        if shadows, shadowRect?.empty != true, let map = shadowMap, placed > 0 || placedModels > 0 || card != nil {
            shadowPass.depthAttachment.texture = map
            shadowPass.depthAttachment.loadAction = shadowRect == nil ? .clear : .load
            if let enc = commands.makeRenderCommandEncoder(descriptor: shadowPass) {
                if let rect = shadowRect, let clearPipeline {
                    enc.setScissorRect(MTLScissorRect(x: rect.lo.x, y: rect.lo.y, width: rect.hi.x - rect.lo.x, height: rect.hi.y - rect.lo.y))
                    enc.setRenderPipelineState(clearPipeline)
                    enc.setDepthStencilState(metal.overwriteDepth)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                    calls += 1
                }
                enc.setDepthStencilState(metal.depthLess)
                enc.setFrontFacing(.counterClockwise)
                enc.setDepthBias(2, slopeScale: 2.5, clamp: 0.02)
                enc.setVertexBuffer(buffer, offset: 0, index: 2)
                enc.setVertexBuffer(buffer, offset: 0, index: 3)
                let cutout = scene.hasCutout ? metal.glyphResources(wait: false) : nil
                if let cutout, let table = glyphTableBuffer(scene) {
                    enc.setFragmentBuffer(table, offset: 0, index: 3)
                    enc.setFragmentTexture(cutout.atlas.texture, index: 2)
                    enc.setFragmentTexture(extraGlyphTexture(scene, wait: snapshot != nil).texture ?? cutout.atlas.texture, index: 3)
                    enc.setFragmentSamplerState(cutout.atlas.sampler, index: 2)
                }
                if placed > 0 {
                    enc.setRenderPipelineState(metal.shadow)
                    enc.setCullMode(.back)
                    var cutting = false
                    for b in scene.batches where b.count > 0 && (shadowRect == nil || b.shadowDirty) {
                        guard let g = metal.gpu(b.mesh) else { continue }
                        let wantsCutout = b.material == 3 && cutout?.shadowCutout != nil
                        if wantsCutout != cutting {
                            cutting = wantsCutout
                            enc.setRenderPipelineState(cutting ? cutout!.shadowCutout! : metal.shadow)
                            enc.setCullMode(cutting ? .none : .back)
                        }
                        if let original = b.mesh.terrainBase?.buffer { enc.setVertexBuffer(original, offset: 0, index: 3) }
                        enc.setVertexBuffer(g.vertices, offset: 0, index: 0)
                        enc.setVertexBuffer(buffer, offset: SceneRenderer.uniformBytes + b.start * SceneRenderer.instanceStride, index: 1)
                        enc.drawIndexedPrimitives(type: g.primitive, indexCount: g.indexCount, indexType: g.indexType, indexBuffer: g.indices, indexBufferOffset: 0, instanceCount: b.count)
                        calls += 1
                    }
                }
                if placedModels > 0, let mShadow = (modelGlyphs ? cutout?.shadowCutoutModel : nil) ?? metal.modelShadow {
                    enc.setRenderPipelineState(mShadow)
                    enc.setVertexBuffer(boneBuffer ?? buffer, offset: 0, index: 3)
                    for b in modelBatches where b.count > 0 {
                        guard let g = metal.gpu(b.submesh) else { continue }
                        enc.setCullMode(b.doubleSided || b.submesh.hasCards ? .none : .back)
                        enc.setVertexBuffer(g.vertices, offset: 0, index: 0)
                        enc.setVertexBuffer(buffer, offset: SceneRenderer.uniformBytes + b.start * SceneRenderer.instanceStride, index: 1)
                        enc.drawIndexedPrimitives(type: .triangle, indexCount: b.indexCount >= 0 ? b.indexCount : g.indexCount, indexType: .uint32, indexBuffer: g.indices, indexBufferOffset: b.indexStart * 4, instanceCount: b.count)
                        calls += 1
                    }
                }
                if let g = card {
                    enc.setRenderPipelineState(metal.shadow)
                    enc.setCullMode(.none)
                    enc.setVertexBuffer(g.vertices, offset: 0, index: 0)
                    enc.setVertexBuffer(buffer, offset: SceneRenderer.uniformBytes + panelStart * SceneRenderer.instanceStride, index: 1)
                    enc.drawIndexedPrimitives(type: .triangle, indexCount: g.indexCount, indexType: .uint32, indexBuffer: g.indices, indexBufferOffset: 0, instanceCount: panels.count)
                    calls += 1
                }
                enc.endEncoding()
            } else {
                terrainShadows.invalidate()
            }
        }
        let fetchStart = CACurrentMediaTime()
        let drawable = snapshot == nil ? relayed ?? layer.nextDrawable() : nil
        stats.drawableWaitMs = (relayWait + CACurrentMediaTime() - fetchStart) * 1000
        if drawable != nil, relaysDrawables { drawables.prefetch(layer) }
        guard let target = snapshot ?? drawable?.texture else {
            let s = inFlight
            commands.addCompletedHandler { _ in s.signal() }
            commands.commit()
            stats.skipped += 1
            return false
        }
        let scenePass: MTLRenderPassDescriptor
        if let asciiRenderer {
            scenePass = asciiRenderer.configureScenePass(clear: clear)
        } else {
            pass.colorAttachments[0].texture = msaaColor
            pass.colorAttachments[0].resolveTexture = target
            pass.colorAttachments[0].clearColor = clear
            pass.depthAttachment.texture = msaaDepth
            scenePass = pass
        }
        let mainPipeline = pipes?.main ?? metal.main
        let vignette = asciiRenderer == nil && uniforms.clock.y > 0
        scene.dust.cards(at: scene.time, into: &dustCards)
        rankParticles(scene, camera: F3(uniforms.camPos.x, uniforms.camPos.y, uniforms.camPos.z), planes: planes)
        let wantsGlyphs = !scene.glyphTable.isEmpty || !visibleGrass.isEmpty || vignette || !dustCards.isEmpty || !particleDraws.isEmpty
        let glyphResources = wantsGlyphs ? metal.glyphResources(wait: snapshot != nil) : nil
        let extra: (texture: MTLTexture?, pending: Bool) = glyphResources != nil ? extraGlyphTexture(scene, wait: snapshot != nil) : (nil, false)
        glyphsPending = wantsGlyphs && (glyphResources == nil || extra.pending) && !metal.glyphsUnavailable
        let glyphSet = pipes == nil ? glyphResources?.pipelines : nil
        let atlas = glyphResources?.atlas
        if let enc = commands.makeRenderCommandEncoder(descriptor: scenePass) {
            if let atlas {
                enc.setFragmentTexture(atlas.texture, index: 2)
                enc.setFragmentTexture(extra.texture ?? atlas.texture, index: 3)
                enc.setFragmentSamplerState(atlas.sampler, index: 2)
                if glyphSet != nil, let table = glyphTableBuffer(scene) { enc.setFragmentBuffer(table, offset: 0, index: 3) }
            }
            if placed > 0 {
                enc.setRenderPipelineState(mainPipeline)
                enc.setDepthStencilState(metal.depthLess)
                enc.setCullMode(.back)
                enc.setFrontFacing(.counterClockwise)
                enc.setVertexBuffer(buffer, offset: 0, index: 2)
                enc.setVertexBuffer(buffer, offset: 0, index: 3)
                enc.setFragmentBuffer(buffer, offset: 0, index: 0)
                enc.setFragmentTexture(shadowMap, index: 0)
                enc.setFragmentSamplerState(metal.compareSampler, index: 0)
                let terrainPipeline = scene.terrains.isEmpty ? nil : pipes.map { $0.terrain } ?? metal.terrainMain
                var current: MTLRenderPipelineState = mainPipeline
                for b in scene.batches where b.mainCount > 0 {
                    let needsTerrain = b.mesh.sharedTerrainIndices && b.mesh.terrainBase == nil && terrainPipeline != nil
                    let glyphs = atlas != nil && b.material == 3 ? glyphSet : nil
                    var wanted: MTLRenderPipelineState = needsTerrain ? (glyphs?.terrain ?? terrainPipeline!) : (glyphs?.main ?? mainPipeline)
                    if !needsTerrain, pipes == nil, let shader = b.shader, let custom = metal.materialPipeline(shader.name, library: scene.shaderLibrary) {
                        wanted = custom
                        bindMaterial(enc, shader, scene: scene, uniforms: uniforms, target: targetSize)
                    }
                    if wanted !== current {
                        current = wanted
                        enc.setRenderPipelineState(wanted)
                    }
                    let drawingTerrain = needsTerrain
                    guard let g = metal.gpu(b.mesh) else { continue }
                    if let original = b.mesh.terrainBase?.buffer { enc.setVertexBuffer(original, offset: 0, index: 3) }
                    if drawingTerrain {
                        enc.setFragmentBuffer(g.vertices, offset: 0, index: 1)
                        enc.setFragmentBuffer(buffer, offset: SceneRenderer.uniformBytes + b.start * SceneRenderer.instanceStride, index: 2)
                    }
                    enc.setVertexBuffer(g.vertices, offset: 0, index: 0)
                    enc.setVertexBuffer(buffer, offset: SceneRenderer.uniformBytes + b.start * SceneRenderer.instanceStride, index: 1)
                    enc.drawIndexedPrimitives(type: g.primitive, indexCount: g.indexCount, indexType: g.indexType, indexBuffer: g.indices, indexBufferOffset: 0, instanceCount: b.mainCount)
                    calls += 1
                }
            }
            if placedModels > 0, let mMain = (modelGlyphs && atlas != nil ? glyphSet?.model : nil) ?? pipes.map({ $0.model }) ?? metal.modelMain, let sampler = metal.repeatSampler {
                enc.setRenderPipelineState(mMain)
                enc.setDepthStencilState(metal.depthLess)
                enc.setFrontFacing(.counterClockwise)
                enc.setVertexBuffer(buffer, offset: 0, index: 2)
                enc.setVertexBuffer(boneBuffer ?? buffer, offset: 0, index: 3)
                enc.setFragmentBuffer(buffer, offset: 0, index: 0)
                enc.setFragmentTexture(shadowMap, index: 0)
                enc.setFragmentSamplerState(metal.compareSampler, index: 0)
                enc.setFragmentSamplerState(sampler, index: 1)
                let fallbackTex = metal.whiteTexture
                for b in modelBatches where b.count > 0 {
                    guard let g = metal.gpu(b.submesh) else { continue }
                    enc.setCullMode(b.doubleSided || b.submesh.hasCards ? .none : .back)
                    enc.setVertexBuffer(g.vertices, offset: 0, index: 0)
                    enc.setVertexBuffer(buffer, offset: SceneRenderer.uniformBytes + b.start * SceneRenderer.instanceStride, index: 1)
                    let tex = b.texture.flatMap { metal.gpu($0) } ?? fallbackTex
                    enc.setFragmentTexture(tex, index: 1)
                    enc.drawIndexedPrimitives(type: .triangle, indexCount: b.indexCount >= 0 ? b.indexCount : g.indexCount, indexType: .uint32, indexBuffer: g.indices, indexBufferOffset: b.indexStart * 4, instanceCount: b.count)
                    calls += 1
                }
            }
            if !dustCards.isEmpty, atlas != nil, let dustPipeline = pipes != nil ? glyphResources?.grassGBuffer : glyphSet?.grass {
                enc.setRenderPipelineState(dustPipeline)
                enc.setDepthStencilState(metal.depthLess)
                enc.setCullMode(.none)
                enc.setVertexBuffer(buffer, offset: 0, index: 2)
                enc.setFragmentBuffer(buffer, offset: 0, index: 0)
                enc.setFragmentTexture(shadowMap, index: 0)
                enc.setFragmentSamplerState(metal.compareSampler, index: 0)
                var instance = Instance3D(m: M3D.identity, color: 0xFFFF_FFFF, params: 1, boneOffset: Float(0).bitPattern, boneCount: 1)
                var still = GrassLiveGPU()
                enc.setVertexBytes(&instance, length: MemoryLayout<Instance3D>.stride, index: 1)
                enc.setVertexBytes(&still, length: MemoryLayout<GrassLiveGPU>.stride, index: 3)
                let chunk = 4000 / MemoryLayout<GrassCard>.stride
                var start = 0
                while start < dustCards.count {
                    let part = Array(dustCards[start..<min(dustCards.count, start + chunk)])
                    enc.setVertexBytes(part, length: part.count * MemoryLayout<GrassCard>.stride, index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: part.count)
                    calls += 1
                    start += chunk
                }
            }
            if !visibleGrass.isEmpty, atlas != nil, let grassPipeline = pipes != nil ? glyphResources?.grassGBuffer : glyphSet?.grass {
                enc.setRenderPipelineState(grassPipeline)
                enc.setDepthStencilState(metal.depthLess)
                enc.setCullMode(.none)
                enc.setVertexBuffer(buffer, offset: 0, index: 2)
                enc.setFragmentBuffer(buffer, offset: 0, index: 0)
                enc.setFragmentTexture(shadowMap, index: 0)
                enc.setFragmentSamplerState(metal.compareSampler, index: 0)
                for n in visibleGrass {
                    guard let grass = n.grass, let cards = grass.gpu(metal.device) else { continue }
                    var instance = Instance3D(m: n.instance, color: n.color, params: 1 | (n.receiveShadow ? 8 : 0) | UInt32(n.asciiStyle) << 28 | asciiBits(n), boneOffset: grass.sway.bitPattern, boneCount: UInt32(grass.weight))
                    var live = GrassLiveGPU(rates: grass.live.enabled ? F4(grass.live.rate, grass.live.motion, grass.live.wind, Float(grass.glyphCount)) : .zero, codes: grass.liveCodes)
                    enc.setVertexBuffer(cards, offset: 0, index: 0)
                    enc.setVertexBytes(&instance, length: MemoryLayout<Instance3D>.stride, index: 1)
                    enc.setVertexBytes(&live, length: MemoryLayout<GrassLiveGPU>.stride, index: 3)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: grass.cards.count)
                    calls += 1
                }
            }
            if !particleDraws.isEmpty, atlas != nil, let particlePipeline = pipes != nil ? glyphResources?.particlesGBuffer : glyphResources?.particles {
                enc.setRenderPipelineState(particlePipeline)
                enc.setDepthStencilState(metal.depthLess)
                enc.setCullMode(.none)
                enc.setVertexBuffer(buffer, offset: 0, index: 2)
                enc.setFragmentBuffer(buffer, offset: 0, index: 0)
                enc.setFragmentTexture(shadowMap, index: 0)
                enc.setFragmentSamplerState(metal.compareSampler, index: 0)
                var budget = ParticlesSpec3D.budget(scene.trust)
                var extent: Float?
                for draw in particleDraws {
                    guard let spec = draw.node.particles, spec.collide else { continue }
                    extent = max(extent ?? 0, max(spec.area.x, spec.area.z) / 2)
                }
                let target = scene.particleCentre
                let heights = extent.flatMap { particleHeights.update(scene: scene, center: SIMD2(target.x, target.z), extent: $0, device: metal.device) }
                for draw in particleDraws {
                    let n = draw.node
                    guard let spec = n.particles else { continue }
                    let count = min(spec.count, budget)
                    guard count > 0 else { continue }
                    budget -= count
                    let centre = (spec.followCamera ? target : n.worldPosition) + spec.at
                    var gpu = ParticlesGPU(spec, count: count, centre: centre, windVelocity: scene.sceneWindVelocity * scene.gust, heights: spec.collide && heights != nil ? particleHeights.field : nil)
                    enc.setVertexBytes(&gpu, length: MemoryLayout<ParticlesGPU>.stride, index: 1)
                    if let tex = heights ?? metal.blankHeights { enc.setVertexTexture(tex, index: 0) }
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: count + (spec.hasSplashes ? count * spec.splashCount : 0))
                    calls += 1
                }
            }
            if let g = card, let pipeline = pipes.map({ $0.panel }) ?? metal.panel {
                enc.setRenderPipelineState(pipeline)
                enc.setDepthStencilState(metal.depthLess)
                enc.setCullMode(.none)
                enc.setFrontFacing(.counterClockwise)
                enc.setVertexBuffer(buffer, offset: 0, index: 2)
                enc.setFragmentBuffer(buffer, offset: 0, index: 0)
                enc.setFragmentTexture(shadowMap, index: 0)
                enc.setFragmentSamplerState(metal.compareSampler, index: 0)
                enc.setFragmentSamplerState(metal.linearSampler, index: 1)
                enc.setVertexBuffer(g.vertices, offset: 0, index: 0)
                for (i, p) in panels.enumerated() {
                    let mesh = p.bevel > 0 ? (bevelCard ?? g) : g
                    var shape = F4(mesh === g ? 0 : p.bevel, p.shade, 0, 0)
                    enc.setVertexBuffer(mesh.vertices, offset: 0, index: 0)
                    enc.setVertexBytes(&shape, length: MemoryLayout<F4>.stride, index: 3)
                    enc.setVertexBuffer(buffer, offset: SceneRenderer.uniformBytes + (panelStart + i) * SceneRenderer.instanceStride, index: 1)
                    enc.setFragmentTexture(p.texture, index: 1)
                    enc.drawIndexedPrimitives(type: .triangle, indexCount: mesh.indexCount, indexType: .uint32, indexBuffer: mesh.indices, indexBufferOffset: 0, instanceCount: 1)
                    calls += 1
                }
            }
            if vignette, let pipeline = glyphResources?.vignette, let depth = metal.ignoreDepth {
                enc.setRenderPipelineState(pipeline)
                enc.setDepthStencilState(depth)
                enc.setCullMode(.none)
                enc.setFragmentBuffer(buffer, offset: 0, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                calls += 1
            }
            enc.endEncoding()
        }
        if let asciiRenderer, let frame = asciiFrame {
            calls += asciiRenderer.encode(commands, target: target, config: frame.config, background: frame.background, fogColor: frame.fogColor, time: frame.time, fineRects: frame.fineRects, fineLevel: frame.fineLevel, nodeSets: asciiSets.sets, nodeTints: asciiSets.tints)
        }
        if let tiltShift, let sampler = metal.linearSampler {
            calls += tiltShiftPass.encode(commands, target: target, frame: tiltShift, device: metal.device, sampler: sampler, wait: snapshot != nil)
        }
        let s = inFlight
        commands.addCompletedHandler { [weak self] cb in
            if #available(macOS 10.15, *), cb.gpuEndTime > cb.gpuStartTime { self?.lastGPUMs = (cb.gpuEndTime - cb.gpuStartTime) * 1000 }
            s.signal()
        }
        if let drawable { commands.present(drawable) }
        commands.commit()
        if snapshot != nil {
            commands.waitUntilCompleted()
            guard commands.status == .completed else { return false }
        }
        stats.drawCalls = calls
        stats.instances = placed + placedModels
        stats.culled = culled
        stats.triangles = triangles - fringeTriangles + grassCards * 2
        stats.gpuMs = lastGPUMs
        return true
    }

    func gpuBytes() -> [(String, Int)] {
        [("instances", buffers.reduce(0) { $0 + $1.allocatedSize }),
         ("bones", boneBuffers.reduce(0) { $0 + $1.allocatedSize }),
         ("shadowMap", shadowMap?.allocatedSize ?? 0),
         ("msaa", (msaaColor?.allocatedSize ?? 0) + (msaaDepth?.allocatedSize ?? 0)),
         ("glyphTable", glyphBuffer?.allocatedSize ?? 0),
         ("glyphAtlas", metal.builtGlyphAtlasBytes),
         ("glyphAtlasExtra", extraAtlas?.texture.allocatedSize ?? 0),
         ("particleHeights", particleHeights.texture?.allocatedSize ?? 0),
         ("tiltShift", tiltShiftPass.levels.reduce(0) { $0 + $1.allocatedSize })]
    }

    func waitIdle() {
        for _ in 0..<SceneRenderer.framesInFlight { inFlight.wait() }
        for _ in 0..<SceneRenderer.framesInFlight { inFlight.signal() }
    }
}

final class AsciiGlyphAtlas {
    let texture: MTLTexture
    let glyphs: AsciiGlyphSet
    let slot: SIMD2<Int>
    let bytes: Int

    init?(device: MTLDevice, slot: SIMD2<Int>, config: Ascii3DConfig) {
        guard let (set, pixels) = Self.draw(slot: slot, config: config) else { return nil }
        let width = pixels.count / slot.y, height = slot.y
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        descriptor.storageMode = .managed
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: width)
        self.texture = texture
        self.glyphs = set
        self.slot = slot
        self.bytes = width * height
    }
}

final class GlyphAtlas3D {
    let texture: MTLTexture
    let sampler: MTLSamplerState
    let scalars: [UInt32]

    convenience init?(device: MTLDevice) {
        self.init(device: device, scalars: Self.ascii)
    }

    init?(device: MTLDevice, scalars: [UInt32]) {
        guard !scalars.isEmpty, scalars.count <= Self.count + LoomGlyphScalars.maxPerScene else { return nil }
        self.scalars = scalars
        let glyphCount = scalars.count
        let w = Self.slot.x, h = Self.slot.y
        let levels = Int(log2(Double(max(w, h)))) + 1
        let d = MTLTextureDescriptor()
        d.textureType = .type2DArray
        d.pixelFormat = .r8Unorm
        d.width = w
        d.height = h
        d.arrayLength = glyphCount * Self.weights
        d.mipmapLevelCount = levels
        d.usage = .shaderRead
        d.storageMode = .managed
        guard let texture = device.makeTexture(descriptor: d) else { return nil }
        let s = MTLSamplerDescriptor()
        s.minFilter = .linear
        s.magFilter = .linear
        s.mipFilter = .linear
        s.maxAnisotropy = 4
        s.sAddressMode = .clampToEdge
        s.tAddressMode = .clampToEdge
        guard let sampler = device.makeSamplerState(descriptor: s) else { return nil }
        guard let slices = Self.draw(scalars) else { return nil }
        for (slice, drawn) in slices.enumerated() {
            var pixels = drawn
            var lw = w, lh = h
            for level in 0..<levels {
                texture.replace(region: MTLRegionMake2D(0, 0, lw, lh), mipmapLevel: level, slice: slice, withBytes: pixels, bytesPerRow: lw, bytesPerImage: lw * lh)
                guard level + 1 < levels else { break }
                let nw = max(1, lw / 2), nh = max(1, lh / 2)
                var next = [UInt8](repeating: 0, count: nw * nh)
                for y in 0..<nh {
                    for x in 0..<nw {
                        let x0 = min(lw - 1, x * 2), x1 = min(lw - 1, x * 2 + 1), y0 = min(lh - 1, y * 2), y1 = min(lh - 1, y * 2 + 1)
                        let sum = Int(pixels[y0 * lw + x0]) + Int(pixels[y0 * lw + x1]) + Int(pixels[y1 * lw + x0]) + Int(pixels[y1 * lw + x1])
                        next[y * nw + x] = UInt8((sum + 2) / 4)
                    }
                }
                pixels = next
                lw = nw
                lh = nh
            }
        }
        self.texture = texture
        self.sampler = sampler
    }
}

extension GlyphGrass3D {
    func gpu(_ device: MTLDevice) -> MTLBuffer? {
        if let upload { return upload as? MTLBuffer }
        guard !cards.isEmpty else { return nil }
        let made = device.makeBuffer(bytes: cards, length: cards.count * MemoryLayout<GrassCard>.stride, options: .storageModeShared)
        upload = made
        return made
    }
}

final class AsciiPipelines {
    let dog: MTLRenderPipelineState
    let edge: MTLRenderPipelineState
    let cell: MTLRenderPipelineState
    let fine: MTLRenderPipelineState
    let compose: MTLRenderPipelineState
    let sampler: MTLSamplerState

    static func compile(_ device: MTLDevice) -> Result<MTLLibrary, Error> {
        Result { try device.makeLibrary(source: AsciiPipelines.source, options: nil) }
    }

    init?(device: MTLDevice) {
        let compiled = AsciiPipelines.compile(device)
        if case let .failure(error) = compiled { NSLog("Loom3D: the ASCII shaders don't compile, so ASCII scenes draw normally: %@", "\(error)") }
        guard case let .success(library) = compiled,
              let vertex = library.makeFunction(name: "loomAsciiVertex"),
              let dogFragment = library.makeFunction(name: "loomAsciiDog"),
              let edgeFragment = library.makeFunction(name: "loomAsciiEdge"),
              let cellFragment = library.makeFunction(name: "loomAsciiCell"),
              let fineFragment = library.makeFunction(name: "loomAsciiFine"),
              let composeFragment = library.makeFunction(name: "loomAsciiCompose") else { return nil }
        let dog = MTLRenderPipelineDescriptor()
        dog.vertexFunction = vertex
        dog.fragmentFunction = dogFragment
        dog.colorAttachments[0].pixelFormat = .r8Unorm
        let edge = MTLRenderPipelineDescriptor()
        edge.vertexFunction = vertex
        edge.fragmentFunction = edgeFragment
        edge.colorAttachments[0].pixelFormat = .r8Unorm
        let cell = MTLRenderPipelineDescriptor()
        cell.vertexFunction = vertex
        cell.fragmentFunction = cellFragment
        cell.colorAttachments[0].pixelFormat = .rgba8Unorm
        cell.colorAttachments[1].pixelFormat = .rgba8Unorm
        let fine = MTLRenderPipelineDescriptor()
        fine.vertexFunction = vertex
        fine.fragmentFunction = fineFragment
        fine.colorAttachments[0].pixelFormat = .rgba8Unorm
        fine.colorAttachments[1].pixelFormat = .rgba8Unorm
        let compose = MTLRenderPipelineDescriptor()
        compose.vertexFunction = vertex
        compose.fragmentFunction = composeFragment
        compose.colorAttachments[0].pixelFormat = .bgra8Unorm
        let s = MTLSamplerDescriptor()
        s.minFilter = .linear
        s.magFilter = .linear
        s.sAddressMode = .clampToEdge
        s.tAddressMode = .clampToEdge
        guard let d = try? device.makeRenderPipelineState(descriptor: dog),
              let e = try? device.makeRenderPipelineState(descriptor: edge),
              let c = try? device.makeRenderPipelineState(descriptor: cell),
              let f = try? device.makeRenderPipelineState(descriptor: fine),
              let p = try? device.makeRenderPipelineState(descriptor: compose),
              let sampler = device.makeSamplerState(descriptor: s) else { return nil }
        self.dog = d
        self.edge = e
        self.cell = c
        self.fine = f
        self.compose = p
        self.sampler = sampler
    }

    static let samplesX = 6
    static let samplesY = 8
}

final class AsciiRenderer {
    let device: MTLDevice
    let pipelines: AsciiPipelines
    let memoryless: Bool
    private(set) var sceneColor: MTLTexture?
    private(set) var sceneG: MTLTexture?
    private(set) var sceneDepth: MTLTexture?
    private var dogTexture: MTLTexture?
    private var edgeTexture: MTLTexture?
    private var cellA: MTLTexture?
    private var cellB: MTLTexture?
    private var fineA: MTLTexture?
    private var fineB: MTLTexture?
    private var fineAtlas: AsciiGlyphAtlas?
    private var fineAtlasKey: (slot: SIMD2<Int>, config: Ascii3DConfig)?
    private(set) var fineCells = 0
    static let maxFineCells = 4096
    static let maxFineHeight: Float = 28
    private var atlas: AsciiGlyphAtlas?
    private var atlasKey: (slot: SIMD2<Int>, config: Ascii3DConfig)?
    let scenePass = MTLRenderPassDescriptor()
    let dogPass = MTLRenderPassDescriptor()
    let edgePass = MTLRenderPassDescriptor()
    let cellPass = MTLRenderPassDescriptor()
    let finePass = MTLRenderPassDescriptor()
    let composePass = MTLRenderPassDescriptor()
    private(set) var grid = SIMD2<Int>(0, 0)
    private(set) var cellPixels = SIMD2<Int>(0, 0)
    private(set) var sceneSize = SIMD2<Int>(0, 0)
    private(set) var textureBytes = 0
    var glyphs: AsciiGlyphSet? { atlas?.glyphs }

    static var pipelineCache: [ObjectIdentifier: AsciiPipelines] = [:]

    init?(metal: Metal3D) {
        let id = ObjectIdentifier(metal.device)
        if let cached = AsciiRenderer.pipelineCache[id] {
            pipelines = cached
        } else {
            guard let made = AsciiPipelines(device: metal.device) else { return nil }
            AsciiRenderer.pipelineCache[id] = made
            pipelines = made
        }
        device = metal.device
        memoryless = metal.memoryless
        scenePass.colorAttachments[0].loadAction = .clear
        scenePass.colorAttachments[0].storeAction = .store
        scenePass.colorAttachments[1].loadAction = .clear
        scenePass.colorAttachments[1].storeAction = .store
        scenePass.colorAttachments[1].clearColor = MTLClearColor(red: 1, green: 0, blue: 0, alpha: 0.5)
        scenePass.depthAttachment.loadAction = .clear
        scenePass.depthAttachment.storeAction = .store
        scenePass.depthAttachment.clearDepth = 1
        for p in [dogPass, edgePass, cellPass, composePass] {
            p.colorAttachments[0].loadAction = .dontCare
            p.colorAttachments[0].storeAction = .store
        }
        cellPass.colorAttachments[1].loadAction = .dontCare
        cellPass.colorAttachments[1].storeAction = .store
        for k in 0 ..< 2 {
            finePass.colorAttachments[k].loadAction = .clear
            finePass.colorAttachments[k].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            finePass.colorAttachments[k].storeAction = .store
        }
    }

    static func cellPixels(_ config: Ascii3DConfig, scale: Float) -> SIMD2<Int> {
        SIMD2(max(2, Int((config.cell.x * scale).rounded())), max(2, Int((config.cell.y * scale).rounded())))
    }

    static let sceneBytesPerPixel = 14

    func prepare(drawable: SIMD2<Int>, scale: Float, config: Ascii3DConfig, budget: Int) -> Bool {
        guard drawable.x > 0, drawable.y > 0 else { return false }
        let cellPx = AsciiRenderer.cellPixels(config, scale: scale)
        let cols = (drawable.x + cellPx.x - 1) / cellPx.x, rows = (drawable.y + cellPx.y - 1) / cellPx.y
        var sw = cols * AsciiPipelines.samplesX, sh = rows * AsciiPipelines.samplesY
        let gridPixels = SIMD2(cols * cellPx.x, rows * cellPx.y)
        sw = min(sw, gridPixels.x)
        sh = min(sh, gridPixels.y)
        let perPixel = AsciiRenderer.sceneBytesPerPixel
        let cellBytes = cols * rows * 8
        let available = max(1 << 18, budget - cellBytes - 64 * cellPx.x * cellPx.y)
        if sw * sh * perPixel > available {
            let k = (Double(available) / Double(sw * sh * perPixel)).squareRoot()
            sw = max(cols, Int(Double(sw) * k))
            sh = max(rows, Int(Double(sh) * k))
        }
        sw = min(sw, 16_384)
        sh = min(sh, 16_384)
        if grid != SIMD2(cols, rows) {
            grid = SIMD2(cols, rows)
            cellA = makeTexture(.rgba8Unorm, cols, rows, usage: [.renderTarget, .shaderRead])
            cellB = makeTexture(.rgba8Unorm, cols, rows, usage: [.renderTarget, .shaderRead])
            fineA = nil
            fineB = nil
        }
        if sceneSize != SIMD2(sw, sh) || sceneColor == nil {
            sceneSize = SIMD2(sw, sh)
            sceneColor = makeTexture(.bgra8Unorm, sw, sh, usage: [.renderTarget, .shaderRead])
            sceneG = makeTexture(.rgba8Unorm, sw, sh, usage: [.renderTarget, .shaderRead])
            sceneDepth = makeTexture(.depth32Float, sw, sh, usage: [.renderTarget, .shaderRead])
            dogTexture = makeTexture(.r8Unorm, sw, sh, usage: [.renderTarget, .shaderRead])
            edgeTexture = makeTexture(.r8Unorm, sw, sh, usage: [.renderTarget, .shaderRead])
        }
        cellPixels = cellPx
        if atlas == nil || atlasKey?.slot != cellPx || atlasKey?.config.glyphKey != config.glyphKey {
            atlas = AsciiGlyphAtlas(device: device, slot: cellPx, config: config)
            atlasKey = (cellPx, config)
        }
        textureBytes = sw * sh * perPixel + cellBytes + (atlas?.bytes ?? 0) + (fineA != nil ? cellBytes * 4 + (fineAtlas?.bytes ?? 0) : 0)
        return sceneColor != nil && sceneG != nil && sceneDepth != nil && dogTexture != nil && edgeTexture != nil && cellA != nil && cellB != nil && atlas != nil
    }

    private func makeTexture(_ format: MTLPixelFormat, _ w: Int, _ h: Int, usage: MTLTextureUsage, storage: MTLStorageMode = .private) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: max(1, w), height: max(1, h), mipmapped: false)
        d.usage = usage
        d.storageMode = storage
        return device.makeTexture(descriptor: d)
    }

    var gridPixels: SIMD2<Int> { grid &* cellPixels }

    func projection(view: SIMD2<Int>) -> M4 {
        let sx = Float(view.x) / Float(max(1, gridPixels.x)), sy = Float(view.y) / Float(max(1, gridPixels.y))
        var m = M4(diagonal: F4(sx, sy, 1, 1))
        m.columns.3 = F4(sx - 1, 1 - sy, 0, 1)
        return m
    }

    func configureScenePass(clear: MTLClearColor) -> MTLRenderPassDescriptor {
        scenePass.colorAttachments[0].texture = sceneColor
        scenePass.colorAttachments[0].clearColor = MTLClearColor(red: clear.red, green: clear.green, blue: clear.blue, alpha: 1)
        scenePass.colorAttachments[1].texture = sceneG
        scenePass.depthAttachment.texture = sceneDepth
        return scenePass
    }

    static let maxFineRects = 8

    func fineCellRects(_ rects: [SIMD4<Float>], target: SIMD2<Int>) -> [SIMD4<Float>] {
        guard !rects.isEmpty, cellPixels.x >= 4, cellPixels.y >= 4, grid.x > 0, grid.y > 0 else { return [] }
        let cols = Float(grid.x), rows = Float(grid.y)
        let scale = SIMD2<Float>(Float(target.x) / Float(cellPixels.x), Float(target.y) / Float(cellPixels.y))
        var out: [SIMD4<Float>] = []
        var area: Float = 0
        for r in rects.prefix(32) {
            guard r.x.isFinite, r.y.isFinite, r.z.isFinite, r.w.isFinite, r.z > r.x, r.w > r.y else { continue }
            let height = (r.w - r.y) * scale.y
            guard height > 0, height <= Self.maxFineHeight else { continue }
            let lo = SIMD2(r.x, r.y) * scale - 1, hi = SIMD2(r.z, r.w) * scale + 1
            let x0 = max(0, lo.x.rounded(.down)), y0 = max(0, lo.y.rounded(.down))
            let x1 = min(cols, hi.x.rounded(.up)), y1 = min(rows, hi.y.rounded(.up))
            guard x1 > x0, y1 > y0 else { continue }
            let next = (x1 - x0) * (y1 - y0)
            guard area + next <= Float(Self.maxFineCells), out.count < Self.maxFineRects else { continue }
            area += next
            out.append(SIMD4(x0, y0, x1, y1))
        }
        return out
    }

    func uniforms(_ config: Ascii3DConfig, background: UInt32, fogColor: UInt32, time: Float, target: SIMD2<Int>, fine: [SIMD4<Float>] = [], fineLevel: Int = 1, nodeSets: [F4] = [], nodeTints: [F4] = []) -> [F4] {
        guard let set = atlas?.glyphs else { return [] }
        let samples = Float(AsciiPipelines.samplesX * AsciiPipelines.samplesY)
        let bg = Scene3DModel.rgb(config.background ?? background)
        let fog = Scene3DModel.rgb(config.fogColor ?? fogColor)
        var u: [F4] = [
            F4(Float(grid.x), Float(grid.y), Float(cellPixels.x), Float(cellPixels.y)),
            F4(Float(gridPixels.x), Float(gridPixels.y), config.animate ? time : 0, config.animate ? 1 : 0),
            F4(Float(set.ramp.count), Float(set.edgeStart), config.edges ? 1 : 0, ceil(config.edgeThreshold * samples) / samples),
            F4(Float(set.waterStart), Float(set.water.count), Float(set.grassStart), Float(set.grass.count)),
            F4(Float(set.starStart), Float(set.stars.count), config.stars, Float(min(config.palette.count, Ascii3DConfig.maxPalette))),
            F4(config.exposure, config.shade, config.hueShift, config.glow),
            F4(config.fog?.x ?? 0, config.fog?.y ?? 0, config.fog == nil ? 0 : 1, config.vignette),
            F4(fog, 0),
            F4(bg, 0),
            F4(Float(target.x), Float(target.y), 0, 0),
            F4(Scene3DModel.rgb(config.horizon ?? background), config.horizon == nil ? 0 : 1),
            F4(config.quiet, config.focus, config.groundDim, config.aerial),
            F4(config.outline, config.asciiAerialRange.x, config.asciiAerialRange.y, config.outlineColor == nil ? 0 : 1),
            F4(config.outlineColor.map { AsciiColor.oklab(Scene3DModel.rgb($0)) } ?? .zero, Float(set.quietStart)),
            F4(Float(fine.isEmpty ? 1 : fineLevel), Float(min(fine.count, Self.maxFineRects)), config.crisp ? 1 : 0, Float(config.levels)),
        ]
        let rects = fine.prefix(Self.maxFineRects)
        u.append(contentsOf: rects)
        u.append(contentsOf: Array(repeating: F4.zero, count: Self.maxFineRects - rects.count))
        let sets = nodeSets.prefix(AsciiNodeSets.capacity)
        u.append(contentsOf: sets)
        u.append(contentsOf: Array(repeating: AsciiNodeSets.defaults, count: AsciiNodeSets.capacity - sets.count))
        let tints = nodeTints.prefix(AsciiNodeSets.capacity)
        u.append(contentsOf: tints)
        u.append(contentsOf: Array(repeating: F4.zero, count: AsciiNodeSets.capacity - tints.count))
        for c in config.palette.prefix(Ascii3DConfig.maxPalette) { u.append(F4(AsciiColor.oklab(Scene3DModel.rgb(c)), 0)) }
        while u.count < AsciiRenderer.uniformCount { u.append(.zero) }
        return u
    }

    static let uniformCount = 15 + AsciiRenderer.maxFineRects + AsciiNodeSets.capacity * 2 + Ascii3DConfig.maxPalette

    func encode(_ commands: MTLCommandBuffer, target: MTLTexture, config: Ascii3DConfig, background: UInt32, fogColor: UInt32, time: Float, fineRects: [SIMD4<Float>] = [], fineLevel: Int = 2, nodeSets: [F4] = [], nodeTints: [F4] = []) -> Int {
        guard let sceneColor, let sceneG, let sceneDepth, let dogTexture, let edgeTexture, let cellA, let cellB, let atlas else { return 0 }
        let level = max(2, min(4, fineLevel))
        var fine = fineCellRects(fineRects, target: SIMD2(target.width, target.height))
        if !fine.isEmpty {
            if fineA == nil || fineB == nil || fineA?.width != grid.x * level || fineA?.height != grid.y * level {
                fineA = makeTexture(.rgba8Unorm, grid.x * level, grid.y * level, usage: [.renderTarget, .shaderRead])
                fineB = makeTexture(.rgba8Unorm, grid.x * level, grid.y * level, usage: [.renderTarget, .shaderRead])
            }
            let slot = SIMD2(max(2, cellPixels.x / level), max(2, cellPixels.y / level))
            if fineAtlas == nil || fineAtlasKey?.slot != slot || fineAtlasKey?.config.glyphKey != config.glyphKey {
                fineAtlas = AsciiGlyphAtlas(device: device, slot: slot, config: config)
                fineAtlasKey = (slot, config)
            }
            if fineA == nil || fineB == nil || fineAtlas == nil { fine = [] }
        }
        fineCells = fine.reduce(0) { $0 + Int(($1.z - $1.x) * ($1.w - $1.y)) }
        let u = uniforms(config, background: background, fogColor: fogColor, time: time, target: SIMD2(target.width, target.height), fine: fine, fineLevel: level, nodeSets: nodeSets, nodeTints: nodeTints)
        guard u.count == AsciiRenderer.uniformCount else { return 0 }
        let length = u.count * MemoryLayout<F4>.stride
        var calls = 0
        let findsEdges = config.edges || config.outline > 0
        if findsEdges {
            dogPass.colorAttachments[0].texture = dogTexture
            if let enc = commands.makeRenderCommandEncoder(descriptor: dogPass) {
                enc.setRenderPipelineState(pipelines.dog)
                enc.setFragmentTexture(sceneColor, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                enc.endEncoding()
                calls += 1
            }
        }
        edgePass.colorAttachments[0].texture = edgeTexture
        edgePass.colorAttachments[0].loadAction = findsEdges ? .dontCare : .clear
        edgePass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        if let enc = commands.makeRenderCommandEncoder(descriptor: edgePass) {
            if findsEdges {
                enc.setRenderPipelineState(pipelines.edge)
                enc.setFragmentTexture(dogTexture, index: 0)
                enc.setFragmentTexture(sceneDepth, index: 1)
                enc.setFragmentTexture(sceneG, index: 2)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                calls += 1
            }
            enc.endEncoding()
        }
        cellPass.colorAttachments[0].texture = cellA
        cellPass.colorAttachments[1].texture = cellB
        if let enc = commands.makeRenderCommandEncoder(descriptor: cellPass) {
            enc.setRenderPipelineState(pipelines.cell)
            enc.setFragmentBytes(u, length: length, index: 0)
            enc.setFragmentTexture(sceneColor, index: 0)
            enc.setFragmentTexture(sceneG, index: 1)
            enc.setFragmentTexture(edgeTexture, index: 2)
            enc.setFragmentSamplerState(pipelines.sampler, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            calls += 1
        }
        if !fine.isEmpty, let fineA, let fineB {
            finePass.colorAttachments[0].texture = fineA
            finePass.colorAttachments[1].texture = fineB
            if let enc = commands.makeRenderCommandEncoder(descriptor: finePass) {
                let lo = fine.reduce(SIMD2<Float>(repeating: .greatestFiniteMagnitude)) { simd_min($0, SIMD2($1.x, $1.y)) }
                let hi = fine.reduce(SIMD2<Float>(repeating: 0)) { simd_max($0, SIMD2($1.z, $1.w)) }
                let x = Int(lo.x) * level, y = Int(lo.y) * level
                let w = min(Int(hi.x) * level, fineA.width) - x, h = min(Int(hi.y) * level, fineA.height) - y
                if w > 0, h > 0 {
                    enc.setScissorRect(MTLScissorRect(x: x, y: y, width: w, height: h))
                    enc.setRenderPipelineState(pipelines.fine)
                    enc.setFragmentBytes(u, length: length, index: 0)
                    enc.setFragmentTexture(sceneColor, index: 0)
                    enc.setFragmentTexture(sceneG, index: 1)
                    enc.setFragmentTexture(edgeTexture, index: 2)
                    enc.setFragmentTexture(cellB, index: 3)
                    enc.setFragmentSamplerState(pipelines.sampler, index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                    calls += 1
                }
                enc.endEncoding()
            }
        }
        composePass.colorAttachments[0].texture = target
        if let enc = commands.makeRenderCommandEncoder(descriptor: composePass) {
            enc.setRenderPipelineState(pipelines.compose)
            enc.setFragmentBytes(u, length: length, index: 0)
            enc.setFragmentTexture(cellA, index: 0)
            enc.setFragmentTexture(cellB, index: 1)
            enc.setFragmentTexture(atlas.texture, index: 2)
            enc.setFragmentTexture(sceneColor, index: 3)
            enc.setFragmentTexture(fineA ?? cellA, index: 4)
            enc.setFragmentTexture(fineB ?? cellB, index: 5)
            enc.setFragmentTexture(fineAtlas?.texture ?? atlas.texture, index: 6)
            enc.setFragmentTexture(sceneG, index: 7)
            enc.setFragmentSamplerState(pipelines.sampler, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            calls += 1
        }
        return calls
    }
}
