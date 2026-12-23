import LoomCore
import XCTest

final class LoomTextEditTests: XCTestCase {
    private let family = "👨‍👩‍👧"

    func testOffsetsConvertBetweenUnits() {
        let edit = LoomTextEdit("aé日\(family)e\u{301}")
        XCTAssertEqual(edit.length, 13)
        XCTAssertEqual([0, 1, 2, 3, 11, 12, 13].map(edit.bytes(before:)), [0, 1, 3, 6, 24, 25, 27])
        XCTAssertEqual([0, 1, 3, 6, 24, 25, 27].map(edit.offset(byte:)), [0, 1, 2, 3, 11, 12, 13])
        XCTAssertEqual([0, 1, 2, 3, 7, 11, 12, 13].map(edit.characters(before:)), [0, 1, 2, 3, 3, 4, 4, 5])
        XCTAssertEqual((0...6).map(edit.offset(character:)), [0, 1, 2, 3, 11, 13, 13])
        for offset in 0...edit.length {
            let snapped = edit.snapped(offset)
            XCTAssertEqual(edit.offset(byte: edit.bytes(before: offset)), snapped)
        }
    }

    func testOffsetsNeverSplitScalars() {
        let edit = LoomTextEdit("a😀b")
        XCTAssertEqual((-1...5).map(edit.snapped), [0, 0, 1, 1, 3, 4, 4])
        XCTAssertEqual(edit.offset(byte: 3), 1)
        XCTAssertEqual(edit[2..<3], "😀")
        XCTAssertEqual(edit[2..<2], "")
        XCTAssertEqual(edit[3..<900], "b")
    }

    func testMovementKeepsCharactersWhole() {
        let edit = LoomTextEdit("e\u{301}\(family)x")
        XCTAssertEqual(edit.length, 11)
        XCTAssertEqual([11, 10, 5, 2, 1, 0].map(edit.before), [10, 2, 2, 0, 0, 0])
        XCTAssertEqual([0, 1, 2, 5, 10, 11].map(edit.after), [2, 2, 10, 10, 11, 11])
        let words = LoomTextEdit("one two, три")
        XCTAssertEqual(words.word(from: 12, forward: false), 9)
        XCTAssertEqual(words.word(from: 9, forward: false), 4)
        XCTAssertEqual(words.word(from: 3, forward: true), 7)
    }

    func testWordMovementFromInsideACombiningCharacter() {
        var shortWord = LoomTextEdit("one \u{301}")
        shortWord.place(4)
        shortWord.replace(with: "e")
        XCTAssertEqual(shortWord.caret, 5)
        XCTAssertEqual(shortWord.word(from: shortWord.caret, forward: false), 4)
        XCTAssertEqual(shortWord.word(from: shortWord.caret, forward: true), 6)
        shortWord.place(4)
        XCTAssertEqual(shortWord.word(from: shortWord.caret, forward: false), 0)

        var longerWord = LoomTextEdit("one cafe\u{301}teria")
        longerWord.place(8)
        XCTAssertEqual(longerWord.caret, 8)
        XCTAssertEqual(longerWord.word(from: longerWord.caret, forward: false), 4)
        XCTAssertEqual(longerWord.word(from: longerWord.caret, forward: true), 14)
    }

    func testWordAtOffsetHoldsTheCharacterAfterIt() {
        let words = LoomTextEdit("one two, три")
        XCTAssertEqual([0, 2, 3, 4, 6, 7, 9, 11].map(words.word(at:)), [0..<3, 0..<3, 3..<4, 4..<7, 4..<7, 7..<8, 9..<12, 9..<12])
        XCTAssertEqual([12, 99].map(words.word(at:)), [9..<12, 9..<12])
        XCTAssertEqual(LoomTextEdit("a   b").word(at: 2), 1..<4)
        XCTAssertEqual(LoomTextEdit("a ... b").word(at: 3), 2..<5)
        XCTAssertEqual(LoomTextEdit("").word(at: 0), 0..<0)
    }

    func testWordAtOffsetStaysOnItsLineAndKeepsCharactersWhole() {
        let lines = LoomTextEdit("one\ntwo\n\n")
        XCTAssertEqual([3, 4, 7, 8, 9].map(lines.word(at:)), [0..<3, 4..<7, 4..<7, 8..<8, 9..<9])
        XCTAssertEqual(LoomTextEdit("\none").word(at: 0), 0..<0)
        XCTAssertEqual(LoomTextEdit("go \(family) e\u{301}t").word(at: 12), 12..<15)
        XCTAssertEqual(LoomTextEdit("go \(family)").word(at: 3), 3..<11)
    }

