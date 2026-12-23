import CLoomHost
import Foundation
import LoomCore

typealias ChartShape = ChartSeriesPath<ChartTrace>
typealias ChartShapes = ChartPlotLayout<ChartTraces>

enum ChartTrace: Equatable {
    case line([CGPoint])
    case polygon([CGPoint])
    case bars([CGRect])
}

enum ChartTraces: ChartPathBuilder {
    static func polyline(_ points: [CGPoint], closed: Bool) -> ChartTrace { closed ? .polygon(points) : .line(points) }
    static func outline(_ line: ChartTrace, step: Bool) -> ChartTrace { line }
    static func underlay(_ line: ChartTrace, end: CGPoint, start: CGPoint) -> ChartTrace? {
        guard case let .line(points) = line else { return nil }
        return .polygon(points + [end, start])
    }
    static func rectangles(_ rects: [CGRect]) -> ChartTrace { .bars(rects) }
    static func rectangle(_ rect: CGRect) -> ChartTrace { .bars([rect]) }
}

struct ChartPlane {
    let data: ChartData
    let type: ChartType
    let size: CGSize
    let scale: CGFloat
    let range: ClosedRange<Double>
    let left: ClosedRange<Double>
    let right: ClosedRange<Double>?
    let weights: [Double]
    let isPreview: Bool

    init(_ data: ChartData, _ type: ChartType, size: CGSize, scale: CGFloat, range: ClosedRange<Double>, left: ClosedRange<Double>, right: ClosedRange<Double>?, weights: [Double]) {
        self.init(ChartPlotInput(data: data, type: type, size: size, scale: scale, range: range, left: left, right: right, weights: weights))
    }

    init(_ input: ChartPlotInput) {
        (data, type, size, scale, range) = (input.data, input.type, input.size, input.scale, input.range)
        (left, right, weights, isPreview) = (input.left, input.right, input.weights, input.preview)
    }

    static func leading(_ data: ChartData, _ type: ChartType) -> Double { type.usesTrailingBuckets ? data.stepInterval : 0 }

    func shapes(_ layout: ChartShapes, hovered: Int? = nil) -> [ChartShape] {
        layout.makePaths(ChartPlotInput(data: data, type: type, size: size, scale: scale, range: range, left: left, right: right, weights: weights,
                                        hoveredIndex: hovered, preview: isPreview))
    }
}

struct ChartPlot {
    struct Key: Equatable {
        let size: CGSize
        let scale: CGFloat
        let type: ChartType
        let range: ClosedRange<Double>
        let weights: [Double]
        let left: ClosedRange<Double>
        let right: ClosedRange<Double>?
        let mask: [Bool]
        let options: ChartOptions
    }

    let area: CGRect
    let plane: ChartPlane
    private let layout = ChartShapes()
    private let shapes: [ChartShape]
    var slices: [ChartPieSlice] = []
    let leftTicks: [ChartYTick]
    let rightTicks: [ChartYTick]
    var xTicks: [ChartXTick] = []
    let title: String

    init(_ state: ChartState, _ scales: ChartScales, _ size: CGSize) {
        let options = state.options, data = state.data, type = state.shownType, range = state.shownRange, motion = state.motion
        area = ChartHoverState.plotRect(in: CGRect(origin: .zero, size: size), header: options.header)
        title = ChartHeaderLayout(options: options).title(data: data, range: range, type: type, pieDay: state.zoom.map { $0.data.x[$0.selectedIndex] })
        leftTicks = scales.leftTicks
        rightTicks = scales.rightTicks
        plane = ChartPlane(data, type, size: area.size, scale: state.scale, range: range, left: motion.left, right: motion.right, weights: motion.weights)
        guard type != .pie else {
            slices = ChartMath.pieSlices(data: state.zoom?.data ?? data, visible: state.mask, weights: motion.weights, range: range, selectedIndex: state.zoom?.selectedIndex)
            shapes = []
            return
        }
        xTicks = ChartMath.horizontalTicks(x: data.x, plotWidth: area.width, sideInset: area.minX, xFormat: options.xFormat, stepInterval: data.stepInterval, range: range, type: type)
        shapes = data.isEmpty ? [] : plane.shapes(layout)
    }

