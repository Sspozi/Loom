import LoomCompiler
import LoomCore
import XCTest

final class GlassMembershipTests: XCTestCase {
    private var runtime: LoomRuntime!

    private func roles(_ source: String) throws -> [String: LoomBlendingGlassRole] {
        runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        var found: [String: LoomBlendingGlassRole] = [:]
        runtime.root.forEachDescendant { if !$0.style.id.isEmpty { found[$0.style.id] = LoomBlendingGlassRole($0, in: runtime.document, isRaised: $0.style.id == "raised") } }
        return found
    }

    private func members(_ source: String, without missing: Set<String> = []) throws -> (joined: [String], seen: [String]) {
        runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        runtime.root.forEachDescendant { $0.rendered = $0.style.id != "unrendered" && !$0.kind.isTransparent }
        var group: Element?, joined: [String] = [], seen: [String] = []
        runtime.root.forEachDescendant { if $0.style.id == "group" { group = $0 } }
        LoomGlassMembership.walk(try XCTUnwrap(group).children, role: { e in
            if LoomGlassMembership.isPlainLeaf(e) { return nil }
            if !e.style.id.isEmpty { seen.append(e.style.id) }
            return LoomBlendingGlassRole(e, in: runtime.document, isRaised: false)
        }, join: { e in
            guard !missing.contains(e.style.id) else { return false }
            joined.append(e.style.id)
            return true
        })
        return (joined, seen)
    }

    func testOnlyUnchangedGlassMerges() throws {
        let changes = ["opacity(0.9)", "scale(1.1)", "scaleX(0.5)", "scaleY(0.5)", "rotation(10)", "blur(3)", "border(\"#FF0000\", width: 1)", "shadow(4)", "background(\"#FF0000\")", "hoverColor(\"#FF0000\")", "pressColor(\"#FF0000\")",
                       "clip()", "mask(\"m\")", "rasterize()", "aboveNatives()", "belowNatives()", "blend(\"multiply\")", "hidden(true)",
                       "keyframes(opacity: [0, 1], duration: 1)", "keyframes(y: [0, 1], duration: 1)", "keyframes(blur: [0, 1], duration: 1)", "keyframes(background: [\"#FF0000\", \"#00FF00\"], duration: 1)"]
        let views = changes.enumerated().map { "ZStack {}.frame(width: 40, height: 40).glass(radius: 16).\($1).id(\"v\($0)\")" }
        let found = try roles("ZStack {\nZStack {}.glass(radius: 16).id(\"plain\")\nZStack {}.glass(radius: 16).id(\"raised\")\nZStack {}.offset(x: 4).id(\"empty\")\n\(views.joined(separator: "\n"))\n}")
        XCTAssertEqual(found["plain"], LoomBlendingGlassRole(isBoundary: false, isBlocked: false, hasGlass: true, isInteractive: false, paintsBetweenMembers: false))
        XCTAssertEqual(found["empty"], LoomBlendingGlassRole(isBoundary: false, isBlocked: false, hasGlass: false, isInteractive: false, paintsBetweenMembers: false))
        XCTAssertEqual(found["raised"]?.isBlocked, true)
        for (index, change) in changes.enumerated() { XCTAssertEqual(found["v\(index)"]?.isBlocked, true, change) }
    }

    func testKindsAndMaterialsDecideTheRole() throws {
        let found = try roles("""
        ZStack {
            Rect().id("rect")
            Circle().id("circle")
            Text("a").id("text")
            ScrollView { Text("b") }.id("scroll")
            ZStack {}.glassGroup(spacing: 5).id("inner")
            ZStack {}.glass(radius: 16, clip: true).id("clips")
            ZStack {}.glass(radius: 16, interactive: true).id("interactive")
        }
        """)
        XCTAssertEqual(found.filter { $0.value.paintsBetweenMembers }.keys.sorted(), ["circle", "rect"])
        XCTAssertEqual(found.filter { $0.value.isBoundary }.keys.sorted(), ["inner"])
        XCTAssertEqual(found.filter { $0.value.isInteractive }.keys.sorted(), ["interactive"])
        XCTAssertEqual(found.filter { $0.value.isBlocked }.keys.sorted(), ["clips", "scroll"])
        XCTAssertEqual(found.filter { $0.value.blocksChildren(joined: true) }.keys.sorted(), ["circle", "clips", "interactive", "rect", "scroll"])
    }