    func testCombiningMarkCommittedAfterItsBase() {
        var edit = LoomTextEdit("e")
        edit.replace(with: "\u{301}")
        XCTAssertEqual(Array(edit.text.unicodeScalars).count, 2)
        XCTAssertEqual(edit.text.count, 1)
        XCTAssertEqual(edit.selection, 2..<2)
        edit.replace(with: "x")
        XCTAssertEqual(edit.text, "e\u{301}x")
    }

    func testPreeditThenCommitIsOneUndoStep() {
        var edit = LoomTextEdit("ab")
        edit.place(1)
        edit.mark(with: "に", selected: 1..<1)
        edit.mark(with: "にほん", selected: 3..<3)
        XCTAssertEqual(edit.text, "aにほんb")
        XCTAssertEqual(edit.marked, 1..<4)
        edit.mark(with: "日本", selected: 0..<2)
        XCTAssertEqual(edit.selection, 1..<3)
        edit.replace(with: "日本")
        XCTAssertEqual(edit.text, "a日本b")
        XCTAssertNil(edit.marked)
        XCTAssertEqual(edit.selection, 3..<3)
        XCTAssertEqual(edit.undoDepth, 1)
        edit.revert()
        XCTAssertEqual(edit.text, "ab")
        XCTAssertEqual(edit.selection, 1..<1)
    }

    func testCancelRestoresTextWithoutUndoStep() {
        for cancel in [{ $0.cancel() }, { $0.mark(with: "") }, { $0.replace(with: "") }, { $0.replace($0.marked, with: "") }] as [(inout LoomTextEdit) -> Void] {
            var edit = LoomTextEdit("ab")
            edit.place(1)
            edit.mark(with: "かんじ")
            cancel(&edit)
            XCTAssertEqual(edit.text, "ab")
            XCTAssertNil(edit.marked)
            XCTAssertEqual(edit.selection, 1..<1)
            XCTAssertEqual(edit.undoDepth, 0)
        }
    }

    func testCompositionOverSelection() {
        var edit = LoomTextEdit("hello world")
        edit.select(0..<5, reversed: true)
        edit.mark(with: "さ")
        XCTAssertEqual(edit.text, "さ world")
        edit.cancel()
        XCTAssertEqual(edit.text, " world")
        edit.revert()
        XCTAssertEqual(edit.text, "hello world")
        XCTAssertEqual(edit.selection, 0..<5)
        XCTAssertEqual(edit.caret, 0)
    }

    func testUndoDuringCompositionDropsIt() {
        var edit = LoomTextEdit()
        edit.replace(with: "a")
        edit.mark(with: "に")
        edit.revert()
        XCTAssertEqual(edit.text, "a")
        XCTAssertNil(edit.marked)
        edit.revert()
        XCTAssertEqual(edit.text, "")
    }

    func testBlurKeepsMarkedText() {
        var edit = LoomTextEdit("a")
        edit.mark(with: "にほ", selected: 1..<1)
        edit.unmark()
        XCTAssertEqual(edit.text, "aにほ")
        XCTAssertNil(edit.marked)
        XCTAssertEqual(edit.selection, 2..<2)
        XCTAssertEqual(edit.undoDepth, 1)
        edit.unmark()
        XCTAssertEqual(edit.undoDepth, 1)
    }

    func testReplacementAroundMarkedText() {
        var edit = LoomTextEdit("one two")
        edit.place(4)
        edit.mark(with: "に")
        edit.replace(0..<4, with: "")
        XCTAssertEqual(edit.text, "にtwo")
        XCTAssertEqual(edit.marked, 0..<1)
        XCTAssertEqual(edit.selection, 1..<1)
        edit.replace(1..<4, with: "")
        XCTAssertEqual(edit.marked, 0..<1)
        XCTAssertEqual(edit.selection, 1..<1)
        edit.replace(with: "二")
        XCTAssertEqual(edit.text, "二")
        XCTAssertEqual(edit.undoDepth, 1)
        edit.revert()
        XCTAssertEqual(edit.text, "one two")
    }

    func testReplacementRange() {
        var edit = LoomTextEdit("teh cat")
        edit.replace(0..<3, with: "the")
        XCTAssertEqual(edit.text, "the cat")
        XCTAssertEqual(edit.selection, 3..<3)
        edit.place(7)
        edit.replace(0..<4, with: "")
        XCTAssertEqual(edit.text, "cat")
        XCTAssertEqual(edit.selection, 3..<3)
        edit.compose(0..<3)
        edit.mark(with: "cab")
        edit.replace(with: "cab")
        XCTAssertEqual(edit.text, "cab")
        edit.replace(-5..<90, with: "")
        XCTAssertEqual(edit.text, "")
    }

