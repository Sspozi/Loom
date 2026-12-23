import Foundation
import LoomGeometry
import LoomCore

struct ChartPalette {
    let isDark: Bool
    let text: CGColor
    let secondary: CGColor
    let accent: CGColor
    let card: CGColor
    let background: CGColor
    let separator: CGColor
    let surface: CGColor
    let gridLine: CGColor
    let baseLine: CGColor
    let barGridLine: CGColor
    let hoverLine: CGColor
    let tooltipBackground: CGColor
    let tooltipBorder: CGColor
    let tooltipShadowOpacity: Float
    let previewTint: CGColor
    let previewFrame: CGColor
    let previewHandle: CGColor
    let zoomOutBackground: CGColor
    let zoomOutBorder: CGColor
    let skeletonBase: CGColor
    let skeletonShine: CGColor

    init(theme: LoomTheme) {
        self.isDark = theme.isDark
        self.text = theme.color(nil, default: "text")
        self.secondary = theme.color(nil, default: "secondary")
        self.accent = theme.color(nil, default: "accent")
        self.card = theme.color(nil, default: "card")
        self.background = theme.color(nil, default: "background")
        self.separator = theme.color(nil, default: "separator")
        self.surface = theme.color(nil, default: "surface")
        let colors = ChartColors(dark: theme.isDark)
        self.gridLine = LoomTheme.rgb(colors.gridLine)
        self.baseLine = LoomTheme.rgb(colors.baseLine)
        self.barGridLine = LoomTheme.rgb(colors.barGridLine)
        self.hoverLine = baseLine
        self.tooltipBackground = card.copy(alpha: CGFloat(colors.tooltipOpacity)) ?? card
        self.tooltipBorder = LoomTheme.rgb(colors.tooltipBorder)
        self.tooltipShadowOpacity = Float(colors.tooltipShadow.alpha)
        let track = theme.color(nil, default: "track")
        self.previewTint = track.copy(alpha: LoomChartTextCacheRuntimePlan.previewTintAlpha) ?? track
        self.previewFrame = LoomTheme.rgb(colors.previewFrame)
        self.previewHandle = LoomTheme.rgb(colors.previewHandle)
        self.zoomOutBackground = LoomTheme.rgb(colors.zoomOutBackground)
        self.zoomOutBorder = LoomTheme.rgb(colors.zoomOutBorder)
        self.skeletonBase = LoomTheme.rgb(colors.skeletonBase)
        self.skeletonShine = LoomTheme.rgb(colors.skeletonShine)
    }

    subscript(line: ChartAxisLine) -> CGColor {
        switch line {
        case .grid: return gridLine
        case .barGrid: return barGridLine
        case .baseline: return baseLine
        }
    }

    func seriesColor(_ s: ChartSeries, index: Int, theme: LoomTheme) -> CGColor {
        if isDark, let dark = s.darkColor, let c = theme.colorOrNil(dark) { return c }
        if let light = s.color, let c = theme.colorOrNil(light) { return c }
        return LoomTheme.rgb(ChartColors.fallbackSeries(index))
    }
}

private extension LoomTheme {
    static func rgb(_ tint: ChartTint) -> CGColor { rgb(tint.rgb, CGFloat(tint.alpha)) }
}

enum ChartTextCache {
    static let labels = ChartTextMemo<ChartLabelKey<CGColor, CGColorSpace>, (image: CGImage, size: CGSize)>(byteLimit: 8 << 20, countLimit: 1024) {
        $0.image.rasterByteCount
    }
    private static let widths = ChartTextMemo<ChartTextWidthKey, CGFloat>(countLimit: 1024)

    static func font(size: CGFloat, weight: LoomFontWeight, rounded: Bool = false) -> LoomFont {
        let base = LoomFont.systemFont(ofSize: size, weight: weight)
        if LoomChartTextCacheRuntimePlan.shouldRoundFont(rounded: rounded), let f = base.loomRounded(size: size) {
            return f
        }
        return base
    }

