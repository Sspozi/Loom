import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TimePickerTests: XCTestCase {
    func make(_ time: String = "[\"hours\": 9, \"minutes\": 5, \"seconds\": nil]", label: String = "", keep: Bool = true) throws -> (NSWindow, LoomView) {
        let accessibility = label.isEmpty ? "" : ".accessibility(\"\(label)\")"
        let doc = try LoomCompiler.compile("""
        state time = \(time)
        state locked = false
        state seen = nil
        state changes = 0
        VStack(spacing: 0, alignment: .leading) { Text("Opening").id("label"); TimePicker(time: time).frame(width: 120, height: 30).glass(radius: 16).id("t").disabled(locked)\(accessibility).onChange { \(keep ? "time = newValue; " : "")seen = newValue; changes = changes + 1 }; Spacer() }.padding(20)
        """)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 100), trust: .app)
        window.contentView = view
        view.updateNow()
        return (window, view)
    }

    func picker(_ view: LoomView) throws -> TimePickerLayer {
        try XCTUnwrap(view.element(id: "t")?.renderObject as? TimePickerLayer)
    }

    func key(_ code: UInt16, _ picker: TimePickerLayer, modifiers: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: picker.view?.window?.windowNumber ?? 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        picker.responder.keyDown(with: event)
    }

    func digit(_ d: Int, _ picker: TimePickerLayer) {
        key([29, 18, 19, 20, 21, 23, 22, 26, 28, 25][d], picker)
    }

    func windowPoint(_ p: TimePickerLayer, _ point: CGPoint, _ view: LoomView) -> CGPoint {
        view.convert(view.content.convert(point, from: p), to: nil)
    }

    func time(_ h: Int, _ m: Int, _ s: Int? = nil) -> Value {
        .record(["hours": .int(h), "minutes": .int(m), "seconds": s.map { .int($0) } ?? .null])
    }

    func testMidnightHasTheSameDigitsAndFieldFramesOnFirstAndLaterDrawsAt1x() throws {
        final class Window: NSWindow {
            override var backingScaleFactor: CGFloat { 1 }
        }
        let doc = try LoomCompiler.compile("""
        state time = ["hours": 0, "minutes": 0, "seconds": nil]
        TimePicker(time: time).frame(width: 120, height: 30).id("t")
        """)
        let frame = NSRect(x: 0, y: 0, width: 120, height: 30)
        let window = Window(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LoomView(document: doc, theme: .light, frame: frame, trust: .app, rendersInitially: false)
        window.contentView = view
        view.adoptBacking(of: window)
        view.updateNow()
        let p = try picker(view)
        p.layoutIfNeeded()
        XCTAssertEqual(p.contentsScale, 1)
        XCTAssertEqual(p.fieldLayers.map(\.string), ["00", "00"])
        XCTAssertEqual(p.separators.first?.string, ":")
        let first = p.fieldLayers.map(\.frame)
        view.runtime.set("time", time(9, 5))
        view.updateNow()
        view.runtime.set("time", time(0, 0))
        view.updateNow()
        XCTAssertEqual(p.fieldLayers.map(\.frame), first)
    }

    func testIsALayerFieldInputWithTwoFieldsAndTheLegacyLayout() throws {
        let (w, view) = try make()
        let p = try picker(view)
        XCTAssertEqual(view.element(id: "t")?.kind, .timePicker)
        XCTAssertTrue(view.subviews.isEmpty)
        XCTAssertEqual(p.frame.size, CGSize(width: 120, height: 30))
        let fields = p.fieldLayers
        XCTAssertTrue(fields.allSatisfy { $0.superlayer === p })
        XCTAssertEqual(fields.count, 2)
        XCTAssertEqual(fields.map(\.string), ["09", "05"])
        let minutes = fields[1].frame
        XCTAssertEqual(minutes.maxX, 120 - 30)
        XCTAssertEqual(minutes.minY, ((30 - minutes.height) / 2).rounded())
        XCTAssertEqual(fields[0].frame.width, fields[0].measure().width)
        XCTAssertTrue(view.hasTextInput)
        XCTAssertTrue(view.firstTextInputResponder() === p.responder)
        w.close()
    }

    func testSecondsAddAThirdFieldAndCentreTheMinutes() throws {
        let (w, view) = try make("[\"hours\": 1, \"minutes\": 2, \"seconds\": 3]")
        let p = try picker(view)
        let fields = p.fieldLayers
        XCTAssertEqual(fields.map(\.string), ["01", "02", "03"])
        XCTAssertEqual(fields[1].frame.minX, ((120 - fields[1].frame.width) / 2).rounded())
        let separators = p.separators
        XCTAssertEqual(separators.map(\.isHidden), [false, false])
        XCTAssertEqual(separators[0].frame.maxX, fields[1].frame.minX - 2)
        XCTAssertEqual(separators[1].frame.minX, fields[1].frame.maxX + 3)
        XCTAssertEqual(fields[2].frame.minX, fields[1].frame.maxX + separators[0].frame.width + 5)
        XCTAssertEqual(fields[0].frame.minX, fields[1].frame.minX - fields[0].frame.width - separators[0].frame.width - 5)
        w.close()
    }

    func testFocusFillsTheFieldWithAccentAndEscapeResigns() throws {
        let (w, view) = try make()
        let p = try picker(view)
        let fields = p.fieldLayers
        XCTAssertNil(fields[0].fill)
        XCTAssertTrue(view.focusField(id: "t"))
        XCTAssertTrue(w.firstResponder === p.responder)
        XCTAssertTrue(view.focusesKeyField)
        XCTAssertEqual(p.focusedField, 0)
        XCTAssertEqual(fields[0].fill, LoomTheme.light.color(nil, default: "accent"))
        XCTAssertEqual(fields[0].color, LoomTheme.light.color(nil, default: "accentText"))
        XCTAssertNil(fields[1].fill)
        key(53, p)
        XCTAssertFalse(w.firstResponder === p.responder)
        XCTAssertFalse(view.focusesKeyField)
        XCTAssertNil(fields[0].fill)
        XCTAssertEqual(fields[0].color, LoomTheme.light.color(nil, default: "text"))
        w.close()
    }

    func testEscapeGivesTheKeyboardBackToTheView() throws {
        let (w, view) = try make()
        let p = try picker(view)
        view.focus(view.element(id: "t"))
        XCTAssertTrue(w.firstResponder === p.responder)
        key(53, p)
        XCTAssertTrue(w.firstResponder === view)
        XCTAssertNil(view.focused)
        w.close()
    }

    func testTypedDigitsReplaceThenAppendAndMoveRight() throws {
        let (w, view) = try make()
        let p = try picker(view)
        XCTAssertTrue(view.focusField(id: "t"))
        digit(1, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(1, 5))
        XCTAssertEqual(p.focusedField, 0)
        digit(7, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(17, 5))
        XCTAssertEqual(p.focusedField, 1)
        digit(3, p)
        digit(9, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(17, 39))
        XCTAssertEqual(p.focusedField, 0)
        digit(2, p)
        digit(9, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(23, 39))
        XCTAssertEqual(view.runtime.value(of: "changes"), .int(6))
        w.close()
    }

    func testASecondDigitAfterZeroFillsTheField() throws {
        let (w, view) = try make()
        let p = try picker(view)
        XCTAssertTrue(view.focusField(id: "t"))
        digit(0, p)
        digit(4, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(4, 5))
        XCTAssertEqual(p.focusedField, 1)
        digit(6, p)
        digit(8, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(4, 59))
        XCTAssertEqual(p.focusedField, 0)
        w.close()
    }

    func testTabRightAndLeftCycleTheFields() throws {
        let (w, view) = try make("[\"hours\": 1, \"minutes\": 2, \"seconds\": 3]")
        let p = try picker(view)
        XCTAssertTrue(view.focusField(id: "t"))
        key(48, p)
        XCTAssertEqual(p.focusedField, 1)
        key(124, p)
        XCTAssertEqual(p.focusedField, 2)
        key(48, p)
        XCTAssertEqual(p.focusedField, 0)
        key(123, p)
        XCTAssertEqual(p.focusedField, 2)
        key(123, p)
        XCTAssertEqual(p.focusedField, 1)
        digit(4, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(1, 4, 3))
        let shiftTab = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.shift], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!
        _ = p.keyDown(shiftTab)
        XCTAssertEqual(p.focusedField, 0)
        _ = p.keyDown(shiftTab)
        XCTAssertEqual(p.focusedField, 2)
        _ = p.keyDown(shiftTab)
        XCTAssertEqual(p.focusedField, 1)
        w.close()
    }

    func testShiftTabMovesToThePreviousField() throws {
        let (w, view) = try make("[\"hours\": 9, \"minutes\": 5, \"seconds\": 7]")
        defer { w.close() }
        let p = try picker(view)
        p.focus(2)
        for expected in [1, 0, 2] {
            key(48, p, modifiers: .shift)
            XCTAssertEqual(p.focusedField, expected)
        }
    }

    func testWithoutSecondsLeftFromHoursAndRightFromMinutesWrap() throws {
        let (w, view) = try make()
        let p = try picker(view)
        XCTAssertTrue(view.focusField(id: "t"))
        key(123, p)
        XCTAssertEqual(p.focusedField, 1)
        key(124, p)
        XCTAssertEqual(p.focusedField, 0)
        w.close()
    }

    func testAClickFocusesTheFieldUnderThePointer() throws {
        let (w, view) = try make()
        let p = try picker(view)
        let minutes = p.fieldLayers[1].frame
        let point = windowPoint(p, CGPoint(x: minutes.midX, y: minutes.midY), view)
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        XCTAssertTrue(view.acceptsFirstMouse(for: event))
        view.mouseDown(with: event)
        XCTAssertTrue(w.firstResponder === p.responder)
        XCTAssertEqual(p.focusedField, 1)
        digit(8, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(9, 8))
        w.close()
    }

    func testDigitsAppendOnlyToTheUsersOwnEntry() throws {
        let (window, view) = try make()
        defer { window.close() }
        let p = try picker(view)
        XCTAssertTrue(view.focusField(id: "t"))
        digit(2, p)
        view.updateNow()
        view.runtime.set("time", time(7, 30))
        view.updateNow()
        digit(1, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(1, 30))
        XCTAssertEqual(p.focusedField, 0)
        view.runtime.set("time", time(1, 45))
        view.updateNow()
        digit(6, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(16, 45))
        XCTAssertEqual(p.focusedField, 1)
    }

    func testRemovingSecondsStartsFreshInMinutes() throws {
        let (window, view) = try make("[\"hours\": 9, \"minutes\": 5, \"seconds\": 0]")
        defer { window.close() }
        let p = try picker(view)
        p.focus(2)
        digit(2, p)
        view.updateNow()
        view.runtime.set("time", time(9, 5))
        view.updateNow()
        digit(3, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(9, 3))
        XCTAssertEqual(p.focusedField, 1)
    }

    func testOnlyTypedDigitsCanStartAPair() throws {
        let (window, view) = try make()
        defer { window.close() }
        let p = try picker(view)
        XCTAssertTrue(view.focusField(id: "t"))
        key(51, p)
        digit(1, p)
        view.updateNow()
        XCTAssertEqual(p.time, LoomTimeValue(hours: 1, minutes: 5))
        XCTAssertTrue(p.fieldAccessibilityElements[0].accessibilityPerformIncrement())
        view.updateNow()
        digit(3, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(3, 5))
        XCTAssertEqual(p.focusedField, 0)
    }

    func testThePickerAlwaysShowsTheScreensTime() throws {
        let (w, view) = try make(keep: false)
        let p = try picker(view)
        view.runtime.set("time", time(18, 45, 30))
        view.updateNow()
        let fields = p.fieldLayers
        XCTAssertEqual(fields.map(\.string), ["18", "45", "30"])
        XCTAssertTrue(view.focusField(id: "t"))
        digit(2, p)
        XCTAssertEqual(p.time, LoomTimeValue(hours: 2, minutes: 45, seconds: 30))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(2, 45, 30))
        XCTAssertEqual(p.time, LoomTimeValue(hours: 18, minutes: 45, seconds: 30))
        XCTAssertEqual(fields.map(\.string), ["18", "45", "30"])
        w.close()
    }

    func testKeypadDigitsAndSecondsAppend() throws {
        let (w, view) = try make("[\"hours\": 1, \"minutes\": 2, \"seconds\": 3]")
        let p = try picker(view)
        XCTAssertTrue(view.focusField(id: "t"))
        key(48, p)
        key(48, p)
        XCTAssertEqual(p.focusedField, 2)
        key(87, p)
        key(92, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(1, 2, 59))
        XCTAssertEqual(p.focusedField, 0)
        key(82, p)
        key(91, p)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(8, 2, 59))
        XCTAssertEqual(p.focusedField, 1)
        w.close()
    }

    func click(_ point: CGPoint, _ w: NSWindow) {
        for (type, pressure) in [(NSEvent.EventType.leftMouseDown, Float(1)), (.leftMouseUp, 0)] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: pressure)!
            NSApplication.shared.postEvent(event, atStart: true)
            let current = NSApplication.shared.nextEvent(matching: type == .leftMouseDown ? .leftMouseDown : .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) ?? event
            w.sendEvent(current)
        }
    }

    func testClicksOutsideTheFieldsDontFocus() throws {
        let (w, view) = try make()
        w.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        w.orderFrontRegardless()
        let p = try picker(view)
        let fields = p.fieldLayers.map(\.frame)
        click(windowPoint(p, CGPoint(x: 4, y: 15), view), w)
        XCTAssertFalse(w.firstResponder === p.responder)
        let label = try XCTUnwrap(view.element(id: "label"))
        let labelFrame = view.absoluteFrame(label)
        click(view.convert(CGPoint(x: labelFrame.midX, y: labelFrame.midY), to: nil), w)
        XCTAssertFalse(w.firstResponder === p.responder)
        click(windowPoint(p, CGPoint(x: fields[1].midX, y: fields[1].midY), view), w)
        XCTAssertTrue(w.firstResponder === p.responder)
        XCTAssertEqual(p.focusedField, 1)
        click(windowPoint(p, CGPoint(x: (fields[0].maxX + fields[1].minX) / 2, y: 15), view), w)
        XCTAssertTrue(w.firstResponder === p.responder)
        XCTAssertEqual(p.focusedField, 1)
        w.close()
    }

    func testVoiceOverGroupWithWrappingIncrementors() throws {
        let (w, view) = try make("[\"hours\": 23, \"minutes\": 0, \"seconds\": nil]")
        let p = try picker(view).accessibilityGroup
        XCTAssertTrue(view.accessibilityChildren()?.contains { $0 as AnyObject === p } ?? false)
        XCTAssertEqual(p.accessibilityRole(), .group)
        XCTAssertEqual(p.accessibilityLabel(), "Time")
        XCTAssertEqual(p.accessibilityValue() as? String, "23:00")
        let fields = (p.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        XCTAssertEqual(fields.map { $0.accessibilityLabel() }, ["Hours", "Minutes"])
        XCTAssertTrue(fields.allSatisfy { $0.accessibilityRole() == .incrementor })
        XCTAssertTrue(fields[0].accessibilityPerformIncrement())
        XCTAssertTrue(fields[1].accessibilityPerformDecrement())
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), time(0, 59))
        XCTAssertEqual(p.accessibilityValue() as? String, "00:59")
        XCTAssertEqual(fields.map { $0.accessibilityValue() as? String }, ["0", "59"])
        w.close()

        let (w2, labelled) = try make(label: "Opening Time")
        XCTAssertEqual(try picker(labelled).accessibilityGroup.accessibilityLabel(), "Opening Time")
        w2.close()
    }

    func testTheHostPassesTabAndArrowsToTheFocusedFieldOnly() throws {
        let (w, view) = try make()
        XCTAssertTrue(view.runtime.document.hasKeyFields)
        XCTAssertFalse(view.keyFieldTakes(48))
        XCTAssertTrue(view.focusField(id: "t"))
        XCTAssertEqual([48, 123, 124, 36, 53, 18, 125].map { view.keyFieldTakes($0) }, [true, true, true, false, false, false, false])
        w.makeFirstResponder(nil)
        XCTAssertFalse(view.keyFieldTakes(48))
        w.close()
    }

    func testShakeMovesThePickerLayerAsTheLegacyShake() throws {
        let (w, view) = try make()
        let p = try picker(view)
        view.shake(id: "t", silent: true)
        let shake = try XCTUnwrap(p.animation(forKey: "position") as? CABasicAnimation)
        XCTAssertEqual(shake.duration, 0.04)
        XCTAssertEqual(shake.repeatCount, 4)
        XCTAssertTrue(shake.autoreverses)
        w.close()
    }

    func testDisablingTheTimePickerEndsEditingAndBlocksNativeActions() throws {
        let (window, view) = try make()
        defer { window.close() }
        let picker = try picker(view)
        let hour = try XCTUnwrap(picker.accessibilityGroup.accessibilityChildren()?.first as? LoomTimeFieldElement)
        XCTAssertTrue(view.focusField(id: "t"))
        XCTAssertTrue(window.firstResponder === picker.responder)
        XCTAssertTrue(hour.accessibilityPerformIncrement())
        view.updateNow()
        XCTAssertEqual(picker.speech.value, "10:05")
        XCTAssertEqual(view.runtime.value(of: "changes"), .int(1))

        view.runtime.set("locked", .bool(true))
        view.updateNow()
        XCTAssertFalse(window.firstResponder === picker.responder)
        XCTAssertFalse(hour.isAccessibilityEnabled())
        XCTAssertFalse(hour.accessibilityPerformIncrement())
        XCTAssertFalse(hour.accessibilityPerformDecrement())
        hour.setAccessibilityFocused(true)
        digit(5, picker)
        let hoursFrame = try XCTUnwrap(picker.fieldLayers.first).frame
        let point = windowPoint(picker, CGPoint(x: hoursFrame.midX, y: hoursFrame.midY), view)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        view.mouseDown(with: event)
        view.updateNow()
        XCTAssertFalse(window.firstResponder === picker.responder)
        XCTAssertEqual(picker.speech.value, "10:05")
        XCTAssertEqual(view.runtime.value(of: "changes"), .int(1))

        view.runtime.set("locked", .bool(false))
        view.updateNow()
        view.mouseDown(with: event)
        XCTAssertTrue(window.firstResponder === picker.responder)
        digit(5, picker)
        view.updateNow()
        XCTAssertEqual(picker.speech.value, "05:05")
        XCTAssertEqual(view.runtime.value(of: "changes"), .int(2))
    }

    func testRemovedSecondsDoNotControlAReplacementField() throws {
        let (window, view) = try make("[\"hours\": 1, \"minutes\": 2, \"seconds\": 3]")
        defer { window.close() }
        let layer = try picker(view)
        let fields = layer.fieldAccessibilityElements
        let seconds = try XCTUnwrap(fields.last)
        view.runtime.set("time", time(1, 2))
        view.updateNow()
        XCTAssertFalse(seconds.isAccessibilityEnabled())
        view.runtime.set("time", time(1, 2, 4))
        view.updateNow()
        XCTAssertFalse(seconds.accessibilityPerformIncrement())
        XCTAssertIdentical(fields.first, layer.fieldAccessibilityElements.first)
        let current = try XCTUnwrap(layer.fieldAccessibilityElements.last)
        XCTAssertTrue(current.accessibilityPerformIncrement())
        XCTAssertEqual(layer.speech.value, "01:02:05")
    }

    func testReusedPickerRejectsInputFromItsPreviousOwner() throws {
        let doc = try LoomCompiler.compile("""
        state step = 0
        state opening = ["hours": 8, "minutes": 20]
        state closing = ["hours": 17, "minutes": 45]
        VStack {
            if step == 0 { TimePicker(time: opening).id("t").onChange { opening = newValue } }
            if step == 2 { TimePicker(time: closing).id("end").onChange { closing = newValue } }
        }
        """)
        let frame = NSRect(x: 0, y: 0, width: 300, height: 100)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LoomView(document: doc, frame: frame)
        window.contentView = view
        view.updateNow()
        let layer = try picker(view)
        let input = try XCTUnwrap(view.textInputResponder(id: "t"))
        let group = layer.accessibilityGroup
        let hour = try XCTUnwrap(group.accessibilityChildren()?.first as? LoomTimeFieldElement)
        XCTAssertTrue(view.focusField(id: "t"))

        view.runtime.set("step", .int(1))
        view.updateNow()
        XCTAssertFalse(input.acceptsFirstResponder)
        XCTAssertFalse(hour.isAccessibilityEnabled())
        XCTAssertNil(group.accessibilityChildren())

        view.runtime.set("step", .int(2))
        view.updateNow()
        XCTAssertIdentical(view.element(id: "end")?.renderObject, layer)
        window.makeFirstResponder(input)
        XCTAssertFalse(window.firstResponder === input)
        XCTAssertFalse(hour.accessibilityPerformIncrement())
        hour.setAccessibilityFocused(true)
        XCTAssertFalse(view.focusesKeyField)
        XCTAssertNil(group.accessibilityValue())
        view.updateNow()
        XCTAssertEqual(layer.speech.value, "17:45")

        XCTAssertTrue(view.focusField(id: "end"))
        let current = try XCTUnwrap(layer.accessibilityGroup.accessibilityChildren()?.first as? LoomTimeFieldElement)
        XCTAssertTrue(current.accessibilityPerformIncrement())
        view.updateNow()
        XCTAssertEqual(layer.speech.value, "18:45")
    }

    func testLeavingTheWindowOrBeingRemovedDropsTheFocusedField() throws {
        let (w, view) = try make()
        let p = try picker(view)
        XCTAssertTrue(view.focusField(id: "t"))
        XCTAssertTrue(w.firstResponder === p.responder)
        w.contentView = nil
        XCTAssertFalse(w.firstResponder === p.responder)
        XCTAssertNil(p.focusedField)
        w.close()

        let doc = try LoomCompiler.compile("""
        state shown = true
        state time = ["hours": 9, "minutes": 5]
        VStack { if shown { TimePicker(time: time).frame(width: 120, height: 30).id("t") } }
        """)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let shown = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        window.contentView = shown
        shown.updateNow()
        XCTAssertTrue(shown.focusField(id: "t"))
        XCTAssertTrue(window.firstResponder is LoomKeyFieldResponder)
        shown.runtime.set("shown", .bool(false))
        shown.updateNow()
        XCTAssertFalse(window.firstResponder is LoomKeyFieldResponder)
    }

    func testThemeChangeRecolours() throws {
        let (w, view) = try make()
        let p = try picker(view)
        view.theme = .dark
        view.updateNow()
        let fields = p.fieldLayers
        XCTAssertEqual(fields[0].color, LoomTheme.dark.color(nil, default: "text"))
        w.close()
    }
}
