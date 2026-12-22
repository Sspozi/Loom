import XCTest
@testable import LoomCore

final class LoomRegexTests: XCTestCase {
    func testMatchesLiteralsAnchorsDotAlternationAndQuantifiers() {
        XCTAssertEqual(LoomRegex.matches("hello world", pattern: "world"), true)
        XCTAssertEqual(LoomRegex.matches("hello world", pattern: "^hello"), true)
        XCTAssertEqual(LoomRegex.matches("hello world", pattern: "^world"), false)
        XCTAssertEqual(LoomRegex.matches("hello world", pattern: "world$"), true)
        XCTAssertEqual(LoomRegex.matches("hello world", pattern: "hello$"), false)
        XCTAssertEqual(LoomRegex.matches("abc", pattern: "^abc$"), true)
        XCTAssertEqual(LoomRegex.matches("", pattern: "^$"), true)
        XCTAssertEqual(LoomRegex.matches("", pattern: ""), true)
        XCTAssertEqual(LoomRegex.matches("a", pattern: ""), true)

        XCTAssertEqual(LoomRegex.matches("axb", pattern: "a.b"), true)
        XCTAssertEqual(LoomRegex.matches("a\nb", pattern: "a.b"), false)
        XCTAssertEqual(LoomRegex.matches("a\rb", pattern: "a.b"), false)
        XCTAssertEqual(LoomRegex.matches("a\tb", pattern: "a.b"), true)

        XCTAssertEqual(LoomRegex.matches("cat", pattern: "dog|cat|bird"), true)
        XCTAssertEqual(LoomRegex.matches("fish", pattern: "dog|cat|bird"), false)
        XCTAssertEqual(LoomRegex.matches("", pattern: "a|"), true)
        XCTAssertEqual(LoomRegex.matches("", pattern: "|a"), true)

        XCTAssertEqual(LoomRegex.matches("color", pattern: "^colou?r$"), true)
        XCTAssertEqual(LoomRegex.matches("colour", pattern: "^colou?r$"), true)
        XCTAssertEqual(LoomRegex.matches("colouur", pattern: "^colou?r$"), false)
        XCTAssertEqual(LoomRegex.matches("ab", pattern: "^a*b+$"), true)
        XCTAssertEqual(LoomRegex.matches("b", pattern: "^a*b+$"), true)
        XCTAssertEqual(LoomRegex.matches("aa", pattern: "^a*b+$"), false)
        XCTAssertEqual(LoomRegex.matches("ababab", pattern: "^(ab)+$"), true)
        XCTAssertEqual(LoomRegex.matches("aba", pattern: "^(ab)+$"), false)
    }

    func testEscapesCharacterClassesAndUnicode() {
        XCTAssertEqual(LoomRegex.matches("42", pattern: "^\\d+$"), true)
        XCTAssertEqual(LoomRegex.matches("4a", pattern: "^\\d+$"), false)
        XCTAssertEqual(LoomRegex.matches("abc!", pattern: "^\\D+$"), true)
        XCTAssertEqual(LoomRegex.matches("ab1", pattern: "^\\D+$"), false)

        XCTAssertEqual(LoomRegex.matches("Az_09", pattern: "^\\w+$"), true)
        XCTAssertEqual(LoomRegex.matches("a-b", pattern: "^\\w+$"), false)
        XCTAssertEqual(LoomRegex.matches("-! ", pattern: "^\\W+$"), true)
        XCTAssertEqual(LoomRegex.matches("_", pattern: "^\\W+$"), false)

        XCTAssertEqual(LoomRegex.matches(" \t\n\r\u{000B}\u{000C}", pattern: "^\\s+$"), true)
        XCTAssertEqual(LoomRegex.matches("a", pattern: "^\\s+$"), false)
        XCTAssertEqual(LoomRegex.matches("abc", pattern: "^\\S+$"), true)
        XCTAssertEqual(LoomRegex.matches("a b", pattern: "^\\S+$"), false)

        XCTAssertEqual(LoomRegex.matches("\n\r\t", pattern: "^\\n\\r\\t$"), true)
        XCTAssertEqual(LoomRegex.matches("\\.[](){}|?*+^$-", pattern: "^\\\\\\.\\[\\]\\(\\)\\{\\}\\|\\?\\*\\+\\^\\$\\-$"), true)

        XCTAssertEqual(LoomRegex.matches("az09_-", pattern: "^[a-z0-9_-]+$"), true)
        XCTAssertEqual(LoomRegex.matches("AZ", pattern: "^[a-z]+$"), false)
        XCTAssertEqual(LoomRegex.matches("xyz", pattern: "^[^0-9]+$"), true)
        XCTAssertEqual(LoomRegex.matches("x5z", pattern: "^[^0-9]+$"), false)
        XCTAssertEqual(LoomRegex.matches("a-", pattern: "^[a-]+$"), true)
        XCTAssertEqual(LoomRegex.matches("5_", pattern: "^[\\d\\w]+$"), true)
        XCTAssertEqual(LoomRegex.matches("5-", pattern: "^[\\d-]+$"), true)
        XCTAssertEqual(LoomRegex.matches("a-z", pattern: "^[a\\-z]+$"), true)

        XCTAssertEqual(LoomRegex.matches("😀🎉", pattern: "^😀.+$"), true)
        XCTAssertEqual(LoomRegex.matches("привет 42", pattern: "привет \\d+"), true)
        XCTAssertEqual(LoomRegex.extract("café=42😀", pattern: "([a-zé]+)=(\\d+)", group: 1), "café")
        XCTAssertEqual(LoomRegex.extract("café=42😀", pattern: "([a-zé]+)=(\\d+)", group: 2), "42")
    }

