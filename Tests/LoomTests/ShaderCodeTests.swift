import Foundation
import LoomCompiler
import XCTest
import LoomCompiler
@testable import LoomCore

final class ShaderCodeTests: XCTestCase {
    func testAnalyzeRecognizesAllShaderKindsAndWhitespace() {
        let cases: [(String, String, String)] = [
            ("tint", "LOOM_COLOR_EFFECT(tint) { return color; }", "color"),
            ("wave", "LOOM_DISTORTION_EFFECT ( wave ) { return position; }", "distortion"),
            ("blur", "LOOM_LAYER_EFFECT(\n  blur\n) { return layer.sample(position); }", "layer"),
            ("solid", "LOOM_FILL( solid_1 ) { return half4(1); }", "fill"),
        ]
        for (name, source, expectedKind) in cases {
            let shaderName = name == "solid" ? "solid_1" : name
            let info = LoomShaderCode.analyze(name: shaderName, source: source, line: 12)
            XCTAssertEqual(info, LoomShaderInfo(name: shaderName, kind: expectedKind, argCount: 0, colorArgs: [], source: source, line: 12))
        }
    }

    func testAnalyzeRequiresMatchingNameAndUsesLastMatchingDeclaration() {
        XCTAssertNil(LoomShaderCode.analyze(name: "wanted", source: "LOOM_FILL(other) { return half4(1); }", line: 1))
        XCTAssertNil(LoomShaderCode.analyze(name: "wanted", source: "half4 wanted() { return half4(1); }", line: 1))

        let multiple = """
        LOOM_FILL(other) { return half4(0); }
        LOOM_FILL(target) { return half4(1); }
        LOOM_COLOR_EFFECT(target) { return color; }
        """
        let info = LoomShaderCode.analyze(name: "target", source: multiple, line: 7)
        XCTAssertEqual(info?.kind, "color")
        XCTAssertEqual(info?.line, 7)
    }

    func testAnalyzeIgnoresComments() {
        let source = "LOOM_COLOR_EFFECT(fade) { /* LOOM_LAYER_EFFECT(fade) loom_color(u.args[3]) */ return color * half(u.args[0].x / 2); } // LOOM_FILL(fade)"
        let info = LoomShaderCode.analyze(name: "fade", source: source, line: 1)
        XCTAssertEqual(info?.kind, "color")
        XCTAssertEqual(info?.argCount, 1)
        XCTAssertEqual(info?.colorArgs, [])
        XCTAssertNil(LoomShaderCode.analyze(name: "gone", source: "/* LOOM_FILL(gone) {} */", line: 1))
    }

    func testAnalyzeCountsArgumentsCapsAtEightAndSortsUniqueColorArgs() {
        let source = """
        LOOM_COLOR_EFFECT(mixTint) {
            half4 b = loom_color ( u . args [ 2 ] );
            half4 a = loom_color(u.args[0]);
            half4 dup = loom_color(u.args[2]);
            float s = loom_arg ( u , 4 , 0.5 );
            float w = u . args [ 1 ] . x;
            return mix(a, b, half(s * w));
        }
        """
        let info = LoomShaderCode.analyze(name: "mixTint", source: source, line: 3)
        XCTAssertEqual(info?.kind, "color")
        XCTAssertEqual(info?.argCount, 5)
        XCTAssertEqual(info?.colorArgs, [0, 2])

        let high = """
        LOOM_FILL(high) {
            half4 c = loom_color(u.args[9]);
            float v = loom_arg(u, 12, 1.0);
            return c * half(v);
        }
        """
        let capped = LoomShaderCode.analyze(name: "high", source: high, line: 1)
        XCTAssertEqual(capped?.argCount, 8)
        XCTAssertEqual(capped?.colorArgs, [9])
    }

    func testLargestArgumentIndexIsCappedInsteadOfOverflowing() throws {
        for read in ["u.args[\(Int.max)].x", "loom_arg(u, \(Int.max), 1.0)"] {
            let metal = "LOOM_COLOR_EFFECT(tint) { return color * half(\(read)); }"
            XCTAssertEqual(LoomShaderCode.analyze(name: "tint", source: metal, line: 1)?.argCount, 8, read)
            let source = """
            shader tint \"\"\"
            \(metal)
            \"\"\"
            Text("a").colorEffect("tint", 1)
            """
            XCTAssertNoThrow(try LoomCompiler.compile(source), read)
            XCTAssertThrowsError(try LoomCompiler.compile(source, trust: .untrusted), read)
        }
    }

