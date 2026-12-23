import Foundation
import LoomCore
import LoomCoreAnimationCA

final class ChartLayer: LoomLayer {
    private final class HeaderLayer: CALayer {
        var layoutTitle: (() -> Void)?

        override func layoutSublayers() {
            super.layoutSublayers()
            let layoutTitle = self.layoutTitle
            self.layoutTitle = nil
            layoutTitle?()
        }
    }

    private static let plotQueue = DispatchQueue(label: "loom.chart-plot", qos: .userInteractive)

    private let dataCache = ChartDataCache()
    weak var chartRenderer: Renderer?
    private(set) var data: ChartData = .empty
    private(set) var chartType: ChartType = .line
    private(set) var options = ChartOptions()
    private(set) var palette = ChartPalette(theme: .light)
    private var theme: LoomTheme = .light
    weak var frameDriver: LoomFrameDriver?
    private var selection = ChartRangeSelection()
    private var configuredRange: Value = .null
    private var visibleMask: [Bool] = []
    private var interactiveVisibleOverride: [String]?

    private var pieZoom: ChartPieZoom?

    private var pointer = ChartPointerState()
    var hoveredIndex: Int? { pointer.index }
    var hoveredPieSlice: Int? { pointer.pieSlice }
    private var cachedPieSlices: [ChartPieSlice] = []
    private var zoomOutButtonFrame: CGRect = .zero

    private var motion = ChartMotion()
    private var scales: ChartScales?
    private var axisScaleHeight: CGFloat = 0
    private var leftTicks: [ChartYTick] = []
    private var rightTicks: [ChartYTick] = []
    private var hasRenderedOnce = false
    private var lastFrameTime: CFTimeInterval = 0
    private var stopFrames: (() -> Void)?

    private let headerLayer = HeaderLayer()
    private var titleLayer: CALayer?
    private var titleLaidOut = false
    private var zoomOutLayers: (button: CALayer, label: CALayer)?
    private let axesLayer = CALayer()
    private let baselineLayer = CALayer()
    private var gridLayers: [CALayer] = []
    private var leftTickLayers: [CALayer] = []
    private var rightTickLayers: [CALayer] = []
    private var xTickLayers: [CALayer] = []
    private var axes = ChartAxesState<CGColorSpace, (image: CGImage, size: CGSize)>()
    private let plotLayer = CALayer()
    private var seriesShapes: [CAShapeLayer] = []
    private var areaGradients: [CAGradientLayer] = []
    private var areaMasks: [CAShapeLayer] = []
    private var highlights: [CAShapeLayer] = []
    private var pieLabelLayers: [CALayer] = []
    private var overlayLayer: CALayer?
    private var hoverLineLayer: CALayer?
    private var bulletLayers: [CAShapeLayer] = []
    private var tooltipLayer: CALayer?
    private var skeletonLayer: ChartSkeletonLayer?
    private var errorLayer: CALayer?

    private var plotGeometry = ChartPlotGeometry()
    private var plotState = ChartPlotState()
    private var seriesColors: [CGColor] = []

    private var viewport: ChartPlotViewport {
        ChartPlotViewport(range: effectiveRange, left: motion.left, right: motion.right, leftTicks: leftTicks, rightTicks: rightTicks)
    }
    private var lastPlotKey: ChartPlotKey?
    private var lastTooltipKey: TooltipKey?
    private(set) var plotRedraws = 0
    var axesRedraws: Int { axes.redraws }

    override func commonInit() {
        super.commonInit()
        delegate = LoomActionlessDelegate.shared
        for l in [headerLayer, axesLayer, baselineLayer, plotLayer] {
            l.delegate = LoomActionlessDelegate.shared
        }
        plotLayer.masksToBounds = true
        axesLayer.addSublayer(baselineLayer)
        addSublayer(plotLayer)
        addSublayer(axesLayer)
        addSublayer(headerLayer)
    }

    deinit {
        stopFrames?()
    }

    var isAnimating: Bool { stopFrames != nil }

    var isEffectivelyZoomed: Bool { LoomChartLayerPlan.isEffectivelyZoomed(optionsZoomed: options.zoomed, hasPieZoom: pieZoom != nil) }

    var effectiveType: ChartType {
        LoomChartLayerPlan.effectiveType(hasPieZoom: pieZoom != nil, isGlassFill: options.style == .glassFill, chartType: chartType)
    }

    var effectiveRange: ClosedRange<Double> {
        motion.range ?? targetRange
    }

    private var targetRange: ClosedRange<Double> { pieZoom?.range ?? selection.range }
    private var pieHover: ChartMotion.PieHover? {
        effectiveType == .pie ? ChartMotion.PieHover(sliceCount: cachedPieSlices.count, slice: hoveredPieSlice) : nil
    }
    private var leadingInterval: Double { LoomChartLayerPlan.leadingInterval(usesTrailingBuckets: effectiveType.usesTrailingBuckets, stepInterval: data.stepInterval) }
    private var plotXMin: Double { data.xMin - leadingInterval }

