import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools

final class ThemeColourTests: XCTestCase {
    func rgba(_ c: CGColor) -> [Int] {
        let s = c.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil) ?? c
        return (s.components ?? []).map { Int(($0 * 255).rounded()) }
    }

    func prop(_ source: String, _ key: PropKey) throws -> PropValue? {
        let doc = try LoomCompiler.compile(source)
        return doc.nodes.lazy.compactMap { $0.props.first { $0.key == key }?.value }.first
    }

    func testColourStringsParse() {
        XCTAssertEqual(ColorRef(.string("accent")), .token("accent"))
        XCTAssertEqual(ColorRef(.string("#ff0000")), .rgba(0xff0000ff))
        XCTAssertEqual(ColorRef(.string("accent@0.12")), .alpha(.token("accent"), 0.12))
        XCTAssertEqual(ColorRef(.string("#ff0000@0.5")), .rgba(0xff000080))
        XCTAssertEqual(ColorRef(.string("#ffffff|#1c1c1e")), .themed(.rgba(0xffffffff), .rgba(0x1c1c1eff)))
        XCTAssertEqual(ColorRef(.string("black@0.5|white@2")), .themed(.alpha(.token("black"), 0.5), .token("white")))
        XCTAssertNil(ColorRef(.string("a|b|c")))
        XCTAssertNil(ColorRef(.string("accent@x")))
        XCTAssertNil(ColorRef(.string("@0.5")))
        XCTAssertNil(ColorRef(.string(String(repeating: "a", count: 65))))
        XCTAssertNil(ColorRef(.string("accent@nan")))
        for s in ["accent@0.12", "#ff000080", "#ffffffff|#1c1c1eff", "black@0.5|white@0.5"] {
            XCTAssertEqual(ColorRef(.string(s))?.string, s)
        }
    }

    func testDerivedColourStringsParseAndFollowTheTheme() {
        XCTAssertEqual(ColorRef(.string("accent*0.8")), .shade(.token("accent"), 0.8))
        XCTAssertEqual(ColorRef(.string("accent*0.8@0.5")), .alpha(.shade(.token("accent"), 0.8), 0.5))
        XCTAssertEqual(ColorRef(.string("#ff8000*0.5")), .rgba(0x804000ff))
        XCTAssertEqual(ColorRef(.string("accent+white~0.3")), .mix(.token("accent"), .token("white"), 0.3))
        XCTAssertEqual(ColorRef(.string("#000000+#ffffff~0.5")), .rgba(0x808080ff))
        XCTAssertNil(ColorRef(.string("accent+white")))
        XCTAssertNil(ColorRef(.string("accent*x")))
        XCTAssertNil(ColorRef(.string("accent+white+red~0.5")))
        for s in ["accent*0.8", "accent*0.8@0.5", "accent+white~0.3", "accent@0.5+#ffffffff~0.25", "accent+white~0.5|black*1.2"] {
            XCTAssertEqual(ColorRef(.string(s))?.string, s)
        }
        var theme = LoomTheme.light
        theme.colors["accent"] = CGColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1)
        XCTAssertEqual(rgba(theme.color(ColorRef(.string("red*0.85")), default: "clear")), rgba(theme.color(.token("red.darker"), default: "clear")))
        XCTAssertEqual(rgba(theme.color(ColorRef(.string("accent+white~0.5")), default: "clear")), [255, 191, 128, 255])
        XCTAssertEqual(rgba(theme.color(ColorRef(.string("accent+clear~0.5")), default: "clear"))[3], 128)
        XCTAssertEqual(rgba(theme.color(ColorRef(.string("accent@0.5+white@0.5~0.5")), default: "clear")), [255, 191, 128, 128])
        var dark = theme
        dark.isDark = true
        dark.colors["accent"] = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        XCTAssertEqual(rgba(dark.color(ColorRef(.string("accent+black~0.5")), default: "clear")), [0, 0, 128, 255])
        XCTAssertEqual(ThemeVocabularyProbe.tokens("accent*0.8+white@0.2~0.5"), ["accent", "white"])
    }

    func testHSLMatchesCSS() {
        XCTAssertEqual(ColorRef.hsl(210, 60, 45), 0x2e73b8ff)
        XCTAssertEqual(ColorRef.hsl(0, 100, 50), 0xff0000ff)
        XCTAssertEqual(ColorRef.hsl(120, 100, 25), 0x008000ff)
        XCTAssertEqual(ColorRef.hsl(-120, 100, 50, 0.5), 0x0000ff80)
        XCTAssertEqual(ColorRef.hsl(.nan, .infinity, 50), 0x808080ff)
    }

    func testModifiersAndFunctionsFoldAtCompileTime() throws {
        XCTAssertEqual(try prop("Text(\"a\").color(.accent, opacity: 0.12)", .foreground), .constant(.string("accent@0.12")))
        XCTAssertEqual(try prop("Rect().background(light: \"#fff\", dark: \"#1c1c1e\")", .background), .constant(.string("#ffffffff|#1c1c1eff")))
        XCTAssertEqual(try prop("Rect().fill(color(dark: .white, light: .black, opacity: 0.5))", .background), .constant(.string("black@0.5|white@0.5")))
        XCTAssertEqual(try prop("Rect().fill(hsl(210, 60, 45))", .background), .constant(.string("#2e73b8ff")))
        XCTAssertEqual(try prop("Rect().border(.red, 2, opacity: 0.3)", .borderColor), .constant(.string("red@0.3")))
        XCTAssertEqual(try prop("Rect().border(.red, 2, opacity: 0.3)", .borderWidth), .constant(.int(2)))
        if case .expr? = try prop("state on = true\nText(\"a\").color(on ? .accent : .muted, opacity: 0.4)", .foreground) {} else { XCTFail("a dynamic colour is an expression") }
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"a\").color(.accent, light: \"#fff\")"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"a\").color(color(.accent, tint: 0.3))"))
    }

    func testDynamicColourEvaluates() throws {
        let rt = LoomRuntime(document: try LoomCompiler.compile("state on = true\nVStack { Text(\"a\").color(on ? .accent : .muted, opacity: 0.4) }"))
        _ = rt.flush()
        var text: Element?
        rt.root.forEachDescendant { if $0.kind == .text { text = $0 } }
        XCTAssertEqual(text?.style.foreground, .alpha(.token("accent"), 0.4))
        rt.set("on", .bool(false))
        _ = rt.flush()
        XCTAssertEqual(text?.style.foreground, .alpha(.token("muted"), 0.4))
    }

    func testThemeResolvesOpacityAndPairs() {
        let light = LoomTheme.light, dark = LoomTheme.dark
        XCTAssertEqual(rgba(light.color(.alpha(.token("accent"), 0.5), default: "text")), [0x24, 0x81, 0xcc, 128])
        XCTAssertEqual(rgba(dark.color(.alpha(.token("accent"), 0.5), default: "text")), [0x3e, 0x88, 0xf7, 128])
        let pair = ColorRef(.string("#ffffff|#1c1c1e@0.5"))
        XCTAssertEqual(rgba(light.color(pair, default: "text")), [255, 255, 255, 255])
        XCTAssertEqual(rgba(dark.color(pair, default: "text")), [0x1c, 0x1c, 0x1e, 128])
        XCTAssertEqual(rgba(light.color(.token("muted"), default: "text")), [0x6e, 0x6e, 0x73, 255])
        XCTAssertEqual(rgba(dark.color(.token("muted"), default: "text")), [0x98, 0x98, 0x9d, 255])
        XCTAssertEqual(rgba(light.color(.alpha(.token("nope"), 0.5), default: "red")), [0xff, 0x3b, 0x30, 255])
    }

    func testAColourIsMadeOnceAndEqualsAFreshOne() throws {
        XCTAssertTrue(LoomTheme.rgb(0x123456) === LoomTheme.rgb(0x123456))
        for theme in [LoomTheme.light, LoomTheme.dark] {
            for text in ["accent@0.5", "accent@=0.3", "#12345678", "#ffffff|#1c1c1e@0.4", "#102030@0.5|text@=0.2"] {
                let ref = try XCTUnwrap(ColorRef(string: text)), color = try XCTUnwrap(theme.resolve(ref))
                XCTAssertTrue(theme.resolve(ref) === color, text)
            }
        }
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        DispatchQueue.concurrentPerform(iterations: 6) { _ in
            for _ in 0..<400 {
                let hex = UInt32.random(in: 0...0xffffff), alpha = Bool.random() ? 1 : CGFloat.random(in: 0...1), part = CGFloat.random(in: 0...1)
                let fresh = CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
                XCTAssertEqual(LoomTheme.rgb(hex, alpha), fresh)
                var theme = LoomTheme.light
                theme.colors["a"] = Bool.random() ? fresh : CGColor(colorSpace: space, components: [part, 1 - part, 0.5, alpha])
                theme.colors["b"] = CGColor(gray: part, alpha: alpha)
                for name in ["a", "b"] {
                    XCTAssertEqual(theme.resolve(.alpha(.token(name), Double(part))), theme.colors[name]?.copy(alpha: alpha * part))
                    XCTAssertEqual(theme.resolve(.fixed(.token(name), Double(part))), theme.colors[name]?.copy(alpha: part))
                }
            }
        }
    }

    func testRememberedColoursAreLetGoWhenThereAreMany() {
        let color = LoomTheme.rgb(0x314159, 0.265), faded = LoomTheme.faded(color, to: 0.1)
        for step in 0..<UInt32(1024) { _ = LoomTheme.faded(LoomTheme.rgb(step, 0.123), to: 0.2) }
        XCTAssertFalse(LoomTheme.rgb(0x314159, 0.265) === color)
        XCTAssertFalse(LoomTheme.faded(color, to: 0.1) === faded)
        XCTAssertEqual(LoomTheme.rgb(0x314159, 0.265), color)
    }

    func testThemeSwitchPicksTheOtherSide() throws {
        let doc = try Document(data: LoomCompiler.compile("VStack { Text(\"Hello\").color(light: \"#000000\", dark: \"#ffffff\"); Rect().frame(width: 20, height: 20).background(.accent, opacity: 0.25).id(\"r\") }").encoded())
        let view = LoomView(document: doc, theme: .light, frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()
        var rect: Element?
        view.runtime.root.forEachDescendant { if $0.style.id == "r" { rect = $0 } }
        let layer = try XCTUnwrap(rect?.renderObject as? CALayer)
        XCTAssertEqual(rgba(try XCTUnwrap(layer.backgroundColor)), [0x24, 0x81, 0xcc, 64])
        view.theme = .dark
        view.updateNow()
        let layer2 = try XCTUnwrap(rect?.renderObject as? CALayer)
        XCTAssertEqual(rgba(try XCTUnwrap(layer2.backgroundColor)), [0x3e, 0x88, 0xf7, 64])
        _ = window
    }

    func testColorFilterAppliesToLiteralColoursAndLeavesTokensToTheHost() {
        var theme = LoomTheme.light
        theme.colors["brand"] = LoomTheme.rgb(0xff0000)
        let plain = theme.identity
        theme.colorFilter = LoomColorFilter(saturation: 0)
        XCTAssertNotEqual(theme.identity, plain)
        XCTAssertEqual(rgba(theme.color(.rgba(0xff0000ff), default: "clear")), [76, 76, 76, 255])
        XCTAssertEqual(rgba(theme.color(.rgba(0x00ff0080), default: "clear")), [150, 150, 150, 128])
        XCTAssertEqual(rgba(theme.color(.token("brand"), default: "clear")), [255, 0, 0, 255])
        XCTAssertEqual(rgba(theme.color(.mix(.token("brand"), .rgba(0x0000ffff), 0.5), default: "clear")), [142, 15, 15, 255])
        theme.colorFilter = LoomColorFilter(saturation: 0, tint: 0x00ff00)
        XCTAssertEqual(rgba(theme.color(.rgba(0xffffffff), default: "clear")), [0, 255, 0, 255])
        theme.colorFilter = LoomColorFilter()
        XCTAssertNil(theme.colorFilter)
        XCTAssertEqual(theme.identity, plain)
    }

    func testColorFilterChangesRepaintLiteralFillsAndParticles() throws {
        let doc = try Document(data: LoomCompiler.compile("""
        ZStack {
            Rect().frame(width: 20, height: 20).background("#ff0000").id("box")
            Particles(birthRate: 4, lifetime: 2, color: "#00ff00").frame(width: 20, height: 20).id("fx")
        }
        """).encoded())
        let host = LoomLayerHost(document: doc, size: CGSize(width: 40, height: 40), trust: .user)
        func box() throws -> CGColor { try XCTUnwrap((host.element(id: "box")?.renderObject as? CALayer)?.backgroundColor) }
        func particle() throws -> CGColor {
            let emitter = try XCTUnwrap((host.element(id: "fx")?.renderObject as? LoomLayer)?.surface?.emitter)
            return try XCTUnwrap(emitter.emitterCells?.first?.color)
        }
        XCTAssertEqual(rgba(try box()), [255, 0, 0, 255])
        XCTAssertEqual(rgba(try particle()), [0, 255, 0, 255])
        var mono = host.theme
        mono.colorFilter = LoomColorFilter(saturation: 0)
        host.theme = mono
        XCTAssertEqual(rgba(try box()), [76, 76, 76, 255])
        XCTAssertEqual(rgba(try particle()), [150, 150, 150, 255])
        var plain = mono
        plain.colorFilter = nil
        host.theme = plain
        XCTAssertEqual(rgba(try box()), [255, 0, 0, 255])
        XCTAssertEqual(rgba(try particle()), [0, 255, 0, 255])

        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 40, height: 40))
        view.updateNow()
        func viewBox() throws -> CGColor { try XCTUnwrap((view.element(id: "box")?.renderObject as? CALayer)?.backgroundColor) }
        XCTAssertEqual(rgba(try viewBox()), [255, 0, 0, 255])
        view.theme = mono
        view.updateNow()
        XCTAssertEqual(rgba(try viewBox()), [76, 76, 76, 255])
    }

    func testThemesCarryTheSystemColoursOfTheirAppearance() {
        for (theme, dark) in [(LoomTheme.light, false), (LoomTheme.dark, true)] {
            for name in ["systemBlue", "systemTeal", "systemOrange", "systemYellow"] {
                XCTAssertNotNil(theme.colors[name], name)
                XCTAssertEqual(theme.colors[name], LoomTheme.systemColors(dark: dark)[name])
            }
        }
        if #available(macOS 10.14, *) {
            XCTAssertNotEqual(LoomTheme.light.colors["systemBlue"], LoomTheme.dark.colors["systemBlue"])
        }
    }

    func testExportedThemesWithoutSystemColoursGetThemFromTheirAppearance() throws {
        let dark = try XCTUnwrap(LoomTheme(exported: ["colors": ["text": "#ffffff"], "isDark": true]))
        XCTAssertEqual(dark.colors["systemBlue"], LoomTheme.systemColors(dark: true)["systemBlue"])
        let kept = try XCTUnwrap(LoomTheme(exported: ["colors": ["systemTeal": "#112233"]]))
        XCTAssertEqual(kept.colors["systemTeal"], LoomTheme.rgb(0x112233))
        XCTAssertEqual(kept.colors["systemOrange"], LoomTheme.systemColors(dark: false)["systemOrange"])
    }
}

private enum ThemeVocabularyProbe {
    static func tokens(_ s: String) -> [String] {
        ColorRef(.string(s)).map { Codegen.tokens(in: $0) } ?? []
    }
}
