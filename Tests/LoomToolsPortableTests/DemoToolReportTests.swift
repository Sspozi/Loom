import Foundation
import LoomCompiler
import LoomCore
@testable import LoomTools
import XCTest

final class DemoToolReportTests: XCTestCase {
    private let plain = LoomRedactor(slots: [], secrets: [])

    private func element(_ id: String, in runtime: LoomRuntime) throws -> Element {
        var found: Element?
        runtime.root?.forEachDescendant { if $0.style.id == id { found = $0 } }
        return try XCTUnwrap(found)
    }

    func testTheRasterScaleStaysBetweenOneAndThree() {
        XCTAssertEqual([0.5, 2, 9].map { DemoToolReport.rasterScale($0) }, [1, 2, 3])
        XCTAssertNil(DemoToolReport.rasterScale(.nan))
        XCTAssertNil(DemoToolReport.rasterScale(nil))
    }

    func testPropertiesHideSecrets() throws {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("""
        state password = ""
        VStack {
            Text("my hunter2").id("a").opacity(0.5)
            TextField("Password", text: $password).secure().id("b")
        }
        """))
        let frame = CGRect(x: 1, y: 2.5, width: 30, height: 4)
        let text = try element("a", in: runtime)
        let lines = DemoToolReport.properties(text, frame: frame, layers: 3, redactor: plain).components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "text #a  ·  node #\(text.node)")
        XCTAssertEqual(lines[1], "frame         1.0, 2.5 · 30.0 × 4.0")
        XCTAssertEqual(lines[2], "text          my hunter2")
        XCTAssertEqual(lines[4], "opacity       0.5    disabled false")
        XCTAssertEqual(lines[5], "layers        3")
        XCTAssertFalse(DemoToolReport.properties(text, frame: frame, layers: 3, redactor: LoomRedactor(slots: [], secrets: ["hunter2"])).contains("hunter2"))
        let field = DemoToolReport.properties(try element("b", in: runtime), frame: frame, layers: 1, redactor: plain)
        XCTAssertTrue(field.contains("text          " + LoomRuntime.redacted))
    }

    func testPresentationNamesTheDefaults() {
        XCTAssertEqual(DemoToolReport.presentation(locale: nil, isRTL: false, scale: nil, keys: false, bounds: true, performance: false),
                       "Locale  system   ·   Direction  LTR   ·   Raster  display\nLocalization keys  off   ·   Bounds  on   ·   Performance  off")
        XCTAssertTrue(DemoToolReport.presentation(locale: "ar", isRTL: true, scale: 2, keys: true, bounds: false, performance: false)
            .hasPrefix("Locale  ar   ·   Direction  RTL   ·   Raster  2×\n"))
    }

    func testTheStoreIsSortedAndLimited() {
        XCTAssertEqual(DemoToolReport.store([:]), "No stored keys")
        XCTAssertEqual(DemoToolReport.store(["b": .int(2), "a": .string("x")]), "a  =  \"x\"\nb  =  2")
        let many = Dictionary(uniqueKeysWithValues: (0..<201).map { ("key\(1000 + $0)", Value.string(String(repeating: "x", count: 500))) })
        let rows = DemoToolReport.store(many).components(separatedBy: "\n")
        XCTAssertEqual(rows.count, 200)
        XCTAssertEqual(rows.last?.count, "key1199  =  ".count + 280)
    }

    func testSourcesShowTheirLimitArgumentsAndValue() {
        let sources: [DemoToolReport.Source] = [("time.tick", "now", [.int(10)], .int(5), true), ("peers.get", "peer", [], .null, false)]
        let report = DemoToolReport.sources(sources, signature: { $0 == "peers.get" ? "peers.get(id)" : nil }, limit: { $0 == "peers.get" ? "Once a second" : nil })
        XCTAssertEqual(report, """
        time.tick → now  [connected]
          Effective interval 33 ms · 33 ms floor
          args (10) · last 5

        peers.get(id) → peer  [inactive]
          Once a second
          args () · last nil
        """)
        XCTAssertEqual(DemoToolReport.sources([], signature: { _ in nil }, limit: { _ in nil }), "No source subscriptions in this document")
        XCTAssertEqual(DemoToolReport.sourceLimit("time.now", arguments: []), "Effective interval 1000 ms · 33 ms floor")
        XCTAssertEqual(DemoToolReport.sourceLimit("time.frame", arguments: [.int(30)]), "Maximum 30 fps (0 uses display rate)")
        XCTAssertEqual(DemoToolReport.sourceLimit("peers.get", arguments: []), "Rate limit is defined by the host")
    }

    func testTasksListTimersBeforeAwaits() {
        XCTAssertEqual(DemoToolReport.tasks(timers: [("t1", .every, "poll"), ("t2", nil, nil)], awaits: [(7, true, false), (8, false, true)]), [
            "2 scheduled timers · 2 pending awaits", "timer  every  poll  t1", "timer  scheduled    t2", "await #7  exclusive  ", "await #8  shared  with timeout",
        ].joined(separator: "\n"))
    }

    func testReplayDiagnosticsAndPerformanceText() {
        XCTAssertEqual(DemoToolReport.replay([.tap("a"), .key("tab")], recording: true), "Recording  ·  2 steps\ntap(\"a\")\nkey(\"tab\")")
        XCTAssertEqual(DemoToolReport.diagnostics([]), "No compiler diagnostics")
        XCTAssertEqual(DemoToolReport.diagnostics([("one", false), ("two", true)]), "1. one\n\n2. two\n   Quick fix available")
        XCTAssertEqual(DemoToolReport.performance(frameMs: 16.66, updateMs: 1.234, instructions: 2_500_000, layers: 40), " 16.7 ms frame · 1.23 ms update · 2.50 M insn/sample · 40 layers ")
        XCTAssertEqual(DemoToolReport.performance(frameMs: nil, updateMs: 0, instructions: nil, layers: 0), " 0.00 ms update · — insn/sample · 0 layers ")
        XCTAssertEqual(DemoToolReport.agentTool("Taps.", parameters: [("id", "string", "What"), ("count", "int", "Times")], required: ["id"]),
                       "Taps.\n\nid  string (required)\n  What\ncount  int\n  Times")
    }

    private final class Node {
        let label: String
        var children: [Any]
        init(_ label: String, _ children: [Any] = []) { (self.label, self.children) = (label, children) }
    }

    private func outline(_ nodes: [Any], redactor: LoomRedactor? = nil) -> [String] {
        DemoAccessibilityRow.outline(nodes, redactor: redactor ?? plain) { node in
            (node as? Node).map { node in
                DemoAccessibilityRow(id: ObjectIdentifier(node), role: node.label == "last" ? nil : "AXGroup", label: node.label, value: nil, help: node.label == "last" ? "Help" : nil,
                                     frame: CGRect(x: 1, y: 2, width: 3, height: 4)) { node.children }
            }
        }.components(separatedBy: "\n")
    }

    func testTheAccessibilityOutlineShowsEveryNodeOnce() {
        let last = Node("last"), first = Node("first", [last, "not a node"])
        last.children = [first]
        XCTAssertEqual(outline([first, last]), ["AXGroup  first    [1,2 3×4]", "  AXUnknown  last    [1,2 3×4]  Help"])
        XCTAssertEqual(outline([]), ["No accessible elements"])
        XCTAssertEqual(outline([Node("hunter2")], redactor: LoomRedactor(slots: [], secrets: ["hunter2"])), ["AXGroup  \(LoomRuntime.redacted)    [1,2 3×4]"])
    }

    func testTheAccessibilityOutlineHasLimits() {
        XCTAssertEqual(outline((0..<300).map { Node("\($0)") }).count, 250)
        XCTAssertEqual(outline([(0..<20).reduce(Node("end")) { child, index in Node("\(index)", [child]) }]).count, 12)
    }

    private func fix(_ message: String, _ source: String, at location: Int) -> String? {
        DemoQuickFix.replacement(for: message, in: NSString(string: source)) { location }.map { NSString(string: source).replacingCharacters(in: $0.0, with: $0.1) }
    }

    func testAQuickFixReplacesTheNamedWord() {
        XCTAssertEqual(fix("padding after a fixed .frame does nothing", "Text(\"é\").padding(2)", at: 9), "Text(\"é\").margin(2)")
        XCTAssertEqual(fix("unknown view Txt", "Txt(\"a\")", at: 0), "Text(\"a\")")
        XCTAssertEqual(fix("unknown modifier .opacty", "Rect().opacty(1)", at: 6), "Rect().opacity(1)")
    }

    func testAQuickFixNeedsTheSameWordAndOneCandidate() {
        XCTAssertNil(fix("unknown view Txt", "Rect()", at: 0))
        XCTAssertNil(fix("unknown view Txt", "Tx", at: 0))
        XCTAssertNil(fix("unknown view Zzzzzz", "Zzzzzz()", at: 0))
        XCTAssertNil(DemoQuickFix.replacement(for: "other", in: NSString(string: "Text"), location: { XCTFail("The place is not needed"); return 0 }))
        XCTAssertTrue(DemoQuickFix.isOneEditApart("abc", "abd"))
        XCTAssertTrue(DemoQuickFix.isOneEditApart("abc", "abxc"))
        XCTAssertFalse(DemoQuickFix.isOneEditApart("abc", "abc"))
        XCTAssertFalse(DemoQuickFix.isOneEditApart("abc", "bca"))
        XCTAssertFalse(DemoQuickFix.isOneEditApart("abc", "abcde"))
    }

    func testAPressedKeyKeepsItsModifiersInOrder() {
        func code(_ key: UInt16, _ held: Bool) -> String? { DemoReplayLog.Step.pressed(key, shift: held, command: held, control: held, option: held)?.code }
        XCTAssertEqual(code(48, false), "key(\"tab\")")
        XCTAssertEqual(code(123, true), "key(\"shift+cmd+ctrl+option+left\")")
        XCTAssertNil(code(0, true))
    }

    func testOnlyNamedViewsThatScrollAreRecorded() throws {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("""
        VStack {
            ScrollView { Text("a") }.id("v")
            ScrollView(.horizontal) { Text("b") }.id("h")
            Text("c").id("t")
        }
        """))
        XCTAssertTrue(DemoReplayLog.recordsScrolling(try element("v", in: runtime)))
        XCTAssertFalse(DemoReplayLog.recordsScrolling(try element("t", in: runtime)))
        let strip = try element("h", in: runtime)
        XCTAssertFalse(DemoReplayLog.recordsScrolling(strip))
        strip.contentSize = CGSize(width: strip.frame.width + 1, height: 20)
        XCTAssertTrue(DemoReplayLog.recordsScrolling(strip))
    }
}
