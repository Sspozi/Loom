import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class OrderedMedia: LoomNativeControl {
    let view = NSView()
    let source: String
    init(_ source: String) {
        self.source = source
        view.wantsLayer = true
    }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

private final class CurvedMedia: LoomNativeMotionControl {
    let view = NSView()
    var moves: [(frame: CGRect, curve: LoomCurve?)] = []
    init() { view.wantsLayer = true }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    func move(to frame: CGRect, curve: LoomCurve?) {
        moves.append((frame, curve))
        view.frame = frame
    }
}

final class NativeMediaOrderMotionTests: XCTestCase {
    static let behaviors = [
        "1. backdrop(material: \"dark\") is the system .dark material cloned whole, with no extra tint (the call's backdrop under the full-window video)",
        "2. With nativesFollowPaintOrder, hosted Media views keep the document's paint order when keyed siblings swap, without being re-created",
        "3. With nativesFollowPaintOrder, a Media view created before an existing later sibling is inserted under it",
        "4. Without the flag, hosted views keep their creation order (unchanged default)",
        "5. A LoomNativeMotionControl gets every frame move with the owner's curve: the host's fixed spring with its duration, nil (immediate) when the duration is 0",
        "6. With nativeMovesFollowCurve, a plain hosted view moves on the owner's spring as Core Animation spring animations on position and bounds",
        "7. With nativesFollowPaintOrder, zIndex on Media inside keyed for rows orders the hosted views across the rows, as zIndex orders layers",
    ]

    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, configure: (LoomView) -> Void = { _ in }, media: @escaping LoomNativeControlFactory) throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 300), trust: .app)
        configure(view)
        view.media = media
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    func testDarkMaterialIsTheWholeSystemMaterial() throws {
        let view = try makeView("Rect().frame(width: 120, height: 30).color(\"clear\").backdrop(material: \"dark\").id(\"m\")", media: { _, _ in nil })
        let layer = try XCTUnwrap(view.element(id: "m")?.renderObject as? LoomLayer)
        let material = try XCTUnwrap(layer.surface?.material)
        XCTAssertEqual(material.key?.material, LoomMaterialTemplates.darkRaw, Self.behaviors[0])
        XCTAssertTrue(LoomMaterialTemplates.isFull(LoomMaterialTemplates.darkRaw), Self.behaviors[0])
        XCTAssertEqual(material.tint.backgroundColor?.alpha ?? 0, 0, Self.behaviors[0])
    }

    func testSelectionMaterialIsTheWholeSystemMaterial() throws {
        let view = try makeView("Circle().frame(width: 30, height: 30).backdrop(material: \"selection\", appearance: \"dark\").cornerRadius(15).id(\"m\")", media: { _, _ in nil })
        let layer = try XCTUnwrap(view.element(id: "m")?.renderObject as? LoomLayer)
        let material = try XCTUnwrap(layer.surface?.material)
        XCTAssertEqual(material.key?.material, LoomMaterialTemplates.selectionRaw)
        XCTAssertEqual(material.key?.dark, true)
        XCTAssertTrue(LoomMaterialTemplates.isFull(LoomMaterialTemplates.selectionRaw))
        XCTAssertEqual(LoomMaterialTemplates.material("selection"), LoomMaterialTemplates.selectionRaw)
        XCTAssertEqual(material.tint.backgroundColor?.alpha ?? 0, 0)
    }

    private static let swapped = """
    state order = ["a", "b"]
    ZStack(alignment: .topLeading) {
        for m in order key m {
            Media(m).frame(width: m == order[0] ? 300 : 60, height: m == order[0] ? 300 : 40)
        }
    }.frame(width: 300, height: 300)
    """

    private func hosted(_ view: LoomView, _ made: [String: OrderedMedia]) -> [String] {
        view.subviews.compactMap { v in made.first(where: { $0.value.view === v })?.key }
    }

    func testSwappedSiblingsFollowThePaintOrder() throws {
        var made: [String: OrderedMedia] = [:]
        var created = 0
        let view = try makeView(Self.swapped, configure: { $0.nativesFollowPaintOrder = true }, media: { e, _ in
            created += 1
            let m = OrderedMedia(e.style.image)
            made[e.style.image] = m
            return m
        })
        XCTAssertEqual(hosted(view, made), ["a", "b"])
        view.runtime.set("order", .list([.string("b"), .string("a")]))
        view.updateNow()
        XCTAssertEqual(hosted(view, made), ["b", "a"], Self.behaviors[1])
        XCTAssertEqual(created, 2, Self.behaviors[1])
        XCTAssertEqual(made["a"]?.view.frame.size, NSSize(width: 60, height: 40))
        view.runtime.set("order", .list([.string("a"), .string("b")]))
        view.updateNow()
        XCTAssertEqual(hosted(view, made), ["a", "b"], Self.behaviors[1])
        XCTAssertEqual(created, 2)
    }

    func testANewViewIsInsertedUnderItsLaterSibling() throws {
        var made: [String: OrderedMedia] = [:]
        let view = try makeView(Self.swapped.replacingOccurrences(of: "state order = [\"a\", \"b\"]", with: "state order = [\"b\"]"), configure: { $0.nativesFollowPaintOrder = true }, media: { e, _ in
            let m = OrderedMedia(e.style.image)
            made[e.style.image] = m
            return m
        })
        XCTAssertEqual(hosted(view, made), ["b"])
        view.runtime.set("order", .list([.string("a"), .string("b")]))
        view.updateNow()
        XCTAssertEqual(hosted(view, made), ["a", "b"], Self.behaviors[2])
    }

    func testZIndexAcrossKeyedRowsOrdersTheHostedViews() throws {
        var made: [String: OrderedMedia] = [:]
        let source = """
        state rows = [["m": "a", "z": 0], ["m": "b", "z": -1], ["m": "c", "z": -2]]
        ZStack(alignment: .topLeading) {
            for row in rows key row.m {
                Media(row.m).frame(width: 60, height: 40).zIndex(row.z)
            }
        }.frame(width: 300, height: 300)
        """
        let view = try makeView(source, configure: { $0.nativesFollowPaintOrder = true }, media: { e, _ in
            let m = OrderedMedia(e.style.image)
            made[e.style.image] = m
            return m
        })
        XCTAssertEqual(hosted(view, made), ["c", "b", "a"], Self.behaviors[6])
    }

    func testWithoutTheFlagCreationOrderStays() throws {
        var made: [String: OrderedMedia] = [:]
        let view = try makeView(Self.swapped, media: { e, _ in
            let m = OrderedMedia(e.style.image)
            made[e.style.image] = m
            return m
        })
        let created = hosted(view, made)
        XCTAssertEqual(Set(created), ["a", "b"])
        view.runtime.set("order", .list([.string("b"), .string("a")]))
        view.updateNow()
        XCTAssertEqual(hosted(view, made), created, Self.behaviors[3])
    }

    private static let moving = """
    state x = 0
    state d = 0
    ZStack(alignment: .topLeading) {
        Media("m").frame(width: 50, height: 40).margin(leading: x)
            .transition(d > 0 ? "fade|fade/0.2" : "|fade/0.2")
            .animation(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5, duration: d)
    }.frame(width: 300, height: 300)
    """

    func testAMotionControlGetsTheOwnersSpring() throws {
        let control = CurvedMedia()
        let view = try makeView(Self.moving, media: { _, _ in control })
        XCTAssertEqual(control.view.frame, NSRect(x: 0, y: 0, width: 50, height: 40))
        view.runtime.set("d", .double(0.2))
        view.runtime.set("x", .double(20))
        view.updateNow()
        let animated = try XCTUnwrap(control.moves.last)
        XCTAssertEqual(animated.frame, NSRect(x: 20, y: 0, width: 50, height: 40), Self.behaviors[4])
        let curve = try XCTUnwrap(animated.curve, Self.behaviors[4])
        XCTAssertEqual(curve.kind, .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5), Self.behaviors[4])
        XCTAssertEqual(curve.duration, 0.2, accuracy: 0.0001, Self.behaviors[4])
        view.runtime.set("d", .double(0))
        view.runtime.set("x", .double(40))
        view.updateNow()
        let immediate = try XCTUnwrap(control.moves.last)
        XCTAssertEqual(immediate.frame.minX, 40)
        XCTAssertNil(immediate.curve, Self.behaviors[4])
    }

    func testAPlainViewSpringsWhenTheFlagIsOn() throws {
        let control = OrderedMedia("m")
        let view = try makeView(Self.moving, configure: { $0.nativeMovesFollowCurve = true }, media: { _, _ in control })
        view.runtime.set("d", .double(0.35))
        view.runtime.set("x", .double(30))
        view.updateNow()
        XCTAssertEqual(control.view.frame.minX, 30, Self.behaviors[5])
        let layer = try XCTUnwrap(control.view.layer)
        XCTAssertTrue(layer.animation(forKey: "position") is CASpringAnimation, Self.behaviors[5])
        XCTAssertTrue(layer.animation(forKey: "bounds") is CASpringAnimation, Self.behaviors[5])
        view.runtime.set("d", .double(0))
        layer.removeAllAnimations()
        view.runtime.set("x", .double(10))
        view.updateNow()
        XCTAssertEqual(control.view.frame.minX, 10)
        XCTAssertNil(layer.animation(forKey: "position"), Self.behaviors[5])
    }
}
