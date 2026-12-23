import Foundation
import LoomCore

struct LoomSegmentsLabels: Equatable {
    let titles: [String]
    let icons: [[String]]
    let compact: Bool
    let compactStyle: LoomCompactSegmentStyle?

    init(_ element: Element, themed: LoomCompactSegmentStyle?) {
        let style = element.style
        let options = LoomSegmentOption.read(style.steps)
        titles = options.map(\.title)
        icons = options.map(\.icons)
        compact = style.compact
        let takesThemedStyle = style.compact && !style.overlapping && style.backdrop == .null && options.allSatisfy(\.icons.isEmpty)
        compactStyle = takesThemedStyle ? themed : nil
    }

    func font(_ base: FontSpec) -> FontSpec {
        var font = base
        font.style = nil
        font.monospaced = nil
        font.digits = nil
        font.lineHeightBits = 0
        font.size = compactStyle?.fontSize ?? (compact ? 13 : 14)
        font.weight = "medium"
        return font
    }
}