    func testLimitAppliesToCommittedText() {
        var edit = LoomTextEdit("ab", limit: 3)
        edit.mark(with: "にほん")
        XCTAssertEqual(edit.text, "abにほん")
        edit.replace(with: "日本")
        XCTAssertEqual(edit.text, "ab日")
        edit.replace(with: "x")
        XCTAssertEqual(edit.text, "ab日")
        XCTAssertEqual(edit.undoDepth, 1)
        edit.replace(with: "\u{301}")
        XCTAssertEqual(edit.text.count, 3)
        XCTAssertEqual(edit.length, 4)
        edit.revert()
        edit.revert()
        edit.mark(with: "にほん")
        edit.unmark()
        XCTAssertEqual(edit.text, "abに")
        XCTAssertEqual(edit.selection, 3..<3)
    }

    func testLineBreaksAndControls() {
        var single = LoomTextEdit()
        single.replace(with: "a\r\nb\u{0}\u{8}c\n")
        XCTAssertEqual(single.text, "abc")
        var several = LoomTextEdit(multiline: true)
        several.replace(with: "a\r\nb\rc\n\u{7f}\t")
        XCTAssertEqual(several.text, "a\nb\nc\n\t")
    }

    func testFilteredPastePreservesSelectionAndRedo() {
        var edit = LoomTextEdit("hello world")
        edit.replace(with: "!")
        edit.revert()
        edit.select(6..<11, reversed: true)

        edit.replace(with: "\r\n")

        XCTAssertEqual(edit.text, "hello world")
        XCTAssertEqual(edit.anchor, 11)
        XCTAssertEqual(edit.caret, 6)
        XCTAssertEqual(edit.undoDepth, 0)
        edit.redo()
        XCTAssertEqual(edit.text, "hello world!")
    }

    func testFilteredMarkPreservesPreeditButEmptyMarkClearsIt() {
        var edit = LoomTextEdit("abc")
        edit.compose(1..<2)
        let before = edit

        edit.mark(with: "\r\n")
        XCTAssertEqual(edit, before)

        edit.mark(with: "")
        XCTAssertEqual(edit.text, "ac")
        XCTAssertNil(edit.marked)
        XCTAssertEqual(edit.selection, 1..<1)
        XCTAssertEqual(edit.undoDepth, 1)
        edit.revert()
        XCTAssertEqual(edit.text, "abc")
    }

    func testUnicodeLineBreaksAreNormalizedInBothFieldModes() {
        var single = LoomTextEdit()
        single.replace(with: "a\u{85}b\u{2028}c\u{2029}d")
        XCTAssertEqual(single.text, "abcd")
        XCTAssertEqual(single.caret, 4)
        XCTAssertEqual(single.selection, 4..<4)
        XCTAssertNil(single.marked)

        var several = LoomTextEdit(multiline: true)
        several.replace(with: "a\u{85}b\u{2028}c\u{2029}d")
        XCTAssertEqual(several.text, "a\nb\nc\nd")
        XCTAssertEqual(several.caret, 7)

        several.replace(with: "\r\u{85}\n\u{2028}\u{2029}")
        XCTAssertEqual(several.text, "a\nb\nc\nd\n\n\n\n\n")

        var composing = LoomTextEdit()
        composing.mark(with: "p\u{2028}q\u{85}r")
        XCTAssertEqual(composing.text, "pqr")
        XCTAssertEqual(composing.marked, 0..<3)
        composing.replace(with: "p\u{85}q")
        XCTAssertEqual(composing.text, "pq")
        XCTAssertNil(composing.marked)
        XCTAssertEqual(composing.selection, 2..<2)

        var markedMultiline = LoomTextEdit(multiline: true)
        markedMultiline.mark(with: "x\u{2029}y")
        XCTAssertEqual(markedMultiline.text, "x\ny")
        XCTAssertEqual(markedMultiline.marked, 0..<3)
    }

    func testExternalChangeEndsComposition() {
        var edit = LoomTextEdit("a😀")
        edit.mark(with: "に")
        edit.reset("b")
        XCTAssertNil(edit.marked)
        XCTAssertEqual(edit.selection, 1..<1)
        edit.revert()
        XCTAssertEqual(edit.text, "b")
    }

    func testEveryRandomEditKeepsRangesValid() {
        var random = SystemRandomNumberGenerator()
        let pieces = ["", "a", "é", "e\u{301}", "\u{301}", "に", "日本語", "😀", family, "🇯🇵", "\n", "\u{200d}"]
        var edit = LoomTextEdit(limit: 40, multiline: true)
        for _ in 0..<4_000 {
            let a = Int.random(in: -2...edit.length + 2, using: &random), b = Int.random(in: -2...edit.length + 2, using: &random)
            let range = Bool.random(using: &random) ? min(a, b)..<max(a, b) : nil
            let piece = pieces.randomElement(using: &random) ?? ""
            switch Int.random(in: 0..<8, using: &random) {
            case 0, 1: edit.replace(range, with: piece)
            case 2, 3: edit.mark(range, with: piece, selected: Bool.random(using: &random) ? 0..<1 : nil)
            case 4: edit.place(a, extending: Bool.random(using: &random))
            case 5: edit.unmark()
            case 6: edit.cancel()
            default: edit.revert()
            }
            for offset in [edit.anchor, edit.caret, edit.marked?.lowerBound ?? 0, edit.marked?.upperBound ?? 0] {
                XCTAssertEqual(edit.snapped(offset), offset)
            }
        }
    }

