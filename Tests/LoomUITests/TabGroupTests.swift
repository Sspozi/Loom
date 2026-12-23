import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TabGroupTests: XCTestCase {
    var windows: [NSWindow] = []
    private var clock: TimeInterval = 100

    override func setUp() {
        LoomTabGroup.install()
        LoomTabGroup.reduceMotion = { false }
        LoomTabGroup.lensEnabled = { false }
        clock = 100
        LoomTabGroup.now = { [unowned self] in self.clock }
        LoomTabGroup.eventTime = { [unowned self] in self.clock }
    }

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        LoomTabGroup.reduceMotion = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        LoomTabGroup.lensEnabled = { !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
        LoomTabGroup.now = { ProcessInfo.processInfo.systemUptime }
        LoomTabGroup.eventTime = { NSApp.currentEvent?.timestamp ?? LoomTabGroup.now() }
    }

    func makeView(reorder: Bool = true, hidden: Bool = false, locked: Bool = false, meta: Bool = true) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile("""
        \(meta ? "meta tabGroup = \"tabs\"" : "")
        meta tabGroupState = "group"
        state locked = \(locked)
        state waiting = false
        state group = ["selected": 0, "reorder": \(reorder), "hidden": \(hidden)]
        state tabs = ["a", "b", "c", "d"]
        state log = ""
        on tabPreview(index, animated) { log = log + "p" + str(index) + ";" }
        on tabSelect(index, dragged) {
            log = log + "s" + str(index) + (dragged ? "d" : "") + ";"
            group = ["selected": index, "reorder": group.reorder, "hidden": group.hidden]
        }
        on tabRepeat(index) { log = log + "r" + str(index) + ";" }
        on tabReorder(from, to) { log = log + "m" + str(from) + str(to) + ";" }
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    for i in range(count(tabs)) key tabs[i] {
                        Rect().background("#ff0000").frame(width: 98, height: 40).margin(leading: 4 + i * 98, top: 4).id("tabs.item." + tabs[i])
                            .accessibility(tabs[i], role: "radioButton", value: i == group.selected)
                    }
                }.id("tabs.items").frame(width: 400, height: 48)
            }.id("tabs").frame(width: 400, height: 48).margin(leading: 0, top: 100)
                .accessibility("Tabs", role: "tabGroup").disabled(locked).busy(waiting)
        }
        """).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func event(_ view: LoomView, _ type: NSEvent.EventType, _ p: CGPoint, at time: TimeInterval) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: time, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func item(_ index: Int) -> CGPoint { CGPoint(x: 4 + CGFloat(index) * 98 + 49, y: 124) }

    private func click(_ view: LoomView, _ index: Int) {
        view.mouseDown(with: event(view, .leftMouseDown, item(index), at: clock))
        view.mouseUp(with: event(view, .leftMouseUp, item(index), at: clock))
    }

    private func drag(_ view: LoomView, from a: CGPoint, to b: CGPoint, hold: TimeInterval) {
        view.mouseDown(with: event(view, .leftMouseDown, a, at: clock))
        clock += hold
        let steps = 6
        for s in 1 ... steps {
            let p = CGPoint(x: a.x + (b.x - a.x) * CGFloat(s) / CGFloat(steps), y: a.y + (b.y - a.y) * CGFloat(s) / CGFloat(steps))
            view.mouseDragged(with: event(view, .leftMouseDragged, p, at: clock))
            clock += 0.016
        }
        view.mouseUp(with: event(view, .leftMouseUp, b, at: clock))
    }

    private func log(_ view: LoomView) -> String { view.runtime.value(of: "log")?.asString ?? "" }

    private func plugin(_ view: LoomView) -> LoomTabGroupPlugin? { view.plugin(LoomTabGroupPlugin.self) }

    func testThePluginAttachesOnlyToDocumentsThatNameAGroup() throws {
        XCTAssertNotNil(plugin(try makeView()))
        XCTAssertNil(plugin(try makeView(meta: false)))
    }

    func testTheGroupFindsItsItemsInOrder() throws {
        let view = try makeView()
        XCTAssertEqual(plugin(view)?.items.map(\.style.id), ["tabs.item.a", "tabs.item.b", "tabs.item.c", "tabs.item.d"])
    }

    func testTheLayoutMatchesTheLegacyFloatingTabBarSlots() {
        let layout = LoomTabGroupLayout(size: CGSize(width: 340, height: 48), count: 3, scale: 2)
        XCTAssertEqual(layout.itemFrames.map(\.minX), [4, 114.5, 225])
        XCTAssertEqual(layout.itemFrames.map(\.width), [110.5, 110.5, 111])
        XCTAssertEqual(layout.itemFrames.first?.minY, 4)
        XCTAssertEqual(layout.itemFrames.first?.height, 40)
        XCTAssertEqual(layout.selectionFrame(at: 0.5, lifted: true, nativeLens: false).height, 56)
        XCTAssertEqual(layout.selectionFrame(at: 0, lifted: true, nativeLens: true).width, 130.5)
    }

    func testRightToLeftSlotsStartAtTheTrailingEdgeAndFollowThePointer() throws {
        let layout = LoomTabGroupLayout(size: CGSize(width: 340, height: 48), count: 3, scale: 2, rightToLeft: true)
        XCTAssertEqual(layout.itemFrames.map(\.minX), [225.5, 115, 4])
        XCTAssertEqual(layout.position(at: layout.itemFrames[2].midX), 2)
        XCTAssertEqual(layout.position(at: layout.itemFrames[0].midX), 0)

        let view = try makeView(reorder: false)
        view.userInterfaceLayoutDirection = .rightToLeft
        view.applyLayoutDirection()
        view.updateNow()
        let mirrored = CGPoint(x: 400 - item(3).x, y: item(3).y)
        view.mouseDown(with: event(view, .leftMouseDown, mirrored, at: clock))
        view.mouseUp(with: event(view, .leftMouseUp, mirrored, at: clock))
        XCTAssertEqual(plugin(view)?.selectedIndex, 3)
        XCTAssertEqual(plugin(view)?.selectionFrame.minX ?? 0, 4, accuracy: 0.5)
    }

    func testAClickOnAnotherTabSelectsItAfterPreviewingItOnPress() throws {
        let view = try makeView()
        click(view, 2)
        XCTAssertEqual(log(view), "p2;s2;p-1;")
        XCTAssertEqual(plugin(view)?.selectedIndex, 2)
    }

    func testAClickOnTheSelectedTabIsARepeatClick() throws {
        let view = try makeView()
        click(view, 0)
        XCTAssertEqual(log(view), "p0;r0;p-1;")
    }

    func testPressDragReleaseSelectsTheTabUnderThePointerAndMarksItDragged() throws {
        let view = try makeView(reorder: false)
        drag(view, from: item(0), to: item(2), hold: 0.5)
        XCTAssertTrue(log(view).hasPrefix("p0;p1;"))
        XCTAssertTrue(log(view).contains("s2d;"))
        XCTAssertEqual(plugin(view)?.selectedIndex, 2)
    }

    func testAMoveUnderThreePointsStaysAClick() throws {
        let view = try makeView()
        drag(view, from: item(1), to: CGPoint(x: item(1).x + 2, y: item(1).y), hold: 0)
        XCTAssertEqual(log(view), "p1;s1;p-1;")
    }

    func testAQuickDragSelectsEvenWhenReorderingIsAllowed() throws {
        let view = try makeView()
        drag(view, from: item(0), to: item(3), hold: 0.1)
        XCTAssertTrue(log(view).contains("s3d;"))
        XCTAssertFalse(log(view).contains("m"))
    }

    func testHoldingForAQuarterSecondThenDraggingReorders() throws {
        let view = try makeView()
        drag(view, from: item(0), to: item(2), hold: 0.3)
        XCTAssertEqual(log(view), "p0;p-1;m02;")
        XCTAssertNil(plugin(view)?.gesture)
    }

    func testAReorderReleasedFarOutsideTheCapsuleIsCancelled() throws {
        let view = try makeView()
        drag(view, from: item(0), to: CGPoint(x: item(2).x, y: 20), hold: 0.3)
        XCTAssertEqual(log(view), "p0;p-1;")
        XCTAssertNil(plugin(view)?.gesture)
    }

    func testReorderIsOffWhenTheStateDisallowsIt() throws {
        let view = try makeView(reorder: false)
        drag(view, from: item(0), to: item(2), hold: 0.3)
        XCTAssertFalse(log(view).contains("m"))
        XCTAssertTrue(log(view).contains("s2d;"))
    }

    func testCancellingASelectionDragRestoresTheSelectedTab() throws {
        let view = try makeView()
        view.mouseDown(with: event(view, .leftMouseDown, item(0), at: clock))
        view.mouseDragged(with: event(view, .leftMouseDragged, item(2), at: clock))
        plugin(view)?.cancelSelection(animated: false)
        view.mouseUp(with: event(view, .leftMouseUp, item(2), at: clock))
        XCTAssertFalse(log(view).contains("s"))
        XCTAssertTrue(log(view).hasSuffix("p-1;"))
        XCTAssertEqual(plugin(view)?.selectedIndex, 0)
    }

    func testAHiddenGroupIgnoresPresses() throws {
        let view = try makeView(hidden: true)
        click(view, 2)
        XCTAssertEqual(log(view), "")
    }

    func testADisabledGroupIgnoresPressesAndCancelsAnActiveDrag() throws {
        let view = try makeView(locked: true)
        click(view, 2)
        XCTAssertEqual(log(view), "")
        XCTAssertFalse(plugin(view)?.hits(item(1)) ?? true)

        let enabled = try makeView()
        enabled.mouseDown(with: event(enabled, .leftMouseDown, item(0), at: clock))
        enabled.mouseDragged(with: event(enabled, .leftMouseDragged, item(2), at: clock))
        enabled.runtime.set("locked", .bool(true))
        enabled.updateNow()
        XCTAssertNil(plugin(enabled)?.gesture)
        enabled.mouseUp(with: event(enabled, .leftMouseUp, item(2), at: clock))
        XCTAssertFalse(log(enabled).contains("s"))
        XCTAssertFalse(log(enabled).contains("m"))
    }

    func testAGroupInsideABusyViewIgnoresPressesAndCancelsAnActiveDrag() throws {
        let view = try makeView()
        view.runtime.set("waiting", .bool(true))
        view.updateNow()
        click(view, 2)
        XCTAssertEqual(log(view), "")
        XCTAssertFalse(plugin(view)?.hits(item(1)) ?? true)

        let dragged = try makeView()
        dragged.mouseDown(with: event(dragged, .leftMouseDown, item(0), at: clock))
        dragged.mouseDragged(with: event(dragged, .leftMouseDragged, item(2), at: clock))
        dragged.runtime.set("waiting", .bool(true))
        dragged.updateNow()
        XCTAssertNil(plugin(dragged)?.gesture)
        dragged.mouseUp(with: event(dragged, .leftMouseUp, item(2), at: clock))
        XCTAssertFalse(log(dragged).contains("s"))
        XCTAssertFalse(log(dragged).contains("m"))
    }

    func testPressesOutsideTheCapsuleCornersFallThrough() throws {
        let view = try makeView()
        XCTAssertFalse(plugin(view)?.hits(CGPoint(x: 1, y: 101)) ?? true)
        XCTAssertTrue(plugin(view)?.hits(item(1)) ?? false)
    }

    func testThePreviewedTabGrowsWithoutTheLensAndNotUnderReduceMotion() throws {
        let view = try makeView()
        view.mouseDown(with: event(view, .leftMouseDown, item(1), at: clock))
        let pressed = try XCTUnwrap(plugin(view)?.items[1])
        XCTAssertEqual(plugin(view)?.transform(for: pressed).map { $0.m11 }, 1.15)
        view.mouseUp(with: event(view, .leftMouseUp, item(1), at: clock))
        XCTAssertNil(plugin(view)?.transform(for: pressed))
        LoomTabGroup.reduceMotion = { true }
        view.mouseDown(with: event(view, .leftMouseDown, item(2), at: clock))
        XCTAssertNil(plugin(view)?.transform(for: try XCTUnwrap(plugin(view)?.items[2])))
        view.mouseUp(with: event(view, .leftMouseUp, item(2), at: clock))
    }

    func testTheSelectionFollowsTheStateSetByTheScreen() throws {
        let view = try makeView()
        view.runtime.set("group", .record(["selected": .int(3), "reorder": .bool(true), "hidden": .bool(false)]))
        view.updateNow()
        XCTAssertEqual(plugin(view)?.selectedIndex, 3)
        XCTAssertEqual(plugin(view)?.selectionFrame.minX ?? 0, 298, accuracy: 0.5)
    }

    func testTheTabGroupRoleIsExposedToVoiceOverWithItsTabsInside() throws {
        let view = try makeView()
        let group = try XCTUnwrap(view.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first { $0.accessibilityRole() == .tabGroup })
        let tabs = group.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement } ?? []
        XCTAssertEqual(tabs.map { $0.accessibilityRole() }, Array(repeating: .radioButton, count: 4))
        XCTAssertEqual(tabs.map { $0.accessibilityLabel() }, ["a", "b", "c", "d"])
        XCTAssertEqual(tabs.first?.accessibilityValue() as? NSNumber, 1)
    }

    func testThePressAnimationSurvivesTheRenderItsPreviewCauses() throws {
        let view = try makeView()
        view.mouseDown(with: event(view, .leftMouseDown, item(2), at: clock))
        let pill = try XCTUnwrap(plugin(view)?.pill)
        XCTAssertNotNil(pill.animation(forKey: "position"))
        view.updateNow()
        XCTAssertNotNil(pill.animation(forKey: "position"))
        view.mouseUp(with: event(view, .leftMouseUp, item(2), at: clock))
        XCTAssertNotNil(pill.animation(forKey: "position"))
    }
}
