import Foundation
import LoomGeometry

package struct LoomMagnifyModel {
    package struct Canvas: Equatable {
        package var size: CGSize
        package var scale: CGFloat

        package init(size: CGSize, scale: CGFloat) {
            self.size = size
            self.scale = scale
        }
    }

    package enum Wheel: Equatable {
        case ignore
        case zoom(CGFloat)
        case scroll(forwards: Bool, pans: Bool)
    }

    package enum PinchReport: Equatable {
        case none
        case cancelSize
        case schedule
    }

    package static let step: CGFloat = 0.5
    package static let reportDelay = 0.2
    package static let pinchSizeDelay = 0.3

    package var minimum: CGFloat = 1
    package var maximum: CGFloat = 8
    package private(set) var contentSize: CGSize
    package private(set) var magnify: CGFloat = 1
    private var layoutSize: CGSize?
    private var drag: (pointer: CGPoint, origin: CGPoint)?
    private var reportedMagnify: CGFloat = 1
    private var reportedSize: CGSize

    package init(contentSize: CGSize) {
        self.contentSize = contentSize
        reportedSize = contentSize
    }

    package func magnifiedSize(scale: CGFloat) -> CGSize {
        LoomMagnifyViewPlan.magnifiedSize(contentSize: contentSize, magnify: magnify, scale: scale)
    }

    package func centered(in canvas: Canvas) -> CGRect {
        LoomMagnifyViewPlan.focusedRect(container: canvas.size, content: magnifiedSize(scale: canvas.scale))
    }

    package func unmagnified(_ frame: CGRect) -> CGRect {
        LoomMagnifyViewPlan.contentFrame(frame: frame, magnify: magnify)
    }

    package mutating func resize(to next: CGSize) -> Bool {
        defer { contentSize = next }
        return LoomMagnifyViewPlan.shouldRefocus(previous: contentSize, next: next)
    }

    package mutating func reset() {
        magnify = 1
        reportedMagnify = 1
        reportedSize = contentSize
    }

    package mutating func layout(_ size: CGSize, content: CGSize) -> CGRect? {
        guard layoutSize != size else { return nil }
        layoutSize = size
        return content.centered(in: size)
    }

    package func smartStep(in canvas: Canvas) -> CGFloat {
        LoomMagnifyViewPlan.smartMagnifyDelta(container: canvas.size, magnified: magnifiedSize(scale: canvas.scale), currentMagnify: magnify)
    }

    package mutating func zoom(by delta: CGFloat, at location: CGPoint, from past: CGRect, in canvas: Canvas) -> CGRect? {
        let next = LoomMagnifyViewPlan.clampedMagnify(current: magnify, delta: delta, minMagnify: minimum, maxMagnify: maximum)
        guard next != magnify else { return nil }
        layoutSize = canvas.size
        magnify = next
        let size = magnifiedSize(scale: canvas.scale)
        return CGRect(origin: LoomMagnifyViewPlan.zoomedOrigin(location: location, past: past, container: canvas.size, nextSize: size, scale: canvas.scale), size: size)
    }

    private func panned(_ origin: CGPoint, to target: CGPoint, in canvas: Canvas) -> CGPoint {
        let size = magnifiedSize(scale: canvas.scale)
        let moved = LoomMagnifyViewPlan.clampedOrigin(target, container: canvas.size, content: size, scale: canvas.scale)
        return CGPoint(x: size.width > canvas.size.width ? moved.x : origin.x, y: size.height > canvas.size.height ? moved.y : origin.y)
    }

    package mutating func press(at pointer: CGPoint, content origin: CGPoint) { drag = (pointer, origin) }

    package mutating func release() { drag = nil }

    package func dragged(_ origin: CGPoint, to pointer: CGPoint, in canvas: Canvas) -> CGPoint {
        guard let drag else { return origin }
        return panned(origin, to: CGPoint(x: drag.origin.x + pointer.x - drag.pointer.x, y: drag.origin.y + pointer.y - drag.pointer.y), in: canvas)
    }

    package func wheel(_ event: LoomInputEvent) -> Wheel {
        if event.eventKind == .scroll, event.eventModifiers.contains(.command) {
            return event.eventMomentum.isEmpty ? .zoom(zoomStep(event)) : .ignore
        }
        return .scroll(forwards: magnify == minimum, pans: event.eventKind != .smartMagnify && event.eventKind != .magnify)
    }

    private func zoomStep(_ event: LoomInputEvent) -> CGFloat {
        LoomMagnifyViewPlan.snappedWheelMagnify(current: magnify, deltaY: event.scrollingDeltaY, inverted: event.isDirectionInvertedFromDevice,
                                                precise: event.hasPreciseScrollingDeltas) - magnify
    }

    package func scrolled(_ origin: CGPoint, by event: LoomInputEvent, in canvas: Canvas) -> CGPoint {
        let moved = panned(origin, to: CGPoint(x: origin.x + event.scrollingDeltaX, y: origin.y - event.scrollingDeltaY), in: canvas)
        return CGPoint(x: event.scrollingDeltaX != 0 ? moved.x : origin.x, y: event.scrollingDeltaY != 0 ? moved.y : origin.y)
    }

    package static func pinchReport(_ phase: LoomEventPhase) -> PinchReport {
        switch phase {
        case .ended, .cancelled: return .schedule
        case .began: return .cancelSize
        default: return .none
        }
    }

    package mutating func takeMagnify() -> CGFloat? {
        guard magnify != reportedMagnify else { return nil }
        reportedMagnify = magnify
        return magnify
    }

    package mutating func takeSize(_ size: CGSize) -> CGSize? {
        guard size != reportedSize else { return nil }
        reportedSize = size
        return size
    }
}
