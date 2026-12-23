import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class LazyTextFindTreeTests: XCTestCase {
    private var runtime: LoomRuntime!

    private func row(_ source: String) throws -> Element {
        runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        return runtime.root
    }

    private func supports(_ root: Element, images: Set<String> = [], hosted: Value? = nil) -> Bool {
        LoomLazyTextFindSupport.supports(root, hasImage: images.contains, isHostText: { $0 == hosted })
    }

    private func text(in root: Element) throws -> Element {
        var found = root.kind == .text ? root : nil
        root.forEachDescendant { if found == nil, $0.kind == .text { found = $0 } }
        return try XCTUnwrap(found)
    }

    func testARowIsReadOnlyWhenEveryViewInItCanBeRead() throws {
        XCTAssertTrue(supports(try row("HStack { Image(\"a\").frame(width: 20, height: 20)  VStack { Text(\"name\")  Text(\"message\") } }")))
        XCTAssertFalse(supports(try row("HStack { Image(\"a\")  VStack { Text(\"name\")  Text(\"message\") } }")), "nobody knows how large this image is")
        XCTAssertFalse(supports(try row("VStack { Text(\"name\")  HStack { Spinner() } }")))
        XCTAssertTrue(supports(try row("VStack { ScrollView(.horizontal) { Text(\"wide\") } }")))
    }

    func testAnEffectDeepInTheRowRulesItOut() throws {
        let root = try row("VStack { HStack { Text(\"name\") }.opacity(0.5) }"), label = try text(in: root)
        XCTAssertTrue(supports(root))
        label.updateStyle { $0.secretText = "x" }
        XCTAssertFalse(supports(root))
        label.updateStyle { $0.secretText = ""; $0.aboveNatives = true }
        XCTAssertFalse(supports(root))
        label.updateStyle { $0.aboveNatives = false }
        XCTAssertTrue(supports(root))
    }

    func testImagesInsideATextHaveToBeKnown() throws {
        let root = try row("VStack { Text(\"name\") }"), label = try text(in: root)
        label.updateStyle { $0.spans = [["text": "paid with "], ["text": "o", "image": "coin"], ["text": "*", "image": "star"]] }
        XCTAssertFalse(supports(root))
        XCTAssertFalse(supports(root, images: ["coin"]))
        XCTAssertTrue(supports(root, images: ["coin", "star"]))
        label.updateStyle { $0.spans = [["text": "paid"]] }
        XCTAssertTrue(supports(root))
    }

    func testTextThatTheAppDrawsIsLeftOut() throws {
        let root = try row("VStack { Text(\"name\") }"), label = try text(in: root), spans: Value = [["text": "formula"]]
        label.updateStyle { $0.spans = spans }
        XCTAssertTrue(supports(root))
        XCTAssertFalse(supports(root, hosted: spans))
    }

    func testAHugeRowIsNotRead() throws {
        func rows(_ count: Int) throws -> (root: Element, views: Int) {
            let root = try row("VStack { for n in range(\(count)) key n { Text(\"x\") } }")
            var views = 1
            root.forEachDescendant { _ in views += 1 }
            return (root, views)
        }
        let limit = LoomLazyTextFindSupport.maxSupportedNodes, few = try rows(1).views, each = try rows(2).views - few
        let fits = 1 + (limit - few) / each
        let last = try rows(fits), more = try rows(fits + 1)
        XCTAssertLessThanOrEqual(last.views, limit)
        XCTAssertGreaterThan(more.views, limit)
        XCTAssertTrue(supports(last.root))
        XCTAssertFalse(supports(more.root))
    }
}
