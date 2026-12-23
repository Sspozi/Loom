import LoomCompiler
import LoomCore
@testable import LoomTools
import XCTest

final class DocDetailTests: XCTestCase {
    private let id = LoomParameterDoc(name: "id", type: "string", summary: "Row id")
    private let limit = LoomParameterDoc(name: "limit", type: "int")

    private func entry(_ kind: LoomDocEntry.Kind = .pure, parameters: [LoomParameterDoc] = [], returnType: String? = nil, returnShape: String? = nil, access: LoomAccess? = nil,
                       permission: String? = nil, detail: String? = nil, example: String? = nil, source: LoomDocSource? = nil) -> LoomDocEntry {
        LoomDocEntry(name: "load", qualifiedName: "feed.load", category: "Feed", kind: kind, signature: "feed.load()", parameters: parameters, returnType: returnType,
                     returnShape: returnShape, access: access, permission: permission, summary: "Loads rows", detail: detail, example: example, sourceLocation: source)
    }

    private func text(_ runs: [EditorTextRun]?) -> String? { runs.map { $0.map(\.text).joined() } }

    func testAnEntryShowsOnlyTheSectionsItHas() {
        let bare = DocDetail(entry(detail: ""))
        XCTAssertEqual([bare.title, bare.category, bare.signature, bare.body], ["feed.load", "Feed", "feed.load()", "Loads rows"])
        XCTAssertEqual(bare.kind, DocDetail.Badge(text: "pure", tint: .indigo))
        XCTAssertNil(bare.trust)
        XCTAssertNil(bare.parameters)
        XCTAssertNil(bare.returns)
        XCTAssertNil(DocDetail(entry(example: "")).example)
        XCTAssertEqual(DocDetail(entry(example: "load()")).example, "load()")
        XCTAssertEqual(DocDetail(entry(detail: "Long")).body, "Long")
        XCTAssertNil(DocDetail(entry(source: .document(NSRange(location: 0, length: 1)))).snippet)
        XCTAssertNil(DocDetail(entry(source: .prelude(symbol: "a", range: NSRange(), snippet: ""))).snippet)
        XCTAssertEqual(DocDetail(entry(source: .prelude(symbol: "a", range: NSRange(), snippet: "let a = 1"))).snippet, "let a = 1")
        XCTAssertEqual(DocDetail.sizeText(CGSize(width: 24.4, height: 17.6)), "24 × 18 pt")
    }

    func testParametersAreListedWithTheirSummaries() {
        let runs = DocDetail(entry(parameters: [id, limit])).parameters
        XCTAssertEqual(text(runs), "• \(id.displayLabel) — Row id\n• \(limit.displayLabel)")
        XCTAssertEqual(runs?.map(\.face), [.plain, .code, .plain, .plain, .plain, .code])
        XCTAssertEqual(runs?.map(\.ink), [.tertiary, .primary, .secondary, .primary, .tertiary, .primary])
    }

    func testAResultHasATypeAShapeOrBoth() {
        XCTAssertEqual(text(DocDetail(entry(returnType: "Row", returnShape: "{ id }")).returns), "Row\n{ id }")
        XCTAssertEqual(DocDetail(entry(returnShape: "{ id }")).returns, [EditorTextRun("{ id }", .plain, .secondary)])
        XCTAssertEqual(DocDetail(entry(returnType: "Row")).returns, [EditorTextRun("Row", .code)])
        XCTAssertEqual(DocDetail(entry(returnType: "")).returns, [])
    }

    func testTrustIsColoredByPermissionThenAccess() {
        XCTAssertEqual(DocDetail(entry(access: .app, permission: "contacts")).trust, DocDetail.Badge(text: "contacts · app", tint: .blue))
        XCTAssertEqual(DocDetail(entry(access: .app, permission: "")).trust, DocDetail.Badge(text: "app", tint: .red))
        XCTAssertEqual(DocDetail(entry(access: .user)).trust?.tint, .orange)
        XCTAssertEqual(DocDetail(entry(access: .public)).trust?.tint, .green)
        XCTAssertEqual(EditorTint(access: nil, permission: nil), .secondary)
        XCTAssertNil(EditorEntryRow(entry(access: .public)).trust)
        XCTAssertEqual(EditorEntryRow(entry(access: .user, permission: "contacts")).trust, DocDetail.Badge(text: "contacts", tint: .blue))
    }

