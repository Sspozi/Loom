import LoomCore
import XCTest

final class CounterRollTests: XCTestCase {
    private let middle = 0.2, finish = 0.42

    private func line(_ text: String, count: String? = nil, origin: Double = 0) throws -> LoomCounterRoll.Line {
        let segments = LoomCounterText.segments(text, count: count ?? text)
        let edges = segments.reduce(into: [0.0]) { $0.append($0[$0.count - 1] + 10 * Double($1.text.count)) }
        return try XCTUnwrap(LoomCounterRoll.Line(segments: segments, edges: edges, width: edges[edges.count - 1], origin: origin))
    }

    private func roll(_ from: String, _ to: String, reversed: Bool = false) throws -> LoomCounterRoll {
        var roll = LoomCounterRoll(try line(from))
        roll.change(to: try line(to), reversed: reversed, at: 0)
        return roll
    }

    private func moving(_ roll: LoomCounterRoll, at time: Double) -> [LoomCounterRoll.Glyph] { roll.glyphs(at: time).filter { $0.pose != .rest } }

    func testSegmentsAndDirectionFollowTheCount() {
        let part = LoomCounterText.segments("12 participants", count: "12")
        XCTAssertEqual(part.map(\.text), ["1", "2", " participants"])
        XCTAssertEqual(part.map(\.numeric), [true, true, false])
        XCTAssertEqual(LoomCounterText.segments("1.2K", count: "1234").map(\.text), ["1.2K"])
        XCTAssertEqual(LoomCounterText.numericValue(LoomCounterText.segments("1:05", count: "1:05")), 105)
        XCTAssertEqual(LoomCounterText.numericValue(LoomCounterText.segments("\u{2212}3 km", count: "3")), -3)
        XCTAssertEqual(LoomCounterText.numericValue(LoomCounterText.segments("COVID-19", count: "19")), 19)
    }

    func testACountThatEndsInNULLeavesTheTextWhole() {
        XCTAssertEqual(LoomCounterText.segments("5 й", count: "й\0").map(\.text), ["5 й"])
        XCTAssertEqual(LoomCounterText.segments("5 й\0!", count: "й\0").map(\.text), ["5 ", "й", "\0", "!"])
    }

    func testDirectionComparesDecimalValues() {
        for (smaller, larger) in [("9.5", "10"), ("$9.99", "$10.5"), ("1.25K", "2K"), ("0.125", "0.5"), ("9,5", "10"), ("999", "1.000"), ("999.5", "1,000")] {
            XCTAssertTrue(grows(smaller, larger), "\(smaller) -> \(larger)")
            XCTAssertFalse(grows(larger, smaller), "\(larger) -> \(smaller)")
        }
    }

    func testAMinusBeforeACurrencySymbolWithLettersOrSpacesMakesTheAmountNegative() {
        for (smaller, larger) in [("-R$\u{A0}6,00", "-R$\u{A0}5,00"), ("-R$ 6,00", "-R$ 5,00"), ("-\u{20AA} 6.00", "-\u{20AA} 5.00"), ("-HK$6.00", "-HK$5.00"),
                                  ("-kr 6,00", "-kr 5,00"), ("-CHF 6.00", "-CHF 5.00"), ("-CA$6.00", "-CA$5.00"), ("\u{2212}Rs. 6", "\u{2212}Rs. 5"),
                                  ("-%6", "-%5"), ("\u{200E}-\u{200E}6", "\u{200E}-\u{200E}5"), ("Balance: -R$ 6", "Balance: -R$ 5"), ("-$6.00", "-$5.00")] {
            XCTAssertTrue(grows(smaller, larger), "\(smaller) -> \(larger)")
            XCTAssertFalse(grows(larger, smaller), "\(larger) -> \(smaller)")
        }
        for (text, count) in [("COVID-19", "19"), ("Wi-Fi 6", "6"), ("Unread - 5", "5"), ("Mon - Fri 5", "5"), ("pre-tax R$ 5", "5"), ("R$ 5", "5")] {
            XCTAssertEqual(LoomCounterText.numericValue(LoomCounterText.segments(text, count: count)), Int(count), text)
            XCTAssertEqual(LoomCounterText.numericValue(LoomCounterText.segments(text, count: text)), Int(count), text)
        }
    }

    func testAThirdDecimalAfterAGroupedNumberIsStillADecimal() {
        for (smaller, larger) in [("1,234.567", "1,234.6"), ("1.234,567", "1.234,6"), ("1\u{A0}234,567", "1\u{A0}234,6"), ("1\u{202F}234,567", "1\u{202F}235"),
                                  ("1'234.567", "1'234.6"), ("12,34,567.125", "12,34,567.5"), ("1,234.567", "1,235"), ("$1,234.567", "$1,234.6"),
                                  ("1,234", "1,234.567"), ("999", "1.000"), ("1,234", "1,235"), ("1.234.567", "1.234.568")] {
            XCTAssertTrue(grows(smaller, larger), "\(smaller) -> \(larger)")
            XCTAssertFalse(grows(larger, smaller), "\(larger) -> \(smaller)")
        }
    }

