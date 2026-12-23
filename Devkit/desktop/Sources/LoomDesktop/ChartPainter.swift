import CLoomHost
import Foundation
import LoomCore

private extension Ink {
    init(_ tint: ChartTint) { self.init(rgb: tint.rgb, tint.alpha) }
}

extension Painter {
    private func tint(_ color: KeyPath<ChartColors, ChartTint>) -> Ink { Ink(ChartColors(dark: palette.isDark)[keyPath: color]) }

    private func ink(_ series: ChartSeries, _ index: Int) -> Ink {
        (palette.isDark ? palette.ink(series.darkColor) : nil) ?? palette.ink(series.color) ?? Ink(ChartColors.fallbackSeries(index))
    }

    private func label(_ text: String, _ size: Double, _ weight: String, _ ink: Ink, tabular: Bool = false) -> TextBlock {
        type.line(text, Face(family: Palette.system, size: size, weight: Palette.weight(weight), tabular: tabular), ink)
    }

    private func put(_ block: TextBlock, _ c: Canvas, x: CGFloat, y: CGFloat) {
        c.text(block, x: Double(x), y: Double(y), width: Double(block.size.width), align: .start)
    }

    private func put(_ block: TextBlock, _ c: Canvas, centered bounds: CGRect) {
        put(block, c, x: bounds.midX - block.size.width / 2, y: bounds.midY - block.size.height / 2)
    }

    private func trace(_ shape: ChartTrace, _ c: Canvas) {
        loom_path_begin()
        switch shape {
        case let .line(points), let .polygon(points):
            for (i, p) in points.enumerated() { if i == 0 { c.move(Double(p.x), Double(p.y)) } else { c.line(Double(p.x), Double(p.y)) } }
            if case .polygon = shape { loom_path_close() }
        case let .bars(rects):
            for r in rects {
                c.move(Double(r.minX), Double(r.minY))
                c.line(Double(r.maxX), Double(r.minY))
                c.line(Double(r.maxX), Double(r.maxY))
                c.line(Double(r.minX), Double(r.maxY))
                loom_path_close()
            }
        }
    }

    private func paint(_ shape: ChartShape, _ plane: ChartPlane, _ c: Canvas, highlighting: Bool = false) {
        let ink = ink(plane.data.series[shape.seriesIndex], shape.seriesIndex).faded(c.alpha)
        let paint = ChartSeriesPaint(type: plane.type, weight: plane.weights[shape.seriesIndex], highlighting: highlighting)
        if let fillOpacity = paint.fillOpacity, let underlay = shape.underlay, case let .polygon(points) = underlay,
           let top = points.map(\.y).min(), top < plane.size.height {
            trace(underlay, c)
            loom_gradient(180)
            loom_gradient_stop(0, ink.faded(fillOpacity * ChartSeriesPaint.fillAlpha * Double(1 - max(0, top) / plane.size.height)).packed)
            loom_gradient_stop(1, ink.opaque(0).packed)
            loom_path_fill(ink.packed, false)
        }
        trace(shape.path, c)
        if case .line = shape.path {
            let width = plane.isPreview ? ChartSeriesPaint.previewLineWidth(plane.type) : ChartSeriesPaint.lineWidth
            loom_path_stroke(ink.faded(paint.opacity).packed, Float(Double(width) * c.t.magnitude), paint.isMitered ? 0 : 1, paint.isMitered ? 0 : 1)
        } else {
            loom_path_fill(ink.faded(paint.opacity).packed, false)
        }
        guard let highlight = shape.highlight else { return }
        trace(highlight, c)
        loom_path_fill(ink.packed, false)
    }

    func chart(_ e: Element, _ c: Canvas, _ bounds: CGRect) {
        let state = ChartState.of(e)
        guard bounds.width > 1, bounds.height > 1 else { return }
        guard let fading = state.fading(at: time, still: reducesMotion || PressFades.areInstant) else { return chart(e, state, hovered: hovered, c, bounds) }
        var old = c, new = c
        old.alpha *= 1 - fading.progress
        new.alpha *= fading.progress
        chart(e, fading.picture, hovered: nil, old, bounds)
        chart(e, state, hovered: hovered, new, bounds)
        again(1.0 / 60)
    }

