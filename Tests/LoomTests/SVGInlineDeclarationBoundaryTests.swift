import XCTest
@testable import LoomCompiler
import LoomCore

final class SVGInlineDeclarationBoundaryTests: XCTestCase {
    func testSemicolonsInsideInlineValuesDoNotCreateDeclarations() throws {
        for style in [
            "font-family:'x;fill:red!important;y';stroke:blue",
            "background-image:url(data:image/svg+xml;fill:red!important;y);stroke:blue",
        ] {
            let svg = """
            <svg viewBox="0 0 10 10"><rect width="1" height="1" fill="green" style="\(style)"/></svg>
            """
            let node = try XCTUnwrap(LoomSVG.compile(svg).vector.content.nodes.first)
            XCTAssertEqual(node.fill, .color(0x0080_00ff), style)
            XCTAssertEqual(node.stroke, .color(0x0000_ffff), style)
        }
    }

    func testQuotedTextCannotBlockStylesheetImportantDeclarations() throws {
        let svg = """
        <svg viewBox="0 0 10 10"><style>.a { fill:blue!important }</style>
          <rect class="a" width="1" height="1" style="font-family:'x;fill:red!important;y';fill:green"/>
        </svg>
        """
        let node = try XCTUnwrap(LoomSVG.compile(svg).vector.content.nodes.first)
        XCTAssertEqual(node.fill, .color(0x0000_ffff))
    }

    func testRealDeclarationsAfterQuotesAndMalformedValues() throws {
        let valid = """
        <svg viewBox="0 0 10 10"><style>.a { fill:blue!important }</style>
          <rect class="a" width="1" height="1" style="font-family:'x;fill:red;y';fill:rgb(0,128,0)!important;stroke:blue"/>
        </svg>
        """
        let validNode = try XCTUnwrap(LoomSVG.compile(valid).vector.content.nodes.first)
        XCTAssertEqual(validNode.fill, .color(0x0080_00ff))
        XCTAssertEqual(validNode.stroke, .color(0x0000_ffff))

        let malformed = """
        <svg viewBox="0 0 10 10"><rect width="1" height="1" fill="green" style="font-family:'x;fill:red!important;y"/></svg>
        """
        let malformedNode = try XCTUnwrap(LoomSVG.compile(malformed).vector.content.nodes.first)
        XCTAssertEqual(malformedNode.fill, .color(0x0080_00ff))

        let styledMalformed = """
        <svg viewBox="0 0 10 10"><style>.a { fill:blue!important }</style>
          <rect class="a" width="1" height="1" fill="green" style="font-family:'x;fill:red!important;y"/>
        </svg>
        """
        let styledNode = try XCTUnwrap(LoomSVG.compile(styledMalformed).vector.content.nodes.first)
        XCTAssertEqual(styledNode.fill, .color(0x0000_ffff))
    }

    func testUnsupportedInlinePaintsKeepTheEarlierPaint() throws {
        let svg = """
        <svg viewBox="0 0 10 10">
          <defs><linearGradient id="g">
            <stop stop-color="red" style="stop-color:red;stop-color:color(display-p3 1 0 0);stop-opacity:1"/>
            <stop offset="1" stop-color="blue" style="stop-color:color(display-p3 0 0 1)"/>
          </linearGradient></defs>
          <rect width="1" height="1" fill="green" style="fill:red;fill:color(display-p3 1 0 0);fill-opacity:1"/>
          <rect width="1" height="1" fill="green" style="fill:color(display-p3 1 0 0)"/>
          <rect width="1" height="1" fill="none" stroke="green" style="stroke:blue;stroke:color(display-p3 0 0 1)"/>
          <rect width="1" height="1" fill="url(#g)"/>
        </svg>
        """
        let result = try LoomSVG.compile(svg)
        let content = result.vector.content
        XCTAssertEqual(content.nodes.map(\.fill), [.color(0xff00_00ff), .color(0x0080_00ff), .none, .gradient(0)])
        XCTAssertEqual(content.nodes.map(\.stroke), [.none, .none, .color(0x0000_ffff), .none])
        XCTAssertEqual(content.gradients.first?.colors, [0xff00_00ff, 0x0000_ffff])
        XCTAssertEqual(result.warnings, ["unknown paint color(display-p3 1 0 0)", "unknown paint color(display-p3 0 0 1)"])
    }

    func testUnknownPaintAttributesInheritLikeInlineDeclarations() throws {
        for value in ["", "undefined", "oklch(60% 0.2 20)"] {
            for paint in ["fill=\"\(value)\" stroke=\"\(value)\"", "style=\"fill:\(value);stroke:\(value)\""] {
                let result = try LoomSVG.compile("""
                <svg viewBox="0 0 10 10">
                  <rect width="1" height="1" \(paint)/>
                  <g fill="red" stroke="blue"><rect width="1" height="1" \(paint)/></g>
                  <g fill="none" stroke="blue"><rect width="1" height="1" \(paint)/></g>
                </svg>
                """)
                let nodes = result.vector.content.nodes
                XCTAssertEqual(nodes.map(\.fill), [.color(0x0000_00ff), .color(0xff00_00ff), .none], paint)
                XCTAssertEqual(nodes.map(\.stroke), [.none, .color(0x0000_ffff), .color(0x0000_ffff)], paint)
                XCTAssertEqual(result.warnings, ["unknown paint \(value)"], paint)
            }
        }
    }

    func testMissingPaintServersFallBackToCurrentColor() throws {
        let result = try LoomSVG.compile("""
        <svg viewBox="0 0 10 10">
          <rect width="1" height="1" fill="url(#gone) currentColor" stroke="url(other.svg#g) currentColor"/>
          <rect width="1" height="1" color="red" fill="url(#gone) currentColor"/>
          <rect width="1" height="1" fill="url(#gone) blue"/>
          <rect width="1" height="1" fill="url(#gone) none" stroke="red"/>
        </svg>
        """)
        let nodes = result.vector.content.nodes
        XCTAssertEqual(nodes.map(\.fill), [.current, .color(0xff00_00ff), .color(0x0000_ffff), .none])
        XCTAssertEqual(nodes.map(\.stroke), [.current, .none, .none, .color(0xff00_00ff)])
    }
}
