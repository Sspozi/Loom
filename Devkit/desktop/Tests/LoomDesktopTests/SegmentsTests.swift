@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class SegmentsTests: XCTestCase {
    override func setUpWithError() throws { prepareDesktopText() }

    private func picks(_ modifier: String = "", rightToLeft: Bool, at positions: [CGFloat]) throws -> [String] {
        let document = try LoomCompiler.compile("""
        Segments(titles: ["One", "Two", "Three"], selected: -1).fillWidth()\(modifier).onChange { emit("pick", newValue) }
        """)
        let size = CGSize(width: 306, height: 40)
        let screen = try Screen(document: document, title: "", size: size, state: [:], rightToLeft: rightToLeft)
        var picked = ""
        screen.emitted = { picked = $1.map(\.text).joined(); return true }
        screen.frame(size, scale: 1, time: 0)
        return positions.map { x in
            picked = "none"
            screen.down(CGPoint(x: x, y: 20), button: 0, clicks: 1, modifiers: 0)
            screen.up(CGPoint(x: x, y: 20), button: 0, clicks: 1, modifiers: 0)
            return picked
        }
    }

    func testMenuReportsTheSegmentUnderThePointerInBothDirections() throws {
        let document = try LoomCompiler.compile("""
        Segments(titles: ["All", "Missed", "Outgoing"], selected: 0).fillWidth().onMenu { emit("menu", segment) }
        """)
        let size = CGSize(width: 306, height: 40)
        for rtl in [false, true] {
            let screen = try Screen(document: document, title: "", size: size, state: [:], rightToLeft: rtl)
            var seen: [String] = []
            screen.emitted = { _, args in seen.append(args.first?.text ?? "missing"); return true }
            screen.frame(size, scale: 1, time: 0)
            for x in [1, 3, 103, 203, 303] {
                screen.down(CGPoint(x: x, y: 20), button: 1, clicks: 1, modifiers: 0)
            }
            XCTAssertEqual(seen, rtl ? ["-1", "2", "1", "0", "-1"] : ["-1", "0", "1", "2", "-1"])
        }
    }

    func testAValueOutsideTheTitlesSelectsNoSegment() throws {
        let document = try LoomCompiler.compile("""
        state tab = 0.0
        Segments(titles: ["One", "Two"], selected: tab).fillWidth()
        """)
        let size = CGSize(width: 306, height: 40)
        for (value, selected) in [(1, [false, true]), (-1, [false, false]), (2, [false, false]), (1e300, [false, false])] as [(Double, [Bool])] {
            let screen = try Screen(document: document, title: "", size: size, state: ["tab": .double(value)])
            screen.frame(size, scale: 1, time: 0)
            XCTAssertEqual(screen.accessNodes().map(\.on), selected, "\(value)")
        }
    }

    func testNonSegmentMenuPreservesCoordinatesAndReportsNoSegment() throws {
        let document = try LoomCompiler.compile("""
        Rect().frame(width: 40, height: 30).margin(leading: 20, top: 10).onMenu { emit("menu", x, y, rootX, rootY, segment) }
        """)
        let size = CGSize(width: 100, height: 60)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        var values: [String] = []
        screen.emitted = { _, args in values = args.map(\.text); return true }
        screen.frame(size, scale: 1, time: 0)
        screen.down(CGPoint(x: 25, y: 15), button: 1, clicks: 1, modifiers: 0)
        XCTAssertEqual(values, ["5", "5", "25", "15", "-1"])
    }

    private func open(_ source: String, _ size: CGSize = CGSize(width: 400, height: 60), rightToLeft: Bool = false) throws -> (screen: Screen, segments: Element) {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:], rightToLeft: rightToLeft)
        screen.frame(size, scale: 1, time: 0)
        var found: Element?
        screen.runtime.root.forEachDescendant { if $0.kind == .segments { found = $0 } }
        return (screen, try XCTUnwrap(found))
    }

    private func shot(_ body: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile(body), title: "", size: CGSize(width: 200, height: 60), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["segments.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testPaddingInsetsTheControlAndItsClicks() throws {
        XCTAssertEqual(try picks(".padding(leading: 40, trailing: 20)", rightToLeft: false, at: [20, 39, 42, 122, 124, 202, 204, 282, 290]), ["none", "none", "0", "0", "1", "1", "2", "2", "none"])
        XCTAssertEqual(try picks(".padding(leading: 40, trailing: 20)", rightToLeft: true, at: [286, 264, 184, 182, 104, 102, 24, 18]), ["none", "0", "0", "1", "1", "2", "2", "none"])
        let (screen, segments) = try open("ZStack { Segments(titles: [\"One\", \"Two\"], selected: 0).padding(leading: 30, top: 8, bottom: 2) }")
        XCTAssertEqual(segments.frame.size, CGSize(width: 172, height: 50))
        XCTAssertEqual(screen.segmentFrames(of: segments), [CGRect(x: 33, y: 11, width: 68, height: 34), CGRect(x: 101, y: 11, width: 68, height: 34)])
    }

    func testOverlappingSlotsAreAsWideAsTheirTitles() throws {
        let titles = ["Emoji", "Stickers", "GIFs"]
        let (screen, segments) = try open("ZStack { Segments(titles: [\"Emoji\", \"Stickers\", \"GIFs\"], selected: 1, overlapping: true).onChange { emit(\"pick\", newValue) } }")
        let face = screen.face(FontSpec(size: 14, weight: "medium"))
        let widths = titles.map { screen.type.line($0, face, screen.ink("text")).size.width }
        let frames = screen.segmentFrames(of: segments)
        XCTAssertEqual(frames.map(\.width), widths.map { $0 + 24 })
        XCTAssertEqual([frames[1].minX, frames[2].minX], [frames[0].maxX - 8, frames[1].maxX - 8])
        XCTAssertEqual(segments.frame.size, CGSize(width: frames[2].maxX, height: 40))
        let mirrored = try open("ZStack { Segments(titles: [\"Emoji\", \"Stickers\", \"GIFs\"], selected: 1, overlapping: true) }", rightToLeft: true)
        XCTAssertEqual(mirrored.screen.segmentFrames(of: mirrored.segments).map(\.minX), frames.map { segments.frame.width - $0.maxX })

        var picked: [String] = []
        screen.emitted = { picked.append($1.map(\.text).joined()); return true }
        for x in [frames[0].midX, frames[0].maxX + 3, frames[2].midX] {
            let point = CGPoint(x: segments.frame.minX + x, y: 30)
            screen.down(point, button: 0, clicks: 1, modifiers: 0)
            screen.up(point, button: 0, clicks: 1, modifiers: 0)
        }
        XCTAssertEqual(picked, ["0", "2"])
    }

    func testTheTitlesSetTheWidthAndACompactControlUsesASmallerFont() throws {
        for (option, size, height) in [("", 14.0, 40.0), (", compact: true", 13, 30)] {
            let (screen, segments) = try open("ZStack { Segments(titles: [\"Notifications\", \"Data and storage\"], selected: 0\(option)).font(size: 9) }")
            let face = screen.face(FontSpec(size: size, weight: "medium"))
            let needed = ["Notifications", "Data and storage"].reduce(6) { $0 + screen.type.line($1, face, screen.ink("text")).size.width + 32 }
            XCTAssertEqual(segments.frame.size, CGSize(width: needed, height: height))
        }
    }

    private static let folders = "Segments(titles: [\"Personal\", \"Work and projects\", \"Channels\", \"Groups\", \"Unread messages\", \"Archive\"], binding: $folder).frame(width: 300)"

    func testTitlesThatDoNotFitScrollToTheSelection() throws {
        for rightToLeft in [false, true] {
            let (screen, segments) = try open("state folder = 5\non pick(i) { folder = i }\nZStack { \(Self.folders) }", rightToLeft: rightToLeft)
            let last = screen.segmentFrames(of: segments)[5], full = screen.segmentFrames(of: segments).map(\.width).reduce(0, +)
            XCTAssertGreaterThan(full, 500)
            XCTAssertEqual(rightToLeft ? last.minX : last.maxX, rightToLeft ? 3 : 297, accuracy: 0.001)
            screen.send("pick", [.int(0)])
            screen.frame(CGSize(width: 400, height: 60), scale: 1, time: 1)
            let first = screen.segmentFrames(of: segments)[0]
            XCTAssertEqual(rightToLeft ? first.maxX : first.minX, rightToLeft ? 297 : 3, accuracy: 0.001)
        }
    }

    func testTheWheelAndADragScrollTheTitlesWithoutPickingOne() throws {
        for rightToLeft in [false, true] {
            let (screen, segments) = try open("state folder = 0\nZStack { \(Self.folders).onChange { emit(\"pick\", newValue) } }", rightToLeft: rightToLeft)
            var picked: [String] = []
            screen.emitted = { picked.append($1.map(\.text).joined()); return true }
            func offset() -> CGFloat { screen.painter.strip(segments).offset }
            let toEnd: CGFloat = rightToLeft ? 1 : -1, middle = CGPoint(x: 200, y: 30)
            XCTAssertTrue(screen.scroll(middle, dx: Double(toEnd) * 40, dy: 0, precise: false))
            XCTAssertEqual(offset(), 40)
            XCTAssertFalse(screen.scroll(middle, dx: 0, dy: -40, precise: false))
            XCTAssertEqual(offset(), 40)
            screen.down(middle, button: 0, clicks: 1, modifiers: 0)
            screen.move(CGPoint(x: 200 + toEnd * 60, y: 30), held: true)
            screen.up(CGPoint(x: 200 + toEnd * 60, y: 30), button: 0, clicks: 1, modifiers: 0)
            XCTAssertEqual(offset(), 100)
            XCTAssertEqual(picked, [])
            screen.scroll(middle, dx: Double(toEnd) * 5000, dy: 0, precise: false)
            XCTAssertEqual(offset(), screen.painter.segmentsLayout(segments).limit)
            screen.down(middle, button: 0, clicks: 1, modifiers: 0)
            screen.up(middle, button: 0, clicks: 1, modifiers: 0)
            XCTAssertEqual(picked.count, 1)
            XCTAssertNotEqual(picked, ["0"])
        }
    }

    func testAVerticalScrollOverTheTitlesReachesThePageBehind() throws {
        let (screen, segments) = try open("state folder = 0\nScrollView { VStack { \(Self.folders); Rect().frame(width: 10, height: 900) } }", CGSize(width: 400, height: 200))
        XCTAssertTrue(screen.painter.scrollsTitles(segments))
        XCTAssertTrue(screen.scroll(CGPoint(x: 200, y: 20), dx: 0, dy: -30, precise: true))
        XCTAssertEqual(screen.painter.strip(segments).offset, 0)
    }

    private func liftable(_ body: () throws -> Void) rethrows {
        let lift = Screen.reportsLift
        Screen.reportsLift = true
        defer { Screen.reportsLift = lift }
        try body()
    }

    func testATrackpadGestureOverTheTitlesKeepsTheAxisItChose() throws {
        try liftable {
            let (screen, segments) = try open("state folder = 0\nScrollView { VStack { \(Self.folders); Rect().frame(width: 10, height: 900) } }", CGSize(width: 400, height: 200))
            let p = CGPoint(x: 200, y: 20), page = try XCTUnwrap(screen.hit(p) { $0.kind == .scroll }?.element)
            func offsets() -> [CGFloat] { [screen.painter.strip(segments).offset, page.scrollOffset.y] }
            XCTAssertTrue(screen.scroll(p, dx: -1, dy: -2, precise: true))
            XCTAssertEqual(offsets(), [0, 0])
            screen.scroll(p, dx: -5, dy: 0, precise: true)
            XCTAssertEqual(offsets(), [6, 0])
            XCTAssertTrue(screen.scroll(p, dx: 0, dy: -40, precise: true))
            XCTAssertEqual(offsets(), [6, 0])
            _ = screen.lift()
            XCTAssertTrue(screen.scroll(p, dx: -2, dy: -1, precise: true))
            screen.scroll(p, dx: 0, dy: -5, precise: true)
            XCTAssertEqual(offsets(), [6, 6])
            screen.scroll(p, dx: -30, dy: -1, precise: true)
            XCTAssertEqual(offsets(), [6, 7])
        }
    }

    func testAShortGestureOverTheTitlesCountsWhenTheFingersLift() throws {
        try liftable {
            let (screen, segments) = try open("state folder = 0\nZStack { \(Self.folders) }"), p = CGPoint(x: 200, y: 30)
            screen.scroll(p, dx: -3, dy: 0, precise: true)
            XCTAssertEqual(screen.painter.strip(segments).offset, 0)
            _ = screen.lift()
            XCTAssertEqual(screen.painter.strip(segments).offset, 3)
            _ = screen.lift()
            XCTAssertEqual(screen.painter.strip(segments).offset, 3)
            screen.scroll(p, dx: -3, dy: 0, precise: true)
            screen.cancelScroll()
            _ = screen.lift()
            XCTAssertEqual(screen.painter.strip(segments).offset, 3)
        }
    }

    func testTitlesAtTheirEndKeepAHorizontalGesture() throws {
        try liftable {
            let (screen, segments) = try open("state folder = 0\nZStack { \(Self.folders) }")
            XCTAssertTrue(screen.scroll(CGPoint(x: 200, y: 30), dx: 50, dy: 0, precise: true))
            XCTAssertEqual(screen.painter.strip(segments).offset, 0)
        }
    }

    func testASwipeThatTurnsThePageGoesOnOverTheTitles() throws {
        let size = CGSize(width: 300, height: 100)
        let (screen, segments) = try open("state folder = 0\nstate page = 0\nZStack { Pager(selection: $page) { Rect(); \(Self.folders) }.frame(width: 300, height: 100) }", size)
        for step in 1...8 {
            screen.scroll(CGPoint(x: 280, y: 50), dx: -20, dy: 0, precise: true)
            screen.frame(size, scale: 1, time: Double(step) / 60)
        }
        XCTAssertEqual(screen.painter.strip(segments).offset, 0)
        screen.frame(size, scale: 1, time: 5)
        XCTAssertEqual(screen.runtime.value(of: "page"), .int(1))
        XCTAssertTrue(screen.painter.scrollsTitles(segments))
        screen.scroll(CGPoint(x: 280, y: 50), dx: -20, dy: 0, precise: true)
        XCTAssertEqual(screen.painter.strip(segments).offset, 20)
    }

    func testIconsFollowTheirTitlesAndWidenTheSlot() throws {
        let source = "ZStack { Segments(titles: [[\"id\": \"a\", \"title\": \"Stars\", \"icon\": \"star\"], [\"id\": \"b\", \"title\": \"TON\", \"icons\": [\"ton\", \"new\"]], \"All\"], selected: 0) }"
        for rightToLeft in [false, true] {
            let (screen, segments) = try open(source, rightToLeft: rightToLeft)
            let face = screen.face(FontSpec(size: 14, weight: "medium")), text = ["Stars", "TON", "All"].map { screen.type.line($0, face, screen.ink("text")).size.width }
            let slots = screen.segmentFrames(of: segments)
            XCTAssertEqual(slots.map(\.width), [text[0] + 52, text[1] + 71, text[2] + 32])
            XCTAssertEqual(segments.frame.width, slots.map(\.width).reduce(6, +))
            var drawn: [String: CGRect] = [:]
            screen.draw { name, _, rect in drawn[name] = rect; return true }
            screen.frame(CGSize(width: 400, height: 60), scale: 1, time: 1)
            XCTAssertEqual(Set(drawn.keys), ["star", "ton", "new"])
            for (name, slot, x) in [("star", 0, text[0] + 18), ("ton", 1, text[1] + 18), ("new", 1, text[1] + 37)] {
                let rect = try XCTUnwrap(drawn[name]), place = rightToLeft ? slots[slot].maxX - x - 18 : slots[slot].minX + x
                XCTAssertEqual(rect, CGRect(x: place, y: 11, width: 18, height: 18), name)
            }
        }
    }

    func testAnIconThatJoinsOrLeavesATitleFadesAndGrows() throws {
        let titles = { (icons: String) in "[[\"id\": \"a\", \"title\": \"Stars\", \"icons\": [\(icons)]], \"All\"]" }
        let (screen, _) = try open("state tab = 0\nstate both = false\nZStack { Segments(titles: both ? \(titles("\"star\", \"new\"")) : \(titles("\"star\"")), selected: tab) }")
        var drawn: [String: (alpha: Double, rect: CGRect)] = [:]
        screen.draw { name, c, rect in drawn[name] = (c.alpha, rect); return true }
        func frame(_ time: Double) {
            drawn = [:]
            screen.frame(CGSize(width: 400, height: 60), scale: 1, time: time)
        }
        frame(1)
        XCTAssertEqual(drawn["star"]?.alpha, 1)
        screen.clock.uptime = { 0 }
        screen.show(["both": .bool(true)])
        frame(2)
        frame(2.1)
        XCTAssertEqual(drawn["star"]?.alpha, 1)
        XCTAssertEqual(try XCTUnwrap(drawn["new"]).alpha, 0.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(drawn["new"]).rect.width, 18 * 0.505, accuracy: 0.001)
        XCTAssertNotNil(screen.painter.wake)
        frame(2.3)
        let place = try XCTUnwrap(drawn["new"]).rect
        XCTAssertEqual(place.width, 18)
        screen.show(["both": .bool(false)])
        frame(3)
        frame(3.125)
        XCTAssertEqual(try XCTUnwrap(drawn["new"]).alpha, 0.5, accuracy: 0.001)
        frame(3.3)
        XCTAssertNil(drawn["new"])
        XCTAssertNil(screen.painter.wake)
    }

    private func pill(_ screen: Screen, _ segments: Element, at time: Double) throws -> CGFloat {
        screen.frame(CGSize(width: 400, height: 60), scale: 1, time: time)
        return try XCTUnwrap(screen.painter.strip(segments).pill(at: time)).place
    }

    func testThePillFollowsAFractionalPositionAndSlidesToANewSelection() throws {
        let (screen, segments) = try open("""
        state tab = 0
        state place = 0.0
        ZStack { Segments(titles: ["One", "Two", "Three"], selected: tab, position: place) }
        """)
        screen.clock.uptime = { 0 }
        XCTAssertEqual(try pill(screen, segments, at: 1), 0)
        screen.show(["place": .double(0.4)])
        XCTAssertEqual(try pill(screen, segments, at: 2), 0.4, accuracy: 0.0001)
        XCTAssertNil(screen.painter.wake)
        let layout = screen.painter.segmentsLayout(segments)
        XCTAssertEqual(layout.pill(at: 0.5).midX, (layout.slots[0].midX + layout.slots[1].midX) / 2)
        screen.show(["place": .double(1), "tab": .int(1)])
        XCTAssertEqual(try pill(screen, segments, at: 3), 0.4, accuracy: 0.0001)
        XCTAssertNotNil(screen.painter.wake)
        let middle = try pill(screen, segments, at: 3.05)
        XCTAssertTrue(middle > 0.4 && middle < 1)
        XCTAssertEqual(try pill(screen, segments, at: 3.5), 1)
        XCTAssertNil(screen.painter.wake)
        screen.show(["tab": .int(2)])
        _ = try pill(screen, segments, at: 4)
        XCTAssertEqual(try pill(screen, segments, at: 5), 2)
    }

    func testADragMovesThePillAndPicksTheNearestSegmentOnRelease() throws {
        for (accepts, rests) in [(true, 2.0), (false, 0)] {
            let (screen, segments) = try open("""
            state tab = 0
            ZStack { Segments(titles: ["One", "Two", "Three"], selected: tab).onChange { emit("pick", newValue)\(accepts ? "; tab = newValue" : "") } }
            """)
            screen.clock.uptime = { 0 }
            var picked: [String] = []
            screen.emitted = { picked.append($1.map(\.text).joined()); return true }
            let slots = screen.segmentFrames(of: segments), left = segments.frame.minX
            screen.down(CGPoint(x: left + slots[0].midX, y: 30), button: 0, clicks: 1, modifiers: 0)
            screen.move(CGPoint(x: left + (slots[0].midX + slots[1].midX) / 2, y: 30), held: true)
            XCTAssertEqual(try pill(screen, segments, at: 1), 0.5, accuracy: 0.0001)
            let end = CGPoint(x: left + slots[2].midX - 10, y: 150)
            screen.move(end, held: true)
            XCTAssertEqual(picked, [])
            screen.up(end, button: 0, clicks: 1, modifiers: 0)
            XCTAssertEqual(picked, ["2"])
            _ = try pill(screen, segments, at: 2)
            XCTAssertEqual(try pill(screen, segments, at: 3), rests)
        }
    }

    func testAPressMovesThePillAndAReleaseOutsidePutsItBack() throws {
        let (screen, segments) = try open("state tab = 0\nZStack { Segments(titles: [\"One\", \"Two\"], binding: $tab) }")
        screen.clock.uptime = { 0 }
        let point = CGPoint(x: segments.frame.minX + screen.segmentFrames(of: segments)[1].midX, y: 30)
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(try pill(screen, segments, at: 1), 1)
        XCTAssertEqual(screen.runtime.value(of: "tab"), .int(0))
        screen.up(CGPoint(x: point.x, y: 58), button: 0, clicks: 1, modifiers: 0)
        _ = try pill(screen, segments, at: 2)
        XCTAssertEqual(try pill(screen, segments, at: 3), 0)
        XCTAssertEqual(screen.runtime.value(of: "tab"), .int(0))
    }

    func testAnOrdinaryControlShowsThePillAgainAfterNoSelection() throws {
        for (hidden, shown) in [("tab = -1", "tab = 1"), ("names = [\"One\"]", "names = [\"One\", \"Two\", \"Three\"]")] {
            let (screen, segments) = try open("""
            state tab = 1
            state names = ["One", "Two", "Three"]
            on hide() { \(hidden) }
            on show() { \(shown) }
            ZStack { Segments(titles: names, selected: tab) }
            """)
            screen.clock.uptime = { 0 }
            XCTAssertEqual(try pill(screen, segments, at: 1), 1)
            screen.send("hide")
            screen.frame(CGSize(width: 400, height: 60), scale: 1, time: 2)
            XCTAssertNil(screen.painter.strip(segments).pill(at: 2), hidden)
            screen.send("show")
            XCTAssertEqual(try pill(screen, segments, at: 3), 1, hidden)
        }
    }

    func testAReleaseOnTheHeldTitleLeavesThePillThere() throws {
        let (screen, segments) = try open("state tab = 0\nZStack { Segments(titles: [\"One\", \"Two\", \"Three\"], binding: $tab) }")
        var now = 0.0
        screen.clock.uptime = { now }
        func step() throws -> CGFloat {
            now += 1.0 / 60
            return try pill(screen, segments, at: now)
        }
        _ = try step()
        let point = CGPoint(x: segments.frame.minX + screen.segmentFrames(of: segments)[2].midX, y: 30)
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        for _ in 0..<60 { _ = try step() }
        XCTAssertEqual(try step(), 2)
        now += 0.01
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
        for _ in 0..<30 { XCTAssertEqual(try step(), 2) }
        XCTAssertEqual(screen.runtime.value(of: "tab"), .int(2))
    }

    func testAReleasePicksNothingWhenTheControlIsGoneOrDisabled() throws {
        for (change, expected) in [("", ["2", "tap"]), ("shown = false", []), ("off = true", [])] as [(String, [String])] {
            for drags in [true, false] {
                let (screen, segments) = try open("""
                state tab = 0
                state shown = true
                state off = false
                on alter() { \(change) }
                ZStack { if shown { Segments(titles: ["One", "Two", "Three"], selected: tab).disabled(off).onChange { emit("pick", newValue) }.onTap { emit("pick", "tap") } } }
                """)
                var picked: [String] = []
                screen.emitted = { picked.append($1.map(\.text).joined()); return true }
                let slots = screen.segmentFrames(of: segments), left = segments.frame.minX
                let end = CGPoint(x: left + slots[2].midX, y: 30)
                screen.down(drags ? CGPoint(x: left + slots[0].midX, y: 30) : end, button: 0, clicks: 1, modifiers: 0)
                if drags { screen.move(end, held: true) }
                screen.send("alter")
                screen.frame(CGSize(width: 400, height: 60), scale: 1, time: 1)
                screen.up(end, button: 0, clicks: 1, modifiers: 0)
                XCTAssertEqual(picked, expected, "\(change) \(drags)")
            }
        }
    }

    func testAControlThatPicksOnPressDoesNotPickAgainOnRelease() throws {
        let (screen, segments) = try open("ZStack { Segments(titles: [\"One\", \"Two\", \"Three\"], selected: 0).tapOnPress().onTap { emit(\"tap\") } }")
        var taps = 0
        screen.emitted = { _, _ in taps += 1; return true }
        let slots = screen.segmentFrames(of: segments), left = segments.frame.minX, end = CGPoint(x: left + slots[2].midX, y: 30)
        screen.down(CGPoint(x: left + slots[0].midX, y: 30), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(taps, 1)
        screen.move(end, held: true)
        screen.up(end, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(taps, 1)
    }

    private func pill(_ modifiers: String, _ color: String) throws {
        let blank = "Segments(titles: [\" \", \" \"], selected: "
        let drawn = "Rect().fill(\(color)).frame(width: 68, height: 34).cornerRadius(17).offset(x: 3, y: 3)"
        let expected = try shot("ZStack(alignment: .topLeading) { \(blank)-1)\(modifiers) \(drawn) }")
        XCTAssertEqual(try shot("ZStack(alignment: .topLeading) { \(blank)0)\(modifiers) }"), expected, modifiers)
        XCTAssertNotEqual(try shot("ZStack(alignment: .topLeading) { \(blank)-1)\(modifiers) }"), expected, modifiers)
    }

    func testThePillIsATranslucentLayerOfTheTitleColor() throws {
        GlassSetting.requested = .flat
        defer { GlassSetting.requested = nil }
        try pill("", "\"text@0.075\"")
        try pill(".glass()", "\"text@0.075\"")
        try pill(".glass(appearance: \"dark\")", "\"white@0.1\"")
        try pill(".glass(tint: .accent)", "\"white@0.15\"")
    }

    func testTitlesOnTintedGlassAreWhite() throws {
        GlassSetting.requested = .flat
        defer { GlassSetting.requested = nil }
        func shown(_ titles: String, _ modifiers: String) throws -> Data {
            try shot("ZStack(alignment: .topLeading) { Segments(titles: [\"\(titles)\", \" \"], selected: -1)\(modifiers) }")
        }
        let blank = try shown(" ", ".glass(tint: .white, tintAlpha: 1, appearance: \"light\")")
        XCTAssertEqual(try shown(" ", ".glass(tint: [1, 1, 1], tintAlpha: 1, appearance: \"light\")"), blank)
        XCTAssertNotEqual(try shown("One", ".glass(appearance: \"dark\")"), try shown(" ", ".glass(appearance: \"dark\")"))
        XCTAssertEqual(try shown("One", ".glass(tint: .accent).color(.red)"), try shown("One", ".glass(tint: .accent)"))
    }

    func testAGlassControlIsACapsule() throws {
        let (screen, segments) = try open("ZStack { Segments(titles: [\"One\", \"Two\"], selected: 0).glass(appearance: \"dark\") }")
        XCTAssertEqual(try XCTUnwrap(GlassLook.of(segments, screen.type.palette, keyWindow: true, pressed: false)).radius, 999)
        XCTAssertEqual(segments.glassBackdrop.fields?["appearance"]?.text, "dark")
        XCTAssertEqual(try open("ZStack { Segments(titles: [\"One\"], selected: 0) }").segments.glassBackdrop, .null)
    }

    func testADisabledControlIsDimmed() throws {
        let segments = "ZStack { Segments(titles: [\"Off\", \"On\"], selected: 1)"
        let dimmed = try shot(segments + ".disabled(true) }")
        XCTAssertEqual(dimmed, try shot(segments + ".opacity(0.45) }"))
        XCTAssertNotEqual(dimmed, try shot(segments + " }"))
    }

    func testLeftToRightSegmentsStartOnTheLeft() throws {
        XCTAssertEqual(try picks(rightToLeft: false, at: [1, 4, 102, 104, 202, 204, 302, 305]), ["0", "0", "0", "1", "1", "2", "2", "none"])
    }

    func testRightToLeftSegmentsStartOnTheRight() throws {
        XCTAssertEqual(try picks(rightToLeft: true, at: [305, 302, 204, 202, 104, 102, 4, 1]), ["0", "0", "0", "1", "1", "2", "2", "none"])
    }

    func testSegmentsKeptLeftToRightStartOnTheLeft() throws {
        XCTAssertEqual(try picks(".layoutDirection(.leftToRight)", rightToLeft: true, at: [1, 4, 102, 104, 202, 204, 302, 305]), ["0", "0", "0", "1", "1", "2", "2", "none"])
    }

    private func control(_ titles: String, _ options: String = "", width: CGFloat = 400, rightToLeft: Bool = false) throws -> (width: CGFloat, slots: [CGRect], icons: [(name: String, rect: CGRect)]) {
        let screen = try Screen(document: LoomCompiler.compile("state tab = 0\nZStack { Segments(titles: [\(titles)], selected: tab\(options)) }"), title: "", size: CGSize(width: width, height: 60), state: ["tab": .double(0)], rightToLeft: rightToLeft)
        var icons: [(name: String, rect: CGRect)] = []
        screen.draw { name, canvas, rect in
            icons.append((name, canvas.t.bounds(rect)))
            return true
        }
        screen.frame(CGSize(width: width, height: 60), scale: 1, time: 0)
        let nodes = screen.accessNodes().filter { $0.role == .radioButton }, element = try XCTUnwrap(nodes.first).element
        return (element.frame.width, nodes.map(\.frame), icons)
    }

    func testIconsFollowTheTitleAndWidenTheirSegment() throws {
        let plain = try control("[\"id\": \"mail\", \"title\": \"Mail\"], \"All\"", ", fit: true")
        let one = try control("[\"id\": \"mail\", \"title\": \"Mail\", \"icon\": \"star\"], \"All\"")
        let two = try control("[\"id\": \"mail\", \"title\": \"Mail\", \"icons\": [\"star\", \"\", \"lock\"]], \"All\"")
        XCTAssertTrue(plain.icons.isEmpty)
        XCTAssertEqual(one.width - plain.width, 20)
        XCTAssertEqual(two.width - plain.width, 39)
        XCTAssertEqual(two.slots[0].width - plain.slots[0].width, 39, accuracy: 1e-6)
        XCTAssertEqual(two.icons.map(\.name), ["star", "lock"])
        XCTAssertEqual(two.icons[0].rect.size, CGSize(width: 18, height: 18))
        XCTAssertEqual(two.icons[0].rect.midY, 30, accuracy: 1e-6)
        XCTAssertEqual(two.icons[1].rect.minX - two.icons[0].rect.maxX, 1, accuracy: 1e-6)
        XCTAssertEqual(two.slots[0].maxX - two.icons[1].rect.maxX, 16, accuracy: 1e-6)
        let title = plain.slots[0].width - 32
        XCTAssertEqual(two.icons[0].rect.minX - two.slots[0].minX, 16 + title + 2, accuracy: 1e-6)
    }

    func testIconsComeBeforeTheTitleFromRightToLeft() throws {
        let titles = "[\"id\": \"mail\", \"title\": \"Mail\", \"icons\": [\"star\", \"lock\"]], \"All\""
        let left = try control(titles), right = try control(titles, rightToLeft: true)
        XCTAssertEqual(left.icons.count, 2)
        for (a, b) in zip(left.icons, right.icons) {
            XCTAssertEqual(a.name, b.name)
            XCTAssertEqual(a.rect.minX, 400 - b.rect.maxX, accuracy: 1e-6)
        }
    }

    func testCrowdedIconsAreMirrored() throws {
        let crowded = try control("[\"id\": \"mail\", \"title\": \"Mail\", \"icons\": [\"a\", \"b\", \"c\", \"d\"]], \"All\"", width: 60)
        let crowdedRTL = try control("[\"id\": \"mail\", \"title\": \"Mail\", \"icons\": [\"a\", \"b\", \"c\", \"d\"]], \"All\"", width: 60, rightToLeft: true)
        XCTAssertEqual(crowded.width, 60)
        XCTAssertEqual(crowded.icons.count, 4)
        XCTAssertEqual(crowdedRTL.icons.count, 4)
        for (a, b) in zip(crowded.icons, crowdedRTL.icons) {
            XCTAssertEqual(a.rect.minX, 60 - b.rect.maxX, accuracy: 1e-6)
        }
    }
}
