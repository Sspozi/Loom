import LoomCompiler
import LoomCore
import XCTest

final class LayoutSessionTests: XCTestCase {
    func testDocumentStateAndViewportDriveTheLiveTree() throws {
        let document = try LoomCompiler.compile("""
        state title = ""
        VStack(spacing: 4) {
            Text(title).font(size: 18)
            Image("avatar")
            Text(spans: [["text": "Hi "], ["text": "👋", "weight": "bold"]])
            Text("**link** [here](open)").markdown()
        }
        """)
        let session = LoomLayoutSession(document: document, state: ["title": .string("One")], measurer: FixedMeasurer())
        let root = session.layout(in: CGSize(width: 240, height: 200))
        let children = root.layoutChildren
        XCTAssertEqual(children.count, 4)
        let title = try XCTUnwrap(children.first)
        XCTAssertEqual(title.textRuns.string, "One")
        XCTAssertEqual(title.effectiveFont.size, 18)
        XCTAssertEqual(title.frame.size, CGSize(width: 21, height: 16))
        let image = try XCTUnwrap(children.first { $0.kind == .image })
        XCTAssertEqual(image.style.image, "avatar")
        XCTAssertEqual(image.frame.minY, title.frame.maxY + 4)
        XCTAssertEqual(image.frame.size, CGSize(width: 20, height: 20))
        let rich = try XCTUnwrap(children.first { $0.textRuns.string == "Hi 👋" })
        XCTAssertEqual(rich.textRuns.rich.runs.last?.weight, "bold")
        XCTAssertEqual(rich.textRuns.rich.runs.last?.range, NSRange(location: 3, length: 2))
        XCTAssertEqual(children.last?.textRuns.string, "link here")
        XCTAssertEqual(children.last?.textRuns.rich.links.first?.target, "open")

        session.runtime.set("title", .string("Changed"))
        let resized = session.layout(in: CGSize(width: 180, height: 300))
        XCTAssertTrue(root === resized)
        XCTAssertEqual(resized.frame.size, CGSize(width: 180, height: 300))
        XCTAssertEqual(title.textRuns.string, "Changed")
        XCTAssertEqual(title.frame.width, 49)
    }

    func testHostMeasuresDocumentExpressionsBeforeInitialLayout() throws {
        final class Host: TextMeasurer, LoomSpanTextLayout {
            func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
            func imageSize(_ element: Element) -> CGSize { .zero }
            func loomSpanTextSize(_ spans: Value, style: Style, maxWidth: CGFloat, lineLimit: Int?) -> (size: CGSize, lines: Int)? {
                XCTAssertEqual(LoomSpans.plainText(spans), "ab")
                XCTAssertEqual(style.font.size, 17)
                XCTAssertEqual(maxWidth, 81)
                XCTAssertEqual(lineLimit, 2)
                return (CGSize(width: 15.5, height: 24), 1)
            }
        }
        let doc = try LoomCompiler.compile("""
        import text
        VStack {
            Text(str(text.measure("ab", 17, 81, 2)[0]))
            Text(str(text.size([["text": "ab"]], ["size": 17], 81, 2)[0]))
            Text(str(text.measure("", 17)[2]))
        }
        """, libraries: .standard)
        let session = LoomLayoutSession(document: doc, measurer: Host())
        let root = session.layout(in: CGSize(width: 200, height: 80))
        XCTAssertEqual(root.layoutChildren.map { $0.style.text }, ["16", "15.5", "0"])
    }

    private static let chat = """
    state messages = []
    ScrollView { List(spacing: 2) { for m in messages key m.id { Text(m.text).id(str(m.id)) } } }.id("chat")
    """

    private static func messages(_ count: Int) -> [Value] {
        (0..<count).map { .record(LoomRecord(["id": .int($0), "text": .string(String(repeating: "word ", count: 1 + $0 * 7 % 23))])) }
    }

    private func makeSession(_ source: String, _ state: [String: Value], visibleRowsOnly: Bool = true) throws -> LoomLayoutSession {
        LoomLayoutSession(document: try LoomCompiler.compile(source), state: state, measurer: FixedMeasurer(), visibleRowsOnly: visibleRowsOnly)
    }

    private func first(_ kind: NodeKind, _ root: Element) throws -> Element {
        var found = root.kind == kind ? root : nil
        root.forEachDescendant { if found == nil, $0.kind == kind { found = $0 } }
        return try XCTUnwrap(found)
    }