    func reset() {
        stopTicking()
        dataCache.clear()
        data = .empty
        chartType = .line
        options = ChartOptions()
        selection = ChartRangeSelection()
        configuredRange = .null
        motion = ChartMotion()
        frameDriver = nil
        removeAnimation(forKey: "chartTransition")
        visibleMask = []
        interactiveVisibleOverride = nil
        pieZoom = nil
        pointer.clear()
        cachedPieSlices = []
        hasRenderedOnce = false
        invalidatePlot()
        plotGeometry = ChartPlotGeometry()
        lastPlotKey = nil
        axes = ChartAxesState()
        lastTooltipKey = nil
        plotRedraws = 0
        for s in seriesShapes { s.removeFromSuperlayer() }
        seriesShapes.removeAll()
        for gradient in areaGradients { gradient.removeFromSuperlayer() }
        areaGradients.removeAll()
        areaMasks.removeAll()
        for highlight in highlights { highlight.removeFromSuperlayer() }
        highlights.removeAll()
        seriesColors.removeAll()
        for l in pieLabelLayers { l.removeFromSuperlayer() }
        pieLabelLayers.removeAll()
        for b in bulletLayers { b.removeFromSuperlayer() }
        bulletLayers.removeAll()
        for l in gridLayers { l.removeFromSuperlayer() }
        gridLayers.removeAll()
        for l in leftTickLayers { l.removeFromSuperlayer() }
        leftTickLayers.removeAll()
        for l in rightTickLayers { l.removeFromSuperlayer() }
        rightTickLayers.removeAll()
        for l in xTickLayers { l.removeFromSuperlayer() }
        xTickLayers.removeAll()
        tooltipLayer?.removeFromSuperlayer()
        tooltipLayer = nil
        skeletonLayer?.stop()
        skeletonLayer?.removeFromSuperlayer()
        skeletonLayer = nil
        errorLayer?.removeFromSuperlayer()
        errorLayer = nil
        overlayLayer?.removeFromSuperlayer()
        overlayLayer = nil
        hoverLineLayer = nil
        headerLayer.layoutTitle = nil
        titleLayer?.removeFromSuperlayer()
        titleLayer = nil
        titleLaidOut = false
        zoomOutLayers?.button.removeFromSuperlayer()
        zoomOutLayers = nil
        zoomOutButtonFrame = .zero
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        self.theme = theme
        self.palette = ChartPalette(theme: theme)
        let nextData = chartRenderer?.resolveChartData(dataCache, x: s.axisX, series: s.series)
            ?? dataCache.resolve(x: s.axisX, series: s.series)
        let nextType = ChartType.parse(s.chartType)
        let nextOpts = ChartOptions.parse(s.chartOptions)
        configuredRange = s.chartRange
        let nextRange = ChartRange.parse(configuredRange, minRange: nextOpts.minRange)

        let previousRange = effectiveRange
        let change = ChartInteractiveModel(data: data, type: chartType, options: options, nextData: nextData, nextType: nextType,
                                           nextOptions: nextOpts, rendered: hasRenderedOnce, reduceMotion: ChartLayer.reduceMotion(),
                                           overrideIDs: &interactiveVisibleOverride)
        if change.changedData {
            pieZoom = nil
            clearHover()
            lastTooltipKey = nil
            axes.invalidate()
            lastPlotKey = nil
            invalidatePlot()
            plotGeometry = ChartPlotGeometry()
        }
        selection.configure(nextRange, zoomed: nextOpts.zoomed, changedData: change.changedData)
        self.data = nextData
        self.chartType = nextType
        self.options = nextOpts
        seriesColors = nextData.series.enumerated().map { palette.seriesColor($0.element, index: $0.offset, theme: theme) }

        visibleMask = ChartInteractiveModel.visibility(s.chartVisible, overrideIDs: interactiveVisibleOverride, series: nextData.series)
        if change.reveal { animateTransition() }
        change.configureMotion(&motion, previous: previousRange, target: targetRange, pie: pieZoom != nil)
        syncTargets(animate: change.animate)
        autoreleasepool { renderNow() }
    }

    func updateRange(_ value: Value) {
        let previous = effectiveRange
        guard ChartInteractiveModel.updateRange(value, configured: &configuredRange, previous: previous, selection: &selection,
                                                options: options, pie: pieZoom != nil) else { return }
        let animate = ChartInteractiveModel.animates(options, rendered: hasRenderedOnce, reduceMotion: ChartLayer.reduceMotion())
        if animate { motion.startRange(from: previous) }
        syncTargets(animate: animate)
        renderNow()
    }

    func applyInteractiveRange(_ newRange: ClosedRange<Double>, dragging: Bool = false) {
        guard let change = ChartInteractiveModel.applyInteractiveRange(
            newRange, target: targetRange, motion: &motion, pieZoom: &pieZoom, selection: &selection, dragging: dragging,
            type: effectiveType, rendered: hasRenderedOnce, options: options, reduceMotion: ChartLayer.reduceMotion()
        ) else { return }
        if change.clearHover { clearHover() }
        syncTargets(animate: change.animate, syncWeights: false)
        if change.dragPlot {
            renderPlot(plotRect: plotRect(), offMain: true)
        } else {
            renderNow()
        }
    }

    func applyInteractiveVisible(_ ids: [String]) {
        visibleMask = ChartInteractiveModel.applyInteractiveVisible(ids, overrideIDs: &interactiveVisibleOverride, series: data.series)
        syncTargets(animate: ChartInteractiveModel.animates(options, rendered: hasRenderedOnce, reduceMotion: ChartLayer.reduceMotion()))
        renderNow()
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        if bounds.width > 0 && bounds.height > 0 {
            renderNow()
        }
    }

