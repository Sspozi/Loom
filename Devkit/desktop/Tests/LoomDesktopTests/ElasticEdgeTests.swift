@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ElasticEdgeTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)
    private let point = CGPoint(x: 100, y: 50)
    private var now = 0.0
    private var usual = false

    override func setUp() {
        usual = Screen.endsScrollAtRest
        Screen.endsScrollAtRest = false
    }

    override func tearDown() { Screen.endsScrollAtRest = usual }

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        now = 0
        screen.clock.uptime = { [unowned self] in self.now }
        frame(screen, after: 0)
        return screen
    }

    private func frame(_ screen: Screen, after seconds: Double) {
        now += seconds
        screen.frame(size, scale: 1, time: now)
    }

    private func pull(_ screen: Screen, _ dy: Double, precise: Bool = true) {
        now += 0.01
        screen.scroll(point, dx: 0, dy: dy, precise: precise)
        frame(screen, after: 0.01)
    }

    private func find(_ screen: Screen, _ id: String) -> Element? {
        if screen.runtime.root.style.id == id { return screen.runtime.root }
        var found: Element?
        screen.runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    private func list(_ screen: Screen) throws -> Element { try XCTUnwrap(find(screen, "list")) }

    private func offset(_ screen: Screen) throws -> CGFloat { try list(screen).scrollOffset.y }

    private func stretch(_ drag: Double, in height: Double = 200) -> CGFloat { CGFloat((1 - 1 / (drag * 0.55 / height + 1)) * height) }

    private func page(_ height: Int, _ modifiers: String = "") -> String {
        "ScrollView { Rect().frame(width: 200, height: \(height)) }\(modifiers).id(\"list\").frame(width: 200, height: 200)"
    }

    func testTheTopStretchesWhileItIsPulledAndSpringsBack() throws {
        let screen = try open(page(1000))
        pull(screen, 60)
        pull(screen, 40)
        XCTAssertEqual(try offset(screen), -stretch(100), accuracy: 0.01)
        frame(screen, after: 1)
        XCTAssertEqual(try offset(screen), -stretch(100), accuracy: 0.01)
        XCTAssertTrue(screen.lift())
        frame(screen, after: 0.1)
        XCTAssertLessThan(try offset(screen), -1)
        XCTAssertGreaterThan(try offset(screen), -stretch(100) + 1)
        frame(screen, after: 1)
        frame(screen, after: 0.1)
        XCTAssertEqual(try offset(screen), 0)
    }

    func testAPullToRefreshReadsTheOffset() throws {
        let screen = try open("""
        state y = 0
        state refreshed = 0
        VStack(spacing: 0) {
            Text("\\(refreshed)").id("count").frame(height: 20)
            ScrollView(offset: $y) { Rect().frame(width: 200, height: 1000) }.elastic("top").id("list").grow()
        }.onChange(of: y < -30) { if y < -30 { refreshed += 1 } }
        """)
        for _ in 0..<4 { pull(screen, 40) }
        frame(screen, after: 0.1)
        XCTAssertLessThan(try offset(screen), -30)
        XCTAssertEqual(find(screen, "count")?.style.text, "1")
        XCTAssertTrue(screen.lift())
        for _ in 0..<15 { frame(screen, after: 0.1) }
        XCTAssertEqual(try offset(screen), 0)
        XCTAssertEqual(find(screen, "count")?.style.text, "1")
    }

    func testPullingBackLeavesTheEdgeFirst() throws {
        let screen = try open(page(1000))
        pull(screen, 100)
        pull(screen, -60)
        XCTAssertEqual(try offset(screen), -stretch(40), accuracy: 0.01)
        pull(screen, -60)
        XCTAssertEqual(try offset(screen), 20, accuracy: 0.01)
        XCTAssertFalse(screen.lift())
    }

    func testTheEndOfALazyListStretches() throws {
        for (pulls, step) in [(12, 1000.0), (60, 150)] {
            let screen = try open("""
            ScrollView { List(spacing: 0) { for row in range(200) key row { Rect().frame(width: 200, height: row % 2 == 0 ? 30 : 50) } } }.id("list").frame(width: 200, height: 200)
            """)
            for _ in 0..<pulls { pull(screen, -step) }
            XCTAssertTrue(screen.lift())
            for _ in 0..<15 { frame(screen, after: 0.1) }
            let end = try list(screen).maxScrollOffset
            XCTAssertEqual(try offset(screen), end, accuracy: 0.01)
            pull(screen, -100)
            XCTAssertEqual(try offset(screen), end + stretch(100), accuracy: 0.01)
            frame(screen, after: 0.1)
            XCTAssertEqual(try offset(screen), end + stretch(100), accuracy: 0.01)
            XCTAssertTrue(screen.lift())
            for _ in 0..<15 { frame(screen, after: 0.1) }
            XCTAssertEqual(try offset(screen), end, accuracy: 0.01)
        }
    }

    func testElasticPicksTheEdges() throws {
        for (edges, top, bottom) in [("both", true, true), ("top", true, false), ("bottom", false, true), ("none", false, false)] {
            let screen = try open(page(300, ".elastic(\"\(edges)\")"))
            pull(screen, 100)
            XCTAssertEqual(try offset(screen), top ? -stretch(100) : 0, accuracy: 0.01, edges)
            XCTAssertEqual(screen.lift(), top, edges)
            for _ in 0..<15 { frame(screen, after: 0.1) }
            pull(screen, -200)
            XCTAssertEqual(try offset(screen), bottom ? 100 + stretch(100) : 100, accuracy: 0.01, edges)
        }
    }

    func testAShortListStretchesUnderATrackpadOnly() throws {
        let screen = try open(page(80))
        pull(screen, 100, precise: false)
        XCTAssertEqual(try offset(screen), 0)
        pull(screen, 100)
        XCTAssertEqual(try offset(screen), -stretch(100), accuracy: 0.01)
    }

    func testMomentumBouncesOffTheEnd() throws {
        let screen = try open(page(300))
        pull(screen, -90)
        XCTAssertFalse(screen.lift())
        now += 0.01
        XCTAssertFalse(screen.glide(point, dx: 0, dy: -30))
        XCTAssertEqual(try offset(screen), 100)
        frame(screen, after: 0.05)
        XCTAssertGreaterThan(try offset(screen), 105)
        for _ in 0..<15 { frame(screen, after: 0.1) }
        XCTAssertEqual(try offset(screen), 100)
    }

    func testAnEmbeddedScreenStretchesItsOwnList() throws {
        let window = try open("Media(\"screen:child\").fillWidth().fillHeight()"), child = try open(page(1000))
        window.embedded = { _ in child }
        frame(window, after: 0.1)
        pull(window, 100)
        XCTAssertEqual(try offset(child), -stretch(100), accuracy: 0.01)
        XCTAssertTrue(window.lift())
        for _ in 0..<15 { frame(window, after: 0.1) }
        XCTAssertEqual(try offset(child), 0)
    }

    func testAnEdgeLetsGoAtRestWhereNoLiftArrives() throws {
        Screen.endsScrollAtRest = true
        let screen = try open(page(1000))
        pull(screen, 100)
        for _ in 0..<15 { frame(screen, after: 0.1) }
        XCTAssertEqual(try offset(screen), 0)
    }

    func testARestTooSmallToSeeLeavesTheOtherEdgeAlone() throws {
        Screen.endsScrollAtRest = true
        let screen = try open(page(500))
        pull(screen, -400)
        XCTAssertEqual(try offset(screen), 300 + stretch(100), accuracy: 0.01)
        frame(screen, after: 1)
        now += 0.0005
        screen.scroll(point, dx: 0, dy: 400, precise: true)
        XCTAssertEqual(try offset(screen), 0)
        pull(screen, 0.5)
        XCTAssertEqual(try offset(screen), -stretch(0.5), accuracy: 0.001)
    }
}
