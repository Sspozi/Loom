import LoomGeometry

public struct GridGeometry: Equatable {
    public var columns: Int
    public var cellWidth: CGFloat
    public var spacing: CGFloat
    public var rowSpacing: CGFloat
    public var width: CGFloat
    public var cellHeight: CGFloat

    public static func of(_ e: Element, width: CGFloat) -> GridGeometry {
        let s = e.storedStyle
        let spacing = s.spacing ?? 8
        let rowSpacing = s.rowSpacing ?? spacing
        var w = width.isFinite ? width : CGFloat(s.columns) * 80 + spacing * CGFloat(s.columns - 1)
        if let fixed = s.width, fixed.isFinite { w = min(w, max(0, fixed - s.padding.horizontal)) }
        var n = s.columns
        if s.minCellWidth > 0 {
            let pitch = s.minCellWidth + spacing
            let columns = pitch == 0 ? 1 : (w + spacing) / pitch
            n = Int(min(64, max(1, columns)))
        }
        let cell = max(0, (w - spacing * CGFloat(n - 1)) / CGFloat(n))
        return GridGeometry(columns: n, cellWidth: cell, spacing: spacing, rowSpacing: rowSpacing, width: w, cellHeight: s.cellHeight)
    }

    @inline(__always)
    public func x(column: Int) -> CGFloat { CGFloat(column) * (cellWidth + spacing) }
}

