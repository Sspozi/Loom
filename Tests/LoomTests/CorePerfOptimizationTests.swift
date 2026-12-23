import XCTest
@testable import LoomCore

final class CorePerfOptimizationTests: XCTestCase {
    func testRichMarkdownAndSpansFastPathsPreserveOutput() {
        let samples = [
            "plain text without markers",
            "hello **bold** and *italic* and ~~strike~~ and ||spoiler||",
            "empty `` ticks then `code [not](link)` and [real](https://example.com)!",
            "unclosed *star and **double and ||pipe and ~~tilde",
            #"escaped \*star and \[bracket] and \\**bold**"#,
            "mix `a` `b` `` `c` and [label *i*](https://ex.com/(a))",
        ]
        for sample in samples {
            let direct = LoomRichMarkdown.parse(sample)
            let spans: Value = .list([
                .record(["text": .string("prefix ")]),
                .record(["text": .string(sample)]),
                .record(["text": .string(" suffix")]),
            ])
            let combined = LoomSpans.parse(spans, markdown: LoomRichMarkdown.mode, boldInk: nil)
            XCTAssertEqual(combined.string, "prefix " + direct.string + " suffix", sample)
        }
        let plainSpans: Value = .list([
            .record(["text": .string("one ")]),
            .record(["text": .string("two")]),
        ])
        let parsedPlain = LoomSpans.parse(plainSpans, markdown: LoomRichMarkdown.mode, boldInk: nil)
        XCTAssertEqual(parsedPlain.string, "one two")
        XCTAssertEqual(parsedPlain.runs.count, 2)
    }

    func testColorRefScalarMixAndBrightnessMatchArrayPath() {
        let colors: [UInt32] = [0x00000000, 0xFF0000FF, 0x00FF0080, 0x123456CC, 0xABCDEF40, 0xFFFFFFFF]
        let factors: [Double] = [0, 0.25, 0.5, 0.75, 1, 1.5]
        for a in colors {
            for b in colors {
                for t in [0.0, 0.25, 0.5, 0.75, 1.0] {
                    let expected = ColorRef.packed(ColorRef.mixedComponents(ColorRef.components(a), ColorRef.components(b), t))
                    XCTAssertEqual(ColorRef.mixedRGBA(a, b, t), expected)
                }
            }
            for k in factors {
                let expected = ColorRef.packed(ColorRef.scaledBrightness(ColorRef.components(a), k))
                XCTAssertEqual(ColorRef.scaledBrightness(a, k), expected)
            }
        }
    }
}