    func testExtractAndFindAllGroupsBoundariesAndLimits() {
        XCTAssertEqual(LoomRegex.extract("order #1234 total $56", pattern: "#(\\d+)", group: 0), "#1234")
        XCTAssertEqual(LoomRegex.extract("order #1234 total $56", pattern: "#(\\d+)", group: 1), "1234")
        XCTAssertNil(LoomRegex.extract("order #1234", pattern: "#(\\d+)", group: 2))
        XCTAssertNil(LoomRegex.extract("order #1234", pattern: "#(\\d+)", group: -1))
        XCTAssertNil(LoomRegex.extract("order #1234", pattern: "#(\\d+)", group: 9))
        XCTAssertNil(LoomRegex.extract("y1 x2", pattern: "(x)|(y)", group: 1))
        XCTAssertEqual(LoomRegex.extract("y1 x2", pattern: "(x)|(y)", group: 2), "y")

        XCTAssertEqual(LoomRegex.findAll("a1 b22 c333", pattern: "[a-z](\\d+)", group: 0), ["a1", "b22", "c333"])
        XCTAssertEqual(LoomRegex.findAll("a1 b22 c333", pattern: "[a-z](\\d+)", group: 1), ["1", "22", "333"])
        XCTAssertEqual(LoomRegex.findAll("a1 b22 c333", pattern: "[a-z](\\d+)", limit: 2, group: 1), ["1", "22"])
        XCTAssertEqual(LoomRegex.findAll("a1 b22 c333", pattern: "[a-z](\\d+)", limit: 0, group: 1), ["1"])
        XCTAssertEqual(LoomRegex.findAll("a1 b22 c333", pattern: "[a-z](\\d+)", limit: -5, group: 1), ["1"])
        XCTAssertEqual(LoomRegex.findAll("a1 b22 c333", pattern: "[a-z](\\d+)", group: 5), [])

        let many = String(repeating: "x", count: 80)
        XCTAssertEqual(LoomRegex.findAll(many, pattern: "x", limit: 100)?.count, 64)

        XCTAssertEqual(LoomRegex.findAll("ab", pattern: "a*", limit: 10), ["a", "", ""])
        XCTAssertEqual(LoomRegex.findAll("x1y2", pattern: "(x)|(y)", group: 1), ["x"])
        XCTAssertEqual(LoomRegex.findAll("x1y2", pattern: "(x)|(y)", group: 2), ["y"])
        XCTAssertEqual(LoomRegex.findAll("x1y2", pattern: "((x|y)(\\d))", group: 1), ["x1", "y2"])
        XCTAssertEqual(LoomRegex.findAll("x1y2", pattern: "((x|y)(\\d))", group: 2), ["x", "y"])
        XCTAssertEqual(LoomRegex.findAll("x1y2", pattern: "((x|y)(\\d))", group: 3), ["1", "2"])

        let nineGroups = "(a)(b)(c)(d)(e)(f)(g)(h)(i)"
        XCTAssertEqual(LoomRegex.extract("abcdefghi", pattern: nineGroups, group: 8), "h")
        XCTAssertNil(LoomRegex.extract("abcdefghi", pattern: nineGroups, group: 9))
        XCTAssertEqual(LoomRegex.findAll("hello world", pattern: "^hello", limit: 10), ["hello"])
        XCTAssertEqual(LoomRegex.findAll("hello world", pattern: "world$", limit: 10), ["world"])
    }

    func testExtractionFindsEveryMatchThatFitsTheDocumentedLimits() {
        let cases = [
            ("(a|b|c|d)+!", String(repeating: "abcd", count: 1_000) + "!"),
            ("a?a?a?a?a?a?a?b$", String(repeating: "a", count: 3_800) + "b"),
            ("((.|\\n)*)z", String(repeating: "y", count: 4_000) + "z"),
            (String(repeating: "(a|b)*", count: 21), String(repeating: "ab", count: 250)),
        ]
        for (pattern, input) in cases {
            XCTAssertEqual(LoomRegex.matches(input, pattern: pattern), true, pattern)
            let found = LoomRegex.extract(input, pattern: pattern)
            XCTAssertEqual(found.map(input.hasSuffix), true, pattern)
            XCTAssertEqual(LoomRegex.findAll(input, pattern: pattern, limit: 1), found.map { [$0] }, pattern)
        }
    }

