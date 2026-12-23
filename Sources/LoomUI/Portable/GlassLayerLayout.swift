import Foundation

struct LoomGlassLayerLayout {
    struct Update {
        let frame: CGRect
        let radius: CGFloat
        let animationStartRadius: CGFloat?
        let backdrop: Backdrop?
    }

    struct Backdrop {
        private typealias Metrics = (bleed: CGFloat, refraction: CGFloat, refractionHeight: CGFloat)
        private let values: Metrics
        private let previous: Metrics?

        init(size: CGSize, animationStartSize: CGSize?) {
            values = LoomGlassMetrics.metrics(size)
            previous = animationStartSize.map(LoomGlassMetrics.metrics)
        }

        func forEachParameter(_ visit: (_ name: String, _ value: CGFloat, _ animationStart: CGFloat?) -> Void) {
            func parameter(_ name: String, _ value: CGFloat, _ oldValue: CGFloat?) {
                visit(name, value, oldValue == value ? nil : oldValue)
            }
            parameter("inputBleedAmount", values.bleed, previous?.bleed)
            parameter("inputBleedHeight", values.bleed, previous?.bleed)
            parameter("inputInnerRefractionAmount", values.refraction, previous?.refraction)
            parameter("inputInnerRefractionHeight", values.refractionHeight, previous?.refractionHeight)
        }
    }

    private var size = CGSize.zero
    private var radius: CGFloat = -1

    mutating func update(size: CGSize, radius: CGFloat, animated: Bool, includesBackdrop: Bool) -> Update? {
        let radius = max(0, min(radius, min(size.width, size.height) / 2))
        guard size != self.size || radius != self.radius else { return nil }
        let animate = animated && self.size != .zero
        let startRadius = animate ? self.radius : nil
        let backdrop = includesBackdrop ? Backdrop(size: size, animationStartSize: animate ? self.size : nil) : nil
        self.size = size
        self.radius = radius
        return Update(frame: CGRect(origin: .zero, size: size), radius: radius, animationStartRadius: startRadius, backdrop: backdrop)
    }
}