    private func visibleRows(_ scroll: Element) -> [String: CGRect] {
        var rows: [String: CGRect] = [:]
        scroll.forEachDescendant { text in
            guard text.kind == .text, let list = text.layoutParent else { return }
            let frame = text.frame.offsetBy(dx: list.frame.minX - scroll.scrollOffset.x, dy: list.frame.minY - scroll.scrollOffset.y)
            if frame.intersects(CGRect(origin: .zero, size: scroll.frame.size)) { rows[text.style.id] = frame }
        }
        return rows
    }

    func testVisibleRowsMatchAFullLayoutWhileScrollingDown() throws {
        let state: [String: Value] = ["messages": .list(Self.messages(2_000))]
        let size = CGSize(width: 200, height: 400)
        let lazy = try makeSession(Self.chat, state), full = try makeSession(Self.chat, state, visibleRowsOnly: false)
        let lazyScroll = try first(.scroll, lazy.layout(in: size)), fullScroll = try first(.scroll, full.layout(in: size))
        for step in 0..<120 {
            lazyScroll.scrollOffset.y = CGFloat(step) * 90
            fullScroll.scrollOffset.y = CGFloat(step) * 90
            _ = lazy.layout(in: size)
            _ = full.layout(in: size)
            let expected = visibleRows(fullScroll)
            XCTAssertFalse(expected.isEmpty)
            XCTAssertEqual(visibleRows(lazyScroll), expected, "step \(step)")
            let rows = try XCTUnwrap(lazy.runtime.lazyForEaches.first)
            XCTAssertLessThan(rows.children.count, 120)
            let order = rows.children.compactMap { $0.locals.last?.asInt }
            XCTAssertEqual(order, order.sorted())
        }
    }

    func testRowsStayInPlaceWhenRowsAboveAreMeasured() throws {
        let size = CGSize(width: 200, height: 400)
        let session = try makeSession(Self.chat, ["messages": .list(Self.messages(2_000))])
        let scroll = try first(.scroll, session.layout(in: size))
        scroll.scrollOffset.y = 20_000
        _ = session.layout(in: size)
        for step in 0..<20 {
            let before = visibleRows(scroll)
            scroll.scrollOffset.y -= 70
            _ = session.layout(in: size)
            let after = visibleRows(scroll)
            let shared = before.keys.filter { after[$0] != nil }
            XCTAssertFalse(shared.isEmpty)
            for id in shared { XCTAssertEqual(try XCTUnwrap(after[id]).minY, try XCTUnwrap(before[id]).minY + 70, accuracy: 0.01, "step \(step), row \(id)") }
        }
    }

    func testBottomAnchoredListOpensAndStaysAtTheEnd() throws {
        let size = CGSize(width: 200, height: 400)
        let session = try makeSession(Self.chat.replacingOccurrences(of: "ScrollView {", with: "ScrollView(anchor: .bottom) {"), ["messages": .list(Self.messages(3_000))])
        let scroll = try first(.scroll, session.layout(in: size))
        XCTAssertEqual(try XCTUnwrap(visibleRows(scroll)["2999"]).maxY, 400, accuracy: 0.01)
        session.runtime.set("messages", .list(Self.messages(3_005)))
        _ = session.layout(in: size)
        XCTAssertEqual(try XCTUnwrap(visibleRows(scroll)["3004"]).maxY, 400, accuracy: 0.01)
        XCTAssertLessThan(try XCTUnwrap(session.runtime.lazyForEaches.first).children.count, 120)
    }

    func testKeptElementsOutliveTheirVisibility() throws {
        let size = CGSize(width: 200, height: 400)
        let session = try makeSession(Self.chat, ["messages": .list(Self.messages(2_000))])
        let scroll = try first(.scroll, session.layout(in: size))
        let kept = try first(.text, scroll)
        weak var dropped = try XCTUnwrap(session.runtime.lazyForEaches.first).children[1]
        session.keptElements = [kept]
        scroll.scrollOffset.y = 30_000
        for _ in 0..<3 { _ = session.layout(in: size) }
        XCTAssertNotNil(kept.parent)
        XCTAssertNotEqual(dropped?.locals.last, .int(1))
        session.keptElements = []
        for _ in 0..<3 { _ = session.layout(in: size) }
        XCTAssertNil(session.runtime.lazyForEaches.first?.lazyRows?[0])
        session.runtime.set("messages", .list([]))
        _ = session.layout(in: size)
        XCTAssertNil(dropped)
    }

