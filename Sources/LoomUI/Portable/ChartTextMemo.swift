import Foundation
import LoomCore
import LoomGeometry

enum ChartFontWeightCode: Int {
    case regular = 0
    case medium = 1
    case semibold = 2
    case bold = 3
}

struct ChartTextWidthKey: Hashable {
    let text: String
    let sizeTenths: Int
    let weightRaw: Int

    init(text: String, size: CGFloat, weightRaw: Int) {
        self.text = text
        self.sizeTenths = Int(exactly: (size * 10).rounded()) ?? 0
        self.weightRaw = weightRaw
    }
}

struct ChartLabelKey<Color: Hashable, Space: Hashable>: Hashable {
    let text: ChartTextWidthKey
    let color: Color
    let scale: CGFloat
    let currencyIcon: String
    let space: Space
    let maxWidth: CGFloat

    init(text: ChartTextWidthKey, color: Color, scale: CGFloat, currencyIcon: String, space: Space, maxWidth: CGFloat = .infinity) {
        self.text = text
        self.color = color
        self.scale = scale.isFinite ? max(1, scale) : 1
        self.currencyIcon = currencyIcon
        self.space = space
        self.maxWidth = maxWidth
    }
}

struct ChartLabelRaster: Equatable {
    let size: CGSize
    let width: Int
    let height: Int
    let baseline: CGPoint
    let iconOrigin: CGPoint

    init?(text: LoomLineMetrics, hasIcon: Bool, scale: CGFloat) {
        let layout = ChartAxisLabelLayout(textSize: CGSize(width: text.width, height: text.ascent + text.descent), hasIcon: hasIcon)
        guard let width = Int(exactly: ceil(layout.size.width * scale)), width > 0,
              let height = Int(exactly: ceil(layout.size.height * scale)), height > 0 else { return nil }
        self.size = layout.size
        self.width = width
        self.height = height
        self.baseline = CGPoint(x: layout.textX, y: ceil(text.ascent) + 0.5)
        self.iconOrigin = layout.iconOrigin
    }
}

final class ChartTextMemo<Key: Hashable, Value> {
    private final class Entry {
        let value: Value
        let bytes: Int
        var used: Int

        init(value: Value, bytes: Int, used: Int) {
            self.value = value
            self.bytes = bytes
            self.used = used
        }
    }

    private let byteLimit: Int
    private let countLimit: Int
    private let size: (Value) -> Int
    private var entries: [Key: Entry] = [:]
    private var clock = 0
    private(set) var bytes = 0
    var count: Int { entries.count }

    init(byteLimit: Int = .max, countLimit: Int, bytes size: @escaping (Value) -> Int = { _ in 0 }) {
        self.byteLimit = byteLimit
        self.countLimit = countLimit
        self.size = size
    }

    func value(for key: Key, make: () -> Value?) -> Value? {
        clock += 1
        if let entry = entries[key] {
            entry.used = clock
            return entry.value
        }
        guard let value = make() else { return nil }
        let added = size(value)
        guard added <= byteLimit else { return value }
        entries[key] = Entry(value: value, bytes: added, used: clock)
        bytes += added
        if bytes > byteLimit || entries.count > countLimit { dropLeastRecentlyUsed() }
        return value
    }

    private func dropLeastRecentlyUsed() {
        let byteTarget = byteLimit - byteLimit / 4, countTarget = countLimit - countLimit / 4
        for (key, entry) in entries.sorted(by: { $0.value.used < $1.value.used }).dropLast() {
            guard bytes > byteTarget || entries.count > countTarget else { return }
            entries[key] = nil
            bytes -= entry.bytes
        }
    }

    func removeAll() {
        entries.removeAll()
        bytes = 0
    }
}
