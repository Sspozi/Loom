import XCTest
@testable import LoomUI

final class TextCheckingSessionTests: XCTestCase {
    func testClampHandlesNotFoundNegativesAndBounds() {
        XCTAssertEqual(LoomTextCheckingSession.clamp(NSRange(location: NSNotFound, length: 5), length: 10), NSRange(location: 10, length: 0))
        XCTAssertEqual(LoomTextCheckingSession.clamp(NSRange(location: -3, length: 8), length: 10), NSRange(location: 0, length: 8))
        XCTAssertEqual(LoomTextCheckingSession.clamp(NSRange(location: 4, length: -2), length: 10), NSRange(location: 4, length: 0))
        XCTAssertEqual(LoomTextCheckingSession.clamp(NSRange(location: 14, length: 5), length: 10), NSRange(location: 10, length: 0))
        XCTAssertEqual(LoomTextCheckingSession.clamp(NSRange(location: 6, length: 20), length: 10), NSRange(location: 6, length: 4))
        XCTAssertEqual(LoomTextCheckingSession.clamp(NSRange(location: 2, length: 3), length: 0), NSRange(location: 0, length: 0))
        XCTAssertEqual(LoomTextCheckingSession.clamp(NSRange(location: 2, length: 3), length: -5), NSRange(location: 0, length: 0))
    }

    func testRecordEditShiftsUnionsAndDefersWhileComposing() {
        var session = LoomTextCheckingSession()
        session.recordEdit(range: NSRange(location: 10, length: 3), delta: 3, textLength: 20)
        XCTAssertEqual(session.pendingRange, NSRange(location: 10, length: 3))

        session.recordEdit(range: NSRange(location: 2, length: 4), delta: 2, textLength: 22)
        XCTAssertEqual(session.pendingRange, NSRange(location: 2, length: 13))

        session.recordEdit(range: NSRange(location: 0, length: 1), delta: -10, textLength: 12)
        XCTAssertEqual(session.pendingRange, NSRange(location: 0, length: 12))

        XCTAssertNil(session.takePendingRange(isComposing: true))
        XCTAssertEqual(session.pendingRange, NSRange(location: 0, length: 12))

        let taken = session.takePendingRange(isComposing: false)
        XCTAssertEqual(taken, NSRange(location: 0, length: 12))
        XCTAssertNil(session.pendingRange)
    }

    func testRecordEditKeepsPendingBeforeLaterEditAndClampsShrink() {
        var session = LoomTextCheckingSession()
        session.recordEdit(range: NSRange(location: 2, length: 3), delta: 1, textLength: 20)
        session.recordEdit(range: NSRange(location: 10, length: 2), delta: 2, textLength: 22)
        XCTAssertEqual(session.pendingRange, NSRange(location: 2, length: 10))

        session.recordEdit(range: NSRange(location: 8, length: 0), delta: -15, textLength: 5)
        XCTAssertEqual(session.pendingRange, NSRange(location: 2, length: 3))
    }

    func testClassifyResultsSkipsActiveCaretWordAndFlagsGrammarDetails() {
        var session = LoomTextCheckingSession()
        let flags = session.classifyResults(
            [
                .spelling(NSRange(location: 0, length: 4)),
                .spelling(NSRange(location: 5, length: 5)),
                .spelling(NSRange(location: 20, length: 4)),
                .grammar(range: NSRange(location: 11, length: 8), details: [
                    NSRange(location: 1, length: 3),
                    NSRange(location: 7, length: 5),
                    NSRange(location: 9, length: 2)
                ])
            ],
            activeCaret: 10,
            textLength: 18
        )

        XCTAssertEqual(session.skippedRange, NSRange(location: 5, length: 5))
        XCTAssertEqual(flags, [
            LoomTextCheckingSession.Flag(range: NSRange(location: 0, length: 4), mark: .spelling),
            LoomTextCheckingSession.Flag(range: NSRange(location: 12, length: 3), mark: .grammar)
        ])

        XCTAssertNil(session.takeRecheckSkippedRange(selection: NSRange(location: 5, length: 0)))
        XCTAssertNil(session.takeRecheckSkippedRange(selection: NSRange(location: 10, length: 0)))
        XCTAssertEqual(session.skippedRange, NSRange(location: 5, length: 5))

        let recheckSelected = session.takeRecheckSkippedRange(selection: NSRange(location: 6, length: 2))
        XCTAssertEqual(recheckSelected, NSRange(location: 5, length: 5))
        XCTAssertNil(session.skippedRange)

        _ = session.classifyResults([.spelling(NSRange(location: 3, length: 4))], activeCaret: 4, textLength: 10)
        XCTAssertEqual(session.takeRecheckSkippedRange(selection: NSRange(location: 8, length: 0)), NSRange(location: 3, length: 4))

        _ = session.classifyResults([.spelling(NSRange(location: 3, length: 4))], activeCaret: 4, textLength: 10)
        session.recordEdit(range: NSRange(location: 1, length: 1), delta: 1, textLength: 11)
        session.reset()
        XCTAssertNil(session.pendingRange)
        XCTAssertNil(session.skippedRange)
    }