    func testVisibleGridCellsMatchAFullLayout() throws {
        let source = """
        state photos = []
        ScrollView { LazyGrid(columns: 4, spacing: 3) { for p in photos key p.id { Rect().id(str(p.id)).frame(width: "100%").aspect(1) } } }
        """
        let state: [String: Value] = ["photos": .list((0..<4_000).map { .record(LoomRecord(["id": .int($0)])) })]
        let size = CGSize(width: 409, height: 500)
        let lazy = try makeSession(source, state), full = try makeSession(source, state, visibleRowsOnly: false)
        let lazyScroll = try first(.scroll, lazy.layout(in: size)), fullScroll = try first(.scroll, full.layout(in: size))
        func cells(_ scroll: Element) -> [String: CGRect] {
            var found: [String: CGRect] = [:]
            scroll.forEachDescendant { cell in
                guard cell.kind == .rect else { return }
                let frame = cell.frame.offsetBy(dx: 0, dy: -scroll.scrollOffset.y)
                if frame.intersects(CGRect(origin: .zero, size: size)) { found[cell.style.id] = frame }
            }
            return found
        }
        for offset in [0, 700, 20_000, 19_500, 90_000] as [CGFloat] {
            lazyScroll.scrollOffset.y = offset
            fullScroll.scrollOffset.y = offset
            _ = lazy.layout(in: size)
            _ = full.layout(in: size)
            XCTAssertEqual(lazyScroll.contentSize, fullScroll.contentSize)
            XCTAssertFalse(cells(fullScroll).isEmpty)
            XCTAssertEqual(cells(lazyScroll), cells(fullScroll), "offset \(offset)")
            XCTAssertLessThan(try XCTUnwrap(lazy.runtime.lazyForEaches.first).children.count, 120)
        }
    }

    func testGridWithAStaticCellBuildsEveryLoopCell() throws {
        let source = """
        ScrollView { LazyGrid(columns: 4, spacing: 3, cellHeight: 40) { Text("first"); for i in range(90) key i { Text("cell") } } }
        """
        let size = CGSize(width: 400, height: 200)
        let lazy = try makeSession(source, [:]).layout(in: size), full = try makeSession(source, [:], visibleRowsOnly: false).layout(in: size)
        func frames(_ root: Element) -> [CGRect] {
            var found: [CGRect] = []
            root.forEachDescendant { if $0.kind == .text { found.append($0.frame) } }
            return found
        }
        XCTAssertEqual(frames(full).count, 91)
        XCTAssertEqual(frames(lazy), frames(full))
    }

    func testTranslatedListBuildsTheRowsInView() throws {
        let source = """
        state shift = 0
        List(spacing: 0) { for i in range(500) key i { Text("row").id(str(i)) } }.offset(y: shift)
        """
        let session = try makeSession(source, ["shift": .int(-3_200)])
        let root = session.layout(in: CGSize(width: 200, height: 400))
        var built = Set<String>()
        root.forEachDescendant { if $0.kind == .text { built.insert($0.style.id) } }
        XCTAssertTrue(built.isSuperset(of: (200..<225).map(String.init)))
        XCTAssertFalse(built.contains("499"))
    }

    func testHiddenListBuildsNoRowsWhileItsScrollMoves() throws {
        let source = """
        state shut = false
        state messages = []
        ScrollView { VStack(spacing: 0) {
            List(spacing: 0) { for m in messages key m.id { Text(m.text) } }.hidden(shut)
            Rect().frame(width: 10, height: 9000)
        } }
        """
        let size = CGSize(width: 200, height: 400)
        let session = try makeSession(source, ["messages": .list(Self.messages(1_000))])
        let scroll = try first(.scroll, session.layout(in: size))
        session.runtime.set("shut", .bool(true))
        _ = session.layout(in: size)
        let generation = session.rowGeneration
        scroll.scrollOffset.y = 6_000
        _ = session.layout(in: size)
        XCTAssertEqual(session.rowGeneration, generation)
    }