    private static func textKey(_ text: String, size: CGFloat, weight: LoomFontWeight) -> ChartTextWidthKey {
        let code: ChartFontWeightCode
        switch weight {
        case .medium: code = .medium
        case .semibold: code = .semibold
        case .bold: code = .bold
        default: code = .regular
        }
        return ChartTextWidthKey(text: text, size: size, weightRaw: code.rawValue)
    }

    static func measureWidth(_ text: String, size: CGFloat, weight: LoomFontWeight) -> CGFloat {
        widths.value(for: textKey(text, size: size, weight: weight)) {
            ceil(LoomCoreTextBackend.line(text, font: font(size: size, weight: weight)).metrics.inkWidth)
        } ?? 0
    }

    static func label(
        _ text: String,
        size: CGFloat,
        weight: LoomFontWeight,
        color: CGColor,
        scale: CGFloat,
        space: CGColorSpace,
        currencyIcon: String = "",
        maxWidth: CGFloat = .infinity
    ) -> (image: CGImage, size: CGSize)? {
        guard LoomChartTextCacheRuntimePlan.shouldRenderLabel(text) else { return nil }
        let key = ChartLabelKey(text: textKey(text, size: size, weight: weight), color: color, scale: scale, currencyIcon: currencyIcon, space: space, maxWidth: maxWidth)
        return labels.value(for: key) {
            let face = font(size: size, weight: weight)
            var line = LoomCoreTextBackend.line(text, font: face, ink: color)
            if line.metrics.inkWidth + 2 > maxWidth {
                let token = LoomCoreTextBackend.line("\u{2026}", font: face, ink: color)
                line = LoomCoreTextBackend.truncated(line, width: max(0, maxWidth - 2), 0, token: token) ?? token
            }
            guard let raster = ChartLabelRaster(text: line.metrics, hasIcon: !currencyIcon.isEmpty, scale: key.scale),
                  let bitmap = LoomBitmap(width: raster.width, height: raster.height, space: space) else { return nil }
            let ctx = bitmap.context
            ctx.translateBy(x: 0, y: CGFloat(raster.height))
            ctx.scaleBy(x: key.scale, y: -key.scale)
            ctx.setShouldAntialias(true)
            ctx.setShouldSmoothFonts(true)

            if !currencyIcon.isEmpty {
                drawCurrencyIcon(currencyIcon, in: ctx, origin: raster.iconOrigin, color: color)
            }
            line.draw(in: ctx, at: raster.baseline)
            guard let image = bitmap.makeImage() else { return nil }
            return (image, raster.size)
        }
    }

    static func draw(_ text: String, font: LoomFont, color: CGColor, in ctx: CGContext, at baseline: CGPoint) {
        LoomCoreTextBackend.line(text, font: font, ink: color).draw(in: ctx, at: baseline)
    }

    static func drawCurrencyIcon(_ currency: String, in ctx: CGContext, origin: CGPoint, color: CGColor) {
        guard let icon = ChartCurrencyIcon(currency: currency) else { return }
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        for outline in icon.outlines {
            for step in outline {
                switch step {
                case let .move(point): ctx.move(to: point)
                case let .line(point): ctx.addLine(to: point)
                case let .curve(point, control): ctx.addQuadCurve(to: point, control: control)
                case .close: ctx.closePath()
                }
            }
            switch icon.paint {
            case let .stroke(width):
                ctx.setStrokeColor(color)
                ctx.setLineWidth(width)
                ctx.setLineJoin(.round)
                ctx.strokePath()
            case let .fill(tint):
                ctx.setFillColor(LoomTheme.rgb(tint))
                ctx.fillPath()
            }
        }
        ctx.restoreGState()
    }

    static func clear() {
        labels.removeAll()
        widths.removeAll()
    }
}

extension ChartSiblings {
    static func find(from element: Element) -> (chart: ChartLayer?, preview: ChartPreviewLayer?, legend: ChartLegendLayer?) {
        find(from: element, chartLayer: { $0.renderObject as? ChartLayer }, previewLayer: { $0.renderObject as? ChartPreviewLayer },
             legendLayer: { $0.renderObject as? ChartLegendLayer })
    }
}
