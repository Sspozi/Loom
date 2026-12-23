import LoomCore
@testable import LoomUI
import XCTest

final class MediaScrollContainerPolicyTests: XCTestCase {
    private final class Scroll {}

    private enum RaisedEvent: Equatable {
        case checkLayer
        case place(String)
        case prune(live: Bool)
    }

    private func raisedEvents(scroll: Scroll?, liveScrolls: [Scroll?], attached: Bool) -> [RaisedEvent] {
        var events: [RaisedEvent] = []
        LoomMediaScrollContainerPolicy.syncRaised(
            scroll: scroll, liveScrolls: liveScrolls,
            attachedLayer: { item in
                XCTAssertTrue(item === scroll)
                events.append(.checkLayer)
                return attached ? "content" : nil
            },
            place: { item, content in
                XCTAssertTrue(item === scroll)
                events.append(.place(content))
            },
            prune: { events.append(.prune(live: $0)) }
        )
        return events
    }

    func testPlaneOrderAndAttachment() {
        typealias Policy = LoomMediaScrollContainerPolicy
        XCTAssertEqual(Policy.insertion(raisedAttached: true, overlayAttached: true), .belowRaised)
        XCTAssertEqual(Policy.insertion(raisedAttached: false, overlayAttached: true), .belowOverlay)
        XCTAssertEqual(Policy.insertion(raisedAttached: false, overlayAttached: false), .top)
        XCTAssertEqual(Policy.plane(raised: false, overlay: true, above: true), .overlay)
        XCTAssertEqual(Policy.raisedCeiling(in: [.media, .overlay, .above]), 1)
        XCTAssertEqual(Policy.raisedCeiling(in: [.above, .overlay]), 0)
        let frame = CGRect(x: 2, y: 4, width: 10, height: 20)
        XCTAssertNil(Policy.follow(contentOrigin: frame.origin, contentSize: frame.size, currentFrame: frame))
        XCTAssertEqual(Policy.follow(contentOrigin: frame.origin, contentSize: frame.size, currentFrame: .zero), frame)
        XCTAssertTrue(Policy.allowsRaisedHost(isVerticalScroll: true, attached: true, mediaFollowsScroll: false, hostedViewsFollowScroll: true))
        XCTAssertFalse(Policy.allowsRaisedHost(isVerticalScroll: true, attached: false, mediaFollowsScroll: true, hostedViewsFollowScroll: true))
    }

    func testRaisedContentWithoutALiveScrollOnlyPrunes() {
        let scroll = Scroll()
        XCTAssertEqual(raisedEvents(scroll: nil, liveScrolls: [nil, scroll], attached: true), [.prune(live: false)])
        XCTAssertEqual(raisedEvents(scroll: scroll, liveScrolls: [nil, Scroll()], attached: true), [.prune(live: false)])
    }

    func testARaisedViewWhoseLiveScrollIsDetachedStillCountsAsLive() {
        let scroll = Scroll()
        XCTAssertEqual(raisedEvents(scroll: scroll, liveScrolls: [scroll], attached: false), [.checkLayer, .prune(live: true)])
    }

    func testLiveAttachedRaisedContentIsPlacedBeforePruning() {
        let scroll = Scroll()
        XCTAssertEqual(raisedEvents(scroll: scroll, liveScrolls: [Scroll(), nil, scroll], attached: true),
                       [.checkLayer, .place("content"), .prune(live: true)])
    }
}
