@testable import LoomCore
@testable import LoomUI
import XCTest

private final class PartsLayer: LoomSampledLayer {
    var frame = CGRect.zero
    var bounds = CGRect.zero
    var isHidden = false
    var opacity: Float = 1
    var contents: Any?

    func removeFromSuperlayer() {}
    func setTranslation(_ value: Double, vertical: Bool) {}
}

final class SampledPartsTests: XCTestCase {
    private typealias Parts = LoomSampledParts<PartsLayer>

    private func keyframes(_ change: (inout LoomKeyframes) -> Void = { _ in }) -> LoomKeyframes {
        var k = LoomKeyframes(values: ["y": [0, 1, 2], "rotation": [0, 1, 2]], times: [0, 0.4, 0.8], duration: 1)
        k.sampled = true
        k.lists["text"] = [.string("a"), .string("b"), .string("a")]
        change(&k)
        return k
    }

    private func copies(_ spacing: [Double] = [1, 2, 3]) -> LoomKeyframeCopies {
        LoomKeyframeCopies(count: 3, spacing: spacing, counts: spacing.map { _ in 3 }, alpha: spacing.map { _ in 1 }, weights: [[], [], [], [1, 1, 1]], color: .string("accent"))
    }

    func testTheRestKeepsWhatIsNotSampled() {
        var parts = Parts(keyframes(), mirrored: false)
        XCTAssertFalse(parts.isEmpty)
        XCTAssertEqual(parts.rest.values, ["rotation": [0, 1, 2]])
        XCTAssertNotNil(parts.rest.lists["text"], "a text that cannot be sampled plays as a layer animation")
        parts.takeText(["A", "B", "A"])
        XCTAssertNil(parts.rest.lists["text"])
        XCTAssertFalse(parts.rest.sampled)
    }

    func testATimelineWithoutValuesOrPicturesIsLeftAlone() {
        var parts = Parts(keyframes { $0.values["y"] = nil }, mirrored: false)
        XCTAssertTrue(parts.isEmpty)
        parts.takeText([])
        XCTAssertTrue(parts.isEmpty)
        parts.takeText(["A"])
        XCTAssertFalse(parts.isEmpty)
    }

    func testATrackStartsAfterItsDelayWithinTheLimits() {
        let k = keyframes { ($0.since, $0.delay, $0.duration, $0.repeatCount) = (7, 4, 60, 5) }
        var parts = Parts(k, mirrored: false)
        parts.takeText(["A", "B", "A"])
        let layer = PartsLayer(), element = Element(node: 0, kind: .text, scope: .empty)
        let track = parts.track(on: layer, of: element, longest: 10, most: 2) { ($0 ?? 0) + 100 }
        XCTAssertTrue(track.layer === layer)
        XCTAssertEqual(track.frameKeys, [0, 0.4, 0.8, 1])
        XCTAssertEqual(track.channels.map(\.name), ["y"])
        XCTAssertEqual(track.time.duration, 10)
        XCTAssertEqual(track.time.progress(at: 116) ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertNotNil(track.time.progress(at: 130.9))
        XCTAssertNil(track.time.progress(at: 131.1), "two runs of 10 seconds from 107 + 4")
        XCTAssertEqual(parts.track(on: layer, of: element, longest: 10, most: 2) { $0 == nil ? 0 : 200 }.time.progress(at: 209) ?? -1, 0.5, accuracy: 1e-9)
    }

    func testOnlyASingleRunTakesTheClockAbove() {
        let above = Element(node: 0, kind: .zstack, scope: .empty), element = Element(node: 1, kind: .text, scope: .empty)
        element.parent = above
        above.storedStyle.keyframes = keyframes { $0.timeline = LoomKeyframeTimeline(since: 0, from: 0, to: 1, duration: 1, curve: .named("linear")) }
        func clock(_ k: LoomKeyframes) -> Element? { Parts(k, mirrored: false).track(on: PartsLayer(), of: element, longest: 10, most: 10) { _ in 0 }.clock }
        XCTAssertTrue(clock(keyframes()) === above)
        XCTAssertNil(clock(keyframes { $0.repeatCount = 2 }))
    }

    func testCopiesNeedPicturesAndAVerticalTrackOfTheSameLength() throws {
        var asked: [Value] = []
        func made(_ k: LoomKeyframes, text: Bool = true, pictures: [Any]? = ["c"]) -> (frames: [Any], offsets: [LoomSampledKeyframeTrack<PartsLayer>.Channel], fades: [LoomSampledKeyframeTrack<PartsLayer>.Channel])? {
            var parts = Parts(k, mirrored: false)
            if text { parts.takeText(["A", "B", "A"]) }
            return parts.copies { asked.append($0); return pictures }
        }
        let k = keyframes { $0.copies = copies() }
        XCTAssertNil(made(keyframes()))
        XCTAssertNil(made(k, text: false))
        XCTAssertNil(made(keyframes { $0.copies = copies([1, 2]) }))
        XCTAssertNil(made(keyframes { ($0.copies, $0.values["y"], $0.values["x"]) = (copies(), nil, [0, 1, 2]) }))
        XCTAssertTrue(asked.isEmpty, "nothing is drawn for copies that cannot be shown")
        XCTAssertNil(made(k, pictures: nil))
        let shown = try XCTUnwrap(made(k))
        XCTAssertEqual(asked, [.string("accent"), .string("accent")])
        XCTAssertEqual(shown.frames as? [String], ["c"])
        XCTAssertEqual([shown.offsets.count, shown.fades.count], [2, 2])
    }

    func testEveryTextIsDrawnOnceAndEqualTextsShareThePicture() {
        final class Picture {}
        var drawn: [String] = []
        let pictures = LoomKeyframes.pictures(of: [.string("a"), .string("b"), .string("a"), .null, .int(7), .string("b")]) { text -> Picture? in
            drawn.append(text)
            return text == "b" ? nil : Picture()
        }
        XCTAssertEqual(drawn, ["a", "b", ""])
        XCTAssertEqual(pictures.count, 6)
        XCTAssertTrue((pictures[0] as AnyObject) === (pictures[2] as AnyObject))
        XCTAssertTrue(pictures[1] is NSNull && pictures[5] is NSNull)
        XCTAssertTrue((pictures[3] as AnyObject) === (pictures[4] as AnyObject))
    }
}
