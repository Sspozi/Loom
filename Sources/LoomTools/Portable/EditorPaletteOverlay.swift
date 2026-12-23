import Foundation
import LoomCore

public struct EditorPaletteEntry: Equatable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let icon: String
    public let shortcut: String
    public let keywords: String

    public init(id: String, title: String, subtitle: String = "", icon: String = "command", shortcut: String = "", keywords: String = "") {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.shortcut = shortcut
        self.keywords = keywords
    }
}

struct EditorPaletteState {
    private var allEntries: [EditorPaletteEntry] = []
    private(set) var filtered: [EditorPaletteEntry] = []
    private(set) var selectedIndex = 0

    mutating func setEntries(_ entries: [EditorPaletteEntry]) {
        allEntries = entries
    }

    mutating func applyFilter(_ raw: String) {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        filtered = bestMatches(for: query)
        selectedIndex = 0
    }

    @discardableResult
    mutating func move(_ delta: Int) -> Bool {
        guard !filtered.isEmpty else { return false }
        let count = filtered.count
        let base = ((selectedIndex % count) + count) % count
        let offset = base + (delta % count)
        selectedIndex = offset < 0 ? offset + count : (offset >= count ? offset - count : offset)
        return true
    }

    @discardableResult
    mutating func select(_ index: Int) -> Bool {
        guard filtered.indices.contains(index) else { return false }
        selectedIndex = index
        return true
    }

    var selection: EditorPaletteEntry? {
        guard filtered.indices.contains(selectedIndex) else { return nil }
        return filtered[selectedIndex]
    }

    static func frame(in parent: CGRect) -> CGRect {
        let width: CGFloat = min(560, max(420, parent.width * 0.44))
        let height: CGFloat = min(400, max(240, parent.height * 0.52))
        let x = parent.midX - width / 2
        let y = parent.maxY - height - 76
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private func bestMatches(for query: String) -> [EditorPaletteEntry] {
        let limit = 80
        guard !query.isEmpty else { return Array(allEntries.prefix(limit)) }

        typealias Match = (score: Int, index: Int)
        func precedes(_ lhs: Match, _ rhs: Match) -> Bool {
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return allEntries[lhs.index].title.localizedCaseInsensitiveCompare(allEntries[rhs.index].title) == .orderedAscending
        }

        var best: [Match] = []
        for (index, entry) in allEntries.enumerated() {
            let score = Self.matchScore(query: query, entry: entry)
            guard score > 0 else { continue }
            let match: Match = (score, index)
            if best.count < limit {
                best.append(match)
                if best.count == limit { best.sort(by: precedes) }
                continue
            }
            guard precedes(match, best[limit - 1]) else { continue }
            var lower = 0
            var upper = precedes(match, best[0]) ? 0 : limit - 1
            while lower < upper {
                let mid = (lower + upper) / 2
                if precedes(match, best[mid]) { upper = mid } else { lower = mid + 1 }
            }
            best.removeLast()
            best.insert(match, at: lower)
        }
        if best.count < limit { best.sort(by: precedes) }
        return best.map { allEntries[$0.index] }
    }

    private static func matchScore(query: String, entry: EditorPaletteEntry) -> Int {
        let title = entry.title.lowercased()
        if title == query { return 1000 }
        if title.hasPrefix(query) { return 700 }
        if title.contains(query) { return 500 }
        let subtitle = entry.subtitle.lowercased()
        let keywords = entry.keywords.lowercased()
        if subtitle.contains(query) || keywords.contains(query) { return 300 }
        if fuzzyContains(haystack: title + " " + subtitle + " " + keywords, needle: query) { return 120 }
        return 0
    }

    private static func fuzzyContains(haystack: String, needle: String) -> Bool {
        var idx = haystack.startIndex
        for ch in needle {
            guard let found = haystack[idx...].firstIndex(of: ch) else { return false }
            idx = haystack.index(after: found)
        }
        return true
    }

    var items: [Value] {
        filtered.map { entry in
            .record(LoomRecord([
                "id": .string(entry.id),
                "title": .string(entry.title),
                "subtitle": .string(entry.subtitle),
                "icon": .string(entry.icon),
                "shortcut": .string(entry.shortcut),
            ]))
        }
    }
}
