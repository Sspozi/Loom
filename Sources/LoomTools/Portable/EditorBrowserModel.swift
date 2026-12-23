import Foundation

protocol EditorBrowserEntry {
    var title: String { get }
    var subtitle: String { get }
    var section: String { get }
}

struct EditorBrowserModel<Item: EditorBrowserEntry> {
    enum Row: Equatable {
        case header(String, Int)
        case item(Int)
    }

    let items: [Item]
    private var shown: [Int]
    private(set) var rows: [Row] = []
    private(set) var collapsedSections: Set<String> = []
    private(set) var filterQuery = ""

    init(items: [Item]) {
        self.items = items
        shown = Array(items.indices)
        rebuildRows()
    }

    var showsEmptySearch: Bool { shown.isEmpty && !items.isEmpty }

    func isCollapsed(_ section: String) -> Bool { filterQuery.isEmpty && collapsedSections.contains(section) }

    mutating func clickHeader(_ section: String) -> Bool {
        guard filterQuery.isEmpty else { return false }
        toggle(section)
        return true
    }

    mutating func toggle(_ section: String) {
        if !collapsedSections.insert(section).inserted { collapsedSections.remove(section) }
        rebuildRows()
    }

    private mutating func rebuildRows() {
        rows = []
        var sectionCounts: [String: Int] = [:]
        for i in shown { sectionCounts[items[i].section, default: 0] += 1 }
        var section: String?
        for i in shown {
            let sec = items[i].section
            if !sec.isEmpty && sec != section {
                rows.append(.header(sec, sectionCounts[sec] ?? 0))
            }
            section = sec
            if !isCollapsed(sec) {
                rows.append(.item(i))
            }
        }
    }

    func row(of index: Int) -> Int? {
        rows.firstIndex { if case let .item(i) = $0 { return i == index } else { return false } }
    }

    mutating func applySearchFilter(_ raw: String) -> (count: String?, reload: Bool) {
        let previousQuery = filterQuery.lowercased()
        filterQuery = raw
        let query = raw.lowercased()
        guard query != previousQuery else { return (nil, false) }
        let matches = items.indices.filter { query.isEmpty || items[$0].title.lowercased().contains(query) || items[$0].subtitle.lowercased().contains(query) || items[$0].section.lowercased().contains(query) }
        let filterModeChanged = query.isEmpty != previousQuery.isEmpty
        let count: String?
        if filterModeChanged || matches.count != shown.count {
            count = query.isEmpty ? "\(items.count)" : "\(matches.count)/\(items.count)"
        } else {
            count = nil
        }
        guard matches != shown || (filterModeChanged && !collapsedSections.isEmpty) else { return (count, false) }
        shown = matches
        rebuildRows()
        return (count, true)
    }
}