extension Array where Element: Comparable {
    @inline(__always)
    func upperBound(of value: Element) -> Int {
        var lo = 0
        var hi = count
        while lo < hi {
            let mid = lo + ((hi - lo) >> 1)
            if self[mid] <= value { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    @inline(__always)
    func lowerBound(of value: Element) -> Int {
        var lo = 0
        var hi = count
        while lo < hi {
            let mid = lo + ((hi - lo) >> 1)
            if self[mid] < value { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}

extension Element {
    @inline(__always)
    public var isLazyGrid: Bool { gridGeometry != nil && isLazy }

    package var isLazyGridCell: Bool {
        guard let list = layoutParent, list.kind == .list else { return false }
        return list.children.first?.isLazyGrid == true
    }

    public func gridSectionStart(_ i: Int) -> (start: Int, header: Bool) {
        guard let s = sectionRows, !s.isEmpty else { return (0, false) }
        let a = s.upperBound(of: i)
        guard a > 0 else { return (0, false) }
        let h = s[a - 1]
        return h == i ? (i, true) : (h + 1, false)
    }

    public func gridColumn(_ i: Int) -> Int? {
        guard let g = gridGeometry else { return nil }
        let (start, header) = gridSectionStart(i)
        return header ? nil : (i - start) % g.columns
    }

    public func gridRowStart(_ i: Int) -> Int {
        guard let g = gridGeometry else { return i }
        let (start, header) = gridSectionStart(i)
        return header ? i : start + (i - start) / g.columns * g.columns
    }

    public func gridCellRect(_ i: Int) -> CGRect? {
        guard let g = gridGeometry, i >= 0, i < rowOffsets.count, rowHeights.count == rowOffsets.count else { return nil }
        guard let col = gridColumn(i) else {
            return CGRect(x: 0, y: rowOffsets[i], width: g.width, height: headerHeight(at: i))
        }
        let h = LayoutEngine.measured(rowHeights[i]) ? rowHeights[i] : rowHeightEstimate
        return CGRect(x: g.x(column: col), y: rowOffsets[i], width: g.cellWidth, height: h)
    }

    public func lazyIndex(atMain y: CGFloat) -> Int? {
        let offsets = rowOffsets
        guard !offsets.isEmpty, offsets.count == rowCount else { return nil }
        return max(0, offsets.upperBound(of: y) - 1)
    }

    public func gridIndex(at p: CGPoint) -> Int? {
        guard let g = gridGeometry else { return nil }
        let offsets = rowOffsets
        guard offsets.count == rowCount, let first = offsets.first else { return nil }
        let last = max(0, offsets.upperBound(of: p.y < first ? first : p.y) - 1)
        let (section, header) = gridSectionStart(last)
        if header { return last }
        let start = last - (last - section) % g.columns
        let pitch = g.cellWidth + g.spacing
        guard pitch != 0, !p.x.isNaN else { return start }
        let col = Int(min(CGFloat(g.columns - 1), max(0, (p.x + g.spacing / 2) / pitch)))
        return min(start + col, last)
    }
}

struct GridSectionCursor {
    private let headers: [Int]
    private var start = 0
    private var end: Int

    init(_ headers: [Int]) {
        self.headers = headers
        end = headers.first ?? Int.max
    }

    mutating func isHeader(_ index: Int) -> Bool {
        if index == end { return true }
        if index < start || index > end {
            let next = headers.upperBound(of: index)
            start = next == 0 ? 0 : headers[next - 1] + 1
            end = next == headers.count ? Int.max : headers[next]
        }
        return index < start
    }

    mutating func column(_ index: Int, columns: Int) -> Int? {
        isHeader(index) ? nil : (index - start) % columns
    }

    mutating func hasSibling(atLeast height: CGFloat, for index: Int, columns: Int, heights: [CGFloat]) -> Bool {
        guard let column = column(index, columns: columns) else { return false }
        let first = index - column
        let limit = min(first + columns, end, heights.count)
        for i in first..<limit where i != index && heights[i] >= height { return true }
        return false
    }
}

struct GridAnchor {
    let scrollID: ObjectIdentifier
    let offset: CGFloat
    var candidates: [(row: Element?, key: Value?, index: Int, y: CGFloat)] = []
}

extension Element {
    func captureGridAnchor(editing: Bool) {
        let s = lazyState
        guard offsetsValid, s.rowsPlaced, rowCount > 0,
              s.rowOffsets.count == rowCount, s.rowHeights.count == rowCount,
              let grid = layoutParent, let (scroll, y, _) = LayoutEngine.contentTop(grid),
              !scroll.sticksToBottom else { return }
        let offset = scroll.scrollOffset.y
        if let anchor = s.gridAnchor {
            guard anchor.offset != offset, s.reflowFrom == Int.max, s.placeFrom == Int.max,
                  !children.contains(where: { $0.subtreeNeedsLayout }) else { return }
            s.gridAnchor = nil
        }
        let top = offset - y - grid.storedStyle.padding.top
        guard offset > 0.5, offset <= scroll.maxScrollOffset, top >= 0, top < totalHeight else { return }
        var anchor = GridAnchor(scrollID: ObjectIdentifier(scroll), offset: offset)
        let first = gridRowStart(max(0, s.rowOffsets.upperBound(of: top) - 1))
        let end = top + scroll.frame.height
        var i = first
        while i < rowCount && s.rowOffsets[i] < end {
            let h = s.rowHeights[i]
            let height = LayoutEngine.measured(h) ? h : rowHeightEstimate
            if height > 0.5, s.rowOffsets[i] + height > top + 0.5, !gridSectionStart(i).header {
                let row = s.lazyRows?[i]
                if row != nil || !editing {
                    anchor.candidates.append((row, row?.key, i, s.rowOffsets[i] - top))
                    if !editing { break }
                }
            }
            i += 1
        }
        guard !anchor.candidates.isEmpty else { return }
        s.gridAnchor = anchor
    }

    func restoreGridAnchor() {
        let s = lazyState
        guard let anchor = s.gridAnchor else { return }
        s.gridAnchor = nil
        guard let grid = layoutParent, let (scroll, y, _) = LayoutEngine.contentTop(grid),
              ObjectIdentifier(scroll) == anchor.scrollID, scroll.scrollOffset.y == anchor.offset,
              !scroll.sticksToBottom else { return }
        guard let first = anchor.candidates.first, !s.rowOffsets.isEmpty else { return }
        var index = min(first.index, s.rowOffsets.count - 1)
        var screenY = first.y
        for candidate in anchor.candidates {
            let i = candidate.row?.locals.last?.asInt ?? candidate.index
            guard s.rowOffsets.indices.contains(i), candidate.row == nil || (s.lazyRows?[i] === candidate.row && candidate.row?.key == candidate.key) else { continue }
            index = i
            screenY = candidate.y
            break
        }
        let target = y + grid.storedStyle.padding.top + s.rowOffsets[index] - screenY
        if target != anchor.offset {
            scroll.scrollOffset.y = target
            scroll.touched = true
        }
    }
}

extension Element {
    func unsettledChildren() -> [Element] {
        let rows = storedChildren
        var found: [Element] = []
        for i in rows.indices where rows[i].subtreeNeedsLayout { found.append(rows[i]) }
        return found
    }
}

extension LayoutEngine {
    func gridHeight(_ c: Element, _ i: Int, estimate: CGFloat) -> CGFloat {
        let h = c.lazyState.rowHeights[i]
        return LayoutEngine.measured(h) ? h : estimate
    }

    func fillGrid(_ c: Element, from: Int, _ g: GridGeometry) {
        let s = c.lazyState
        let n = s.rowHeights.count
        if s.rowOffsets.count != n { s.rowOffsets = [CGFloat](repeating: 0, count: n) }
        guard n > 0 else {
            c.totalHeight = 0
            return
        }
        let estimate = g.cellHeight > 0 ? g.cellHeight : c.rowHeightEstimate
        let headerEstimate = s.estimatedHeaderHeight > 0 ? s.estimatedHeaderHeight : estimate
        let rowStart = from <= 0 ? 0 : c.gridRowStart(min(from, n - 1))
        var y: CGFloat = 0
        if rowStart > 0 {
            let prevStart = c.gridRowStart(rowStart - 1)
            let prevHeader = prevStart == rowStart - 1 && c.gridSectionStart(prevStart).header
            var h: CGFloat = 0
            for k in prevStart..<rowStart {
                h = max(h, gridHeight(c, k, estimate: prevHeader ? headerEstimate : estimate))
            }
            y = s.rowOffsets[prevStart] + h + g.rowSpacing
        }
        let sections = s.sectionRows ?? []
        let firstSection = sections.lowerBound(of: rowStart)
        let cols = g.columns
        let uniform = g.cellHeight > 0
        do {
            let hs = s.rowHeights
            var os: [CGFloat] = []
            swap(&os, &s.rowOffsets)
            defer { swap(&os, &s.rowOffsets) }
            var i = rowStart
            for section in firstSection...sections.count {
                let end = section == sections.count ? n : sections[section]
                if uniform && end == n {
                    let pitch = g.cellHeight + g.rowSpacing
                    let rows = (n - i + cols - 1) / cols
                    var start = i
                    for row in 0..<rows {
                        let stop = min(start + cols, n)
                        let offset = i == 0 ? CGFloat(row) * pitch : y + CGFloat(row) * pitch
                        for k in start..<stop { os[k] = offset }
                        start = stop
                    }
                    y += CGFloat(rows) * pitch
                    break
                }
                while i < end {
                    let stop = min(i + cols, end)
                    if uniform {
                        for k in i..<stop { os[k] = y }
                        y += g.cellHeight + g.rowSpacing
                        i = stop
                        continue
                    }
                    var rowH: CGFloat = 0
                    while i < stop {
                        os[i] = y
                        let h = hs[i]
                        rowH = max(rowH, LayoutEngine.measured(h) ? h : estimate)
                        i += 1
                    }
                    y += rowH + g.rowSpacing
                }
                if i < n {
                    os[i] = y
                    let h = hs[i]
                    y += (LayoutEngine.measured(h) ? h : headerEstimate) + g.rowSpacing
                    i += 1
                }
            }
        }
        c.totalHeight = max(0, y - g.rowSpacing)
        s.hasFullGridOffsets = uniform && rowStart == 0 && !sections.isEmpty
    }

    private func resizeGridCells(_ s: ScrollState, height: CGFloat) {
        var heights: [CGFloat] = []
        swap(&heights, &s.rowHeights)
        let sections = s.sectionRows ?? []
        var start = 0
        for section in 0...sections.count {
            let end = section == sections.count ? heights.count : sections[section]
            for i in start..<end {
                heights[i] = LayoutEngine.measured(heights[i]) ? height : 0
            }
            start = end + 1
        }
        swap(&heights, &s.rowHeights)
    }

    func lazyGrid(_ e: Element, _ c: Element, _ inner: CGSize, place: Bool, origin: CGPoint) -> CGSize {
        let g = GridGeometry.of(e, width: inner.width)
        let s = c.lazyState
        let count = s.lazyRows?.count ?? 0
        if s.rowHeights.count != count { s.replaceRowHeights([CGFloat](repeating: 0, count: count)) }
        let prev = s.grid
        let geometryChanged = prev != g
        if geometryChanged {
            if prev != nil { c.captureGridAnchor(editing: false) }
            s.grid = g
        }
        let uniform = g.cellHeight > 0
        if uniform && geometryChanged { s.estimatedRowHeight = g.cellHeight }
        let fixedAxis = uniform && prev.map { $0.columns == g.columns && $0.rowSpacing == g.rowSpacing && $0.cellHeight == g.cellHeight } == true
        let headers = s.sectionRows ?? []
        let hasSections = !headers.isEmpty
        var sections = GridSectionCursor(headers)
        let axisUnchanged = fixedAxis && !hasSections
        let refillAll = (!axisUnchanged && geometryChanged) || !c.offsetsValid || s.rowOffsets.count != count
        let cellProposal = CGSize(width: g.cellWidth, height: uniform ? g.cellHeight : .infinity)
        let headerProposal = CGSize(width: g.width, height: .infinity)
        let cellsChanged = geometryChanged || !s.rowsPlaced || s.placedWidth != g.width || s.placedProposal != cellProposal
        let full = refillAll || cellsChanged || (place && s.placedOrigin != origin)
        if full { s.invalidateCreatedRange() }
        let measureAll = refillAll || !s.rowsPlaced
        var band = visibleBand(e, horizontal: false)
        let measureBand = (c.offsetsValid && s.rowOffsets.count == count && (prev?.columns ?? g.columns) == g.columns) ? band : nil
        var changedFrom = Int.max
        let estimate0 = c.estimatedRowHeight
        let headerEstimate0 = c.estimatedHeaderHeight
        let estimate = uniform ? g.cellHeight : (estimate0 > 0 ? estimate0 : 44)
        let headerEstimate = headerEstimate0 > 0 ? headerEstimate0 : estimate
        let unsettled = measureAll ? c.children : c.unsettledChildren()
        for row in unsettled {
            guard let i = row.locals.last?.asInt, i >= 0, i < count else { continue }
            let header = hasSections && sections.isHeader(i)
            let rowEstimate = header ? headerEstimate : estimate
            if let b = measureBand, row !== s.pinnedRow {
                let y0 = s.rowOffsets[i]
                let h0 = gridHeight(c, i, estimate: rowEstimate)
                if y0 + h0 < b.lo || y0 > b.hi {
                    if place {
                        row.needsLayout = true
                        row.subtreeNeedsLayout = true
                    }
                    markDeferred(c)
                    continue
                }
            }
            if place && !refillAll && !row.subtreeNeedsLayout && LayoutEngine.measured(s.rowHeights[i]) { continue }
            var h: CGFloat = 0
            if uniform && !header {
                h = g.cellHeight
            } else {
                for rc in row.layoutChildren { h += size(rc, header ? headerProposal : cellProposal).height }
            }
            if header {
                if c.estimatedHeaderHeight == 0 && h > 0 { c.estimatedHeaderHeight = h }
            } else if c.estimatedRowHeight == 0 && h > 0 {
                c.estimatedRowHeight = h
            }
            let old = s.rowHeights[i]
            let measured = LayoutEngine.measured(old)
            if !measured || old != h {
                if measured { rowsResized = true }
                s.setRowHeight(i, LayoutEngine.stored(h))
                if i < changedFrom, measured || h != rowEstimate {
                    if measured && !uniform && !refillAll && sections.hasSibling(atLeast: max(old, h), for: i, columns: g.columns, heights: s.rowHeights) { continue }
                    changedFrom = i
                }
            }
        }
        if uniform, let prev, prev.cellHeight != g.cellHeight {
            resizeGridCells(s, height: g.cellHeight)
        }
        if (estimate0 == 0 && c.estimatedRowHeight != 0) || (headerEstimate0 == 0 && c.estimatedHeaderHeight != 0) { changedFrom = 0 }
        let forced = c.reflowFrom
        if forced != Int.max {
            changedFrom = min(changedFrom, forced)
            c.reflowFrom = Int.max
            c.reflowThrough = -1
        }
        let reuseOffsets = refillAll && fixedAxis && s.hasFullGridOffsets && c.offsetsValid
            && s.rowOffsets.count == count && changedFrom == Int.max
        if refillAll { changedFrom = 0 }
        if changedFrom != Int.max {
            s.invalidateCreatedRange()
            if !reuseOffsets {
                fillGrid(c, from: changedFrom, g)
                c.offsetsValid = true
                listWalks += 1
            }
            s.placeFrom = min(s.placeFrom, c.gridRowStart(min(changedFrom, max(0, count - 1))))
            if !place && !e.needsLayout {
                e.needsLayout = true
                var p = e.parent
                while let a = p, !a.subtreeNeedsLayout {
                    a.subtreeNeedsLayout = true
                    p = a.parent
                }
            }
        }
        if place {
            if s.gridAnchor != nil {
                c.restoreGridAnchor()
                band = visibleBand(e, horizontal: false)
            }
            let offsets = s.rowOffsets
            let start = full ? 0 : s.placeFrom
            let placeEstimate = uniform ? g.cellHeight : (c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44)
            let placeHeaderEstimate = c.estimatedHeaderHeight > 0 ? c.estimatedHeaderHeight : placeEstimate
            for row in full || start != Int.max ? c.children : unsettled {
                guard let i = row.locals.last?.asInt, i >= 0, i < count else { continue }
                guard full || i >= start || row.subtreeNeedsLayout else { continue }
                let col = hasSections ? sections.column(i, columns: g.columns) : i % g.columns
                if let b = band, row !== s.pinnedRow {
                    let y0 = offsets[i]
                    let h0 = gridHeight(c, i, estimate: col == nil ? placeHeaderEstimate : placeEstimate)
                    if y0 + h0 < b.lo || y0 > b.hi {
                        row.needsLayout = true
                        row.subtreeNeedsLayout = true
                        markDeferred(c)
                        continue
                    }
                }
                let x = origin.x + (col.map { g.x(column: $0) } ?? 0)
                let w = col == nil ? g.width : g.cellWidth
                var y = origin.y + offsets[i]
                for rc in row.layoutChildren {
                    let sz = size(rc, col == nil ? headerProposal : cellProposal)
                    let r = CGRect(x: x, y: y, width: rc.storedStyle.width == nil ? w : min(sz.width, w), height: sz.height)
                    if !LayoutEngine.settled(rc, r) { self.place(rc, r) }
                    y += sz.height
                }
                row.subtreeNeedsLayout = false
                row.needsLayout = false
            }
            s.rowsPlaced = true
            s.placeFrom = Int.max
            s.placedOrigin = origin
            s.placedWidth = g.width
            s.placedProposal = cellProposal
        }
        return CGSize(width: g.width, height: c.totalHeight)
    }

    func eagerGrid(_ e: Element, _ inner: CGSize, place: Bool, origin: CGPoint) -> CGSize {
        let g = GridGeometry.of(e, width: inner.width)
        let cells = e.layoutChildren
        let proposal = CGSize(width: g.cellWidth, height: g.cellHeight > 0 ? g.cellHeight : .infinity)
        var y: CGFloat = 0
        var k = 0
        while k < cells.count {
            let end = min(cells.count, k + g.columns)
            var h: CGFloat = 0
            for j in k..<end { h = max(h, g.cellHeight > 0 ? g.cellHeight : size(cells[j], proposal).height) }
            if place {
                for j in k..<end {
                    let sz = size(cells[j], proposal)
                    let c = cells[j]
                    let w = c.storedStyle.width == nil ? g.cellWidth : min(sz.width, g.cellWidth)
                    self.place(c, CGRect(x: origin.x + g.x(column: j - k), y: origin.y + y, width: w, height: sz.height))
                }
            }
            y += h + g.rowSpacing
            k = end
        }
        return CGSize(width: g.width, height: cells.isEmpty ? 0 : max(0, y - g.rowSpacing))
    }
}

extension Element {
    public var unrealisedRevealId: String? {
        guard kind == .hscroll else { return nil }
        let id = style.text
        guard !id.isEmpty, revealed.id != id, LayoutEngine.descendant(of: self, id: id) == nil else { return nil }
        return id
    }
}