    func testDirectionFollowsTheUnitOfACompactCount() {
        for (smaller, larger) in [("999", "1K"), ("999.9K", "1M"), ("999,9K", "1M"), ("9999", "10.0K"), ("999.9M", "1B"), ("999B", "1.1T"), ("1.5K", "1M"), ("\u{2212}1M", "\u{2212}999K"), ("2K", "3K")] {
            XCTAssertTrue(grows(smaller, larger), "\(smaller) -> \(larger)")
            XCTAssertFalse(grows(larger, smaller), "\(larger) -> \(smaller)")
        }
        XCTAssertTrue(LoomCounterText.isNondecreasing(from: LoomCounterText.segments("999 views", count: "999"), to: LoomCounterText.segments("1K views", count: "1K")))
        XCTAssertFalse(LoomCounterText.isNondecreasing(from: LoomCounterText.segments("1K views", count: "1K"), to: LoomCounterText.segments("999 views", count: "999")))
    }

    func testLocalizedCountsKeepTheirGlyphsAndRollLikeASCIIDigits() throws {
        for (high, low) in [("\u{661}\u{663}", "\u{661}\u{662}"), ("\u{6f1}\u{6f3}", "\u{6f1}\u{6f2}"), ("\u{ff11}\u{ff13}", "\u{ff11}\u{ff12}")] {
            let count = LoomCounterText.segments("Items: \(low)!", count: low)
            XCTAssertEqual(count.map(\.numeric), [false, true, true, false])
            XCTAssertEqual(LoomCounterText.numericValue(count), 12)
            var label = LoomCounterRoll(try line("Items: \(high)!", count: high))
            label.change(to: try line("Items: \(low)!", count: low), reversed: false, at: 0)
            XCTAssertLessThan(try XCTUnwrap(moving(label, at: middle).last).pose.offset, 0)
            for (from, to, sign) in [(high, low, -1.0), (low, high, 1.0)] {
                let animation = try roll(from, to)
                let glyphs = moving(animation, at: middle)
                XCTAssertEqual(glyphs.map(\.text), [String(from.suffix(1)), String(to.suffix(1))])
                XCTAssertGreaterThan(try XCTUnwrap(glyphs.last).pose.offset * sign, 0)
                XCTAssertEqual(animation.glyphs(at: finish).map(\.text).joined(), to)
            }
        }
        let mixed = "\u{2212}\u{967},2\u{663}"
        XCTAssertEqual(LoomCounterText.numericValue(LoomCounterText.segments(mixed, count: mixed)), -123)
        let long = String(repeating: "\u{660}", count: 17) + "42"
        XCTAssertEqual(LoomCounterText.numericValue(LoomCounterText.segments(long, count: long)), 4)
        let symbols = "\u{b2}\u{2460}1\u{fe0f}\u{20e3}"
        XCTAssertFalse(LoomCounterText.segments(symbols, count: symbols).contains(where: \.numeric))
    }

    func testLocalizedDecimalSeparatorKeepsTheRollDirectionWhenPrecisionChanges() throws {
        for (low, high) in [("١٫٩٪\u{61C}", "٢٪\u{61C}"), ("۱٫۹", "۲"), ("٩٩٩٫٩", "١٬٠٠٠"), ("−٢", "−١٫٩"),
                            ("١٫١١", "١٫٢"), ("٫٩", "١"), ("−١", "−٫٩"), ("−٫٩", "−٫١")] {
            for (from, to, sign) in [(low, high, 1.0), (high, low, -1.0)] {
                var label = LoomCounterRoll(try line("= \(from)!", count: from))
                label.change(to: try line("= \(to)!", count: to), reversed: false, at: 0)
                XCTAssertGreaterThan(try XCTUnwrap(moving(label, at: 0).last).pose.offset * sign, 0, "\(from) → \(to)")
                let reversed = try roll(from, to, reversed: true)
                XCTAssertLessThan(try XCTUnwrap(moving(reversed, at: 0).last).pose.offset * sign, 0, "\(from) → \(to)")
                XCTAssertEqual(reversed.glyphs(at: finish).map(\.text).joined(), to)
            }
        }
        var label = LoomCounterRoll(try line("١٫٩٫", count: "١٫٩"))
        label.change(to: try line("٢٫", count: "٢"), reversed: false, at: 0)
        XCTAssertGreaterThan(try XCTUnwrap(moving(label, at: 0).last).pose.offset, 0)
        for prefix in ["٫", "A −٫"] {
            var count = LoomCounterRoll(try line(prefix + "٩", count: "٩"))
            count.change(to: try line(prefix + "١٠", count: "١٠"), reversed: false, at: 0)
            XCTAssertGreaterThan(try XCTUnwrap(moving(count, at: 0).last).pose.offset, 0)
        }
    }