    func hover(at point: CGPoint?) {
        let pr = plotRect()
        switch pointer.move(at: point, plotRect: pr, type: effectiveType, data: data, options: options,
                            pieSlices: cachedPieSlices, presentedRange: plotState.presentedViewport?.range,
                            effectiveRange: effectiveRange) {
        case .unchanged:
            break
        case .cleared:
            hideHover(plotRect: pr)
        case .pie(let hover):
            updatePieMotion(hover)
            renderPlotAndOverlay(plotRect: pr)
        case .cartesian(let redrawsBars):
            renderOverlayAndTooltip(plotRect: pr, viewport: redrawsBars ? nil : plotState.presentedViewport)
            if redrawsBars {
                renderPlot(plotRect: pr)
            }
        }
    }

    private func updatePieMotion(_ hover: ChartMotion.PieHover) {
        if ChartPieHoverPolicy.shouldTick(animated: options.animated, reduceMotion: ChartLayer.reduceMotion()) {
            startTicking()
        } else {
            motion.snapPie(to: hover)
        }
    }

    private func clearHover() {
        if pointer.clear() { hideHover(plotRect: plotRect()) }
    }

    private func hideHover(plotRect pr: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverLineLayer?.isHidden = true
        for b in bulletLayers { b.isHidden = true }
        tooltipLayer?.isHidden = true
        lastTooltipKey = nil
        CATransaction.commit()
        if ChartHoverClearPolicy.redrawPlot(effectiveType) {
            if effectiveType == .pie {
                updatePieMotion(ChartMotion.PieHover(sliceCount: cachedPieSlices.count, slice: nil))
            }
            renderPlot(plotRect: pr)
        }
    }

    enum ClickAction: Equatable {
        case none
        case zoomOut
        case zoom(x: Double, index: Int)
        case internalHandled
    }

    func click(at point: CGPoint) -> ClickAction {
        let action = ChartPointerState.click(at: point, zoomOutButton: zoomOutButtonFrame, options: options, showsPie: pieZoom != nil,
                                             tooltipFrame: tooltipLayer.flatMap { $0.isHidden ? nil : $0.frame },
                                             data: data, type: effectiveType) { refreshHover in
            if refreshHover { hover(at: point) }
            return hoveredIndex
        }
        switch action {
        case .closePie:
            animateTransition()
            clearHover()
            pieZoom = nil
            if let e = owner {
                ChartSiblings.find(from: e).preview?.endPieZoom()
            }
            syncTargets(animate: options.animated && !ChartLayer.reduceMotion())
            renderNow()
            return .internalHandled
        case .zoomOut:
            return .zoomOut
        case let .openPie(zoom):
            animateTransition()
            motion.clearRange()
            pieZoom = zoom
            pointer.clear()
            if let e = owner {
                ChartSiblings.find(from: e).preview?.beginPieZoom(data: zoom.data, range: zoom.range)
            }
            syncTargets(animate: options.animated && !ChartLayer.reduceMotion())
            renderNow()
            return .internalHandled
        case let .zoom(x, index):
            return .zoom(x: x, index: index)
        case .none:
            return .none
        }
    }

    func plotRect() -> CGRect {
        ChartHoverState.plotRect(in: bounds, header: options.header)
    }

    private func animateTransition() {
        guard ChartFade.runs(options, reduceMotion: ChartLayer.reduceMotion()) else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = ChartFade.duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        add(fade, forKey: "chartTransition")
    }

    private func syncTargets(animate: Bool, syncWeights: Bool = true) {
        if syncWeights {
            motion.aimWeights(visible: visibleMask)
        }

        let height = plotRect().height
        axisScaleHeight = height
        let scales = ChartScales(data: data, type: effectiveType, options: options, visible: visibleMask,
                                 weights: motion.targetWeights, range: targetRange, plotHeight: height)
        if scales != self.scales {
            self.scales = scales
            leftTicks = scales.leftTicks
            rightTicks = scales.rightTicks
        }
        motion.aimScales(left: scales.left.range, right: scales.right?.range)

        switch ChartMotionTickPolicy.sync(animate: animate, hasRenderedOnce: hasRenderedOnce,
                                          isMoving: motion.isMoving(toward: targetRange, pie: pieHover)) {
        case .settle:
            motion.settle()
            stopTicking()
        case .startTicking:
            startTicking()
        case .snap:
            snapAnimations()
        }
    }

    private func startTicking() {
        guard stopFrames == nil else { return }
        guard let frameDriver else {
            snapAnimations()
            return
        }
        lastFrameTime = CACurrentMediaTime()
        stopFrames = frameDriver.loomFrames(maxFps: 0) { [weak self] _ in
            self?.stepAnimation(now: CACurrentMediaTime())
        }
    }

    private func stopTicking() {
        stopFrames?()
        stopFrames = nil
    }

    private func snapAnimations() {
        motion.settle(pie: pieHover)
        stopTicking()
    }

    func stepAnimation(now: CFTimeInterval) {
        let elapsed = now - lastFrameTime
        lastFrameTime = now
        let shouldStop = ChartMotionTickPolicy.step(&motion, elapsed: elapsed, toward: targetRange, pie: pieHover)
        if shouldStop { stopTicking() }
        renderNow()
    }

