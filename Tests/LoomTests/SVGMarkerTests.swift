import LoomCompiler
import LoomCore
import LoomGeometry
import XCTest

final class SVGMarkerTests: XCTestCase {
    private func compile(_ body: String, file: StaticString = #filePath, line: UInt = #line) throws -> VectorContent {
        let (vector, warnings) = try LoomSVG.compile("<svg viewBox='0 0 100 100'>\(body)</svg>")
        XCTAssertEqual(warnings, [], file: file, line: line)
        let decoded = try LoomVector.decode(vector.encoded())
        XCTAssertEqual(decoded, vector, file: file, line: line)
        return decoded.content
    }

    private func assertMarkerPoints(_ c: VectorContent, _ expected: [CGFloat], file: StaticString = #filePath, line: UInt = #line) {
        var actual: [CGFloat] = []
        for (i, node) in c.nodes.enumerated() where !node.group && !node.fill.isNone {
            var transform = c.transform(node.transform)
            for group in c.nodes[..<i].reversed() where group.group && Int(group.end) > i {
                transform = transform.concatenating(c.transform(group.transform))
            }
            c.steps(node) { _, points in
                for p in points {
                    let point = CGPoint(x: p.x, y: p.y).applying(transform)
                    actual += [point.x, point.y]
                }
            }
        }
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        for (a, b) in zip(actual, expected) {
            XCTAssertEqual(a, b, accuracy: 0.0001, file: file, line: line)
        }
    }

    func testAutoUsesTheLineDirectionAndStrokeWidthBeforeTransforming() throws {
        let c = try compile("""
        <defs><marker id="m" refX="2" refY="3" orient="auto" overflow="visible">
          <path transform="translate(2 3)" d="M0 0h5v5z"/>
        </marker></defs>
        <g transform="translate(10 5)" opacity=".5">
          <line x1="7" y1="6" x2="10" y2="10" transform="scale(2 3)"
                fill="none" stroke="black" stroke-width="2" marker-end="url(#m)"/>
        </g>
        """)
        assertMarkerPoints(c, [30, 35, 42, 59, 26, 77])
    }

    func testAutoStartReverseFlipsOnlyTheStartAroundTheViewBoxReferencePoint() throws {
        let c = try compile("""
        <defs><marker id="m" markerUnits="userSpaceOnUse" orient="auto-start-reverse"
                      viewBox="10 20 4 4" markerWidth="8" markerHeight="12" preserveAspectRatio="none" refX="11" refY="21">
          <path d="M11 21h2v1z"/>
        </marker></defs>
        <path d="M20 30H60" fill="none" stroke="black" stroke-width="4" marker-start="url(#m)" marker-end="url(#m)"/>
        """)
        assertMarkerPoints(c, [20, 30, 16, 30, 16, 27, 60, 30, 64, 30, 64, 33])
    }

    func testMarkerInheritsItsOwnColorAndResolvesContextStrokePerUse() throws {
        let c = try compile("""
        <defs color="red"><marker id="m">
          <path d="M0 0h2v1z" fill="currentColor"/>
          <path d="M0 0v1h2z" fill="context-stroke"/>
        </marker></defs>
        <g color="blue" fill="none">
          <path d="M5 10h20" stroke="currentColor" marker-end="url(#m)"/>
          <path d="M5 20h20" stroke="#0f0" marker-end="url(#m)"/>
        </g>
        """)
        let shapes = c.nodes.filter { !$0.group }
        let red = VectorPaint.color(0xff00_00ff), blue = VectorPaint.color(0x0000_ffff), green = VectorPaint.color(0x00ff_00ff)
        XCTAssertEqual(shapes.map(\.fill), [.none, red, blue, .none, red, green])
        XCTAssertEqual(shapes.map(\.stroke), [blue, .none, .none, green, .none, .none])
    }