    func testMatchKeepsTheEndsAndPairsTheRestFromTheRight() {
        let grow = LoomCounterText.Match(["9", "9"], ["1", "0", "0"])
        XCTAssertEqual(grow.replaced, [1: 0, 2: 1])
        XCTAssertTrue(grow.kept.isEmpty)
        let shrink = LoomCounterText.Match(["1", ",", "0", "0", "0"], ["9", "9", "9"])
        XCTAssertEqual(shrink.replaced, [0: 2, 1: 3, 2: 4])
        XCTAssertEqual(shrink.removed, [0, 1])
        XCTAssertEqual(LoomCounterText.Match(["1", "2", "3"], ["1", "3"]).kept, [0: 0, 1: 2])
    }

    func testAMinusBeforeACurrencySymbolMakesTheCountNegative() {
        for (smaller, larger) in [("-$6", "-$5"), ("\u{2212}€12", "\u{2212}€11"), ("Balance -$7", "Balance $1")] {
            XCTAssertTrue(grows(smaller, larger), "\(smaller) -> \(larger)")
            XCTAssertFalse(grows(larger, smaller), "\(larger) -> \(smaller)")
        }
    }

    private func grows(_ old: String, _ new: String) -> Bool {
        LoomCounterText.isNondecreasing(from: LoomCounterText.segments(old, count: old), to: LoomCounterText.segments(new, count: new))
    }

    func testOnlyDifferentDigitsMoveInTheDirectionOfTheChange() throws {
        for (from, to, reversed, direction) in [("1,234", "1,235", false, 1.0), ("1,235", "1,234", false, -1), ("0:09", "0:08", true, 1), ("-5", "-4", false, 1)] {
            let roll = try roll(from, to, reversed: reversed)
            let start = moving(roll, at: 0)
            XCTAssertEqual(start.map(\.text), [String(to.suffix(1))], to)
            XCTAssertEqual(start[0].pose, LoomContentPose(offset: 0.6 * direction, scale: 0.3, opacity: 0), to)
            let half = moving(roll, at: middle)
            XCTAssertEqual(half.map(\.text), [String(from.suffix(1)), String(to.suffix(1))], to)
            XCTAssertLessThan(half[0].pose.offset * direction, 0, to)
            XCTAssertGreaterThan(half[1].pose.offset * direction, 0, to)
            XCTAssertEqual(half[0].pose.opacity + half[1].pose.opacity, 1, accuracy: 1e-9)
            XCTAssertTrue(roll.isRunning(at: middle))
            XCTAssertFalse(roll.isRunning(at: finish))
            XCTAssertEqual(roll.glyphs(at: finish).map(\.text).joined(), to)
            XCTAssertTrue(moving(roll, at: finish).isEmpty)
        }
    }

    func testKeptCharactersGlideToTheirNewPlaces() throws {
        var roll = LoomCounterRoll(try line("9 new", count: "9", origin: 45))
        roll.change(to: try line("10 new", count: "10", origin: 40), reversed: false, at: 0)
        func place(_ time: Double) throws -> Double { try XCTUnwrap(roll.glyphs(at: time).first { $0.text == " new" }).x }
        XCTAssertEqual(try place(0) + 40, 45 + 10, accuracy: 1e-9)
        XCTAssertTrue((15.0..<20).contains(try place(0.15)))
        XCTAssertEqual(try place(finish), 20, accuracy: 1e-9)
    }

    func testAChangeDuringARollContinuesFromTheShownPose() throws {
        var roll = try roll("18", "19")
        let before = moving(roll, at: middle)
        roll.change(to: try line("18"), reversed: false, at: middle)
        let after = moving(roll, at: middle)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: before.map { ($0.text, $0.pose) }), Dictionary(uniqueKeysWithValues: after.map { ($0.text, $0.pose) }))
        XCTAssertEqual(roll.glyphs(at: middle + finish).map(\.text).joined(), "18")

        var quick = try self.roll("18", "19")
        let arriving = try XCTUnwrap(moving(quick, at: middle).last)
        quick.change(to: try line("20"), reversed: false, at: middle)
        let replaced = try XCTUnwrap(moving(quick, at: middle).last)
        XCTAssertEqual(replaced.text, "0")
        XCTAssertEqual(replaced.pose, arriving.pose)
        XCTAssertEqual(quick.glyphs(at: middle + finish).map(\.text).joined(), "20")
    }

    func testAnEmptyCounterDoesNotRollIn() throws {
        var roll = LoomCounterRoll(try line(""))
        roll.change(to: try line("5"), reversed: false, at: 0)
        XCTAssertFalse(roll.isRunning(at: 0))
        XCTAssertEqual(roll.glyphs(at: 0).map(\.pose), [.rest])
        roll.change(to: try line(""), reversed: false, at: 1)
        XCTAssertEqual(roll.glyphs(at: 1).map(\.text), ["5"])
        XCTAssertTrue(roll.glyphs(at: 2).isEmpty)
    }
}
