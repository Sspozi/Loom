@testable import LoomCore
import XCTest

final class FontFallbackTests: XCTestCase {
    func testNamedFaceWinsWithoutCreatingFallbacks() {
        for (bold, name) in [(false, "Menlo-Regular"), (true, "Menlo-Bold")] {
            let face = LoomFontFallback.monospaced(
                bold: bold,
                named: { $0 },
                fixedPitch: unexpectedFallback(),
                system: unexpectedFallback()
            )
            XCTAssertEqual(face, name)
        }
    }

    func testMissingNamedFaceUsesFixedPitchBeforeSystem() {
        let face = LoomFontFallback.monospaced(
            bold: false,
            named: { _ in nil },
            fixedPitch: "fixed",
            system: unexpectedFallback()
        )
        XCTAssertEqual(face, "fixed")
    }

    func testMissingFixedPitchFaceUsesSystem() {
        let face = LoomFontFallback.monospaced(
            bold: true,
            named: { _ in nil },
            fixedPitch: nil,
            system: "system"
        )
        XCTAssertEqual(face, "system")
    }

    private func unexpectedFallback() -> String {
        XCTFail()
        return "unexpected"
    }
}