    func testRowsAddedInSeparateUpdatesWhileHiddenDoNotOverlap() throws {
        let source = """
        state items = [3, 4, 5]
        state shown = true
        ScrollView { VStack(spacing: 0) {
            VStack(spacing: 0) { List(spacing: 0) { for i in items key i { Rect().frame(height: 20) } } }.hidden(!shown)
            Rect().frame(height: 5)
        } }
        """
        let size = CGSize(width: 100, height: 300)
        for (earlier, later) in [([2, 3, 4, 5], [1, 2, 3, 4, 5]), ([3, 4, 5, 6], [2, 3, 4, 5, 6])] {
            let session = try makeSession(source, [:])
            let scroll = try first(.scroll, session.layout(in: size))
            let rows = try XCTUnwrap(session.runtime.lazyForEaches.first)
            session.runtime.set("shown", .bool(false))
            _ = session.layout(in: size)
            for items in [earlier, later] {
                session.runtime.set("items", .list(items.map { .int($0) }))
                _ = session.layout(in: size)
            }
            session.runtime.set("shown", .bool(true))
            _ = session.layout(in: size)
            let tops = (rows.lazyRows ?? []).compactMap { $0?.layoutChildren.first?.frame.minY }
            XCTAssertEqual(tops, [0, 20, 40, 60, 80])
            XCTAssertEqual(scroll.contentSize.height, 105)
        }
    }

    func testRevealedItemIsBuiltInsideANewRow() throws {
        let source = """
        ScrollView { List(spacing: 0) { for r in range(40) key r {
            ScrollView(.horizontal, reveal: "item 300") { List(.horizontal, spacing: 0) { for i in range(500) key i { Text("item").id("item \\(i)") } } }.frame(height: 20)
        } } }
        """
        let session = try makeSession(source, [:])
        let strip = try first(.hscroll, session.layout(in: CGSize(width: 200, height: 400)))
        XCTAssertGreaterThan(strip.scrollOffset.x, 0)
        let shown = visibleRows(strip)
        XCTAssertNotNil(shown["item 300"])
    }

    func testAllRowsOfAMatchingListAreBuiltOnRequest() throws {
        let source = """
        state value = ""
        ScrollView { List(spacing: 0) { for i in range(400) key i { if i == 300 { TextField(text: $value) } else { Text("row") } } } }
        """
        let session = try makeSession(source, [:])
        _ = session.layout(in: CGSize(width: 200, height: 400))
        let rows = try XCTUnwrap(session.runtime.lazyForEaches.first)
        session.realizeAllRows(containing: [.slider])
        XCTAssertLessThan(rows.children.count, 120)
        session.realizeAllRows(containing: [.textField])
        XCTAssertEqual(rows.children.compactMap { $0.locals.last?.asInt }, Array(0..<400))
    }

    func testScrolledStripKeepsItsPositionOutOfView() throws {
        let source = """
        ScrollView { List(spacing: 0) { for r in range(400) key r {
            ScrollView(.horizontal) { List(.horizontal, spacing: 0) { for i in range(100) key i { Text("item") } } }.frame(height: 20)
        } } }
        """
        let size = CGSize(width: 200, height: 400)
        let session = try makeSession(source, [:])
        let scroll = try first(.scroll, session.layout(in: size)), strip = try first(.hscroll, scroll)
        strip.scrollOffset.x = 700
        for offset in [5_000, 5_000, 0] as [CGFloat] {
            scroll.scrollOffset.y = offset
            _ = session.layout(in: size)
        }
        XCTAssertTrue(try first(.hscroll, scroll) === strip)
        XCTAssertEqual(strip.scrollOffset.x, 700)
        XCTAssertLessThan(try XCTUnwrap(session.runtime.lazyForEaches.first).children.count, 90)
    }

    func testListAboveTheViewBuildsNoRows() throws {
        let source = """
        ScrollView { VStack(spacing: 0) {
            List(spacing: 0) { for i in range(300) key i { Text("row") } }
            Rect().frame(width: 10, height: 9000)
        } }
        """
        let size = CGSize(width: 200, height: 400)
        let session = try makeSession(source, [:])
        let scroll = try first(.scroll, session.layout(in: size))
        scroll.scrollOffset.y = 9_000
        _ = session.layout(in: size)
        XCTAssertEqual(session.runtime.lazyForEaches.first?.children.count, 0)
    }

    func testStripTakesItsHeightFromTheBuiltItems() throws {
        let source = """
        ScrollView { VStack(spacing: 0) {
            ScrollView(.horizontal) { List(.horizontal, spacing: 0) { for i in range(300) key i { Text("item") } } }
            Text("below")
        } }
        """
        let session = try makeSession(source, [:])
        let strip = try first(.hscroll, session.layout(in: CGSize(width: 200, height: 400)))
        XCTAssertEqual(strip.frame.height, 16)
        strip.scrollOffset.x = 3_000
        _ = session.layout(in: CGSize(width: 200, height: 400))
        XCTAssertEqual(strip.frame.height, 16)
    }