    private func chart(_ e: Element, _ state: ChartState, hovered: Element?, _ c: Canvas, _ bounds: CGRect) {
        let options = state.options
        state.zoomOut = .zero
        state.tooltip = nil
        if !options.error.isEmpty {
            let text = type.line(options.error, Face(family: Palette.system, size: 13, weight: 400), palette.ink(nil, "secondary"), width: Double(max(1, bounds.width - 32)))
            return put(text, c, centered: bounds)
        }
        if options.loading { return skeleton(options, c, bounds) }
        state.reducesMotion = reducesMotion
        state.scale = max(1, scale)
        let plot = state.frame(bounds.size, at: time), area = plot.area
        let target = state.hover(at: hovered === e ? chartPointer : nil, in: plot)
        if state.isMoving { again(1.0 / 60) }
        c.clipping(area.insetBy(dx: -16, dy: -1), Radii()) { c in
            var c = c
            c.t = Affine.translation(Double(area.minX), Double(area.minY)).then(c.t)
            let highlighting = target != nil && (plot.plane.type == .bars || plot.plane.type == .stackedBars)
            for shape in plot.shapes(hovered: target) { self.paint(shape, plot.plane, c, highlighting: highlighting) }
            if plot.plane.type == .pie { self.pie(plot, state, c) }
        }
        if plot.plane.type != .pie { axes(plot, state, c) }
        if options.header { header(plot, state, c, bounds) }
        guard let target else { return }
        if plot.plane.type == .pie {
            tooltip(plot, state, target, at: area.width / 4, c, bounds)
        } else if let overlay = plot.overlay(state, at: target) {
            marks(overlay, state, area, c)
            tooltip(plot, state, target, at: area.minX + overlay.x, c, bounds)
        }
    }

    private func pie(_ plot: ChartPlot, _ state: ChartState, _ c: Canvas) {
        let pops = state.motion.piePop, layout = ChartPieLayout(size: plot.area.size), reach = Double(layout.sliceRadius)
        for (i, slice) in plot.slices.enumerated() {
            let sector = layout.sector(slice, sliceCount: plot.slices.count, pop: i < pops.count ? pops[i] : 0)
            let x = Double(sector.center.x), y = Double(sector.center.y)
            let count = max(1, Int(((slice.endAngle - slice.startAngle) / (.pi / 4)).rounded(.up))), turn = (slice.endAngle - slice.startAngle) / Double(count), k = 4 / 3 * tan(turn / 4) * reach
            loom_path_begin()
            c.move(x, y)
            c.line(x + cos(slice.startAngle) * reach, y + sin(slice.startAngle) * reach)
            for part in 0..<count {
                let a = slice.startAngle + Double(part) * turn, b = a + turn
                c.cubic(x + cos(a) * reach - sin(a) * k, y + sin(a) * reach + cos(a) * k, x + cos(b) * reach + sin(b) * k, y + sin(b) * reach - cos(b) * k, x + cos(b) * reach, y + sin(b) * reach)
            }
            loom_path_close()
            loom_path_fill(ink(state.data.series[slice.seriesIndex], slice.seriesIndex).faded(c.alpha).packed, false)
            guard let place = sector.label else { continue }
            let text = label(slice.percentText, Double(place.fontSize), "bold", Ink(1, 1, 1))
            put(text, c, x: place.center.x - text.size.width / 2, y: place.center.y - text.size.height / 2)
        }
    }

