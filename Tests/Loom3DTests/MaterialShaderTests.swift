import AppKit
import Metal
import XCTest
@testable import Loom3D
@testable import LoomCompiler
import LoomCore
@testable import LoomUI

final class MaterialShaderTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Loom3D.install()
    }

    static let shaders = #"""
    shader screenLens """
    LOOM_MATERIAL(screenLens) {
        float2 bend = surface.normal.xy * float(loom_arg(u, 1, 0));
        half4 behind = inputs.sample0(surface.screen + bend);
        return u.args[0].w > 0 ? loom_color(u.args[0]) : behind;
    }
    """
    shader flatFill """
    LOOM_FILL(flatFill) { return half4(1); }
    """
    """#

    func testAdmission() throws {
        let scene = #"Scene3D { Mesh(.box).material(.shader("screenLens", args: [0, 0.1], textures: [["asset": "pair"]])) }.frame(width: 40, height: 40)"#
        XCTAssertNoThrow(try LoomCompiler.compile(Self.shaders + scene, trust: .app))
        XCTAssertThrowsError(try LoomCompiler.compile(Self.shaders + scene, trust: .user))
        XCTAssertThrowsError(try LoomCompiler.compile(Self.shaders + #"Scene3D { Mesh(.box).material(.shader("flatFill")) }"#, trust: .app))
        XCTAssertThrowsError(try LoomCompiler.compile(Self.shaders + #"Scene3D { Mesh(.box).material(.shader("screenLens", ink: 2)) }"#, trust: .app))
        XCTAssertThrowsError(try LoomCompiler.compile(Self.shaders + #"MetalView("screenLens")"#, trust: .app))
        XCTAssertThrowsError(try LoomCompiler.compile(Self.shaders + #"Rect().shader("screenLens")"#, trust: .app))
    }

    @MainActor func testCustomMaterialShadesMeshesWithDepthAndSamplesInputsInScreenSpace() throws {
        var document = try LoomCompiler.compile(Self.shaders + ##"""
        state tint = "#FF0000"
        Scene3D(camera: .perspective(fov: 40, position: [0, 0, 6], target: [0, 0, 0]), background: "#000000", shadows: false) {
            Light(.ambient, intensity: 1)
            Mesh(.box).size([6, 6, 0.2]).material(.shader("screenLens", args: [tint], textures: [["asset": "pair", "filter": "nearest"]]))
            Mesh(.box).size([0.6, 0.6, 0.6]).position([0, -1, 1]).material(.unlit).color("#00FF00")
        }.frame(width: 120, height: 80)
        """##, trust: .app)
        try LoomShaderBuild.embedLibrary(&document, file: "material.loom")
        let ctx = try XCTUnwrap(LoomShaderState.context(2, 1))
        ctx.setFillColor(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        ctx.setFillColor(NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 1, y: 0, width: 1, height: 1))
        let pair = try XCTUnwrap(ctx.makeImage())
        var theme = LoomTheme.light
        theme.images = { $0 == "pair" ? pair : nil }
        let view = LoomView(document: document, theme: theme, frame: NSRect(x: 0, y: 0, width: 120, height: 80), trust: .app)
        let window = SnapshotWindow(hosting: view)
        defer { window.close() }
        view.startSources()
        view.updateNow()
        guard let plugin = view.plugin(LoomScenePlugin.self), let renderer = plugin.renderer else { throw XCTSkip("Metal unavailable") }
        guard renderer.metal.materialPipeline("screenLens", library: plugin.scene.shaderLibrary) != nil else { throw XCTSkip("LoomUI shader library unavailable") }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 240, height: 160, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        let target = try XCTUnwrap(renderer.metal.device.makeTexture(descriptor: d))
        func frame() -> [UInt8] {
            plugin.render(dt: 0, snapshot: target)
            renderer.waitIdle()
            var pixels = [UInt8](repeating: 0, count: 240 * 160 * 4)
            target.getBytes(&pixels, bytesPerRow: 240 * 4, from: MTLRegionMake2D(0, 0, 240, 160), mipmapLevel: 0)
            return pixels
        }
        func px(_ p: [UInt8], _ x: Int, _ y: Int) -> [UInt8] { Array(p[(y * 240 + x) * 4 ..< (y * 240 + x) * 4 + 3]) }
        var p = frame()
        XCTAssertEqual(px(p, 120, 40), [0, 0, 255])
        XCTAssertEqual(px(p, 120, 124), [0, 255, 0])
        view.runtime.set("tint", .string("clear"))
        view.updateNow()
        for _ in 0..<5 { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
        view.updateNow()
        XCTAssertNotNil((plugin.scene.materialTextures.values.first as? LoomMaterialTextures)?.textures.first ?? nil)
        p = frame()
        XCTAssertEqual(px(p, 40, 40), [0, 0, 255])
        XCTAssertEqual(px(p, 200, 40), [255, 0, 0])
        XCTAssertEqual(px(p, 120, 124), [0, 255, 0])
    }
}