    func testContentBelowAListStaysInPlaceWhenItsLastRowsAreMeasured() throws {
        let source = """
        ScrollView { VStack(spacing: 0) {
            List(spacing: 0) { for i in range(100) key i { Rect().frame(width: 10, height: i > 97 ? 300 : 20) } }
            Text("footer").id("footer")
            Rect().frame(width: 10, height: 5000)
        } }
        """
        let size = CGSize(width: 200, height: 400)
        let session = try makeSession(source, [:])
        let scroll = try first(.scroll, session.layout(in: size))
        var footer: Element?
        scroll.forEachDescendant { if $0.style.id == "footer" { footer = $0 } }
        let label = try XCTUnwrap(footer)
        scroll.scrollOffset.y = label.frame.minY
        _ = session.layout(in: size)
        XCTAssertEqual(scroll.scrollOffset.y, label.frame.minY, accuracy: 0.01)
        XCTAssertGreaterThan(label.frame.minY, 2_200)
    }

    func testRightToLeftStripKeepsItsLeadingOffsetWhenResized() throws {
        let session = try makeSession("""
        ScrollView(.horizontal) {
            for i in range(10) key i { Rect().frame(width: 100, height: 20) }
        }
        """, [:])
        session.engine.rightToLeft = true
        session.engine.visibleResizeOnly = true
        let strip = try first(.hscroll, session.layout(in: CGSize(width: 400, height: 100)))
        XCTAssertEqual(strip.scrollOffset.x, 600)
        _ = session.layout(in: CGSize(width: 300, height: 100))
        XCTAssertEqual(strip.scrollOffset.x, 700)
        strip.scrollOffset.x -= 80
        _ = session.layout(in: CGSize(width: 500, height: 100))
        XCTAssertEqual(strip.scrollOffset.x, 420)
        _ = session.layout(in: CGSize(width: 1100, height: 100))
        XCTAssertEqual(strip.scrollOffset.x, 0)
        _ = session.layout(in: CGSize(width: 300, height: 100))
        XCTAssertEqual(strip.scrollOffset.x, 700)
    }

    func testAViewThatTurnsInPlaceMarksTheViewsAroundIt() throws {
        let session = try makeSession("""
        state turned = false
        state shown = true
        ZStack {
            ZStack { if shown { Rect().frame(width: 50, height: 40).offset(x: 70) } }.layoutDirection(turned ? .leftToRight : .rightToLeft)
        }
        """, [:])
        session.engine.rightToLeft = true
        let size = CGSize(width: 200, height: 100), root = session.layout(in: size), rect = try first(.rect, root), frame = rect.frame
        root.touched = false
        root.forEachDescendant { $0.touched = false }
        session.runtime.set("turned", .bool(true))
        _ = session.layout(in: size)
        XCTAssertEqual(rect.frame, frame)
        XCTAssertEqual(rect.style.offsetX, 70)
        var node: Element? = rect
        while let e = node {
            XCTAssertTrue(e.touched, "\(e.kind)")
            node = e.parent
        }
    }

    func testUntouchedRightToLeftStripsAreReleased() throws {
        let source = """
        ScrollView { List(spacing: 0) { for r in range(600) key r {
            ScrollView(.horizontal) { List(.horizontal, spacing: 0) { for i in range(60) key i { Text("item") } } }.frame(height: 20)
        } } }
        """
        let size = CGSize(width: 200, height: 400)
        let session = try makeSession(source, [:])
        session.engine.rightToLeft = true
        let scroll = try first(.scroll, session.layout(in: size))
        for step in 1..<40 {
            scroll.scrollOffset.y = CGFloat(step) * 200
            _ = session.layout(in: size)
        }
        let feed = try XCTUnwrap(session.runtime.lazyForEaches.first { $0.layoutParentKind == .list })
        XCTAssertLessThan(feed.children.count, 120)
    }

    func testRevealedStripKeepsTheStartItWasScrolledBackTo() throws {
        let source = """
        ScrollView { List(spacing: 0) { for r in range(600) key r {
            ScrollView(.horizontal, reveal: "item 40") { List(.horizontal, spacing: 0) { for i in range(60) key i { Text("item").id("item \\(i)") } } }.frame(height: 20)
        } } }
        """
        let size = CGSize(width: 200, height: 400)
        let session = try makeSession(source, [:])
        session.engine.rightToLeft = true
        let scroll = try first(.scroll, session.layout(in: size))
        let strip = try first(.hscroll, scroll)
        let start = strip.contentSize.width - strip.frame.width
        strip.scrollOffset.x = start
        for y in [6_000, 0] as [CGFloat] {
            scroll.scrollOffset.y = y
            _ = session.layout(in: size)
        }
        XCTAssertEqual(try first(.hscroll, scroll).scrollOffset.x, start, accuracy: 0.01)
    }

