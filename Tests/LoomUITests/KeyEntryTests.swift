import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class KeyEntryTests: XCTestCase {
    func make(text: String = "12.5", selection: [Int] = [4, 4], locked: Bool = false) throws -> (NSWindow, LoomView) {
        let doc = try LoomCompiler.compile("""
        state text = "\(text)"
        state sel = \(selection)
        state locked = \(locked)
        state edits = []
        state submits = 0
        VStack(spacing: 0) {
            Button("Before") { }.id("before")
            ZStack {
                Text(text)
                KeyEntry(text: text, selection: sel).fillWidth().fillHeight().id("entry").disabled(locked)
                    .accessibility(label: "Amount", value: text + " TON")
                    .onChange { edits = edits + [newValue] }.onTap { submits += 1 }
            }.frame(width: 200, height: 40)
            Button("After") { }.id("after")
        }.padding(20)
        """)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 200), trust: .app)
        window.contentView = view
        view.updateNow()
        return (window, view)
    }

    func entry(_ view: LoomView) throws -> KeyEntryLayer {
        let e = try XCTUnwrap(view.element(id: "entry"))
        XCTAssertEqual(e.kind, .keyEntry)
        return try XCTUnwrap(e.renderObject as? KeyEntryLayer)
    }

    func key(_ code: UInt16, _ entry: KeyEntryLayer, _ characters: String, _ flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: entry.view?.window?.windowNumber ?? 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        entry.responder.keyDown(with: event)
    }

    func edits(_ view: LoomView) -> [LoomRecord] {
        guard case let .list(items) = view.runtime.value(of: "edits") ?? .null else { return [] }
        return items.compactMap { item -> LoomRecord? in
            guard case let .record(fields) = item else { return nil }
            return fields
        }
    }

    func describe(_ fields: LoomRecord) -> String {
        let kind = fields["kind"]?.text ?? ""
        switch kind {
        case "insert", "paste", "set": return kind + ":" + (fields["text"]?.text ?? "")
        case "command": return (fields["name"]?.text ?? "") + (fields["shift"]?.isTruthy == true ? "+shift" : "")
        case "focus": return fields["focused"]?.isTruthy == true ? "focus" : "blur"
        case "select": return "select:\(fields["start"]?.asInt ?? -1)-\(fields["end"]?.asInt ?? -1)"
        default: return kind
        }
    }

    func log(_ view: LoomView) -> [String] {
        edits(view).map(describe).filter { $0 != "focus" && $0 != "blur" }
    }

    func testItIsAFocusableEntryOverTheElementWithoutAView() throws {
        let (window, view) = try make()
        let field = try entry(view)
        let e = try XCTUnwrap(view.element(id: "entry"))
        XCTAssertEqual(field.frame.size, e.frame.size)
        XCTAssertEqual(field.text, "12.5")
        XCTAssertEqual(field.selection, 4..<4)
        XCTAssertTrue(view.subviews.isEmpty)
        XCTAssertTrue(view.firstTextInputResponder() === field.responder)
        view.focus(e)
        XCTAssertTrue(window.firstResponder === field.responder)
        XCTAssertTrue(view.focusesKeyEntry)
        XCTAssertTrue(view.focusesKeyField)
        XCTAssertTrue(view.keyFieldTakes(123))
        XCTAssertEqual(edits(view).map(describe), ["focus"])
    }

    func testTypedCharactersAndEditingKeysArriveAsRecords() throws {
        let (window, view) = try make()
        let field = try entry(view)
        window.makeFirstResponder(field.responder)
        key(18, field, "1")
        key(47, field, ".")
        key(43, field, ",")
        key(51, field, "\u{7F}")
        key(117, field, "\u{F728}")
        key(123, field, "\u{F702}")
        key(124, field, "\u{F703}")
        key(123, field, "\u{F702}", .shift)
        key(115, field, "\u{F729}")
        key(119, field, "\u{F72B}")
        key(119, field, "\u{F72B}", .shift)
        key(126, field, "\u{F700}")
        key(125, field, "\u{F701}")
        key(123, field, "\u{F702}", .command)
        key(124, field, "\u{F703}", .command)
        XCTAssertEqual(log(view), [
            "insert:1", "insert:.", "insert:,", "deleteBackward", "deleteForward",
            "left", "right", "left+shift", "home", "end", "end+shift", "home", "end", "home", "end",
        ])
    }

    func testReturnSubmitsTabMovesFocusAndSelectAllIsACommand() throws {
        let (window, view) = try make()
        let field = try entry(view)
        window.makeFirstResponder(field.responder)
        key(36, field, "\r")
        XCTAssertEqual(view.runtime.value(of: "submits")?.asInt, 1)
        field.responder.selectAll(nil)
        XCTAssertEqual(log(view), ["selectAll"])
        key(48, field, "\t")
        XCTAssertFalse(window.firstResponder === field.responder)
        XCTAssertEqual(view.focused?.style.id, "after")
        XCTAssertEqual(edits(view).map(describe).last, "blur")
    }

    func testPasteSendsThePasteboardTextAndCopyTakesTheSelection() throws {
        let (window, view) = try make(text: "1234.5", selection: [1, 3])
        let field = try entry(view)
        window.makeFirstResponder(field.responder)
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.string(forType: .string)
        defer {
            pasteboard.clearContents()
            if let saved { pasteboard.setString(saved, forType: .string) }
        }
        field.responder.copy(nil)
        XCTAssertEqual(pasteboard.string(forType: .string), "23")
        pasteboard.clearContents()
        pasteboard.setString("7,25", forType: .string)
        field.responder.paste(nil)
        field.responder.cut(nil)
        XCTAssertEqual(pasteboard.string(forType: .string), "23")
        XCTAssertEqual(log(view), ["paste:7,25", "cut"])
    }

    func testClicksReportThePointAndWhetherTheEntryWasFocused() throws {
        let (window, view) = try make()
        let field = try entry(view)
        let point = view.convert(view.content.convert(NSPoint(x: 30, y: 10), from: field), to: nil)
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        XCTAssertTrue(view.acceptsFirstMouse(for: down))
        view.mouseDown(with: down)
        view.mouseUp(with: up)
        view.mouseDown(with: down)
        let clicks = edits(view).filter { $0["kind"]?.text == "click" }
        XCTAssertEqual(clicks.count, 2)
        XCTAssertEqual(clicks.map { $0["wasFocused"]?.isTruthy }, [false, true])
        XCTAssertEqual(clicks.first?["x"]?.asDouble ?? -1, 30, accuracy: 0.001)
        XCTAssertTrue(window.firstResponder === field.responder)
    }

    func testLockedEntryIgnoresEdits() throws {
        let (window, view) = try make(locked: true)
        let field = try entry(view)
        window.makeFirstResponder(field.responder)
        key(18, field, "1")
        key(51, field, "\u{7F}")
        field.responder.paste(nil)
        field.responder.selectAll(nil)
        field.accessibilityEntry.setAccessibilityValue("5")
        XCTAssertFalse(field.accessibilityEntry.accessibilityPerformConfirm())
        XCTAssertEqual(log(view), [])
    }

    func testVoiceOverCannotEditOrSubmitABusyEntry() throws {
        let doc = try LoomCompiler.compile("""
        state saving = true
        state edits = []
        state submits = 0
        VStack {
            KeyEntry(text: "5", selection: [1, 1]).frame(width: 100, height: 30).id("entry")
                .onChange { edits = edits + [newValue] }.onTap { submits += 1 }
        }.busy(saving)
        """)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        window.contentView = view
        view.updateNow()
        let field = try entry(view)
        XCTAssertTrue(view.accessibilityChildren()?.contains { ($0 as AnyObject) === field.accessibilityEntry } ?? false)
        field.accessibilityEntry.setAccessibilityValue("7")
        field.accessibilityEntry.setAccessibilitySelectedTextRange(NSRange(location: 0, length: 1))
        XCTAssertFalse(field.accessibilityEntry.accessibilityPerformConfirm())
        XCTAssertEqual(log(view), [])
        XCTAssertEqual(view.runtime.value(of: "submits")?.asInt, 0)
        view.runtime.set("saving", .bool(false))
        view.updateNow()
        field.accessibilityEntry.setAccessibilityValue("7")
        XCTAssertTrue(field.accessibilityEntry.accessibilityPerformConfirm())
        XCTAssertEqual(log(view), ["set:7"])
        XCTAssertEqual(view.runtime.value(of: "submits")?.asInt, 1)
    }

    func testABusyEntryTakesNoTextSelectionOrDragFromOutsideTheKeyboard() throws {
        let doc = try LoomCompiler.compile("""
        state saving = false
        state edits = []
        state submits = 0
        VStack {
            KeyEntry(text: "12", selection: [0, 1]).frame(width: 100, height: 30).id("entry")
                .onChange { edits = edits + [newValue] }.onTap { submits += 1 }
        }.busy(saving)
        """)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        window.contentView = view
        view.updateNow()
        let field = try entry(view)
        func event(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
            let point = view.convert(view.content.convert(NSPoint(x: x, y: 10), from: field), to: nil)
            return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func enabled(_ action: Selector) -> Bool { field.responder.validateMenuItem(NSMenuItem(title: "", action: action, keyEquivalent: "")) }
        view.mouseDown(with: event(.leftMouseDown, 20))
        XCTAssertTrue(enabled(#selector(NSResponder.selectAll(_:))))
        view.runtime.set("saving", .bool(true))
        view.updateNow()
        view.mouseDragged(with: event(.leftMouseDragged, 60))
        field.responder.insertText("7")
        field.responder.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        field.responder.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        field.responder.selectAll(nil)
        XCTAssertEqual(log(view), ["click"])
        XCTAssertEqual(view.runtime.value(of: "submits")?.asInt, 0)
        XCTAssertFalse(enabled(#selector(NSResponder.selectAll(_:))))
        XCTAssertFalse(enabled(#selector(LoomKeyEntryResponder.cut(_:))))
        XCTAssertTrue(enabled(#selector(LoomKeyEntryResponder.copy(_:))))
        view.runtime.set("saving", .bool(false))
        view.updateNow()
        field.responder.insertText("7")
        XCTAssertEqual(log(view), ["click", "insert:7"])
    }

    func testVoiceOverSeesATextFieldAndCanSetItsValue() throws {
        let (window, view) = try make(text: "1234.5", selection: [2, 4])
        let field = try entry(view)
        XCTAssertEqual(field.accessibilityEntry.accessibilityRole(), .textField)
        XCTAssertEqual(field.accessibilityEntry.accessibilityLabel(), "Amount")
        XCTAssertEqual(field.accessibilityEntry.accessibilityValue() as? String, "1234.5")
        XCTAssertEqual(field.accessibilityEntry.accessibilityValueDescription(), "1234.5 TON")
        XCTAssertEqual(field.accessibilityEntry.accessibilitySelectedTextRange(), NSRange(location: 2, length: 2))
        XCTAssertEqual(field.accessibilityEntry.accessibilitySelectedText(), "34")
        XCTAssertEqual(field.accessibilityEntry.accessibilityNumberOfCharacters(), 6)
        XCTAssertTrue(field.accessibilityEntry.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.setAccessibilityValue(_:))))
        XCTAssertTrue(view.accessibilityChildren()?.contains { ($0 as AnyObject) === field.accessibilityEntry } ?? false)
        field.accessibilityEntry.setAccessibilityValue("7")
        field.accessibilityEntry.setAccessibilitySelectedTextRange(NSRange(location: 1, length: 3))
        XCTAssertEqual(log(view), ["set:7", "select:1-4"])
        field.accessibilityEntry.setAccessibilityFocused(true)
        XCTAssertTrue(window.firstResponder === field.responder)
    }

    func testTheDocumentDrivesTextAndSelection() throws {
        let (_, view) = try make()
        let field = try entry(view)
        view.runtime.set("text", .string("9.75"))
        view.runtime.set("sel", .list([.int(0), .int(4)]))
        view.updateNow()
        XCTAssertEqual(field.text, "9.75")
        XCTAssertEqual(field.selection, 0..<4)
        XCTAssertEqual(field.accessibilityEntry.accessibilitySelectedText(), "9.75")
    }

    func testADragAfterThePressReportsItsPointUntilTheRelease() throws {
        let (window, view) = try make()
        let field = try entry(view)
        func event(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
            let point = view.convert(view.content.convert(NSPoint(x: x, y: 10), from: field), to: nil)
            return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        }
        view.mouseDown(with: event(.leftMouseDown, 20))
        view.mouseDragged(with: event(.leftMouseDragged, 60))
        view.mouseDragged(with: event(.leftMouseDragged, 260))
        view.mouseUp(with: event(.leftMouseUp, 260))
        view.mouseDragged(with: event(.leftMouseDragged, 90))
        let drags = edits(view).filter { $0["kind"]?.text == "drag" }
        XCTAssertEqual(drags.map { $0["x"]?.asDouble ?? -1 }, [60, 260])
        XCTAssertEqual(log(view).first, "click")
    }

    func testThePointerIsAnIBeamOverTheEntry() throws {
        let (_, view) = try make()
        let field = try entry(view)
        XCTAssertEqual(view.keyEntryCursorName(at: view.content.convert(NSPoint(x: 30, y: 10), from: field)), "iBeam")
        XCTAssertNil(view.keyEntryCursorName(at: CGPoint(x: 2, y: 2)))
    }

    func testRemovingTheEntryDropsItsFocus() throws {
        let doc = try LoomCompiler.compile("""
        state shown = true
        state edits = []
        VStack { if shown { KeyEntry(text: "1", selection: [1, 1]).frame(width: 100, height: 30).id("entry").onChange { edits = edits + [newValue] } } }
        """)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        window.contentView = view
        view.updateNow()
        XCTAssertTrue(view.focusField(id: "entry"))
        XCTAssertTrue(view.focusesKeyEntry)
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        XCTAssertFalse(window.firstResponder is LoomKeyFieldResponder)
        XCTAssertFalse(view.focusesKeyEntry)
    }
}
