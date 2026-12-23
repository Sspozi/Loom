import Foundation

enum ChartStage: Equatable {
    case error
    case skeleton(series: Int)
    case plot(header: Bool)

    init(error: String, loading: Bool, skeletonSeries: Int, header: Bool) {
        if !error.isEmpty {
            self = .error
        } else if loading {
            self = .skeleton(series: ChartPresentationLayout.skeletonSeriesCount(skeletonSeries))
        } else {
            self = .plot(header: header)
        }
    }

    var showsPlot: Bool {
        if case .plot = self { return true }
        return false
    }

    var showsHeader: Bool { self == .plot(header: true) }
    var showsError: Bool { self == .error }

    var showsSkeleton: Bool {
        if case .skeleton = self { return true }
        return false
    }
}

enum ChartPresentationLayout {
    static func errorLabelWidth(bounds: CGRect) -> CGFloat { bounds.width - 32 }

    static func canRender(bounds: CGRect) -> Bool {
        bounds.width > 1 && bounds.height > 1
    }

    static func needsAxisResync(axisScaleHeight: CGFloat, plotHeight: CGFloat) -> Bool {
        axisScaleHeight != plotHeight
    }

    static func headerFrame(bounds: CGRect, headerHeight: CGFloat) -> CGRect {
        CGRect(x: 0, y: 0, width: bounds.width, height: headerHeight)
    }

    static func plotClip(plotRect: CGRect, sideInset: CGFloat) -> (frame: CGRect, boundsOrigin: CGPoint) {
        let origin = CGPoint(x: -sideInset, y: -1)
        return (plotRect.insetBy(dx: origin.x, dy: origin.y), origin)
    }

    static func shouldRenderChrome(isRenderingCurrentEpoch: Bool) -> Bool {
        !isRenderingCurrentEpoch
    }

    static func errorLabelFrame(bounds: CGRect, labelSize: CGSize) -> CGRect {
        let w = min(errorLabelWidth(bounds: bounds), labelSize.width)
        let h = labelSize.height
        return CGRect(x: floor((bounds.width - w) * 0.5), y: floor((bounds.height - h) * 0.5), width: w, height: h)
    }

    static func skeletonSeriesCount(_ raw: Int) -> Int { max(1, raw) }

    static func skeletonAnimated(optionsAnimated: Bool, reduceMotion: @autoclosure () -> Bool) -> Bool {
        optionsAnimated && !reduceMotion()
    }
}

enum ChartSkeletonShimmerSpec {
    static let animationKey = "chartShimmer"
    static let fromLocations: [Double] = [-1.0, -0.5, 0.0]
    static let toLocations: [Double] = [1.0, 1.5, 2.0]
    static let duration = 1.35
    static let maskFillRGB: UInt32 = 0xFFFFFF
}
