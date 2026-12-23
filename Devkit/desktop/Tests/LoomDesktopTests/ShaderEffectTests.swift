@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class ShaderEffectTests: XCTestCase {
    private let square = "Rect().fill(\"#FF0000\").frame(width: 60, height: 40)"

    private func shot(_ body: String, _ options: [String] = []) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile("ZStack { \(body) }.fillWidth().fillHeight()"), title: "", size: CGSize(width: 160, height: 100), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["effect.loom", "--shot", file.path] + options)))
        return try Data(contentsOf: file)
    }

    private struct Stage {
        private let session: LoomLayoutSession
        let painter: Painter

        init(_ source: String) throws {
            let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: type)
            painter = Painter(type: type, images: images, document: session.runtime.document)
        }

        func set(_ slot: String, _ value: Value) { session.runtime.set(slot, value) }

        func nextFrame(at time: Double) -> Double? {
            let size = CGSize(width: 200, height: 200)
            painter.time = time
            return painter.paint(session.layout(in: size), size: size, background: .clear)
        }
    }

    func testColorEffectsRecolorTheWholeView() throws {
        let gray = square.replacingOccurrences(of: "#FF0000", with: "#363636"), blue = square.replacingOccurrences(of: "#FF0000", with: "#0000FF")
        XCTAssertEqual(try shot(square + ".colorEffect(\"grayscale\", 1)"), try shot(gray))
        XCTAssertEqual(try shot(square + ".colorEffect(\"tint\", \"#0000FF\")"), try shot(blue))
        XCTAssertEqual(try shot("VStack(spacing: 0) { \(square) \(square) }.shader(\"tint\", args: [\"#0000FF\"])"), try shot("VStack(spacing: 0) { \(blue) \(blue) }"))
        XCTAssertEqual(try shot(square + ".colorEffect(\"tint\", \"#0000FF\").shadow(radius: 6)"), try shot(blue + ".shadow(radius: 6)"))
    }

    func testAShadowTakesTheShapeOfTheEffect() throws {
        func view(_ square: String, _ effect: String = "", _ path: Bool = false) -> String {
            "HStack { \(square) }.frame(width: 100, height: 60)\(effect).shadow(color: \"#000000\", radius: 4, x: 0, y: 12, opacity: 1, path: \(path))"
        }
        let blue = square.replacingOccurrences(of: "#FF0000", with: "#0000FF"), tint = ".colorEffect(\"tint\", \"#0000FF\")"
        for path in [false, true] { XCTAssertEqual(try shot(view(square, tint, path)), try shot(view(blue, "", path))) }
        XCTAssertNotEqual(try shot(view(square, tint)), try shot(view(square, tint, true)))
        for effect in [".distortionEffect(\"wave\", 6, 40, 2)", ".layerEffect(\"glow\", \"#0000FF\", 8, 1)", ".alphaMorphology(radius: 4, color: \"#0000FF\")"] {
            let shown = try shot(view(square, effect))
            XCTAssertNotEqual(shown, try shot(view(square, effect, true)), effect)
            XCTAssertNotEqual(shown, try shot(view(square)), effect)
            XCTAssertNotEqual(shown, try shot("HStack { \(square) }.frame(width: 100, height: 60)\(effect)"), effect)
        }
    }

    func testEveryEffectChangesItsContent() throws {
        let view = "VStack { Text(\"Name\").font(20) Circle().fill(\"red\").frame(width: 20, height: 20) }.frame(width: 100, height: 60)", plain = try shot(view)
        var seen = [plain]
        for effect in [
            "colorEffect(\"grayscale\", 1)", "colorEffect(\"tint\", \"#00FF00\", 0.5)", "colorEffect(\"noise\", 0.9)", "distortionEffect(\"wave\", 6, 40, 2)",
            "layerEffect(\"pixellate\", 8)", "layerEffect(\"mosaic\", [5, 3], 0.08)", "layerEffect(\"glow\", \"#0000FF\", 8, 1)",
        ] {
            let shown = try shot("\(view).\(effect)")
            XCTAssertFalse(seen.contains(shown), effect)
            seen.append(shown)
        }
        for effect in ["shader(\"identity\")", "colorEffect(\"grayscale\", 0)", "layerEffect(\"identity\", passes: [])"] {
            XCTAssertEqual(plain, try shot("\(view).\(effect)"), effect)
        }
    }

    func testBlurPassesRunAfterTheEffect() throws {
        let view = "HStack { \(square) }.frame(width: 100, height: 60)", blue = view.replacingOccurrences(of: "#FF0000", with: "#0000FF")
        func blurred(_ view: String, _ pass: String, _ effect: String = "\"identity\"") -> String { "\(view).layerEffect(\(effect), passes: [[\(pass)]])" }
        XCTAssertEqual(try shot(blurred(view, "\"blur\": 4", "\"tint\", \"#0000FF\"")), try shot(blurred(blue, "\"blur\": 4")))
        XCTAssertEqual(try shot(blurred(square, "\"blur\": [6, 3], \"edge\": \"extend\"")), try shot(square))
        XCTAssertEqual(try shot(blurred(square, "\"blur\": 6, \"within\": [0, 10, 60, 5]")), try shot(square))
        var seen = [try shot(view)]
        for pass in ["\"blur\": 4", "\"blur\": [4, 0]", "\"blur\": [0, 4]", "\"blur\": 4, \"within\": [0, 0, 60, 60]"] {
            let shown = try shot(blurred(view, pass))
            XCTAssertFalse(seen.contains(shown), pass)
            seen.append(shown)
        }
    }

    func testAnEffectStaysInsideItsClip() throws {
        func half(_ effect: String) -> String {
            "HStack(spacing: 0) { \(square)\(effect) }.frame(width: 30, height: 40, alignment: \"leading\").clip()"
        }
        let blue = square.replacingOccurrences(of: "#FF0000", with: "#0000FF")
        XCTAssertEqual(try shot(half(".colorEffect(\"tint\", \"#0000FF\")")), try shot("HStack(spacing: 0) { \(blue) }.frame(width: 30, height: 40, alignment: \"leading\").clip()"))
        XCTAssertNotEqual(try shot(half("")), try shot(half(".distortionEffect(\"wave\", 6, 40, 2)")))
    }

    func testATurnedViewKeepsItsEffect() throws {
        let label = "HStack { Text(\"Turned\").font(24) \(square) }"
        for turn in [".rotation(20)", ".rotation(180)", ".scale(x: -1, y: 1)"] {
            let plain = try shot(label + turn)
            for effect in [".colorEffect(\"tint\", \"#0000FF\")", ".layerEffect(\"pixellate\", 8)", ".alphaMorphology(radius: 2, color: \"#0000FF\")"] {
                let shown = try shot(label + effect + turn)
                XCTAssertNotEqual(shown, try shot(label + effect), effect + turn)
                XCTAssertEqual(shown != plain, loom_glass_supported(), effect + turn)
            }
        }
    }

    func testOnlyAMovingEffectAsksForFrames() throws {
        for (effect, moves) in [("grayscale", false), ("tint", false), ("pixellate", false), ("glow", false), ("shimmer", true), ("noise", true), ("wave", true), ("ripple", true)] {
            func view(_ animated: Bool) throws -> Stage { try Stage("\(square).shader(\"\(effect)\", animated: \(animated))") }
            XCTAssertNil(try view(false).nextFrame(at: 0), effect)
            let moving = try view(true)
            XCTAssertEqual(moving.nextFrame(at: 0) != nil, moves, effect)
            moving.painter.reducesMotion = true
            XCTAssertNil(moving.nextFrame(at: 1), effect)
        }
    }

    func testAMosaicStopsWhenEveryCellIsSharp() throws {
        let stage = try Stage("\(square).layerEffect(\"mosaic\", [2, 1], 0.1, textures: [[\"values\": [0, 0.5], \"width\": 2, \"height\": 1]], animated: true)")
        XCTAssertNotNil(stage.nextFrame(at: 3))
        XCTAssertNotNil(stage.nextFrame(at: 3.6))
        XCTAssertNil(stage.nextFrame(at: 3.8))
    }

    func testAClockLivesAsLongAsItsEffect() throws {
        let stage = try Stage("state on = true\n\(square).shader(on ? \"wave\" : null, animated: true)")
        XCTAssertNotNil(stage.nextFrame(at: 0))
        XCTAssertEqual(stage.painter.effectClocks.count, 1)
        stage.set("on", .bool(false))
        XCTAssertNil(stage.nextFrame(at: 1))
        XCTAssertTrue(stage.painter.effectClocks.isEmpty)
    }
}