    func testScrollingUpFromTheBottomIsNotUndoneWhenRowsAboveAreMeasured() throws {
        let source = """
        ScrollView(anchor: .bottom) { List(spacing: 0) { for i in range(600) key i { Rect().frame(width: 10, height: i > 560 ? 90 : 20) } } }
        """
        let size = CGSize(width: 200, height: 400)
        let session = try makeSession(source, [:])
        let scroll = try first(.scroll, session.layout(in: size))
        _ = session.layout(in: size)
        for distance in stride(from: 40, through: 4_000, by: 40) as StrideThrough<CGFloat> {
            scroll.scrollOffset.y -= 40
            scroll.sticksToBottom = false
            _ = session.layout(in: size)
            _ = session.layout(in: size)
            XCTAssertFalse(scroll.sticksToBottom)
            XCTAssertEqual(scroll.maxScrollOffset - scroll.scrollOffset.y, distance, accuracy: 0.5)
        }
    }

    func testScrollingUpFromTheBottomIsKeptOverRowsShorterThanTheEstimate() throws {
        let source = """
        ScrollView(anchor: .bottom) { List(spacing: 0) { for i in range(600) key i { Rect().frame(width: 10, height: i > 597 || i == 0 ? 300 : i % 3 == 0 ? 12 : 90) } } }
        """
        let size = CGSize(width: 200, height: 400)
        let session = try makeSession(source, [:])
        let full = try makeSession(source, [:], visibleRowsOnly: false)
        let scroll = try first(.scroll, session.layout(in: size))
        let expected = try first(.scroll, full.layout(in: size))
        for _ in 0..<12 {
            for each in [scroll, expected] {
                each.scrollOffset.y -= 37.5
                each.sticksToBottom = false
            }
            _ = session.layout(in: size)
            _ = full.layout(in: size)
            XCTAssertFalse(scroll.sticksToBottom)
            XCTAssertEqual(scroll.maxScrollOffset - scroll.scrollOffset.y, expected.maxScrollOffset - expected.scrollOffset.y, accuracy: 0.5)
        }
    }

    func testContentAppearingAboveAListPushesItDown() throws {
        let source = """
        state banner = false
        ScrollView { VStack(spacing: 0) {
            if banner { Rect().frame(width: 10, height: 80) }
            List(spacing: 0) { for i in range(300) key i { Rect().frame(width: 10, height: 20) } }
        } }
        """
        let size = CGSize(width: 200, height: 400)
        let session = try makeSession(source, [:])
        let scroll = try first(.scroll, session.layout(in: size))
        _ = session.layout(in: size)
        session.runtime.set("banner", .bool(true))
        _ = session.layout(in: size)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }

    func testRowsStayInOrderWhenOneChangesAfterAResize() throws {
        let row = "Text(i % 2 == 0 ? status : \"See you tomorrow and bring the slides from the long meeting please\").id(str(i))"
        for list in ["List { for i in range(6) key i { \(row) } }",
                     "List { Text(\"Today\"); for i in range(6) key i { \(row) } }"] {
            for content in ["ScrollView { \(list) }.grow()", "ScrollView { VStack { \(list) } }"] {
                let document = try LoomCompiler.compile("state status = \"online\"\nVStack(spacing: 0) { Text(status); \(content) }")
                for (first, last) in [(240, 600), (600, 240)] {
                    let session = LoomLayoutSession(document: document, measurer: FixedMeasurer(), visibleRowsOnly: true)
                    _ = session.layout(in: CGSize(width: first, height: 400))
                    _ = session.layout(in: CGSize(width: last, height: 400))
                    for status in ["offline", "away"] {
                        session.runtime.set("status", .string(status))
                        let root = session.layout(in: CGSize(width: last, height: 400))
                        var rows: [CGRect] = []
                        root.forEachDescendant { if Int($0.style.id) != nil { rows.append($0.frame) } }
                        XCTAssertEqual(rows.count, 6)
                        for (above, below) in zip(rows, rows.dropFirst()) {
                            XCTAssertEqual(below.minY, above.maxY, "\(content) from \(first) to \(last), \(status)")
                        }
                    }
                }
            }
        }
    }

    func testUpdatingReleasedRowsKeepsAScrolledPosition() throws {
        for container in ["ScrollView(anchor: .bottom)", "ScrollView"] {
            try checkUpdatingReleasedRows(container, appended: 0)
            try checkUpdatingReleasedRows(container, appended: 1)
        }
    }

