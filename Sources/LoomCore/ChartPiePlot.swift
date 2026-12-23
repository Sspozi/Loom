import Foundation

public enum ChartPiePlot {
    public struct Label: Equatable {
        public let text: String
        public let fontSize: CGFloat
        public let center: CGPoint

        public func origin(size: CGSize) -> CGPoint {
            CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        }
    }

    public struct Piece: Equatable {
        public let seriesIndex: Int
        public let center: CGPoint
        public let radius: CGFloat
        public let startAngle: Double
        public let endAngle: Double
        public let label: Label?
    }

    public static func slices(data: ChartData, zoom: ChartPieZoom?, visible: [Bool], weights: [Double], range: ClosedRange<Double>) -> [ChartPieSlice] {
        ChartMath.pieSlices(data: zoom?.data ?? data, visible: visible, weights: weights, range: range, selectedIndex: zoom?.selectedIndex)
    }

    public static func pieces(_ slices: [ChartPieSlice], size: CGSize, pops: [Double]) -> [Piece] {
        let layout = ChartPieLayout(size: size)
        return slices.enumerated().map { index, slice in
            let sector = layout.sector(slice, sliceCount: slices.count, pop: pops.indices.contains(index) ? pops[index] : 0)
            return Piece(
                seriesIndex: slice.seriesIndex, center: sector.center, radius: layout.sliceRadius,
                startAngle: slice.startAngle, endAngle: slice.endAngle,
                label: sector.label.map { Label(text: slice.percentText, fontSize: $0.fontSize, center: $0.center) }
            )
        }
    }
}