    func overlay(_ state: ChartState, at index: Int) -> ChartPlotOverlay? {
        ChartPlotOverlay(data: plane.data, type: plane.type, dualAxis: state.options.dualAxis, visibleMask: state.mask, hoveredIndex: index, plotRect: area,
                         viewport: ChartPlotViewport(range: plane.range, left: plane.left, right: plane.right, leftTicks: leftTicks, rightTicks: rightTicks))
    }

    func shapes(hovered: Int?) -> [ChartShape] {
        guard let hovered, plane.type == .bars || plane.type == .stackedBars else { return shapes }
        return plane.shapes(layout, hovered: hovered)
    }
}

final class ChartState {
    private struct Aim: Equatable {
        let height: CGFloat
        let type: ChartType
        let range: ClosedRange<Double>
        let mask: [Bool]
        let options: ChartOptions
    }

    private(set) var data = ChartData.empty
    private(set) var type = ChartType.line
    private(set) var options = ChartOptions()
    private(set) var mask: [Bool] = []
    private(set) var zoom: ChartPieZoom?
    private(set) var motion = ChartMotion()
    private(set) var isMoving = false
    var tooltip: CGRect?
    var reducesMotion = false
    var scale: CGFloat = 2
    var zoomOut = CGRect.zero
    private let cache = ChartDataCache(includeValues: true)
    private var selection = ChartRangeSelection()
    private var givenRange = Value.null
    private var givenSeries = Value.null
    private var pickedSeries: [String]?
    private var drag: ChartPreviewInteraction.Drag?
    private var aim: (target: Aim, scales: ChartScales)?
    private var height: CGFloat?
    private var smallKey: ChartPreviewPlotKey<Bool>?
    private var drawn: (key: ChartPlot.Key, plot: ChartPlot)?
    private var small: (plane: ChartPlane, shapes: [ChartShape])?
    private var pointer = ChartPointerState()
    private var rendered = false
    private var jumps = false
    private var stepped = 0.0
    private var leaving: (state: ChartState, fade: ChartFade)?

    static func of(_ e: Element) -> ChartState {
        let state = e.renderObject as? ChartState ?? ChartState()
        e.renderObject = state
        state.sync(e)
        return state
    }

    static func neighbours(_ e: Element) -> (chart: Element?, preview: Element?, legend: Element?) {
        ChartSiblings.find(from: e, chartLayer: { $0 }, previewLayer: { $0 }, legendLayer: { $0 })
    }

    var shownType: ChartType { zoom != nil ? .pie : options.style == .glassFill && type == .line ? .area : type }
    var isZoomed: Bool { options.zoomed || zoom != nil }

    var range: ClosedRange<Double> { zoom?.range ?? selection.range }
    var shownRange: ClosedRange<Double> { motion.range ?? range }
    private var animates: Bool { ChartInteractiveModel.animates(options, rendered: rendered, reduceMotion: reducesMotion) }
    private var pie: ChartMotion.PieHover? {
        shownType == .pie ? ChartMotion.PieHover(sliceCount: drawn?.plot.slices.count ?? 0, slice: pointer.pieSlice) : nil
    }

    private func sync(_ e: Element) {
        let s = e.style
        let data = cache.resolve(x: s.axisX, series: s.series), type = ChartType.parse(s.chartType), options = ChartOptions.parse(s.chartOptions)
        guard data != self.data || type != self.type || options != self.options || s.chartRange != givenRange || s.chartVisible != givenSeries else { return }
        let previous = shownRange
        let change = ChartInteractiveModel(data: self.data, type: self.type, options: self.options, nextData: data, nextType: type, nextOptions: options,
                                           rendered: rendered, reduceMotion: reducesMotion, overrideIDs: &pickedSeries)
        let previousPicture = change.reveal ? picture() : nil
        if change.changedData {
            pointer.clear()
            zoom = nil
            drag = nil
            aim = nil
            drawn = nil
        }
        if change.changedData { smallKey = nil }
        selection.configure(ChartRange.parse(s.chartRange, minRange: options.minRange), zoomed: options.zoomed, changedData: change.changedData)
        (self.data, self.type, self.options, givenRange, givenSeries) = (data, type, options, s.chartRange, s.chartVisible)
        mask = ChartInteractiveModel.visibility(givenSeries, overrideIDs: pickedSeries, series: data.series)
        if let previousPicture { leaving = (previousPicture, ChartFade()) }
        change.configureMotion(&motion, previous: previous, target: range, pie: zoom != nil)
    }

