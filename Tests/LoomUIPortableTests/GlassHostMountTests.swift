import XCTest
import LoomCore
@testable import LoomUI

final class GlassHostMountTests: XCTestCase {
    private final class Layer: GlassMountLayer {
        var frame = CGRect.zero
        var bounds = CGRect.zero
        var isHidden = false
        weak var superlayer: Layer?
        var sublayers: [Layer]? = []
        var inserts = 0
        var resets = 0

        func insertSublayer(_ layer: Layer, at index: UInt32) {
            layer.removeFromSuperlayer()
            layer.superlayer = self
            sublayers?.insert(layer, at: Int(index))
            inserts += 1
        }

        func removeFromSuperlayer() {
            superlayer?.sublayers?.removeAll { $0 === self }
            superlayer = nil
        }

        func clearGlassClipping() { resets += 1 }
    }

    private final class View: GlassMountView {
        var frame = CGRect.zero
        var bounds = CGRect.zero
        var isHidden = false
        var childHosts: [LoomHost] { children }
        var children: [View] = []
        weak var superview: View?
        var backing: Layer? = Layer()
        var preparations = 0
        var additions = 0
        var onAdd: (() -> Void)?

        func addSubview(_ child: View) {
            child.removeFromSuperview()
            child.superview = self
            children.append(child)
            additions += 1
            onAdd?()
        }

        func removeFromSuperview() {
            superview?.children.removeAll { $0 === self }
            superview = nil
        }

        func prepareGlassLayer() -> Layer? {
            preparations += 1
            return backing
        }
    }

    func testProvidedHostPinsBeforeAttachmentAndRestoresFirstPosition() throws {
        let mount = GlassHostMount<View>()
        let surface = View(), parent = View(), first = Layer(), second = Layer()
        var pinned = Set<ObjectIdentifier>()
        let backing = try XCTUnwrap(surface.backing)
        parent.onAdd = { XCTAssertTrue(pinned.contains(ObjectIdentifier(backing))) }
        func attach(_ owner: Layer) -> Layer? {
            mount.mount(surface: surface, providesHost: true, wrapper: {
                XCTFail("Unexpected wrapper")
                return View()
            }, in: parent, owner: owner) { pinned.insert(ObjectIdentifier($0)) }
        }
        let layer = try XCTUnwrap(attach(first))
        XCTAssertTrue(layer === surface.backing)
        XCTAssertTrue(attach(first) === layer)
        XCTAssertEqual(first.inserts, 1)
        first.insertSublayer(Layer(), at: 0)
        XCTAssertTrue(attach(first) === layer)
        XCTAssertTrue(first.sublayers?.first === layer)
        XCTAssertTrue(attach(second) === layer)
        XCTAssertFalse(try XCTUnwrap(first.sublayers).contains { $0 === layer })
        XCTAssertTrue(second.sublayers?.first === layer)
        XCTAssertEqual(surface.preparations, 1)
        XCTAssertEqual(parent.additions, 1)
        mount.resizeWrapper(CGSize(width: 50, height: 20))
        XCTAssertEqual(surface.frame, .zero)
        mount.unmount { pinned.remove(ObjectIdentifier($0)) }
        mount.unmount { _ in XCTFail("Unpinned twice") }
        XCTAssertTrue(pinned.isEmpty)
        XCTAssertNil(mount.layer)
        XCTAssertNil(layer.superlayer)
        XCTAssertNil(surface.superview)
        XCTAssertEqual(layer.resets, 1)
    }

    func testWrapperSurvivesRecyclingAndReclaimsAMovedSurface() throws {
        let mount = GlassHostMount<View>()
        let surface = View(), parent = View(), wrapper = View(), group = View(), owner = Layer()
        var choices = 0, creations = 0
        func providesHost() -> Bool {
            choices += 1
            return choices > 1
        }
        func attach() -> Layer? {
            mount.mount(surface: surface, providesHost: providesHost(), wrapper: {
                creations += 1
                return wrapper
            }, in: parent, owner: owner) { _ in }
        }
        let layer = try XCTUnwrap(attach())
        XCTAssertTrue(attach() === layer)
        XCTAssertEqual(wrapper.additions, 1)
        XCTAssertTrue(wrapper.superview === parent)
        XCTAssertTrue(surface.superview === wrapper)
        mount.resizeWrapper(CGSize(width: 72, height: 38))
        XCTAssertEqual(wrapper.frame, CGRect(x: 0, y: 0, width: 72, height: 38))
        XCTAssertEqual(surface.frame, .zero)
        mount.unmount { _ in }
        XCTAssertNil(wrapper.superview)
        XCTAssertTrue(surface.superview === wrapper)
        XCTAssertEqual(layer.resets, 0)
        group.addSubview(surface)
        XCTAssertTrue(attach() === layer)
        XCTAssertTrue(surface.superview === wrapper)
        XCTAssertTrue(group.children.isEmpty)
        XCTAssertEqual(choices, 1)
        XCTAssertEqual(creations, 1)
        XCTAssertEqual(wrapper.preparations, 2)
    }

    func testMissingBackingDoesNotPinAndASecondMountCanRecover() {
        let mount = GlassHostMount<View>()
        let surface = View(), parent = View(), owner = Layer()
        surface.backing = nil
        XCTAssertNil(mount.mount(surface: surface, providesHost: true, wrapper: View.init, in: parent, owner: owner) { _ in
            XCTFail("Pinned a missing layer")
        })
        XCTAssertTrue(parent.children.isEmpty)
        XCTAssertNil(mount.layer)
        surface.backing = Layer()
        XCTAssertNotNil(mount.mount(surface: surface, providesHost: true, wrapper: View.init, in: parent, owner: owner) { _ in })
        XCTAssertEqual(surface.preparations, 2)
        XCTAssertTrue(surface.superview === parent)
    }
}