    func testArgumentsReadInALoopCountAsAllEight() throws {
        func compile(_ body: String, _ call: String) throws {
            _ = try LoomCompiler.compile("shader fill \"\"\"\nLOOM_FILL(fill) {\n\(body)\n}\n\"\"\"\n\(call)", trust: .app)
        }
        let numbers = "    float sum = 0;\n    for (int i = 0; i < 3; i++) sum += loom_arg(u, i, 0);\n    return half4(sum);"
        let subscripts = "    float sum = 0;\n    for (int i = 0; i < 3; i++) sum += u.args[i + 1].x;\n    return half4(sum);"
        let colors = "    half4 sum = half4(0);\n    for (int i = 0; i < 2; i++) sum += 0.5h * loom_color(u.args[i]);\n    return sum;"
        XCTAssertEqual(LoomShaderCode.analyze(name: "fill", source: "LOOM_FILL(fill) {\n\(numbers)\n}", line: 1)?.argCount, 8)
        XCTAssertEqual(LoomShaderCode.analyze(name: "fill", source: "LOOM_FILL(fill) {\n\(subscripts)\n}", line: 1)?.argCount, 8)
        let looped = try XCTUnwrap(LoomShaderCode.analyze(name: "fill", source: "LOOM_FILL(fill) {\n\(colors)\n}", line: 1))
        XCTAssertEqual(looped.argCount, 8)
        XCTAssertEqual(looped.colorArgs, [])
        XCTAssertTrue(looped.readsColorsByComputedIndex)
        XCTAssertNoThrow(try compile(numbers, "MetalView(\"fill\", 0.1, 0.2, 0.3)"))
        XCTAssertNoThrow(try compile(subscripts, "MetalView(\"fill\", 0.1, 0.2, 0.3)"))
        XCTAssertNoThrow(try compile(colors, "MetalView(\"fill\", \"#ff0000\", \"#0000ff\")"))
        XCTAssertNoThrow(try compile(numbers, "MetalView(\"fill\", passes: [[\"shader\": \"fill\", \"args\": [0.1, 0.2, 0.3]]])"))
        XCTAssertThrowsError(try compile(numbers, "MetalView(\"fill\", \"#ff0000\")"))
        XCTAssertThrowsError(try compile("    return half4(loom_arg(u, 0, 0));", "MetalView(\"fill\", 0.1, 0.2)"))
        XCTAssertEqual(LoomShaderCode.analyze(name: "fill", source: "LOOM_FILL(fill) { return half4(u.args[].x + loom_arg(u, )); }", line: 1)?.argCount, 0)
    }

    func testShadersInMetaAndValueRoundTrip() {
        let a = LoomShaderInfo(name: "alpha", kind: "fill", argCount: 2, colorArgs: [0, 1], source: "LOOM_FILL(alpha) {}", line: 4)
        let b = LoomShaderInfo(name: "beta", kind: "color", argCount: 1, colorArgs: [], source: "LOOM_COLOR_EFFECT(beta) {}", line: 9)
        let meta: LoomRecord = [
            "shaders": .record([
                "beta": b.value,
                "invalid": .record(["source": .string("missing kind")]),
                "alpha": a.value,
            ])
        ]
        XCTAssertEqual(LoomShaderCode.shaders(in: meta), [a, b])
        XCTAssertEqual(LoomShaderCode.shaders(in: [:]), [])
        XCTAssertEqual(LoomShaderCode.shaders(in: ["shaders": .int(1)]), [])

        let minimal = LoomShaderInfo(name: "min", value: .record(["source": .string("s"), "kind": .string("fill")]))
        XCTAssertEqual(minimal, LoomShaderInfo(name: "min", kind: "fill", argCount: 0, colorArgs: [], source: "s", line: 1))
        XCTAssertNil(LoomShaderInfo(name: "bad", value: .string("not a record")))
    }

