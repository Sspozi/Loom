import Foundation
import XCTest
@testable import LoomCore

#if !canImport(AppKit)
final class FontFaceRetentionTests: XCTestCase {
    func testTheFirstSuccessReturnsTheRequestedSizeAndKeepsTheOriginalFace() {
        let faces = LoomKeptFaces()
        weak var kept: LoomFont?
        kept = faces.resolve { font("Face", size: 12) }
        do {
            let resized = font("Face", size: 18)
            let resolved = faces.resolve { resized }
            XCTAssertTrue(resolved === resized)
            XCTAssertEqual(resolved?.pointSize, 18)
        }
        withExtendedLifetime(faces) {
            XCTAssertEqual(kept?.pointSize, 12)
        }
    }

    func testNilAndEmptyNamesAreRetriedAndTheRecoveredFaceReplacesTheOriginal() {
        let invalidFonts: [LoomFont?] = [nil, font("")]
        for invalid in invalidFonts {
            let faces = LoomKeptFaces()
            weak var original: LoomFont?
            original = faces.resolve { font("Face", size: 12) }
            var calls = 0
            weak var recovered: LoomFont?
            recovered = faces.resolve {
                calls += 1
                return calls == 1 ? invalid : font("Face", size: 18)
            }
            XCTAssertEqual(calls, 2)
            withExtendedLifetime(faces) {
                XCTAssertNil(original)
                XCTAssertEqual(recovered?.pointSize, 18)
            }
        }
    }

    func testResolutionCanSucceedOnTheTenthAttemptAndStopsAfterTenFailures() {
        let faces = LoomKeptFaces()
        let valid = font("Face")
        var calls = 0
        let resolved = faces.resolve {
            calls += 1
            return calls == 10 ? valid : nil
        }
        XCTAssertTrue(resolved === valid)
        XCTAssertEqual(calls, 10)

        calls = 0
        let result = faces.resolve {
            calls += 1
            return calls <= 10 ? nil : valid
        }
        XCTAssertNil(result)
        XCTAssertEqual(calls, 10)
    }

    func testKeepingTheSixtyFifthNameReleasesPreviouslyKeptFaces() {
        let faces = LoomKeptFaces()
        weak var first: LoomFont?
        first = faces.resolve { font("First") }
        for index in 1..<63 {
            _ = faces.resolve { font("Face \(index)") }
        }
        weak var last: LoomFont?
        last = faces.resolve { font("Last") }
        _ = faces.resolve { font("First", size: 18) }
        XCTAssertEqual(first?.pointSize, 12)
        XCTAssertNotNil(last)

        weak var next: LoomFont?
        next = faces.resolve { font("Next") }
        withExtendedLifetime(faces) {
            XCTAssertNil(first)
            XCTAssertNil(last)
            XCTAssertNotNil(next)
        }
    }

    func testSlantedFacesKeepTheirOriginalsAndDistinguishEqualFontsByIdentity() throws {
        let faces = LoomSlantedFaces()
        weak var original: LoomFont?
        weak var slanted: LoomFont?
        do {
            let upright = font("Face")
            original = upright
            slanted = faces.slanted(upright) { font("Slanted") }
        }

        let upright = try XCTUnwrap(original)
        let cached = try XCTUnwrap(slanted)
        XCTAssertTrue(faces.slanted(upright) {
            XCTFail()
            return font("Unexpected")
        } === cached)

        let equalUpright = font("Face")
        XCTAssertEqual(equalUpright, upright)
        let otherSlanted = font("Slanted")
        XCTAssertTrue(faces.slanted(equalUpright) { otherSlanted } === otherSlanted)
        XCTAssertTrue(faces.slanted(equalUpright) {
            XCTFail()
            return font("Unexpected")
        } === otherSlanted)
    }

    func testCachingTheSixtyFifthSlantReleasesPreviouslyCachedPairs() {
        let faces = LoomSlantedFaces()
        weak var firstUpright: LoomFont?
        weak var firstSlanted: LoomFont?
        do {
            let upright = font("First")
            firstUpright = upright
            firstSlanted = faces.slanted(upright) { font("First Slanted") }
        }
        for index in 1..<64 {
            _ = faces.slanted(font("Face \(index)")) { font("Slanted \(index)") }
        }
        XCTAssertNotNil(firstUpright)
        XCTAssertNotNil(firstSlanted)

        weak var next: LoomFont?
        next = faces.slanted(font("Next")) { font("Next Slanted") }
        withExtendedLifetime(faces) {
            XCTAssertNil(firstUpright)
            XCTAssertNil(firstSlanted)
            XCTAssertNotNil(next)
        }
    }

    private func font(_ name: String, size: CGFloat = 12) -> LoomFont {
        LoomFont(name: name, size: size, ascender: 10, descender: -2, capHeight: 8)
    }
}
#endif