    func testMembersJoinInPaintOrderUntilSomethingIsInTheWay() throws {
        let glass = "frame(width: 40, height: 40).glass(radius: 16)"
        let source = """
        state on = true
        ZStack {
            ZStack {
                ZStack { ZStack {}.\(glass).id("nested") }.\(glass).id("outer")
                ZStack { ZStack { ZStack {}.\(glass).id("deep") }.id("between") }.opacity(0.5).id("blocker")
                ZStack {}.\(glass).opacity(0.5).id("faded")
                ZStack { ZStack {}.\(glass).id("pressed") }.glass(radius: 16, interactive: true).id("button")
                ZStack { ZStack {}.\(glass).id("other") }.\(glass).glassGroup(spacing: 5).id("inner")
                ZStack { ZStack {}.\(glass).id("under hidden") }.\(glass).hidden(true).id("hidden")
                ZStack {}.\(glass).id("unrendered")
                Text("leaf").id("leaf")
                ZStack {}.glassGroup(spacing: 5).id("empty group")
                if !on { Text("nothing") }
                if on { ZStack {}.\(glass).id("last") }
            }.glassGroup(spacing: 5).id("group")
        }
        """
        XCTAssertEqual(try members(source).joined, ["outer", "nested", "button", "inner", "last"])
        XCTAssertEqual(try members(source).seen, ["outer", "nested", "blocker", "between", "deep", "faded", "button", "pressed", "inner", "hidden", "unrendered", "empty group", "last"])
        XCTAssertEqual(try members(source, without: ["outer"]).joined, ["button", "inner", "last"])
        var transparent: [Element] = []
        func collect(_ e: Element) { e.children.forEach { if $0.kind.isTransparent { transparent.append($0) }; collect($0) } }
        collect(runtime.root)
        XCTAssertTrue(transparent.contains { $0.children.isEmpty })
        XCTAssertFalse(transparent.contains(where: LoomGlassMembership.isPlainLeaf))
        for (id, boundary) in [("nested", "group"), ("other", "inner"), ("inner", "group"), ("group", nil)] {
            runtime.root.forEachDescendant { if $0.style.id == id { XCTAssertEqual(LoomGlassMembership.boundary(above: $0)?.style.id, boundary, id) } }
        }
    }

    func testGlassThatDoesNotJoinKeepsItsChildrenOut() throws {
        let found = try roles("""
        ZStack {
            ZStack {}.glass(radius: 16).id("plain")
            ZStack {}.glass(radius: 16, clip: true).id("clips")
            ZStack {}.id("empty")
        }
        """)
        XCTAssertEqual(found.filter { $0.value.canJoin }.keys.sorted(), ["plain"])
        XCTAssertEqual(found.filter { $0.value.blocksChildren(joined: true) }.keys.sorted(), ["clips"])
        XCTAssertEqual(found.filter { $0.value.blocksChildren(joined: false) }.keys.sorted(), ["clips", "plain"])
    }

    func testAPathJoinsOnlyWhereItsShapeCanMerge() throws {
        runtime = LoomRuntime(document: try LoomCompiler.compile("ZStack { Rect(\"M30 0 L60 60 L0 60 Z\").glass(radius: 16).id(\"path\") }"))
        var path: Element?
        runtime.root.forEachDescendant { if $0.style.id == "path" { path = $0 } }
        let element = try XCTUnwrap(path)
        XCTAssertFalse(LoomBlendingGlassRole(element, in: runtime.document, isRaised: false).canJoin)
        XCTAssertTrue(LoomBlendingGlassRole(element, in: runtime.document, mergesPaths: true, isRaised: false).canJoin)
    }

    func testAGroupWalksAgainWhenARoleChanges() {
        let glass = LoomBlendingGlassRole(isBoundary: false, isBlocked: false, hasGlass: true, isInteractive: false, paintsBetweenMembers: false)
        let faded = LoomBlendingGlassRole(isBoundary: false, isBlocked: true, hasGlass: true, isInteractive: false, paintsBetweenMembers: false)
        let inner = LoomBlendingGlassRole(isBoundary: true, isBlocked: false, hasGlass: false, isInteractive: false, paintsBetweenMembers: false)
        XCTAssertFalse(glass.needsWalk(after: glass, childrenChanged: false))
        XCTAssertTrue(glass.needsWalk(after: glass, childrenChanged: true))
        XCTAssertTrue(faded.needsWalk(after: glass, childrenChanged: false))
        XCTAssertTrue(glass.needsWalk(after: nil, childrenChanged: false))
        XCTAssertFalse(inner.needsWalk(after: inner, childrenChanged: true))
    }
}