    func select(_ range: ClosedRange<Double>, dragging: Bool = false) {
        guard let change = ChartInteractiveModel.applyInteractiveRange(range, target: self.range, motion: &motion, pieZoom: &zoom, selection: &selection, dragging: dragging,
                                                                       type: shownType, rendered: rendered, options: options, reduceMotion: reducesMotion) else { return }
        jumps = !change.animate
        aim = nil
    }

    func select(_ series: [String]) {
        mask = ChartInteractiveModel.applyInteractiveVisible(series, overrideIDs: &pickedSeries, series: data.series)
    }

    func show(_ zoom: ChartPieZoom?) {
        pointer.clear()
        motion.clearRange()
        self.zoom = zoom
        drawn = nil
        smallKey = nil
    }

    private func picture() -> ChartState {
        let picture = ChartState()
        (picture.data, picture.type, picture.options, picture.mask, picture.zoom, picture.motion) = (data, type, options, mask, zoom, motion)
        (picture.selection, picture.aim, picture.height, picture.drawn, picture.rendered) = (selection, aim, height, drawn, rendered)
        return picture
    }

    func leave() { leaving = (picture(), ChartFade()) }

    func fading(at time: Double, still: Bool) -> (picture: ChartState, progress: Double)? {
        guard leaving != nil, ChartFade.runs(options, reduceMotion: still), let progress = leaving?.fade.progress(at: time), let picture = leaving?.state else {
            leaving = nil
            return nil
        }
        return (picture, progress)
    }

    func plot(_ size: CGSize) -> ChartPlot {
        let scales = aim(ChartHoverState.plotRect(in: CGRect(origin: .zero, size: size), header: options.header).height)
        let key = ChartPlot.Key(size: size, scale: scale, type: shownType, range: shownRange, weights: motion.weights, left: motion.left, right: motion.right, mask: mask, options: options)
        if let drawn, drawn.key == key { return drawn.plot }
        let plot = ChartPlot(self, scales, size)
        drawn = (key, plot)
        rendered = true
        if let pie { motion.fitPie(to: pie) }
        return plot
    }

    private func aim(_ height: CGFloat) -> ChartScales {
        let target = Aim(height: height, type: shownType, range: range, mask: mask, options: options)
        if let aim, aim.target == target { return aim.scales }
        motion.aimWeights(visible: mask)
        let scales = ChartScales(data: data, type: target.type, options: options, visible: mask, weights: motion.targetWeights, range: range, plotHeight: height)
        motion.aimScales(left: scales.left.range, right: scales.right?.range)
        if jumps || !animates || self.height != height { motion.settle() }
        (jumps, self.height) = (false, height)
        aim = (target, scales)
        return scales
    }

    func frame(_ size: CGSize, at time: Double) -> ChartPlot {
        _ = plot(size)
        if isMoving { motion.advance(by: time - stepped, toward: range, pie: pie) }
        stepped = time
        return plot(size)
    }

    @discardableResult
    func hover(at point: CGPoint?, in plot: ChartPlot) -> Int? {
        pointer.move(at: point, plotRect: plot.area, type: plot.plane.type, data: plot.plane.data, options: options, pieSlices: plot.slices,
                     presentedRange: nil, effectiveRange: plot.plane.range)
        if !animates { motion.settle(pie: pie) }
        isMoving = motion.isMoving(toward: range, pie: pie)
        return plot.plane.type == .pie ? pointer.pieSlice : pointer.index
    }

    func click(at point: CGPoint, in size: CGSize) -> ChartClick {
        ChartPointerState.click(at: point, zoomOutButton: zoomOut, options: options, showsPie: zoom != nil, tooltipFrame: tooltip, data: data, type: shownType) { refreshes in
            if refreshes { hover(at: point, in: plot(size)) }
            return pointer.index
        }
    }

