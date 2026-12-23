import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class StringBuiltinTests: XCTestCase {
    static let corpus: [String] = [
        "", "a", "A", "z", "Z", "@", "[", "`", "{", "abc", "ABC", "Hello, World", "hello world", "Anna Ivanova 12", "anna", "chen", "chen 1", "CHEN 12",
        "Bring the slides", "bring", "the s", "  padded  ", " ", "\t", "\t\n x \r\n", "\r\n", "\r", "\n", "a\r\nb", "\r\nb", "a\r", "line\rbreak", "\u{0}", "x\u{0}y",
        "\u{7F}", "\u{1C}x\u{1F}", "\u{B}\u{C}", "ÀÉÎ", "àéî", "straße", "STRASSE", "ß", "İstanbul", "ISTANBUL", "istanbul", "ıi", "Iı", "i\u{307}", "e\u{301}", "é", "É",
        "E\u{301}", "café", "cafe\u{301}", "cafe", "e", "\u{301}", "a\u{301}\u{316}", "a\u{316}\u{301}", "Кот", "кот", "КОТ", "ПРИВЕТ мир", "привет",
        "مرحبا بالعالم", "بالعالم", "שלום עולם", "עולם", "abc שלום", "👨‍👩‍👧‍👦 family", "👨", "👩‍👧", "🇺🇦", "🇺", "a👍🏽b", "👍", "\u{212A}elvin", "\u{212A}",
        "K", "k", ";", "\u{37E}", "x;y", "x\u{37E}y", "\u{1FEF}", "ΟΔΟΣ", "οδος", "Σ", "ǅ", "ǆ", "ﬁ", "FI", "x\u{85}", "\u{85}x\u{85}", "\u{A0}nbsp\u{A0}",
        "\u{2028}", "\u{3000}wide\u{3000}", "\u{200B}zw\u{200B}", "\u{FEFF}bom", "한국어", "\u{1100}\u{1161}\u{11A8}", "日本語テキスト", "Ǆ", "ŉ", "ΐ",
    ]

    func bytes(_ value: Value) -> [UInt8]? {
        if case let .string(text) = value { return Array(text.utf8) }
        return nil
    }

    func assertSame(_ got: Value, _ expected: Value, _ message: @autoclosure () -> String, line: UInt = #line) {
        if let a = bytes(got), let b = bytes(expected) {
            XCTAssertEqual(a, b, message(), line: line)
        } else {
            XCTAssertEqual(got, expected, message(), line: line)
        }
    }

    func call(_ fn: Builtin, _ args: Value...) -> Value {
        VM.call(fn, args, nil)
    }

    static func randomTexts() -> [String] {
        let alphabet: [String] = ["a", "b", "A", "B", " ", "\r", "\n", "\t", "é", "e\u{301}", "\u{301}", "ab", "Ab", "\u{212A}", "k", "😀", "ש"]
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        var out: [String] = []
        for _ in 0..<400 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let length = Int(seed >> 59)
            var text = ""
            for _ in 0..<length {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                text += alphabet[Int(seed >> 33) % (seed >> 62 == 0 ? alphabet.count : 7)]
            }
            out.append(text)
        }
        return out
    }

    func testLowerAndUpperMatchTheStandardLibraryByteForByte() {
        for text in Self.corpus + Self.randomTexts() {
            assertSame(call(.lower, .string(text)), VM.string(text.lowercased()), "lower \(text.debugDescription)")
            assertSame(call(.upper, .string(text)), VM.string(text.uppercased()), "upper \(text.debugDescription)")
        }
        for value: Value in [.int(42), .double(-1.5), .bool(true), .null, .list([.string("A")]), .record(["K": .string("V")])] {
            assertSame(call(.lower, value), VM.string(value.text.lowercased()), "lower \(value)")
            assertSame(call(.upper, value), VM.string(value.text.uppercased()), "upper \(value)")
        }
        XCTAssertEqual(call(.lower, .string("İ")), .string("i\u{307}"))
        XCTAssertEqual(Array(call(.lower, .string("İ")).text.utf8), [0x69, 0xCC, 0x87])
        XCTAssertEqual(call(.upper, .string("ı")), .string("I"))
        XCTAssertEqual(call(.upper, .string("ß")), .string("SS"))
        XCTAssertEqual(Array(call(.lower, .string("\u{212A}")).text.utf8), [0x6B])
    }

    func testCaseChangesKeepTheStringLimitOnTheResult() {
        let kelvin = String(repeating: "\u{212A}", count: VM.stringLimit / 3 + 1)
        XCTAssertGreaterThan(kelvin.utf8.count, VM.stringLimit)
        assertSame(call(.lower, .string(kelvin)), VM.string(kelvin.lowercased()), "kelvin")
        XCTAssertNotEqual(call(.lower, .string(kelvin)), .null)
        let plain = String(repeating: "a", count: VM.stringLimit + 1)
        XCTAssertEqual(call(.lower, .string(plain)), .null)
        XCTAssertEqual(call(.upper, .string(plain)), .null)
        XCTAssertEqual(call(.trim, .string(plain)), .null)
        let padded = " " + String(repeating: "a", count: VM.stringLimit) + " "
        assertSame(call(.trim, .string(padded)), VM.string(padded.trimmingCharacters(in: .whitespacesAndNewlines)), "padded")
    }

    func testContainsMatchesFoundation() {
        let texts = Self.corpus + Self.randomTexts()
        let parts = Self.corpus + Array(Self.randomTexts().prefix(120))
        for text in texts {
            for part in parts {
                let expected = Value.bool(part.isEmpty || text.contains(part))
                XCTAssertEqual(call(.contains, .string(text), .string(part)), expected, "\(text.debugDescription) contains \(part.debugDescription)")
            }
        }
        XCTAssertEqual(call(.contains, .string("cafe\u{301}"), .string("cafe")), .bool("cafe\u{301}".contains("cafe")))
        XCTAssertEqual(call(.contains, .string("café"), .string("cafe\u{301}")), .bool("café".contains("cafe\u{301}")))
        XCTAssertEqual(call(.contains, .string("Kelvin"), .string("\u{212A}")), .bool("Kelvin".contains("\u{212A}")))
        XCTAssertEqual(call(.contains, .string("a\r\nb"), .string("\n")), .bool("a\r\nb".contains("\n")))
        XCTAssertEqual(call(.contains, .int(12345), .string("234")), .bool(false))
        XCTAssertEqual(call(.contains, .string("12345"), .int(234)), .bool(true))
        XCTAssertEqual(call(.contains, .string("abc"), .null), .bool(true))
    }

    func testPlainByteSearchFindsEveryOffset() {
        let text = "abcabcabd xyz"
        for start in 0...text.utf8.count {
            for end in start...text.utf8.count {
                let part = String(decoding: Array(text.utf8)[start..<end], as: UTF8.self)
                XCTAssertTrue(LoomText.search(text, part), part)
                XCTAssertTrue(LoomText.search(text.utf8, part.utf8), part)
            }
        }
        for part in ["abd ", "abcabcabd xyz!", "zz", "abca bc", "xyz ", "d xy z", "ABC"] {
            XCTAssertEqual(LoomText.search(text, part), text.contains(part), part)
            XCTAssertEqual(LoomText.search(text.utf8, part.utf8), text.contains(part), part)
        }
        XCTAssertTrue(LoomText.search("", ""))
        XCTAssertFalse(LoomText.search("", "a"))
        XCTAssertTrue(LoomText.search("".utf8, "".utf8))
        XCTAssertFalse(LoomText.search("".utf8, "a".utf8))
    }

    func testPlainByteSearchFallbackMatchesHitsAndMissesOnBothPaths() {
        let cases: [(String, String, Bool)] = [
            (String(repeating: "a", count: 2_000), String(repeating: "a", count: 1_000) + "b", false),
            (String(repeating: "a", count: 2_000) + "b", String(repeating: "a", count: 1_000) + "b", true),
            (String(repeating: "ab", count: 1_000) + "ac", String(repeating: "ab", count: 400) + "ac", true),
            (String(repeating: "ab", count: 1_000) + "ad", String(repeating: "ab", count: 400) + "ac", false),
            (String(repeating: "a", count: 1_200), String(repeating: "a", count: 1_200), true),
            (String(repeating: "a", count: 1_200), String(repeating: "a", count: 1_201), false),
            (String(repeating: "aab", count: 600), String(repeating: "aab", count: 200) + "x", false),
            (String(repeating: "a", count: 500) + "b" + String(repeating: "a", count: 500), String(repeating: "a", count: 400) + "b" + String(repeating: "a", count: 400), true),
        ]
        for (text, part, expected) in cases {
            XCTAssertEqual(LoomText.search(text.utf8, part.utf8), expected)
            XCTAssertEqual(LoomText.contains(text, part), expected)
            if #available(macOS 26, *) {
                XCTAssertEqual(LoomText.search(text.utf8.span, part.utf8.span), expected)
            }
        }
        var state: UInt64 = 0x5EED_CAFE_BABE_0003
        func next(_ bound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(bound))
        }
        let alphabet = ["a", "b"]
        for _ in 0..<200 {
            let text = (0..<(50 + next(300))).map { _ in alphabet[next(2)] }.joined()
            let part = (0..<(10 + next(60))).map { _ in alphabet[next(2)] }.joined()
            let expected = text.contains(part)
            XCTAssertEqual(LoomText.search(text.utf8, part.utf8), expected)
            if #available(macOS 26, *) {
                XCTAssertEqual(LoomText.search(text.utf8.span, part.utf8.span), expected)
            }
        }
    }

    func testPlainScanAcrossWordBoundaries() {
        for count in 0...32 {
            let prefix = String(repeating: "a", count: count)
            for suffix in ["", "abcdefgh"] {
                for byte in UInt8(0)...127 {
                    let text = prefix + String(UnicodeScalar(byte)) + suffix
                    XCTAssertEqual(LoomText.isPlain(text), byte != 13, text.debugDescription)
                }
                XCTAssertFalse(LoomText.isPlain(prefix + "é" + suffix))
            }
        }
    }

    func testScansAgreeOnEveryPath() {
        let texts = Self.corpus + Self.randomTexts()
        for text in texts {
            let plain = !text.utf8.contains { $0 >= 0x80 || $0 == 13 }
            let ascii = !text.utf8.contains { $0 >= 0x80 }
            XCTAssertEqual(LoomText.isPlain(text), plain, text.debugDescription)
            XCTAssertEqual(LoomText.isPlain(text.utf8), plain, text.debugDescription)
            XCTAssertEqual(LoomText.isASCII(text), ascii, text.debugDescription)
            for from: UInt8 in [65, 97] {
                let keeps = ascii && !text.utf8.contains { $0 >= from && $0 < from + 26 }
                XCTAssertEqual(LoomText.keeps(text, from: from), keeps, text.debugDescription)
                XCTAssertEqual(LoomText.keeps(text.utf8, from: from), keeps, text.debugDescription)
            }
        }
        for a in Self.corpus {
            for b in Self.corpus {
                XCTAssertEqual(LoomText.identical(a, b), Array(a.utf8) == Array(b.utf8), "\(a.debugDescription) \(b.debugDescription)")
                guard LoomText.isPlain(a), LoomText.isPlain(b), !b.isEmpty else { continue }
                XCTAssertEqual(LoomText.search(a.utf8, b.utf8), a.contains(b), "\(a.debugDescription) \(b.debugDescription)")
            }
        }
    }

    func testTrimMatchesCharacterWhitespace() {
        func expectedTrim(_ text: String) -> String {
            var slice = text[...]
            while slice.first?.isWhitespace == true { slice = slice.dropFirst() }
            while slice.last?.isWhitespace == true { slice = slice.dropLast() }
            return String(slice)
        }
        var texts = Self.corpus + Self.randomTexts()
        for byte in 0..<128 {
            let c = String(UnicodeScalar(UInt8(byte)))
            let around: [String] = [c, "\(c)x\(c)", "x\(c)y", "\(c)\(c)ab\(c)", " \(c)", "\(c) x"]
            texts += around
        }
        for scalar in [0x85, 0xA0, 0x1680, 0x2000, 0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0x200B, 0xFEFF, 0x180E] {
            let c = String(UnicodeScalar(scalar)!)
            let around: [String] = ["\(c)x\(c)", "x\(c)", c]
            texts += around
        }
        for text in texts {
            assertSame(call(.trim, .string(text)), VM.string(expectedTrim(text)), "trim \(text.debugDescription)")
        }
        assertSame(call(.trim, .string("\u{200B}x\u{200B}")), .string("\u{200B}x\u{200B}"), "zero-width space")
        assertSame(call(.trim, .string(" \u{301}x \u{301}")), .string("x"), "whitespace clusters")
        assertSame(call(.trim, .int(7)), .string("7"), "int")
    }

    func testRowTextMemoReusesOnlyByteIdenticalInputs() {
        var memo = KTextMemo()
        let first = memo.call(.lower, .string("Caf\u{E9} ONE"))
        XCTAssertEqual(bytes(first), Array("caf\u{E9} one".utf8))
        memo.at = 0
        let decomposed = memo.call(.lower, .string("Cafe\u{301} ONE"))
        XCTAssertEqual(bytes(decomposed), Array("cafe\u{301} one".utf8))
        memo.at = 0
        XCTAssertEqual(bytes(memo.call(.lower, .string("\u{212A}"))), [0x6B])
        memo.at = 0
        XCTAssertEqual(bytes(memo.call(.lower, .string("K"))), [0x6B])
        memo.at = 0
        XCTAssertEqual(bytes(memo.call(.upper, .string("\u{37E}"))), Array("\u{37E}".utf8))
        memo.at = 0
        XCTAssertEqual(bytes(memo.call(.upper, .string(";"))), [0x3B])
        memo.at = 0
        XCTAssertEqual(bytes(memo.call(.upper, .string("A\u{301}\u{316}"))), Array("A\u{301}\u{316}".utf8))
        memo.at = 0
        XCTAssertEqual(bytes(memo.call(.upper, .string("a\u{316}\u{301}"))), Array("A\u{316}\u{301}".utf8))
        memo.at = 0
        XCTAssertEqual(bytes(memo.call(.lower, .string("X;Y"))), Array("x;y".utf8))
        memo.at = 0
        XCTAssertEqual(bytes(memo.call(.lower, .string("X\u{37E}"))), Array("x\u{37E}".utf8))
        memo.at = 0
        XCTAssertEqual(bytes(memo.call(.lower, .string("X\u{1FEF}"))), Array("x\u{1FEF}".utf8))
        memo.at = 0
        XCTAssertEqual(bytes(memo.call(.lower, .string("X`"))), Array("x`".utf8))
        let copy = String(decoding: Array("X`".utf8), as: UTF8.self)
        memo.at = 0
        XCTAssertEqual(bytes(memo.call(.lower, .string(copy))), Array("x`".utf8))
        memo.at = 0
        XCTAssertEqual(memo.call(.lower, .int(5)), .string("5"))
        XCTAssertEqual(memo.inputs.count, 1)
        XCTAssertEqual(memo.ascii, [true])
    }

    static let search = """
    state people = []
    state query = ""
    state hits = []
    on find(q) {
        query = q
        hits = map(filter(people, p => query == "" || contains(lower(p.name), lower(query))), p => p.id)
    }
    VStack { Text("\\(count(hits))") }
    """

    static func person(_ id: Int, _ name: String) -> Value {
        .record(["id": .int(id), "name": .string(name), "online": .bool(id % 2 == 1)])
    }

    func testKernelRowMemoAndHoistedQueryMatchTheVM() throws {
        let doc = try LoomCompiler.compile(Self.search)
        let index = try XCTUnwrap(doc.exprs.indices.first { i in
            doc.exprs[i].code.contains { if case .each(.filter, _, _) = $0 { return true } else { return false } }
        })
        let kernel = try XCTUnwrap(Kernel.build(index, doc.exprs))
        XCTAssertEqual(kernel.memoCount, 1)
        let lowers = kernel.code.indices.filter { kernel.code[$0].op == .callV && kernel.code[$0].c == Int32(Builtin.lower.rawValue) }
        let loop = try XCTUnwrap(kernel.code.firstIndex { $0.op == .loopTest })
        XCTAssertEqual(lowers.count, 2)
        XCTAssertLessThan(lowers[0], loop)
        XCTAssertEqual(lowers.map { kernel.code[$0].e }, [0, 1])
        let peopleSlot = try XCTUnwrap(doc.slot(named: "people"))
        let querySlot = try XCTUnwrap(doc.slot(named: "query"))
        let first: [String] = ["Anna", "Boris", "Carla", "Dmitri", "\u{C9}lodie", "\u{41A}\u{438}\u{440}\u{438}\u{43B}\u{43B}", "\u{5E9}\u{5E8}\u{5D4}"]
        let last: [String] = ["Ivanova", "Lopez", "Chen", "\u{212A}ELVIN"]
        var rows: [Value] = (0..<200).map { (i: Int) -> Value in Self.person(i, "\(first[i % 7]) \(last[i % 4]) \(i)") }
        let queries: [String] = ["", "a", "an", "ann", "anna", "c", "ch", "chen", "chen 1", "chen 12", "\u{E9}", "e\u{301}", "\u{E9}lo", "\u{43A}", "\u{43A}\u{438}\u{440}",
                       "\u{5E9}", "k", "kelvin", "\u{212A}", "\u{212A}E", "KELVIN", "zzz", "Anna"]
        let names: [String] = ["CAFE\u{301} 1", "Caf\u{E9} 2", "\u{212A}elvin", "Kelvin", "ANNA CHEN", "anna chen", "\u{130}stanbul", "a\r\nb chen"]
        var renames = 0
        var slots = [Value](repeating: .null, count: doc.state.count)
        for round in 0..<3 {
            for query in queries {
                slots[peopleSlot] = .list(rows)
                slots[querySlot] = .string(query)
                let expected = VM.eval(doc.exprs[index], slots: slots, locals: [], env: nil, program: doc.exprs)
                var steps = 0
                let got = try XCTUnwrap(kernel.run(slots, .empty, nil, doc.exprs, &steps), "query \(query)")
                XCTAssertEqual(got, expected, "round \(round) query \(query.debugDescription)")
                let row = (renames * 37) % rows.count
                rows[row] = Self.person(row, names[renames % names.count])
                renames += 1
            }
        }
        XCTAssertGreaterThan(kernel.runs, 60)
        XCTAssertEqual(kernel.deopts, 0)
    }

    func testLowercaseScanContinuesPastUnchangedScripts() {
        guard #available(macOS 26, *) else { return }
        let prefix = "meeting привет عندما 日本語 テスト 👍🏽"
        XCTAssertTrue(LoomText.keepsLowerScripts(prefix))
        for code in 0x80...0xFF {
            let text = prefix + String(Unicode.Scalar(UInt8(code)))
            let lowered = text.lowercased()
            XCTAssertEqual(LoomText.keepsLowerScripts(text), text.utf8.elementsEqual(lowered.utf8), text)
            assertSame(call(.lower, .string(text)), VM.string(lowered), text)
        }
        for suffix in ["A", "Я", "Ё", "İ", "Σ", "É", "ẞ"] {
            let text = prefix + suffix
            XCTAssertFalse(LoomText.keepsLowerScripts(text))
            assertSame(call(.lower, .string(text)), VM.string(text.lowercased()), text)
        }
    }

    func testScriptLoweringMatchesTheStandardLibraryForEveryScalar() {
        for value in 0 ... 0x10FFFF {
            guard let scalar = Unicode.Scalar(value) else { continue }
            let text = "A" + String(scalar) + "Я"
            guard let lowered = LoomText.lowerScripts(text) else { continue }
            XCTAssertEqual(Array(lowered.utf8), Array(text.lowercased().utf8), String(value, radix: 16))
        }
        for text in Self.corpus {
            assertSame(call(.lower, .string(text)), .string(text.lowercased()), text)
        }
    }

    func testContainsSurvivesAPartThatEndsInNUL() throws {
        for letter in ["й", "é", "日", "👍", "ß", "a"] {
            for tail in ["\0", "\0\0", "\0a"] {
                XCTAssertFalse(LoomText.contains(letter, letter + tail), letter)
                XCTAssertFalse(LoomText.contains("5 " + letter, letter + tail), letter)
                XCTAssertTrue(LoomText.contains("5 " + letter + tail + "!", letter + tail), letter)
            }
        }
        XCTAssertTrue(LoomText.contains("a\0й", "\0"))
        let source = "state result = nil\non go() { result = contains(\"й\", jsonParse(\"\\\"й\\\\u0000\\\"\")) }\nText(\"\")"
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source, trust: .untrusted), trust: .untrusted)
        _ = runtime.handle("go")
        XCTAssertEqual(runtime.value(of: "result"), .bool(false))
    }

    func testContainsMatchesTheStandardLibraryAroundGraphemeAndSpellingEdges() {
        let pieces = ["a", "e", "s", "k", "K", " ", ";", "`", "<", "\r", "\n", "п", "р", "и", "й", "е", "ё", "Я", "é", "ß", "\u{301}", "\u{306}", "\u{308}", "\u{338}", "\u{200D}",
                      "\u{FE0F}", "\u{600}", "\u{93C}", "\u{903}", "\u{212A}", "\u{37E}", "\u{1FEF}", "\u{AD}", "\u{85}", "👍", "🏽", "🇺", "🇦", "ا", "ل", "日", "ᄀ", "ᅡ", "क", "\u{94D}", "—", "…"]
        var state: UInt64 = 0x5EED_CAFE_BABE_0004
        func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % bound
        }
        func word(_ length: Int) -> String { (0 ..< length).map { _ in pieces[next(pieces.count)] }.joined() }
        for _ in 0 ..< 60_000 {
            let text = word(next(10)), part = word(1 + next(3))
            XCTAssertEqual(LoomText.contains(text, part), text.contains(part), "\(text.unicodeScalars.map(\.value)) \(part.unicodeScalars.map(\.value))")
        }
        for text in pieces {
            for before in pieces {
                for part in ["a", "s", "п", "и", "ри", "a s"] {
                    for candidate in [before + part + text, part + before + text, before + text + part] {
                        XCTAssertEqual(LoomText.contains(candidate, part), candidate.contains(part), "\(candidate.unicodeScalars.map(\.value)) \(part)")
                    }
                }
            }
        }
    }

    func testDetectedTextLinksSingleCharTailAndDisabledFlags() {
        XCTAssertEqual(detectedTextLinks(in: "@a", mentions: true).map(\.text), ["@a"])
        XCTAssertEqual(detectedTextLinks(in: "hi @a", mentions: true).map(\.text), ["@a"])
        XCTAssertEqual(detectedTextLinks(in: "#a", hashtags: true).map(\.text), ["#a"])
        XCTAssertEqual(detectedTextLinks(in: "@alice #tag", mentions: false, hashtags: true).map(\.text), ["#tag"])
        XCTAssertEqual(detectedTextLinks(in: "@alice #tag", mentions: true, hashtags: false).map(\.text), ["@alice"])
        XCTAssertEqual(detectedTextLinks(in: "#tag /cmd", mentions: true, hashtags: false, commands: true).map(\.text), ["/cmd"])
    }

    func testEmailValidationMatchesTheWholeAddress() {
        for valid in ["mail@example.com", "First.Last+tag@sub.example-domain.com", "A-Z0-9._%+-@example.io"] {
            XCTAssertTrue(LoomText.isValidEmail(valid), valid)
        }
        for invalid in ["", "example.com", "mail@", "@example.com", "x mail@example.com", "mail@example.com x", "mail@example.com,", "mail@example.com\n"] {
            XCTAssertFalse(LoomText.isValidEmail(invalid), invalid)
        }
    }
}
