import XCTest
@testable import LoomUI

final class GlassPressRegistryTests: XCTestCase {
    private final class Item {}
    private typealias Entry = GlassPressEntry<Item, Item, Int, Item>

    func testPressFollowsANewLayerAndReleasesEachViewOnce() throws {
        let source = Item(), start = Item(), next = Item(), view = Item()
        var entries: [ObjectIdentifier: Entry] = [:]
        let first = try XCTUnwrap(Entry.update(&entries, element: source, layer: start, press: 1) { entry in
            entry.views.insert(view)
            entry.views.insert(view)
        })
        XCTAssertEqual(first.views.count, 1)
        let updated = try XCTUnwrap(Entry.update(&entries, element: source, layer: next, press: 2) { _ in
            XCTFail("Recollected controls")
        })
        XCTAssertTrue(updated.entry === first.entry)
        XCTAssertTrue(updated.entry?.layer === next)
        XCTAssertEqual(updated.entry?.press, 2)
        XCTAssertTrue(updated.views.first === view)
        let release = try XCTUnwrap(Entry.update(&entries, element: source, layer: next, press: nil) { _ in XCTFail() })
        XCTAssertNil(release.entry)
        XCTAssertEqual(release.views.count, 1)
        XCTAssertTrue(release.views.first === view)
        XCTAssertTrue(entries.isEmpty)
        XCTAssertNil(Entry.update(&entries, element: source, layer: next, press: nil) { _ in XCTFail() })
    }

    func testMissingLayerReleasesOnlyTheMatchingSource() throws {
        let a = Item(), b = Item(), layer = Item(), view = Item()
        var entries: [ObjectIdentifier: Entry] = [:]
        for source in [a, b] {
            _ = Entry.update(&entries, element: source, layer: layer, press: 1) { $0.views.insert(view) }
        }
        let change = try XCTUnwrap(Entry.update(&entries, element: a, layer: nil, press: 2) { _ in XCTFail() })
        XCTAssertNil(change.entry)
        XCTAssertTrue(change.views.first === view)
        XCTAssertEqual(entries.count, 1)
        XCTAssertTrue(entries[ObjectIdentifier(b)]?.element === b)
    }

    func testTrackingDoesNotKeepSourceLayerOrControlsAlive() throws {
        var source: Item? = Item(), layer: Item? = Item(), view: Item? = Item()
        let entry = try Entry(element: XCTUnwrap(source), layer: XCTUnwrap(layer), press: 1)
        entry.views.insert(try XCTUnwrap(view))
        XCTAssertFalse(entry.released)
        view = nil
        XCTAssertTrue(entry.views.live.isEmpty)
        layer = nil
        XCTAssertTrue(entry.released)
        XCTAssertNil(entry.layer)
        let replacement = Item()
        entry.layer = replacement
        XCTAssertFalse(entry.released)
        source = nil
        XCTAssertTrue(entry.released)
        XCTAssertNil(entry.element)
        withExtendedLifetime(replacement) {}
    }
}