    func testDeletionAroundTheSelectionTrimsMarkedText() {
        var edit = LoomTextEdit("ab")
        edit.mark(with: "にほん")
        edit.place(3)
        edit.delete([1..<3, 3..<4])
        XCTAssertEqual(edit.text, "aん")
        XCTAssertEqual(edit.marked, 1..<2)
        XCTAssertEqual(edit.selection, 1..<1)
        edit.delete([0..<2])
        XCTAssertNil(edit.marked)
        XCTAssertEqual(edit.undoDepth, 1)
        edit.revert()
        XCTAssertEqual(edit.text, "ab")
    }

    func testFieldEditorSharesUndoAndKeepsCombiningMarksApart() {
        var field = LoomFieldEditor(text: "xb", sessionID: 1)
        _ = field.setSelection(utf16Start: 1, utf16End: 1, session: 1)
        _ = field.commitText("e", newCursorPosition: 1, session: 1)
        _ = field.commitText("\u{301}", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "xe\u{301}b")
        XCTAssertEqual(field.utf16Selection, LoomUTF16Range(start: 3, end: 3))
        _ = field.setComposingText("に", newCursorPosition: 1, session: 1)
        _ = field.setComposingText("にほん", newCursorPosition: 1, session: 1)
        _ = field.commitText("日本", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "xe\u{301}日本b")
        XCTAssertTrue(field.revert().committed)
        XCTAssertEqual(field.text, "xe\u{301}b")
        XCTAssertEqual(field.utf16Selection, LoomUTF16Range(start: 3, end: 3))
    }

    func testReplacingAPartOfTheDraftKeepsTheLimitAndTheFilter() {
        var limited = LoomTextEdit("12", limit: 3)
        limited.mark(with: "abcd")
        XCTAssertTrue(limited.replace(2..<3, with: "x"))
        XCTAssertNil(limited.marked)
        XCTAssertEqual(limited.text, "12x")

        var digits = LoomTextEdit("")
        digits.allow = "[0-9]"
        digits.mark(with: "ab")
        XCTAssertTrue(digits.replace(0..<1, with: "1"))
        XCTAssertNil(digits.marked)
        XCTAssertEqual(digits.text, "1")

        var ended = LoomTextEdit("")
        ended.allow = "[0-9]"
        ended.mark(with: "ab")
        XCTAssertTrue(ended.replace(2..<2, with: ""))
        XCTAssertNil(ended.marked)
        XCTAssertEqual(ended.text, "")

        var whole = LoomTextEdit("12", limit: 4)
        whole.mark(with: "abcd")
        XCTAssertTrue(whole.replace(with: "xy"))
        XCTAssertEqual(whole.text, "12xy")
    }

    func testWordsKeepTheirUnderscoresApostrophesAndPoints() {
        let edit = LoomTextEdit("user_name don't 3.14 well-known a.b")
        XCTAssertEqual([0, 4, 13, 17, 23, 25, 27, 33].map(edit.word(at:)), [0..<9, 0..<9, 10..<15, 16..<20, 21..<25, 25..<26, 26..<31, 32..<35])
        func stops(from start: Int, forward: Bool) -> [Int] {
            var found: [Int] = [], at = start
            while true {
                let next = edit.word(from: at, forward: forward)
                if next == at { return found }
                found.append(next)
                at = next
            }
        }
        XCTAssertEqual(stops(from: 0, forward: true), [9, 15, 20, 25, 31, 35])
        XCTAssertEqual(stops(from: 35, forward: false), [32, 26, 21, 16, 10, 0])
    }

    func testAMarkThatDoesNotJoinAWordEndsIt() {
        XCTAssertEqual(LoomTextEdit("don\u{2019}t").word(at: 1), 0..<5)
        XCTAssertEqual(LoomTextEdit("1,234").word(at: 0), 0..<5)
        XCTAssertEqual(LoomTextEdit("1;2").word(at: 0), 0..<3)
        XCTAssertEqual(LoomTextEdit("a,b").word(at: 0), 0..<1)
        XCTAssertEqual(LoomTextEdit("a.1").word(at: 0), 0..<1)
        XCTAssertEqual(LoomTextEdit("end. Next").word(at: 0), 0..<3)
        XCTAssertEqual(LoomTextEdit("'quoted'").word(at: 3), 1..<7)
        XCTAssertEqual(LoomTextEdit("x..y").word(at: 0), 0..<1)
    }
}
