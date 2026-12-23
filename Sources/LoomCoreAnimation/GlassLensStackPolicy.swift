import Foundation

package enum LoomGlassLensStackPolicy {
    package struct Binding {
        package let name: String
        package let field: String

        fileprivate init(_ name: String) {
            self.name = name
            field = name + "Field"
        }

        fileprivate func path(_ input: String) -> String { "filters.\(name).\(input)" }
    }

    package static let backdrop = Binding("lensBackdrop")
    package static let background = Binding("lensBackground")
    package static let content = Binding("lensContent")
    package static let foreground = Binding("lensForeground")
    package static let highlightName = "lensHighlight"
    package static let unlensedContentName = "lensUnlensedContent"
    package static let contentFieldZPosition: CGFloat = -1
    package static let shadowOffset = CGSize(width: 0, height: 7)
    package static let backdropLayer = "CABackdropLayer"
    package static let fieldLayer = "CASDFLayer"
    package static let elementLayer = "CASDFElementLayer"
    package static let elementMode = "bounds"
    package static let elementOperation = "union"
    package static let displacementEffect = "CASDFGlassDisplacementEffect"
    package static let displacementDefaults = [("curvature", 1.0), ("angle", 0.0), ("maskOffset", 0.0)]
    package static let outputEffect = "CASDFOutputEffect"
    package static let highlightEffect = "CASDFKeyFillHighlightEffect"

    package static func outputDefaults(renderOutset: CGFloat) -> [(String, CGFloat)] {
        [("minimum", -10000), ("maximum", renderOutset)]
    }

    package static let backgroundFilter = "glassBackground"
    package static let foregroundFilter = "glassForeground"
    package static let highlightFilter = "vibrantColorMatrix"
    package static let highlightInputs: Set<String> = ["inputColorMatrix", "inputClamp"]
    package static let inputClamp = 1.0
    package static let displacementFilter = "displacementMap"
    package static let sourceInput = "inputSourceSublayerName"
    package static let amountInput = "inputAmount"
    package static let displacementInputs: Set<String> = [amountInput, sourceInput]
    package static let initialAmount = 0.0

    package enum Target {
        case backdrop, backdropField, background, content, contentField, foreground
    }

    private static let backdropAmount = backdrop.path(amountInput)
    private static let refractionAmount = background.path("inputInnerRefractionAmount")
    private static let refractionHeight = background.path("inputInnerRefractionHeight")
    private static let shadowAmount = background.path("inputShadowAmount")
    private static let contentAmount = content.path(amountInput)
    private static let aberrationAmount = foreground.path("inputAberrationAmount")
    private static let aberrationOffset = foreground.path("inputAberrationOffset")
    private static let edgeStart = foreground.path("inputEdgeStart")

    package static func apply(layout: LoomGlassLensLayout) -> [(target: Target, keyPath: String, value: CGFloat)] {
        [
            (.backdrop, backdropAmount, layout.backdropDisplacement),
            (.backdropField, "effect.height", layout.backdropEffectHeight),
            (.background, refractionAmount, layout.innerRefractionAmount),
            (.background, refractionHeight, layout.innerRefractionHeight),
            (.background, shadowAmount, layout.shadowAmount),
            (.content, contentAmount, layout.contentDisplacement),
            (.contentField, "effect.height", layout.contentEffectHeight),
            (.foreground, aberrationAmount, layout.aberrationAmount),
            (.foreground, aberrationOffset, layout.aberrationOffset),
            (.foreground, edgeStart, layout.edgeStart)
        ]
    }
}

package enum LoomGlassLensAnimationUpdatePlan: Equatable {
    case clearAnimationAndStop
    case noOp
    case setImmediateWithoutAnimation
    case animate(fromValuePresent: Bool)

    package static func duration(_ duration: TimeInterval) -> TimeInterval {
        max(0, duration)
    }

    package static func previous<Value>(hasExistingAnimation: Bool,
                                        presentation: @autoclosure () -> Value?,
                                        existingFromValue: @autoclosure () -> Value?,
                                        current: @autoclosure () -> Value?) -> Value? {
        hasExistingAnimation ? (presentation() ?? existingFromValue()) : current()
    }

    package static func update(current: Any?, next: Any, duration: TimeInterval?,
                               previous: () -> Any?) -> (action: Self, previous: Any?) {
        if let current = current as? NSObject, let next = next as? NSObject, current.isEqual(next) {
            return (duration == nil ? .clearAnimationAndStop : .noOp, nil)
        }
        let from = previous()
        guard let duration, duration > 0, let from else { return (.setImmediateWithoutAnimation, nil) }
        return (.animate(fromValuePresent: true), from)
    }
}
