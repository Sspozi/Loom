import XCTest
@testable import LoomCompiler

final class DocsUTF8LimitTests: XCTestCase {

    func testExactAndPrefixMatchesFillTheBudgetBeforeTypos() {
        let sections = ["store", "storefront", "storehouse", "story", "stork"].map {
            LoomDocSection(id: $0, title: $0, kind: "topic", text: $0)
        }
        let expected = ["store", "storefront", "storehouse"]
        for input in [sections, Array(sections.reversed())] {
            let index = LoomDocIndex(input)
            XCTAssertEqual(index.rank("store").map(\.section.id), expected)
        }
    }

    func testExpansionLimitsBreakTiesConsistently() {
        let prefixes = (10...39).map { "widget\($0)q" }
        let words = prefixes + ["stone", "store", "stole", "stove", "stoke"]
        let sections = words.map { LoomDocSection(id: $0, title: $0, kind: "topic", text: $0) }
        for input in [sections, Array(sections.reversed())] {
            let index = LoomDocIndex(input)
            XCTAssertEqual(index.expansions("widget").map(\.0), Array(prefixes.prefix(24)))
            XCTAssertEqual(index.expansions("stoxe").map(\.0), ["stoke", "stole", "stone"])
        }
    }

    func testTopRankedDocsKeepScoresAndMatchesFromLongResults() {
        let sections = (0..<800).map { index in
            LoomDocSection(id: "reference/\(index)", title: "Preview motion timing",
                           kind: index.isMultiple(of: 3) ? "property" : "function", names: "motion.preview",
                           keywords: index.isMultiple(of: 17) ? "velocity" : "interpolation",
                           text: "Preview motion between points using timing and interpolation.",
                           prior: index.isMultiple(of: 7) ? 1.2 : 1)
        }
        let index = LoomDocIndex(sections)
        let kindsToTest: [Set<String>?] = [nil, ["property"]]
        for kinds in kindsToTest {
            let expected = Array(index.rank("preview motion velocity", kinds: kinds, limit: 900).prefix(10))
            let selected = index.rank("preview motion velocity", kinds: kinds, limit: 10)
            XCTAssertEqual(selected.count, 10)
            XCTAssertEqual(selected.map(\.section.id), expected.map(\.section.id))
            XCTAssertEqual(selected.map(\.score), expected.map(\.score))
            XCTAssertEqual(selected.map(\.parts), expected.map(\.parts))
            XCTAssertEqual(selected.map(\.matched), expected.map(\.matched))
            XCTAssertTrue(selected.allSatisfy { $0.matched.contains("preview") && $0.matched.contains("motion") })
        }
    }

    func testDocsLookupPrintsANestedMatchingSectionOnce() throws {
        let markdown = "## Stack layout\nRows.\n### Stack layout rules\nRules.\n## Other\nText."
        let found = try XCTUnwrap(LoomDocs.section("guide", "layout", markdown: markdown))
        XCTAssertEqual(found.components(separatedBy: "Rules.").count - 1, 1)
        XCTAssertTrue(found.contains("Rows."))
        XCTAssertFalse(found.contains("Other"))
    }

    func testDocsSearchTreatsTabsAndCRLFAsSeparators() throws {
        let grep = try XCTUnwrap(LoomDocs.search("scroll bottom"))
        let ranked = try XCTUnwrap(LoomDocs.lookup("search scroll bottom"))
        XCTAssertTrue(grep.contains("docs search scroll bottom"))
        XCTAssertEqual(LoomDocs.lookup("grep scroll bottom"), grep)
        for separator in ["\t", "\r\n"] {
            XCTAssertEqual(LoomDocs.search("scroll\(separator)bottom"), grep)
            XCTAssertEqual(LoomDocs.lookup("grep scroll\(separator)bottom"), grep)
            XCTAssertEqual(LoomDocs.lookup("grep\(separator)scroll bottom"), grep)
            XCTAssertEqual(LoomDocs.lookup("search\(separator)scroll\(separator)bottom"), ranked)
        }
    }

    func testDocsSearchKeepsSynonymsOfWordsThatAreStemmed() {
        for (query, synonym) in [("spacing", "padding"), ("morning", "every"), ("texted", "message")] {
            let terms = LoomDocText.queryTerms(query).map(\.text)
            XCTAssertTrue(terms.contains(LoomDocText.stem(synonym)), query)
        }
        XCTAssertFalse(LoomDocText.queryTerms("text").map(\.text).contains("message"))
    }

    func testEmbeddedGrepResultsFitTheAdvertisedByteLimit() throws {
        let output = try XCTUnwrap(LoomDocs.lookup("grep to"))
        XCTAssertLessThanOrEqual(output.utf8.count, 4000)
        XCTAssertTrue(output.contains("cut at 4000 bytes"))
        XCTAssertGreaterThan(output.split(separator: "\n").count, 20)
    }