    private func axes(_ plot: ChartPlot, _ state: ChartState, _ c: Canvas) {
        let area = plot.area, plane = plot.plane, options = state.options, series = state.data.series, colors = ChartColors(dark: palette.isDark)
        let axes = ChartValueAxes(type: plane.type, dualAxis: options.dualAxis, seriesCount: series.count, leftVisible: state.mask.first ?? true,
                                  left: plane.left, right: plane.right, leftTicks: plot.leftTicks, rightTicks: plot.rightTicks,
                                  currency: options.currency, plotRect: area, scale: max(1, scale))
        for line in axes.lines { c.fill(line, Ink(colors[axes.line])) }
        c.fill(axes.baseline, Ink(colors[axes.baselineLine]))
        let gray = palette.ink(nil, "secondary")
        for column in [axes.left, axes.right] {
            let ink = column.seriesIndex.map { self.ink(series[$0], $0) } ?? gray
            for tick in column.ticks {
                let text = label(tick.label, 11, "regular", ink), layout = ChartAxisLabelLayout(textSize: text.size, hasIcon: !column.currency.isEmpty)
                guard let frame = column.labelFrame(tick, size: layout.size) else { continue }
                if !column.currency.isEmpty { coin(column.currency, c, x: frame.minX + layout.iconOrigin.x, y: frame.minY + layout.iconOrigin.y, ink) }
                put(text, c, x: frame.minX + layout.textX, y: frame.minY + 0.5)
            }
        }
        for tick in plot.xTicks {
            let text = label(tick.label, 11, "regular", gray), layout = ChartAxisLabelLayout(textSize: text.size, hasIcon: false)
            let frame = ChartAxisLayout.xTickLabelFrame(value: tick.x, plotXMin: plane.data.xMin - ChartPlane.leading(plane.data, plane.type), xMax: plane.data.xMax,
                                                        visibleRange: plane.range, plotRect: area, labelSize: layout.size)
            put(text, c, x: frame.minX + layout.textX, y: frame.minY + 0.5)
        }
    }

    private func header(_ plot: ChartPlot, _ state: ChartState, _ c: Canvas, _ bounds: CGRect) {
        if !plot.title.isEmpty { put(label(plot.title, 14, "bold", palette.ink(nil, "text")), c, centered: CGRect(x: 0, y: -1, width: bounds.width, height: ChartHeaderLayout.height)) }
        guard state.isZoomed else { return }
        let layout = ChartHeaderLayout(options: state.options), text = label(layout.zoomLabel, 12, "semibold", palette.ink(nil, layout.glass ? "text" : "accent"))
        let button = ChartHeaderLayout.zoomFrames(size: text.size).button
        if layout.glass { c.fill(button, Radii(Double(button.height / 2)), tint(\.zoomOutBackground), border: Double(layout.borderWidth), borderInk: tint(\.zoomOutBorder)) }
        put(text, c, centered: button)
        state.zoomOut = button
    }

    private func marks(_ overlay: ChartPlotOverlay, _ state: ChartState, _ area: CGRect, _ c: Canvas) {
        if let line = overlay.crosshairFrame { c.fill(line.offsetBy(dx: area.minX, dy: area.minY), tint(\.baseLine)) }
        let stroke = ChartPlotOverlay.bulletLineWidth
        for bullet in overlay.bullets {
            let frame = bullet.frame.offsetBy(dx: area.minX, dy: area.minY).insetBy(dx: -stroke / 2, dy: -stroke / 2)
            c.fill(frame, Radii(Double(frame.width / 2)), palette.ink(nil, "card"), border: Double(stroke), borderInk: ink(state.data.series[bullet.seriesIndex], bullet.seriesIndex))
        }
    }