    func miniature(_ size: CGSize) -> (plane: ChartPlane, shapes: [ChartShape])? {
        switch ChartPreviewPlotStep(replacing: &smallKey, data: zoom?.data ?? data, type: type, options: options, visibleMask: mask, isPieZoomed: zoom != nil,
                                    size: size, scale: scale, space: false, themeIdentity: 0) {
        case .keep: break
        case .clear: small = nil
        case let .draw(input): small = (ChartPlane(input), ChartShapes().makePaths(input))
        }
        return small
    }

    static func preview(_ size: CGSize) -> CGRect { ChartPreviewLayout.previewRect(in: CGRect(origin: .zero, size: size)) }

    func cursor(at p: CGPoint, in size: CGSize) -> String {
        let area = Self.preview(size)
        guard area.contains(p) else { return "" }
        return ChartPreviewInteraction.hit(at: p.x, in: area, range: range, paged: zoom != nil || options.paged).cursor
    }

    func press(at p: CGPoint, in size: CGSize, clicks: Int) -> ClosedRange<Double>? {
        drag = nil
        guard let start = ChartPreviewInteraction.begin(at: p.x, in: Self.preview(size), range: range, clicks: clicks, paged: zoom != nil || options.paged, pageCount: zoom?.data.count) else { return nil }
        drag = start.drag
        return start.range
    }

    func drag(to p: CGPoint, in size: CGSize) -> ClosedRange<Double>? {
        guard let drag else { return nil }
        return ChartPreviewInteraction.continueDrag(drag, to: p.x, in: Self.preview(size), range: range, minRange: options.minRange, pageCount: zoom?.data.count)
    }
}

final class ChartLegend: ChartLegendDisplaying {
    let state = ChartLegendState()
    private var given: (series: Value, visible: Value, options: Value)?
    private var shaking: (index: Int, start: Double?)?

    static func of(_ e: Element) -> ChartLegend {
        let legend = e.renderObject as? ChartLegend ?? ChartLegend()
        e.renderObject = legend
        legend.sync(e.style)
        return legend
    }

    private func sync(_ s: ElementStyle) {
        if let given, given == (s.series, s.chartVisible, s.chartOptions) { return }
        given = (s.series, s.chartVisible, s.chartOptions)
        state.configure(series: s.series, visible: s.chartVisible, options: s.chartOptions)
    }

    func frames(_ type: Typesetter, width: CGFloat) -> [CGRect] {
        guard state.series.count > 1, width > 1 else { return [] }
        return type.chips(state.series.map(\.name), width: width).frames
    }

    func renderLegend() { loom_host_redraw() }

    func shakeChip(at index: Int) {
        shaking = (index, nil)
        loom_host_redraw()
    }

    var isShaking: Bool { shaking != nil }

    func shift(_ index: Int, at time: Double) -> CGFloat {
        guard let shaking, shaking.index == index else { return 0 }
        let start = shaking.start ?? time, values = ChartLegendChipLayout.shakeValues
        let place = (time - start) / ChartLegendChipLayout.shakeDuration * Double(values.count - 1), step = Int(place)
        guard step < values.count - 1 else {
            self.shaking = nil
            return 0
        }
        self.shaking = (index, start)
        return CGFloat(values[step] + (values[step + 1] - values[step]) * (place - Double(step)))
    }
}

extension Typesetter {
    static let chip = Face(family: Palette.system, size: 14, weight: Palette.weight("medium"))

    func chips(_ titles: [String], width: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        ChartLegendLayout.frames(width: width, titles: titles) { line($0, Self.chip, Ink(0, 0, 0)).size.width }
    }

    func measureChart(_ e: Element, width: CGFloat) -> CGSize? {
        func measure(_ title: String) -> CGFloat { line(title, Self.chip, Ink(0, 0, 0)).size.width }
        if e.kind == .chartLegend { return ChartLegendState.measure(series: e.style.series, maxWidth: width, textWidth: measure) }
        return ChartLegendState.measureChart(options: e.style.chartOptions, maxWidth: width, textWidth: measure)
    }
}
