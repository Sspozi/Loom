import Foundation
import LoomCore

struct ChartVerticalAxis<Space: Equatable>: Equatable {
    let plotRect: CGRect
    let left: ClosedRange<Double>
    let right: ClosedRange<Double>?
    let leftTicks: [ChartYTick]
    let rightTicks: [ChartYTick]
    let type: ChartType
    let dualAxis: Bool
    let leftVisible: Bool
    let themeIdentity: Int
    let space: Space
    let scale: CGFloat
    let currency: String

    func drawing(seriesCount: Int) -> ChartValueAxes {
        ChartValueAxes(type: type, dualAxis: dualAxis, seriesCount: seriesCount, leftVisible: leftVisible, left: left, right: right,
                       leftTicks: leftTicks, rightTicks: rightTicks, currency: currency, plotRect: plotRect, scale: scale)
    }
}

struct ChartAxesState<Space: Equatable, Label> {
    enum Change: Equatable {
        case none
        case hide
        case draw(vertical: ChartVerticalAxis<Space>?, labelFormat: ChartXFormat?)
    }

    private struct LabelStyle: Equatable {
        let format: ChartXFormat
        let themeIdentity: Int
        let space: Space
        let scale: CGFloat
    }

    private struct HorizontalAxis: Equatable {
        let plotRect: CGRect
        let range: ClosedRange<Double>
        let style: LabelStyle
    }

    private static var labelLimit: Int { 128 }

    private(set) var redraws = 0
    private(set) var ticks: [Int] = []
    private var vertical: ChartVerticalAxis<Space>?
    private var horizontal: HorizontalAxis?
    private var labelStyle: LabelStyle?
    private var labels: [Int: Label] = [:]

    mutating func invalidate() {
        vertical = nil
        horizontal = nil
        labels.removeAll(keepingCapacity: true)
    }

    mutating func update(data: ChartData, type: ChartType, options: ChartOptions, visible: [Bool], viewport: ChartPlotViewport,
                         plotRect: CGRect, themeIdentity: Int, space: Space, scale: CGFloat) -> Change {
        if type == .pie {
            guard vertical != nil || horizontal != nil else { return .none }
            invalidate()
            return .hide
        }
        let format = ChartMath.resolvedXFormat(options.xFormat, x: data.x, stepInterval: data.stepInterval)
        let style = LabelStyle(format: format, themeIdentity: themeIdentity, space: space, scale: scale)
        if style != labelStyle {
            labelStyle = style
            labels.removeAll(keepingCapacity: true)
        }
        let nextHorizontal = HorizontalAxis(plotRect: plotRect, range: viewport.range, style: style)
        let nextVertical = ChartVerticalAxis(plotRect: plotRect, left: viewport.left, right: viewport.right, leftTicks: viewport.leftTicks,
                                             rightTicks: viewport.rightTicks, type: type, dualAxis: options.dualAxis, leftVisible: visible.first ?? true,
                                             themeIdentity: themeIdentity, space: space, scale: scale, currency: options.currency)
        let movesLabels = nextHorizontal != horizontal
        let movesGrid = nextVertical != vertical
        guard movesLabels || movesGrid else { return .none }
        redraws += 1
        if movesGrid { vertical = nextVertical }
        if movesLabels {
            horizontal = nextHorizontal
            ChartMath.horizontalTickIndices(x: data.x, plotWidth: plotRect.width, sideInset: plotRect.minX, format: format,
                                            stepInterval: data.stepInterval, range: viewport.range, type: type, into: &ticks)
        }
        return .draw(vertical: movesGrid ? nextVertical : nil, labelFormat: movesLabels ? format : nil)
    }

    mutating func placeLabels(data: ChartData, plotXMin: Double, plotRect: CGRect, range: ClosedRange<Double>, size: (Label) -> CGSize,
                              make: (Double) -> Label?, place: (Int, Label, CGRect) -> Void) -> Int {
        var slot = 0
        for tick in ticks {
            let value = data.x[tick]
            guard let label = label(at: tick) ?? make(value) else { continue }
            keep(label, at: tick)
            place(slot, label, ChartAxisLayout.xTickLabelFrame(value: value, plotXMin: plotXMin, xMax: data.xMax, visibleRange: range,
                                                               plotRect: plotRect, labelSize: size(label)))
            slot += 1
        }
        return slot
    }

    func label(at tick: Int) -> Label? { labels[tick] }

    mutating func keep(_ label: Label, at tick: Int) {
        if labels.count >= Self.labelLimit { labels.removeAll(keepingCapacity: true) }
        labels[tick] = label
    }
}
