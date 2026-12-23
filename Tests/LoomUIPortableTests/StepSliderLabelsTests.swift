import LoomCore
import XCTest
@testable import LoomUI

final class StepSliderLabelsTests: XCTestCase {
    private let geometry = LoomStepSliderGeometry(size: CGSize(width: 400, height: 70), count: 4, insets: Insets(top: 12, leading: 14, bottom: 12, trailing: 14), titled: true, markerWidths: [], scale: 1)

    private func options(_ images: [String]) -> [LoomStepOption] {
        images.map { LoomStepOption(title: "Step", image: $0, label: "Step") }
    }

    func testOneTitleIsACaptionAndMoreTitlesNeedAStepEach() {
        XCTAssertEqual(LoomStepSliderLabels(titles: 1, options: options(["", "", ""])).titles, .caption)
        XCTAssertEqual(LoomStepSliderLabels(titles: 1, options: options(["sun"])).titles, .caption)
        XCTAssertEqual(LoomStepSliderLabels(titles: 3, options: options(["", "", ""])).titles, .steps)
        XCTAssertEqual(LoomStepSliderLabels(titles: 2, options: options(["", "", ""])).titles, .none)
        XCTAssertEqual(LoomStepSliderLabels(titles: 0, options: options(["", ""])).titles, .none)
    }

    func testPicturesAreOnlyDrawnNextToStepTitles() {
        XCTAssertEqual(LoomStepSliderLabels(titles: 4, options: options(["", "sun", "", "moon"])).pictures, ["sun", "moon"])
        XCTAssertEqual(LoomStepSliderLabels(titles: 1, options: options(["sun"])).pictures, [])
        XCTAssertEqual(LoomStepSliderLabels(titles: 2, options: options(["", "sun", ""])).pictures, [])
    }

    func testACaptionIsCenteredAndHasNoPicture() {
        let size = CGSize(width: 81, height: 14)
        let placed = LoomStepSliderLabels(titles: 1, options: options(["", "", "", ""])).frames(in: geometry, titles: [size], pictures: [])
        XCTAssertEqual(placed.titles, [CGRect(x: 160, y: 12, width: 81, height: 14)])
        XCTAssertEqual(placed.pictures, [])
    }

    func testEachPictureStaysWithItsStep() {
        let labels = LoomStepSliderLabels(titles: 4, options: options(["", "sun", "", "moon"]))
        let title = CGSize(width: 30, height: 14), sun = CGSize(width: 16, height: 16), moon = CGSize(width: 12, height: 12)
        let placed = labels.frames(in: geometry, titles: Array(repeating: title, count: 4), pictures: [sun, moon])
        XCTAssertEqual(placed.titles.count, 4)
        XCTAssertEqual(placed.pictures.map(\.size), [sun, moon])
        XCTAssertEqual(placed.titles[0], geometry.titleRects(0, title: title, image: nil).title)
        XCTAssertEqual(placed.titles[1], geometry.titleRects(1, title: title, image: sun).title)
        XCTAssertEqual(placed.pictures[0], geometry.titleRects(1, title: title, image: sun).image)
        XCTAssertEqual(placed.pictures[1], geometry.titleRects(3, title: title, image: moon).image)
        XCTAssertLessThan(placed.pictures[0].minX, placed.titles[1].minX)
    }

    func testAMissingPictureTakesNoRoomButKeepsItsLayer() {
        let labels = LoomStepSliderLabels(titles: 4, options: options(["sun", "", "", ""]))
        let title = CGSize(width: 30, height: 14)
        let placed = labels.frames(in: geometry, titles: Array(repeating: title, count: 4), pictures: [nil])
        XCTAssertEqual(placed.pictures.map(\.size), [.zero])
        XCTAssertEqual(placed.titles[0], geometry.titleRects(0, title: title, image: .zero).title)
    }

    func testLabelsAreDrawnAgainOnlyWhenTheyLookDifferent() {
        var ink = LoomStepSliderInk<String>()
        XCTAssertTrue(ink.changes(texts: [], images: [], colors: ["text", "gray"], scale: 2))
        XCTAssertFalse(ink.changes(texts: [], images: [], colors: ["text", "gray"], scale: 2))
        XCTAssertTrue(ink.changes(texts: [1, 2], images: [], colors: ["text", "gray"], scale: 2))
        XCTAssertTrue(ink.changes(texts: [1, 2], images: ["sun"], colors: ["text", "gray"], scale: 2))
        XCTAssertTrue(ink.changes(texts: [1, 2], images: ["sun"], colors: ["text", "blue"], scale: 2))
        XCTAssertTrue(ink.changes(texts: [1, 2], images: ["sun"], colors: ["text", "blue"], scale: 1))
        XCTAssertFalse(ink.changes(texts: [1, 2], images: ["sun"], colors: ["text", "blue"], scale: 1))
    }

    func testTheLensLiftsFromTheOldPlaceAndLandsOnTheThumb() {
        var state = LoomStepSliderState()
        _ = state.show(1, count: 4, changed: false, at: 0)
        let rest = state.lensPose(in: geometry, from: nil)
        XCTAssertEqual(rest, LoomStepSliderLensPose(start: geometry.thumbRect(at: 1), frame: geometry.thumbRect(at: 1), isLifted: false))
        XCTAssertEqual(rest.progress, 0)
        XCTAssertEqual(rest.thumbOpacity(covered: true), 1)

        let from = geometry.thumbRect(at: 1)
        XCTAssertEqual(state.press(at: CGPoint(x: geometry.center(3), y: 47), in: geometry, lifts: true, reduceMotion: false, time: 1), 1)
        let lifted = state.lensPose(in: geometry, from: from)
        XCTAssertEqual(lifted.start, from)
        XCTAssertEqual(lifted.frame, geometry.liftedRect(around: geometry.thumbRect(at: 3)))
        XCTAssertEqual(lifted.progress, 1)
        XCTAssertEqual(lifted.thumbOpacity(covered: true), 0)
        XCTAssertEqual(lifted.thumbOpacity(covered: false), 1)
    }
}