    private func checkUpdatingReleasedRows(_ container: String, appended: Int) throws {
        let source = """
        state items = []
        \(container) { List(spacing: 0) { for item in items key item.id { VStack { Text(item.title).frame(width: 10, height: item.height) } } } }
        """
        func items(_ count: Int, _ title: String) -> [Value] {
            (0..<count).map { .record(["id": .int($0), "title": .string(title), "height": .int((200..<285).contains($0) ? 90 : 30)]) }
        }
        let size = CGSize(width: 200, height: 400)
        let session = try makeSession(source, ["items": .list(items(300, "a"))])
        let scroll = try first(.scroll, session.layout(in: size))
        let rows = try XCTUnwrap(session.runtime.lazyForEaches.first)
        for distance in [0, 0, 0, 250, 500, 750, 1_000, 750, 500, 250, 37.5, 37.5] as [CGFloat] {
            scroll.scrollOffset.y = scroll.maxScrollOffset - distance
            scroll.sticksToBottom = false
            _ = session.layout(in: size)
        }
        XCTAssertNil(rows.lazyRows?[274])
        let extent = scroll.maxScrollOffset
        if appended == 0 {
            let changes = (0..<40).map { LoomListOp.patch(key: .int(299 - $0), fields: ["title": .string("b")], at: 299 - $0) }
            XCTAssertTrue(session.runtime.applyListOps("items", changes))
        } else {
            session.runtime.set("items", .list(items(300 + appended, "b")))
        }
        _ = session.layout(in: size)
        XCTAssertLessThan(scroll.maxScrollOffset, extent - 100)
        XCTAssertFalse(scroll.sticksToBottom)
        XCTAssertEqual(scroll.maxScrollOffset - scroll.scrollOffset.y, 37.5 + CGFloat(appended) * 30, accuracy: 0.5)
    }

    func testVisibleRowsStayInPlaceWhenOtherRowsChange() throws {
        let changes: [(String, ([Value]) -> [Value])] = [
            ("insert above", { Self.messages(3_100).suffix(100) + $0 }),
            ("remove above", { Array($0.dropFirst(120)) }),
            ("move from below to the top", { Array($0[1_500..<1_510] + $0[..<1_500] + $0[1_510...]) }),
            ("move from above to the bottom", { Array($0.dropFirst(50) + $0.prefix(50)) }),
            ("append", { $0 + Self.messages(3_100).suffix(100) }),
        ]
        for container in ["ScrollView", "ScrollView(anchor: .bottom)"] {
            for (name, change) in changes {
                let messages = Self.messages(2_000)
                let (session, scroll) = try scrolledChat(container, messages)
                let before = visibleRows(scroll)
                XCTAssertGreaterThan(before.count, 2)
                session.runtime.set("messages", .list(change(messages)))
                _ = session.layout(in: Self.chatSize)
                XCTAssertEqual(visibleRows(scroll).mapValues(\.minY), before.mapValues(\.minY), "\(container), \(name)")
            }
        }
    }

    func testNeighboursStayInPlaceWhenTheTopVisibleRowMovesOrGoes() throws {
        for keepsRow in [true, false] {
            let messages = Self.messages(2_000)
            let (session, scroll) = try scrolledChat("ScrollView", messages)
            let before = visibleRows(scroll)
            let top = try XCTUnwrap(before.min { $0.value.minY < $1.value.minY }?.key)
            let next = try XCTUnwrap(before.filter { $0.key != top }.min { $0.value.minY < $1.value.minY })
            var changed = messages
            let row = changed.remove(at: try XCTUnwrap(Int(top)))
            if keepsRow { changed.append(row) }
            session.runtime.set("messages", .list(changed))
            _ = session.layout(in: Self.chatSize)
            XCTAssertEqual(try XCTUnwrap(visibleRows(scroll)[next.key]).minY, next.value.minY, accuracy: 0.01)
        }
    }

    func testVisibleRowsStayInPlaceWhenAnEarlierListInTheScrollGrows() throws {
        let source = """
        state pinned = []
        state messages = []
        ScrollView { VStack(spacing: 0) {
            List(spacing: 0) { for m in pinned key m.id { Rect().frame(width: 10, height: 20) } }
            List(spacing: 2) { for m in messages key m.id { Text(m.text).id(str(m.id)) } }
        } }
        """
        let session = try makeSession(source, ["pinned": .list(Self.messages(3)), "messages": .list(Self.messages(500))])
        let scroll = try scrolled(session)
        let before = visibleRows(scroll)
        XCTAssertGreaterThan(before.count, 2)
        session.runtime.set("pinned", .list(Self.messages(8)))
        _ = session.layout(in: Self.chatSize)
        XCTAssertEqual(visibleRows(scroll).mapValues(\.minY), before.mapValues(\.minY))
    }