    private func tooltip(_ plot: ChartPlot, _ state: ChartState, _ index: Int, at anchor: CGFloat, _ c: Canvas, _ bounds: CGRect) {
        let options = state.options, glass = options.style.isGlass, kind = plot.plane.type, series = state.data.series
        let content = kind == .pie
            ? ChartTooltip(data: state.data, options: options, zoomed: state.isZoomed, pieSeries: plot.slices[index].seriesIndex, sum: plot.slices[index].sum)
            : ChartTooltip(data: state.data, type: kind, options: options, visible: state.mask, zoomed: state.isZoomed, index: index)
        guard let content else { return }
        func write(_ text: String, _ bold: Bool, _ ink: Ink) -> TextBlock { label(text, 12, bold ? "bold" : "regular", ink, tabular: bold && glass) }
        func ink(_ role: ChartTooltipDrawing.Ink) -> Ink {
            switch role {
            case .text: palette.ink(nil, "text")
            case .softText: palette.ink(nil, "text").faded(0.75)
            case .secondary: palette.ink(nil, "secondary")
            case let .series(i): self.ink(series[i], i)
            }
        }
        let drawing = ChartTooltipDrawing(content, glass: glass) { $0.isEmpty ? 0 : write($0, $1, ink(.text)).size.width }
        let layout = drawing.layout
        let x = ChartTooltipLayout.originX(anchor: anchor, width: layout.size.width, containerWidth: bounds.width)
        let box = CGRect(origin: CGPoint(x: x.rounded(.down), y: plot.area.minY + 5), size: layout.size)
        state.tooltip = box
        let radius = Double(layout.cornerRadius)
        c.shadow(box, radius: radius, dx: 0, dy: 2, blur: 8, tint(\.tooltipShadow))
        c.fill(box, Radii(radius), palette.ink(nil, "card").faded(ChartColors(dark: palette.isDark).tooltipOpacity), border: 1, borderInk: tint(\.tooltipBorder))
        for mark in drawing.marks {
            switch mark {
            case let .text(text, bold, role, baseline):
                let block = write(text, bold, ink(role))
                put(block, c, x: box.minX + baseline.x, y: box.minY + baseline.y - CGFloat(block.baselines.first ?? 0))
            case let .currency(currency, role, origin):
                coin(currency, c, x: box.minX + origin.x, y: box.minY + origin.y, ink(role))
            }
        }
    }

    private func coin(_ currency: String, _ c: Canvas, x: CGFloat, y: CGFloat, _ ink: Ink) {
        guard let icon = ChartCurrencyIcon(currency: currency) else { return }
        var c = c
        c.t = Affine.translation(Double(x), Double(y)).then(c.t)
        loom_path_begin()
        var last = CGPoint.zero
        for step in icon.outlines.joined() {
            switch step {
            case let .move(point):
                c.move(Double(point.x), Double(point.y))
                last = point
            case let .line(point):
                c.line(Double(point.x), Double(point.y))
                last = point
            case let .curve(point, control):
                c.cubic(Double(last.x + (control.x - last.x) * 2 / 3), Double(last.y + (control.y - last.y) * 2 / 3),
                        Double(point.x + (control.x - point.x) * 2 / 3), Double(point.y + (control.y - point.y) * 2 / 3), Double(point.x), Double(point.y))
                last = point
            case .close: loom_path_close()
            }
        }
        switch icon.paint {
        case let .stroke(width): loom_path_stroke(ink.faded(c.alpha).packed, Float(Double(width) * c.t.magnitude), 0, 1)
        case let .fill(tint): loom_path_fill(Ink(tint).faded(c.alpha).packed, false)
        }
    }

    private func skeleton(_ options: ChartOptions, _ c: Canvas, _ bounds: CGRect) {
        let base = tint(\.skeletonBase), shine = tint(\.skeletonShine), animated = options.animated && !reducesMotion
        let phase = animated ? time.truncatingRemainder(dividingBy: 1.35) / 1.35 * 2 - 0.5 : 0.5
        func bone(_ rect: CGRect, _ radius: Double) {
            func ink(_ x: CGFloat) -> Ink { base.mixed(shine, max(0, 1 - abs(Double(x / bounds.width) - phase) * 2)) }
            let from = rect.minX / bounds.width, to = rect.maxX / bounds.width
            let bends = [phase - 0.5, phase, phase + 0.5].filter { $0 > Double(from) && $0 < Double(to) }.map { CGFloat($0) }
            let stops = ([from] + bends + [to]).map { (at: Double(($0 - from) / (to - from)), ink: ink($0 * bounds.width)) }
            c.fill(rect, Radii(radius).clamped(rect.size), nil, gradient: Gradient(stops: stops, angle: 90))
        }
        let layout = ChartSkeletonLayout(size: bounds.size, seriesCount: options.skeletonSeries, isDark: palette.isDark, animated: animated)
        layout.roundedRects(width: bounds.width, measureTextWidth: { type.line($0, Typesetter.chip, Ink(0, 0, 0)).size.width }) { bone($0, Double($1)) }
        if animated { again(1.0 / 60) }
    }

