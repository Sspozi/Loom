import Foundation
import LoomCore
@testable import LoomTools
import XCTest

final class EditorPalettePortableTests: XCTestCase {
    func testRanksLateMatchesAndPreservesCatalogOrderAtCutoff() {
        let ties = (0..<90).map { EditorPaletteEntry(id: String($0), title: $0.isMultiple(of: 2) ? "Note Z" : "NOTE Z") }
        let exact = EditorPaletteEntry(id: "exact", title: "Note")
        let first = EditorPaletteEntry(id: "first", title: "Note Aé")
        let middle = EditorPaletteEntry(id: "middle", title: "Note B")
        let lateTie = EditorPaletteEntry(id: "late", title: "note ae\u{301}")
        let entries = ties + [middle, exact, first, lateTie]
        var palette = EditorPaletteState()
        palette.setEntries(entries)
        palette.applyFilter("  nOTe ")
        XCTAssertEqual(palette.filtered, [exact, first, lateTie, middle] + ties.prefix(76))
        XCTAssertEqual(palette.selectedIndex, 0)
        XCTAssertTrue(palette.move(-1))
        XCTAssertEqual(palette.selectedIndex, 79)
        XCTAssertEqual(palette.selection, ties[75])
        XCTAssertTrue(palette.move(1))
        XCTAssertEqual(palette.selection, exact)
        palette.applyFilter("note b")
        XCTAssertEqual(palette.selectedIndex, 0)
        XCTAssertEqual(palette.filtered, [middle])
        palette.applyFilter("absent")
        XCTAssertTrue(palette.filtered.isEmpty)
        XCTAssertNil(palette.selection)
        XCTAssertFalse(palette.move(1))
        palette.applyFilter("")
        XCTAssertEqual(palette.filtered, Array(entries.prefix(80)))
    }

    func testRankingTiersFuzzyAndUnmatchedEntries() {
        let exact = EditorPaletteEntry(id: "1", title: "Run")
        let prefix = EditorPaletteEntry(id: "2", title: "Run Tests")
        let substring = EditorPaletteEntry(id: "3", title: "Preview Run")
        let subtitle = EditorPaletteEntry(id: "4", title: "Build", subtitle: "run preview")
        let keyword = EditorPaletteEntry(id: "5", title: "Export", keywords: "run report")
        let fuzzy = EditorPaletteEntry(id: "6", title: "Return")
        let unmatched = EditorPaletteEntry(id: "7", title: "Format")
        var palette = EditorPaletteState()
        palette.setEntries([unmatched, fuzzy, keyword, subtitle, substring, prefix, exact])
        palette.applyFilter("rUn")
        XCTAssertEqual(palette.filtered, [exact, prefix, substring, subtitle, keyword, fuzzy])
        XCTAssertFalse(palette.select(-1))
        XCTAssertFalse(palette.select(6))
        XCTAssertEqual(palette.selectedIndex, 0)
        XCTAssertTrue(palette.select(3))
        XCTAssertEqual(palette.selection, subtitle)
        palette.applyFilter("  \n ")
        XCTAssertEqual(palette.selectedIndex, 0)
        XCTAssertEqual(palette.selection, unmatched)
    }

    func testModelRowsAndFrameGeometryPreserveNativeValues() {
        let entry = EditorPaletteEntry(id: "open", title: "Open", subtitle: "Open preview",
            icon: "folder", shortcut: "⌘O", keywords: "files")
        var palette = EditorPaletteState()
        palette.setEntries([entry])
        palette.applyFilter("")
        XCTAssertEqual(palette.items, [.record(LoomRecord([
            "id": .string("open"), "title": .string("Open"), "subtitle": .string("Open preview"),
            "icon": .string("folder"), "shortcut": .string("⌘O")
        ]))])
        XCTAssertEqual(EditorPaletteState.frame(in: CGRect(x: 100, y: 50, width: 200, height: 200)),
                       CGRect(x: -10, y: -66, width: 420, height: 240))
        XCTAssertEqual(EditorPaletteState.frame(in: CGRect(x: 0, y: 0, width: 1000, height: 600)),
                       CGRect(x: 280, y: 212, width: 440, height: 312))
        XCTAssertEqual(EditorPaletteState.frame(in: CGRect(x: 100, y: 50, width: 2000, height: 1000)),
                       CGRect(x: 820, y: 574, width: 560, height: 400))
    }

    func testMoveWrapsLargeNegativeAndExtremeDeltas() {
        var pair = EditorPaletteState()
        pair.setEntries([EditorPaletteEntry(id: "a", title: "A"), EditorPaletteEntry(id: "b", title: "B")])
        pair.applyFilter("")
        XCTAssertTrue(pair.move(-3))
        XCTAssertEqual(pair.selectedIndex, 1)
        XCTAssertEqual(pair.selection?.id, "b")
        XCTAssertTrue(pair.move(5))
        XCTAssertEqual(pair.selectedIndex, 0)
        XCTAssertEqual(pair.selection?.id, "a")
        XCTAssertTrue(pair.move(Int.min))
        XCTAssertTrue((0..<2).contains(pair.selectedIndex))
        XCTAssertNotNil(pair.selection)
        XCTAssertTrue(pair.move(Int.max))
        XCTAssertTrue((0..<2).contains(pair.selectedIndex))
        XCTAssertNotNil(pair.selection)

        var triple = EditorPaletteState()
        triple.setEntries([
            EditorPaletteEntry(id: "a", title: "A"),
            EditorPaletteEntry(id: "b", title: "B"),
            EditorPaletteEntry(id: "c", title: "C")
        ])
        triple.applyFilter("")
        XCTAssertTrue(triple.move(-5))
        XCTAssertEqual(triple.selectedIndex, 1)
        XCTAssertEqual(triple.selection?.id, "b")
    }
}