    func testNeighboursStayInPlaceWhenATallerRowReplacesTheTopVisibleRow() throws {
        try checkRowKeepsItsPlace("301", in: "ScrollView", at: 6_010) { $0[300] = Self.box(9_000, 100) }
    }

    func testNeighboursStayInPlaceWhenATallerRowReplacesEverythingAbove() throws {
        try checkRowKeepsItsPlace("302", in: "ScrollView", at: 6_010) { $0.replaceSubrange(0...301, with: [Self.box(9_000, 100)]) }
    }

    func testReplacingTheLastRowDoesNotPinAListScrolledOffTheBottom() throws {
        let scroll = try checkRowKeepsItsPlace("590", in: "ScrollView(anchor: .bottom)", at: 11_670, lastHeight: 100) { $0[599] = Self.box(9_000, 100) }
        XCTAssertFalse(scroll.sticksToBottom)
        XCTAssertEqual(scroll.scrollOffset.y, 11_670)
    }

    private static func box(_ id: Int, _ height: Int) -> Value { .record(["id": .int(id), "height": .int(height)]) }

    @discardableResult
    private func checkRowKeepsItsPlace(_ id: String, in container: String, at offset: CGFloat, lastHeight: Int = 20, _ change: (inout [Value]) -> Void) throws -> Element {
        let source = """
        state boxes = []
        \(container) { List(spacing: 0) { for b in boxes key b.id { Text("x").frame(width: 10, height: b.height).id(str(b.id)) } } }
        """
        var boxes = (0..<600).map { Self.box($0, $0 == 599 ? lastHeight : 20) }
        let session = try makeSession(source, ["boxes": .list(boxes)])
        let scroll = try scrolled(session, to: offset)
        XCTAssertEqual(scroll.scrollOffset.y, offset)
        let before = try XCTUnwrap(visibleRows(scroll)[id])
        change(&boxes)
        session.runtime.set("boxes", .list(boxes))
        _ = session.layout(in: Self.chatSize)
        XCTAssertEqual(try XCTUnwrap(visibleRows(scroll)[id]).minY, before.minY)
        return scroll
    }

    func testTranslatingAListMovesItsRows() throws {
        let source = """
        state shift = 0
        state messages = []
        ScrollView { List(spacing: 2) { for m in messages key m.id { Text(m.text).id(str(m.id)) } }.offset(y: shift) }
        """
        let session = try makeSession(source, ["messages": .list(Self.messages(500))])
        let scroll = try scrolled(session)
        let offset = scroll.scrollOffset.y, before = visibleRows(scroll)
        XCTAssertGreaterThan(before.count, 2)
        session.runtime.set("shift", .int(80))
        _ = session.layout(in: Self.chatSize)
        XCTAssertEqual(scroll.scrollOffset.y, offset)
        XCTAssertEqual(visibleRows(scroll).mapValues(\.minY), before.mapValues(\.minY))
    }

    func testNewRowsPushTheListDownAtItsTop() throws {
        let messages = Self.messages(200)
        let session = try makeSession(Self.chat, ["messages": .list(messages)])
        let scroll = try first(.scroll, session.layout(in: Self.chatSize))
        session.runtime.set("messages", .list(Self.messages(210).suffix(10) + messages))
        _ = session.layout(in: Self.chatSize)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        XCTAssertEqual(try XCTUnwrap(visibleRows(scroll)["200"]).minY, 0)
    }

    private static let chatSize = CGSize(width: 200, height: 400)

    private func scrolledChat(_ container: String, _ messages: [Value]) throws -> (LoomLayoutSession, Element) {
        let session = try makeSession(Self.chat.replacingOccurrences(of: "ScrollView", with: container), ["messages": .list(messages)])
        return (session, try scrolled(session, to: 20_000))
    }

    private func scrolled(_ session: LoomLayoutSession, to offset: CGFloat = 5_000) throws -> Element {
        let scroll = try first(.scroll, session.layout(in: Self.chatSize))
        scroll.scrollOffset.y = offset
        scroll.sticksToBottom = false
        for _ in 0..<2 { _ = session.layout(in: Self.chatSize) }
        return scroll
    }
}