    func testLongImageListSurvivesTopicPagesAndSectionIndex() throws {
        let names = (0..<1200).map { "menu.icon.\($0)" } + ["zzlastglyph"]
        let text = LoomDocs.reference(prelude: nil, components: nil, host: .init(images: names))
        var parts: [String] = []
        for number in 1...8 {
            let page = LoomDocs.bounded("reference", text, part: number)
            XCTAssertLessThanOrEqual(page.utf8.count, LoomDocs.topicLimit)
            parts.append(page)
            if !page.contains("loom docs reference \(number + 1)") { break }
        }
        let tokens = parts.flatMap { $0.split { $0 == "," || $0.isWhitespace }.map(String.init) }
        XCTAssertTrue(Set(names).isSubset(of: Set(tokens)))
        let sections = LoomDocs.markdownSections(text, id: "guide", topic: "guide", kind: "repository")
        let index = LoomDocIndex(sections)
        let hit = try XCTUnwrap(index.rank("zzlastglyph", limit: 1).first)
        XCTAssertTrue(hit.section.id.hasPrefix("guide/images"))
        XCTAssertTrue(hit.section.text.contains("zzlastglyph"))
    }

    func testLongRowsKeepWholeCharactersAndReopenCodeFences() {
        let row = String(repeating: "e\u{301}👩🏽‍💻", count: 15)
        let pieces = LoomDocIndex.pages(row, limit: 37)
        XCTAssertTrue(pieces.joined().utf8.elementsEqual(row.utf8))
        XCTAssertEqual(pieces.flatMap { Array($0) }, Array(row))
        XCTAssertTrue(pieces.allSatisfy { !$0.isEmpty && $0.utf8.count <= 37 })
        let fenced = LoomDocIndex.pages("```loom\r\n" + row + "\r\n```", limit: 49)
        XCTAssertEqual(fenced, pieces.map { "```loom\n" + $0 + "\n```" })
        let plain = ["1234567890", "1234567", "end"].joined(separator: "\n")
        XCTAssertEqual(LoomDocIndex.pages(plain, limit: 16), ["1234567890", "1234567\nend"])
    }

    func testFenceMarkersDoNotHideContentAtPageBoundaries() {
        let row = String(repeating: "x", count: 987) + " ```"
        let pages = LoomDocIndex.pages("```loom\n" + row + "\n```", limit: 1000)
        XCTAssertEqual(pages.count, 2)
        XCTAssertTrue(pages.allSatisfy { $0.split(separator: "\n").filter { $0.hasPrefix("```") }.count == 2 })
        let accent = "e" + String(repeating: "\u{301}", count: 496)
        let block = "```loom\n" + accent + "\n```"
        let parts = LoomDocIndex.pages(block, limit: 1000)
        XCTAssertTrue(parts.allSatisfy { $0.utf8.count <= 1000 })
        XCTAssertTrue(parts.joined(separator: "\n").utf8.elementsEqual(block.utf8))
        XCTAssertEqual(LoomDocIndex.pages(accent + "end", limit: 500), [accent, "end"])
    }

    func testShortBudgetsKeepWholeGraphemesAndUncutText() {
        let emoji = "👩🏽‍💻"
        let width = emoji.utf8.count
        XCTAssertEqual(LoomDocs.clip(emoji + "éé", width + 1), emoji)
        XCTAssertEqual(LoomDocs.clip(emoji + "éé", width - 1), "")
        XCTAssertEqual(LoomDocs.clip(emoji, width), emoji)
        XCTAssertEqual(LoomDocs.clip("ééééé", 9), "éééé")
        XCTAssertEqual(LoomDocs.clip("é", 0), "")
    }

    func testSymbolsIgnoreATrailingPeriod() {
        XCTAssertEqual(LoomDocText.symbols("How do I use Slider. Or format.bytes."), LoomDocText.symbols("How do I use Slider Or format.bytes"))
        XCTAssertTrue(LoomDocText.symbols("Open the Drawer.").contains("drawer"))
    }

    func testSymbolsIgnoreAPeriodAfterAQuotedName() {
        XCTAssertEqual(LoomDocText.symbols("What does `Slider`. or (`format.bytes`). do"), ["what", "does", "slider", "or", "format.bytes", "do"])
    }

    func testHeadingsThatShareASlugKeepSeparateSections() {
        let text = "Explains one of the steps in enough words to be kept."
        let markdown = "# Guide\n\n" + ["Step", "Step", "Step 2"].map { "## \($0)\n\n\($0) \(text)" }.joined(separator: "\n\n")
        let sections = LoomDocs.markdownSections(markdown, id: "guide", topic: "guide", kind: "topic")
        XCTAssertEqual(sections.map(\.id), ["guide", "guide/step", "guide/step-2", "guide/step-2-2"])
        XCTAssertEqual(LoomDocIndex(sections).sections.count, 4)
    }
}