    func testStyleCascadeAndPaintOrderKeepTheMarkerInsideTheOpacityGroup() throws {
        let c = try compile("""
        <style>path { marker: url(#m); marker-start: none !important }</style>
        <marker id="m"><rect width="1" height="1" fill="green"/></marker>
        <path d="M1 1L4 2L5 3" fill="red" stroke="blue" opacity=".5" paint-order="stroke markers fill"
              style="marker:url(#m); marker-mid:none"/>
        """)
        let shapes = c.nodes.filter { !$0.group }
        XCTAssertEqual(shapes.map(\.fill), [.none, .color(0x0080_00ff), .color(0xff00_00ff)])
        XCTAssertEqual(shapes.map(\.stroke), [.color(0x0000_ffff), .none, .none])
        let first = try XCTUnwrap(c.nodes.first)
        XCTAssertTrue(first.group)
        XCTAssertEqual(Int(first.end), c.nodes.count)
        XCTAssertEqual(first.opacity, 0.5)
        XCTAssertTrue(c.nodes.dropFirst().allSatisfy { $0.opacity == 1 })
    }

    func testSharedMarkerViewportClipsBeforeFittingAndReusesGeometry() throws {
        let c = try compile("""
        <marker id="m" markerWidth="8" markerHeight="4" viewBox="0 0 2 2" refX="center" refY="50%" orient=".25turn">
          <g opacity=".8"><path d="M1 1h2v1z"/></g>
        </marker>
        <polyline fill="none" points="10,10 20,10 30,10" marker="url(#m)"/>
        """)
        XCTAssertEqual(c.clips.count, 1)
        XCTAssertEqual(c.nodes.filter { $0.clip >= 0 }.map(\.clip), [0, 0, 0])
        XCTAssertEqual(Set(c.nodes.filter { !$0.group }.map(\.pointStart)).count, 1)
        let clip = try XCTUnwrap(c.clipNodes.first)
        var corners: [Double] = []
        c.steps(clip) { _, points in
            for point in points { corners += [point.x, point.y] }
        }
        XCTAssertEqual(corners, [0, 0, 8, 0, 8, 4, 0, 4])
        assertMarkerPoints(c, [10, 10, 10, 14, 8, 14, 20, 10, 20, 14, 18, 14, 30, 10, 30, 14, 28, 14])
    }

    func testMarkerShorthandInheritanceAndDisabledViewports() throws {
        let c = try compile("""
        <marker id="m" style="overflow:visible"><path d="M0 0h1v1z" fill="context-fill"/></marker>
        <marker id="empty" markerWidth="0"><path d="M0 0h5v5z"/></marker>
        <g marker="url(#m)" fill="blue">
          <polygon points="0,1 9,1 9,2" style="marker:none;marker-end:url('#m')" paint-order="markers"/>
          <line x2="5" marker-start="url(#empty)" marker-end="none"/>
        </g>
        """)
        XCTAssertTrue(c.clips.isEmpty)
        let shapes = c.nodes.filter { !$0.group }
        XCTAssertEqual(shapes.map(\.fill), Array(repeating: .color(0x0000_ffff), count: 3))
        XCTAssertEqual(shapes.map(\.verbCount), [4, 4, 2])
        XCTAssertEqual(c.transform(try XCTUnwrap(c.nodes.first).transform).ty, 1)
    }

    func testCyclicAndExternalMarkersKeepTheOriginalPath() throws {
        let svg = """
        <svg viewBox="0 0 100 100">
          <marker id="a"><use href="#arrow"/></marker>
          <defs><path id="arrow" d="M0 0h2v2z" marker-end="url(#a)"/></defs>
          <path d="M2 3h7" stroke="blue" marker-start="url(icons.svg#m)" marker-end="url(#a)"/>
        </svg>
        """
        let (vector, warnings) = try LoomSVG.compile(svg, limits: .untrusted)
        XCTAssertTrue(warnings.contains("external references are ignored"))
        XCTAssertTrue(warnings.contains("a marker cycle is ignored"))
        XCTAssertEqual(vector.content.nodes.filter { !$0.group }.map(\.verbCount), [2, 4])
    }

