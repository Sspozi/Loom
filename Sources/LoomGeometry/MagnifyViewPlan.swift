import Foundation

public enum LoomMagnifyViewPlan {
    public static func floorPixels(_ value: CGFloat, scale: CGFloat) -> CGFloat {
        let s = max(1, scale)
        return (value * s).rounded(.down) / s
    }

    public static func contentFrame(frame: CGRect, magnify: CGFloat) -> CGRect {
        CGRect(x: frame.minX / magnify, y: frame.minY / magnify, width: frame.width / magnify, height: frame.height / magnify)
    }

    public static func shouldRefocus(previous: CGSize, next: CGSize) -> Bool {
        abs(previous.width - next.width) > 1 || abs(previous.height - next.height) > 1
    }

    public static func magnifiedSize(contentSize: CGSize, magnify: CGFloat, scale: CGFloat) -> CGSize {
        CGSize(width: floorPixels(contentSize.width * magnify, scale: scale), height: floorPixels(contentSize.height * magnify, scale: scale))
    }

    public static func centeredOrigin(container: CGSize, content: CGSize) -> CGPoint {
        CGPoint(x: ((container.width - content.width) / 2).rounded(), y: ((container.height - content.height) / 2).rounded())
    }

    public static func focusedRect(container: CGSize, content: CGSize) -> CGRect {
        CGRect(origin: centeredOrigin(container: container, content: content), size: content)
    }

    public static func smartMagnifyDelta(container: CGSize, magnified: CGSize, currentMagnify: CGFloat) -> CGFloat {
        if currentMagnify > 1 { return 1 - currentMagnify }
        return min(max(floor(container.width / magnified.width), floor(container.height / magnified.height)), 2)
    }

    public static func clampedMagnify(current: CGFloat, delta: CGFloat, minMagnify: CGFloat, maxMagnify: CGFloat) -> CGFloat {
        min(max(minMagnify, current + delta), maxMagnify)
    }

    public static func clampedOrigin(_ point: CGPoint, container: CGSize, content: CGSize, scale: CGFloat, clampX: Bool = true, clampY: Bool = true) -> CGPoint {
        var result = point
        if clampX { result.x = floorPixels(max(min(0, result.x), result.x + (container.width - (result.x + content.width))), scale: scale) }
        if clampY { result.y = floorPixels(max(min(0, result.y), result.y + (container.height - (result.y + content.height))), scale: scale) }
        return result
    }

    public static func zoomedOrigin(location: CGPoint, past: CGRect, container: CGSize, nextSize: CGSize, scale: CGFloat) -> CGPoint {
        let focused = centeredOrigin(container: container, content: nextSize)
        guard past.contains(location) else { return focused }
        var point = past.origin
        if nextSize.width < container.width {
            point.x = focused.x
        } else {
            point.x -= (nextSize.width - past.width) * ((location.x - past.minX) / past.width)
            point = clampedOrigin(point, container: container, content: nextSize, scale: scale, clampX: true, clampY: false)
        }
        if nextSize.height < container.height {
            point.y = focused.y
        } else {
            point.y -= (nextSize.height - past.height) * ((location.y - past.minY) / past.height)
            point = clampedOrigin(point, container: container, content: nextSize, scale: scale, clampX: false, clampY: true)
        }
        return point
    }

    public static func snappedWheelMagnify(current: CGFloat, deltaY: CGFloat, inverted: Bool, precise: Bool) -> CGFloat {
        let delta = inverted ? -deltaY : deltaY
        let next = current * exp(delta * (precise ? 0.01 : 0.15))
        let reachesFitted = (current - 1) * (next - 1) < 0 || abs(next - 1) < min(0.01, abs(current - 1))
        return reachesFitted ? 1 : next
    }
}
