import LoomCoreAnimation
import LoomGeometry
import XCTest

final class GlassLensStackPolicyTests: XCTestCase {
    private typealias Stack = LoomGlassLensStackPolicy
    private typealias Plan = LoomGlassLensAnimationUpdatePlan

    func testFilterBindingsAndEffectDefaults() {
        let bindings = [Stack.backdrop, Stack.background, Stack.content, Stack.foreground]
        XCTAssertEqual(bindings.map { $0.field }, ["lensBackdropField", "lensBackgroundField", "lensContentField", "lensForegroundField"])
        XCTAssertEqual(Stack.highlightName, "lensHighlight")
        XCTAssertEqual(Stack.unlensedContentName, "lensUnlensedContent")
        XCTAssertEqual(Stack.contentFieldZPosition, -1)
        XCTAssertEqual(Stack.shadowOffset, CGSize(width: 0, height: 7))
        XCTAssertEqual(Stack.highlightInputs, ["inputColorMatrix", "inputClamp"])
        XCTAssertEqual(Stack.inputClamp, 1)
        XCTAssertEqual(Stack.displacementInputs, ["inputAmount", "inputSourceSublayerName"])
        XCTAssertEqual(Stack.initialAmount, 0)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: Stack.displacementDefaults), ["curvature": 1, "angle": 0, "maskOffset": 0])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: Stack.outputDefaults(renderOutset: 17)), ["minimum": -10000, "maximum": 17])
    }

    func testOrderedFilterAndFieldUpdates() {
        let layout = LoomGlassLensLayout(frame: LoomRect(x: 4, y: 6, width: 80, height: 38), progress: 0.25,
                                         canvasSize: LoomSize(width: 220, height: 170), scale: 2, renderOutset: 17)
        let updates = Stack.apply(layout: layout)
        XCTAssertEqual(updates.map { $0.target }, [.backdrop, .backdropField, .background, .background, .background,
                                                   .content, .contentField, .foreground, .foreground, .foreground])
        XCTAssertEqual(updates.map { $0.keyPath }, [
            "filters.lensBackdrop.inputAmount", "effect.height",
            "filters.lensBackground.inputInnerRefractionAmount", "filters.lensBackground.inputInnerRefractionHeight",
            "filters.lensBackground.inputShadowAmount", "filters.lensContent.inputAmount", "effect.height",
            "filters.lensForeground.inputAberrationAmount", "filters.lensForeground.inputAberrationOffset",
            "filters.lensForeground.inputEdgeStart"
        ])
        XCTAssertEqual(updates.map { $0.value }, [
            layout.backdropDisplacement, layout.backdropEffectHeight, layout.innerRefractionAmount,
            layout.innerRefractionHeight, layout.shadowAmount, layout.contentDisplacement, layout.contentEffectHeight,
            layout.aberrationAmount, layout.aberrationOffset, layout.edgeStart
        ])
    }

    func testOnlyImmediateClearsAnUnchangedValue() {
        func action(_ duration: TimeInterval?) -> Plan {
            Plan.update(current: NSNumber(value: 2), next: NSNumber(value: 2), duration: duration) {
                XCTFail("Unchanged values do not read presentation state")
                return nil
            }.action
        }
        XCTAssertEqual(action(nil), .clearAnimationAndStop)
        XCTAssertEqual(action(0), .noOp)
        XCTAssertEqual(action(0.5), .noOp)
    }

    func testRetargetDistinguishesActiveAnimationFromModelValue() {
        XCTAssertEqual(Plan.previous(hasExistingAnimation: true, presentation: 3, existingFromValue: 2, current: 1), 3)
        XCTAssertEqual(Plan.previous(hasExistingAnimation: true, presentation: nil, existingFromValue: 2, current: 1), 2)
        XCTAssertNil(Plan.previous(hasExistingAnimation: true, presentation: nil, existingFromValue: nil, current: 1))
        XCTAssertEqual(Plan.previous(hasExistingAnimation: false, presentation: 3, existingFromValue: 2, current: 1), 1)
        XCTAssertNil(Plan.previous(hasExistingAnimation: false, presentation: nil, existingFromValue: nil, current: Int?.none))
    }

    func testChangedValueNeedsTimeAndAStartingValueToAnimate() {
        XCTAssertEqual(Plan.duration(-1), 0)
        XCTAssertEqual(Plan.duration(0), 0)
        XCTAssertEqual(Plan.duration(0.25), 0.25)
        XCTAssertEqual(Plan.update(current: 1, next: 2, duration: nil) { 1 }.action, .setImmediateWithoutAnimation)
        XCTAssertEqual(Plan.update(current: 1, next: 2, duration: 0) { 1 }.action, .setImmediateWithoutAnimation)
        XCTAssertEqual(Plan.update(current: nil, next: 2, duration: 0.25) { nil }.action, .setImmediateWithoutAnimation)
        let plan = Plan.update(current: 1, next: 2, duration: 0.25) { 3 }
        XCTAssertEqual(plan.action, .animate(fromValuePresent: true))
        XCTAssertEqual(plan.previous as? Int, 3)
    }
}