    func testTypingSubstitutionKinds() {
        let allOn = LoomTextCheckingSession.SubstitutionSettings(quote: true, dash: true, correction: true, replacement: true)
        XCTAssertEqual(LoomTextCheckingSession.typingSubstitutionKinds(for: "", settings: allOn), [])
        XCTAssertEqual(LoomTextCheckingSession.typingSubstitutionKinds(for: "\"", settings: allOn), [.quote, .dash])
        XCTAssertEqual(LoomTextCheckingSession.typingSubstitutionKinds(for: "'", settings: allOn), [.quote, .dash])
        XCTAssertEqual(LoomTextCheckingSession.typingSubstitutionKinds(for: " ", settings: allOn), [.dash, .correction, .replacement])
        XCTAssertEqual(LoomTextCheckingSession.typingSubstitutionKinds(for: ",", settings: allOn), [.dash, .correction, .replacement])
        XCTAssertEqual(LoomTextCheckingSession.typingSubstitutionKinds(for: "a", settings: allOn), [.dash])

        let onlyQuote = LoomTextCheckingSession.SubstitutionSettings(quote: true, dash: false, correction: false, replacement: false)
        XCTAssertEqual(LoomTextCheckingSession.typingSubstitutionKinds(for: " ", settings: onlyQuote), [])
        XCTAssertEqual(LoomTextCheckingSession.typingSubstitutionKinds(for: "\"", settings: onlyQuote), [.quote])
    }

    func testPlanSubstitutionsFiltersRejectsOverlapsAndSortsDescending() {
        let quoteKeep = LoomTextCheckingSession.SubstitutionCandidate(kind: .quote, range: NSRange(location: 8, length: 1), replacement: "”")
        let quoteSkip = LoomTextCheckingSession.SubstitutionCandidate(kind: .quote, range: NSRange(location: 4, length: 1), replacement: "“")
        let dashKeep = LoomTextCheckingSession.SubstitutionCandidate(kind: .dash, range: NSRange(location: 6, length: 2), replacement: "—")
        let dashSkip = LoomTextCheckingSession.SubstitutionCandidate(kind: .dash, range: NSRange(location: 2, length: 2), replacement: "–")
        let correctionKeep = LoomTextCheckingSession.SubstitutionCandidate(kind: .correction, range: NSRange(location: 0, length: 3), replacement: "the")
        let replacementOverlap = LoomTextCheckingSession.SubstitutionCandidate(kind: .replacement, range: NSRange(location: 1, length: 2), replacement: "he")
        let correctionMiss = LoomTextCheckingSession.SubstitutionCandidate(kind: .correction, range: NSRange(location: 0, length: 2), replacement: "no")

        let planned = LoomTextCheckingSession.planSubstitutions(
            [correctionMiss, quoteSkip, correctionKeep, replacementOverlap, dashSkip, quoteKeep, dashKeep],
            caret: 9,
            typedLength: 1
        )
        XCTAssertEqual(planned, [quoteKeep, dashKeep])

        let boundary = LoomTextCheckingSession.planSubstitutions(
            [correctionKeep, replacementOverlap, correctionMiss],
            caret: 4,
            typedLength: 1
        )
        XCTAssertEqual(boundary, [correctionKeep])
    }

