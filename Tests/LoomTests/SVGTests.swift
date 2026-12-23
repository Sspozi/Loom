import XCTest
import LoomGeometry
@testable import LoomCompiler
@testable import LoomCore

final class SVGTests: XCTestCase {
    func testMalformedAttributesAreRejected() {
        XCTAssertThrowsError(try LoomSVG.compile(#"<svg viewBox="0 0 1 1" viewBox="0 0 2 2"></svg>"#)) { error in
            XCTAssertEqual((error as? SVGError)?.message, "duplicate attribute viewBox")
        }
        XCTAssertThrowsError(try LoomSVG.compile(#"<svg viewBox></svg>"#)) { error in
            XCTAssertEqual((error as? SVGError)?.message, "unquoted attribute viewBox")
        }
    }

    func vector(_ svg: String, limits: VectorLimits = .app) throws -> (VectorContent, [String]) {
        let (v, w) = try LoomSVG.compile(svg, limits: limits)
        return (v.content, w)
    }

    func verbs(_ c: VectorContent, _ n: VectorNode) -> [VectorVerb] {
        c.verbs[Int(n.verbStart)..<Int(n.verbStart + n.verbCount)].map { VectorVerb(rawValue: $0)! }
    }

    func testRootDisplayNoneSuppressesVisibleDescendants() throws {
        for attribute in ["display='none'", "style='display: none'"] {
            let (content, _) = try vector("<svg width='12' height='8' \(attribute)><rect display='inline' width='12' height='8'/></svg>")
            XCTAssertEqual(content.width, 12)
            XCTAssertEqual(content.height, 8)
            XCTAssertTrue(content.nodes.isEmpty, attribute)
            XCTAssertTrue(content.points.isEmpty, attribute)
        }
    }

    func testUseOpacityMultipliesTheSymbolOpacity() throws {
        for declared in ["opacity=\".5\"", "style=\"opacity: .5\""] {
            let (c, _) = try vector("""
            <svg viewBox="0 0 10 10">
              <defs><symbol id="s" \(declared)><rect width="10" height="10"/></symbol></defs>
              <use href="#s" opacity=".5"/>
            </svg>
            """)
            XCTAssertEqual(c.nodes.map(\.opacity).reduce(1, *), 0.25, declared)
        }
    }

    func testUsePreservesReferencedSVGOrigin() throws {
        let (c, warnings) = try vector("""
        <svg viewBox="0 0 120 100">
          <defs>
            <svg id="icon" x="7" y="11" width="10" height="10" viewBox="0 0 10 10"><rect width="10" height="10"/></svg>
            <symbol id="badge" viewBox="0 0 2 2"><rect width="2" height="2"/></symbol>
          </defs>
          <use href="#icon" x="3" y="5" width="20" height="20"/>
          <svg x="40" y="20" width="20" height="20"><use href="#badge" x="2" y="3" width="8" height="8"/></svg>
        </svg>
        """)
        XCTAssertEqual(warnings, [])
        XCTAssertEqual(c.nodes.map { c.transform($0.transform) }, [
            CGAffineTransform(a: 2, b: 0, c: 0, d: 2, tx: 10, ty: 16),
            CGAffineTransform(a: 4, b: 0, c: 0, d: 4, tx: 42, ty: 23),
        ])
    }

    func testHiddenSymbolIsDrawnByUse() throws {
        for hidden in ["display='none'", "style='display:none'", "style='display:none !important'"] {
            let (c, _) = try vector("<svg viewBox='0 0 9 9'><symbol id='s' \(hidden)><path d='M0 0h9v9z'/></symbol><use href='#s'/></svg>")
            XCTAssertEqual(c.nodes.count, 1, hidden)
        }
    }

    func testClipPathOnUseMovesWithTheUse() throws {
        let (c, _) = try vector("""
        <svg viewBox="0 0 100 20">
          <defs><clipPath id="half"><rect width="5" height="10"/></clipPath><rect id="box" width="10" height="10"/><symbol id="icon" viewBox="0 0 5 5"><rect width="5" height="5"/></symbol></defs>
          <use href="#box" x="10" transform="translate(40 2)" clip-path="url(#half)"/>
          <use href="#icon" x="10" width="10" height="10" transform="translate(60 2)" clip-path="url(#half)"/>
        </svg>
        """)
        XCTAssertEqual(c.nodes.map(\.group), [true, false, true, false])
        XCTAssertEqual(c.nodes.map(\.clip), [0, -1, 0, -1])
        XCTAssertEqual(c.transform(c.nodes[0].transform), CGAffineTransform(translationX: 50, y: 2))
        XCTAssertEqual(c.transform(c.nodes[1].transform), .identity)
        XCTAssertEqual(c.transform(c.nodes[2].transform), CGAffineTransform(translationX: 70, y: 2))
        XCTAssertEqual(c.transform(c.nodes[3].transform), CGAffineTransform(scaleX: 2, y: 2))
    }

    func testZeroSizedNestedViewportsSuppressOnlyTheirOwnContents() throws {
        let (c, _) = try vector("""
        <svg viewBox="0 0 48 48">
          <defs><symbol id="icon" viewBox="0 0 24 24"><circle r="8"/></symbol><rect id="box" width="4" height="4"/></defs>
          <svg width="0" height="48"><rect width="24" height="24"/></svg>
          <use href="#icon" width="24" height="0%"/>
          <use href="#box" width="0" height="0"/>
          <rect width="100%" height="100%"/>
        </svg>
        """)
        XCTAssertEqual(c.nodes.count, 2)
        XCTAssertEqual(c.nodes.map { c.points[Int($0.pointStart) + 2] }, [4, 48])
    }

    func testNestedViewportsDefaultToTheWholeParentViewport() throws {
        let (c, _) = try vector("""
        <svg viewBox="0 0 48 48">
          <defs><symbol id="icon" viewBox="0 0 24 24"><rect width="100%" height="100%"/></symbol><symbol id="sized" width="12" height="12" viewBox="0 0 24 24"><rect width="24" height="24"/></symbol></defs>
          <use href="#icon"/>
          <svg viewBox="0 0 24 24"><rect width="24" height="24"/></svg>
          <use href="#sized"/>
          <use href="#sized" width="24" height="24"/>
          <svg width="24" height="24"><use href="#icon"/></svg>
          <rect width="100%" height="100%"/>
        </svg>
        """)
        let widths = c.nodes.map { n in
            [0, 2].map { CGPoint(x: CGFloat(c.points[Int(n.pointStart) + $0]), y: 0).applying(c.transform(n.transform)).x }
        }
        XCTAssertEqual(widths, [[0, 48], [0, 48], [0, 12], [0, 24], [0, 24], [0, 48]])
    }

    func testUserSpacePercentagesFollowEachViewport() throws {
        let (c, _) = try vector("""
        <svg viewBox="0 0 48 48">
          <defs>
            <linearGradient id="fade" gradientUnits="userSpaceOnUse"><stop offset="0"/><stop offset="1" stop-color="red"/></linearGradient>
            <clipPath id="all"><rect width="100%" height="100%"/></clipPath>
            <symbol id="icon" viewBox="0 0 24 24"><rect width="24" height="24" fill="url(#fade)" clip-path="url(#all)"/></symbol>
          </defs>
          <use href="#icon"/>
          <rect width="48" height="48" fill="url(#fade)" clip-path="url(#all)"/>
        </svg>
        """)
        XCTAssertEqual(c.gradients.map { $0.coords[2] }, [24, 48])
        XCTAssertEqual(c.clips.count, 2)
    }

    func testInheritedCurrentColorFollowsTheShapeColor() throws {
        let (c, _) = try vector("""
        <svg viewBox="0 0 48 48">
          <g color="#ff0000" fill="currentColor" stroke="currentColor">
            <rect width="8" height="8" color="#0000ff"/>
            <rect width="8" height="8"/>
          </g>
          <g fill="currentColor"><rect width="8" height="8" color="#00ff00"/></g>
        </svg>
        """)
        XCTAssertEqual(c.nodes.map(\.fill), [.color(0x0000_ffff), .color(0xff00_00ff), .color(0x00ff_00ff)])
        XCTAssertEqual(c.nodes.prefix(2).map(\.stroke), [.color(0x0000_ffff), .color(0xff00_00ff)])
    }

    func testInheritKeepsTheParentVisibilityAndFillRules() throws {
        let (c, _) = try vector("""
        <svg viewBox="0 0 48 48">
          <defs><clipPath id="hole" clip-rule="evenodd"><rect width="24" height="24" clip-rule="inherit"/></clipPath></defs>
          <g visibility="hidden"><rect width="48" height="48" visibility="inherit"/></g>
          <g fill-rule="evenodd"><rect width="48" height="48" fill-rule="inherit" clip-path="url(#hole)"/></g>
        </svg>
        """)
        XCTAssertEqual(c.nodes.map(\.evenOdd), [true])
        XCTAssertEqual(c.clipNodes.map(\.evenOdd), [true])
    }

    func testClipPathInheritsTheFillRuleOfItsAncestors() throws {
        let (c, _) = try vector("""
        <svg viewBox="0 0 90 90" style="fill-rule:evenodd;clip-rule:evenodd">
          <defs>
            <clipPath id="ring"><path d="M0 0h90v90H0zM30 30h30v30H30z"/></clipPath>
            <g clip-rule="nonzero"><clipPath id="solid"><path d="M0 0h90v90H0zM30 30h30v30H30z"/></clipPath></g>
          </defs>
          <rect width="90" height="90" clip-path="url(#ring)"/>
          <g clip-rule="evenodd"><rect width="90" height="90" clip-path="url(#solid)"/></g>
        </svg>
        """)
        XCTAssertEqual(c.nodes.map(\.clip), [0, 1])
        XCTAssertEqual(c.clipNodes.map(\.evenOdd), [true, false])
    }

    func testUnpaintedShapesCountForTheBoxOfAClippedGroup() throws {
        for hidden in ["fill='none'", "visibility='hidden'"] {
            let shapes = "<rect width='40' height='40' \(hidden)/><rect width='10' height='40'/>"
            let (c, _) = try vector("""
            <svg viewBox="0 0 40 40">
              <clipPath id="half" clipPathUnits="objectBoundingBox"><rect width=".5" height="1"/></clipPath>
              <g clip-path="url(#half)">\(shapes)</g><g>\(shapes)</g>
            </svg>
            """)
            XCTAssertEqual(c.nodes.map(\.group), [true, false, false, false], hidden)
            XCTAssertEqual(c.nodes[1].fill, .none, hidden)
            XCTAssertEqual(c.points[Int(c.nodes[1].pointStart) + 2], 40, hidden)
        }
    }

    func testBoundingBoxClipPercentagesAreFractionsOfTheBox() throws {
        let (c, _) = try vector("""
        <svg viewBox="0 0 48 48">
          <defs><clipPath id="half" clipPathUnits="objectBoundingBox"><rect width="50%" height="100%"/></clipPath></defs>
          <rect width="48" height="48" clip-path="url(#half)"/>
          <rect width="100%" height="100%"/>
        </svg>
        """)
        let start = Int(try XCTUnwrap(c.clipNodes.first).pointStart)
        XCTAssertEqual(Array(c.points[start..<start + 8]), [0, 0, 0.5, 0, 0.5, 1, 0, 1])
        XCTAssertEqual(c.points.last, 48)
    }

    func testZeroLengthGradientsPaintTheLastStop() throws {
        for gradient in [
            #"linearGradient x1="0.5" x2="50%""#,
            #"linearGradient gradientUnits="userSpaceOnUse" x1="4" y1="4" x2="4" y2="4""#,
            #"radialGradient r="0""#,
        ] {
            let name = String(gradient.prefix { $0 != " " })
            let (c, _) = try vector("""
            <svg viewBox="0 0 10 10">
              <\(gradient) id="g"><stop stop-color="red"/><stop offset="1" stop-color="blue"/></\(name)>
              <rect width="10" height="10" fill="url(#g)"/>
            </svg>
            """)
            XCTAssertEqual(c.nodes.first?.fill, .color(0x0000_ffff), gradient)
        }
    }

    func testRootSizeReadsTheStyleAttribute() throws {
        let (icon, _) = try vector("<svg style='width:24px;height:24px' viewBox='0 0 512 512'><path d='M0 0h512v512z'/></svg>")
        XCTAssertEqual([icon.width, icon.height], [24, 24])
        XCTAssertEqual(icon.viewBox, [0, 0, 512, 512])
        let (oneSide, _) = try vector("<svg width='90' height='60' style='height:10px' viewBox='0 0 30 20'><path d='M0 0h9v9z'/></svg>")
        XCTAssertEqual([oneSide.width, oneSide.height], [90, 10])
        let (relative, _) = try vector("<svg width='24' height='12' style='width:100%;height:auto' viewBox='0 0 512 256'><path d='M0 0h9v9z'/></svg>")
        XCTAssertEqual([relative.width, relative.height], [24, 12])
        let skinIcon = try LoomSkinIcons.vector("<svg style='width:24px;height:24px' viewBox='0 0 512 512'><path d='M0 0h512v512z'/></svg>")
        XCTAssertEqual(skinIcon.content.width, 24)
    }

    func testInlineSvgCompilesIntoTheDocument() throws {
        let doc = try LoomCompiler.compile(##"Svg("""<svg viewBox="0 0 24 24"><path d="M2 2h20v20H2z" fill="#f00"/></svg>""").id("icon")"##)
        XCTAssertEqual(doc.vectors.count, 1)
        XCTAssertEqual(doc.nodes[Int(doc.root)].kind, .svg)
        let c = doc.vectors[0].content
        XCTAssertEqual(c.width, 24)
        XCTAssertEqual(c.height, 24)
        XCTAssertEqual(c.nodes.count, 1)
        XCTAssertEqual(verbs(c, c.nodes[0]), [.move, .line, .line, .line, .close])
        XCTAssertEqual(Array(c.points), [2, 2, 22, 2, 22, 22, 2, 22])
        XCTAssertEqual(c.nodes[0].fill, .color(0xff00_00ff))
        let data = doc.encoded()
        XCTAssertEqual(data[4], 5)
        let decoded = try Document(data: data)
        XCTAssertEqual(decoded.vectors, doc.vectors)
        XCTAssertEqual(decoded.vectors[0].digest, doc.vectors[0].digest)
        let runtime = LoomRuntime(document: decoded)
        XCTAssertTrue(runtime.root.style.vector === decoded.vectors[0])
    }

    func testMultipleSVGShapesAndClipPathsKeepIndependentCoordinateRanges() throws {
        let source = #"""
        <svg viewBox="0 0 32 32">
          <defs><clipPath id="crop"><path d="M0 0h8v8z"/><circle cx="6" cy="6" r="2"/></clipPath></defs>
          <g clip-path="url(#crop)">
            <path d="M2 3h4"/>
            <line x1="8" y1="9" x2="10" y2="11"/>
            <polygon points="12,13 14,15 16,17"/>
            <path d="M20 21L22 23X"/>
          </g>
        </svg>
        """#
        let (content, warnings) = try vector(source)
        let shapes = content.nodes.filter { !$0.group }
        XCTAssertEqual(content.clipNodes.count, 2)
        XCTAssertEqual(shapes.map { verbs(content, $0) }, [
            [.move, .line], [.move, .line], [.move, .line, .line, .close], [.move, .line],
        ])
        XCTAssertEqual(Array(content.points.suffix(18)), [2, 3, 6, 3, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 20, 21, 22, 23])
        XCTAssertEqual(shapes.map(\.pointStart), [shapes[0].pointStart, shapes[0].pointStart + 4, shapes[0].pointStart + 8, shapes[0].pointStart + 14])
        XCTAssertEqual(warnings, ["path data has an error; drawn up to it"])
    }

    func testVectorFloatArraysPreserveBitPatterns() throws {
        let negativeZero = Float(bitPattern: 0x8000_0000)
        let coordinates: [Float] = [negativeZero, 0.125, -2.75, .leastNonzeroMagnitude]
        for repetitions in [1, 33] {
            var content = VectorContent()
            content.width = 32
            content.height = 32
            content.viewBox = [0, 0, 32, 32]
            for _ in 0..<repetitions { content.points += coordinates }
            content.verbs = [VectorVerb.move.rawValue] + Array(repeating: VectorVerb.line.rawValue, count: content.pointCount - 1)
            content.transforms = [1, negativeZero, 0, 1, -3.25, 0.5]
            content.dashes = [negativeZero, 1.5, 2.25]
            var node = VectorNode()
            node.end = 1
            node.verbCount = Int32(content.verbs.count)
            node.transform = 0
            node.stroke = .current
            node.dashCount = Int32(content.dashes.count)
            content.nodes = [node]

            let source = LoomVector(content)
            let bytes = source.encoded()
            let decoded = try LoomVector.decode(bytes)
            XCTAssertEqual(decoded.content.points.map(\.bitPattern), content.points.map(\.bitPattern))
            XCTAssertEqual(decoded.content.transforms.map(\.bitPattern), content.transforms.map(\.bitPattern))
            XCTAssertEqual(decoded.content.dashes.map(\.bitPattern), content.dashes.map(\.bitPattern))
            XCTAssertEqual(decoded.digest, source.digest)
            XCTAssertEqual(decoded.encoded(), bytes)
        }
    }

    func testDocumentsWithoutSvgKeepFormatFour() throws {
        let data = try LoomCompiler.compile("Text(\"a\")").encoded()
        XCTAssertEqual(data[4], 4)
        XCTAssertNoThrow(try Document(data: data))
    }

    func testIdenticalDrawingsAreStoredOnce() throws {
        let svg = ##"<svg viewBox="0 0 2 2"><rect width="2" height="2"/></svg>"##
        let doc = try LoomCompiler.compile("VStack { Svg(\"\(svg)\"); Svg(\"\(svg)\") }".replacingOccurrences(of: "\"<", with: "\"\"\"<").replacingOccurrences(of: ">\"", with: ">\"\"\""))
        XCTAssertEqual(doc.vectors.count, 1)
    }

    func testRawTripleQuotedStrings() throws {
        let doc = try LoomCompiler.compile("Text(\"\"\"\nsay \"hi\" \\(x) \\n\"\"\")")
        guard case let .constant(v)? = doc.nodes[Int(doc.root)].prop(.text) else { return XCTFail() }
        XCTAssertEqual(v.text, "say \"hi\" \\(x) \\n")
    }

    func testNumberScannerPreservesDecimalBitsAndTokenBoundaries() {
        for token in [
            "0", "-0", "-0.0", "+.5", "-.00125", "12.", "+0007.10", ".999999999999999",
            "999999999999999", "12345678901234.5", "0.123456789012345", "9007199254740993",
            "1.0000000000000001", "3e-4", "-.5E+2", "5e-324", "1e309",
        ] {
            var scanner = NumberScanner(token + "-2.5L")
            let expected = Double(token).flatMap { $0.isFinite ? $0 : nil }
            XCTAssertEqual(scanner.number()?.bitPattern, expected?.bitPattern, token)
            XCTAssertEqual(scanner.i, token.utf8.count, token)
            XCTAssertEqual(scanner.number(), -2.5, token)
            XCTAssertEqual(scanner.rest(), "L", token)
        }

        var adjacent = NumberScanner(" , .25.75e+L")
        XCTAssertEqual(adjacent.number(), 0.25)
        XCTAssertEqual(adjacent.number(), 0.75)
        XCTAssertEqual(adjacent.rest(), "e+L")
        var invalid = NumberScanner(" , -.Z")
        XCTAssertNil(invalid.number())
        XCTAssertEqual(invalid.rest(), "-.Z")
    }

    func testShapesArcsAndPathGrammar() throws {
        let (c, w) = try vector("""
        <svg viewBox="0 0 100 100">
          <circle cx="50" cy="50" r="10"/>
          <rect x="1" y="1" width="20" height="10" rx="3"/>
          <ellipse cx="5" cy="5" rx="4" ry="2"/>
          <line x1="0" y1="0" x2="10" y2="10" stroke="black"/>
          <polyline points="0,0 10,0 10,10" fill="none" stroke="red"/>
          <polygon points="0 0 1 0 1 1"/>
          <path d="M10 10 a5 5 0 1 0 10 0 A5 5 0 0110 10 Q15 0 20 10 T30 10 C35 0 40 0 45 10 S55 20 60 10 l1-1.5.5e1-2 h2 v-2 z"/>
        </svg>
        """)
        XCTAssertEqual(w, [])
        XCTAssertEqual(c.nodes.count, 7)
        XCTAssertEqual(verbs(c, c.nodes[0]), [.move, .cubic, .cubic, .cubic, .cubic, .close])
        XCTAssertEqual(verbs(c, c.nodes[1]).filter { $0 == .cubic }.count, 4)
        XCTAssertEqual(verbs(c, c.nodes[3]), [.move, .line])
        XCTAssertEqual(c.nodes[4].fill, .none)
        XCTAssertEqual(verbs(c, c.nodes[5]), [.move, .line, .line, .close])
        let path = verbs(c, c.nodes[6])
        XCTAssertEqual(path.first, .move)
        XCTAssertEqual(path.filter { $0 == .quad }.count, 2)
        XCTAssertTrue(path.filter { $0 == .cubic }.count >= 4)
        XCTAssertEqual(path.last, .close)
        let p = Int(c.nodes[6].pointStart)
        XCTAssertEqual(c.points[p + 2 + 4], 15, accuracy: 0.001)
        XCTAssertEqual(c.points[p + 2 + 10], 20, accuracy: 0.001)
        XCTAssertEqual(c.points[p + 2 + 11], 10, accuracy: 0.001)
    }

    func testDashArraysAcceptCarriageReturnSeparators() throws {
        for separator in ["&#13;", "\r", "\r\n"] {
            let (content, warnings) = try vector("<svg viewBox='0 0 20 20'><rect width='12' height='8' stroke='black' stroke-dasharray='1" + separator + "2'/></svg>")
            XCTAssertEqual(warnings, [], separator)
            XCTAssertEqual(content.nodes.count, 1, separator)
            let node = content.nodes[0]
            XCTAssertEqual(node.dashCount, 2, separator)
            XCTAssertEqual(Array(content.dashes[Int(node.dashStart)..<Int(node.dashStart + node.dashCount)]), [1, 2], separator)
        }
    }

    func testPathLengthScalesTheDashes() throws {
        let (c, _) = try vector("""
        <svg viewBox="0 0 100 100" stroke="red" stroke-dasharray="75 25" stroke-dashoffset="25">
          <circle cx="50" cy="50" r="40" pathLength="100"/>
          <path d="M0 0H200M0 9V109Q50 109 100 109Z" pathLength="50" stroke-dasharray="10"/>
          <path d="M0 0H200" pathLength="0"/>
        </svg>
        """)
        let circle = 2 * Float.pi * 40
        for (value, expected) in zip(c.dashes, [circle * 0.75, circle * 0.25]) { XCTAssertEqual(value, expected, accuracy: 0.05) }
        XCTAssertEqual(c.nodes[0].dashOffset, circle * 0.25, accuracy: 0.05)
        let outline = Float(400 + 100 * 2.0.squareRoot())
        for value in c.dashes[2..<4] { XCTAssertEqual(value, outline / 5, accuracy: 0.05) }
        XCTAssertEqual(Array(c.dashes[4...]), [75, 25])
        XCTAssertEqual(c.nodes[2].dashOffset, 25)
    }

    func testInvalidDashArraysKeepTheInheritedDash() throws {
        let (content, warnings) = try vector("""
        <svg viewBox="0 0 20 20">
          <g stroke="black" stroke-dasharray="1 2">
            <rect width="12" height="8"/>
            <rect width="12" height="8" stroke-dasharray="3,,4"/>
            <rect width="12" height="8" stroke-dasharray="bogus"/>
            <rect width="12" height="8" stroke-dasharray=",3 4"/>
            <rect width="12" height="8" stroke-dasharray="3 4,"/>
            <rect width="12" height="8" stroke-dasharray=""/>
          </g>
        </svg>
        """)
        XCTAssertEqual(warnings, [])
        XCTAssertEqual(content.nodes.count, 6)
        XCTAssertEqual(content.nodes.map(\.dashCount), Array(repeating: 2, count: 6))
        for node in content.nodes {
            XCTAssertEqual(Array(content.dashes[Int(node.dashStart)..<Int(node.dashStart + node.dashCount)]), [1, 2])
        }
    }

    func testRemLengthsSizeTheRootAndShapes() throws {
        let (content, _) = try vector("<svg width='2rem' height='1.5rem' viewBox='0 0 64 48'><rect x='0.5rem' width='2rem' height='1rem'/></svg>")
        XCTAssertEqual(content.width, 32)
        XCTAssertEqual(content.height, 24)
        XCTAssertEqual(content.nodes.count, 1)
        XCTAssertEqual(Array(content.points), [8, 0, 40, 0, 40, 16, 8, 16])
    }

    func testStylesGradientsClipsAndUse() throws {
        let (c, w) = try vector("""
        <svg width="200" height="100" viewBox="0 0 100 50" preserveAspectRatio="xMinYMax slice" color="#00ff00">
          <defs>
            <linearGradient id="base" x1="0" x2="1" spreadMethod="reflect"><stop offset="0" stop-color="red"/><stop offset="50%" stop-color="rgb(0, 0, 255)" stop-opacity=".5"/></linearGradient>
            <linearGradient id="derived" href="#base" gradientTransform="rotate(90)"/>
            <radialGradient id="r" gradientUnits="userSpaceOnUse" cx="10" cy="10" r="5" fx="8"><stop stop-color="#fff"/><stop offset="1" stop-color="#000"/></radialGradient>
            <clipPath id="clip" clipPathUnits="objectBoundingBox"><rect width=".5" height="1"/></clipPath>
            <path id="tri" d="M0 0L1 0L0 1z"/>
          </defs>
          <g transform="translate(10 0)" style="fill: url(#derived); stroke: currentColor; stroke-width: 2px">
            <rect width="10" height="10" stroke-dasharray="1 2 3" stroke-linecap="round" stroke-linejoin="bevel"/>
          </g>
          <circle cx="10" cy="10" r="5" fill="url(#r)" clip-path="url(#clip)" opacity=".5"/>
          <use href="#tri" x="5" y="5"/>
          <use xlink:href="#tri" transform="scale(2)"/>
        </svg>
        """)
        XCTAssertEqual(w, [])
        XCTAssertEqual(c.width, 200)
        XCTAssertEqual(c.viewBox, [0, 0, 100, 50])
        XCTAssertEqual(c.align, 7)
        XCTAssertTrue(c.slice)
        XCTAssertEqual(c.gradients.count, 2)
        XCTAssertEqual(c.gradients[0].spread, 1)
        XCTAssertEqual(c.gradients[0].offsets, [0, 0.5])
        XCTAssertEqual(c.gradients[0].colors, [0xff00_00ff, 0x0000_ff80])
        XCTAssertGreaterThanOrEqual(c.gradients[0].transform, 0)
        XCTAssertTrue(c.gradients[1].radial)
        XCTAssertTrue(c.gradients[1].userSpace)
        XCTAssertEqual(c.gradients[1].coords, [10, 10, 5, 8, 10, 0])
        XCTAssertEqual(c.nodes.count, 4)
        let rect = c.nodes[0]
        XCTAssertEqual(rect.fill, .gradient(0))
        XCTAssertEqual(rect.stroke, .color(0x00ff_00ff))
        XCTAssertEqual(rect.strokeWidth, 2)
        XCTAssertEqual(rect.cap, 1)
        XCTAssertEqual(rect.join, 2)
        XCTAssertEqual(Array(c.dashes[Int(rect.dashStart)..<Int(rect.dashStart + rect.dashCount)]), [1, 2, 3, 1, 2, 3])
        XCTAssertEqual(c.transform(rect.transform), CGAffineTransform(translationX: 10, y: 0))
        let circle = c.nodes[1]
        XCTAssertEqual(circle.clip, 0)
        XCTAssertEqual(circle.opacity, 0.5)
        XCTAssertFalse(c.clips[0].userSpace)
        XCTAssertEqual(c.clips[0].end - c.clips[0].start, 1)
        XCTAssertEqual(c.transform(c.nodes[2].transform), CGAffineTransform(translationX: 5, y: 5))
        XCTAssertEqual(c.transform(c.nodes[3].transform), CGAffineTransform(scaleX: 2, y: 2))
        XCTAssertNil(c.validate(.app))
    }

    func testUnsafeAndUnsupportedContentIsIgnoredWithWarnings() throws {
        let (c, w) = try vector("""
        <?xml version="1.0"?>
        <!DOCTYPE svg [<!ENTITY lol "lololol"><!ENTITY lol2 "&lol;&lol;&lol;">]>
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10" onload="alert(1)">
          <!-- a comment <rect/> -->
          <style>@import url(https://example.com/a.css); rect:hover { fill: red }</style>
          <script>alert(1)</script>
          <foreignObject><div xmlns="http://www.w3.org/1999/xhtml">x</div></foreignObject>
          <image href="https://example.com/a.png" width="10" height="10"/>
          <use href="https://example.com/b.svg#x"/>
          <text x="0" y="5">&lol2;</text>
          <rect width="10" height="10" fill="url(https://example.com/p)" filter="url(#f)" onclick="x()"/>
          <rect width="5" height="5" fill="#123"/>
        </svg>
        """)
        XCTAssertEqual(c.nodes.count, 1)
        XCTAssertEqual(c.nodes[0].fill, .color(0x1122_33ff))
        for expected in ["scripts", "event attributes", "foreignObject", "images", "external references", "text", "style selector", "filters"] {
            XCTAssertTrue(w.contains { $0.contains(expected) }, "missing warning about \(expected): \(w)")
        }
    }

    func testPaintOrderDrawsTheStrokeUnderTheFill() throws {
        let red = VectorPaint.color(0xff00_00ff), blue = VectorPaint.color(0x0000_ffff)
        for order in ["paint-order='stroke'", "style='paint-order:markers stroke fill'"] {
            let (c, warnings) = try vector("<svg viewBox='0 0 9 9' fill='red' stroke='blue'><g \(order)><path d='M0 0h9v9z'/><path d='M0 0h9v9z' paint-order='normal'/></g></svg>")
            XCTAssertEqual(c.nodes.map(\.fill), [.none, red, red], order)
            XCTAssertEqual(c.nodes.map(\.stroke), [blue, .none, blue], order)
            XCTAssertEqual(warnings, [])
        }
        let (faded, _) = try vector("<svg viewBox='0 0 9 9'><path d='M0 0h9v9z' transform='scale(2)' fill='red' stroke='blue' opacity='.5' paint-order='stroke'/><rect width='9' height='9'/></svg>")
        XCTAssertEqual(faded.nodes.map(\.group), [true, false, false, false])
        XCTAssertEqual(faded.nodes.map(\.end), [3, 2, 3, 4])
        XCTAssertEqual(faded.nodes.map(\.opacity), [0.5, 1, 1, 1])
        XCTAssertEqual(faded.nodes.map(\.transform), [0, -1, -1, -1])
    }

    func testMarkerNoneDoesNotWarn() throws {
        for style in ["marker:none", "marker-start:none;marker-mid:none;marker-end:none"] {
            let (_, warnings) = try vector("<svg viewBox='0 0 9 9'><path d='M0 0h9v9z' style='fill:#000000;\(style)'/></svg>")
            XCTAssertEqual(warnings, [], style)
        }
        let (_, warnings) = try vector("<svg viewBox='0 0 9 9'><path d='M0 0h9v9z' marker-start='none' marker-end='url(#arrow)'/></svg>")
        XCTAssertEqual(warnings, ["missing marker reference"])
    }

    func testCompilerReportsWarningsAndResolvesFiles() throws {
        var warnings: [CompileError] = []
        let files = ["icons/check.svg": ##"<svg viewBox="0 0 4 4"><script/><path d="M0 0L4 4" stroke="currentColor"/></svg>"##]
        let doc = try LoomCompiler.compile("Svg(\"icons/check.svg\").color(.accent)", resources: { files[$0] }, warnings: { warnings.append($0) })
        XCTAssertEqual(doc.vectors.count, 1)
        XCTAssertEqual(doc.vectors[0].content.nodes[0].stroke, .current)
        XCTAssertEqual(warnings.count, 1)
        XCTAssertThrowsError(try LoomCompiler.compile("Svg(\"missing.svg\")", resources: { files[$0] }))
        XCTAssertThrowsError(try LoomCompiler.compile("Svg(\"../secret.svg\")", resources: { _ in "<svg/>" }))
        XCTAssertThrowsError(try LoomCompiler.compile("state x = \"a.svg\"\nSvg(x)", resources: { files[$0] }))
        XCTAssertThrowsError(try LoomCompiler.compile(#"Svg("""<svg><rect></svg>""")"#))
        XCTAssertThrowsError(try LoomCompiler.compile(#"Svg("""<html/>""")"#))
    }

    func testWarningIdentifiesTheModuleFile() throws {
        var warnings: [CompileError] = []
        _ = try LoomCompiler.compile("import \"./icons.loom\"\nBadge()", modules: { _, _ in
            LoomModuleSource(id: "/modules/icons.loom", text: #"component Badge() { Svg("""<svg viewBox="0 0 4 4"><text>A</text></svg>""") }"#)
        }, warnings: { warnings.append($0) })
        XCTAssertEqual(warnings.map(\.file), ["/modules/icons.loom"])
        XCTAssertEqual(warnings.map(\.line), [1])
    }

    func testUntrustedLimits() throws {
        let many = "<svg viewBox=\"0 0 10 10\">" + String(repeating: "<rect width=\"1\" height=\"1\"/>", count: 2_500) + "</svg>"
        XCTAssertNoThrow(try vector(many, limits: .app))
        XCTAssertThrowsError(try vector(many, limits: .untrusted))
        let stops = "<svg><linearGradient id=\"g\">" + String(repeating: "<stop/>", count: 40) + "</linearGradient><rect width=\"1\" height=\"1\" fill=\"url(#g)\"/></svg>"
        XCTAssertThrowsError(try vector(stops, limits: .untrusted))
        var bomb = "<svg><defs><rect id=\"a0\" width=\"1\" height=\"1\"/>"
        for i in 1...12 { bomb += "<g id=\"a\(i)\">" + String(repeating: "<use href=\"#a\(i - 1)\"/>", count: 10) + "</g>" }
        bomb += "</defs><use href=\"#a12\"/></svg>"
        XCTAssertThrowsError(try vector(bomb, limits: .app))
        let cycle = "<svg><g id=\"a\"><use href=\"#a\"/><rect width=\"1\" height=\"1\"/></g></svg>"
        let (c, w) = try vector(cycle)
        XCTAssertEqual(c.nodes.count, 2)
        XCTAssertTrue(w.contains { $0.contains("cycle") })
        let deep = "<svg>" + String(repeating: "<g opacity=\"0.5\">", count: 200) + "<rect width=\"1\" height=\"1\"/>" + String(repeating: "</g>", count: 200) + "</svg>"
        XCTAssertThrowsError(try vector(deep))
        let big = "<svg>" + String(repeating: " ", count: VectorLimits.untrusted.maxSourceBytes) + "</svg>"
        XCTAssertThrowsError(try vector(big, limits: .untrusted))
        let points = "<svg><polyline stroke=\"red\" points=\"" + String(repeating: "1 2 ", count: 50_000) + "\"/></svg>"
        let (pc, _) = try vector(points, limits: .untrusted)
        XCTAssertLessThanOrEqual(pc.pointCount, VectorLimits.untrusted.maxPoints)
        var emptyBomb = "<svg><defs><g id=\"e0\"/>"
        for i in 1...3 { emptyBomb += "<g id=\"e\(i)\">" + String(repeating: "<use href=\"#e\(i - 1)\"/>", count: 50) + "</g>" }
        emptyBomb += "</defs><use href=\"#e3\"/></svg>"
        XCTAssertThrowsError(try vector(emptyBomb, limits: .untrusted))
        var invisibleBomb = "<svg><defs><rect id=\"z0\" width=\"0\" height=\"0\"/>"
        for i in 1...3 { invisibleBomb += "<g id=\"z\(i)\">" + String(repeating: "<use href=\"#z\(i - 1)\"/>", count: 50) + "</g>" }
        invisibleBomb += "</defs><use href=\"#z3\"/></svg>"
        XCTAssertThrowsError(try vector(invisibleBomb, limits: .untrusted))
        let clipCycle = "<svg width=\"10\" height=\"10\"><defs><clipPath id=\"c\"><g id=\"a\"><use href=\"#a\"/><rect width=\"1\" height=\"1\"/></g></clipPath></defs><rect width=\"1\" height=\"1\" clip-path=\"url(#c)\"/></svg>"
        let (cc, cw) = try vector(clipCycle, limits: .skinIcon)
        XCTAssertEqual(cc.clips.count, 1)
        XCTAssertTrue(cw.contains { $0.contains("cycle") })
        let clipSelfBomb = "<svg width=\"10\" height=\"10\"><defs><clipPath id=\"c\"><g id=\"a\">" + String(repeating: "<use href=\"#a\"/>", count: 100) + "</g></clipPath></defs><rect width=\"1\" height=\"1\" clip-path=\"url(#c)\"/></svg>"
        XCTAssertThrowsError(try vector(clipSelfBomb, limits: .skinIcon))
        let clipDeep = "<svg width=\"10\" height=\"10\"><defs><rect id=\"r0\" width=\"1\" height=\"1\"/><g id=\"r1\"><use href=\"#r0\"/></g><g id=\"r2\"><use href=\"#r1\"/></g><clipPath id=\"c\"><use href=\"#r2\"/></clipPath></defs><rect width=\"1\" height=\"1\" clip-path=\"url(#c)\"/></svg>"
        XCTAssertThrowsError(try vector(clipDeep, limits: .skinIcon))
        var clipDag = "<svg width=\"10\" height=\"10\"><defs><g id=\"g0\"><rect width=\"0\" height=\"0\"/></g>"
        for i in 1...3 { clipDag += "<g id=\"g\(i)\">" + String(repeating: "<use href=\"#g\(i - 1)\"/>", count: 30) + "</g>" }
        clipDag += "<clipPath id=\"c\"><use href=\"#g3\"/></clipPath></defs><rect width=\"1\" height=\"1\" clip-path=\"url(#c)\"/></svg>"
        XCTAssertThrowsError(try vector(clipDag, limits: .untrusted))
    }

    func testSvgLayoutUsesTheIntrinsicSizeAndAspect() throws {
        let doc = try LoomCompiler.compile(#"""
        VStack(spacing: 0, alignment: .leading) {
            Svg("""<svg width="40" height="20"><rect width="40" height="20"/></svg>""").id("natural")
            Svg("""<svg viewBox="0 0 40 20"><rect width="40" height="20"/></svg>""").frame(width: 100).id("width")
        }
        """#)
        final class Measurer: TextMeasurer {
            func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
            func imageSize(_ element: Element) -> CGSize { .zero }
        }
        let runtime = LoomRuntime(document: try Document(data: doc.encoded()))
        let engine = LayoutEngine(measurer: Measurer())
        engine.layout(runtime.root, in: CGSize(width: 300, height: 300))
        XCTAssertEqual(runtime.root.children[0].frame.size, CGSize(width: 40, height: 20))
        XCTAssertEqual(runtime.root.children[1].frame.size, CGSize(width: 100, height: 50))
    }

    func testDecoderRejectsInconsistentVectors() throws {
        var c = VectorContent()
        c.viewBox = [0, 0, 1, 1]
        var n = VectorNode()
        n.end = 1
        n.verbCount = 2
        c.verbs = [VectorVerb.move.rawValue, VectorVerb.line.rawValue]
        c.points = [0, 0]
        c.nodes = [n]
        XCTAssertNotNil(c.validate(.app))
        c.points = [0, 0, 1, 1]
        XCTAssertNil(c.validate(.app))
        let bytes = LoomVector(c).encoded()
        XCTAssertNoThrow(try LoomVector.decode(bytes))
        c.nodes[0].fill = .gradient(3)
        XCTAssertThrowsError(try LoomVector.decode(LoomVector(c).encoded()))
    }

    func testXMLReaderEntitiesAndErrorCases() throws {
        XCTAssertEqual(XMLReader.decodeEntities(Array("plain".utf8)[...]), "plain")
        XCTAssertEqual(XMLReader.decodeEntities(Array("&lt;&gt;&amp;&quot;&apos;".utf8)[...]), "<>&\"'")
        XCTAssertEqual(XMLReader.decodeEntities(Array("A&#66;&#x43;&#X1F600;".utf8)[...]), "ABC😀")
        XCTAssertEqual(XMLReader.decodeEntities(Array("&unknown; &noend &#xZZ; &;".utf8)[...]), "&unknown; &noend &#xZZ; &;")

        let (c, _) = try vector("""
        <?xml version="1.0"?>
        <!-- comment -->
        <svg:svg viewBox="0 0 10 10"><svg:rect width='4' height='6' fill="#0a0"/></svg:svg>
        """)
        XCTAssertEqual(c.nodes.count, 1)
        XCTAssertEqual(c.nodes[0].fill, .color(0x00aa_00ff))

        XCTAssertThrowsError(try vector("<svg><!-- unterminated"))
        XCTAssertThrowsError(try vector("<svg><rect width=\"4\"></svg>"))
        XCTAssertThrowsError(try vector("<svg><rect width=4/></svg>"))
        XCTAssertThrowsError(try vector("<svg><rect width=\"4/></svg>"))
        XCTAssertThrowsError(try vector("<svg><g><rect width=\"1\" height=\"1\"/></svg>"))
        XCTAssertThrowsError(try vector("   "))
    }

    func testNamespacePrefixesAreResolved() throws {
        let (c, warnings) = try vector("""
        <ns0:svg xmlns:ns0="http://www.w3.org/2000/svg" xmlns:ns1="http://www.w3.org/1999/xlink" xmlns:x="urn:other" viewBox="0 0 9 9">
          <ns0:defs><ns0:rect id="r" width="4" height="4"/></ns0:defs>
          <ns0:g fill="red"><ns0:use ns1:href="#r"/></ns0:g>
          <x:rect width="9" height="9"/>
        </ns0:svg>
        """)
        XCTAssertEqual(c.nodes.map(\.fill), [.color(0xff00_00ff)])
        XCTAssertEqual(warnings, [])
    }

    func testAttributeValuesReadLineBreaksAsSpaces() throws {
        for lineBreak in ["\n", "\r\n", "\t"] {
            let (c, warnings) = try vector("""
            <svg viewBox="0 0 24 24" preserveAspectRatio="xMinYMin\(lineBreak)slice">
              <path d="M0 0h9" fill="red\(lineBreak)" stroke="blue" stroke-dasharray="4\(lineBreak)2"/>
              <rect x="1\(lineBreak)" width="\(lineBreak)9" height="9"/>
            </svg>
            """)
            let name = lineBreak.debugDescription
            XCTAssertEqual(warnings, [], name)
            XCTAssertEqual(c.align, 1, name)
            XCTAssertTrue(c.slice, name)
            XCTAssertEqual(c.nodes.map(\.fill), [.color(0xff00_00ff), .color(0x0000_00ff)], name)
            XCTAssertEqual(Array(c.dashes), [4, 2], name)
            XCTAssertEqual(Array(c.points.suffix(8)), [1, 0, 10, 0, 10, 9, 1, 9], name)
        }
    }

    func testTransformFunctionsSplitByCRLF() {
        let expected = SVGBuilder.transform("translate(10 0) scale(2)")
        XCTAssertEqual(SVGBuilder.transform("translate(10 0)\r\nscale(2)"), expected)
        XCTAssertEqual(SVGBuilder.transform("translate(10 0)\r\n  scale(2)\r\n"), expected)
    }

    func testTransformSeparatorsAreOptional() {
        let spaced = SVGBuilder.transform("translate(10 -20) scale(2) rotate(90 .5 .5)")
        XCTAssertNotEqual(spaced, .identity)
        XCTAssertEqual(SVGBuilder.transform("translate(10 -20)scale(2)rotate(90 .5 .5)"), spaced)
        XCTAssertEqual(SVGBuilder.transform("translate(10-20)scale(2)rotate(90 .5.5)"), spaced)
        XCTAssertEqual(SVGBuilder.transform("translate(10-20),scale(2),rotate(90,.5,.5)"), spaced)
    }

    func testTransformOriginMovesTheFixedPoint() throws {
        func placed(_ attributes: String) throws -> (CGPoint, [String]) {
            let (c, warnings) = try vector("<svg viewBox='0 0 24 48'><path d='M12 0h9v9z' \(attributes)/></svg>")
            return (CGPoint(x: 12, y: 0).applying(c.transform(c.nodes[0].transform)), warnings)
        }
        let cases: [(String, CGPoint)] = [
            ("transform='rotate(90)' transform-origin='12 12'", CGPoint(x: 24, y: 12)),
            ("style='transform:rotate(90deg);transform-origin:12px 12px'", CGPoint(x: 24, y: 12)),
            ("transform='rotate(90)' transform-origin='center'", CGPoint(x: 36, y: 24)),
            ("transform='rotate(90)' transform-origin='50% 25%'", CGPoint(x: 24, y: 12)),
            ("transform='scale(2)' transform-origin='bottom right'", CGPoint(x: 0, y: -48)),
            ("transform='rotate(90)' transform-origin='nowhere'", CGPoint(x: 0, y: 12)),
        ]
        for (attributes, expected) in cases {
            let (point, warnings) = try placed(attributes)
            XCTAssertEqual(point.x, expected.x, accuracy: 0.001, attributes)
            XCTAssertEqual(point.y, expected.y, accuracy: 0.001, attributes)
            XCTAssertEqual(warnings, [], attributes)
        }
        XCTAssertEqual(try placed("transform='scale(2)' style='transform-box:fill-box;transform-origin:center'").1, ["transform-origin is ignored with transform-box fill-box"])
    }

    func testStyleTransformsReadUnits() throws {
        let (c, _) = try vector("""
        <svg viewBox="0 0 90 90">
          <rect width="9" height="9" style="transform: translate(10px, 20px)"/>
          <rect width="9" height="9" style="transform: translate(1em,-2px) scale(2)"/>
          <rect width="9" height="9" transform="translate(10 20)"/>
        </svg>
        """)
        XCTAssertEqual(c.nodes.map { c.transform($0.transform) }, [
            CGAffineTransform(translationX: 10, y: 20),
            CGAffineTransform(a: 2, b: 0, c: 0, d: 2, tx: 16, ty: -2),
            CGAffineTransform(translationX: 10, y: 20),
        ])
        let (axes, _) = try vector("<svg viewBox='0 0 90 90'><rect width='9' height='9' style='transform: translateX(24px) translateY(3px) scaleX(-1) scaleY(2)'/></svg>")
        XCTAssertEqual(axes.transform(axes.nodes[0].transform), CGAffineTransform(a: -1, b: 0, c: 0, d: 2, tx: 24, ty: 3))
        let quarter = SVGBuilder.transform("rotate(90)")
        for angle in ["90deg", "100grad", "0.25turn"] {
            XCTAssertEqual(SVGBuilder.transform("rotate(\(angle))"), quarter, angle)
        }
        XCTAssertEqual(SVGBuilder.transform("rotate(1.5707963267948966rad)").b, 1, accuracy: 0.0001)
    }

    func testPreserveAspectRatioAcceptsXMLWhitespace() throws {
        for separator in [" ", "\t", "\n", "\r", "\r\n", "&#x9;", "&#xA;", "&#xD;", "&#xD;&#xA;"] {
            let (content, _) = try vector("<svg preserveAspectRatio='xMinYMax\(separator)slice'><rect width='1' height='1'/></svg>")
            XCTAssertEqual(content.align, 7, separator.debugDescription)
            XCTAssertTrue(content.slice, separator.debugDescription)
        }
        let aspect = SVGBuilder.aspect("xMinYMax\u{00A0}slice")
        XCTAssertEqual(aspect.0, 5)
        XCTAssertFalse(aspect.1)
    }

    func testInlineStylesAcceptCSSComments() throws {
        let (content, warnings) = try vector("""
        <svg width="10" height="10">
          <rect width="10" height="10" style="fill: /* before */ rgb(255/**/0 0); fill-opacity: 50% /* after */"/>
        </svg>
        """)
        XCTAssertEqual(warnings, [])
        XCTAssertEqual(content.nodes.count, 1)
        XCTAssertEqual(content.nodes[0].fill, .color(0xff00_00ff))
        XCTAssertEqual(content.nodes[0].fillOpacity, 0.5, accuracy: 0.0001)
    }

    func testPresentationKeywordsIgnoreASCIICase() throws {
        let (content, warnings) = try vector("""
        <svg width="10" height="10">
          <path d="M0 0h10v10z M2 2h6v6z" fill-rule="EVENODD" clip-rule="EvenOdd" stroke="black" stroke-linecap="ROUND" stroke-linejoin="BEVEL"/>
          <g fill="red"><rect width="4" height="4" fill=" INHERIT "/></g>
          <rect width="4" height="4" visibility="Hidden"/>
          <rect width="4" height="4" display="NONE"/>
        </svg>
        """)
        XCTAssertEqual(warnings, [])
        XCTAssertEqual(content.nodes.count, 2)
        XCTAssertTrue(content.nodes[0].evenOdd)
        XCTAssertEqual(content.nodes[0].cap, 1)
        XCTAssertEqual(content.nodes[0].join, 2)
        XCTAssertEqual(content.nodes[1].fill, .color(0xff00_00ff))
    }

    func testNestedViewportAppliesDeferredAspectRatioAcrossXMLWhitespace() throws {
        let (content, _) = try vector("""
        <svg width="100" height="50">
          <svg width="100" height="50" viewBox="0 0 10 10" preserveAspectRatio="defer&#x9;xMinYMax&#xD;&#xA;slice">
            <rect width="10" height="10"/>
          </svg>
        </svg>
        """)
        let node = try XCTUnwrap(content.nodes.first)
        XCTAssertEqual(content.transform(node.transform), CGAffineTransform(a: 10, b: 0, c: 0, d: 10, tx: 0, ty: -50))
    }

    func testFunctionalColorsAcceptCSSWhitespace() throws {
        for separator in [" ", "\t", "\n", "\r", "\r\n", "\u{000C}"] {
            XCTAssertEqual(SVGBuilder.color("rgb(255\(separator)0\(separator)128)", current: nil), 0xff00_80ff, separator.debugDescription)
            XCTAssertEqual(SVGBuilder.color("rgba(255,\(separator)0,\(separator)128,\(separator)50%)", current: nil), 0xff00_8080, separator.debugDescription)
            XCTAssertEqual(SVGBuilder.color("hsl(120deg\(separator)100%\(separator)50%)", current: nil), 0x00ff_00ff, separator.debugDescription)
            XCTAssertEqual(SVGBuilder.color("hsla(240\(separator)100%\(separator)50%\(separator)/\(separator).5)", current: nil), 0x0000_ff80, separator.debugDescription)
        }
        XCTAssertNil(SVGBuilder.color("rgb(255\u{00A0}0\u{00A0}128)", current: nil))

        let (content, warnings) = try vector("""
        <svg width="10" height="10">
          <rect width="10" height="10" style="fill: rgb(255\t0
            128 / 50%)"/>
        </svg>
        """)
        XCTAssertEqual(warnings, [])
        XCTAssertEqual(content.nodes.map(\.fill), [.color(0xff00_8080)])

        let (styled, styleWarnings) = try vector("""
        <svg width="10" height="10">
          <style>rect { fill: rgb(255
              0 128 / 50%); }</style>
          <rect width="10" height="10"/>
        </svg>
        """)
        XCTAssertEqual(styleWarnings, [])
        XCTAssertEqual(styled.nodes.map(\.fill), [.color(0xff00_8080)])
    }

    func testHSLWrapsLargeFiniteAnglesBeforeConverting() throws {
        let (content, warnings) = try vector("""
        <svg width="30" height="10">
          <rect width="10" height="10" fill="hsl(1e308turn 100% 50%)"/>
          <rect x="10" width="10" height="10" fill="hsl(1000000000000001turn 100% 50%)"/>
          <rect x="20" width="10" height="10" fill="hsla(-1000000000000000.5turn 100% 50% / 50%)"/>
        </svg>
        """)
        XCTAssertEqual(warnings, [])
        XCTAssertEqual(content.nodes.map(\.fill), [
            .color(0xff00_00ff), .color(0xff00_00ff), .color(0x00ff_ff80)
        ])
    }

    func testColorLengthAspectTransformAndShapeEdgeCases() throws {
        XCTAssertEqual(SVGBuilder.color(" #f0a ", current: nil), 0xff00_aaff)
        XCTAssertEqual(SVGBuilder.color("#1234", current: nil), 0x1122_3344)
        XCTAssertEqual(SVGBuilder.color("#1a2B3c", current: nil), 0x1a2b_3cff)
        XCTAssertEqual(SVGBuilder.color("#1a2B3c80", current: nil), 0x1a2b_3c80)
        XCTAssertEqual(SVGBuilder.color("transparent", current: nil), 0)
        XCTAssertEqual(SVGBuilder.color("currentColor", current: 0x1122_33ff), 0x1122_33ff)
        XCTAssertEqual(SVGBuilder.color("rgb(255, 0, 128)", current: nil), 0xff00_80ff)
        XCTAssertEqual(SVGBuilder.color("rgba(100%, 50%, 0%, 50%)", current: nil), 0xff80_0080)
        XCTAssertEqual(SVGBuilder.color("hsl(120deg, 100%, 50%)", current: nil), 0x00ff_00ff)
        XCTAssertEqual(SVGBuilder.color("hsl(133.33333333333334grad, 100%, 50%)", current: nil), 0x00ff_00ff)
        XCTAssertEqual(SVGBuilder.color("hsl(2.0943951023931953rad, 100%, 50%)", current: nil), 0x00ff_00ff)
        XCTAssertEqual(SVGBuilder.color("hsl(0.3333333333333333turn, 100%, 50%)", current: nil), 0x00ff_00ff)
        XCTAssertEqual(SVGBuilder.color("hsla(240, 100%, 50%, 0.5)", current: nil), 0x0000_ff80)
        XCTAssertNil(SVGBuilder.color("hsl(120degrees, 100%, 50%)", current: nil))
        XCTAssertNil(SVGBuilder.color("hsl(infinity, 100%, 50%)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgb(nan, 0, 0)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgb(infinity, 0, 0)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgb(nan%, 0%, 0%)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgba(255, 0, 0, nan)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgba(255, 0, 0, bogus)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgba(255, 0, 0, 0.5, 1)", current: nil))
        XCTAssertNil(SVGBuilder.color("hsl(120, nan%, 50%)", current: nil))
        XCTAssertEqual(SVGBuilder.color("hsl(120, -100%, 50%)", current: nil), 0x8080_80ff)
        XCTAssertEqual(SVGBuilder.color("hsl(120, -50%, 50%)", current: nil), SVGBuilder.color("hsl(0, 0%, 50%)", current: nil))
        XCTAssertEqual(SVGBuilder.color("hsl(120, 200%, 25%)", current: nil), 0x00bf_00ff)
        XCTAssertEqual(SVGBuilder.color("hsl(120 100 50)", current: nil), 0x00ff_00ff)
        XCTAssertEqual(SVGBuilder.color("hsl(120 1 50)", current: nil), SVGBuilder.color("hsl(120, 1%, 50%)", current: nil))
        XCTAssertEqual(SVGBuilder.color("hsl(120 1 50)", current: nil), 0x7e81_7eff)
        XCTAssertNil(SVGBuilder.color("hsl(120, 100, 50)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgba(255, 0, 0, bogus)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgb(255, 0, 0, 0.5, 1)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgb(infinity, 0, 0)", current: nil))
        XCTAssertNil(SVGBuilder.color("hsla(120, 100%, 50%, bogus)", current: nil))
        XCTAssertNil(SVGBuilder.color("hsl(120, 100%, 50%, 0.5, 1)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgb(255,,0,0)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgb(,255,0,0)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgb(255,0,0,)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgb(255 0 0 /)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgb(255 0 0 // 0.5)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgb(255 0 0 0.5)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgb(255, 0 0)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgb(100%, 0, 0)", current: nil))
        XCTAssertNil(SVGBuilder.color("rgb(255, 0%, 0)", current: nil))
        XCTAssertEqual(SVGBuilder.color("rgb(100% 0 0)", current: nil), 0xff00_00ff)
        XCTAssertEqual(SVGBuilder.color("rgb(255 none 0)", current: nil), 0xff00_00ff)
        XCTAssertEqual(SVGBuilder.color("rgb(none none none / none)", current: nil), 0)
        XCTAssertEqual(SVGBuilder.color("hsl(none 100% 50%)", current: nil), 0xff00_00ff)
        XCTAssertEqual(SVGBuilder.color("hsl(none none none)", current: nil), 0x0000_00ff)
        XCTAssertNil(SVGBuilder.color("rgb(255, none, 0)", current: nil))
        XCTAssertNil(SVGBuilder.color("hsl(none, 100%, 50%)", current: nil))
        XCTAssertEqual(SVGBuilder.color("RebeccaPurple", current: nil), 0x6633_99ff)
        XCTAssertNil(SVGBuilder.color("", current: nil))
        XCTAssertNil(SVGBuilder.color("#12", current: nil))
        XCTAssertNil(SVGBuilder.color("#12345", current: nil))
        XCTAssertNil(SVGBuilder.color("#gggggg", current: nil))
        XCTAssertNil(SVGBuilder.color("rgb(1, 2)", current: nil))
        XCTAssertNil(SVGBuilder.color("notacolor", current: nil))
        XCTAssertNil(SVGBuilder.fraction("nan"))
        XCTAssertNil(SVGBuilder.fraction("nan%"))
        XCTAssertNil(SVGBuilder.fraction("infinity"))
        XCTAssertNil(SVGBuilder.fraction("infinity%"))
        XCTAssertNil(SVGBuilder.fraction("-infinity%"))
        var builder = SVGBuilder(limits: .app)
        XCTAssertNil(builder.length("nan%", axis: 0))
        XCTAssertNil(builder.length("infinity%", axis: 0))
        XCTAssertNil(builder.length("-infinity%", axis: 1))

        XCTAssertEqual(SVGBuilder.absoluteLength(" 12px ") ?? -1, 12, accuracy: 0.0001)
        XCTAssertEqual(SVGBuilder.absoluteLength("9pt") ?? -1, 12, accuracy: 0.0001)
        XCTAssertEqual(SVGBuilder.absoluteLength("2pc") ?? -1, 32, accuracy: 0.0001)
        XCTAssertEqual(SVGBuilder.absoluteLength("25.4mm") ?? -1, 96, accuracy: 0.0001)
        XCTAssertEqual(SVGBuilder.absoluteLength("101.6q") ?? -1, 96, accuracy: 0.0001)
        XCTAssertEqual(SVGBuilder.absoluteLength("2.54cm") ?? -1, 96, accuracy: 0.0001)
        XCTAssertEqual(SVGBuilder.absoluteLength("1in") ?? -1, 96, accuracy: 0.0001)
        XCTAssertEqual(SVGBuilder.absoluteLength("96PX") ?? -1, 96, accuracy: 0.0001)
        XCTAssertEqual(SVGBuilder.absoluteLength("72PT") ?? -1, 96, accuracy: 0.0001)
        XCTAssertEqual(SVGBuilder.absoluteLength("2em") ?? -1, 32, accuracy: 0.0001)
        XCTAssertEqual(SVGBuilder.absoluteLength("2ex") ?? -1, 16, accuracy: 0.0001)
        XCTAssertEqual(SVGBuilder.absoluteLength("1.5rem") ?? -1, 24, accuracy: 0.0001)
        XCTAssertEqual(SVGBuilder.absoluteLength("42") ?? -1, 42, accuracy: 0.0001)
        XCTAssertNil(SVGBuilder.absoluteLength("50%"))
        XCTAssertNil(SVGBuilder.absoluteLength("badpx"))

        XCTAssertEqual(SVGBuilder.aspect(nil).0, 5)
        XCTAssertFalse(SVGBuilder.aspect(nil).1)
        XCTAssertEqual(SVGBuilder.aspect("none").0, 0)
        XCTAssertEqual(SVGBuilder.aspect("defer xMaxYMin slice").0, 3)
        XCTAssertTrue(SVGBuilder.aspect("defer xMaxYMin slice").1)
        XCTAssertEqual(SVGBuilder.aspect("xMidYMid meet").0, 5)
        XCTAssertFalse(SVGBuilder.aspect("xMidYMid meet").1)
        XCTAssertEqual(SVGBuilder.aspect("xMaxYMax").0, 9)
        XCTAssertEqual(SVGBuilder.aspect("invalid slice").0, 5)
        XCTAssertTrue(SVGBuilder.aspect("invalid slice").1)

        XCTAssertEqual(SVGBuilder.transform("translate(10 0 3)"), .identity)
        XCTAssertEqual(SVGBuilder.transform("scale(2 2 2)"), .identity)
        XCTAssertEqual(SVGBuilder.transform("rotate(10 1)"), .identity)
        XCTAssertEqual(SVGBuilder.transform("rotate(10 1 2 3)"), .identity)
        XCTAssertEqual(SVGBuilder.transform("translate(10,)"), .identity)
        XCTAssertEqual(SVGBuilder.transform("translate(10 0) junk scale(2)"), .identity)
        XCTAssertEqual(SVGBuilder.transform("translate(10 0),"), .identity)

        let combined = SVGBuilder.transform(" translate(10, 20), scale(2) rotate(90 5 5) skewX(0) skewY(0) matrix(1 0 0 1 3 4) ")
        let expected = CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 3, ty: 4)
            .concatenating(CGAffineTransform(translationX: -5, y: -5).concatenating(CGAffineTransform(rotationAngle: .pi / 2)).concatenating(CGAffineTransform(translationX: 5, y: 5)))
            .concatenating(CGAffineTransform(scaleX: 2, y: 2))
            .concatenating(CGAffineTransform(translationX: 10, y: 20))
        XCTAssertEqual(combined.a, expected.a, accuracy: 0.0001)
        XCTAssertEqual(combined.b, expected.b, accuracy: 0.0001)
        XCTAssertEqual(combined.c, expected.c, accuracy: 0.0001)
        XCTAssertEqual(combined.d, expected.d, accuracy: 0.0001)
        XCTAssertEqual(combined.tx, expected.tx, accuracy: 0.0001)
        XCTAssertEqual(combined.ty, expected.ty, accuracy: 0.0001)

        let (edgeContent, _) = try vector("""
        <svg viewBox="0 0 40 20">
          <rect width="10" height="6" rx="-2" ry="10" stroke="red" stroke-dasharray="0 0" stroke-linecap="square" stroke-linejoin="miter-clip"/>
          <rect width="10" height="6" rx="10" ry="-1" stroke="blue" stroke-dasharray="1 -2" stroke-linecap="butt" stroke-linejoin="round"/>
          <rect width="10" height="6" rx="-1" ry="-1" visibility="hidden"/>
          <rect width="10" height="6" stroke="green" stroke-dasharray="none"/>
        </svg>
        """)
        XCTAssertEqual(edgeContent.nodes.count, 3)
        XCTAssertEqual(edgeContent.nodes[0].dashCount, 0)
        XCTAssertEqual(edgeContent.nodes[0].cap, 2)
        XCTAssertEqual(edgeContent.nodes[0].join, 0)
        XCTAssertEqual(edgeContent.nodes[1].dashCount, 0)
        XCTAssertEqual(edgeContent.nodes[1].cap, 0)
        XCTAssertEqual(edgeContent.nodes[1].join, 1)
        XCTAssertEqual(edgeContent.nodes[2].dashCount, 0)
        XCTAssertEqual(verbs(edgeContent, edgeContent.nodes[0]).filter { $0 == .cubic }.count, 4)
        XCTAssertEqual(verbs(edgeContent, edgeContent.nodes[1]).filter { $0 == .cubic }.count, 4)
        XCTAssertEqual(verbs(edgeContent, edgeContent.nodes[2]), [.move, .line, .line, .line, .close])
    }
}