    private func renderNow() {
        guard ChartPresentationLayout.canRender(bounds: bounds) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if !options.error.isEmpty {
            showErrorState()
            return
        }
        errorLayer?.isHidden = true

        if options.loading {
            showSkeletonState()
            return
        }
        skeletonLayer?.stop()
        skeletonLayer?.isHidden = true

        headerLayer.isHidden = !options.header
        axesLayer.isHidden = false
        plotLayer.isHidden = false
        overlayLayer?.isHidden = false

        let pr = plotRect()
        if ChartPresentationLayout.needsAxisResync(axisScaleHeight: axisScaleHeight, plotHeight: pr.height) { syncTargets(animate: false) }
        headerLayer.frame = ChartPresentationLayout.headerFrame(bounds: bounds, headerHeight: ChartHeaderLayout.height)
        axesLayer.frame = bounds
        let plotClip = ChartPresentationLayout.plotClip(plotRect: pr, sideInset: ChartHoverState.sideInset)
        plotLayer.frame = plotClip.frame
        plotLayer.bounds.origin = plotClip.boundsOrigin
        overlayLayer?.frame = pr

        renderPlot(plotRect: pr)
        if ChartPresentationLayout.shouldRenderChrome(isRenderingCurrentEpoch: plotState.isRenderingCurrentEpoch) {
            renderChrome(plotRect: pr, viewport: viewport)
        }
        hasRenderedOnce = true
    }

    private func showErrorState() {
        invalidatePlot()
        lastPlotKey = nil
        headerLayer.isHidden = true
        axesLayer.isHidden = true
        plotLayer.isHidden = true
        overlayLayer?.isHidden = true
        tooltipLayer?.isHidden = true
        skeletonLayer?.stop()
        skeletonLayer?.isHidden = true

        let layer = errorLayer ?? {
            let l = CALayer()
            l.delegate = LoomActionlessDelegate.shared
            addSublayer(l)
            errorLayer = l
            return l
        }()
        layer.isHidden = false
        let scale = max(1, contentsScale)
        if let rendered = ChartTextCache.label(options.error, size: 13, weight: .regular, color: palette.secondary, scale: scale, space: rasterSpace, maxWidth: bounds.width - 32) {
            layer.contents = rendered.image
            layer.contentsScale = scale
            layer.frame = ChartPresentationLayout.errorLabelFrame(bounds: bounds, labelSize: rendered.size)
        }
    }

    private func showSkeletonState() {
        invalidatePlot()
        lastPlotKey = nil
        headerLayer.isHidden = true
        axesLayer.isHidden = true
        plotLayer.isHidden = true
        overlayLayer?.isHidden = true
        tooltipLayer?.isHidden = true

        let skel = skeletonLayer ?? {
            let s = ChartSkeletonLayer()
            addSublayer(s)
            skeletonLayer = s
            return s
        }()
        skel.isHidden = false
        skel.frame = bounds
        skel.contentsScale = max(1, contentsScale)
        skel.configure(seriesCount: ChartPresentationLayout.skeletonSeriesCount(options.skeletonSeries), palette: palette,
                       animated: ChartPresentationLayout.skeletonAnimated(optionsAnimated: options.animated, reduceMotion: ChartLayer.reduceMotion()))
    }

    private func renderHeaderTitle(range: ClosedRange<Double>, scale: CGFloat) {
        titleLaidOut = true
        let titleText = ChartHeaderLayout(options: options).title(data: data, range: range, type: effectiveType,
                                                                  pieDay: pieZoom.map { $0.data.x[$0.selectedIndex] })

        if let rendered = ChartTextCache.label(titleText, size: 14, weight: .bold, color: palette.text, scale: scale, space: rasterSpace) {
            let titleLayer = self.titleLayer ?? CALayer()
            if self.titleLayer == nil {
                titleLayer.delegate = LoomActionlessDelegate.shared
                headerLayer.insertSublayer(titleLayer, at: 0)
                self.titleLayer = titleLayer
            }
            titleLayer.isHidden = false
            titleLayer.contents = rendered.image
            titleLayer.contentsScale = scale
            titleLayer.frame = ChartHeaderLayout.titleFrame(width: bounds.width, size: rendered.size)
        } else {
            titleLayer?.isHidden = true
        }
    }

    private func renderHeader(range: ClosedRange<Double>) {
        let header = ChartHeaderLayout(options: options)
        let action = ChartHeaderZoomPolicy.headerRenderAction(header: options.header, titleLaidOut: titleLaidOut)
        let scale = max(1, contentsScale)
        switch action {
        case .hideAndClearDeferred:
            headerLayer.isHidden = true
            headerLayer.layoutTitle = nil
            return
        case .renderImmediate:
            headerLayer.isHidden = false
            renderHeaderTitle(range: range, scale: scale)
        case .scheduleDeferred:
            headerLayer.isHidden = false
            headerLayer.layoutTitle = { [weak self] in
                guard let self, ChartHeaderZoomPolicy.canRunDeferredTitle(error: self.options.error, loading: self.options.loading) else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.renderHeaderTitle(range: range, scale: scale)
                CATransaction.commit()
            }
            headerLayer.setNeedsLayout()
        }
        let zoom = ChartHeaderZoomPolicy.zoomOut(isEffectivelyZoomed: isEffectivelyZoomed, glass: header.glass, buttonHeight: ChartHeaderLayout.buttonHeight)
        if zoom.visible {
            let label = header.zoomLabel
            let textColor = zoom.textRole == .text ? palette.text : palette.accent
            if let rendered = ChartTextCache.label(label, size: 12, weight: .semibold, color: textColor, scale: scale, space: rasterSpace) {
                let (zoomOutLayer, zoomOutTextLayer) = zoomOutLayers ?? makeZoomOutLayers()
                zoomOutLayer.isHidden = false
                let frames = ChartHeaderLayout.zoomFrames(size: rendered.size)
                zoomOutButtonFrame = frames.button
                zoomOutLayer.frame = frames.button
                zoomOutLayer.backgroundColor = zoom.glass ? palette.zoomOutBackground : nil
                zoomOutLayer.borderColor = zoom.glass ? palette.zoomOutBorder : nil
                zoomOutLayer.borderWidth = header.borderWidth
                zoomOutTextLayer.contents = rendered.image
                zoomOutTextLayer.contentsScale = scale
                zoomOutTextLayer.frame = frames.label
            }
        } else if zoom.resetFrame {
            zoomOutLayers?.button.isHidden = true
            zoomOutButtonFrame = .zero
        }
    }

