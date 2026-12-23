import XCTest
@testable import LoomCore

final class MarkdownLabelTests: XCTestCase {
    func testBalancedLabelAndTargetUseRenderedUTF16Ranges() {
        let source = "📌 **[See [e\u{301} [🐾]] now](wiki(a(b)))**[!](wiki(a(b))) [次](next)"
        let parsed = LoomMarkdown.parse(source)
        XCTAssertEqual(Array(parsed.string.utf8), Array("📌 See [e\u{301} [🐾]] now! 次".utf8))
        XCTAssertEqual(parsed.bold, [NSRange(location: 3, length: 17)])
        XCTAssertEqual(parsed.links.map(\.range), [NSRange(location: 3, length: 18), NSRange(location: 22, length: 1)])
        XCTAssertEqual(parsed.links.map(\.target), ["wiki(a(b))", "next"])
    }

    func testAdjacentLinksKeepDistinctTargetSpellings() {
        let first = "https://example.test/caf\u{e9}"
        let second = "https://example.test/cafe\u{301}"
        let source = "[🌐](\(first))[B](\(second))[!](\(second))"
        let spans: Value = .list([.record(["text": "🌐", "link": .string(first)]),
                                  .record(["text": "B", "link": .string(second)]),
                                  .record(["text": "!", "link": .string(second)])])
        let marked = LoomSpans.parse(.list([.string(source)]), markdown: LoomMarkdown.linksOnly, boldInk: nil)
        for links in [LoomMarkdown.parse(source).links, LoomRichMarkdown.parse(source).links, LoomSpans.parse(spans).links, marked.links] {
            XCTAssertEqual(links.map(\.range), [NSRange(location: 0, length: 2), NSRange(location: 2, length: 2)])
            XCTAssertEqual(links.map { Array($0.target.utf8) }, [Array(first.utf8), Array(second.utf8)])
        }
    }

    func testEscapedBracketsDoNotChangeLabelDepth() {
        let source = #"[a \[b [c\]d] **e**](p\)q)"#
        let plain = LoomMarkdown.parse(source)
        XCTAssertEqual(plain.string, "a [b [c]d] e")
        XCTAssertEqual(plain.bold, [NSRange(location: 11, length: 1)])
        XCTAssertEqual(plain.links.map(\.range), [NSRange(location: 0, length: 12)])
        XCTAssertEqual(plain.links.map(\.target), ["p)q"])
        let linksOnly = LoomMarkdown.parse(source, bold: false)
        XCTAssertEqual(linksOnly.string, "a [b [c]d] **e**")
        XCTAssertTrue(linksOnly.bold.isEmpty)
        XCTAssertEqual(linksOnly.links.map(\.range), [NSRange(location: 0, length: 16)])
    }

