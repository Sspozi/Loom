import Foundation
import LoomCore
import XCTest
@testable import LoomDesktop

final class ParagraphCacheTests: XCTestCase {
    private struct Probe {
        var cache: HostTextShaper.ParagraphCache
        private(set) var calls = 0

        init(byteLimit: Int) {
            cache = HostTextShaper.ParagraphCache(byteLimit: byteLimit)
        }

        @discardableResult
        mutating func lookup(_ text: String, face: Int = 0, remember: Bool = true, clusters: [LoomGlyphCluster] = []) -> [LoomGlyphCluster] {
            let key = HostTextShaper.Paragraph(text: text, face: face, kern: 0)
            var misses = 0
            let result = cache.clusters(for: key, remember: remember) {
                misses += 1
                return clusters
            }
            calls += misses
            return result
        }
    }

    func testEditingALongParagraphEvictsOldVersionsBeforeTheCountLimit() {
        prepareDesktopText()
        let shaper = HostTextShaper()
        let style = shaper.style(Face(family: Palette.system, size: 14, weight: 400))
        let original = String(repeating: "x", count: 1536)
        let first = shaper.clusters(of: original, style: style)
        XCTAssertFalse(first.isEmpty)
        var text = original
        for _ in 0 ..< 256 {
            text.append("x")
            _ = shaper.clusters(of: text, style: style)
        }
        XCTAssertFalse(shaper.paragraphs.known.keys.contains { $0.text == original })
        XCTAssertFalse(shaper.paragraphs.kept.keys.contains { $0.text == original })
        XCTAssertTrue(shaper.paragraphs.known.keys.contains { $0.text == text })
        XCTAssertEqual(shaper.clusters(of: original, style: style), first)
    }

    func testEntriesThatExactlyFillTheBudgetStayTogether() {
        let clusters = [LoomGlyphCluster(range: NSRange(location: 0, length: 1), advance: 10)]
        let byteLimit = "ab".utf8.count + 2 * MemoryLayout<LoomGlyphCluster>.stride
        var probe = Probe(byteLimit: byteLimit)

        probe.lookup("a", clusters: clusters)
        probe.lookup("b", clusters: clusters)
        XCTAssertEqual(probe.lookup("a", remember: false), clusters)
        XCTAssertEqual(probe.calls, 2)

        probe.lookup("c", clusters: clusters)
        XCTAssertEqual(probe.lookup("a", remember: false), clusters)
        XCTAssertEqual(probe.lookup("b", remember: false), clusters)
        XCTAssertEqual(probe.calls, 3)
    }

    func testBudgetCountsUTF8BytesAndEveryCluster() {
        let text = "яa"
        let clusters = [LoomGlyphCluster(range: NSRange(location: 0, length: 1), advance: 10),
                        LoomGlyphCluster(range: NSRange(location: 1, length: 1), advance: 10)]
        let byteCount = text.utf8.count + clusters.count * MemoryLayout<LoomGlyphCluster>.stride
        var atLimit = Probe(byteLimit: byteCount)
        var belowLimit = Probe(byteLimit: byteCount - 1)

        for _ in 0..<2 {
            XCTAssertEqual(atLimit.lookup(text, clusters: clusters), clusters)
            XCTAssertEqual(belowLimit.lookup(text, clusters: clusters), clusters)
        }
        XCTAssertEqual(atLimit.calls, 1)
        XCTAssertEqual(belowLimit.calls, 2)
    }

    func testAHitPromotesAnEntryBeforeTheNextRotation() {
        var probe = Probe(byteLimit: "ab".utf8.count)
        for text in ["a", "b", "c"] { probe.lookup(text) }
        probe.lookup("a")
        XCTAssertEqual(probe.calls, 3)

        probe.lookup("d")
        probe.lookup("a", remember: false)
        XCTAssertEqual(probe.calls, 4)
        probe.lookup("b", remember: false)
        XCTAssertEqual(probe.calls, 5)
    }

    func testPromotionCanRotateTheCacheWithoutReshaping() {
        var probe = Probe(byteLimit: 2)
        probe.lookup("ab")
        probe.lookup("c")
        probe.lookup("ab")
        probe.lookup("c", remember: false)
        XCTAssertEqual(probe.calls, 2)
        XCTAssertEqual(probe.cache.known.keys.map(\.text), ["ab"])
        XCTAssertEqual(probe.cache.kept.keys.map(\.text), ["c"])
    }

    func testSplitLinesKeepTheOriginalUTF16OffsetsAndCRLFPairs() {
        prepareDesktopText()
        let shaper = HostTextShaper()
        let style = shaper.style(Face(family: Palette.system, size: 14, weight: 400))
        _ = shaper.clusters(of: "a\r\nb", style: style)
        XCTAssertEqual(shaper.paragraphs.known.keys.map(\.text), ["a\r\nb"])
        let space = shaper.clusters(of: " ", style: style).first?.advance ?? 0
        for text in ["", "\n", "\n\n", "a\n", "\nb", "a\r\nb", "א\r\n\n🙂\n", "e\u{301}\n👩🏽‍💻\n\n漢字", "\r\n\r\n"] {
            var expected: [LoomGlyphCluster] = []
            var offset = 0
            for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if index > 0 {
                    expected.append(LoomGlyphCluster(range: NSRange(location: offset, length: 1), advance: space))
                    offset += 1
                }
                for cluster in shaper.clusters(of: String(line), style: style) {
                    expected.append(LoomGlyphCluster(range: NSRange(location: offset + cluster.range.location, length: cluster.range.length),
                                                     advance: cluster.advance, rightToLeft: cluster.rightToLeft))
                }
                offset += line.utf16.count
            }
            XCTAssertEqual(shaper.clusters(of: text, style: style), expected, text.debugDescription)
            XCTAssertEqual(shaper.withoutRemembering { shaper.clusters(of: text, style: style) }, expected, text.debugDescription)
        }
    }

    func testAnOversizedEntryLeavesBothGenerationsIntact() {
        var probe = Probe(byteLimit: "a".utf8.count)
        probe.lookup("a")
        probe.lookup("b")

        probe.lookup("ab")
        probe.lookup("ab")
        XCTAssertEqual(probe.calls, 4)
        probe.lookup("a", remember: false)
        probe.lookup("b", remember: false)
        XCTAssertEqual(probe.calls, 4)
    }

    func testReadingWithoutRememberingSkipsInsertionAndPromotion() {
        var probe = Probe(byteLimit: "a".utf8.count)
        probe.lookup("a")
        probe.lookup("b")
        probe.lookup("a", remember: false)
        XCTAssertEqual(probe.calls, 2)

        probe.lookup("c", remember: false)
        probe.lookup("c", remember: false)
        XCTAssertEqual(probe.calls, 4)

        probe.lookup("c")
        XCTAssertEqual(probe.calls, 5)
        probe.lookup("a", remember: false)
        XCTAssertEqual(probe.calls, 6)
    }

    func testShortEntriesStillRotateAtTheCountLimit() {
        let capacity = HostTextShaper.capacity
        var probe = Probe(byteLimit: "a".utf8.count * (capacity * 2 + 1))
        for face in 0..<capacity { probe.lookup("a", face: face) }
        probe.lookup("a", remember: false)
        XCTAssertEqual(probe.calls, capacity)

        for face in capacity..<(capacity * 2) { probe.lookup("a", face: face) }
        probe.lookup("a", remember: false)
        XCTAssertEqual(probe.calls, capacity * 2)

        probe.lookup("a", face: capacity * 2)
        probe.lookup("a", remember: false)
        XCTAssertEqual(probe.calls, capacity * 2 + 2)
    }
}