    private func makeZoomOutLayers() -> (button: CALayer, label: CALayer) {
        let button = CALayer()
        button.delegate = LoomActionlessDelegate.shared
        button.cornerRadius = ChartHeaderZoomPolicy.zoomOutCornerRadius(buttonHeight: ChartHeaderLayout.buttonHeight)
        let label = CALayer()
        label.delegate = LoomActionlessDelegate.shared
        button.addSublayer(label)
        headerLayer.addSublayer(button)
        zoomOutLayers = (button, label)
        return (button, label)
    }

    private func renderAxes(plotRect pr: CGRect, viewport: ChartPlotViewport) {
        let scale = max(1, contentsScale)
        switch axes.update(data: data, type: effectiveType, options: options, visible: visibleMask, viewport: viewport,
                           plotRect: pr, themeIdentity: theme.identity, space: rasterSpace, scale: scale) {
        case .none:
            return
        case .hide:
            baselineLayer.isHidden = true
            for layers in [gridLayers, leftTickLayers, rightTickLayers, xTickLayers] {
                for layer in layers { layer.isHidden = true }
            }
        case let .draw(vertical, labelFormat):
            if let vertical { updateYAxis(vertical) }
            if let labelFormat { updateXAxis(plotRect: pr, range: viewport.range, format: labelFormat, scale: scale) }
        }
    }

    private func updateXAxis(plotRect pr: CGRect, range: ClosedRange<Double>, format: ChartXFormat, scale: CGFloat) {
        ensurePool(&xTickLayers, count: axes.ticks.count, parent: axesLayer)
        var usedCount = 0
        for index in axes.ticks {
            let value = data.x[index]
            let image = axes.label(at: index) ?? ChartTextCache.label(ChartMath.formatXLabel(value, format: format), size: 11, weight: .regular,
                                                                      color: palette.secondary, scale: scale, space: rasterSpace)
            guard let image else { continue }
            axes.keep(image, at: index)
            let layer = xTickLayers[usedCount]
            layer.isHidden = false
            layer.contents = image.image
            layer.contentsScale = scale
            layer.frame = ChartAxisLayout.xTickLabelFrame(
                value: value,
                plotXMin: plotXMin,
                xMax: data.xMax,
                visibleRange: range,
                plotRect: pr,
                labelSize: image.size
            )
            usedCount += 1
        }
        for i in usedCount..<xTickLayers.count { xTickLayers[i].isHidden = true }
    }

    private func updateYAxis(_ axis: ChartVerticalAxis<CGColorSpace>) {
        let axes = axis.drawing(seriesCount: seriesColors.count)
        while gridLayers.count < axes.lines.count {
            let layer = CALayer()
            layer.delegate = LoomActionlessDelegate.shared
            axesLayer.insertSublayer(layer, below: baselineLayer)
            gridLayers.append(layer)
        }
        for (index, frame) in axes.lines.enumerated() {
            let layer = gridLayers[index]
            layer.isHidden = false
            layer.backgroundColor = palette[axes.line]
            layer.frame = frame
        }
        for i in axes.lines.count..<gridLayers.count { gridLayers[i].isHidden = true }
        baselineLayer.isHidden = false
        baselineLayer.backgroundColor = palette[axes.baselineLine]
        baselineLayer.frame = axes.baseline

        updateVerticalTickLayers(&leftTickLayers, column: axes.left, scale: axis.scale)
        updateVerticalTickLayers(&rightTickLayers, column: axes.right, scale: axis.scale)
    }

    private func updateVerticalTickLayers(_ layers: inout [CALayer], column: ChartValueAxes.Column, scale: CGFloat) {
        let color = column.seriesIndex.map { seriesColors[$0] } ?? palette.secondary
        ensurePool(&layers, count: column.ticks.count, parent: axesLayer)
        for (index, tick) in column.ticks.enumerated() {
            let layer = layers[index]
            guard let label = ChartTextCache.label(tick.label, size: 11, weight: .regular, color: color, scale: scale, space: rasterSpace, currencyIcon: column.currency),
                  let frame = column.labelFrame(tick, size: label.size) else {
                layer.isHidden = true
                continue
            }
            layer.isHidden = false
            layer.contents = label.image
            layer.contentsScale = scale
            layer.frame = frame
        }
        for index in column.ticks.count..<layers.count { layers[index].isHidden = true }
    }

    private func renderPlotAndOverlay(plotRect pr: CGRect) {
        renderPlot(plotRect: pr)
        renderOverlayAndTooltip(plotRect: pr)
    }

    private func renderChrome(plotRect pr: CGRect, viewport: ChartPlotViewport) {
        renderHeader(range: viewport.range)
        renderAxes(plotRect: pr, viewport: viewport)
        renderOverlayAndTooltip(plotRect: pr, viewport: viewport)
    }

    private func invalidatePlot() {
        plotState.invalidatePlot()
    }

