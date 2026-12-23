import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class UnicodeBuiltinsTests: XCTestCase {
    private func run(_ expression: String, _ inputs: [String]) throws -> [Value] {
        let doc = try LoomCompiler.compile("state inputs = []\nstate out = []\non run { out = map(inputs, v => \(expression)) }\nText(\"\")")
        let runtime = LoomRuntime(document: doc, initialState: ["inputs": .list(inputs.map(Value.string))])
        _ = runtime.handle("run")
        return runtime.value(of: "out")?.asList ?? []
    }

    private static func scalars(_ values: [UInt32]) -> String {
        String(String.UnicodeScalarView(values.compactMap(Unicode.Scalar.init)))
    }

    func testSplitWhitespaceMatchesCharacterIsWhitespace() throws {
        let inputs = [
            "  Hello\tWorld ", "a\r\nb", "x\u{85}y", "a\u{a0}b", "a\u{2028}b", "a\u{3000}b", "a\u{200b}b", "a\u{feff}b",
            "İstanbul", "ПРИВЕТ  мир", "", "   ", "a\u{180e}b",
            "a\u{1680}b\u{202f}c\u{205f}d\u{2000}e\u{200a}f\u{2029}g\u{0b}h\u{0c}i", "e\u{301} \u{301}x",
        ]
        let out = try run("lower(join(splitWhitespace(v), \" \"))", inputs)
        let expected = inputs.map { $0.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased() }
        XCTAssertEqual(out, expected.map(Value.string))
        XCTAssertEqual(out[0], .string("hello world"))
        XCTAssertEqual(out[6], .string("a\u{200b}b"))
        XCTAssertEqual(out[14], .string("e\u{301} x"))
        XCTAssertEqual(try run("splitWhitespace(v)", [" a  b "]), [.list([.string("a"), .string("b")])])
    }

    func testCodepointsRoundTrip() throws {
        let inputs = ["👍🏽", "", "a\u{0}b", "🏳️‍🌈", "1️⃣"]
        let out = try run("codepoints(v)", inputs)
        XCTAssertEqual(out, inputs.map { .list($0.unicodeScalars.map { .int(Int($0.value)) }) })
        XCTAssertEqual(try run("fromCodepoints(codepoints(v))", inputs), inputs.map(Value.string))
        XCTAssertEqual(try run("fromCodepoints([128077, 55296])", [""]), [.null])
        XCTAssertEqual(try run("fromCodepoints([-1])", [""]), [.null])
        XCTAssertEqual(try run("fromCodepoints([\"a\"])", [""]), [.null])
        XCTAssertEqual(try run("fromCodepoints([true])", [""]), [.null])
        XCTAssertEqual(try run("fromCodepoints(v)", [""]), [.null])
    }

    func testEmojiSkinToneHelpersMatchLegacyStringExtensions() throws {
        let cases: [(String, String, String, String)] = [
            ("👍🏽", "👍", Self.scalars([0x1f44d, 0x1f3fd]), Self.scalars([0x1f44d, 0x1f3fd, 0x1f3fd])),
            ("👨‍👩‍👧", "👨‍👩‍👧", "👨‍👩‍👧", Self.scalars([0x1f468, 0x1f3fd, 0x200d, 0x1f469, 0x1f3fd, 0x200d, 0x1f467])),
            ("🏳️‍🌈", Self.scalars([0x1f3f3, 0x200d, 0x1f308]), "🏳️‍🌈", Self.scalars([0x1f3f3, 0xfe0f, 0x1f3fd, 0x200d, 0x1f308])),
            ("❤", "❤", "❤️", Self.scalars([0x2764, 0x1f3fd])),
            ("☺︎", "☺︎", "☺︎", Self.scalars([0x263a, 0xfe0e, 0x1f3fd])),
            ("1️⃣", Self.scalars([0x31, 0x20e3]), "1️⃣", Self.scalars([0x31, 0xfe0f, 0x20e3, 0x1f3fd])),
            ("👩🏽‍💻", "👩‍💻", "👩🏽‍💻", Self.scalars([0x1f469, 0x1f3fd, 0x1f3fd, 0x200d, 0x1f4bb])),
            ("🏻", "", "🏻", Self.scalars([0x1f3fb, 0x1f3fd])),
            ("", "", "", "🏽"),
            ("a", "a", "a", "a🏽"),
        ]
        let inputs = cases.map(\.0)
        XCTAssertEqual(try run("emojiStripSkinTone(v)", inputs), cases.map { .string($0.1) })
        XCTAssertEqual(try run("emojiNormalize(v)", inputs), cases.map { .string($0.2) })
        XCTAssertEqual(try run("emojiWithSkinTone(v, fromCodepoints([127997]))", inputs), cases.map { .string($0.3) })
    }

    func testSkinToneResultOverTheStringLimitIsNilBeforeItIsBuilt() throws {
        let joiners = String(repeating: "\u{200D}", count: 64)
        XCTAssertNil(LoomUnicode.withSkinTone(joiners, String(repeating: "a", count: VM.stringLimit)))
        XCTAssertNil(LoomUnicode.withSkinTone("ab", String(repeating: "a", count: VM.stringLimit - 1)))
        XCTAssertEqual(LoomUnicode.withSkinTone("ab", String(repeating: "a", count: VM.stringLimit - 2))?.utf8.count, VM.stringLimit)
        XCTAssertEqual(LoomUnicode.withSkinTone("a\u{200D}b\u{200D}c", "xy"), "axy\u{200D}bxy\u{200D}c")
        let doc = try LoomCompiler.compile("state out = 0\non run { out = emojiWithSkinTone(padStart(\"\", 64, fromCodepoints([8205])), padStart(\"\", 1000000, \"a\")) ?? \"nil\" }\nText(\"\")")
        let runtime = LoomRuntime(document: doc)
        _ = runtime.handle("run")
        XCTAssertEqual(runtime.value(of: "out"), .string("nil"))
    }

    func testStringLiteralsKeepCombiningScalarsAfterTheOpeningQuote() throws {
        let doc = try LoomCompiler.compile("state tones = [\"🏻\", \"🏽🏿\", \"\u{301}x\", \"\u{FE0F}\"]\nstate word = \"caf\u{65}\u{301}\"\nText(\"\u{FE0F}\" + \"🏽\")")
        let runtime = LoomRuntime(document: doc)
        XCTAssertEqual(runtime.value(of: "tones"), .list([.string("🏻"), .string("🏽🏿"), .string("\u{301}x"), .string("\u{FE0F}")]))
        XCTAssertEqual(runtime.value(of: "word"), .string("caf\u{65}\u{301}"))
        XCTAssertEqual(runtime.root.style.text, "\u{FE0F}🏽")
        let long = String(repeating: "x", count: 600)
        let compact = try LoomCompiler.compile("state tone = \"🏽\"\nstate pad = \"\(long)\"\nText(tone)")
        XCTAssertEqual(LoomRuntime(document: compact).value(of: "tone"), .string("🏽"))
    }

    func testBuiltinsRejectWrongArity() {
        XCTAssertThrowsError(try LoomCompiler.compile("state x = splitWhitespace(\"a\", \"b\")\nText(\"\")"))
        XCTAssertThrowsError(try LoomCompiler.compile("state x = emojiWithSkinTone(\"a\")\nText(\"\")"))
    }

    func testGlyphCountTellsWhichEmojiTakeASkinTone() throws {
        XCTAssertEqual(LoomTextMeasure.glyphCount(""), 0)
        XCTAssertEqual(LoomTextMeasure.glyphCount("👍🏻"), 1)
        XCTAssertEqual(LoomTextMeasure.glyphCount("ab"), 2)
        XCTAssertNil(LoomTextMeasure.glyphCount(String(repeating: "a", count: 5000)))
        XCTAssertEqual(LoomLibraries.standard.callPure("text.glyphCount", [.string("👨‍👩‍👧")]), .int(1))
        let doc = try LoomCompiler.compile("import text\nstate inputs = []\nstate out = []\non run { out = map(inputs, v => text.glyphCount(emojiWithSkinTone(v, fromCodepoints([127995]))) == 1) }\nText(\"\")")
        let runtime = LoomRuntime(document: doc, initialState: ["inputs": .list(["👍", "✌", "❤", "🧑‍🤝‍🧑", "a"].map(Value.string))], libraries: LoomLibraries.standard)
        _ = runtime.handle("run")
        XCTAssertEqual(runtime.value(of: "out"), .list([.bool(true), .bool(true), .bool(false), .bool(false), .bool(false)]))
    }

    func testOnlySequencesWithAPictureOfTheirOwnCountAsOneGlyph() {
        let joined = ["👨‍💻", "👩🏽‍💻", "🏃🏻‍♀️", "👩🏻‍❤️‍👨🏿", "🧑🏻‍🤝‍🧑🏿", "🤝🏽", "🫱🏻‍🫲🏿", "🏴‍☠️", "🇺🇸", "1️⃣", "🏻", "é"]
        XCTAssertEqual(joined.filter { LoomUnicode.glyphCount($0) != 1 }, [])
        let loose = ["👨🏻‍👩🏻‍👧", "👩🏻‍👦", "🐻🏻‍❄️", "👁️🏻‍🗨️", "🧑🏻‍🤝🏻‍🧑🏻", "a🏻", "👍👍", "ok"]
        XCTAssertEqual(loose.filter { LoomUnicode.glyphCount($0) < 2 }, [])
        XCTAssertEqual(LoomUnicode.glyphCount("Hi 👋🏽 e\u{301}"), 6)
    }

    #if canImport(AppKit)
    func testRightToLeftReadsTheFirstGlyphRunsDirection() throws {
        XCTAssertTrue(LoomTextMeasure.rightToLeft("عرض المزيد"))
        XCTAssertTrue(LoomTextMeasure.rightToLeft("שלום עולם"))
        XCTAssertFalse(LoomTextMeasure.rightToLeft("Show more"))
        XCTAssertFalse(LoomTextMeasure.rightToLeft("Ещё"))
        XCTAssertFalse(LoomTextMeasure.rightToLeft(""))
        XCTAssertFalse(LoomTextMeasure.rightToLeft(String(repeating: "ש", count: 5000)))
        XCTAssertEqual(LoomLibraries.standard.callPure("text.rightToLeft", [.string("عرض المزيد")]), .bool(true))
        let doc = try LoomCompiler.compile("import text\nstate inputs = []\nstate out = []\non run { out = map(inputs, v => text.rightToLeft(v) ? 0 : 10) }\nText(\"\")")
        let runtime = LoomRuntime(document: doc, initialState: ["inputs": .list(["Show more", "عرض المزيد"].map(Value.string))], libraries: LoomLibraries.standard)
        _ = runtime.handle("run")
        XCTAssertEqual(runtime.value(of: "out"), .list([.int(10), .int(0)]))
    }
    #endif
}
