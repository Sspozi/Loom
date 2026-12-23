import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class TestPlayer: LoomHostedLayer {
    let layer = CALayer()
    let key: String
    let playbackVisibleAncestorID: String?
    var playable: [Bool] = []
    static var live = 0

    init(key: String, playbackVisibleAncestorID: String? = nil) {
        self.key = key
        self.playbackVisibleAncestorID = playbackVisibleAncestorID
        TestPlayer.live += 1
    }

    deinit { TestPlayer.live -= 1 }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
    var playsMedia: Bool { true }
    func setPlayable(_ playable: Bool) { self.playable.append(playable) }
}

private final class TestNativePlayer: LoomNativePlaybackControl {
    let view = NSView(frame: .zero)
    var playable: [Bool] = []

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    func setPlayable(_ playable: Bool) { self.playable.append(playable) }
}

final class HostedPlaybackTests: XCTestCase {
    func testHostedPlayersFollowTheVisibleRectAndStopWhenReplaced() throws {
        var made: [TestPlayer] = []
        weak var weakView: LoomView?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("state k = \"peerStatus:1\"\nVStack(spacing: 0) { Spacer().frame(height: 100); Media(k).frame(width: 16, height: 16) }").encoded())
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 200), rendersInitially: false)
            view.hostedLayers = { element in
                let player = TestPlayer(key: element.style.image)
                made.append(player)
                return player
            }
            let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            view.updateNow()
            let first = try XCTUnwrap(made.first)
            XCTAssertEqual(view.renderer.playingHosts.count, 1)
            XCTAssertTrue(view.renderer.hasPlayableMedia)
            XCTAssertEqual(first.playable, [], "a window that is not key never starts playback")
            view.renderer.updateInlinePlayback(visible: view.bounds)
            XCTAssertEqual(first.playable, [true])
            view.renderer.updateInlinePlayback(visible: view.bounds)
            XCTAssertEqual(first.playable, [true], "unchanged playback is not re-applied")
            view.renderer.updateInlinePlayback(visible: CGRect(x: 0, y: 40, width: 400, height: 50))
            XCTAssertEqual(first.playable, [true], "a layer just outside the visible rect keeps playing (hysteresis)")
            view.renderer.updateInlinePlayback(visible: CGRect(x: 0, y: 1000, width: 400, height: 50))
            XCTAssertEqual(first.playable, [true, false], "a layer far outside the visible rect pauses")
            view.renderer.updateInlinePlayback(visible: view.bounds)
            view.renderer.updateInlinePlayback(visible: nil)
            XCTAssertEqual(first.playable, [true, false, true, false], "no visible rect (hidden, not key) pauses")
            view.renderer.updateInlinePlayback(visible: view.bounds)
            view.runtime.set("k", .string("peerStatus:2"))
            view.updateNow()
            XCTAssertEqual(made.count, 2)
            XCTAssertEqual(first.playable.last, false, "the replaced player is paused")
            XCTAssertNil(first.layer.superlayer)
            XCTAssertEqual(view.renderer.playingHosts.count, 1)
            weakView = view
            let replacement = try XCTUnwrap(made.last)
            view.renderer.updateInlinePlayback(visible: view.bounds)
            XCTAssertEqual(replacement.playable.last, true)
            window.contentView = nil
            XCTAssertEqual(replacement.playable.last, false)
            window.close()
        }
        made.removeAll()
        let end = Date().addingTimeInterval(5)
        while Date() < end, weakView != nil || TestPlayer.live > 0 {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(weakView)
        XCTAssertEqual(TestPlayer.live, 0, "hosted players end with their view")
    }


    func testVisibleAncestorPlaybackUsesTheRowEdgeWithoutKeyFocusOrHysteresis() throws {
        let source = """
        ScrollView {
            VStack(spacing: 0) {
                Spacer().frame(height: 126)
                ZStack(alignment: .leading) {
                    Spacer().frame(width: 360, height: 42)
                    Media("preview").frame(width: 30, height: 30).id("thumbnail")
                }.id("row")
                Spacer().frame(height: 200)
            }.fillWidth()
        }.fillHeight()
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let frame = CGRect(x: 0, y: 0, width: 360, height: 100)
        let view = LoomView(document: document, frame: frame, rendersInitially: false)
        view.hostedViewsFollowScroll = true
        var player: TestPlayer?
        view.hostedLayers = { element in
            let next = TestPlayer(key: element.style.image, playbackVisibleAncestorID: "row")
            player = next
            return next
        }
        view.updateNow()
        view.refreshInlinePlayback()
        XCTAssertEqual(player?.playable, [])
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        XCTAssertFalse(window.isKeyWindow)
        let scroller = try XCTUnwrap(view.firstScroll())

        func scroll(to y: CGFloat) {
            view.scroll(scroller, by: y - scroller.scrollOffset.y)
            view.refreshInlinePlayback()
        }

        scroll(to: 26)
        let mounted = try XCTUnwrap(player)
        XCTAssertEqual(mounted.playable, [])
        scroll(to: 27)
        let thumbnail = try XCTUnwrap(view.element(id: "thumbnail"))
        XCTAssertGreaterThan(view.rect(of: thumbnail).minY, frame.maxY)
        XCTAssertEqual(mounted.playable.last, true)
        let updates = mounted.playable.count
        view.refreshInlinePlayback()
        XCTAssertGreaterThan(mounted.playable.count, updates)

        scroll(to: 26)
        XCTAssertEqual(mounted.playable.last, false)
        scroll(to: 27)
        XCTAssertEqual(mounted.playable.last, true)
        window.contentView = nil
        XCTAssertEqual(mounted.playable.last, false)
    }

    func testVisibleAncestorPlaybackClipsThroughNestedScrollViews() throws {
        let source = """
        VStack {
            ScrollView(.horizontal) {
                Spacer().frame(width: 60)
                ZStack {
                    Spacer().frame(width: 42, height: 40)
                    Media("first").frame(width: 20, height: 20)
                }.id("row")
            }.frame(width: 60, height: 40).id("strip")
        }
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let frame = CGRect(x: 0, y: 0, width: 360, height: 100)
        let view = LoomView(document: document, frame: frame, rendersInitially: false)
        let player = TestPlayer(key: "first", playbackVisibleAncestorID: "row")
        view.hostedLayers = { _ in player }
        view.updateNow()
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let strip = try XCTUnwrap(view.element(id: "strip"))
        view.refreshInlinePlayback()
        XCTAssertTrue(player.playable.isEmpty)
        view.scroll(strip, byX: 1)
        view.refreshInlinePlayback()
        XCTAssertEqual(player.playable.last, true)
        view.scroll(strip, byX: -1)
        view.refreshInlinePlayback()
        XCTAssertEqual(player.playable.last, false)
    }

    func testHostedPlayersStartWhileScrollingWithinTheStartBudget() throws {
        let rows = (0 ..< 60).map { "Media(\"cell\($0)\").frame(width: 30, height: 30).id(\"cell\($0)\")" }.joined(separator: "\n")
        let source = "ScrollView { VStack(spacing: 10) {\n\(rows)\n}.fillWidth() }.fillHeight()"
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let view = LoomView(document: document, frame: frame, rendersInitially: false)
        view.pacesHostedStartsWhileScrolling = true
        var players: [String: TestPlayer] = [:]
        view.hostedLayers = { element in
            let player = TestPlayer(key: element.style.image)
            players[element.style.image] = player
            return player
        }
        var now: CFTimeInterval = 1000
        view.renderer.hostedStartClock = { now }
        let assumed = LoomFrameClock.assumeVisible
        LoomFrameClock.assumeVisible = true
        defer { LoomFrameClock.assumeVisible = assumed }
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.updateNow()
        view.refreshInlinePlayback()
        let scroller = try XCTUnwrap(view.firstScroll())
        var maxStartsPerPass = 0
        var firstVisible: [String: CFTimeInterval] = [:]
        for _ in 0 ..< 82 {
            now += 1.0 / 120
            let before = players.values.reduce(0) { $0 + $1.playable.filter { $0 }.count }
            view.scroll(scroller, by: 2)
            view.refreshInlinePlayback()
            let after = players.values.reduce(0) { $0 + $1.playable.filter { $0 }.count }
            maxStartsPerPass = max(maxStartsPerPass, after - before)
            for i in 0 ..< 60 {
                guard let element = view.element(id: "cell\(i)") else { continue }
                if view.rect(of: element).intersects(view.visibleRect) {
                    if firstVisible["cell\(i)"] == nil { firstVisible["cell\(i)"] = now }
                } else {
                    firstVisible["cell\(i)"] = nil
                }
            }
        }
        let settled = firstVisible.filter { now - $0.value > LoomView.hostedStartDwell + 0.05 }.map { $0.key }
        XCTAssertFalse(settled.isEmpty)
        for key in settled {
            XCTAssertEqual(players[key]?.playable.last, true, "\(key) stayed visible while scrolling and starts before the scroll ends")
        }
        XCTAssertLessThanOrEqual(maxStartsPerPass, LoomView.hostedStartsPerScrollPass, "starts while scrolling stay within the per-pass budget")
        let fresh = firstVisible.filter { now - $0.value < LoomView.hostedStartDwell * 0.5 }.map { $0.key }
        XCTAssertFalse(fresh.isEmpty)
        for key in fresh {
            XCTAssertNotEqual(players[key]?.playable.last, true, "\(key) just scrolled in and waits for the dwell")
        }
        now += LoomView.hostedStartHold + 0.2
        view.refreshInlinePlayback()
        for key in firstVisible.keys {
            XCTAssertEqual(players[key]?.playable.last, true, "\(key) plays once scrolling stops")
        }
    }

    func testHostedPlayersWaitWhileTheScrollOutrunsAStart() throws {
        let rows = (0 ..< 200).map { "Media(\"cell\($0)\").frame(width: 30, height: 30).id(\"cell\($0)\")" }.joined(separator: "\n")
        let source = "ScrollView { VStack(spacing: 10) {\n\(rows)\n}.fillWidth() }.fillHeight()"
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let view = LoomView(document: document, frame: frame, rendersInitially: false)
        view.pacesHostedStartsWhileScrolling = true
        var players: [String: TestPlayer] = [:]
        view.hostedLayers = { element in
            let player = TestPlayer(key: element.style.image)
            players[element.style.image] = player
            return player
        }
        var now: CFTimeInterval = 1000
        view.renderer.hostedStartClock = { now }
        let assumed = LoomFrameClock.assumeVisible
        LoomFrameClock.assumeVisible = true
        defer { LoomFrameClock.assumeVisible = assumed }
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.updateNow()
        view.refreshInlinePlayback()
        let scroller = try XCTUnwrap(view.firstScroll())
        let initial = Set(players.filter { $0.value.playable.last == true }.map { $0.key })
        var startsWhileFast = 0
        for _ in 0 ..< 72 {
            now += 1.0 / 120
            view.scroll(scroller, by: 12)
            view.refreshInlinePlayback()
            startsWhileFast += players.filter { !initial.contains($0.key) && $0.value.playable.last == true }.count
            RunLoop.current.run(until: Date())
        }
        XCTAssertEqual(startsWhileFast, 0, "a scroll that carries a cell out before it could start starts nothing")
        now += LoomView.hostedStartHold + 0.2
        view.refreshInlinePlayback()
        var visible = 0
        for i in 0 ..< 200 {
            guard let element = view.element(id: "cell\(i)"), view.rect(of: element).intersects(view.visibleRect) else { continue }
            visible += 1
            XCTAssertEqual(players["cell\(i)"]?.playable.last, true, "cell\(i) plays once scrolling stops")
        }
        XCTAssertGreaterThan(visible, 0)
    }

    func testNativePlaybackControlsPlayOnlyInTheViewportAndPaceStartsWhileScrolling() throws {
        let rows = (0 ..< 60).map { "Media(\"cell\($0)\").frame(width: 30, height: 30).id(\"cell\($0)\")" }.joined(separator: "\n")
        let source = "ScrollView { VStack(spacing: 10) {\n\(rows)\n}.fillWidth() }.fillHeight()"
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let view = LoomView(document: document, frame: frame, rendersInitially: false)
        view.pacesHostedStartsWhileScrolling = true
        var players: [String: TestNativePlayer] = [:]
        view.media = { element, _ in
            let player = TestNativePlayer()
            players[element.style.image] = player
            return player
        }
        var now: CFTimeInterval = 1000
        view.renderer.hostedStartClock = { now }
        let assumed = LoomFrameClock.assumeVisible
        LoomFrameClock.assumeVisible = true
        defer { LoomFrameClock.assumeVisible = assumed }
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.updateNow()
        view.refreshInlinePlayback()
        XCTAssertGreaterThan(players.count, 10)

        func visible(_ key: String) -> Bool {
            guard let element = view.element(id: key) else { return false }
            return view.rect(of: element).intersects(view.visibleRect)
        }
        let shown = players.keys.filter(visible)
        XCTAssertFalse(shown.isEmpty)
        for key in shown {
            XCTAssertEqual(players[key]?.playable.last, true, "\(key) is visible and starts at once without scrolling")
        }
        for (key, player) in players where !visible(key) && !shown.contains(key) {
            XCTAssertNotEqual(player.playable.last, true, "\(key) is mounted below the viewport and does not play")
        }

        let scroller = try XCTUnwrap(view.firstScroll())
        var maxStartsPerPass = 0
        var firstVisible: [String: CFTimeInterval] = [:]
        for _ in 0 ..< 82 {
            now += 1.0 / 120
            let before = players.values.reduce(0) { $0 + $1.playable.filter { $0 }.count }
            view.scroll(scroller, by: 2)
            view.refreshInlinePlayback()
            let after = players.values.reduce(0) { $0 + $1.playable.filter { $0 }.count }
            maxStartsPerPass = max(maxStartsPerPass, after - before)
            for key in players.keys {
                if visible(key) {
                    if firstVisible[key] == nil { firstVisible[key] = now }
                } else {
                    firstVisible[key] = nil
                }
            }
        }
        XCTAssertLessThanOrEqual(maxStartsPerPass, LoomView.hostedStartsPerScrollPass, "native starts while scrolling stay within the per-pass budget")
        let leftViewport = shown.filter { !visible($0) }
        XCTAssertFalse(leftViewport.isEmpty)
        for key in leftViewport {
            XCTAssertEqual(players[key]?.playable.last, false, "\(key) left the viewport and stops")
        }
        now += LoomView.hostedStartHold + 0.2
        view.refreshInlinePlayback()
        for key in firstVisible.keys {
            XCTAssertEqual(players[key]?.playable.last, true, "\(key) plays once scrolling stops")
        }
        window.contentView = nil
        view.refreshInlinePlayback()
        for key in firstVisible.keys {
            XCTAssertEqual(players[key]?.playable.last, false, "\(key) stops when its view leaves the window")
        }
    }

    func testHostedStartsSkipCellsThatLeaveBeforeTheirFirstFrame() {
        let renderer = Renderer(theme: .light, root: CALayer())
        let visible = CGRect(x: 0, y: 0, width: 200, height: 400)
        let top = CGRect(x: 0, y: 10, width: 30, height: 30)
        let bottom = CGRect(x: 0, y: 340, width: 30, height: 30)
        renderer.hostedScrollVelocity = .zero
        XCTAssertFalse(renderer.leavesBeforeFirstFrame(top, visible: visible))
        renderer.hostedScrollVelocity = CGPoint(x: 0, y: 400)
        XCTAssertTrue(renderer.leavesBeforeFirstFrame(top, visible: visible), "a cell about to scroll out at the top is not started")
        XCTAssertFalse(renderer.leavesBeforeFirstFrame(bottom, visible: visible), "a cell that just entered at the bottom starts")
        renderer.hostedScrollVelocity = CGPoint(x: 0, y: -400)
        XCTAssertFalse(renderer.leavesBeforeFirstFrame(top, visible: visible))
        XCTAssertTrue(renderer.leavesBeforeFirstFrame(bottom, visible: visible), "scrolling up, a cell at the bottom edge is about to leave")
    }

    func testHostedPlayersInAnAboveNativesSubtreePlayWhileTheirRaisedFrameIsVisible() throws {
        var made: [TestPlayer] = []
        let doc = try Document(data: LoomCompiler.compile("VStack(spacing: 0) { Spacer().frame(height: 100); ZStack(alignment: .topLeading) { Media(\"x\").frame(width: 16, height: 16) }.frame(width: 16, height: 16).aboveNatives() }").encoded())
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 200), rendersInitially: false)
        view.hostedLayers = { element in
            let player = TestPlayer(key: element.style.image)
            made.append(player)
            return player
        }
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        let player = try XCTUnwrap(made.first)
        view.renderer.updateInlinePlayback(visible: view.bounds)
        XCTAssertEqual(player.playable, [true])
        view.renderer.updateInlinePlayback(visible: CGRect(x: 0, y: 1000, width: 400, height: 50))
        XCTAssertEqual(player.playable, [true, false])
        window.contentView = nil
        window.close()
    }

    func testHostedPlayersFollowScaledAndOffsetContainers() throws {
        var made: [String: TestPlayer] = [:]
        let doc = try Document(data: LoomCompiler.compile("""
        state shift = 0
        state zoom = 1
        state own = 0
        VStack(spacing: 0, alignment: .leading) {
            VStack(spacing: 0, alignment: .leading) {
                VStack(spacing: 0) { Media("inner").frame(width: 16, height: 16) }.frame(width: 100, height: 100)
            }.offset(y: shift).scale(zoom)
            Media("leaf").frame(width: 16, height: 16).offset(y: own)
            Spacer()
        }
        """).encoded())
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 2000), rendersInitially: false)
        view.hostedLayers = { element in
            let player = TestPlayer(key: element.style.image)
            made[element.style.image] = player
            return player
        }
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer {
            window.contentView = nil
            window.close()
        }
        func playing(y: CGFloat, height: CGFloat) -> [String] {
            view.updateNow()
            view.renderer.updateInlinePlayback(visible: nil)
            view.renderer.updateInlinePlayback(visible: CGRect(x: 0, y: y, width: 400, height: height))
            return made.filter { $0.value.playable.last == true }.keys.sorted()
        }
        XCTAssertEqual(playing(y: 0, height: 90), ["inner"])
        XCTAssertEqual(playing(y: 100, height: 16), ["leaf"])
        view.runtime.set("shift", .int(1000))
        XCTAssertEqual(playing(y: 0, height: 90), [])
        XCTAssertEqual(playing(y: 1000, height: 90), ["inner"])
        view.runtime.set("shift", .int(0))
        XCTAssertEqual(playing(y: 0, height: 90), ["inner"])
        view.runtime.set("own", .int(500))
        XCTAssertEqual(playing(y: 100, height: 16), [])
        XCTAssertEqual(playing(y: 600, height: 16), ["leaf"])
        XCTAssertEqual(playing(y: 20, height: 15), [])
        view.runtime.set("zoom", .int(4))
        XCTAssertEqual(playing(y: 20, height: 15), ["inner"])
    }

    func testRemovedHostsLeaveTheListAndAreReleased() throws {
        func settle() {
            let end = Date().addingTimeInterval(5)
            while Date() < end, TestPlayer.live > 0 { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
            XCTAssertEqual(TestPlayer.live, 0)
        }
        settle()
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("""
            state rows = [1, 2, 3]
            VStack(spacing: 0) { for r in rows key r { Media("p\\(r)").frame(width: 16, height: 16) } }
            """).encoded())
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 400), rendersInitially: false)
            view.hostedLayers = { TestPlayer(key: $0.style.image) }
            for rows in [[1, 2, 3], [2, 3], [3, 2, 4, 5], [5], [], [6, 1], [1, 7, 6, 8], [8, 1]] {
                autoreleasepool {
                    view.runtime.set("rows", .list(rows.map { .int($0) }))
                    view.updateNow()
                    view.renderer.updateInlinePlayback(visible: view.bounds)
                }
                let hosts = view.renderer.playingHosts
                XCTAssertEqual(hosts.compactMap { ($0.hosted as? TestPlayer)?.key }.sorted(), rows.map { "p\($0)" }.sorted())
                XCTAssertEqual(hosts.map(\.playingHostIndex), Array(hosts.indices))
                XCTAssertEqual(TestPlayer.live, rows.count)
            }
        }
        settle()
    }

    func testHostsRemovedWithAnExitTransitionLeaveTheListAndPause() throws {
        var made: [String: TestPlayer] = [:]
        let doc = try Document(data: LoomCompiler.compile("""
        state rows = [1, 2]
        VStack(spacing: 0) { for r in rows key r { Media("p\\(r)").frame(width: 16, height: 16).transition("|fade") } }
        """).encoded())
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 400), rendersInitially: false)
        view.hostedLayers = { element in
            let player = TestPlayer(key: element.style.image)
            made[element.style.image] = player
            return player
        }
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer {
            window.contentView = nil
            window.close()
        }
        view.updateNow()
        CATransaction.flush()
        view.renderer.updateInlinePlayback(visible: view.bounds)
        XCTAssertEqual(made["p1"]?.playable, [true])
        view.runtime.set("rows", .list([.int(2)]))
        view.updateNow()
        CATransaction.flush()
        let deadline = Date().addingTimeInterval(5)
        while view.renderer.playingHosts.count > 1, Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(view.renderer.playingHosts.compactMap { ($0.hosted as? TestPlayer)?.key }, ["p2"])
        XCTAssertEqual(made["p1"]?.playable.last, false)
    }

    func testHostedPlayersFollowRowEditsAndMovedContainers() throws {
        var made: [String: TestPlayer] = [:]
        let doc = try Document(data: LoomCompiler.compile("""
        state rows = [1, 2, 3]
        state gap = 0
        state size = 16
        VStack(spacing: 0, alignment: .leading) {
            Spacer().frame(height: gap)
            VStack(spacing: 0, alignment: .leading) {
                for r in rows key r { VStack(spacing: 0) { Media("p\\(r)").frame(width: 16, height: size) }.frame(width: 16, height: 100) }
            }
            Spacer()
        }
        """).encoded())
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 2000), rendersInitially: false)
        view.hostedLayers = { element in
            let player = TestPlayer(key: element.style.image)
            made[element.style.image] = player
            return player
        }
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer {
            window.contentView = nil
            window.close()
        }
        func playing(_ rows: [Int], y: CGFloat, height: CGFloat) -> [Int] {
            view.runtime.set("rows", .list(rows.map { .int($0) }))
            view.updateNow()
            view.renderer.updateInlinePlayback(visible: nil)
            view.renderer.updateInlinePlayback(visible: CGRect(x: 0, y: y, width: 400, height: height))
            return rows.filter { made["p\($0)"]?.playable.last == true }
        }
        XCTAssertEqual(playing([1, 2, 3], y: 90, height: 60), [2])
        let generation = LoomLayer.geometryGeneration
        XCTAssertEqual(playing([1, 2, 3, 4], y: 290, height: 60), [4])
        XCTAssertEqual(playing([1, 2, 3], y: 290, height: 60), [])
        XCTAssertEqual(made["p4"]?.playable.last, false)
        XCTAssertEqual(LoomLayer.geometryGeneration, generation)
        XCTAssertEqual(playing([5, 1, 2, 3], y: 190, height: 60), [2])
        XCTAssertEqual(playing([1, 2, 3], y: 190, height: 60), [3])
        XCTAssertEqual(playing([3, 1, 2], y: 0, height: 60), [3])
        view.runtime.set("gap", .int(100))
        XCTAssertEqual(playing([3, 1, 2], y: 0, height: 60), [])
        XCTAssertEqual(playing([3, 1, 2], y: 90, height: 60), [3])
        XCTAssertEqual(playing([3, 1, 2], y: 160, height: 30), [])
        view.runtime.set("size", .int(80))
        XCTAssertEqual(playing([3, 1, 2], y: 160, height: 15), [3])
    }

    func testPlayingHostsMatchTheVisibleCellsWhileALazyGridScrollsAndChanges() throws {
        for paced in [false, true] {
            let view = LoomView(document: try Document(data: LoomCompiler.compile("""
            state rows = []
            state big = 0
            ScrollView {
                LazyGrid(columns: 4, spacing: 6, rowSpacing: 6) {
                    for r in rows key r { ZStack { Media("p\\(r)").frame(width: big == r ? 50 : 40, height: big == r ? 50 : 40) }.frame(height: 50) }
                }
            }.fillHeight()
            """).encoded()), frame: CGRect(x: 0, y: 0, width: 220, height: 200), rendersInitially: false)
            view.pacesHostedStartsWhileScrolling = paced
            let players = NSMapTable<NSString, TestPlayer>.strongToWeakObjects()
            view.hostedLayers = { element in
                let player = TestPlayer(key: element.style.image)
                players.setObject(player, forKey: element.style.image as NSString)
                return player
            }
            var now: CFTimeInterval = 1000
            view.renderer.hostedStartClock = { now }
            let assumed = LoomFrameClock.assumeVisible
            LoomFrameClock.assumeVisible = true
            defer { LoomFrameClock.assumeVisible = assumed }
            let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            defer { window.close() }
            var rows = Array(1 ... 400)
            view.runtime.set("rows", .list(rows.map { .int($0) }))
            view.updateNow()
            view.refreshInlinePlayback()
            let scroller = try XCTUnwrap(view.firstScroll())
            var random = SystemRandomNumberGenerator()
            var playing: Set<Int> = []
            var kept = 0
            for step in 0 ..< 400 {
                now += 1.0 / 120
                if step % 23 == 22 {
                    rows.remove(at: Int.random(in: 0 ..< rows.count, using: &random))
                    view.runtime.set("rows", .list(rows.map { .int($0) }))
                    view.updateNow()
                }
                if step % 17 == 16 {
                    view.runtime.set("big", .int(rows[Int.random(in: 0 ..< 60, using: &random)]))
                    view.updateNow()
                }
                let slack = view.renderer.activeSlack
                view.scroll(scroller, by: CGFloat(Int.random(in: -6 ... 14, using: &random)))
                view.refreshInlinePlayback()
                if let slack, slack === view.renderer.activeSlack { kept += 1 }
                let visible = view.visibleRect
                let near = visible.insetBy(dx: -visible.width * 0.5, dy: -max(200, visible.height * 0.5))
                var current: Set<Int> = []
                for host in view.renderer.playingHosts {
                    guard let player = host.hosted as? TestPlayer, let row = Int(player.key.dropFirst()), let layer = view.layer else { continue }
                    let rect = host.convert(host.bounds, to: layer)
                    if host.hostedPlaying { current.insert(row) }
                    XCTAssertEqual(player.playable.last ?? false, host.hostedPlaying)
                    if paced {
                        if !rect.intersects(visible) { XCTAssertFalse(host.hostedPlaying, "step \(step) row \(row)") }
                    } else {
                        XCTAssertEqual(host.hostedPlaying, rect.intersects(playing.contains(row) ? near : visible), "step \(step) row \(row)")
                    }
                }
                playing = current
            }
            XCTAssertGreaterThan(kept, 100)
            now += LoomView.hostedStartHold + 0.2
            view.refreshInlinePlayback()
            for host in view.renderer.playingHosts where host.convert(host.bounds, to: view.layer).intersects(view.visibleRect) {
                XCTAssertTrue(host.hostedPlaying)
            }
        }
    }

    func testStillHostedLayersRegisterNoPlayback() throws {
        final class Still: LoomHostedLayer {
            let layer = CALayer()
            func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
        }
        let doc = try Document(data: LoomCompiler.compile("VStack { Media(\"x\").frame(width: 16, height: 16) }").encoded())
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        view.hostedLayers = { _ in Still() }
        view.updateNow()
        XCTAssertEqual(view.renderer.playingHosts.count, 0)
        XCTAssertFalse(view.renderer.hasPlayableMedia)
    }
}