    private func presentPlot(_ paths: [ChartPlotPath], request: ChartPlotRequest) {
        plotState.markPresented(request.viewport)
        let plan = request.plan
        let frame = plan.frame
        ensureShapePool(&seriesShapes, count: paths.count, parent: plotLayer)
        for index in paths.count..<seriesShapes.count { seriesShapes[index].isHidden = true }

        if plan.hasArea { ensureAreaPool(count: paths.count) }
        if plan.hasHighlight { ensureShapePool(&highlights, count: paths.count, parent: plotLayer) }
        for index in plan.visibleAreaCount(pathCount: paths.count)..<areaGradients.count { areaGradients[index].isHidden = true }
        for index in plan.visibleHighlightCount(pathCount: paths.count)..<highlights.count { highlights[index].isHidden = true }
        for (index, part) in paths.enumerated() {
            let color = seriesColors[part.seriesIndex]
            let shape = seriesShapes[index]
            shape.isHidden = false
            shape.frame = frame
            shape.path = part.path
            shape.fillColor = part.stroke ? nil : color
            shape.strokeColor = part.stroke ? color : nil
            if part.stroke {
                let step = plan.strokeStyle == .step
                shape.lineWidth = ChartPlotPresentationPlan.strokeWidth
                shape.lineJoin = step ? .miter : .round
                shape.lineCap = step ? .butt : .round
            }
            shape.opacity = plan.seriesOpacity(forSeries: part.seriesIndex)

            if plan.hasArea {
                let gradient = areaGradients[index]
                gradient.isHidden = part.underlay == nil
                if let underlay = part.underlay {
                    gradient.frame = frame
                    gradient.colors = [color.copy(alpha: ChartPlotPresentationPlan.areaTopAlpha) ?? color, color.copy(alpha: 0) ?? color]
                    gradient.opacity = plan.areaOpacity(forSeries: part.seriesIndex)
                    let mask = areaMasks[index]
                    mask.frame = frame
                    mask.path = underlay
                }
            }
            if plan.hasHighlight {
                let shape = highlights[index]
                shape.isHidden = part.highlight == nil
                if let highlight = part.highlight {
                    shape.frame = frame
                    shape.path = highlight
                    shape.fillColor = color
                }
            }
        }
        plotRedraws += 1
    }

    private func drawPendingPlot() {
        guard let job = plotState.beginRender() else { return }
        let geometry = plotGeometry
        Self.plotQueue.async { [weak self] in
            let paths = autoreleasepool { geometry.makePaths(job.request.drawing) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                if self.plotState.finishRender(epoch: job.epoch) {
                    self.presentPlot(paths, request: job.request)
                    self.renderChrome(plotRect: job.request.rect, viewport: job.request.viewport)
                }
                CATransaction.commit()
                self.drawPendingPlot()
            }
        }
    }

    private func renderPlot(plotRect pr: CGRect, offMain: Bool = false) {
        let scale = max(1, contentsScale)
        switch ChartPlotStep(replacing: &lastPlotKey, data: data, type: effectiveType, options: options, plotRect: pr, scale: scale,
                             viewport: viewport, motion: motion, hoveredIndex: hoveredIndex, themeIdentity: theme.identity) {
        case .keep:
            return
        case .clear:
            for s in seriesShapes { s.isHidden = true }
            for gradient in areaGradients { gradient.isHidden = true }
            for highlight in highlights { highlight.isHidden = true }
            invalidatePlot()
            for l in pieLabelLayers { l.isHidden = true }
        case .pie:
            invalidatePlot()
            for gradient in areaGradients { gradient.isHidden = true }
            for highlight in highlights { highlight.isHidden = true }
            renderPiePlot(plotRect: pr, scale: scale)
            plotRedraws += 1
        case let .series(request):
            for label in pieLabelLayers { label.isHidden = true }
            cachedPieSlices = []
            if offMain {
                plotState.queue(request)
                drawPendingPlot()
            } else {
                invalidatePlot()
                let geometry = plotState.isRendering ? ChartPlotGeometry() : plotGeometry
                presentPlot(geometry.makePaths(request.drawing), request: request)
            }
        }
    }

    private func renderPiePlot(plotRect pr: CGRect, scale: CGFloat) {
        let slices = ChartMath.pieSlices(data: pieZoom?.data ?? data, visible: visibleMask, weights: motion.weights, range: effectiveRange, selectedIndex: pieZoom?.selectedIndex)
        cachedPieSlices = slices
        motion.fitPie(to: ChartMotion.PieHover(sliceCount: slices.count, slice: hoveredPieSlice))
        ensureShapePool(&seriesShapes, count: slices.count, parent: plotLayer)
        ensurePool(&pieLabelLayers, count: slices.count, parent: plotLayer)

        let layout = ChartPieLayout(size: pr.size)
        for (i, slice) in slices.enumerated() {
            let sector = layout.sector(slice, sliceCount: slices.count, pop: i < motion.piePop.count ? motion.piePop[i] : 0)
            let path = CGMutablePath()
            path.move(to: sector.center)
            path.addArc(center: sector.center, radius: layout.sliceRadius, startAngle: CGFloat(slice.startAngle), endAngle: CGFloat(slice.endAngle), clockwise: false)
            path.closeSubpath()

            let shape = seriesShapes[i]
            shape.isHidden = false
            shape.frame = CGRect(origin: .zero, size: pr.size)
            shape.path = path
            shape.fillColor = palette.seriesColor(data.series[slice.seriesIndex], index: slice.seriesIndex, theme: theme)
            shape.strokeColor = nil
            shape.opacity = 1

            let labelLayer = pieLabelLayers[i]
            if let label = sector.label,
               let img = ChartTextCache.label(slice.percentText, size: label.fontSize, weight: .bold, color: LoomTheme.rgb(0xFFFFFF), scale: scale, space: rasterSpace) {
                labelLayer.isHidden = false
                labelLayer.contents = img.image
                labelLayer.contentsScale = scale
                labelLayer.frame = CGRect(x: floor(label.center.x - img.size.width * 0.5), y: floor(label.center.y - img.size.height * 0.5),
                                          width: img.size.width, height: img.size.height)
            } else {
                labelLayer.isHidden = true
            }
        }
        for i in slices.count..<seriesShapes.count { seriesShapes[i].isHidden = true }
        for i in slices.count..<pieLabelLayers.count { pieLabelLayers[i].isHidden = true }
    }