    func chartPreview(_ e: Element, _ c: Canvas, _ bounds: CGRect) {
        let state = ChartState.of(e), glass = state.options.style.isGlass
        let area = ChartState.preview(bounds.size), radii = Radii(Double(ChartPreviewLayout.cornerRadius(style: state.options.style)))
        guard bounds.width > 1, bounds.height > 1 else { return }
        state.scale = max(1, scale)
        let chrome = ChartPreviewLayout.selectionChrome(in: area, range: state.range, style: state.options.style)
        c.clipping(area, radii) { c in
            if let miniature = state.miniature(area.size) {
                var inner = c
                inner.t = Affine.translation(Double(area.minX), Double(area.minY)).then(c.t)
                for shape in miniature.shapes { self.paint(shape, miniature.plane, inner) }
            }
            let shade = self.palette.ink(nil, "track").opaque(glass ? Double(ChartPreviewChrome.glassTintAlpha) : 0.4)
            for frame in [chrome.leftTintFrame, chrome.rightTintFrame] { c.fill(frame.offsetBy(dx: area.minX, dy: area.minY), radii, shade) }
        }
        c.fill(chrome.frameRect, radii, nil, border: 1.5, borderInk: tint(\.previewFrame))
        let handles = ChartPreviewChrome.handleAppearance(isGlass: glass, isDark: palette.isDark), round = Double(handles.cornerRadius), rim = handles.usesLightBorder ? 1.0 : 0
        for handle in [chrome.leftHandleFrame, chrome.rightHandleFrame] {
            let rect = handle.insetBy(dx: ChartPreviewLayout.handlePadding, dy: ChartPreviewLayout.handlePadding).offsetBy(dx: chrome.frameRect.minX, dy: chrome.frameRect.minY)
            c.shadow(rect, radius: round, dx: 0, dy: Double(-ChartPreviewChrome.shadowOffsetY), blur: Double(ChartPreviewChrome.shadowRadius), Ink(0, 0, 0, Double(handles.shadowOpacity)))
            c.fill(rect, Radii(round), glass ? tint(\.previewHandle) : Ink(1, 1, 1), border: Double(handles.borderWidth), borderInk: Ink(rim, rim, rim, Double(handles.borderAlpha)))
        }
    }

    func chartLegend(_ e: Element, _ c: Canvas, _ bounds: CGRect) {
        let legend = ChartLegend.of(e), state = legend.state
        let chips = ChartLegendChip.all(for: state.series, visible: state.visibleMask, width: bounds.width, glass: state.options.style.isGlass, dark: palette.isDark) {
            type.line($0, Typesetter.chip, Ink(0, 0, 0)).size.width
        }
        for (i, chip) in chips.enumerated() {
            let ink = ink(state.series[i], i), frame = chip.frame.offsetBy(dx: legend.shift(i, at: time), dy: 0)
            func shade(_ role: ChartLegendChip.Ink) -> Ink {
                switch role {
                case let .white(alpha): return Ink(1, 1, 1, alpha)
                case let .series(alpha): return ink.faded(alpha)
                }
            }
            c.fill(frame, Radii(Double(chip.cornerRadius)), chip.isFilled ? ink : nil, border: Double(chip.borderWidth), borderInk: shade(chip.border))
            if let sheen = chip.sheen {
                let gradient = Gradient(stops: [(0, Ink(1, 1, 1, 0.24)), (0.6, Ink(1, 1, 1, 0)), (1, Ink(1, 1, 1, 0))], angle: 180)
                c.fill(sheen.frame.offsetBy(dx: frame.minX, dy: frame.minY), Radii(Double(sheen.cornerRadius)), nil, gradient: gradient)
            }
            put(type.line(chip.title, Typesetter.chip, shade(chip.text)), c, centered: frame)
        }
        if legend.isShaking { again(1.0 / 60) }
    }
}