    func testSplitPaintOrderPreservesDashesAndContextWhenTheLineIsHidden() throws {
        let c = try compile("""
        <marker id="m" markerUnits="userSpaceOnUse"><path d="M0 0h1v1z" fill="context-stroke"/></marker>
        <path d="M0 0H5V2Z" fill="gold" stroke="red" stroke-width="3" stroke-dasharray="1 2"
              stroke-linecap="round" stroke-opacity=".6" paint-order="fill markers stroke" marker-end="url(#m)"/>
        <line x2="10" stroke="blue" stroke-width="0" fill="none" marker-end="url(#m)"/>
        """)
        let shapes = c.nodes.filter { !$0.group }
        XCTAssertEqual(shapes.map(\.fill), [.color(0xffd7_00ff), .color(0xff00_00ff), .none, .color(0x0000_ffff)])
        XCTAssertEqual(shapes.first { !$0.stroke.isNone }?.dashCount, 2)
    }

    func testSameViewportAcrossManyShapesUsesOneClip() throws {
        let line = "<line x2='5' marker-end='url(#m)'/>"
        let svg = "<svg viewBox='0 0 10 10'><marker id='m'><rect width='1' height='1'/></marker>\(String(repeating: line, count: 18))</svg>"
        let result = try LoomSVG.compile(svg, limits: .skinIcon)
        XCTAssertEqual(result.vector.content.clips.count, 1)
        XCTAssertEqual(result.vector.content.nodes.filter { $0.clip >= 0 }.count, 18)
    }

    func testClipOnTheHostIncludesItsMarkers() throws {
        let c = try compile("""
        <defs>
          <clipPath id="crop"><rect width="8" height="8"/></clipPath>
          <marker id="m"><rect width="2" height="2"/></marker>
        </defs>
        <line x2="7" stroke="red" clip-path="url(#crop)" marker-end="url(#m)"/>
        """)
        let host = try XCTUnwrap(c.nodes.first)
        XCTAssertTrue(host.group)
        XCTAssertEqual(Int(host.end), c.nodes.count)
        XCTAssertEqual(c.nodes.filter { $0.clip >= 0 }.map(\.clip), [0, 1])
    }

    func testUnsupportedMarkerPaintAndClipLeaveHostGeometryAlone() throws {
        let svg = """
        <svg viewBox="0 0 10 10">
          <defs>
            <linearGradient id="g"><stop stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient>
            <clipPath id="clip" clipPathUnits="objectBoundingBox"><rect width=".5" height="1"/></clipPath>
            <marker id="m"><path d="M0 0h8v8z" fill="context-stroke"/></marker>
          </defs>
          <path d="M0 0L5 5" stroke="url(#g)" marker-end="url(#m)"/>
          <path d="M0 0L5 5" stroke="red" clip-path="url(#clip)" marker-end="url(#m)"/>
        </svg>
        """
        let (vector, warnings) = try LoomSVG.compile(svg)
        XCTAssertEqual(vector.content.nodes.count, 2)
        XCTAssertEqual(warnings, ["gradient context paint on markers is ignored", "markers under an objectBoundingBox clip are ignored"])
    }

    func testRepeatedMarkersRespectDrawingLimits() throws {
        let svg = """
        <svg viewBox="0 0 100 100">
          <marker id="m"><rect width="1" height="1"/></marker>
          <path d="M0 0H1H2H3H4H5" marker="url(#m)"/>
        </svg>
        """
        for (limit, value) in [(\VectorLimits.maxNodes, 10), (\.maxClips, 0), (\.maxUseDepth, 0), (\.maxPoints, 7)] {
            var limits = VectorLimits.skinIcon
            limits[keyPath: limit] = value
            XCTAssertThrowsError(try LoomSVG.compile(svg, limits: limits), "\(limit)")
        }
    }

    func testLargeArcKeepsAllCubicsWithoutMarkingTheirJoins() throws {
        let c = try compile("""
        <defs><marker id="m" orient="auto"><path d="M0 0h2v1z"/></marker></defs>
        <path d="M40 50H30A20 20 0 1 1 50 30" fill="none" stroke="black" marker-mid="url(#m)" marker-end="url(#m)"/>
        """)
        let path = try XCTUnwrap(c.nodes.first { !$0.group && !$0.stroke.isNone })
        var verbs: [VectorVerb] = []
        c.steps(path) { verb, _ in verbs.append(verb) }
        XCTAssertEqual(verbs, [.move, .line, .cubic, .cubic, .cubic])
        assertMarkerPoints(c, [30, 50, 28, 50, 28, 49, 50, 30, 50, 32, 49, 32])
    }
}
