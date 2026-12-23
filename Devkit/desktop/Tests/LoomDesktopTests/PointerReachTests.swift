@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class PointerReachTests: XCTestCase {
    private struct Random {
        var state: UInt64

        mutating func next(_ limit: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(limit))
        }

        mutating func pick<T>(_ list: [T]) -> T { list[next(list.count)] }

        mutating func number() -> String { next(3) == 0 ? "\(pick([-40, 4, 12, 30, 70, 110]))" : "n\(next(5))" }
        mutating func flag() -> String { "b\(next(4))" }

        mutating func modifiers() -> String {
            var out = ""
            for _ in 0..<next(4) {
                switch next(20) {
                case 0, 1: out += ".offset(x: \(number()), y: \(number()))"
                case 2: out += ".scale(\(flag()) ? 1.6 : \(pick(["0.4", "1", "0"])))"
                case 3: out += ".rotation(\(number()))"
                case 4: out += ".scale(x: \(flag()) ? -1 : 1, y: 1)"
                case 5: out += ".clip()"
                case 6: out += ".zIndex(\(flag()) ? 1 : 0)"
                case 7: out += ".hidden(\(flag()))"
                case 8: out += ".flipsForRightToLeft()"
                case 9: out += ".layoutDirection(\(flag()) ? .rightToLeft : .leftToRight)"
                case 10: out += ".rotation3D(\(flag()) ? 50 : 180)\(pick(["", ".backface(false)"]))"
                case 11: out += ".anchor(.topLeading)"
                case 12: out += ".padding(\(pick([2, 6, 15])))"
                case 13: out += ".margin(top: \(number()), leading: -12)"
                case 14: out += ".frame(width: \(pick([20, 60, 120])))"
                case 15: out += ".frame(height: \(pick([10, 40, 90])))"
                case 16: out += ".blend(\"\(pick(["multiply", "destinationOut"]))\")"
                default: out += ".onTap {}"
                }
            }
            return out
        }

        mutating func views(_ depth: Int) -> String { (0...next(3)).map { _ in view(depth) }.joined(separator: "\n") }

        mutating func view(_ depth: Int) -> String {
            guard depth > 0, next(5) > 0 else { return "Rect().frame(width: \(pick([10, 25, 50])), height: \(pick([8, 20, 45])))" + modifiers() }
            let inside = views(depth - 1)
            switch next(12) {
            case 0, 1: return "VStack(spacing: \(pick([-6, 0, 5]))) {\n\(inside)\n}" + modifiers()
            case 2, 3: return "HStack(spacing: \(pick([-6, 0, 5]))) {\n\(inside)\n}" + modifiers()
            case 4, 5: return "ZStack(alignment: .topLeading) {\n\(inside)\n}" + modifiers()
            case 6: return "if \(flag()) {\n\(inside)\n} else {\n\(view(depth - 1))\n}"
            case 7: return "for i in range(c\(next(2))) key i {\n\(inside)\n}"
            case 8: return "ViewThatFits {\n\(inside)\n}" + modifiers()
            case 9: return "ScrollView { VStack {\n\(inside)\n\(inside)\n} }.frame(width: 90, height: 60)" + modifiers()
            case 10: return """
                ScrollView { List(spacing: 0) { for i in range(c\(next(2)) * 8) key i {
                    ZStack(alignment: .topLeading) {\n\(inside)\n}.frame(height: 24).sticky(i % 5 == 0)
                } } }.frame(width: 100, height: 80)
                """ + modifiers()
            default: return "ZStack {\nRect().frame(width: 60, height: 40)\nZStack {\n\(inside)\n}.frame(width: 60, height: 40)\n}.frame(width: 60, height: 40).cube([\"progress\": \(flag()) ? 0.3 : 0.8, \"direction\": \"right\"])"
            }
        }
    }

    private let size = CGSize(width: 260, height: 220)

    private func everything(_ screen: Screen) -> [Element] {
        var all = [screen.runtime.root!]
        screen.runtime.root.forEachDescendant { all.append($0) }
        return all
    }

    private func found(_ screen: Screen, _ p: CGPoint) -> [Element] {
        var found: [Element] = []
        _ = screen.hit(p) { found.append($0); return false }
        return found
    }

    private func searchedWhole(_ screen: Screen, _ points: [CGPoint]) -> [[Element]] {
        let all = everything(screen).map { (element: $0, look: screen.painter.look($0), touched: $0.touched) }
        let known = all.map(\.look.reach)
        for (e, look, _) in all { (look.reach, e.touched) = (.everywhere, false) }
        defer { for (kept, reach) in zip(all, known) { (kept.look.reach, kept.element.touched) = (reach, kept.touched) } }
        return points.map { found(screen, $0) }
    }

    private func check(_ screen: Screen, _ points: [CGPoint], _ message: @autoclosure () -> String = "", line: UInt = #line) -> Int {
        let quick = points.map { found(screen, $0) }, whole = searchedWhole(screen, points)
        for (i, p) in points.enumerated() where !quick[i].elementsEqual(whole[i], by: ===) {
            XCTFail("\(p): \(quick[i].map(\.kind)) instead of \(whole[i].map(\.kind))\n\(message())", line: line)
            break
        }
        return whole.reduce(0) { $0 + $1.count }
    }

    private func open(_ source: String, rightToLeft: Bool = false) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:], rightToLeft: rightToLeft)
        screen.emitted = { _, _ in true }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    func testRandomChangingLayoutsFindTheSameViewsAsAWholeSearch() throws {
        let first = ProcessInfo.processInfo.environment["REACH_FIRST"].flatMap(UInt64.init) ?? 1
        let seeds = ProcessInfo.processInfo.environment["REACH_SEEDS"].flatMap(UInt64.init) ?? 60
        var hits = 0
        for seed in first..<first + seeds {
            var random = Random(state: seed &* 0x9E37_79B9_7F4A_7C15)
            let state = (0..<5).map { "state n\($0) = \([-30, 0, 8, 25, 60][$0])" } + (0..<4).map { "state b\($0) = \($0 % 2 == 0)" } + ["state c0 = 2", "state c1 = 3"]
            let source = state.joined(separator: "\n") + "\nZStack(alignment: .topLeading) {\n\(random.views(4))\n}.frame(width: 260, height: 220)"
            let screen = try open(source, rightToLeft: random.next(3) == 0)
            for step in 1...14 {
                for _ in 0...random.next(2) {
                    switch random.next(4) {
                    case 0: screen.runtime.set("n\(random.next(5))", .int(random.pick([-60, -15, 0, 10, 45, 90, 150])))
                    case 1: screen.runtime.set("b\(random.next(4))", .bool(random.next(2) == 0))
                    case 2: screen.runtime.set("c\(random.next(2))", .int(random.next(5)))
                    default:
                        let scrolls = everything(screen).filter { $0.kind.isScroll && $0.maxScrollOffset > 0 }
                        if !scrolls.isEmpty { random.pick(scrolls).scrollOffset.y = CGFloat(random.next(80)) }
                    }
                }
                screen.frame(size, scale: 1, time: Double(step) * 0.02)
                let points = (0..<random.pick([1, 4, 25])).map { _ in CGPoint(x: random.next(300) - 20, y: random.next(260) - 20) }
                hits += check(screen, points, "seed \(seed), step \(step)\n\(source)")
                if testRun?.failureCount != 0 { return }
            }
        }
        XCTAssertGreaterThan(hits, 1000)
    }

    func testViewsOutsideTheirParentAreFoundWhereTheyAreNow() throws {
        let screen = try open("""
        state x = 0
        state open = false
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ZStack { Rect().frame(width: 20, height: 20).offset(x: x).id("moved") }.frame(width: 20, height: 20)
            }.frame(width: 40, height: 20)
            if open { Rect().frame(width: 20, height: 20).margin(top: 100, leading: 0).id("late") }
        }.frame(width: 260, height: 220)
        """)
        func id(_ x: CGFloat, _ y: CGFloat) -> String? { screen.hit(CGPoint(x: x, y: y)) { !$0.style.id.isEmpty }?.element.style.id }
        XCTAssertEqual(id(10, 10), "moved")
        XCTAssertNil(id(160, 10))
        screen.runtime.set("x", .int(150))
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertNil(id(10, 10))
        XCTAssertEqual(id(160, 10), "moved")
        XCTAssertNil(id(10, 110))
        screen.runtime.set("open", .bool(true))
        screen.frame(size, scale: 1, time: 0.2)
        XCTAssertEqual(id(10, 110), "late")
    }

    func testAViewIsFoundAfterItsOffsetIsMirroredInPlace() throws {
        let screen = try open("""
        state turned = false
        state shown = true
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if shown { Rect().frame(width: 50, height: 40).offset(x: 70).id("mirrored") }
            }.margin(top: 0, leading: 100).layoutDirection(turned ? .leftToRight : .rightToLeft)
        }.frame(width: 260, height: 220).layoutDirection(.leftToRight)
        """, rightToLeft: true)
        func finds(_ x: CGFloat) -> Bool { screen.hit(CGPoint(x: x, y: 20)) { $0.style.id == "mirrored" } != nil }
        XCTAssertTrue(finds(50))
        XCTAssertFalse(finds(200))
        screen.runtime.set("turned", .bool(true))
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertFalse(finds(50))
        XCTAssertTrue(finds(200))
    }

    func testASwipedRowIsFoundOutsideTheViewsAroundIt() throws {
        let reportsLift = Screen.reportsLift
        Screen.reportsLift = true
        defer { Screen.reportsLift = reportsLift }
        let screen = try open("""
        ZStack(alignment: .topLeading) {
            HStack { Rect().frame(width: 100, height: 40).id("row").reveal(leading: [["id": "read", "title": "Read"]]) { } }.margin(top: 0, leading: 20)
        }.frame(width: 260, height: 220)
        """)
        var now = 0.0
        screen.clock.uptime = { now }
        func finds(_ x: CGFloat) -> Bool { screen.hit(CGPoint(x: x, y: 20)) { $0.style.id == "row" } != nil }
        XCTAssertTrue(finds(60))
        XCTAssertFalse(finds(130))
        for _ in 0..<10 {
            now += 0.05
            screen.scroll(CGPoint(x: 60, y: 20), dx: 5, dy: 0, precise: true)
        }
        screen.frame(size, scale: 1, time: now)
        XCTAssertTrue(finds(130))
        XCTAssertFalse(finds(25))
        XCTAssertGreaterThan(check(screen, stride(from: 0, to: 200, by: 5).map { CGPoint(x: $0, y: 20) }), 0)
    }

    func testAHeaderPinnedBelowTheLastRowIsFound() throws {
        let screen = try open("""
        ScrollView {
            List(spacing: 0) {
                for i in range(4) key i { Rect().frame(width: 260, height: 30).sticky(i == 0 ? "fixed" : false).id("row" + str(i)) }
            }.frame(height: 600)
        }.frame(width: 260, height: 220)
        """)
        screen.runtime.root.scrollOffset.y = 200
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertEqual(screen.hit(CGPoint(x: 100, y: 10)) { !$0.style.id.isEmpty }?.element.style.id, "row0")
        XCTAssertNil(screen.hit(CGPoint(x: 100, y: 60)) { !$0.style.id.isEmpty })
    }

    func testOnlyTheBranchUnderThePointIsSearched() throws {
        let screen = try open("""
        VStack(spacing: 0) {
            for i in range(10) key i { HStack { HStack { Rect().frame(width: 200, height: 20) }.id("row" + str(i)) } }
        }.frame(width: 260)
        """)
        let p = CGPoint(x: 130, y: 50)
        XCTAssertEqual(found(screen, p).filter { !$0.style.id.isEmpty }.map(\.style.id), ["row2"])
        let rows = everything(screen).filter { !$0.style.id.isEmpty }
        XCTAssertEqual(rows.count, 10)
        for row in rows {
            let look = screen.painter.look(row), local = CGPoint(x: 100, y: 10)
            XCTAssertTrue(screen.painter.childrenReach(local, in: row, look))
            XCTAssertFalse(screen.painter.childrenReach(CGPoint(x: 100, y: 21), in: row, look))
            XCTAssertFalse(row.touched)
        }
    }
}