    private func renderOverlayAndTooltip(plotRect pr: CGRect, viewport displayed: ChartPlotViewport? = nil) {
        let overlay = ChartHoverOverlay(
            data: data,
            type: effectiveType,
            dualAxis: options.dualAxis,
            visibleMask: visibleMask,
            hoveredIndex: hoveredIndex,
            hoveredSlice: hoveredPieSlice,
            slices: cachedPieSlices,
            plotRect: pr,
            viewport: displayed ?? viewport
        )

        if let crosshairFrame = overlay.crosshair {
            let hoverLineLayer = self.hoverLineLayer ?? makeHoverLine(plotRect: pr)
            hoverLineLayer.isHidden = false
            hoverLineLayer.backgroundColor = palette.hoverLine
            hoverLineLayer.frame = crosshairFrame
        } else {
            hoverLineLayer?.isHidden = true
        }

        if !overlay.bullets.isEmpty, let overlayLayer {
            ensureShapePool(&bulletLayers, count: overlay.bullets.count, parent: overlayLayer)
            let ellipse = CGRect(origin: .zero, size: CGSize(width: ChartPlotOverlay.bulletDiameter, height: ChartPlotOverlay.bulletDiameter))
            for (index, bullet) in overlay.bullets.enumerated() {
                let b = bulletLayers[index]
                let s = data.series[bullet.seriesIndex]
                b.isHidden = false
                b.frame = bullet.frame
                b.path = CGPath(ellipseIn: ellipse, transform: nil)
                b.fillColor = palette.card
                b.strokeColor = palette.seriesColor(s, index: bullet.seriesIndex, theme: theme)
                b.lineWidth = ChartPlotOverlay.bulletLineWidth
            }
        } else {
            for b in bulletLayers { b.isHidden = true }
        }

        if let target = overlay.tooltip {
            renderTooltip(target, plotRect: pr)
        } else {
            tooltipLayer?.isHidden = true
        }
    }

    private func makeHoverLine(plotRect: CGRect) -> CALayer {
        let overlay = CALayer()
        overlay.delegate = LoomActionlessDelegate.shared
        overlay.frame = plotRect
        insertSublayer(overlay, below: headerLayer)
        overlayLayer = overlay

        let line = CALayer()
        line.delegate = LoomActionlessDelegate.shared
        overlay.addSublayer(line)
        hoverLineLayer = line
        return line
    }

    private func renderTooltip(_ target: ChartTooltipTarget, plotRect pr: CGRect) {
        let scale = max(1, contentsScale)
        let tKey = TooltipKey(
            index: target.index,
            pieSum: target.pieSum,
            type: effectiveType,
            zoomable: options.zoomable || (effectiveType == .percent && options.zoomToPie),
            zoomed: isEffectivelyZoomed,
            options: options,
            visibleMask: visibleMask,
            themeIdentity: theme.identity,
            scale: scale
        )
        let tip = tooltipLayer ?? {
            let l = CALayer()
            l.delegate = LoomActionlessDelegate.shared
            l.zPosition = 20
            l.shadowColor = LoomTheme.rgb(0x000000)
            l.shadowOpacity = palette.tooltipShadowOpacity
            l.shadowRadius = 8
            l.shadowOffset = CGSize(width: 0, height: 2)
            addSublayer(l)
            tooltipLayer = l
            return l
        }()
        var size = tip.bounds.size
        if tKey != lastTooltipKey {
            lastTooltipKey = tKey
            let rendered = drawTooltipBitmap(tKey)
            tip.contents = rendered?.image
            tip.contentsScale = scale
            size = rendered?.size ?? .zero
        }
        tip.isHidden = tip.contents == nil
        guard !tip.isHidden else { return }
        tip.frame = target.frame(size: size, plotRect: pr, containerWidth: bounds.width, scale: scale)
    }

    private func drawTooltipBitmap(_ key: TooltipKey) -> (image: CGImage, size: CGSize)? {
        guard let content = ChartHoverOverlay.tooltipText(data: data, type: key.type, options: options, visibleMask: visibleMask, zoomed: key.zoomed,
                                                          index: key.index, pieSum: key.pieSum) else { return nil }
        let isGlass = options.style.isGlass
        let rowFont = ChartTextCache.font(size: 12, weight: .regular)
        let valueFont = isGlass ? LoomFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold) : ChartTextCache.font(size: 12, weight: .bold)
        let drawing = ChartTooltipDrawing(content, glass: isGlass) { text, bold in
            bold ? ceil(valueFont.width(of: text)) : ChartTextCache.measureWidth(text, size: 12, weight: .regular)
        }
        let layout = drawing.layout
        guard let box = ChartTooltipBox(size: layout.size, scale: key.scale),
              let bitmap = LoomBitmap(width: box.pixelWidth, height: box.pixelHeight, space: rasterSpace) else { return nil }
        let ctx = bitmap.context
        ctx.translateBy(x: 0, y: CGFloat(box.pixelHeight))
        ctx.scaleBy(x: key.scale, y: -key.scale)

