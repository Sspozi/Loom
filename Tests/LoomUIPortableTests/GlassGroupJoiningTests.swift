import LoomCompiler
import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class GlassGroupJoiningTests: XCTestCase {
    private final class Layer: LoomGlassNeighbor {
        private(set) weak var superlayer: Layer?
        var sublayers: [Layer]? { didSet { sublayers?.forEach { $0.superlayer = self } } }
        var origin: CGPoint
        var bounds: CGRect
        var isHidden = false, opacity: Float = 1, masksToBounds = false, borderWidth: CGFloat = 0, shadowOpacity: Float = 0
        var isLoomLayer = true, hasGlassMask = false, hasGlassContents = false, glassBackgroundAlpha: CGFloat = 0
        var onlyShiftsGlass = true, animatesGlass = false

        init(_ frame: CGRect = .zero, _ sublayers: [Layer] = []) {
            origin = frame.origin
            bounds = CGRect(origin: .zero, size: frame.size)
            self.sublayers = sublayers
            sublayers.forEach { $0.superlayer = self }
        }

        func convert(_ rect: CGRect, to layer: Layer?) -> CGRect {
            var moved = rect
            var current: Layer? = self
            while let x = current, x !== layer {
                moved = moved.offsetBy(dx: x.origin.x, dy: x.origin.y)
                current = x.superlayer
            }
            return moved
        }
    }

    private var runtime: LoomRuntime!

    private func element(_ id: String, in source: String) throws -> Element {
        runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        var found = runtime.root.style.id == id ? runtime.root : nil
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return try XCTUnwrap(found)
    }

    private func group(above id: String, in source: String, live: Set<String> = ["group"]) throws -> String? {
        LoomGlassGroupSearch.nearest(above: try element(id, in: source)) { live.contains($0.style.id) ? $0.style.id : nil }
    }

    func testAGlassLooksForTheNearestSharedGroup() throws {
        let nested = "ZStack { ZStack { ZStack { ZStack {}.glass(radius: 8).id(\"a\") } }.glassGroup(spacing: 0).id(\"inner\") }.glassGroup(spacing: 0).id(\"group\")"
        XCTAssertEqual(try group(above: "a", in: nested, live: ["group", "inner"]), "inner")
        XCTAssertEqual(try group(above: "a", in: nested), "group")
        XCTAssertNil(try group(above: "a", in: nested, live: []))
        XCTAssertNil(try group(above: "group", in: nested))
        let plain = "ZStack { ZStack { ZStack {}.glass(radius: 8).id(\"a\") }.id(\"plain\") }.glassGroup(spacing: 0).id(\"group\")"
        XCTAssertEqual(try group(above: "a", in: plain, live: ["group", "plain"]), "group")
    }

    func testAMergingGroupOrAPressedGlassEndsTheSearch() throws {
        func page(_ between: String) -> String { "ZStack { ZStack { ZStack {}.glass(radius: 8).id(\"a\") }.\(between) }.glassGroup(spacing: 0).id(\"group\")" }
        XCTAssertEqual(try group(above: "a", in: page("glass(radius: 8)")), "group")
        XCTAssertNil(try group(above: "a", in: page("glassGroup(spacing: 5)")))
        XCTAssertNil(try group(above: "a", in: page("glass(radius: 8, interactive: true)")))
        let own = "ZStack { ZStack {}.glass(radius: 8).id(\"a\") }.glass(radius: 8, interactive: true).glassGroup(spacing: 0).id(\"group\")"
        XCTAssertEqual(try group(above: "a", in: own), "group")
    }

    func testTheSearchGivesUpAfterSixtyFourLevels() throws {
        func page(_ levels: Int) -> String {
            String(repeating: "ZStack { ", count: levels) + "ZStack {}.glass(radius: 8).id(\"a\")" + String(repeating: " }", count: levels)
        }
        func reaches(_ levels: Int) throws -> Bool {
            let source = "ZStack { \(page(levels)) }.glassGroup(spacing: 0).id(\"group\")"
            var depth = 0, parent = try element("a", in: source).parent
            while let x = parent, x.style.id != "group" { depth += 1; parent = x.parent }
            XCTAssertEqual(depth, levels)
            return try group(above: "a", in: source) != nil
        }
        XCTAssertTrue(try reaches(63))
        XCTAssertFalse(try reaches(64))
    }

    func testClippedMaskedAndInteractiveGlassStaysAlone() throws {
        func canShare(_ modifier: String, clips: Bool = false) throws -> Bool {
            LoomGlassGroupSearch.canShare(try element("a", in: "ZStack { ZStack {}\(modifier).id(\"a\") }"), clips: clips)
        }
        XCTAssertTrue(try canShare(".glass(radius: 8)"))
        XCTAssertFalse(try canShare(".glass(radius: 8)", clips: true))
        XCTAssertFalse(try canShare(".glass(radius: 8, interactive: true)"))
        XCTAssertFalse(try canShare(".glass(radius: 8).mask([\"shape\": \"capsule\"])"))
    }

    func testOnlyAPlainPathToTheGroupKeepsTheGlassUnchanged() {
        let changes: [(String, (Layer) -> Void)] = [
            ("hidden", { $0.isHidden = true }), ("faded", { $0.opacity = 0.99 }), ("masked", { $0.hasGlassMask = true }),
            ("moved", { $0.onlyShiftsGlass = false }), ("animated", { $0.animatesGlass = true }), ("clips", { $0.masksToBounds = true })
        ]
        func path() -> (glass: Layer, between: Layer, group: Layer) {
            let glass = Layer(), between = Layer(.zero, [glass])
            return (glass, between, Layer(.zero, [between]))
        }
        let plain = path()
        XCTAssertTrue(LoomGlassSurroundings(group: plain.group).showsUnchanged(plain.glass))
        for (name, change) in changes {
            let onGlass = path(), onPath = path(), onGroup = path()
            change(onGlass.glass)
            change(onPath.between)
            change(onGroup.group)
            XCTAssertEqual(LoomGlassSurroundings(group: onGlass.group).showsUnchanged(onGlass.glass), name == "clips", name)
            XCTAssertFalse(LoomGlassSurroundings(group: onPath.group).showsUnchanged(onPath.glass), name)
            XCTAssertTrue(LoomGlassSurroundings(group: onGroup.group).showsUnchanged(onGroup.glass), name)
        }
        XCTAssertFalse(LoomGlassSurroundings(group: Layer()).showsUnchanged(plain.glass))
    }

    func testATranslationMovesNothingElse() {
        let shift = LoomTransform3D.identity.translatedBy(x: 5, y: -3, z: 0)
        XCTAssertTrue(shift.onlyTranslates && LoomTransform3D.identity.onlyTranslates)
        let others: [WritableKeyPath<LoomTransform3D, CGFloat>] = [\.m11, \.m12, \.m13, \.m14, \.m21, \.m22, \.m23, \.m24, \.m31, \.m32, \.m33, \.m34, \.m43, \.m44]
        for cell in others {
            var changed = shift
            changed[keyPath: cell] += 0.01
            XCTAssertFalse(changed.onlyTranslates)
        }
    }

    private let frame = CGRect(x: 20, y: 0, width: 20, height: 20)

    private func painted(_ frame: CGRect) -> Layer {
        let layer = Layer(frame)
        layer.glassBackgroundAlpha = 1
        return layer
    }

    private func isCovered(_ glass: Layer, by layers: [Layer], hosts: [Layer] = [], members: [Layer] = []) -> Bool {
        let group = Layer(CGRect(x: 0, y: 0, width: 200, height: 200), layers)
        return LoomGlassSurroundings(group: group).isCovered(glass, frame: glass.convert(glass.bounds, to: group),
                                                             hosts: Set(hosts.map(ObjectIdentifier.init)), members: Set(members.map(ObjectIdentifier.init)))
    }

    func testOnlyContentPaintedBeforeTheGlassCoversIt() {
        let glass = Layer(frame)
        XCTAssertFalse(isCovered(glass, by: [glass]))
        XCTAssertTrue(isCovered(glass, by: [painted(CGRect(x: 0, y: 0, width: 30, height: 20)), glass]))
        XCTAssertFalse(isCovered(glass, by: [painted(CGRect(x: 100, y: 0, width: 30, height: 20)), glass]))
        XCTAssertFalse(isCovered(glass, by: [glass, painted(frame)]))
        XCTAssertFalse(isCovered(glass, by: [Layer(frame), Layer(frame, [glass]), painted(frame)]))
        XCTAssertTrue(isCovered(glass, by: [Layer(frame, [painted(CGRect(x: 0, y: 0, width: 5, height: 5))]), glass]))
        XCTAssertTrue(isCovered(glass, by: [Layer(frame)]))
    }

    func testWhatCountsAsPainted() {
        let marks: [(Layer) -> Void] = [{ $0.hasGlassContents = true }, { $0.borderWidth = 1 }, { $0.shadowOpacity = 0.1 }, { $0.glassBackgroundAlpha = 0.1 }, { $0.isLoomLayer = false }]
        for (index, mark) in marks.enumerated() {
            let layer = Layer(frame), glass = Layer(frame)
            mark(layer)
            XCTAssertTrue(isCovered(glass, by: [layer, glass]), "\(index)")
            XCTAssertFalse(isCovered(glass, by: [layer, glass], members: [layer]), "\(index)")
            layer.isHidden = true
            XCTAssertFalse(isCovered(glass, by: [layer, glass]), "\(index)")
        }
    }

    func testHostsForeignLayersAndDistantClipsAreNotEntered() {
        let glass = Layer(frame)
        let host = Layer(frame, [painted(CGRect(x: 0, y: 0, width: 20, height: 20))])
        XCTAssertTrue(isCovered(glass, by: [host, glass]))
        XCTAssertFalse(isCovered(glass, by: [host, glass], hosts: [host]))
        let foreign = Layer(CGRect(x: 100, y: 0, width: 10, height: 10), [painted(CGRect(x: -80, y: 0, width: 20, height: 20))])
        XCTAssertTrue(isCovered(glass, by: [foreign, glass]))
        foreign.isLoomLayer = false
        XCTAssertFalse(isCovered(glass, by: [foreign, glass]))
        foreign.isLoomLayer = true
        foreign.masksToBounds = true
        XCTAssertFalse(isCovered(glass, by: [foreign, glass]))
    }

    func testAClipThatShowsOrHoldsTheGlassIsEntered() {
        func clip(_ frame: CGRect, _ sublayers: [Layer]) -> Layer {
            let layer = Layer(frame, sublayers)
            layer.masksToBounds = true
            return layer
        }
        let glass = Layer(frame)
        XCTAssertTrue(isCovered(glass, by: [clip(frame, [painted(CGRect(x: 0, y: 0, width: 5, height: 5))]), glass]))
        let far = CGRect(x: 100, y: 0, width: 10, height: 10), inside = CGRect(x: -80, y: 0, width: 20, height: 20)
        let alone = Layer(inside), covered = Layer(inside)
        XCTAssertFalse(isCovered(alone, by: [clip(far, [Layer(.zero, [alone])])]))
        XCTAssertTrue(isCovered(covered, by: [clip(far, [painted(inside), Layer(.zero, [covered])])]))
    }

    func testAGlassTakesTheFirstTierWithRoom() {
        func next(_ rooms: [Bool], blends: Bool = false, covered: Bool = false) -> LoomGlassTierChoice {
            LoomGlassTierChoice.next(blends: blends, tiers: rooms.count, limit: 3, hasRoom: { rooms[$0] }, isCovered: { covered })
        }
        XCTAssertEqual(next([]), .make)
        XCTAssertEqual(next([false, true, true]), .join(1))
        XCTAssertEqual(next([false, false]), .make)
        XCTAssertEqual(next([false, false, false]), .refuse)
        XCTAssertEqual(next([true], covered: true), .refuse)
        XCTAssertEqual(next([], covered: true), .refuse)
        XCTAssertEqual(next([], blends: true, covered: true), .make)
        XCTAssertEqual(next([false, true], blends: true, covered: true), .join(0))
    }

    func testAGlassGoesAboveEveryTierItOverlaps() {
        func next(_ rooms: [Bool]) -> LoomGlassTierChoice {
            LoomGlassTierChoice.next(blends: false, tiers: rooms.count, limit: 3, hasRoom: { rooms[$0] }, isCovered: { false })
        }
        XCTAssertEqual(next([true, false]), .make)
        XCTAssertEqual(next([true, false, true]), .join(2))
        XCTAssertEqual(next([true, true, false]), .refuse)
        XCTAssertEqual(next([false, true, false]), .refuse)
    }

    func testCoverageIsCheckedOnlyWhenATierIsLeft() {
        var asked = 0
        _ = LoomGlassTierChoice.next(blends: false, tiers: 3, limit: 3, hasRoom: { _ in false }, isCovered: { asked += 1; return false })
        _ = LoomGlassTierChoice.next(blends: true, tiers: 1, limit: 3, hasRoom: { _ in false }, isCovered: { asked += 1; return false })
        XCTAssertEqual(asked, 0)
        _ = LoomGlassTierChoice.next(blends: false, tiers: 1, limit: 3, hasRoom: { _ in true }, isCovered: { asked += 1; return false })
        XCTAssertEqual(asked, 1)
    }

    func testNeighboursNeedAGapAndUnplacedOnesDoNotCount() {
        func hasRoom(_ x: CGFloat, spacing: CGFloat) -> Bool {
            LoomGlassTierChoice.hasRoom(for: CGRect(x: 0, y: 0, width: 20, height: 20), beside: [CGRect.null, CGRect(x: x, y: 0, width: 20, height: 20)], spacing: spacing) { $0 }
        }
        XCTAssertFalse(hasRoom(20.4, spacing: 0))
        XCTAssertTrue(hasRoom(20.6, spacing: 0))
        XCTAssertFalse(hasRoom(28.4, spacing: 8))
        XCTAssertTrue(hasRoom(28.6, spacing: 8))
        XCTAssertTrue(LoomGlassTierChoice.hasRoom(for: frame, beside: [CGRect](), spacing: 8) { $0 })
    }
}
