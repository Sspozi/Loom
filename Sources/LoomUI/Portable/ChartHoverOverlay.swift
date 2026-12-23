import Foundation
import LoomCore

struct ChartHoverOverlay: Equatable {
    let crosshair: CGRect?
    let bullets: [ChartPlotOverlay.Bullet]
    let tooltip: ChartTooltipTarget?

    init(data: ChartData, type: ChartType, dualAxis: Bool, visibleMask: [Bool], hoveredIndex: Int?, hoveredSlice: Int?, slices: [ChartPieSlice], plotRect: CGRect, viewport: ChartPlotViewport) {
        if type == .pie {
            crosshair = nil
            bullets = []
            tooltip = ChartTooltipTarget(slice: hoveredSlice, in: slices, plotRect: plotRect)
            return
        }
        let overlay = ChartPlotOverlay(data: data, type: type, dualAxis: dualAxis, visibleMask: visibleMask, hoveredIndex: hoveredIndex, plotRect: plotRect, viewport: viewport)
        crosshair = overlay?.crosshairFrame
        bullets = overlay?.bullets ?? []
        tooltip = overlay.map { ChartTooltipTarget($0, plotRect: plotRect) }
    }

    static func tooltipText(data: ChartData, type: ChartType, options: ChartOptions, visibleMask: [Bool], zoomed: Bool, index: Int, pieSum: Double) -> ChartTooltip? {
        type == .pie
            ? ChartTooltip(data: data, options: options, zoomed: zoomed, pieSeries: index, sum: pieSum)
            : ChartTooltip(data: data, type: type, options: options, visible: visibleMask, zoomed: zoomed, index: index)
    }
}

struct ChartTooltipBox: Equatable {
    let pixelWidth: Int
    let pixelHeight: Int
    let outline: CGRect

    init?(size: CGSize, scale: CGFloat) {
        pixelWidth = Int(ceil(size.width * scale))
        pixelHeight = Int(ceil(size.height * scale))
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        outline = CGRect(x: 0.5, y: 0.5, width: size.width - 1, height: size.height - 1)
    }
}
