import Foundation
import LoomGeometry

enum LoomIconDisplayStep: Equatable {
    case keep, relabel, redraw(opaque: Bool)

    init(width: Int, height: Int, bitsPerComponent: Int, isRGB: Bool, matchesDisplay: Bool, isOpaque: Bool,
         isDeviceRGB: @autoclosure () -> Bool, displayIsSRGB: @autoclosure () -> Bool) {
        guard isRGB, !matchesDisplay, bitsPerComponent == 8, width > 0, height > 0 else {
            self = .keep
            return
        }
        self = isDeviceRGB() && displayIsSRGB() ? .relabel : .redraw(opaque: isOpaque)
    }
}

enum LoomIconImagePlan {
    static func acceptsVectorSize(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    static func shouldPrepare(scale: Int, rastered: Set<Int>) -> Bool {
        (scale == 1 || scale == 2) && !rastered.contains(scale)
    }

    static func matchingMaskIndex(pixelsWide: Int, pixelsHigh: Int, maskSizes: [(width: Int, height: Int)]) -> Int? {
        guard pixelsWide > 0 else { return nil }
        return maskSizes.firstIndex { $0.width == pixelsWide && $0.height == pixelsHigh }
    }

    static func bitmapBytes(bytesPerRow: Int, height: Int) -> Int {
        guard bytesPerRow > 0, height > 0 else { return 0 }
        let (product, overflow) = bytesPerRow.multipliedReportingOverflow(by: height)
        return overflow ? Int.max : product
    }
}
