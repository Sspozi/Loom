import AppKit
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomUI

final class AccessibilityGroupRefreshTests: XCTestCase {
    func testNamedActionsKeepTheirIndexesAndRejectUnavailableActions() throws {
        let document = try LoomCompiler.compile("""
        state canInstall = false
        state canCheck = true
        state lastAction = -1
        Button("Updates") {}
            .accessibilityAction([canInstall ? "Install" : "", canCheck ? "Check" : ""]) { lastAction = action }
            .id("updates")
        """)
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 400, height: 280), trust: .app)
        view.updateNow()
        let updates = try XCTUnwrap(view.element(id: "updates"))
        let check = try XCTUnwrap(view.namedActions(for: updates).first)
        XCTAssertEqual(view.namedActions(for: updates).map(\.name), ["Check"])
        XCTAssertEqual(check.handler(), true)
        XCTAssertEqual(view.runtime.value(of: "lastAction"), .int(1))

        view.runtime.set("canInstall", .bool(true))
        view.runtime.set("canCheck", .bool(false))
        view.updateNow()
        XCTAssertEqual(check.handler(), false)
        XCTAssertEqual(view.runtime.value(of: "lastAction"), .int(1))
        let install = try XCTUnwrap(view.namedActions(for: updates).first)
        XCTAssertEqual(view.namedActions(for: updates).map(\.name), ["Install"])
        XCTAssertEqual(install.handler(), true)
        XCTAssertEqual(view.runtime.value(of: "lastAction"), .int(0))
    }

    func testHeldGroupRefreshesAfterUpdatesAndDocumentReplacement() throws {
        let document = try LoomCompiler.compile("""
        state hideEdit = false
        state name = "North"
        VStack {
            VStack {
                Text(name)
                Button("Edit") {}.hidden(hideEdit)
                Button("Duplicate") {}
            }.accessibility("Record", role: "groupWithChildren")
        }
        """)
        let frame = CGRect(x: 0, y: 0, width: 400, height: 280)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LoomView(document: document, frame: frame)
        window.contentView = view
        view.updateNow()
        let group = try XCTUnwrap(view.accessibilityChildren()?.first as? LoomAccessibilityElement)
        func labels(_ group: LoomAccessibilityElement) -> [String] {
            (group.accessibilityChildren() ?? []).compactMap { ($0 as? LoomAccessibilityElement)?.accessibilityLabel() }
        }
        XCTAssertEqual(labels(group), ["North", "Edit", "Duplicate"])
        let child = try XCTUnwrap(group.accessibilityChildren()?.last as? LoomAccessibilityElement)
        XCTAssertTrue(group.accessibilityChildren()?.last as? LoomAccessibilityElement === child)

        view.runtime.set("name", .string("South"))
        view.runtime.set("hideEdit", .bool(true))
        view.updateNow()
        XCTAssertEqual(labels(group), ["South", "Duplicate"])
        XCTAssertTrue(group.accessibilityChildren()?.last as? LoomAccessibilityElement === child)

        view.runtime.set("hideEdit", .bool(false))
        view.updateNow()
        XCTAssertEqual(labels(group), ["South", "Edit", "Duplicate"])
        view.update(context: LoomUIContext(theme: .light, localize: { $0 }), document: try LoomCompiler.compile("Text(\"Different screen\")"))
        view.updateNow()
        XCTAssertEqual(labels(group), [])
        XCTAssertEqual((view.accessibilityChildren()?.first as? LoomAccessibilityElement)?.accessibilityLabel(), "Different screen")
    }
}
