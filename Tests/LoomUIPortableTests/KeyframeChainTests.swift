@testable import LoomUI
import XCTest

final class KeyframeChainTests: XCTestCase {
    private final class Layer {
        let name: String
        let parent: Layer?

        init(_ name: String, in parent: Layer? = nil) {
            self.name = name
            self.parent = parent
        }
    }

    private let list = Layer("list")
    private lazy var row = Layer("row", in: list)
    private lazy var stack = Layer("stack", in: row)
    private lazy var bubble = Layer("bubble", in: stack)
    private lazy var image = Layer("image", in: bubble)

    private func chain(_ moving: Set<String>, from layer: Layer? = nil, to stop: Layer? = nil, row: Layer? = nil) -> [String?] {
        let chain = LoomKeyframeChain(from: layer ?? image, to: stop ?? list, row: row, parent: { $0.parent }) { moving.contains($0.name) ? $0 : nil }
        return [chain.bubble?.name, chain.row?.name]
    }

    func testTheNearestTrackMovesTheBubbleAndTheFarthestItsRow() {
        XCTAssertEqual(chain(["bubble", "row"]), ["bubble", "row"])
        XCTAssertEqual(chain(["image", "bubble", "stack", "row"]), ["image", "row"])
        XCTAssertEqual(chain(["bubble", "stack"]), ["bubble", "stack"])
    }

    func testASingleTrackIsNotCountedTwice() {
        for name in ["image", "bubble", "stack", "row"] { XCTAssertEqual(chain([name]), [name, nil]) }
        XCTAssertEqual(chain([]), [nil, nil])
    }

    func testTracksOutsideTheScrollViewDoNotCount() {
        XCTAssertEqual(chain(["list"]), [nil, nil])
        XCTAssertEqual(chain(["bubble", "row"], to: row), ["bubble", nil])
        XCTAssertEqual(chain(["bubble", "row"], to: Layer("elsewhere")), ["bubble", "row"])
    }

    func testAPresentedRowEndsTheChain() {
        XCTAssertEqual(chain(["bubble", "stack", "row"], row: stack), ["bubble", "stack"])
        XCTAssertEqual(chain(["row"], row: stack), [nil, nil])
        XCTAssertEqual(chain(["bubble", "stack"], row: row), ["bubble", nil])
    }

    func testAPresentedRowIsNotItsOwnBubble() {
        XCTAssertEqual(chain(["row"], row: row), [nil, "row"])
        XCTAssertEqual(chain(["image"], row: image), [nil, "image"])
    }
}
