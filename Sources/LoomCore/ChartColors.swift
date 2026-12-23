import Foundation

public struct ChartTint: Equatable {
    public let rgb: UInt32
    public let alpha: Double

    public init(_ rgb: UInt32, _ alpha: Double = 1) {
        self.rgb = rgb
        self.alpha = alpha
    }
}

public struct ChartColors: Equatable {
    private static let series: [UInt32] = [
        0x3497ED, 0xF34C44, 0x4BD964, 0xFAC737, 0xAF52DE, 0xFF9500, 0x30B0C7, 0xFF2D55
    ]

    public let gridLine: ChartTint
    public let baseLine: ChartTint
    public let barGridLine: ChartTint
    public let tooltipBorder: ChartTint
    public let tooltipOpacity: Double
    public let tooltipShadow: ChartTint
    public let previewFrame: ChartTint
    public let previewHandle: ChartTint
    public let zoomOutBackground: ChartTint
    public let zoomOutBorder: ChartTint
    public let skeletonBase: ChartTint
    public let skeletonShine: ChartTint

    public init(dark: Bool) {
        func pick(_ light: ChartTint, _ night: ChartTint) -> ChartTint { dark ? night : light }
        gridLine = pick(ChartTint(0x182D3B, 0.10), ChartTint(0x8596AB, 0.20))
        baseLine = pick(ChartTint(0x182D3B, 0.35), ChartTint(0xBACCE1, 0.45))
        barGridLine = pick(ChartTint(0x252529, 0.20), ChartTint(0xBACCE1, 0.45))
        tooltipBorder = pick(ChartTint(0x000000, 0.08), ChartTint(0xFFFFFF, 0.14))
        tooltipOpacity = dark ? 0.94 : 0.96
        tooltipShadow = pick(ChartTint(0x000000, 0.14), ChartTint(0x000000, 0.35))
        previewFrame = pick(ChartTint(0xCAD4DE), ChartTint(0x354659))
        previewHandle = pick(ChartTint(0xFFFFFF, 0.94), ChartTint(0x000000, 0.34))
        zoomOutBackground = pick(ChartTint(0x000000, 0.06), ChartTint(0xFFFFFF, 0.12))
        zoomOutBorder = pick(ChartTint(0x000000, 0.08), ChartTint(0xFFFFFF, 0.16))
        skeletonBase = pick(ChartTint(0x000000, 0.06), ChartTint(0xFFFFFF, 0.07))
        skeletonShine = pick(ChartTint(0x000000, 0.12), ChartTint(0xFFFFFF, 0.16))
    }

    public static func fallbackSeries(_ index: Int) -> ChartTint {
        ChartTint(series[index % series.count])
    }

    public static func ink<Ink>(of series: ChartSeries, at index: Int, dark: Bool, resolve: (ColorRef) -> Ink?, tint: (ChartTint) -> Ink) -> Ink {
        if dark, let ink = series.darkColor.flatMap(resolve) { return ink }
        return series.color.flatMap(resolve) ?? tint(fallbackSeries(index))
    }
}
