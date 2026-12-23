import Foundation
import LoomCore

struct ChartPreviewState {
    private(set) var data: ChartData = .empty
    private(set) var chartType: ChartType = .line
    private(set) var options = ChartOptions()
    private(set) var range: ClosedRange<Double> = 0.0...1.0
    private(set) var visibleMask: [Bool] = []
    private var interactiveVisibleOverride: [String]?
    private var selection = ChartRangeSelection()
    private var configuredRange: Value = .null
    private(set) var pieData: ChartData?
    private var drag: ChartPreviewInteraction.Drag?
    var isPieZoomed: Bool { pieData != nil }
    var isPaged: Bool { isPieZoomed || options.paged }

    mutating func configure(data nextData: ChartData, type nextType: ChartType, options nextOptions: ChartOptions,
                            range value: Value, visible: Value) -> Bool {
        let changedData = nextData != data || nextType != chartType
        if changedData {
            pieData = nil
            drag = nil
        }
        if nextData.series.map(\.id) != data.series.map(\.id) {
            interactiveVisibleOverride = nil
        }
        self.data = nextData
        self.chartType = nextType
        self.options = nextOptions
        configuredRange = value
        selection.configure(ChartRange.parse(configuredRange, minRange: options.minRange), zoomed: options.zoomed, changedData: changedData)
        if !isPieZoomed {
            range = selection.range
        }
        if let overrideIds = interactiveVisibleOverride, visible == .null {
            applyInteractiveVisible(overrideIds)
        } else {
            self.visibleMask = ChartVisibility.parse(visible, series: nextData.series)
        }
        return changedData
    }

    mutating func updateRange(_ value: Value) -> Bool {
        guard value != configuredRange else { return false }
        configuredRange = value
        selection.configure(ChartRange.parse(value, minRange: options.minRange), zoomed: options.zoomed, changedData: false)
        guard !isPieZoomed, range != selection.range else { return false }
        range = selection.range
        return true
    }

    mutating func applyInteractiveVisible(_ ids: [String]) {
        interactiveVisibleOverride = ids
        visibleMask = ChartVisibility.parse(.list(ids.map { .string($0) }), series: data.series)
    }

    mutating func beginPieZoom(data: ChartData, range: ClosedRange<Double>) {
        pieData = data
        self.range = range
    }

    mutating func endPieZoom() {
        pieData = nil
        range = selection.range
    }

    mutating func setInteractiveRange(_ range: ClosedRange<Double>) {
        self.range = range
        if !isPieZoomed { selection.select(range) }
    }

    mutating func selectAdjacentPage(_ offset: Int) -> ClosedRange<Double>? {
        guard let pieData, let next = ChartPreviewInteraction.adjacentPage(of: range, offset: offset, count: pieData.count) else { return nil }
        setInteractiveRange(next)
        return next
    }

    mutating func beginDrag(at x: CGFloat, in area: CGRect, clicks: Int) -> ClosedRange<Double>? {
        guard let start = ChartPreviewInteraction.begin(at: x, in: area, range: range, clicks: clicks, paged: isPaged, pageCount: pieData?.count) else { return nil }
        drag = start.drag
        if let next = start.range { setInteractiveRange(next) }
        return start.range
    }

    mutating func continueDrag(to x: CGFloat, in area: CGRect) -> ClosedRange<Double>? {
        guard let drag, let next = ChartPreviewInteraction.continueDrag(drag, to: x, in: area, range: range, minRange: options.minRange, pageCount: pieData?.count) else { return nil }
        setInteractiveRange(next)
        return next
    }

    mutating func endDrag() { drag = nil }

    func cursor(at point: CGPoint, in area: CGRect) -> String? {
        guard area.contains(point) else { return nil }
        return ChartPreviewInteraction.hit(at: point.x, in: area, range: range, paged: isPaged).cursor
    }
}