        let bgPath = CGPath(roundedRect: box.outline, cornerWidth: layout.cornerRadius, cornerHeight: layout.cornerRadius, transform: nil)
        ctx.setFillColor(palette.tooltipBackground)
        ctx.addPath(bgPath)
        ctx.fillPath()
        ctx.setStrokeColor(palette.tooltipBorder)
        ctx.setLineWidth(1)
        ctx.addPath(bgPath)
        ctx.strokePath()

        func color(_ ink: ChartTooltipDrawing.Ink) -> CGColor {
            switch ink {
            case .text: return palette.text
            case .softText: return palette.text.copy(alpha: 0.75) ?? palette.text
            case .secondary: return palette.secondary
            case let .series(series): return palette.seriesColor(data.series[series], index: series, theme: theme)
            }
        }
        for mark in drawing.marks {
            switch mark {
            case let .text(text, bold, ink, baseline):
                ChartTextCache.draw(text, font: bold ? valueFont : rowFont, color: color(ink), in: ctx, at: baseline)
            case let .currency(currency, ink, origin):
                ChartTextCache.drawCurrencyIcon(currency, in: ctx, origin: origin, color: color(ink))
            }
        }
        guard let image = bitmap.makeImage() else { return nil }
        return (image, layout.size)
    }

    private func ensureAreaPool(count: Int) {
        while areaGradients.count < count {
            let gradient = CAGradientLayer()
            gradient.delegate = LoomActionlessDelegate.shared
            gradient.startPoint = CGPoint(x: 0.5, y: 0)
            gradient.endPoint = CGPoint(x: 0.5, y: 1)
            let mask = CAShapeLayer()
            mask.delegate = LoomActionlessDelegate.shared
            mask.fillColor = LoomTheme.rgb(0xFFFFFF)
            gradient.mask = mask
            plotLayer.insertSublayer(gradient, at: 0)
            areaGradients.append(gradient)
            areaMasks.append(mask)
        }
    }

    private func ensureShapePool(_ pool: inout [CAShapeLayer], count: Int, parent: CALayer) {
        while pool.count < count {
            let s = CAShapeLayer()
            s.delegate = LoomActionlessDelegate.shared
            parent.addSublayer(s)
            pool.append(s)
        }
        for i in count..<pool.count { pool[i].isHidden = true }
    }


    private func ensurePool(_ pool: inout [CALayer], count: Int, parent: CALayer) {
        while pool.count < count {
            let l = CALayer()
            l.delegate = LoomActionlessDelegate.shared
            parent.addSublayer(l)
            pool.append(l)
        }
    }

    static func reduceMotion() -> Bool {
        LoomMotionPreferences.reduceMotion
    }
}

extension CALayer {
    func shake(_ offsets: [Double], duration: CFTimeInterval, key: String) {
        let motion = CAKeyframeAnimation(keyPath: "transform.translation.x")
        motion.values = offsets
        motion.duration = duration
        add(motion, forKey: key)
    }
}

final class ChartSkeletonLayer: CALayer {
    private let shimmer = CAGradientLayer()
    private let maskShape = CAShapeLayer()
    private var lastKey: ChartSkeletonLayout?

    override init() {
        super.init()
        delegate = LoomActionlessDelegate.shared
        shimmer.delegate = LoomActionlessDelegate.shared
        maskShape.delegate = LoomActionlessDelegate.shared
        shimmer.startPoint = CGPoint(x: 0, y: 0.5)
        shimmer.endPoint = CGPoint(x: 1, y: 0.5)
        shimmer.locations = [0, 0.5, 1]
        shimmer.mask = maskShape
        addSublayer(shimmer)
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { nil }

    func configure(seriesCount: Int, palette: ChartPalette, animated: Bool) {
        let key = ChartSkeletonLayout(size: bounds.size, seriesCount: seriesCount, isDark: palette.isDark, animated: animated)
        guard lastKey != key else { return }
        lastKey = key

        shimmer.frame = bounds
        maskShape.frame = bounds
        shimmer.colors = [palette.skeletonBase, palette.skeletonShine, palette.skeletonBase]

        let path = CGMutablePath()
        key.roundedRects(width: bounds.width, measureTextWidth: { ChartTextCache.measureWidth($0, size: 14, weight: .medium) }) { rect, radius in
            path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
        }
        maskShape.path = path
        maskShape.fillColor = LoomTheme.rgb(ChartSkeletonShimmerSpec.maskFillRGB)

        shimmer.removeAnimation(forKey: ChartSkeletonShimmerSpec.animationKey)
        if animated {
            let anim = CABasicAnimation(keyPath: "locations")
            anim.fromValue = ChartSkeletonShimmerSpec.fromLocations
            anim.toValue = ChartSkeletonShimmerSpec.toLocations
            anim.duration = ChartSkeletonShimmerSpec.duration
            anim.repeatCount = .infinity
            shimmer.add(anim, forKey: ChartSkeletonShimmerSpec.animationKey)
        }
    }

    func stop() {
        lastKey = nil
        shimmer.removeAnimation(forKey: ChartSkeletonShimmerSpec.animationKey)
    }
}

extension LoomActionlessDelegate {
    static func layer() -> CALayer {
        let layer = CALayer()
        layer.delegate = shared
        return layer
    }
}