    func testCompletionsAndEntriesOfOneKindShareAColor() {
        let kinds: [(LoomDocEntry.Kind, LoomCompletionItem.Kind)] = [
            (.pure, .pure), (.action, .action), (.source, .source), (.async, .async), (.view, .view), (.component, .component), (.modifier, .modifier),
            (.stdlib, .function), (.timer, .timer), (.library, .library), (.state, .state), (.field, .field), (.enumCase, .enumCase), (.type, .type),
            (.keyword, .keyword), (.token, .token), (.string, .string), (.value, .value),
        ]
        XCTAssertEqual(Set(kinds.map(\.0)).count, LoomDocEntry.Kind.allCases.count)
        for (entry, item) in kinds { XCTAssertEqual(EditorTint(entry), EditorTint(item), entry.rawValue) }
        XCTAssertNotEqual(EditorTint(LoomDocEntry.Kind.library), EditorTint(LoomDocEntry.Kind.type))
    }

    func testOnlySolidBadgesHaveNoBorder() {
        XCTAssertEqual([EditorBadgeStyle.solid, .subtle, .selected].map(\.borderWidth), [0, 0.5, 0.5])
        XCTAssertEqual([EditorBadgeStyle.solid, .subtle, .selected].map(\.whiteText), [true, false, true])
        XCTAssertTrue(EditorBadgeStyle.selected.whitePlate)
    }

    func testSignatureHelpMarksTheActiveParameter() {
        func help(_ parameters: [LoomParameterDoc], active: Int, result: String? = nil) -> LoomSignatureHelp {
            LoomSignatureHelp(name: "load", signature: "load()", parameters: parameters, activeParameter: active, summary: "", doc: entry(returnType: result))
        }
        XCTAssertEqual(help([], active: 0, result: "Row").popupRuns, [EditorTextRun("load()", .code)])
        let runs = help([id, limit], active: 1, result: "Row").popupRuns
        XCTAssertEqual(text(runs), "load(\(id.displayLabel), \(limit.displayLabel)) -> Row")
        XCTAssertEqual(runs.filter(\.underlined), [EditorTextRun(limit.displayLabel, .strongCode, .accent, underlined: true)])
        XCTAssertEqual(text(help([id], active: 4, result: "").popupRuns), "load(\(id.displayLabel))")
        XCTAssertFalse(help([id], active: 4).popupRuns.contains(where: \.underlined))
    }

    func testACompletionTitleMarksWhatWasTyped() {
        let item = LoomCompletionItem(label: "load", insert: "load()", detail: "", kind: .pure, doc: entry(returnType: "Row"))
        XCTAssertEqual(EditorEntryRow(item, partial: "LO").titleRuns,
                       [EditorTextRun("lo", .strongCode), EditorTextRun("ad", .code), EditorTextRun("() -> Row", .code, .secondary)])
        XCTAssertNil(EditorEntryRow(entry()).titleRuns)
    }

    func testBrowserRowsTellHeadersFromEntries() {
        func header(_ library: String?, imported: Bool) -> LibraryBrowserState.Row { .header(title: "Feed", count: 1, imported: imported, libraryName: library) }
        XCTAssertEqual(header("Feed", imported: true).badge, DocDetail.Badge(text: "imported", tint: .green))
        XCTAssertNil(header("Feed", imported: false).badge)
        XCTAssertNil(header(nil, imported: true).badge)
        let row = LibraryBrowserState.Row.entry(entry(), libraryName: "Feed", imported: true)
        XCTAssertNil(row.badge)
        XCTAssertEqual([header(nil, imported: false).isHeader, row.isHeader], [true, false])
        XCTAssertEqual([header(nil, imported: false).height, row.height], [24, 36])
        XCTAssertEqual(LibraryBrowserState.insertTitle(missingImport: nil), "Insert")
        XCTAssertEqual(LibraryBrowserState.insertTitle(missingImport: "Feed"), "Insert + import Feed")
    }

    func testAFilterWithoutATabKeepsTheChosenTab() {
        var browser = LibraryBrowserState()
        XCTAssertEqual(browser.filterTab, 0)
        XCTAssertFalse(browser.clearSearch())
        XCTAssertTrue(browser.selectFilter(tab: 2))
        XCTAssertEqual(browser.filter, .prelude)
        XCTAssertFalse(browser.selectFilter(tab: -1))
        XCTAssertFalse(browser.selectFilter(tab: LibraryBrowserState.filterTabs.count))
        browser.filter = .timers
        XCTAssertNil(browser.filterTab)
        browser.query = "load"
        XCTAssertTrue(browser.clearSearch())
        XCTAssertEqual(browser.filter, .all)
        XCTAssertEqual(browser.query, "")
    }
}
