import Foundation
import LoomCore

enum ChartHoverTarget {
    static func follow(_ point: CGPoint?, from old: Element?, hasCharts: Bool, hit: (CGPoint) -> (Element, CGPoint)?,
                       hover: (Element, CGPoint?) -> Void) -> Element? {
        guard hasCharts || old != nil else { return nil }
        let target = point.flatMap(hit)
        if let old, old !== target?.0 { hover(old, nil) }
        if let (chart, local) = target { hover(chart, local) }
        return target?.0
    }
}
