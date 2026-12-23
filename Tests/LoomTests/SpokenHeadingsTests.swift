import LoomCore
import XCTest

final class SpokenHeadingsTests: XCTestCase {
    private enum Item {
        case text(String?)
        case control(String)
        case other
    }

    private func read(_ items: [Item], asked: (Int) -> Void = { _ in }) -> [String] {
        let controls = items.indices.filter { if case .control = items[$0] { return true } else { return false } }
        func label(_ index: Int) -> String {
            asked(index)
            if case let .control(label) = items[index] { return label }
            return ""
        }
        let headings = LoomSpokenHeadings.find(for: controls, isText: { if case .text = items[$0] { return true } else { return false } }, label: label, text: {
            if case let .text(title) = items[$0] { return title }
            return nil
        })
        return headings.map { "\($0.control) \($0.heading)" }
    }

    func testControlsWithTheSameNameAreReadWithTheTextBeforeThem() {
        XCTAssertEqual(read([.text("Sound"), .control("Edit"), .text("Photos"), .control("Edit"), .text("Finish"), .control("Done")]), ["1 Sound", "3 Photos"])
        XCTAssertEqual(read([.text("Sound"), .control("Edit"), .other, .control("Edit")]), ["1 Sound"])
    }

    func testOnlyTheTextDirectlyBeforeAControlIsItsHeading() {
        XCTAssertEqual(read([.text("Sound"), .control("Edit"), .control("Edit"), .control("Edit")]), ["1 Sound"])
        XCTAssertEqual(read([.control("Edit"), .text("Sound"), .other, .control("Edit")]), [])
    }

    func testAHeadingInCapitalsIsReadAsWords() {
        XCTAssertEqual(read([.text("SOUND AND HAPTICS"), .control("Edit"), .text("macOS 15"), .control("Edit"), .text("2"), .control("Edit")]), ["1 Sound And Haptics", "3 macOS 15", "5 2"])
    }

    func testControlsAndTextsWithoutWordsAreLeftOut() {
        XCTAssertEqual(read([.text("Sound"), .control(""), .text("Photos"), .control("")]), [])
        XCTAssertEqual(read([.text(""), .control("Edit"), .text(nil), .control("Edit"), .text("Photos"), .control("Edit")]), ["5 Photos"])
    }

    func testNamesAreReadOnlyWhenAHeadingIsPossible() {
        var asked: [Int] = []
        XCTAssertEqual(read([]) { asked.append($0) }, [])
        XCTAssertEqual(read([.text("Sound"), .control("Edit")]) { asked.append($0) }, [])
        XCTAssertEqual(read([.control("Edit"), .control("Edit"), .other, .control("Edit")]) { asked.append($0) }, [])
        XCTAssertEqual(asked, [])
        XCTAssertEqual(read([.control("Done"), .text("Sound"), .control("Edit")]) { asked.append($0) }, [])
        XCTAssertEqual(asked, [0, 2])
    }
}
