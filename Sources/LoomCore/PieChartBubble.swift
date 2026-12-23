import Foundation
import LoomGeometry

public struct PieChartBubble: Equatable {
    public static let cornerRadius: CGFloat = 10
    public static let tint = ColorRef.alpha(.token("card"), 0.8)
    private static let padding = CGSize(width: 16, height: 10)
    private static let bleed = CGSize(width: 10, height: 5)

    public let size: CGSize
    public let textPosition: CGPoint

    public init(label: CGSize) {
        size = CGSize(width: label.width + Self.padding.width, height: label.height + Self.padding.height)
        textPosition = CGPoint(x: ((size.width - label.width) / 2).rounded(), y: ((size.height - label.height) / 2).rounded())
    }

    public var materialSize: CGSize { CGSize(width: size.width + Self.bleed.width * 2, height: size.height + Self.bleed.height * 2) }
    public var materialOrigin: CGPoint { CGPoint(x: -Self.bleed.width, y: -Self.bleed.height) }

    public static func label(width: CGFloat, lineHeight: CGFloat) -> CGSize {
        CGSize(width: ceil(width), height: lineHeight + LoomTextBaseline.spacing(lineHeight: lineHeight))
    }

    public func frame(centeredAt center: CGPoint) -> CGRect {
        CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }
}