    func testShaderMetadataIgnoresNumbersOutsideTheIntegerRange() throws {
        func info(_ args: Value, _ color: Value, _ line: Value) -> LoomShaderInfo? {
            LoomShaderInfo(name: "glow", value: .record(["source": .string(""), "kind": .string("fill"), "args": args, "colors": .list([color]), "line": line]))
        }
        func expected(_ args: Int, _ color: Int, _ line: Int) -> LoomShaderInfo {
            LoomShaderInfo(name: "glow", kind: "fill", argCount: args, colorArgs: [color], source: "", line: line)
        }
        for value: Value in [.double(1e19), .double(-1e19), .double(.infinity), .double(.nan), .string("nan")] {
            XCTAssertEqual(info(value, value, value), expected(0, 0, 1), "\(value)")
        }
        XCTAssertEqual(info(.int(.max), .int(.max), .int(.max)), expected(.max, .max, .max))
        XCTAssertEqual(info(.double(2.9), .double(1.9), .double(4.9)), expected(2, 1, 4))

        let source = """
        meta shaders = ["glow": ["source": "", "kind": "fill", "args": 10000000000000000000.0]]
        Text("Hello")
        """
        let doc = try LoomCompiler.compile(source, trust: .untrusted)
        XCTAssertEqual(LoomShaderCode.shaders(in: doc.meta), [LoomShaderInfo(name: "glow", kind: "fill", argCount: 0, colorArgs: [], source: "", line: 1)])
    }

    func testShaderMetadataWithUnrepresentableNumbersFallsBackToDefaults() throws {
        for number in ["99999999999999999999.0", "\"-1e300\"", "\"inf\"", "\"nan\""] {
            let source = """
            meta shaders = ["tint": ["source": "s", "kind": "fill", "args": \(number), "colors": [\(number), 2], "line": \(number)]]
            Text("a")
            """
            let compiled = try LoomCompiler.compile(source, trust: .untrusted)
            let document = try Document(data: compiled.encoded())
            let expected = LoomShaderInfo(name: "tint", kind: "fill", argCount: 0, colorArgs: [0, 2], source: "s", line: 1)
            XCTAssertEqual(LoomShaderCode.shaders(in: document.meta), [expected], number)
        }
    }

    func testProgramFormatsHeaderAndLineDirectives() {
        let s = LoomShaderInfo(name: "glow", kind: "fill", argCount: 0, colorArgs: [], source: "LOOM_FILL(glow) { return half4(1); }", line: 5)
        let program = LoomShaderCode.program([s], file: "card.loom")
        XCTAssertTrue(program.hasPrefix(LoomShaderCode.header + "\n"))
        XCTAssertTrue(program.hasSuffix("#line 5 \"card.loom\"\nLOOM_FILL(glow) { return half4(1); }\n"))
    }

    func testFirstErrorParsesDiagnosticsAndEscapesFilenames() {
        let log = """
        screen.loom:3:1: warning: unused parameter
        other.loom:4:2: error: wrong file
        screen.loom:12:7: error: use of undeclared identifier 'x'
        screen.loom:20:1: error: second error
        """
        let err = LoomShaderCode.firstError(log, file: "screen.loom")
        XCTAssertEqual(err?.line, 12)
        XCTAssertEqual(err?.column, 7)
        XCTAssertEqual(err?.message, "use of undeclared identifier 'x'")

        let specialFile = "a+b.(test)[1].loom"
        let specialErr = LoomShaderCode.firstError("prefix \(specialFile):99:4: error: boom", file: specialFile)
        XCTAssertEqual(specialErr?.line, 99)
        XCTAssertEqual(specialErr?.column, 4)
        XCTAssertEqual(specialErr?.message, "boom")

        let emptyMsg = LoomShaderCode.firstError("screen.loom:2:3: error: \nnext", file: "screen.loom")
        XCTAssertEqual(emptyMsg?.line, 2)
        XCTAssertEqual(emptyMsg?.column, 3)
        XCTAssertEqual(emptyMsg?.message, "")

        XCTAssertNil(LoomShaderCode.firstError("screen.loom:1:1: warning: only warning", file: "screen.loom"))
        XCTAssertNil(LoomShaderCode.firstError("screen.loom:x:1: error: non-numeric", file: "screen.loom"))
        XCTAssertNil(LoomShaderCode.firstError("", file: "screen.loom"))
    }
}
