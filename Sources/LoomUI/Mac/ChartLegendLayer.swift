import Foundation
import LoomGeometry
import LoomCore

final class ChartLegendLayer: LoomLayer, ChartLegendDisplaying {
    private struct ChipLayers {
        let box = LoomActionlessDelegate.layer()
        let sheen = LoomCAGradient()
        let label = LoomActionlessDelegate.layer()

        init() {
            box.masksToBounds = true
            sheen.masksToBounds = true
            sheen.startPoint = CGPoint(x: 0.5, y: 0)
            sheen.endPoint = CGPoint(x: 0.5, y: 1)
            sheen.colors = ChartLegendChip.Sheen.stops.map { LoomTheme.rgb(0xFFFFFF, CGFloat($0.alpha)) }
            sheen.locations = ChartLegendChip.Sheen.stops.map { NSNumber(value: $0.at) }
            box.addSublayer(sheen)
            box.addSublayer(label)
        }
    }

    private let state = ChartLegendState()
    var series: [ChartSeries] { state.series }
    var visibleMask: [Bool] { state.visibleMask }
    private var options: ChartOptions { state.options }
    private var theme: LoomTheme = .light
    private var palette = ChartPalette(theme: .light)
    private var chips: [ChipLayers] = []
    private(set) var chipFrames: [CGRect] = []

    override func commonInit() {
        super.commonInit()
        delegate = LoomActionlessDelegate.shared
    }

    func reset() {
        state.reset()
        chipFrames = []
        for c in chips { c.box.removeFromSuperlayer() }
        chips.removeAll()
    }

    static func measure(_ element: Element, maxWidth: CGFloat) -> CGSize {
        ChartLegendState.measure(series: element.style.series, maxWidth: maxWidth, textWidth: measureTitle)
    }

    static func measureChart(_ element: Element, maxWidth: CGFloat) -> CGSize? {
        ChartLegendState.measureChart(options: element.style.chartOptions, maxWidth: maxWidth, textWidth: measureTitle)
    }

    private static func measureTitle(_ title: String) -> CGFloat {
        ChartTextCache.measureWidth(title, size: ChartLegendChipLayout.fontSize, weight: .medium)
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        self.theme = theme
        self.palette = ChartPalette(theme: theme)
        state.configure(series: s.series, visible: s.chartVisible, options: s.chartOptions)
        autoreleasepool { renderLegend() }
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        if LoomChartLegendLayerPlan.shouldRenderOnLayout(boundsWidth: bounds.width) {
            renderLegend()
        }
    }

    func renderLegend() {
        LoomLayerTransaction.begin(animated: false)
        defer { LoomLayerTransaction.commit() }

        let looks = ChartLegendChip.all(for: series, visible: visibleMask, width: bounds.width, glass: options.style.isGlass, dark: palette.isDark,
                                        measureTextWidth: Self.measureTitle)
        chipFrames = looks.map(\.frame)
        while chips.count < looks.count {
            let c = ChipLayers()
            addSublayer(c.box)
            chips.append(c)
        }
        for i in looks.count..<chips.count { chips[i].box.isHidden = true }

        let scale = LoomChartLegendLayerPlan.resolvedScale(contentsScale: contentsScale)
        for (i, look) in looks.enumerated() {
            let chip = chips[i]
            let color = palette.seriesColor(series[i], index: i, theme: theme)
            func shade(_ ink: ChartLegendChip.Ink) -> CGColor? {
                switch ink {
                case let .white(alpha): return LoomTheme.rgb(0xFFFFFF, CGFloat(alpha))
                case let .series(alpha): return alpha == 1 ? color : color.copy(alpha: CGFloat(alpha))
                }
            }
            chip.box.isHidden = false
            chip.box.frame = look.frame
            chip.box.cornerRadius = look.cornerRadius
            chip.box.borderWidth = look.borderWidth
            chip.box.borderColor = shade(look.border)
            chip.box.backgroundColor = look.isFilled ? color : nil
            chip.sheen.isHidden = look.sheen == nil
            if let sheen = look.sheen {
                chip.sheen.frame = sheen.frame
                chip.sheen.cornerRadius = sheen.cornerRadius
            }
            let img = ChartTextCache.label(look.title, size: ChartLegendChipLayout.fontSize, weight: .medium, color: shade(look.text) ?? color, scale: scale, space: rasterSpace)
            chip.label.contents = img?.image
            if let img {
                chip.label.contentsScale = scale
                let labelRect = ChartLegendChipLayout.labelFrame(chipWidth: look.frame.width, chipHeight: look.frame.height, labelWidth: img.size.width, labelHeight: img.size.height)
                chip.label.frame = CGRect(x: labelRect.origin.x, y: labelRect.origin.y, width: labelRect.width, height: labelRect.height)
            }
        }
    }

    func hitChip(at point: CGPoint) -> Int? {
        ChartLegendLayout.hit(at: point, frames: chipFrames)
    }

    func toggle(index: Int) -> [String]? { state.change(index, solo: false, display: self) }
    func solo(index: Int) -> [String]? { state.change(index, solo: true, display: self) }

    func shakeChip(at index: Int) {
        guard LoomChartLegendLayerPlan.canShakeChip(index: index, count: chips.count) else { return }
        chips[index].box.shake(ChartLegendChipLayout.shakeValues, duration: ChartLegendChipLayout.shakeDuration, key: ChartLegendChipLayout.shakeKey)
    }
}
