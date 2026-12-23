@testable import LoomUI
import XCTest

final class ThemeScheduleTests: XCTestCase {
    private var schedule = LoomThemeSchedule<String>()

    private func moment(force: Bool = false, defersHidden: Bool = false, replacing: Bool = false, offScreen: Bool = false) -> LoomThemeMoment {
        LoomThemeMoment(force: force, defersHidden: defersHidden, replacingAppearance: replacing, offScreen: offScreen)
    }

    private func add(_ theme: String, force: Bool = false, rebuilds: Bool = false, at moment: LoomThemeMoment) -> String {
        switch schedule.add(LoomThemeRequest(theme, force: force, rebuilds: rebuilds), at: moment) {
        case .none: return "nothing"
        case let .apply(request): return "apply " + text(request)
        case .waitForAppearance: return "wait for the appearance"
        case .waitForTurn: return "wait for the turn"
        }
    }

    private func text(_ request: LoomThemeRequest<String>?) -> String {
        guard let request else { return "nothing" }
        return request.theme + (request.force ? " forced" : "") + (request.rebuilds ? " rebuilt" : "")
    }

    func testOnlyUnforcedThemesWaitForTheEndOfAnAppearanceChange() {
        for offScreen in [false, true] {
            XCTAssertEqual(moment(replacing: true, offScreen: offScreen), .afterAppearance)
            XCTAssertEqual(moment(force: true, replacing: true, offScreen: offScreen), .now)
        }
        XCTAssertEqual(moment(force: true, defersHidden: true, replacing: true), .now)
        XCTAssertEqual(moment(force: true, defersHidden: true, replacing: true, offScreen: true), .nextTurn)
    }

    func testThemesOfAViewOffScreenWaitForTheNextTurn() {
        XCTAssertEqual(moment(offScreen: true), .nextTurn)
        XCTAssertEqual(moment(force: true, offScreen: true), .now)
        XCTAssertEqual(moment(force: true, defersHidden: true, offScreen: true), .nextTurn)
        for force in [false, true] {
            for defersHidden in [false, true] { XCTAssertEqual(moment(force: force, defersHidden: defersHidden), .now) }
        }
    }

    func testTheViewIsAskedOnlyWhenItsAnswerCounts() {
        func questions(force: Bool, defersHidden: Bool = false, replacing: Bool) -> [String] {
            var asked: [String] = []
            func answer(_ question: String, _ answer: Bool) -> Bool {
                asked.append(question)
                return answer
            }
            _ = LoomThemeMoment(force: force, defersHidden: defersHidden, replacingAppearance: answer("appearance", replacing), offScreen: answer("screen", true))
            return asked
        }
        XCTAssertEqual(questions(force: false, replacing: true), ["appearance"])
        XCTAssertEqual(questions(force: false, replacing: false), ["appearance", "screen"])
        XCTAssertEqual(questions(force: true, replacing: true), [])
        XCTAssertEqual(questions(force: true, defersHidden: true, replacing: true), ["screen"])
    }

    func testAThemeOnScreenIsAppliedAtOnce() {
        XCTAssertEqual(add("dark", at: .now), "apply dark")
        XCTAssertEqual(add("dark", force: true, at: .now), "apply dark forced")
        XCTAssertEqual(add("dark", force: true, rebuilds: true, at: .now), "apply dark forced rebuilt")
        XCTAssertNil(schedule.waiting)
    }

    func testABurstOfHiddenThemesTakesOneTurnAndAppliesTheLastOne() {
        XCTAssertEqual(add("dark", at: .nextTurn), "wait for the turn")
        XCTAssertEqual(add("light", force: true, at: .nextTurn), "nothing")
        XCTAssertEqual(add("night", at: .nextTurn), "nothing")
        XCTAssertEqual(text(schedule.waiting), "night forced")
        schedule.beginTurn()
        XCTAssertEqual(text(schedule.take()), "night forced")
        XCTAssertNil(schedule.take())
        XCTAssertEqual(add("light", at: .nextTurn), "wait for the turn")
        XCTAssertEqual(text(schedule.take()), "light")
    }

    func testAThemeAppliedAtOnceReplacesTheWaitingOneAndKeepsItsForce() {
        XCTAssertEqual(add("dark", force: true, rebuilds: true, at: .nextTurn), "wait for the turn")
        XCTAssertEqual(add("light", at: .now), "apply light forced rebuilt")
        XCTAssertNil(schedule.waiting)
        XCTAssertEqual(add("light", at: .now), "apply light")
    }

    func testAThemeTakenEarlyLeavesItsTurnToTheNextOne() {
        XCTAssertEqual(add("dark", at: .nextTurn), "wait for the turn")
        XCTAssertEqual(text(schedule.take()), "dark")
        XCTAssertEqual(add("light", at: .nextTurn), "nothing")
        schedule.beginTurn()
        XCTAssertEqual(text(schedule.take()), "light")
    }

    func testThemesSetDuringAnAppearanceChangeWaitForItsEndOnce() {
        XCTAssertEqual(add("dark", at: .afterAppearance), "wait for the appearance")
        XCTAssertEqual(add("light", at: .afterAppearance), "nothing")
        XCTAssertEqual(text(schedule.take()), "light")
        XCTAssertEqual(add("dark", at: .afterAppearance), "wait for the appearance")
    }

    func testAHiddenThemeIsNotLeftBehindByAnAppearanceChange() {
        XCTAssertEqual(add("dark", force: true, at: .nextTurn), "wait for the turn")
        XCTAssertEqual(add("light", at: .afterAppearance), "wait for the appearance")
        XCTAssertEqual(text(schedule.take()), "light forced")
    }

    func testAPresentationUpdateForcesItsLastTheme() {
        var update = LoomPresentationUpdate<String>()
        XCTAssertNil(update.request)
        update.add("dark", rebuilds: true)
        update.add("light", rebuilds: false)
        XCTAssertEqual(text(update.request), "light forced rebuilt")
        XCTAssertFalse(update.needsRender(waiting: nil, themeRendered: false))
    }

    func testAPresentationUpdateRendersUnlessItsThemeDoes() {
        var update = LoomPresentationUpdate<String>()
        update.render(force: false)
        XCTAssertFalse(update.force)
        update.render(force: true)
        update.render(force: false)
        XCTAssertTrue(update.force)
        XCTAssertTrue(update.needsRender(waiting: nil, themeRendered: false))
        XCTAssertTrue(update.needsRender(waiting: LoomThemeRequest("dark"), themeRendered: false))
        XCTAssertFalse(update.needsRender(waiting: LoomThemeRequest("dark", force: true), themeRendered: false))
        XCTAssertFalse(update.needsRender(waiting: nil, themeRendered: true))
    }
}
