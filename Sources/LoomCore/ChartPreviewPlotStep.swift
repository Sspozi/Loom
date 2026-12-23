import Foundation

public struct ChartPreviewPlotKey<Space: Equatable>: Equatable {
    let size: CGSize
    let scale: CGFloat
    let space: Space
    let type: ChartType
    let dualAxis: Bool
    let visibleMask: [Bool]
    let themeIdentity: Int
    let dataCount: Int
    let seriesCount: Int
}

public enum ChartPreviewPlotStep {
    case keep
    case clear
    case draw(ChartPlotInput)

    public init<Space: Equatable>(replacing key: inout ChartPreviewPlotKey<Space>?, data: ChartData, type: ChartType, options: ChartOptions, visibleMask: [Bool],
                           isPieZoomed: Bool, size: CGSize, scale: CGFloat, space: Space, themeIdentity: Int) {
        guard ChartPreviewChrome.shouldRenderMiniPlot(isDataEmpty: data.isEmpty, width: size.width, height: size.height) else {
            key = nil
            self = .clear
            return
        }
        let next = ChartPreviewPlotKey(size: size, scale: scale, space: space, type: type, dualAxis: options.dualAxis, visibleMask: visibleMask,
                                       themeIdentity: themeIdentity, dataCount: data.count, seriesCount: data.series.count)
        guard next != key else {
            self = .keep
            return
        }
        key = next
        let (plotType, weights) = ChartPreviewLayout.miniPlotPlan(type: type, isPieZoomed: isPieZoomed, seriesCount: data.series.count, visibleMask: visibleMask)
        let yBounds = ChartMath.visibleYRange(data: data, type: plotType, visible: visibleMask, weights: weights, window: 0..<data.count, dualAxis: options.dualAxis)
        self = .draw(ChartPlotInput(data: data, type: plotType, size: size, scale: scale, range: 0...1,
                                    left: yBounds.left, right: yBounds.right, weights: weights, preview: true))
    }
}