    func testAnchoredMatchesKeepLiveAlternativesAndEndChecks() {
        let suffix = String(repeating: "📦", count: 512)
        XCTAssertEqual(LoomRegex.matches("x" + suffix + "ok", pattern: "^ok"), false)
        XCTAssertEqual(LoomRegex.matches("x" + suffix + "ok", pattern: "^no|ok$"), true)
        XCTAssertEqual(LoomRegex.matches("ab", pattern: "^(a|ab)$"), true)
        XCTAssertEqual(LoomRegex.matches("ab!", pattern: "^(a|ab)$"), false)
        XCTAssertEqual(LoomRegex.matches("", pattern: "^a*$"), true)
        XCTAssertEqual(LoomRegex.matches("a", pattern: "^a*$"), true)
        XCTAssertEqual(LoomRegex.matches("x", pattern: "^$"), false)
        XCTAssertNil(LoomRegex.matches("x" + String(repeating: "a", count: 4096), pattern: "^ok"))
    }

    func testLiteralSearchKeepsScalarBoundariesAndLaterCandidates() {
        let prefix = String(repeating: "商品 📦 ", count: 40)
        XCTAssertEqual(LoomRegex.matches(prefix, pattern: "#[0-9]+"), false)
        XCTAssertEqual(LoomRegex.matches(prefix + "#tag #42", pattern: "#[0-9]+$"), true)
        XCTAssertEqual(LoomRegex.matches(prefix + "aaab", pattern: "aab$"), true)
        XCTAssertEqual(LoomRegex.matches(prefix + "e\u{301}", pattern: "e\u{301}$"), true)
        XCTAssertEqual(LoomRegex.matches(prefix + "\r\n", pattern: "\\n$"), true)
        XCTAssertEqual(LoomRegex.matches(prefix + "\u{0}", pattern: "\u{0}$"), true)
        XCTAssertEqual(LoomRegex.matches(prefix + "a", pattern: "a^"), false)
        XCTAssertEqual(LoomRegex.matches(prefix + "b", pattern: "a?b$"), true)
        XCTAssertEqual(LoomRegex.matches(prefix + "b", pattern: "a|b$"), true)
        XCTAssertEqual(LoomRegex.matches(prefix + "📦", pattern: "📦$"), true)
        XCTAssertEqual(LoomRegex.matches("", pattern: "a"), false)
        XCTAssertNil(LoomRegex.matches(String(repeating: "x", count: 4097), pattern: "#"))
    }

    func testFilterMatchesWholeInputOnly() throws {
        let digits = try XCTUnwrap(LoomRegex.filter("[0-9]"))
        XCTAssertTrue(LoomRegex.matches("", program: digits))
        XCTAssertTrue(LoomRegex.matches("0123456789", program: digits))
        XCTAssertFalse(LoomRegex.matches("123a", program: digits))

        let pair = try XCTUnwrap(LoomRegex.filter("ab"))
        XCTAssertTrue(LoomRegex.matches("", program: pair))
        XCTAssertTrue(LoomRegex.matches("abab", program: pair))
        XCTAssertFalse(LoomRegex.matches("aba", program: pair))

        XCTAssertNil(LoomRegex.filter(String(repeating: "a", count: 129)))
        XCTAssertNil(LoomRegex.filter("["))
    }

    func testInvalidPatternsAndLimitsReturnNil() {
        let invalid = [
            "*a", "+a", "?a", "a++", "a**", "a??", "]", "{", "}", "a)", "(a", "((a)",
            "[]", "[^]", "[a", "[z-a]", "[\\d-9]", "[a-\\d]", "[\\D]", "[\\W]", "[\\S]",
            "\\", "\\x", "^*", "$+",
            String(repeating: "(", count: 17) + "a" + String(repeating: ")", count: 17),
        ]
        for pattern in invalid {
            XCTAssertNil(LoomRegex.matches("abc", pattern: pattern), pattern)
            XCTAssertNil(LoomRegex.findAll("abc", pattern: pattern), pattern)
        }

        let depth16 = String(repeating: "(", count: 16) + "a" + String(repeating: ")", count: 16)
        XCTAssertEqual(LoomRegex.matches("a", pattern: depth16), true)
        XCTAssertEqual(LoomRegex.extract("a", pattern: depth16, group: 8), "a")

        XCTAssertNil(LoomRegex.matches("a", pattern: String(repeating: "a", count: 129)))
        XCTAssertNil(LoomRegex.matches(String(repeating: "a", count: 4097), pattern: "a"))
        XCTAssertNil(LoomRegex.matches(String(repeating: "a", count: 600), pattern: String(repeating: "a", count: 120)))
    }
}
