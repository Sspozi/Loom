import Foundation
@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class GradientStopTests: XCTestCase {
    private func shot(_ gradient: String) throws -> Data {
        let source = "ZStack { Rect().\(gradient).frame(width: 80, height: 60).cornerRadius(12) }.fillWidth().fillHeight()"
        return try shot(source: source, scale: 2)
    }

    private func shot(source: String, scale: Int) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 100, height: 100), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["gradient.loom", "--scale", String(scale), "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testNestedInvertedMasksLeaveOnlyTheOuterStrips() throws {
        let mask = ".keyframes(maskWidth: [40, 40], maskInvert: true, duration: 1).scrub(by: 0.5)"
        let box = ##"Rect().fill("#ff0000").frame(width: 80, height: 60)"##
        let strip = ##"Rect().fill("#ff0000").frame(width: 20, height: 60)"##
        func render(_ source: String) throws -> Data {
            try shot(source: "ZStack { " + source + " }.fillWidth().fillHeight()", scale: 2)
        }
        let masked = "ZStack { " + box + mask + " }.frame(width: 80, height: 60)" + mask
        let expected = strip + ".offset(x: -30); " + strip + ".offset(x: 30)"
        XCTAssertEqual(try render(masked), try render(expected))
        XCTAssertNotEqual(try render(masked), try render(box))
    }

    func testMaskKeyframesClipTheWholeGroup() throws {
        let group = ##"ZStack { Rect().fill("#ff0000").frame(width: 80, height: 60); Rect().fill("#0000ff").frame(width: 20, height: 20) }.frame(width: 80, height: 60)"##
        func render(_ suffix: String) throws -> Data {
            try shot(source: "ZStack { " + group + suffix + " }.fillWidth().fillHeight()", scale: 2)
        }
        let plain = try render("")
        let hidden = try render(".opacity(0)")
        let empty = #".keyframes(maskWidth: [0, 0], duration: 1).scrub(by: 0.5)"#
        XCTAssertEqual(try render(empty), hidden)
        XCTAssertEqual(try render(".keyframes(maskWidth: [0, 0], maskInvert: true, duration: 1).scrub(by: 0.5)"), plain)
        let clipped = try render(".keyframes(maskWidth: [20, 60], duration: 1, curve: \"linear\").scrub(by: 0.5)")
        let reference = try shot(source: "ZStack { " + group.replacingOccurrences(of: "width: 80", with: "width: 40") + " }.fillWidth().fillHeight()", scale: 2)
        XCTAssertEqual(clipped, reference)
        XCTAssertNotEqual(clipped, plain)
        let rounded = try render(".keyframes(maskWidth: [40, 40], maskRadius: [16, 16], duration: 1).scrub(by: 0.5)")
        let inverted = try render(".keyframes(maskWidth: [40, 40], maskRadius: [16, 16], maskInvert: true, duration: 1).scrub(by: 0.5)")
        XCTAssertNotEqual(rounded, clipped)
        XCTAssertNotEqual(inverted, rounded)
        XCTAssertNotEqual(inverted, plain)
        XCTAssertNotEqual(inverted, hidden)
    }

    func testShadowKeyframesReplaceOpacityAndPreserveColor() throws {
        func render(_ suffix: String) throws -> Data {
            try shot(source: "ZStack { Rect().fill(.white).frame(width: 48, height: 36)" + suffix + " }.fillWidth().fillHeight()", scale: 2)
        }
        let shadow = ##".shadow(color: "#ff0000", radius: 5, opacity: 0.1)"##
        let frames = #".keyframes(shadowOpacity: [0, 1], duration: 1, curve: "linear").scrub(by: 0.5)"#
        let middle = try render(shadow + frames)
        XCTAssertNotEqual(middle, try render(shadow))
        XCTAssertEqual(middle, try render(##".shadow(color: "#ff0000", radius: 5, opacity: 0.5)"##))
        XCTAssertEqual(try render(".shadow(5)" + frames), try render(".shadow(color: .black, radius: 5, opacity: 0.5)"))
    }

    func testAnimatedStrokeMatchesTrimmedCurveAndRetainsUnanimatedEndpoint() throws {
        let path = ##"Path("M0 0 Q50 80 100 0").frame(width: 80, height: 60).border("#ff0000", "##
        func render(_ suffix: String) throws -> Data {
            try shot(source: "ZStack { " + path + suffix + " }.fillWidth().fillHeight()", scale: 2)
        }
        let expected = try render("4).stroke(start: 0.25, end: 0.75)")
        XCTAssertEqual(try render(##"2).keyframes(strokeStart: [-1, 0.5], strokeEnd: [0.5, 2], lineWidth: [-2, 8], duration: 1, curve: "linear").scrub(by: 0.5)"##), expected)
        XCTAssertNotEqual(expected, try render("2)"))
        XCTAssertEqual(try render(##"2).keyframes(strokeStart: [0, 0.5], strokeEnd: [0.5, 1], lineWidth: [2, 6], duration: 1, curve: "linear").scrub(by: 0.5)"##), expected)
        XCTAssertEqual(try render(##"4).stroke(start: 0.25, end: 1).keyframes(strokeEnd: [0.5, 1], duration: 1, curve: "linear").scrub(by: 0.5)"##), expected)
    }

    func testPathGeometryKeepsTheOriginalFit() throws {
        let path = ##"ZStack { Path("M0 0 H160").frame(width: 80, height: 40).border("#ff0000", 4)"##
        func render(_ suffix: String) throws -> Data {
            try shot(source: path + suffix + " }.fillWidth().fillHeight()", scale: 2)
        }
        let frames = ##".keyframes(path: ["M0 0 H160", "M0 0 H80", "M0 0 H40"], times: [0, 0.25, 1], duration: 1, curve: "linear")"##
        XCTAssertEqual(try render(frames + ".scrub(by: 0.125)"), try render(".stroke(0.75)"))
        XCTAssertEqual(try render(frames + ".scrub(by: 0.25).stroke(0.5)"), try render(".stroke(0.25)"))
        XCTAssertEqual(try render(frames + ".scrub(by: 1)"), try render(".stroke(0.25)"))
    }

    func testPathGeometryGivesEachIncompatibleShapeAnEqualInterval() throws {
        func render(_ fraction: Double) throws -> Data {
            let path = ##"ZStack { Path("M0 0 H80 V40 Z").frame(width: 80, height: 40).background("#ff0000").keyframes(path: ["M0 0 H80 V40 Z", "M0 0 H80 V40 H0 Z", "M0 0 H40 V40 H0 Z"], times: [0, 0.1, 1], duration: 1, curve: "linear").scrub(by: \##(fraction)) }.fillWidth().fillHeight()"##
            return try shot(source: path, scale: 2)
        }
        XCTAssertEqual(try render(0), try render(0.32))
        XCTAssertNotEqual(try render(0.32), try render(0.34))
        XCTAssertEqual(try render(0.34), try render(0.66))
        XCTAssertNotEqual(try render(0.66), try render(0.67))
        XCTAssertEqual(try render(0.67), try render(1))
    }

    func testDashPhaseMovesByPointsInFittedPath() throws {
        let path = ##"ZStack { Path("M0 0 H160").frame(width: 80, height: 40).border("#ff0000", 4)"##
        func render(_ suffix: String) throws -> Data {
            try shot(source: path + suffix + " }.fillWidth().fillHeight()", scale: 2)
        }
        let shifted = try render(##".dash([10, 10]).keyframes(dashPhase: [0, 20], duration: 1, curve: "linear").scrub(by: 0.5)"##)
        XCTAssertNotEqual(shifted, try render(".dash([10, 10])"))
        XCTAssertEqual(shifted, try render(##".dash([10, 10]).keyframes(lineDashPhase: [-20, 0], duration: 1, curve: "linear").scrub(by: 0.5)"##))
    }

    func testGradientKeyframesMatchStaticStopsAndColors() throws {
        let base = ##"gradient(colors: ["#ffffff", "#ffffff", "#ffffff"], angle: 90)"##
        let tracks = ##"keyframes(gradientColors: [["#ff0000", "#00ff00", "#0000ff"], ["#0000ff", "#00ff00", "#ff0000"]], gradientStops: [[0, 0, 1], [0, 0.5, 1]], duration: 1, curve: "linear")"##
        let animated = try shot(base + "." + tracks + ".scrub(by: 0.5)")
        let expected = try shot(##"gradient(colors: ["#800080", "#00ff00", "#800080"], stops: [0, 0.25, 1], angle: 90)"##)
        XCTAssertEqual(animated, expected)
        XCTAssertNotEqual(animated, try shot(base))
    }

    func testInvalidGradientCountsLeaveTheModelAlone() throws {
        let base = ##"gradient(colors: ["#ff0000", "#0000ff"], angle: 90)"##
        let tracks = ##"keyframes(gradientColors: [["#ffffff"], ["#000000", "#000000", "#ffffff"]], gradientStops: [[0], [1]], duration: 1)"##
        XCTAssertEqual(try shot(base + "." + tracks + ".scrub(by: 0.5)"), try shot(base))
    }

    func testADiagonalBandOfLightIsDrawn() throws {
        let nothing = try shot("fill(\"clear\")")
        XCTAssertNotEqual(try shot("gradient(colors: [\"#ff000000\", \"#ff0000\", \"#ff000000\"], start: [0, 0], end: [1, 1])"), nothing)
        XCTAssertEqual(try shot("gradient(colors: [\"#ff000000\", \"#ff000000\", \"#ff000000\"], start: [0, 0], end: [1, 1])"), nothing)
    }

    func testABandOfLightIsDrawnOnATurnedView() throws {
        for angle in [45, 90] {
            func band(_ middle: String) throws -> Data { try shot("gradient(colors: [\"#ff000000\", \"\(middle)\", \"#ff000000\"], angle: \(angle)).rotation(20)") }
            XCTAssertNotEqual(try band("#ff0000"), try band("#ff000000"))
        }
    }

    func testAFadingGradientKeepsItsMiddleColor() throws {
        let three = try shot("gradient(colors: [\"#ff0000\", \"#00ff00\", \"#0000ff\"], angle: 45).opacity(0.5)")
        XCTAssertNotEqual(three, try shot("gradient(colors: [\"#ff0000\", \"#0000ff\"], angle: 45).opacity(0.5)"))
    }

    #if !os(Android)
    func testLargeStartAngleKeepsItsDirection() throws {
        let palette = try Palette(file: nil, name: "Day")
        let angle = 1e18
        let value = Value.record(["type": .string("conic"), "startAngle": .double(angle),
                                  "colors": .list([.string("#ff0000"), .string("#0000ff")])])
        let gradient = try XCTUnwrap(Painter.gradient(value, .zero, palette))
        XCTAssertEqual(cos(gradient.angle), cos(angle), accuracy: 1e-12)
        XCTAssertEqual(sin(gradient.angle), sin(angle), accuracy: 1e-12)
    }

    func testFullTurnsKeepTheFirstColorOnTheStartingRay() throws {
        func turn(_ angle: Double) throws -> Data {
            let source = """
            Rect().frame(width: 100, height: 100)
                .gradient(type: "conic", colors: ["#ff0000", "#0000ff"], center: [0.5, 0.505], startAngle: \(angle))
            """
            return try shot(source: source, scale: 1)
        }
        let original = try turn(0)
        XCTAssertEqual(original, try turn(2 * .pi))
        XCTAssertEqual(original, try turn(-2 * .pi))
    }

    func testTurnedConicKeepsTheParentsRoundedClip() throws {
        func clipped(_ angle: Int) throws -> Data {
            let source = """
            ZStack {
                Rect().frame(width: 100, height: 100)
                    .gradient(type: "conic", colors: ["#ff0000", "#ff0000"]).rotation(\(angle))
            }.frame(width: 100, height: 100).cornerRadius(24).clip()
            """
            return try shot(source: source, scale: 1)
        }
        XCTAssertEqual(try clipped(0), try clipped(90))
    }

    func testConicRejectsNonFiniteCoordinatesAndPreservesTransparentStops() throws {
        let palette = try Palette(file: nil, name: "Day")
        for invalid in [Double.nan, .infinity, .greatestFiniteMagnitude] {
            let value = Value.record(["type": .string("conic"), "center": .list([.double(invalid), .int(0)]),
                                      "startAngle": .double(invalid), "colors": .list([.string("#ff000000"), .string("#0000ff")])])
            let gradient = try XCTUnwrap(Painter.gradient(value, .zero, palette))
            XCTAssertEqual(gradient.conic, CGPoint(x: 0.5, y: 0.5))
            XCTAssertTrue(gradient.angle.isFinite)
            XCTAssertEqual(gradient.stops.first?.ink.packed, 0xff000000)
        }
    }

    func testConicKeyframesPreserveTurnsAndOverrideEndPoint() throws {
        let base = ##"gradient(type: "conic", colors: ["#ff0000", "#00ff00", "#0000ff"], center: [0.25, 0.5]"##
        let animated = base + ##", end: [0.75, 0.5]).keyframes(startAngle: [0, 6.283185307179586, 0], times: [0, 0.25, 1], duration: 1, curve: "linear")"##
        let quarter = try shot(base + ", startAngle: 1.5707963267948966)")
        let reverse = try shot(base + ", startAngle: 4.71238898038469)")
        XCTAssertNotEqual(quarter, reverse)
        XCTAssertEqual(try shot(animated + ".scrub(by: 0.0625)"), quarter)
        XCTAssertEqual(try shot(animated + ".scrub(by: 0.4375)"), reverse)
        XCTAssertEqual(try shot(animated + ".scrub(by: 0.25)"), try shot(base + ")"))
    }

    func testConicStartsAtTheGivenAngleAroundItsCenter() throws {
        let colors = "colors: [\"#ff0000\", \"#00ff00\", \"#0000ff\"], locations: [0, 0.25, 1]"
        let conic = "gradient(type: \"conic\", \(colors)"
        let original = try shot("\(conic))")
        XCTAssertNotEqual(original, try shot("gradient(\(colors))"))
        let turned = try shot("\(conic), startAngle: 1.5707963267948966)")
        XCTAssertNotEqual(original, turned)
        XCTAssertEqual(turned, try shot("\(conic), start: [0.5, 0.5], end: [0.5, 1])"))
        let shifted = try shot("\(conic), center: [0.25, 0.5])")
        XCTAssertNotEqual(original, shifted)
        XCTAssertEqual(shifted, try shot("\(conic), start: [0.25, 0.5], end: [0, 0], startAngle: 0)"))
    }
    #endif
}
