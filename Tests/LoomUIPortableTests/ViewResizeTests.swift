import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class ViewResizeTests: XCTestCase {
    private func widen(_ resize: inout LoomLiveResize, from width: CGFloat = 300, to newWidth: CGFloat = 301, isLive: Bool = true, keepsLayout: Bool = false) -> LoomLiveResize.TextStep {
        resize.resizeWidth(from: width, to: newWidth, isLive: isLive, keepsLayout: keepsLayout)
    }

    private func end(_ resize: inout LoomLiveResize, relayout: Bool = true, rowsWaited: Bool = false, committed: Bool = true) -> (forgetsWidths: Bool, followUp: LoomLiveResize.FollowUp) {
        resize.end(relayout: relayout, rowsWaited: rowsWaited, committed: committed)
    }

    private func runtime(_ source: String) throws -> LoomRuntime {
        LoomRuntime(document: try LoomCompiler.compile(source))
    }

    func testALiveResizeForgetsTextWidthsOnceWhenItEnds() {
        var resize = LoomLiveResize()
        XCTAssertFalse(resize.isRunning)
        for _ in 0..<2 {
            resize.begin()
            XCTAssertTrue(resize.isRunning)
            XCTAssertEqual(widen(&resize), .startResizing)
            XCTAssertEqual(widen(&resize, from: 301, to: 302), .none)
            XCTAssertEqual(widen(&resize, from: 302, to: 300), .none)
            XCTAssertTrue(end(&resize).forgetsWidths)
            XCTAssertFalse(resize.isRunning)
            XCTAssertFalse(end(&resize).forgetsWidths)
        }
    }

    func testALiveResizeThatKeepsTheWidthForgetsNothing() {
        var resize = LoomLiveResize()
        resize.begin()
        XCTAssertEqual(widen(&resize, from: 300, to: 300), .none)
        XCTAssertFalse(end(&resize).forgetsWidths)
        XCTAssertEqual(widen(&resize, from: 300, to: 300, isLive: false), .none)
    }

    func testOutsideALiveResizeEveryNewWidthForgetsTheOldOnesAtOnce() {
        var resize = LoomLiveResize()
        XCTAssertEqual(widen(&resize, isLive: false), .forgetWidths)
        XCTAssertEqual(widen(&resize, from: 301, to: 300, isLive: false), .forgetWidths)
        XCTAssertFalse(end(&resize).forgetsWidths)
    }

    func testAKeptLayoutKeepsTextWidthsExceptAfterALiveResize() {
        var resize = LoomLiveResize()
        XCTAssertEqual(widen(&resize, isLive: false, keepsLayout: true), .none)
        XCTAssertFalse(end(&resize).forgetsWidths)
        XCTAssertEqual(widen(&resize, keepsLayout: true), .startResizing)
        XCTAssertTrue(end(&resize).forgetsWidths)
    }

    func testAWidthFromBeforeTheBeginningDoesNotCount() {
        var resize = LoomLiveResize()
        XCTAssertEqual(widen(&resize), .startResizing)
        XCTAssertFalse(resize.isRunning)
        resize.begin()
        XCTAssertFalse(end(&resize).forgetsWidths)
        XCTAssertEqual(widen(&resize), .startResizing)
        resize.begin()
        XCTAssertEqual(widen(&resize), .startResizing)
    }

    func testTheEndLaysOutRowsThatWaitedAndOtherwiseOnlyCatchesUp() {
        for changesWidth in [true, false] {
            for (relayout, rowsWaited, committed, followUp) in [
                (true, true, true, LoomLiveResize.FollowUp.update), (true, true, false, .refresh), (true, false, true, .refresh), (true, false, false, .refresh),
                (false, true, true, .none), (false, true, false, .none), (false, false, true, .none), (false, false, false, .none),
            ] {
                var resize = LoomLiveResize()
                resize.begin()
                if changesWidth { XCTAssertEqual(widen(&resize), .startResizing) }
                let end = end(&resize, relayout: relayout, rowsWaited: rowsWaited, committed: committed)
                XCTAssertEqual(end.followUp, followUp, "\(relayout) \(rowsWaited) \(committed)")
                XCTAssertEqual(end.forgetsWidths, changesWidth)
                XCTAssertFalse(resize.isRunning)
            }
        }
    }

    func testAnotherWindowEndsWhatIsLeftOfALiveResize() {
        var resize = LoomLiveResize()
        XCTAssertFalse(resize.isLeftOver(inLiveResize: false, visibleResizeOnly: false))
        XCTAssertTrue(resize.isLeftOver(inLiveResize: false, visibleResizeOnly: true))
        XCTAssertFalse(resize.isLeftOver(inLiveResize: true, visibleResizeOnly: true))
        resize.begin()
        XCTAssertTrue(resize.isLeftOver(inLiveResize: false, visibleResizeOnly: false))
        XCTAssertFalse(resize.isLeftOver(inLiveResize: true, visibleResizeOnly: false))
        _ = end(&resize)
        XCTAssertFalse(resize.isLeftOver(inLiveResize: false, visibleResizeOnly: false))
        XCTAssertEqual(widen(&resize), .startResizing)
        XCTAssertTrue(resize.isLeftOver(inLiveResize: false, visibleResizeOnly: false))
        XCTAssertFalse(resize.isLeftOver(inLiveResize: true, visibleResizeOnly: false))
    }

    func testRowsAreLaidOutALittleFartherThanTheyAreDrawn() {
        XCTAssertEqual(LoomLiveResize.margin(createMargin: 0), 250)
        XCTAssertEqual(LoomLiveResize.margin(createMargin: 200), 250)
        XCTAssertEqual(LoomLiveResize.margin(createMargin: 201), 251)
        XCTAssertEqual(LoomLiveResize.margin(createMargin: 32_768), 32_818)
    }

    func testRowsWaitOnlyWhileNoVerticalScrollViewAroundAListMoves() throws {
        let rows = "for i in range(3) key i { Rect().frame(width: 20, height: 20) }"
        let runtime = try runtime("""
        VStack {
            ScrollView { List { \(rows) } }.id("chats")
            ScrollView {
                VStack {
                    ScrollView(.horizontal) { HList { \(rows) } }.id("strip")
                    List { \(rows) }
                }
            }.id("page")
            List { \(rows) }
        }
        """)
        XCTAssertEqual(runtime.lazyForEaches.count, 4)
        var asked: [String] = []
        func mayWait(moving: String) -> Bool {
            asked = []
            return LoomLiveResize.rowsMayWait(in: runtime.lazyForEaches) { scroll in
                asked.append(scroll.style.id)
                return scroll.style.id == moving
            }
        }
        XCTAssertTrue(mayWait(moving: "nothing"))
        XCTAssertEqual(asked, ["chats", "page", "page"])
        XCTAssertTrue(mayWait(moving: "strip"))
        XCTAssertFalse(mayWait(moving: "page"))
        XCTAssertEqual(asked, ["chats", "page"])
        XCTAssertFalse(mayWait(moving: "chats"))
        XCTAssertEqual(asked, ["chats"])
        XCTAssertTrue(LoomLiveResize.rowsMayWait(in: []) { _ in true })
    }

    func testANewSizeForcesTheUpdateUnlessADrawnViewKeepsItsLayout() {
        for (keepsLayout, committed, forces) in [(false, true, true), (false, false, true), (true, false, true), (true, true, false)] {
            XCTAssertEqual(LoomSizeChange(keepsLayout: keepsLayout, committed: committed, passes: 0).forcesUpdate, forces, "\(keepsLayout) \(committed)")
        }
    }

    func testASizeThatTheHostAlreadyDrewIsNotDrawnAgain() {
        let change = LoomSizeChange(keepsLayout: false, committed: true, passes: 7)
        XCTAssertFalse(change.needsUpdate(hasHost: true, passes: 8))
        XCTAssertTrue(change.needsUpdate(hasHost: true, passes: 7))
        XCTAssertTrue(change.needsUpdate(hasHost: false, passes: 7))
        XCTAssertTrue(change.needsUpdate(hasHost: false, passes: 8))
    }

    func testADocumentLearnsTheSizeOfItsViewInWholePoints() throws {
        let states = "state wide = 1\nstate tall = 2\nRect()"
        let size = CGSize(width: 420.75, height: 520.5)
        for (meta, wide, tall) in [
            ("meta widthState = \"wide\"\nmeta heightState = \"tall\"\n", 420, 520), ("meta widthState = \"wide\"\n", 420, 2),
            ("meta heightState = \"tall\"\n", 1, 520), ("meta widthState = \"other\"\nmeta heightState = 3\n", 1, 2), ("", 1, 2),
        ] {
            let runtime = try runtime(meta + states)
            LoomSizeChange.publish(size, to: runtime)
            XCTAssertEqual(runtime.value(of: "wide"), .int(wide), meta)
            XCTAssertEqual(runtime.value(of: "tall"), .int(tall), meta)
        }
    }

    func testOnlyTheWallpaperIsPaintedAgainAndOnlyItsParentsAreVisited() throws {
        let runtime = try runtime("""
        VStack {
            HStack {
                Rect().id("wallpaper")
                Rect().id("neighbour")
            }.id("row")
            Rect().id("below")
        }.id("page")
        """)
        var elements: [Element] = [runtime.root]
        runtime.root.forEachDescendant { elements.append($0) }
        for element in elements {
            element.dirty = [.opacity]
            element.touched = false
            element.uniformPaint = true
        }
        let wallpaper = try XCTUnwrap(elements.first { $0.style.id == "wallpaper" })
        LoomSizeChange.repaint([wallpaper])
        var ancestors: [Element] = []
        var parent = wallpaper.parent
        while let element = parent {
            ancestors.append(element)
            parent = element.parent
        }
        XCTAssertTrue(ancestors.contains { $0.style.id == "page" })
        for element in elements {
            let isWallpaper = element === wallpaper
            XCTAssertEqual(element.dirty, isWallpaper ? [.opacity, .paint] : [.opacity], element.style.id)
            XCTAssertEqual(element.uniformPaint, !isWallpaper, element.style.id)
            XCTAssertEqual(element.touched, isWallpaper || ancestors.contains { $0 === element }, element.style.id)
        }
    }
}
