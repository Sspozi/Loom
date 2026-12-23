import Foundation

public enum LoomWindowScalePlan {
    public static let defaultPercent = 100

    public static func clampedMinimum(minimum: CGSize, frame: CGSize, maximum: CGSize, available: CGSize) -> CGSize {
        func limit(_ value: CGFloat, _ extent: CGFloat, _ maxLimit: CGFloat, _ visible: CGFloat) -> CGFloat {
            min(value, extent, maxLimit, visible > 0 ? visible : value)
        }
        return CGSize(
            width: limit(minimum.width, frame.width, maximum.width, available.width),
            height: limit(minimum.height, frame.height, maximum.height, available.height)
        )
    }

    public static func shouldResizeSubviews(autoresizesSubviews: Bool, previous: CGSize, next: CGSize) -> Bool {
        autoresizesSubviews && previous != next
    }

    public static func resizeOldSize(frame: CGSize, previous: CGSize, next: CGSize) -> CGSize {
        CGSize(width: frame.width + previous.width - next.width, height: frame.height + previous.height - next.height)
    }
}