    func testAdjustedCaretHandlesBeforeAfterAndClamp() {
        let caret = LoomTextCheckingSession.adjustedCaret(
            from: 10,
            applied: [
                LoomTextCheckingSession.AppliedSubstitution(range: NSRange(location: 12, length: 2), replacementLength: 5),
                LoomTextCheckingSession.AppliedSubstitution(range: NSRange(location: 4, length: 3), replacementLength: 5),
                LoomTextCheckingSession.AppliedSubstitution(range: NSRange(location: 0, length: 2), replacementLength: 1)
            ],
            finalTextLength: 20
        )
        XCTAssertEqual(caret, 11)

        XCTAssertEqual(
            LoomTextCheckingSession.adjustedCaret(from: 15, applied: [], finalTextLength: 10),
            10
        )
        XCTAssertEqual(
            LoomTextCheckingSession.adjustedCaret(
                from: 6,
                applied: [LoomTextCheckingSession.AppliedSubstitution(range: NSRange(location: 2, length: 4), replacementLength: 1)],
                finalTextLength: 8
            ),
            3
        )
    }

    func testNextMisspellingWrapsAndHandlesEmpty() {
        XCTAssertNil(LoomTextCheckingSession.nextMisspelling(in: [], after: NSRange(location: 0, length: 0)))
        let ranges = [NSRange(location: 2, length: 3), NSRange(location: 10, length: 4), NSRange(location: 18, length: 2)]
        XCTAssertEqual(LoomTextCheckingSession.nextMisspelling(in: ranges, after: NSRange(location: 0, length: 0)), ranges[0])
        XCTAssertEqual(LoomTextCheckingSession.nextMisspelling(in: ranges, after: NSRange(location: 2, length: 3)), ranges[1])
        XCTAssertEqual(LoomTextCheckingSession.nextMisspelling(in: ranges, after: NSRange(location: 10, length: 0)), ranges[1])
        XCTAssertEqual(LoomTextCheckingSession.nextMisspelling(in: ranges, after: NSRange(location: 18, length: 2)), ranges[0])
    }

    func testUnderlineDotRectsRespectBaselineClampSpacingAndOffsets() {
        let clamped = LoomTextCheckingSession.underlineDotRects(
            lineMinY: 10,
            lineMaxY: 24,
            baselineOffsetY: 13,
            boundsMinX: 5,
            boundsMaxX: 15.5,
            insetX: 3,
            originY: 4
        )
        XCTAssertEqual(clamped.count, 3)
        XCTAssertEqual(clamped[0].origin.x, 8, accuracy: 0.001)
        XCTAssertEqual(clamped[0].origin.y, 25.5, accuracy: 0.001)
        XCTAssertEqual(clamped[0].size.width, 2.5, accuracy: 0.001)
        XCTAssertEqual(clamped[0].size.height, 2.5, accuracy: 0.001)
        XCTAssertEqual(clamped[1].origin.x, 12, accuracy: 0.001)
        XCTAssertEqual(clamped[2].origin.x, 16, accuracy: 0.001)

        let baseline = LoomTextCheckingSession.underlineDotRects(
            lineMinY: 10,
            lineMaxY: 30,
            baselineOffsetY: 12,
            boundsMinX: 0,
            boundsMaxX: 6.4,
            insetX: 0,
            originY: 2
        )
        XCTAssertEqual(baseline.count, 1)
        XCTAssertEqual(baseline[0].origin.y, 26, accuracy: 0.001)

        let narrow = LoomTextCheckingSession.underlineDotRects(
            lineMinY: 0,
            lineMaxY: 10,
            baselineOffsetY: 8,
            boundsMinX: 0,
            boundsMaxX: 2.4,
            insetX: 5,
            originY: 0
        )
        XCTAssertTrue(narrow.isEmpty)
    }
}
