@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class VectorPictureTests: XCTestCase {
    private let shades = """
    <defs><linearGradient id='across'><stop stop-color='red'/><stop offset='1' stop-color='blue'/></linearGradient>
    <linearGradient id='leaning' x2='1' y2='1'><stop stop-color='red'/><stop offset='1' stop-color='blue'/></linearGradient>
    <linearGradient id='mirrored' x2='.5' spreadMethod='reflect'><stop stop-color='red'/><stop offset='1' stop-color='blue'/></linearGradient>
    <linearGradient id='clear'><stop stop-color='red' stop-opacity='0'/><stop offset='1' stop-color='red'/></linearGradient>
    <radialGradient id='round'><stop stop-color='red'/><stop offset='1' stop-color='blue'/></radialGradient>
    <clipPath id='box'><rect x='10' y='10' width='80' height='80'/></clipPath>
    <clipPath id='circle'><circle cx='50' cy='50' r='40'/></clipPath>
    <clipPath id='half'><rect width='50' height='100'/></clipPath>
    <clipPath id='halfCircle' clip-path='url(#half)'><circle cx='50' cy='50' r='40'/></clipPath>
    <clipPath id='circleHalf' clip-path='url(#circle)'><rect width='50' height='100'/></clipPath></defs>
    """

    private let sides = "<rect width='50' height='100' fill='red'/><rect x='50' width='50' height='100' fill='red'/>"
    private let rows = "<rect width='100' height='50' fill='red'/><rect y='50' width='100' height='50' fill='red'/>"

    private func needsPicture(_ body: String, at t: Affine = .scale(2, 2), tinted: Bool = false) throws -> Bool {
        try LoomSVG.compile("<svg viewBox='0 0 100 100'>\(shades)\(body)</svg>").vector.content.needsPicture(at: t, tinted: tinted)
    }

    private func shot(_ body: String, size: (Int, Int) = (100, 100), _ modifiers: String = "") throws -> Data {
        let svg = "<svg viewBox='0 0 100 100' preserveAspectRatio='none'>\(shades)\(body)</svg>"
        let source = "ZStack { Svg(\"\"\"\(svg)\"\"\").frame(width: \(size.0), height: \(size.1))\(modifiers) }.frame(width: 200, height: 100)"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 200, height: 100), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["picture.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testPlainDrawingsArePaintedDirectly() throws {
        for body in ["<circle cx='50' cy='50' r='40' fill='red' stroke='blue' stroke-width='4'/>",
                     "<rect width='100' height='50' fill='url(#across)'/>",
                     "<g clip-path='url(#box)'><rect width='100' height='100' fill='red'/><rect width='50' height='50'/></g>",
                     "<rect width='100' height='100' fill='red' clip-path='url(#circle)'/>",
                     "<g opacity='.5'><rect width='40' height='40'/><rect x='50' width='40' height='40'/></g>",
                     "<rect width='40' height='40' opacity='.5'/>"] {
            XCTAssertFalse(try needsPicture(body), body)
        }
    }

    func testDrawingsTheHostCannotPaintDirectlyBecomePictures() throws {
        for body in ["<rect width='100' height='100' fill='url(#round)'/>",
                     "<rect width='100' height='100' fill='url(#mirrored)'/>",
                     "<rect width='100' height='20' fill='url(#leaning)'/>",
                     "<path d='M0 50 H100 V60' stroke='url(#round)' stroke-width='4' fill='none'/>",
                     "<g clip-path='url(#circle)'><rect width='100' height='100' fill='red'/><rect width='50' height='50'/></g>",
                     "<g opacity='.5'><rect width='60' height='40'/><rect x='50' width='40' height='40'/></g>",
                     "<rect x='10' y='10' width='60' height='40' stroke='red' stroke-width='4' opacity='.5'/>"] {
            XCTAssertTrue(try needsPicture(body), body)
        }
        XCTAssertFalse(try needsPicture("<rect width='100' height='100' fill='url(#leaning)'/>"))
        XCTAssertTrue(try needsPicture("<rect width='100' height='100' fill='url(#leaning)'/>", at: .scale(2, 1)))
        let stroke = "<path d='M10 10 H90' stroke='red' stroke-width='4'/>"
        XCTAssertFalse(try needsPicture(stroke, at: Affine.scale(2, 2).then(.rotation(1))))
        XCTAssertTrue(try needsPicture(stroke, at: .scale(2, 1)))
    }

    func testATintNeedsAPictureOnlyForATranslucentGradient() throws {
        XCTAssertFalse(try needsPicture("<rect width='100' height='100' fill='url(#round)'/>", tinted: true))
        XCTAssertTrue(try needsPicture("<rect width='100' height='100' fill='url(#clear)'/>", tinted: true))
    }

    func testATintedTranslucentGradientKeepsItsAlphaThroughAClip() throws {
        let body = "<rect width='100' height='100' fill='url(#clear)' clip-path='url(#circle)'/>"
        let opaque = body.replacingOccurrences(of: "#clear", with: "#across")
        XCTAssertTrue(try needsPicture(body, tinted: true))
        XCTAssertNotEqual(try shot(body, ".tint(\"red\")"), try shot(opaque, ".tint(\"red\")"))
    }

    func testAClippedGroupKeepsTheOutlineOfItsClip() throws {
        let round = try shot("<g clip-path='url(#circle)'>\(sides)</g>")
        XCTAssertEqual(round, try shot("<g clip-path='url(#circle)'>\(rows)</g>"))
        XCTAssertNotEqual(round, try shot("<g clip-path='url(#box)'>\(sides)</g>"))
    }

    func testAClipCannotFillAHoleInItsSourcePath() throws {
        let hole = "<path d='M0 0 H100 V100 H0 Z M5 5 H95 V95 H5 Z' fill-rule='evenodd' fill='red' clip-path='url(#circle)'/>"
        XCTAssertTrue(try needsPicture(hole))
        XCTAssertEqual(try shot(hole), try shot(""))
    }

    func testAClipOnAClipPathCutsAsWell() throws {
        let cut = try shot("<g clip-path='url(#halfCircle)'>\(rows)</g>")
        XCTAssertEqual(cut, try shot("<g clip-path='url(#circleHalf)'>\(rows)</g>"))
        XCTAssertNotEqual(cut, try shot("<g clip-path='url(#circle)'>\(rows)</g>"))
        XCTAssertNotEqual(cut, try shot("<g clip-path='url(#half)'>\(rows)</g>"))
    }

    func testOverlappingShapesFadeTogether() throws {
        let two = "<rect width='60' height='100' fill='red'/><rect x='40' width='60' height='100' fill='red'/>"
        let three = two + "<rect x='20' width='60' height='100' fill='red'/>"
        XCTAssertEqual(try shot("<g opacity='.5'>\(two)</g>"), try shot("<g opacity='.5'>\(three)</g>"))
        XCTAssertNotEqual(try shot("<g opacity='.5'>\(two)</g>"), try shot(two))
    }

    func testAStretchedStrokeMatchesTheStretchedOutline() throws {
        let line = "<path d='M50 0 V100' stroke='red' stroke-width='10'/>", outline = "<path d='M45 0 H55 V100 H45 Z' fill='red'/>"
        XCTAssertEqual(try shot(line, size: (200, 50)), try shot(outline, size: (200, 50)))
    }

    func testAGradientWithoutLengthShowsItsLastColor() throws {
        let gradient = "<defs><linearGradient id='none' x2='0'><stop stop-color='red'/><stop offset='1' stop-color='blue'/></linearGradient></defs>"
        XCTAssertEqual(try shot(gradient + "<rect width='100' height='100' fill='url(#none)'/>"), try shot("<rect width='100' height='100' fill='blue'/>"))
    }

    func testAPictureStaysInsideItsTurnedFrame() throws {
        let wide = "<rect x='-50' y='-50' width='200' height='200' fill='url(#round)'/>"
        let exact = "<rect width='100' height='100' fill='url(#same)'/>"
        let same = "<defs><radialGradient id='same' gradientUnits='userSpaceOnUse' cx='50' cy='50' r='100'><stop stop-color='red'/><stop offset='1' stop-color='blue'/></radialGradient></defs>"
        XCTAssertEqual(try shot(same + exact, ".rotation(90)"), try shot(same + wide.replacingOccurrences(of: "#round", with: "#same"), ".rotation(90)"))
    }

    func testADirectDrawingStaysInsideItsFrame() throws {
        let wide = "<rect x='-20' width='140' height='100' fill='red'/>"
        let exact = "<rect width='100' height='100' fill='red'/>"
        XCTAssertFalse(try needsPicture(wide))
        XCTAssertEqual(try shot(wide), try shot(exact))
    }

    func testAContainedStrokeCanKeepDrawingDirectlyWhenTurned() throws {
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let svg = "<svg viewBox='0 0 100 100'><path fill='none' stroke='red' stroke-width='8' d='M25 25 H75'/></svg>"
        let content = try LoomSVG.compile(svg).vector.content
        XCTAssertTrue(content.fitsViewport(frame, at: Affine()))
        XCTAssertFalse(content.fitsViewport(frame, at: .translation(0, -25)))
    }

    func testSvgStrokeTrimAndCapOverrideTheSourceStroke() throws {
        let full = "<path d='M10 50 H90' stroke='red' stroke-width='8' fill='none'/>"
        let half = "<path d='M10 50 H50' stroke='red' stroke-width='8' stroke-linecap='round' fill='none'/>"
        XCTAssertNotEqual(try shot(full), try shot(half))
        XCTAssertEqual(try shot(full, ".stroke(start: 0, end: 0.5).lineCap(\"round\")"), try shot(half))
    }

    func testSvgLineJoinOverridesTheSourceStrokeInThePicture() throws {
        let path = "<path d='M10 85 L50 15 L90 85' stroke='red' stroke-width='10' fill='none'/>"
        let bevel = path.replacingOccurrences(of: "fill=", with: "stroke-linejoin='bevel' fill=")
        XCTAssertNotEqual(try shot(path, size: (100, 50)), try shot(bevel, size: (100, 50)))
        XCTAssertEqual(try shot(path, size: (100, 50), ".lineJoin(\"bevel\")"), try shot(bevel, size: (100, 50)))
    }
}