    func testBackslashesBeforeLettersSurviveInLabelsAndTargets() {
        let parsed = LoomMarkdown.parse(#"[C:\Users\me](file:\\server\share\)x)"#)
        XCTAssertEqual(parsed.string, #"C:\Users\me"#)
        XCTAssertEqual(parsed.links.map(\.target), [#"file:\server\share)x"#])
    }

    func testEscapedASCIIPunctuationWithCombiningMarksInLabelsAndTargets() {
        let source = "📌 [\\!\u{301}\\#️⃣](site/\\#️⃣\\*️⃣)[\\*️⃣](site/#️⃣*️⃣)[次\\Ж\\e\u{301}](\\é\\?\u{301})"
        let expected = "📌 !\u{301}#️⃣*️⃣次\\Ж\\e\u{301}"
        let targets = ["site/#️⃣*️⃣", "\\é?\u{301}"]
        let ranges = [NSRange(location: 3, length: 8), NSRange(location: 11, length: 6)]
        let plain = LoomMarkdown.parse(source)
        let rich = LoomRichMarkdown.parse(source)
        for (string, links) in [(plain.string, plain.links), (rich.string, rich.links)] {
            XCTAssertEqual(Array(string.utf8), Array(expected.utf8))
            XCTAssertEqual(links.map(\.range), ranges)
            XCTAssertEqual(links.map { Array($0.target.utf8) }, targets.map { Array($0.utf8) })
        }
    }

    func testRichLinkLabelsEscapeASCIIPunctuationWithoutChangingCode() {
        let source = #"📦 [release\! 1\.0](u)"#
        let basic = LoomMarkdown.parse(source)
        let rich = LoomRichMarkdown.parse(source)
        XCTAssertEqual(basic.string, "📦 release! 1.0")
        XCTAssertEqual(rich.string, basic.string)
        XCTAssertEqual(rich.links.map(\.range), [NSRange(location: 3, length: 12)])
        XCTAssertEqual(rich.links.map(\.target), ["u"])

        let path = LoomRichMarkdown.parse(#"[C:\Users\me](file)"#)
        XCTAssertEqual(path.string, #"C:\Users\me"#)
        XCTAssertEqual(path.links.map(\.range), [NSRange(location: 0, length: 11)])

        let code = LoomRichMarkdown.parse(#"[`\!` \*literal\*](u)"#)
        XCTAssertEqual(code.string, #"\! *literal*"#)
        XCTAssertEqual(code.runs.filter(\.code).map(\.range), [NSRange(location: 0, length: 2)])
        XCTAssertTrue(code.runs.allSatisfy { !$0.italic && $0.weight == nil })
        XCTAssertEqual(code.links.map(\.range), [NSRange(location: 0, length: 12)])

        let keycapCode = LoomRichMarkdown.parse("[`\\*️⃣` \\*️⃣](u)")
        XCTAssertEqual(keycapCode.string, "\\*️⃣ *️⃣")
        XCTAssertEqual(keycapCode.runs.filter(\.code).map(\.range), [NSRange(location: 0, length: 4)])

        XCTAssertEqual(LoomRichMarkdown.parse(#"Plain\!"#).string, #"Plain\!"#)
    }

    func testRichLinksIgnoreBracketsInsideInlineCode() {
        let coded = LoomRichMarkdown.parse("[`[` key](https://example.com)")
        XCTAssertEqual(coded.string, "[ key")
        XCTAssertEqual(coded.links.map(\.range), [NSRange(location: 0, length: 5)])
        XCTAssertEqual(coded.links.map(\.target), ["https://example.com"])

        let linked = LoomRichMarkdown.parse("`[a](` opens [docs](https://example.com)")
        XCTAssertEqual(linked.string, "[a]( opens docs")
        XCTAssertEqual(linked.links.map(\.range), [NSRange(location: 11, length: 4)])
        XCTAssertEqual(linked.links.map(\.target), ["https://example.com"])

        let labelCode = LoomRichMarkdown.parse("[`[a](` docs](https://example.com)")
        XCTAssertEqual(labelCode.string, "[a]( docs")
        XCTAssertEqual(labelCode.links.map(\.range), [NSRange(location: 0, length: 9)])
        XCTAssertEqual(labelCode.links.map(\.target), ["https://example.com"])
    }

    func testAnEscapedBacktickDoesNotHideALaterRichLink() {
        let later = LoomRichMarkdown.parse(#"Close it with \` first, see [docs](https://example.com) or `help`"#)
        XCTAssertEqual(later.string, "Close it with ` first, see docs or help")
        XCTAssertEqual(later.links.map(\.range), [NSRange(location: 27, length: 4)])
        XCTAssertEqual(later.links.map(\.target), ["https://example.com"])
        XCTAssertEqual(later.runs.filter(\.code).map(\.length), [4])

        let label = LoomRichMarkdown.parse(#"[a \` b](u) `y`"#)
        XCTAssertEqual(label.string, "a ` b y")
        XCTAssertEqual(label.links.map(\.range), [NSRange(location: 0, length: 5)])
        XCTAssertEqual(label.links.map(\.target), ["u"])

        let escapedSlash = LoomRichMarkdown.parse(#"\\`[a](u)` [b](v)"#)
        XCTAssertEqual(escapedSlash.string, #"\[a](u) b"#)
        XCTAssertEqual(escapedSlash.links.map(\.target), ["v"])
    }

    func testEscapedOpeningBracketsDoNotStartLinks() {
        for source in [#"\[x](y)"#, #"a\[x](y)"#] {
            let escaped = LoomMarkdown.parse(source)
            XCTAssertEqual(escaped.string, source)
            XCTAssertTrue(escaped.links.isEmpty)
        }

        let unescaped = LoomMarkdown.parse(#"\\[x](y)"#)
        XCTAssertEqual(unescaped.string, #"\\x"#)
        XCTAssertEqual(unescaped.links.map(\.range), [NSRange(location: 2, length: 1)])
        XCTAssertEqual(unescaped.links.map(\.target), ["y"])
    }

    func testEscapedBackslashesCanPrecedeEscapedTerminators() {
        let slashes = String(repeating: "\\", count: 3)
        let source = "[\u{301}x" + slashes + "]y](地" + slashes + ")図)"
        let parsed = LoomMarkdown.parse(source)
        XCTAssertEqual(parsed.string, "\u{301}x\\]y")
        XCTAssertEqual(parsed.links.map(\.range), [NSRange(location: 0, length: 5)])
        XCTAssertEqual(parsed.links.map(\.target), ["地\\)図"])
    }

    func testEvenBackslashesDoNotEscapeBracketsOrTargetEnds() {
        let linked = LoomMarkdown.parse(#"[a\\](x)"#)
        XCTAssertEqual(linked.string, #"a\"#)
        XCTAssertEqual(linked.links.map(\.range), [NSRange(location: 0, length: 2)])
        XCTAssertEqual(linked.links.map(\.target), ["x"])
        XCTAssertEqual(LoomMarkdown.parse(#"[a\\\](x)"#).string, #"[a\\\](x)"#)

        let target = LoomMarkdown.parse(#"[x](a\\))"#)
        XCTAssertEqual(target.string, "x)")
        XCTAssertEqual(target.links.map(\.target), [#"a\"#])
    }

    func testANewMarkdownModeDropsTheEarlierBoldColour() {
        let coloured = Value.record(["weight": .string("bold"), "color": .string("#ff0000")])
        for plain in [Value.bool(true), .string("medium")] {
            var style = Style()
            style.apply(.markdown, coloured)
            XCTAssertNotNil(style.markdownInk)
            style.apply(.markdown, plain)
            XCTAssertNil(style.markdownInk)
        }
    }

    func testInnerLinkWinsWithoutCapturingSurroundingText() {
        let source = "[broken [outer [ok](a[b]) tail](b) [end](c)"
        for keep in [true, false] {
            var runs: [String] = []
            var targets: [String?] = []
            LoomMarkdown.forEachLinkRun(source, keepUnmatchedBrackets: keep) { label, target in
                runs.append(label)
                targets.append(target)
            }
            let prefix = keep ? ["[broken [outer "] : ["broken ", "outer "]
            XCTAssertEqual(runs, prefix + ["ok", " tail](b) ", "end"])
            XCTAssertEqual(targets, Array(repeating: nil, count: prefix.count) + ["a[b]", nil, "c"])
        }
    }

    func testBoldMarkersStraddlingBothLabelEdges() {
        let parsed = LoomMarkdown.parse("🧭*[*[地図]*](map)*!")
        XCTAssertEqual(parsed.string, "🧭[地図]!")
        XCTAssertEqual(parsed.bold, [NSRange(location: 2, length: 4)])
        XCTAssertEqual(parsed.links.map(\.range), parsed.bold)
        XCTAssertEqual(parsed.links.map(\.target), ["map"])
    }

    func testDeepLabelsAndUnmatchedOpenersDoNotHideLaterLinks() {
        let opens = String(repeating: "[", count: 20_000)
        let label = opens + "x" + String(repeating: "]", count: 20_000)
        let parsed = LoomMarkdown.parse(opens + "[" + label + "](one)[y](two)")
        XCTAssertTrue(parsed.string == opens + label + "y")
        XCTAssertEqual(parsed.links.map(\.range), [NSRange(location: 20_000, length: 40_001), NSRange(location: 60_001, length: 1)])
        XCTAssertEqual(parsed.links.map(\.target), ["one", "two"])
    }

    func testEscapedLeadingBracketDoesNotStartLinkOrSwallowLaterLinks() {
        let plain = LoomMarkdown.parse(#"\[foo](bar)"#)
        XCTAssertEqual(plain.string, #"\[foo](bar)"#)
        XCTAssertTrue(plain.links.isEmpty)

        let even = LoomMarkdown.parse(#"\\[foo](bar)"#)
        XCTAssertEqual(even.string, #"\\foo"#)
        XCTAssertEqual(even.links.map(\.target), ["bar"])

        let rich = LoomRichMarkdown.parse(#"\[a](x [b](c))"#)
        XCTAssertEqual(rich.string, "[a](x b)")
        XCTAssertEqual(rich.links.map(\.target), ["c"])
    }
}
