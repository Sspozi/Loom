public struct ChartChoice: Equatable {
    public let movesSiblings: Bool
    public let isReported: Bool

    public static func range(in preview: Element, chart: Element?, showsPie: Bool) -> ChartChoice {
        let binding = preview.style.chartRangeBinding
        guard !showsPie else { return ChartChoice(movesSiblings: true, isReported: false) }
        return ChartChoice(movesSiblings: chart?.style.chartRangeBinding == binding, isReported: binding != nil || preview.style.onChange != nil)
    }

    public static func series(in legend: Element) -> ChartChoice {
        let isBound = legend.style.chartVisibleBinding != nil
        return ChartChoice(movesSiblings: !isBound, isReported: isBound || legend.style.onChange != nil)
    }
}
