import LoomGeometry
import Foundation

public struct Dirty: OptionSet {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let paint = Dirty(rawValue: 1)
    public static let layout = Dirty(rawValue: 2)
    public static let children = Dirty(rawValue: 4)
    public static let created = Dirty(rawValue: 8)
    public static let inserted = Dirty(rawValue: 16)
    public static let opacity = Dirty(rawValue: 32)
    public static let transform = Dirty(rawValue: 64)
    static let paintLayout = Dirty(rawValue: 3)
    public static let moved = Dirty(rawValue: 128)
    public static let motion: Dirty = [.opacity, .transform]
    public static let unpainted: Dirty = [.opacity, .transform, .moved]
}

private enum RevealRowLookup {
    case candidate(LoomFieldSite)
    case indexed([String: Int])
    case unavailable
}

final class ScrollState {
    fileprivate var revealRowLookup: RevealRowLookup?

    func setRowHeight(_ i: Int, _ h: CGFloat) {
        var list: [CGFloat] = []
        swap(&list, &rowHeights)
        list[i] = h
        swap(&list, &rowHeights)
    }

    func replaceRowHeights(_ heights: [CGFloat]) {
        var list = heights
        swap(&list, &rowHeights)
    }

    var insetTop: CGFloat = 0
    var insetBottom: CGFloat = 0
    var contentSize: CGSize = CGSize.zero
    var renderedRange: Range<Int> = 0..<0
    var createdRange: Range<Int> = 0..<0
    var createdLo: CGFloat = 0
    var createdHi: CGFloat = -1
    var scrollOffset: CGPoint = CGPoint.zero
    var lazyRows: [Element?]? = nil
    var isRegisteredLazyList = false
    var realizedLo: Int = Int.max
    var realizedHi: Int = -1
    var realizedKnown = false
    var rowsPlaced = false
    var hasFullGridOffsets = false
    var placedOrigin = CGPoint.zero
    var placedWidth: CGFloat = 0
    var placedProposal = CGSize.zero
    var placeFrom = Int.max
    var placeThrough = -1
    var rowOffsets: [CGFloat] = [] {
        didSet { hasFullGridOffsets = false }
    }
    var rowHeights: [CGFloat] = [] {
        didSet { hasFullGridOffsets = false }
    }
    var estimatedRowHeight: CGFloat = 0
    var estimatedHeaderHeight: CGFloat = 0
    var offsetsValid: Bool = false
    var offsetsPlaced: Bool = false
    var totalHeight: CGFloat = 0 {
        didSet { hasFullGridOffsets = false }
    }
    var listBase: CGFloat = 0
    var choice: Int = 0
    var displayOrder: [Int]? = nil
    var revealed: String? = nil
    var revealedWidth: CGFloat = 0
    var revealFromX: CGFloat = .nan
    var pagerOffset: CGFloat = 0
    var pagerShown: Int = -1
    var pagerKeep: Int = -1
    var pagerShift: CGFloat = 0
    var insertedSpan: ClosedRange<Int>? = nil
    var reflowFrom: Int = Int.max
    var reflowThrough: Int = -1
    var stickyRows: [Int]? = nil
    var sectionRows: [Int]? = nil {
        didSet { hasFullGridOffsets = false }
    }
    var grid: GridGeometry? = nil
    var gridAnchor: GridAnchor?
    var fixedStickyRows: [Int] = []
    var pinnedRow: Element? = nil
    var pinnedOffset: CGFloat = 0
    var boundaries: [LayoutBoundary] = []
    var heldLayouts: [Element] = []
    var measuresPages = false
    var sticksToBottom = true
    var contentLead: CGFloat = 0
    var elastic = false
    var resizeDeferred = false

    func invalidateCreatedRange() {
        createdRange = 0..<0
        createdLo = 0
        createdHi = -1
    }

    func excludeCreated(_ rows: Range<Int>) {
        guard createdRange.overlaps(rows) else { return }
        let before = createdRange.lowerBound..<Swift.max(createdRange.lowerBound, rows.lowerBound)
        let after = Swift.min(createdRange.upperBound, rows.upperBound)..<createdRange.upperBound
        createdRange = before.count >= after.count ? before : after
        createdLo = 0
        createdHi = -1
    }

    func resetForReuse() {
        revealRowLookup = nil
        insetTop = 0
        insetBottom = 0
        contentSize = CGSize.zero
        renderedRange = 0..<0
        createdRange = 0..<0
        createdLo = 0
        createdHi = -1
        scrollOffset = CGPoint.zero
        realizedKnown = false
        rowsPlaced = false
        hasFullGridOffsets = false
        placedOrigin = CGPoint.zero
        placedWidth = 0
        placedProposal = CGSize.zero
        placeFrom = Int.max
        placeThrough = -1
        rowOffsets = []
        estimatedRowHeight = 0
        offsetsValid = false
        offsetsPlaced = false
        totalHeight = 0
        listBase = 0
        choice = 0
        displayOrder = nil
        revealed = nil
        revealedWidth = 0
        revealFromX = .nan
        pagerOffset = 0
        pagerShown = -1
        pagerKeep = -1
        pagerShift = 0
        insertedSpan = nil
        reflowFrom = Int.max
        reflowThrough = -1
        stickyRows = nil
        sectionRows = nil
        grid = nil
        gridAnchor = nil
        fixedStickyRows = []
        pinnedRow = nil
        pinnedOffset = 0
        boundaries = []
        heldLayouts = []
        measuresPages = false
        sticksToBottom = true
        contentLead = 0
        elastic = false
        resizeDeferred = false
    }
}

extension Element {
    @inline(__always)
    static func withEach(_ elements: [Element], _ body: (borrowing Element) -> Void) {
        if #available(macOS 10.14.4, *) {
            let slice = elements[...]
            let span = slice.span
            for i in span.indices {
                body(span[i])
            }
            return
        }
        for element in elements {
            body(element)
        }
    }
}

struct LayoutBoundary {
    static let limit = 8192
    static let keptCapacity = 256
    let element: Element
    let saved: SavedMeasures
}

struct UnownedElement {
    unowned let element: Element
}

public final class ElementLink {
    fileprivate var target: UnownedElement?

    fileprivate init(_ element: Element) {
        target = UnownedElement(element: element)
    }

    public var element: Element? { target?.element }
}

public final class Element {
    private var scroll: ScrollState?
    public var fitsChoice: Int {
        get { scroll?.choice ?? 0 }
        set { if newValue != 0 || scroll != nil { scrollState.choice = newValue } }
    }
    public var contentInsetTop: CGFloat {
        get {
            if case let .record(r) = storedStyle.contentInsets, let top = r["top"].flatMap(Style.finite) { return top }
            return scroll?.insetTop ?? 0
        }
        set { scrollState.insetTop = newValue }
    }
    public var contentInsetBottom: CGFloat {
        get {
            if case let .record(r) = storedStyle.contentInsets, let bottom = r["bottom"].flatMap(Style.finite) { return bottom }
            return scroll?.insetBottom ?? 0
        }
        set { scrollState.insetBottom = newValue }
    }
    public var hasStyleContentInsets: Bool {
        if case .record = storedStyle.contentInsets { return true }
        return false
    }
    public var styleScrollerInsets: (top: CGFloat, bottom: CGFloat)? {
        guard case let .record(r) = storedStyle.scrollerInsets else { return nil }
        return (r["top"].flatMap(Style.finite) ?? 0, r["bottom"].flatMap(Style.finite) ?? 0)
    }
    public var anchorsBottom: Bool { kind == .scroll && style.anchor.asString == "bottom" }
    public var sticksToBottom: Bool {
        get { anchorsBottom && (scroll?.sticksToBottom ?? true) }
        set { if anchorsBottom { scrollState.sticksToBottom = newValue } }
    }
    public var maxScrollOffset: CGFloat { max(0, contentSize.height - frame.height) }
    public var elasticOffsets: Bool {
        get { scroll?.elastic ?? false }
        set { if newValue || scroll != nil { scrollState.elastic = newValue } }
    }
    public var contentLead: CGFloat {
        get { scroll?.contentLead ?? 0 }
        set { if newValue != 0 || scroll != nil { scrollState.contentLead = newValue } }
    }
    public var resizeDeferred: Bool {
        get { scroll?.resizeDeferred ?? false }
        set { if newValue || scroll != nil { scrollState.resizeDeferred = newValue } }
    }
    var boundaryCount: Int { scroll?.boundaries.count ?? 0 }
    var pendingBoundaries: [Element] { scroll?.boundaries.map(\.element) ?? [] }

    func adoptBoundaries(_ b: inout [LayoutBoundary]) {
        let s = scrollState
        if s.boundaries.isEmpty {
            swap(&s.boundaries, &b)
        } else {
            s.boundaries.append(contentsOf: b)
            b.removeAll(keepingCapacity: b.capacity <= LayoutBoundary.keptCapacity)
        }
    }

    func takeBoundaries(_ b: inout [LayoutBoundary]) {
        if let s = scroll { swap(&s.boundaries, &b) }
    }

    func returnBoundaries(_ b: inout [LayoutBoundary]) {
        b.removeAll(keepingCapacity: b.capacity <= LayoutBoundary.keptCapacity)
        if let s = scroll, s.boundaries.isEmpty { swap(&s.boundaries, &b) }
    }

    var heldLayouts: [Element] {
        get { scroll?.heldLayouts ?? [] }
        set { if !newValue.isEmpty || scroll != nil { scrollState.heldLayouts = newValue } }
    }
    var measuresPages: Bool {
        get { scroll?.measuresPages ?? false }
        set { if newValue || scroll != nil { scrollState.measuresPages = newValue } }
    }

    private var scrollState: ScrollState {
        if let s = scroll { return s }
        let s = ScrollState()
        scroll = s
        return s
    }
    public var contentSize: CGSize {
        get { scroll?.contentSize ?? CGSize.zero }
        set { scrollState.contentSize = newValue }
    }
    public var renderedRange: Range<Int> {
        get { scroll?.renderedRange ?? 0..<0 }
        set { scrollState.renderedRange = newValue }
    }
    public var createdRange: Range<Int> {
        get { scroll?.createdRange ?? 0..<0 }
        set { scrollState.createdRange = newValue }
    }
    public var createdSpan: ClosedRange<CGFloat>? {
        get {
            guard let s = scroll, s.createdLo <= s.createdHi else { return nil }
            return s.createdLo...s.createdHi
        }
        set {
            let s = scrollState
            s.createdLo = newValue?.lowerBound ?? 0
            s.createdHi = newValue?.upperBound ?? -1
        }
    }
    public var scrollOffset: CGPoint {
        get { scroll?.scrollOffset ?? CGPoint.zero }
        set { scrollState.scrollOffset = newValue }
    }
    fileprivate var revealRowLookup: RevealRowLookup? {
        get { scroll?.revealRowLookup }
        set { scrollState.revealRowLookup = newValue }
    }

    public var lazyRows: [Element?]? {
        get { scroll?.lazyRows ?? nil }
        _modify {
            let s = scrollState
            var rows: [Element?]? = nil
            swap(&rows, &s.lazyRows)
            defer {
                swap(&rows, &s.lazyRows)
                s.realizedKnown = false
                s.rowsPlaced = false
            }
            yield &rows
        }
        set {
            scrollState.lazyRows = newValue
            scrollState.realizedKnown = false
            scrollState.rowsPlaced = false
        }
    }

    package func isLazyRowRealized(_ index: Int) -> Bool {
        scroll?.lazyRows?[index] != nil
    }

    package func firstUnrealizedLazyRow(from start: Int, offsets: [CGFloat], limit: CGFloat, forward: Bool) -> Int {
        guard let rows = scroll?.lazyRows else { return start }
        var index = start
        if forward {
            while index < offsets.count, offsets[index] <= limit, rows[index] != nil { index += 1 }
        } else {
            while index >= 0, offsets[index] >= limit, rows[index] != nil { index -= 1 }
        }
        return index
    }

    public var realizedSpan: ClosedRange<Int>? {
        guard let s = scroll, s.lazyRows != nil else { return nil }
        if !s.realizedKnown {
            var lo = Int.max, hi = -1
            for r in children {
                guard let i = r.locals.last?.asInt else { continue }
                if i < lo { lo = i }
                if i > hi { hi = i }
            }
            s.realizedLo = lo
            s.realizedHi = hi
            s.realizedKnown = true
        }
        return s.realizedLo <= s.realizedHi ? s.realizedLo...s.realizedHi : nil
    }

    func setLazyRow(_ i: Int, _ row: Element?) {
        let s = scrollState
        let known = s.realizedKnown
        var rows: [Element?]? = nil
        swap(&rows, &s.lazyRows)
        rows?[i] = row
        swap(&rows, &s.lazyRows)
        let covered = s.createdRange
        if covered.contains(i) {
            let before = covered.lowerBound..<i
            let after = (i + 1)..<covered.upperBound
            s.createdRange = before.count >= after.count ? before : after
            createdSpan = nil
        }
        guard known else { return }
        if row != nil {
            if i < s.realizedLo { s.realizedLo = i }
            if i > s.realizedHi { s.realizedHi = i }
        } else if s.realizedLo <= s.realizedHi, let n = s.lazyRows?.count {
            if i == s.realizedLo {
                var k = i + 1
                while k <= s.realizedHi && k < n && s.lazyRows?[k] == nil { k += 1 }
                if k > s.realizedHi { s.realizedLo = Int.max; s.realizedHi = -1 } else { s.realizedLo = k }
            } else if i == s.realizedHi {
                var k = i - 1
                while k >= s.realizedLo && s.lazyRows?[k] == nil { k -= 1 }
                s.realizedHi = k
            }
        }
        s.realizedKnown = true
    }
    public var rowOffsets: [CGFloat] {
        get { scroll?.rowOffsets ?? [] }
        _modify {
            let s = scrollState
            var values: [CGFloat] = []
            swap(&values, &s.rowOffsets)
            defer {
                swap(&values, &s.rowOffsets)
                s.rowsPlaced = false
            }
            yield &values
        }
        set {
            scrollState.rowOffsets = newValue
            scrollState.rowsPlaced = false
        }
    }
    public var rowHeightList: [CGFloat] { scroll?.rowHeights ?? [] }
    var rowHeights: [CGFloat] {
        get { scroll?.rowHeights ?? [] }
        _modify {
            let s = scrollState
            var values: [CGFloat] = []
            swap(&values, &s.rowHeights)
            defer {
                swap(&values, &s.rowHeights)
                s.rowsPlaced = false
            }
            yield &values
        }
        set {
            scrollState.replaceRowHeights(newValue)
            scrollState.rowsPlaced = false
        }
    }
    var lazyState: ScrollState { scrollState }
    var estimatedRowHeight: CGFloat {
        get { scroll?.estimatedRowHeight ?? 0 }
        set { scrollState.estimatedRowHeight = newValue }
    }
    var estimatedHeaderHeight: CGFloat {
        get { scroll?.estimatedHeaderHeight ?? 0 }
        set { scrollState.estimatedHeaderHeight = newValue }
    }
    public internal(set) var offsetsValid: Bool {
        get { scroll?.offsetsValid ?? false }
        set {
            scrollState.offsetsValid = newValue
            if !newValue { scrollState.offsetsPlaced = false }
        }
    }
    public var offsetsLaidOut: Bool { scroll.map { $0.offsetsValid || $0.offsetsPlaced } ?? false }
    var insertedSpan: ClosedRange<Int>? {
        get { scroll?.insertedSpan }
        set { if newValue != nil || scroll != nil { scrollState.insertedSpan = newValue } }
    }
    var reflowFrom: Int {
        get { scroll?.reflowFrom ?? Int.max }
        set { if newValue != Int.max || scroll != nil { scrollState.reflowFrom = newValue } }
    }
    var reflowThrough: Int {
        get { scroll?.reflowThrough ?? -1 }
        set { if newValue != -1 || scroll != nil { scrollState.reflowThrough = newValue } }
    }

    func requestReflow(from first: Int, through last: Int, countChanged: Bool) {
        let shiftsPending = countChanged && reflowFrom != Int.max
        reflowFrom = Swift.min(reflowFrom, first)
        reflowThrough = shiftsPending ? Int.max : Swift.max(reflowThrough, last)
    }

    public internal(set) var stickyRows: [Int]? {
        get { scroll?.stickyRows }
        set { if newValue != nil || scroll != nil { scrollState.stickyRows = newValue } }
    }
    public internal(set) var sectionRows: [Int]? {
        get { scroll?.sectionRows }
        set { if newValue != nil || scroll != nil { scrollState.sectionRows = newValue } }
    }
    public internal(set) var gridGeometry: GridGeometry? {
        get { scroll?.grid }
        set { if newValue != nil || scroll != nil { scrollState.grid = newValue } }
    }
    public var stickyFixed: Bool { !fixedStickyRows.isEmpty }

    fileprivate var fixedStickyRows: [Int] {
        get { scroll?.fixedStickyRows ?? [] }
        set { scrollState.fixedStickyRows = newValue }
    }

    public var pinnedRow: (row: Element, dy: CGFloat)? {
        get { scroll?.pinnedRow.map { ($0, scroll?.pinnedOffset ?? 0) } }
        set {
            if newValue == nil && scroll?.pinnedRow == nil { return }
            scrollState.pinnedRow = newValue?.row
            scrollState.pinnedOffset = newValue?.dy ?? 0
        }
    }

    public var stickyTopInset: CGFloat {
        var p = layoutParent
        while let x = p {
            if x.kind == .scroll { return x.contentInsetTop }
            p = x.layoutParent
        }
        return 0
    }

    func headerHeight(at index: Int) -> CGFloat {
        let height = rowHeights[index]
        if LayoutEngine.measured(height) { return height }
        return gridGeometry != nil && estimatedHeaderHeight > 0 ? estimatedHeaderHeight : rowHeightEstimate
    }

    public func stickyHeader(top: CGFloat) -> (row: Int, y: CGFloat)? {
        guard let sticky = stickyRows, !sticky.isEmpty, offsetsValid, rowOffsets.count == rowCount, rowHeights.count == rowCount else { return nil }
        let offsets = rowOffsets
        var a = 0, b = sticky.count
        while a < b {
            let m = (a + b) / 2
            if sticky[m] < offsets.count && offsets[sticky[m]] <= top { a = m + 1 } else { b = m }
        }
        guard a > 0, sticky[a - 1] < offsets.count else { return nil }
        let row = sticky[a - 1]
        var y = max(top, offsets[row])
        if !stickyFixed {
            let end = a < sticky.count && sticky[a] < offsets.count ? offsets[sticky[a]] : totalHeight
            y = max(offsets[row], min(y, end - headerHeight(at: row)))
        }
        return (row, y)
    }

    var totalHeight: CGFloat {
        get { scroll?.totalHeight ?? 0 }
        set { scrollState.totalHeight = newValue }
    }
    public internal(set) var displayOrder: [Int]? {
        get { scroll?.displayOrder ?? nil }
        set {
            if newValue == nil && scroll == nil { return }
            scrollState.displayOrder = newValue
            scroll?.revealRowLookup = nil
        }
    }
    var revealed: (id: String?, width: CGFloat) {
        get { (scroll?.revealed, scroll?.revealedWidth ?? 0) }
        set {
            scrollState.revealed = newValue.id
            scrollState.revealedWidth = newValue.width
        }
    }
    public func takeRevealAnimation() -> CGFloat? {
        guard let s = scroll, !s.revealFromX.isNaN else { return nil }
        let from = s.revealFromX
        s.revealFromX = .nan
        return from
    }
    public var revealAnimationFrom: CGFloat {
        get { scroll?.revealFromX ?? .nan }
        set { scrollState.revealFromX = newValue }
    }
    public var isPager: Bool { kind == .hscroll && style.pager }
    public var pageCount: Int { layoutChildren.count }
    public var selectedPage: Int {
        let value = style.value
        guard value > 0 else { return 0 }
        let last = max(0, pageCount - 1)
        return value < Double(last) ? Int(value) : last
    }
    public var pagerOffset: CGFloat {
        get { scroll?.pagerOffset ?? 0 }
        set { scrollState.pagerOffset = newValue }
    }
    public var pagerKeep: Int {
        get { scroll?.pagerKeep ?? -1 }
        set { scrollState.pagerKeep = newValue }
    }
    var pagerShown: Int {
        get { scroll?.pagerShown ?? -1 }
        set { scrollState.pagerShown = newValue }
    }
    public func takePagerShift() -> CGFloat {
        guard let s = scroll else { return 0 }
        let shift = s.pagerShift
        s.pagerShift = 0
        return shift
    }
    func setPagerShift(_ shift: CGFloat) { scrollState.pagerShift = shift }
    public func pageAttached(_ page: Element) -> Bool {
        let pages = layoutChildren
        guard !pages.isEmpty else { return false }
        if pages[selectedPage] === page { return true }
        let keep = pagerKeep
        return keep >= 0 && keep < pages.count && pages[keep] === page
    }

    public let node: Int32
    public let kind: NodeKind
    private var storedHitFlags: UInt8 = 0
    var storedPaintKinds: UInt8 = 0
    private var cachedLayoutParentKind: NodeKind??
    private var styleValue = Style()
    var storedStyle: Style {
        get { styleValue }
        set { styleValue = newValue }
    }
    var layoutPriority: CGFloat { styleValue.priority }
    @inlinable public var style: ElementStyle { ElementStyle(self) }

    @inline(__always)
    func updateStyle(_ body: (inout Style) -> Void) {
        var s = Style()
        swap(&s, &storedStyle)
        body(&s)
        swap(&s, &storedStyle)
    }
    var storedChildren: [Element] = []
    private var storedParent: UnownedElement?
    public internal(set) var children: [Element] {
        get { storedChildren }
        set { storedChildren = newValue }
    }
    public internal(set) var parent: Element? {
        get { storedParent?.element }
        set { storedParent = newValue.map(UnownedElement.init) }
    }
    var storedKey: Value = .null
    var storedDirty: Dirty = [.created]
    private var storedBits: UInt8 = Element.touchedBit
    private var measuredRange = MeasureWidthRange.exact
    var storedStyleStamp: UInt32 = 0
    public internal(set) var key: Value {
        get { storedKey }
        set {
            var value = newValue
            swap(&value, &storedKey)
        }
    }
    public let scope: LocalScope
    public var locals: LocalScope { scope }
    var values: [Value] = []

    func setValue(_ i: Int, _ v: Value) {
        var list: [Value] = []
        swap(&list, &values)
        list[i] = v
        swap(&list, &values)
        if kind == .forEach { scroll?.revealRowLookup = nil }
    }
    var selectorKeys: [(slot: Int, key: Value)] = []
    var deps = SlotSet()
    var subtreeDeps = SlotSet()
    static let touchedBit: UInt8 = 0x01
    static let renderedBit: UInt8 = 0x02
    static let mayPaintBit: UInt8 = 0x04
    static let usesLocalsBit: UInt8 = 0x08
    static let subtreeUsesLocalsBit: UInt8 = 0x10
    static let measuredBit: UInt8 = 0x20
    static let widenedBit: UInt8 = 0x40
    static let walkStaticBit: UInt8 = 0x80

    @inline(__always)
    func bit(_ mask: UInt8) -> Bool { storedBits & mask != 0 }

    @inline(__always)
    func setBit(_ mask: UInt8, _ on: Bool) {
        if on { storedBits |= mask } else { storedBits &= ~mask }
    }

    var usesLocals: Bool {
        get { bit(Element.usesLocalsBit) }
        set { setBit(Element.usesLocalsBit, newValue) }
    }
    var subtreeUsesLocals: Bool {
        get { bit(Element.subtreeUsesLocalsBit) }
        set { setBit(Element.subtreeUsesLocalsBit, newValue) }
    }
    static let directionRTL: UInt8 = 0x10
    static let directionMirrored: UInt8 = 0x20
    static let directionMask: UInt8 = 0x30
    var storedDirection: UInt8 {
        get { storedHitFlags & Element.directionMask }
        set { storedHitFlags = (storedHitFlags & ~Element.directionMask) | newValue }
    }
    static let heldLayoutBit: UInt8 = 0x40
    var layoutHeld: Bool {
        get { storedHitFlags & Element.heldLayoutBit != 0 }
        set { storedHitFlags = newValue ? storedHitFlags | Element.heldLayoutBit : storedHitFlags & ~Element.heldLayoutBit }
    }
    static let keepsScopeBit: UInt8 = 0x80
    var keepsScope: Bool { storedHitFlags & Element.keepsScopeBit != 0 }

    func keepRowScopes() {
        var next: Element? = self
        while let e = next {
            if e.parent?.isLazy == true { e.storedHitFlags |= Element.keepsScopeBit }
            next = e.parent
        }
    }
    public var rightToLeft: Bool { storedDirection & Element.directionRTL != 0 }
    public var mirroredInParent: Bool { storedDirection & Element.directionMirrored != 0 }
    public internal(set) var styleStamp: UInt32 {
        get { storedStyleStamp }
        set {
            storedStyleStamp = newValue
            textMeasureWidth = .nan
        }
    }

    public var hitFlags: UInt8 {
        get { storedHitFlags }
        set { storedHitFlags = newValue }
    }

    private var storedFrame = CGRect.zero
    public internal(set) var frame: CGRect {
        get { storedFrame }
        set { storedFrame = newValue }
    }
    private var measuredProposal = CGSize.zero
    private var measuredSize = CGSize.zero
    var storedProposal: CGSize { measuredProposal }
    var measured: CGSize { measuredSize }
    var widthRange: MeasureWidthRange { measuredRange }

    @inline(__always)
    func setMeasurement(_ proposal: CGSize, _ answer: CGSize, _ range: MeasureWidthRange) {
        measuredProposal = proposal
        measuredSize = answer
        measuredRange = range
        storedBits |= Element.measuredBit
    }

    var measuredFor: CGSize? {
        get { bit(Element.measuredBit) ? storedProposal : nil }
        set {
            if let p = newValue {
                measuredProposal = p
                storedBits |= Element.measuredBit
            } else {
                storedBits &= ~(Element.measuredBit | Element.widenedBit)
            }
            measureMemo?.reset()
            measuredRange = .exact
            textMeasureWidth = .nan
        }
    }
    public var awaitsMeasure: Bool { !bit(Element.measuredBit) }
    public var awaitsLayout: Bool { awaitsMeasure || needsLayout || subtreeNeedsLayout }
    public var textStamp: UInt32 {
        get { storedTextStamp }
        set { storedTextStamp = newValue }
    }
    var storedRenderObject: AnyObject?
    var storedTextLayout: AnyObject?
    public var dirty: Dirty {
        get { storedDirty }
        set { storedDirty = newValue }
    }
    public var uniformPaint: Bool {
        get { storedPaintKinds == Element.shaderPaint }
        set { storedPaintKinds = newValue ? Element.shaderPaint : Element.otherPaint }
    }
    public var backgroundPaint: Bool { storedPaintKinds == Element.backgroundPaint }
    public var textPaint: Bool { storedPaintKinds == Element.textPaint }
    static let shaderPaint: UInt8 = 1
    static let backgroundPaint: UInt8 = 2
    static let otherPaint: UInt8 = 4
    static let textPaint: UInt8 = 8
    public var touched: Bool {
        get { bit(Element.touchedBit) }
        set { setBit(Element.touchedBit, newValue) }
    }
    public var rendered: Bool {
        get { bit(Element.renderedBit) }
        set { setBit(Element.renderedBit, newValue) }
    }
    public var walkStatic: Bool {
        get { bit(Element.walkStaticBit) }
        set { setBit(Element.walkStaticBit, newValue) }
    }
    public internal(set) var mayPaint: Bool {
        get { bit(Element.mayPaintBit) }
        set { setBit(Element.mayPaintBit, newValue) }
    }
    public var cullPlain: UInt16 {
        get { storedCullPlain }
        set { storedCullPlain = newValue }
    }
    public var renderObject: AnyObject? {
        get { storedRenderObject }
        set { storedRenderObject = newValue }
    }
    public var textLayout: AnyObject? {
        get { storedTextLayout }
        set { storedTextLayout = newValue }
    }

    init(node: Int32, kind: NodeKind, scope: LocalScope) {
        self.node = node
        self.kind = kind
        self.scope = scope
    }

    deinit {
        storedLink?.target = nil
        var i = 0
        while i < children.count {
            children[i].parent = nil
            i += 1
        }
    }

    private var storedLink: ElementLink?
    public var link: ElementLink {
        if let link = storedLink { return link }
        let link = ElementLink(self)
        storedLink = link
        return link
    }

    fileprivate(set) var cachedLayoutChildren: [Element]?
    public var isLazy: Bool { lazyRows != nil }
    package var hasDynamicRows: Bool {
        guard let scroll else { return false }
        return scroll.lazyRows != nil || scroll.pinnedRow != nil || scroll.stickyRows != nil
    }
    package var hasExtendedStyle: Bool { styleValue.rare != nil }
    public var rowHeightEstimate: CGFloat { estimatedRowHeight > 0 ? estimatedRowHeight : 44 }
    public var rowCount: Int { lazyRows?.count ?? 0 }

    public func invalidateSubtreeLayout() {
        needsLayout = true
        subtreeNeedsLayout = true
        measuredFor = nil
        touched = true
        cullPlain = 0
        for c in children { c.invalidateSubtreeLayout() }
    }

    func resetSingleForReuse() {
        scroll?.resetForReuse()
        storedLink?.target = nil
        storedLink = nil
        storedHitFlags = 0
        storedPaintKinds = 0
        cachedLayoutParentKind = nil
        cachedLayoutChildren = nil
        frame = .zero
        measuredFor = nil
        measureMemo = nil
        textMeasureWidth = .nan
        textLayout = nil
        rendered = false
        walkStatic = false
        mayPaint = false
        layoutHeld = false
        cullPlain = 0
        needsLayout = true
        subtreeNeedsLayout = true
        dirty = [.created, .paint, .layout]
        touched = true
    }

    func resetForReuse() {
        resetSingleForReuse()
        for child in children { child.resetForReuse() }
    }

    public func invalidateLayout() {
        var p: Element? = self
        needsLayout = true
        while let x = p {
            x.measuredFor = nil
            x.subtreeNeedsLayout = true
            x.touched = true
            x.cullPlain = 0
            p = x.parent
        }
    }

    public var layoutChildren: [Element] {
        if let c = cachedLayoutChildren { return c }
        if !storedChildren.contains(where: { $0.kind.isTransparent || $0.storedStyle.hidden }) {
            cachedLayoutChildren = storedChildren
            return storedChildren
        }
        var r: [Element] = []
        r.reserveCapacity(children.count)
        appendLayoutChildren(into: &r)
        cachedLayoutChildren = r
        return r
    }

    private func appendLayoutChildren(into r: inout [Element]) {
        for c in children where !c.storedStyle.hidden {
            if c.kind.isTransparent { c.appendLayoutChildren(into: &r) } else { r.append(c) }
        }
    }

    public var chosenAlternative: Element? {
        guard kind == .fits else { return nil }
        let c = layoutChildren
        return fitsChoice < c.count ? c[fitsChoice] : nil
    }

    @inlinable public func hostsChosenAlternative(_ child: Element) -> Bool {
        if kind == .fits { return hostsFitsChoice(child) }
        if kind.isTransparent, layoutParentKind == .fits, let owner = layoutParent {
            return owner.hostsFitsChoice(child)
        }
        return true
    }

    @usableFromInline func hostsFitsChoice(_ child: Element) -> Bool {
        guard let chosen = chosenAlternative else { return false }
        if child === chosen { return true }
        return child.kind.isTransparent && child.layoutChildren.contains { $0 === chosen }
    }

    public var isInactiveAlternative: Bool {
        var child = self
        var p = parent
        while let q = p {
            if !q.hostsChosenAlternative(child) { return true }
            child = q
            p = q.parent
        }
        return false
    }

    public var effectiveFont: FontSpec {
        var f = style.font
        var p = parent
        while let x = p {
            if x.storedStyle.fontSet { f = f.merged(with: x.storedStyle.font) }
            p = x.parent
        }
        return f
    }

    public var effectiveForeground: ColorRef? {
        var p: Element? = self
        while let x = p {
            if let c = x.storedStyle.foreground { return c }
            p = x.parent
        }
        return nil
    }

    private var storedMemo: MeasureMemo?
    var measureMemo: MeasureMemo? {
        get { storedMemo }
        set { storedMemo = newValue }
    }
    var storedTextStamp: UInt32 = .max
    var markStamp: UInt32 = 0
    private var storedTextMeasureWidth: Float = .nan
    var textMeasureWidth: Float {
        get { storedTextMeasureWidth }
        set { storedTextMeasureWidth = newValue }
    }
    var storedCullPlain: UInt16 = 0
    private var storedNeedsLayout = true
    private var storedSubtreeNeedsLayout = true
    var needsLayout: Bool {
        get { storedNeedsLayout }
        set { storedNeedsLayout = newValue }
    }
    var subtreeNeedsLayout: Bool {
        get { storedSubtreeNeedsLayout }
        set { storedSubtreeNeedsLayout = newValue }
    }

    public var layoutParentKind: NodeKind? {
        if let k = cachedLayoutParentKind { return k }
        let k = layoutParent?.kind
        cachedLayoutParentKind = .some(k)
        return k
    }

    package var isInRow: Bool {
        switch layoutParent?.kind {
        case .hstack, .button, .hlist, .hscroll: return true
        default: return false
        }
    }

    @inline(__always)
    var alignCode: UInt8 {
        let c = storedStyle.alignCode
        if c != Style.alignUnparsed { return c }
        let parsed = Style.alignCode(storedStyle.align)
        storedStyle.cacheAlignCode(parsed)
        return parsed
    }

    @inline(__always)
    func alignment(axis: Int) -> Align {
        let c = alignCode
        return c == 0 ? .center : Align(rawValue: c >> (axis == 0 ? 0 : 2) & 3) ?? .center
    }

    var baselineAligned: Bool { alignCode & 0x10 != 0 }

    public var layoutParent: Element? {
        var p = parent
        while let e = p, e.kind.isTransparent { p = e.parent }
        return p
    }

    public var isInBusySubtree: Bool {
        var p: Element? = self
        while let e = p {
            if e.storedStyle.busy { return true }
            p = e.parent
        }
        return false
    }

    public static func forEachPanel3D(in scene: Element, _ body: (Element) -> Void) {
        for c in scene.children {
            if c.storedStyle.panel3d != .null {
                body(c)
            } else if c.kind.isTransparent || c.storedStyle.node3d != .null {
                forEachPanel3D(in: c, body)
            }
        }
    }

    public func forEachDescendant(_ body: (Element) -> Void) {
        for c in children {
            body(c)
            c.forEachDescendant(body)
        }
    }

    public var subtreeCount: Int {
        var n = 1
        for c in children { n += c.subtreeCount }
        return n
    }
}

public protocol LoomRuntimeDelegate: AnyObject {
    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value])
    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime)
    func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime)
}

package struct LoomLazyRowMove {
    package let list: Element
    package let key: Value
    package let row: Element?
    package let oldOffset: CGFloat
}

public struct UpdateResult {
    public var changed: [Element] = []
    public var removed: [Element] = []
    public var needsLayout = false
    public var animation: Double = 0
    public var animationCurve: LoomCurve?
    package var lazyRowMoves: [LoomLazyRowMove] = []
}

public final class LoomGeometryTarget {
    public weak var element: Element?
    public var published: Value = .null
    public var previous: Value = .null
    public var previousAt: Double = 0

    init(_ element: Element) {
        self.element = element
    }
}

public final class LoomRuntime {
    public let document: Document
    #if DEBUG || LOOM_DIAGNOSTICS
    public private(set) var diagnostics = LoomDiagnostics.current
    #endif
    private let shaderTextureLayers: Set<Int>?
    public let hasPagers: Bool
    public let declinesFocus: Bool
    public let hasLoadMore: Bool
    public let hasGeometryBindings: Bool
    public let hasBlocksPaging: Bool
    public let hasSwallowsScroll: Bool
    public let hasDragThresholds: Bool
    public let hasBusy: Bool
    package let hasTransitions: Bool
    package let hasOpacity: Bool
    public private(set) var busyGeneration = 0
    public private(set) var hasBeenBusy: Bool
    public let hasTabOptOuts: Bool
    public let hasAdjustables: Bool
    private var scrollTargetBranches = Set<Int32>()
    package private(set) var hierarchyGeneration = 0
    var storedScrollTargetGeneration = 0
    var storedRealizedTooltipCount = 0
    package private(set) var scrollTargetGeneration: Int {
        get { storedScrollTargetGeneration }
        set { storedScrollTargetGeneration = newValue }
    }
    package private(set) var realizedTooltipCount: Int {
        get { storedRealizedTooltipCount }
        set { storedRealizedTooltipCount = newValue }
    }
    private var pointerCensusCounts = [Int](repeating: 0, count: 5)
    package var pointerCensus: PointerCensus {
        var census: PointerCensus = []
        for i in pointerCensusCounts.indices where pointerCensusCounts[i] > 0 { census.insert(PointerCensus(rawValue: 1 << i)) }
        return census
    }
    private var isBuildingInitialTree = true
    package var traceInput: ((String, String, [Value]) -> Void)?
    public private(set) var slots: [Value]
    private var storedRoot: Element?
    public private(set) var root: Element! {
        get { storedRoot }
        set { storedRoot = newValue }
    }
    public weak var delegate: LoomRuntimeDelegate?
    weak var documentScope: LoomDocumentScope?
    public var environment: LoomEnvironment? {
        didSet { hostEnvironment?.inner = environment }
    }
    public var libraries: LoomLibraries? {
        didSet { resolveHost() }
    }
    private var storedTrust: LoomTrust = .untrusted
    public var trust: LoomTrust {
        get { storedTrust }
        set {
            let oldValue = storedTrust
            storedTrust = newValue
            if newValue == .app { exceeded = nil }
            else if oldValue == .app { resetSlotLimits() }
            resolveHost()
        }
    }
    var storedExceeded: String?
    public private(set) var exceeded: String? {
        get { storedExceeded }
        set {
            var value = newValue
            swap(&value, &storedExceeded)
            #if DEBUG || LOOM_DIAGNOSTICS
            if let newValue, newValue != value { diagnostics?.record("error", newValue) }
            #endif
        }
    }
    private var meter = LoomMeter()

    private func meterEnter() {
        let now = meter.idle ? LoomTraceClock.uptimeNanoseconds() : 0
        meter.enter(at: now)
    }

    private func meterLeave() {
        let now = meter.closing ? LoomTraceClock.uptimeNanoseconds() : 0
        meter.leave(at: now)
    }

    private var meterExpired: Bool {
        guard meter.running else { return false }
        let now = LoomTraceClock.uptimeNanoseconds()
        return meter.expired(at: now)
    }
    private var work = 0
    private var nextCheck = 65_536
    private var frameWorkStart = 0
    private var actionWorkStart = 0
    private var slotSizes: [Int] = []
    private var remainingStateBytes = LoomRuntimeLimits.stateBytes
    public private(set) var lastActionError: String?
    private let spanTextLayout: LoomSpanTextLayout?
    private var hostEnvironment: HostEnvironment? {
        didSet { hostEnvironment?.imageSizes = imageSizes }
    }

    public var imageSizes: ((String) -> CGSize?)? {
        didSet {
            if hostEnvironment == nil { hostEnvironment = HostEnvironment(inner: environment, pure: []) }
            hostEnvironment?.imageSizes = imageSizes
        }
    }
    package func imageSizeValue(_ name: String) -> Value { VM.imageSizeValue(imageSizes?(name)) }

    public private(set) lazy var readsImageSizes: Bool = document.exprs.contains { expr in
        expr.code.contains { if case .call(.imageSize, _) = $0 { return true } else { return false } }
    }
    private var hostActions: [(([Value], LoomCall) -> Void)?] = []
    private var asyncState: LoomAsyncState?
    private var handlerDepth = 0
    private var actionTimers: LoomActionTimers?
    private var retiredForTimers = false
    private var hostSources: [(([Value], LoomCall, @escaping (Value) -> Void) -> () -> Void)?] = []
    private var subscriptions: [SourceSubscription] = []
    private var sourceDeps = SlotSet()
    private var sourcesStarted = false
    private var sourceGeneration: UInt64 = 0

    deinit {
        stopSources()
        asyncState?.cancelAll(close: true)
    }

    public var defaultAwaitTimeout: Double {
        get { asyncState?.defaultAwaitTimeout ?? LoomRuntimeLimits.defaultAwaitTimeout }
        set { ensureAsyncState().defaultAwaitTimeout = newValue }
    }

    public var pendingAwaitCount: Int { asyncState?.pendingCost ?? 0 }

    public func cancelPendingAwaits() {
        asyncState?.cancelAll(close: false)
        #if DEBUG || LOOM_DIAGNOSTICS
        diagnostics?.actionDebugger?.reset()
        #endif
    }

    private func ensureAsyncState() -> LoomAsyncState {
        if let state = asyncState { return state }
        let state = LoomAsyncState()
        asyncState = state
        return state
    }

    public func stopSources() {
        guard !isPreparingLazyRowResource else { return }
        sourceGeneration &+= 1
        let cancels = subscriptions
        subscriptions = []
        cancels.forEach { $0.token?.live = false }
        cancels.forEach { $0.cancel?() }
    }

    public var activeSubscriptions: Int { subscriptions.reduce(0) { $0 + ($1.cancel == nil ? 0 : 1) } }

    @_spi(LoomTools) public func developerSources() -> [(name: String, slot: String, arguments: [Value], value: Value, connected: Bool)] {
        let redactor = redactor()
        return document.sources.enumerated().compactMap { index, source in
            let function = Int(source.function), slot = Int(source.slot)
            guard document.functions.indices.contains(function), document.state.indices.contains(slot) else { return nil }
            let name = document.state[slot].name
            let entry = subscriptions.indices.contains(index) ? subscriptions[index] : SourceSubscription()
            return (document.functions[function], name, entry.args.map(redactor.value), redactor.slot(name, slots[slot]), entry.cancel != nil)
        }
    }

    @_spi(LoomTools) public func developerCall(function index: Int32, arguments: [Value]) -> Value? {
        guard exprs.indices.contains(Int(index)), arguments.count <= Int(UInt8.max) else { return nil }
        let call = Expr(code: arguments.map(Instr.push) + [.apply(index, UInt8(arguments.count))])
        var spent = 0
        let allowance = trust < .app ? VM.stepLimit : LoomRuntimeLimits.appExpressionSteps
        return VM.eval(call, slots: slots, locals: ValueBuffer([]), env: hostEnvironment ?? environment, program: exprs, work: &spent, allowance: allowance)
    }

    @_spi(LoomTools) public var developerTimers: [(id: String, kind: LoomTimerKind?, key: String?)] { actionTimers?.inventory ?? [] }

    public var actionTimerClock: ((LoomTimerKind, Double, @escaping () -> Void) -> (() -> Void)?)?

    @_spi(LoomTools) public var developerTimerClock: ((LoomTimerKind, Double, @escaping () -> Void) -> (() -> Void)?)? {
        get { actionTimerClock }
        set { actionTimerClock = newValue }
    }

    @_spi(LoomTools) public var developerAwaitClock: ((Double, @escaping () -> Void) -> (() -> Void)?)?

    @_spi(LoomTools) public var developerAwaits: [(id: UInt64, exclusive: Bool, timed: Bool)] {
        (asyncState?.pending.values.map { ($0.id, $0.exclusiveKey != nil, $0.cancelTimer != nil) } ?? []).sorted { $0.0 < $1.0 }
    }

    private func startSources() {
        let generation = sourceGeneration &+ 1
        stopSources()
        guard generation == sourceGeneration else { return }
        sourceDeps = SlotSet()
        guard sourcesStarted else { return }
        subscriptions = document.sources.map { _ in SourceSubscription() }
        let limit = trust == .app ? document.sources.count : LoomRuntimeLimits.sourceSubscriptions
        for (i, source) in document.sources.prefix(limit).enumerated() {
            guard generation == sourceGeneration else { return }
            for a in source.args where Int(a) < exprs.count { sourceDeps.formUnion(exprs[Int(a)].deps) }
            let args = source.args.map { eval($0, []) }
            let previous = suspendedSourceArguments.indices.contains(i) ? suspendedSourceArguments[i] : nil
            subscribe(i, args: args, previous: previous, generation: generation)
        }
        if generation == sourceGeneration { suspendedSourceArguments.removeAll() }
    }

    private func subscribe(_ i: Int, args: [Value], previous: [Value]?, generation: UInt64) {
        guard generation == sourceGeneration, subscriptions.indices.contains(i) else { return }
        let source = document.sources[i]
        subscriptions[i].args = args
        guard Int(source.function) < hostSources.count, let subscribe = hostSources[Int(source.function)] else { return }
        let slot = Int(source.slot)
        let token = SourceToken()
        subscriptions[i].token = token
        let call = LoomCall(
            origin: delegate,
            current: slot < slots.count ? slots[slot] : .null,
            previous: previous,
            trust: trust,
            listOps: { [weak self] field, ops in
                guard Thread.isMainThread, let self, token.live, !ops.isEmpty,
                      self.applyListOps(slot: slot, field: field, ops) else { return false }
                if self.runsChange, slot < self.document.state.count {
                    self.handle("change", [.string(self.document.state[slot].name)])
                }
                return true
            },
            send: { [weak self] name, values in
                DispatchQueue.main.async {
                    guard token.live else { return }
                    self?.handle(name, values)
                }
            }
        )
        let cancel = subscribe(args, call) { [weak self] value in
            if Thread.isMainThread {
                guard token.live else { return }
                self?.deliver(slot, value)
            } else {
                self?.publishOffMain(slot: slot, value, notifyChange: true, token: token)
            }
        }
        if generation == sourceGeneration {
            subscriptions[i].cancel = {
                token.live = false
                cancel()
            }
        } else {
            token.live = false
            cancel()
        }
    }

    private lazy var runsChange = document.handlers.contains { $0.name == "change" }

    private func deliver(_ slot: Int, _ value: Value) {
        traceInput?("source", document.state[slot].name, [value])
        guard set(slot: slot, value) else { return }
        if runsChange, slot < document.state.count { handle("change", [.string(document.state[slot].name)]) }
    }

    private func refreshSources(_ changed: SlotSet) -> Bool {
        let generation = sourceGeneration
        var restarted = false
        for (i, source) in document.sources.enumerated() where i < subscriptions.count {
            guard source.args.contains(where: { Int($0) < exprs.count && exprs[Int($0)].deps.intersects(changed) }) else { continue }
            let args = source.args.map { eval($0, []) }
            guard generation == sourceGeneration else { return true }
            let old = subscriptions[i]
            guard args != old.args else { continue }
            subscriptions[i].cancel = nil
            old.token?.live = false
            old.cancel?()
            guard generation == sourceGeneration else { return true }
            subscribe(i, args: args, previous: old.args, generation: generation)
            restarted = true
        }
        return restarted
    }

    private var suspendedSourceArguments: [[Value]] = []

    public func suspendSources() {
        guard sourcesStarted else { return }
        sourcesStarted = false
        suspendedSourceArguments = subscriptions.map(\.args)
        stopSources()
    }

    public func activateSources() {
        guard !isPreparingLazyRowResource else { return }
        sourcesStarted = true
        startSources()
    }

    private var refreshing = false

    public func adopt(libraries new: LoomLibraries?) {
        guard new !== libraries else { return }
        guard let new = new, let current = libraries, !document.functions.isEmpty else {
            libraries = new
            return
        }
        let hasAsync = document.hasAsyncActions
        let a = current.resolve(document, trust: trust), b = new.resolve(document, trust: trust)
        let same = a.pure.map { $0 != nil } == b.pure.map { $0 != nil } && a.actions.map { $0 != nil } == b.actions.map { $0 != nil } && a.sources.map { $0 != nil } == b.sources.map { $0 != nil } && (!hasAsync || (a.asyncActions.map { $0 != nil } == b.asyncActions.map { $0 != nil } && a.asyncAllowed == b.asyncAllowed))
        if !same { libraries = new }
    }

    public func invalidateAllLayout() {
        func visit(_ e: Element) {
            e.measuredFor = nil
            e.needsLayout = true
            e.subtreeNeedsLayout = true
            e.touched = true
            e.textLayout = nil
            if e.isLazy { e.offsetsValid = false }
            e.children.forEach(visit)
        }
        visit(root)
        pending.needsLayout = true
    }

    public func refreshEnvironment() {
        guard !isPreparingLazyRowResource else { return }
        lazyRowRetirementChanges?.refreshedEnvironment = true
        refreshing = true
        let saved = beginMarks()
        update(root, changed: SlotSet(), localsChanged: false)
        parkedLazyRows.removeAll()
        markEpoch = saved
        if !boundaries.isEmpty { handOffBoundaries() }
        refreshing = false
        if !pending.changed.isEmpty || pending.needsLayout || !valueChanges.isEmpty { delegate?.loomRuntimeNeedsFlush(self) }
    }

    private func resolveHost() {
        guard !document.functions.isEmpty else {
            if hostEnvironment == nil { hostEnvironment = HostEnvironment(inner: environment, pure: []) }
            return
        }
        let hasAsync = document.hasAsyncActions
        let count = document.functions.count
        let emptyPure = [(([Value]) -> Value)?](repeating: nil, count: count)
        let emptyActions = [(([Value], LoomCall) -> Void)?](repeating: nil, count: count)
        let emptySources = [(([Value], LoomCall, @escaping (Value) -> Void) -> () -> Void)?](repeating: nil, count: count)
        var bindings = libraries?.resolve(document, trust: trust) ?? (pure: emptyPure, actions: emptyActions, asyncActions: emptyActions, asyncAllowed: [Bool](repeating: false, count: count), sources: emptySources)
        #if DEBUG
        if let libraries { bindings = libraries.fillingStubs(bindings, document: document, trust: trust) }
        #endif
        if !LoomStandardLibrary.scopedPluginQueries.isEmpty {
            for (index, name) in document.functions.enumerated() where bindings.pure[index] != nil {
                guard let query = LoomStandardLibrary.scopedPluginQueries[name] else { continue }
                bindings.pure[index] = { [weak self] args in query(args, self?.delegate) }
            }
        }
        for (index, name) in document.functions.enumerated() where bindings.pure[index] != nil {
            guard let query = LoomStandardLibrary.environmentQueries[name] else { continue }
            bindings.pure[index] = { [weak self] args in query(args, self?.environment) }
        }
        if let spanTextLayout {
            for (index, name) in document.functions.enumerated() where name == "text.measure" || name == "text.size" || name == "text.drawingSize" {
                guard let fallback = bindings.pure[index] else { continue }
                bindings.pure[index] = { args in
                    LoomTextMeasure.hostMeasurement(name, args, layout: spanTextLayout) ?? fallback(args)
                }
            }
        }
        #if DEBUG || LOOM_DIAGNOSTICS
        var resolved = bindings
        if let diagnostics, diagnostics.onEntry != nil {
            let names = document.functions
            for i in names.indices {
                if let body = resolved.pure[i] { resolved.pure[i] = observedPure(body, name: names[i], diagnostics: diagnostics) }
                if let body = resolved.actions[i] { resolved.actions[i] = observedAction(body, name: names[i], diagnostics: diagnostics) }
                if let body = resolved.sources[i] { resolved.sources[i] = observedSource(body, name: names[i], diagnostics: diagnostics) }
            }
        }
        #else
        let resolved = bindings
        #endif
        hostActions = resolved.actions
        if hasAsync {
            let state = ensureAsyncState()
            state.hostAsync = resolved.asyncActions
            state.hostAsyncAllowed = resolved.asyncAllowed
        } else if let state = asyncState {
            state.hostAsync = []
            state.hostAsyncAllowed = []
        }
        hostSources = resolved.sources
        hostEnvironment = HostEnvironment(inner: environment, pure: resolved.pure)
        if sourcesStarted { startSources() }
    }
    public var profiler: LoomProfiler?
    private var storedStats = Stats()
    private var storedLiveElements = 0
    public private(set) var stats: Stats {
        get { storedStats }
        set { storedStats = newValue }
    }
    public private(set) var liveElements: Int {
        get { storedLiveElements }
        set { storedLiveElements = newValue }
    }
    var storedHoverHandlers = false
    var storedScrubHandlers = false
    var storedDropTargets = false
    var storedPressHandlers = false
    var storedPinchHandlers = false
    var storedScrollHandlers = false
    var storedLookHandlers = false
    public private(set) var hoverHandlers: Bool {
        get { storedHoverHandlers }
        set { storedHoverHandlers = newValue }
    }
    public private(set) var scrubHandlers: Bool {
        get { storedScrubHandlers }
        set { storedScrubHandlers = newValue }
    }
    public private(set) var dropTargets: Bool {
        get { storedDropTargets }
        set { storedDropTargets = newValue }
    }
    public private(set) var pressHandlers: Bool {
        get { storedPressHandlers }
        set { storedPressHandlers = newValue }
    }
    public private(set) var pinchHandlers: Bool {
        get { storedPinchHandlers }
        set { storedPinchHandlers = newValue }
    }
    public private(set) var scrollHandlers: Bool {
        get { storedScrollHandlers }
        set { storedScrollHandlers = newValue }
    }
    public private(set) var lookHandlers: Bool {
        get { storedLookHandlers }
        set { storedLookHandlers = newValue }
    }

    public struct Stats {
        public var elements = 0
        public var evaluations = 0
        public var flushes = 0
        public var rowUpdates = 0
    }

    private var changedSlots = SlotSet()
    private var activeSlotChanges = SlotSet()

    private func noteChangedSlot(_ slot: Int) {
        actionEffects &+= 1
        var set = SlotSet()
        swap(&set, &changedSlots)
        set.insert(slot)
        swap(&set, &changedSlots)
    }
    private var changedFields: [Int: [String]] = [:]
    private var flushFields: [[String]?] = []
    private var fieldsKnown = false
    private var localPatchLocal = -1
    private var localPatchFields: [String] = []
    private var localPatchWhole = SlotSet()
    private var localPatchRecords: [LocalRecordChange] = []
    private var localReadSummaries: [LocalReadSummary?] = []
    private lazy var argumentReads = LoomArgumentReads(exprs)
    private var refinedDeps: [ExprFieldDeps?] = []
    private var hasFlushListOps = false
    private var boundLists: [ListTarget: [ObjectIdentifier: Element]] = [:]
    private var forEachBindings: [Int32: (target: ListTarget, itemsValueIndex: Int)?] = [:]
    private var listKeyExtractors: [ListTarget: ListKeyExtractor] = [:]
    private var keyIndices: [ListTarget: ChunkedKeyIndex] = [:]
    private var pendingListOps: [ListTarget: PendingListOpBatch] = [:]
    private var flushListOps: [ListTarget: PendingListOpBatch] = [:]
    private var listProjections: [ObjectIdentifier: ListProjection] = [:]
    private static let offMainHubLock = LoomUnfairLock()
    private var _offMainHub: OffMainHub?
    private var offMainMain: OffMainMainState?
    public weak var replacement: LoomRuntime? {
        didSet {
            if replacement != nil {
                retiredForTimers = true
                cancelScheduledActions()
                asyncState?.cancelAll(close: true)
            }
        }
    }

    public func cancelScheduledActions() {
        let timers = actionTimers
        actionTimers = nil
        timers?.cancelAll()
    }

    private var successor: LoomRuntime? {
        var next = replacement
        while let later = next?.replacement { next = later }
        return next
    }

    private final class SourceToken {
        var live = true
    }

    private struct SourceSubscription {
        var cancel: (() -> Void)?
        var args: [Value] = []
        var token: SourceToken?
    }

    private final class OffMainMainState {
        var tickets: [Int: UInt64] = [:]
        var suppressInvalidation = false
    }

    private final class OffMainSlotState {
        let lock = LoomUnfairLock()
        var shadow: Value = .null
        var synced = false
        var epoch: UInt64 = 0
        var inFlight = 0
        var publisher: SourceToken?
    }

    private final class OffMainHub {
        let keyedListSlots: [LoomKeyedListSlot]
        let targetsBySlot: [Int: [LoomKeyedListSlot]]
        private let lock = LoomUnfairLock()
        private var states: [Int: OffMainSlotState] = [:]

        init(document: Document) {
            let slots = document.keyedListSlots
            self.keyedListSlots = slots
            var grouped: [Int: [LoomKeyedListSlot]] = [:]
            for s in slots { grouped[s.slot, default: []].append(s) }
            self.targetsBySlot = grouped
        }

        func state(for slot: Int) -> OffMainSlotState {
            lock.lock()
            if let existing = states[slot] {
                lock.unlock()
                return existing
            }
            let created = OffMainSlotState()
            states[slot] = created
            lock.unlock()
            return created
        }

        func existingState(for slot: Int) -> OffMainSlotState? {
            lock.lock()
            let existing = states[slot]
            lock.unlock()
            return existing
        }
    }

    private func offMainHub() -> OffMainHub {
        LoomRuntime.offMainHubLock.lock()
        if let existing = _offMainHub {
            LoomRuntime.offMainHubLock.unlock()
            return existing
        }
        LoomRuntime.offMainHubLock.unlock()
        let created = OffMainHub(document: document)
        LoomRuntime.offMainHubLock.lock()
        if let existing = _offMainHub {
            LoomRuntime.offMainHubLock.unlock()
            return existing
        }
        _offMainHub = created
        LoomRuntime.offMainHubLock.unlock()
        return created
    }

    public var keyedListSlots: [LoomKeyedListSlot] {
        offMainHub().keyedListSlots
    }
    private var markEpoch: UInt32 = 0
    private var boundaries: [LayoutBoundary] = []
    private var boundaryEpoch: UInt32 = 0
    private var boundaryParent: Element? = nil
    private var boundaryVia: Element? = nil
    private var boundaryFirst: Element? = nil
    private var markCounter: UInt32 = 0
    public var lazyAllowed = true
    public var rowHeightHint: ((_ list: Element, _ item: Value) -> CGFloat?)?
    private var lazyRowResources: LazyRowResources?
    private var lazyRowRetirementChanges: (slots: SlotSet, refreshedEnvironment: Bool)?
    private var lazyLists: [Element] = []
    private enum LazyRowStructure: Equatable {
        case bits(count: UInt8, mask: UInt64)
        case overflow([Bool])

        static let empty = LazyRowStructure.bits(count: 0, mask: 0)

        mutating func append(_ flag: Bool) {
            switch self {
            case let .bits(count, mask):
                if count < 64 {
                    self = .bits(count: count &+ 1, mask: flag ? (mask | (UInt64(1) << count)) : mask)
                } else {
                    var list: [Bool] = []
                    list.reserveCapacity(65)
                    for i in 0..<64 { list.append(((mask >> i) & 1) != 0) }
                    list.append(flag)
                    self = .overflow(list)
                }
            case var .overflow(list):
                list.append(flag)
                self = .overflow(list)
            }
        }
    }

    private struct ParkedLazyRow {
        let row: Element
        let structure: LazyRowStructure
        let elementCount: Int
    }

    private var parkedLazyRows: [ObjectIdentifier: [ParkedLazyRow]] = [:]
    private var parkedLazyRowWindows: [ObjectIdentifier: Int] = [:]
    private var lazyRowHasConditionals: [Int32: Bool] = [:]
    private var structureProbeScope: LocalScope?
    private let parkedLazyRowFloor = 16
    private var storedLazyListGeneration = 0
    public var lazyListGeneration: Int { storedLazyListGeneration }

    private func editLazyLists(_ body: (inout [Element]) -> Void) {
        var lists: [Element] = []
        swap(&lists, &lazyLists)
        body(&lists)
        swap(&lists, &lazyLists)
        storedLazyListGeneration &+= 1
    }

    public var lazyForEaches: [Element] {
        pruneLazyLists()
        return lazyLists
    }

    private func registerLazyList(_ list: Element) {
        guard !list.lazyState.isRegisteredLazyList else { return }
        list.lazyState.isRegisteredLazyList = true
        editLazyLists { $0.append(list) }
    }

    private func retireLazyList(_ list: Element) {
        list.lazyState.isRegisteredLazyList = false
        discardParkedLazyRows(list)
    }

    private func pruneLazyLists() {
        let lists = lazyLists
        var kept: [Element] = []
        var removed = false
        for (index, list) in lists.enumerated() {
            var x = list
            while let p = x.parent { x = p }
            if x === root {
                if removed { kept.append(list) }
                continue
            }
            retireLazyList(list)
            if !removed {
                kept = Array(lists.prefix(index))
                removed = true
            }
        }
        if removed { editLazyLists { $0 = kept } }
    }

    package var hasLazyRowResources: Bool { lazyRowResources?.isActive == true }
    package var hasPendingLazyRowRemovals: Bool { lazyRowResources?.removals.isEmpty == false }
    package var isPreparingLazyRowResource: Bool { lazyRowResources?.preparing == true }

    package func bindLazyRowResources(to list: Element, prepare: @escaping (LoomLazyRowLifetime, Value) -> Void,
                                      retire: @escaping (LoomLazyRowLifetime) -> Void) -> Bool {
        precondition(Thread.isMainThread)
        guard !isPreparingLazyRowResource, trust == .app, lazyAllowed, list.isLazy, list.children.isEmpty,
              lazyForEaches.contains(where: { $0 === list }) else { return false }
        let node = nodes[Int(list.node)]
        guard supportsLazyRowResourceKey(node) else { return false }
        let resources = lazyRowResources ?? LazyRowResources()
        let id = ObjectIdentifier(list)
        guard resources.bindings[id] == nil else { return false }
        resources.bindings[id] = LazyRowResources.Binding(prepare: prepare, retire: retire)
        lazyRowResources = resources
        if hasHeightHint(list), list.rowCount > 0 {
            list.rowHeights = hintedHeights(list, forEachItems(list, node: node))
            list.offsetsValid = false
            mark(list, .layout)
        }
        return true
    }

    private func supportsLazyRowResourceKey(_ node: Node) -> Bool {
        guard let key = node.prop(.key) else { return true }
        switch key {
        case .constant:
            return true
        case let .expr(index):
            let item = Int32(node.locals)
            return exprs[Int(index)].code.allSatisfy { instruction in
                switch instruction {
                case let .local(slot): return slot == item
                case .slot, .call, .host, .apply, .each: return false
                default: return true
                }
            }
        default:
            return false
        }
    }

    package func tracksLazyRowRemoval(_ root: Element) -> Bool {
        lazyRowResources?.removals[ObjectIdentifier(root)] != nil
    }

    @discardableResult
    package func mergeLazyRowRemovals(into removed: inout [Element]) -> Bool {
        guard let resources = lazyRowResources, !resources.removals.isEmpty else { return false }
        let count = removed.count
        let present = Set(removed.map { ObjectIdentifier($0) })
        for (id, removal) in resources.removals where !present.contains(id) {
            removed.append(removal.root)
        }
        return removed.count != count
    }

    package func finishLazyRowRemovals(_ removed: [Element]) {
        guard let resources = lazyRowResources, !resources.removals.isEmpty, !removed.isEmpty else { return }
        precondition(Thread.isMainThread)
        let retiring = removed.compactMap { resources.removals.removeValue(forKey: ObjectIdentifier($0)) }
        guard !retiring.isEmpty else { return }
        resources.retiringBatches += 1
        defer {
            resources.retiringBatches -= 1
            if lazyRowResources === resources, !resources.isActive { lazyRowResources = nil }
        }
        for removal in retiring {
            for lease in removal.leases { lease.end() }
        }
    }

    @discardableResult
    package func endLazyRowResources(detach: (Element) -> Void) -> Bool {
        guard let resources = lazyRowResources, resources.isActive, !resources.preparing else { return false }
        precondition(Thread.isMainThread)
        lazyRowResources = nil
        detach(root)
        for removal in resources.removals.values { detach(removal.root) }
        for removal in resources.removals.values {
            for lease in removal.leases { lease.end() }
        }
        for lease in resources.live.values { lease.end() }
        return true
    }

    @discardableResult
    public func realize(_ e: Element, row i: Int) -> Element? {
        guard !isPreparingLazyRowResource, let count = e.lazyRows?.count, i >= 0, i < count,
              e.lazyState.isRegisteredLazyList else { return nil }
        if let r = e.lazyRows?[i] { return r }
        if trust < .app, exceeded != nil || liveElements >= maximumElements {
            if exceeded == nil { exceeded = "more than \(maximumElements) elements" }
            return nil
        }
        let node = nodes[Int(e.node)]
        guard let item = forEachItem(e, node: node, at: i) else { return nil }
        meterEnter()
        defer { meterLeave() }
        let row = reuseLazyRow(e, node: node, item: item, index: i) ?? makeRow(e, node: node, item: item, index: i, resources: lazyRowResources)
        if let span = e.insertedSpan, span.contains(i) { row.dirty.insert(.inserted) }
        e.setLazyRow(i, row)
        var children: [Element] = []
        swap(&children, &e.storedChildren)
        children.append(row)
        swap(&children, &e.storedChildren)
        mark(e, .children, sameRowOrder: true)
        addDepsUp(e, from: row)
        noteLazyRowWindow(e)
        return row
    }

    package func textProjectionSlots(for list: Element) -> [Int] {
        var dependencies = SlotSet()
        var visited = Set<Int32>()
        func node(_ index: Int32, children: Bool) {
            guard nodes.indices.contains(Int(index)), visited.insert(index).inserted else { return }
            for prop in nodes[Int(index)].props {
                switch prop.value {
                case let .expr(index): dependencies.formUnion(exprs[Int(index)].deps)
                case let .binding(index) where prop.key != .scrollBinding && prop.key != .geometryBinding: dependencies.insert(Int(index))
                default: break
                }
            }
            if children { for child in nodes[Int(index)].children { node(child, children: true) } }
        }
        node(list.node, children: true)
        var parent = list.parent
        while let ancestor = parent {
            node(ancestor.node, children: false)
            parent = ancestor.parent
        }
        return dependencies.slots.filter { slots.indices.contains($0) }
    }

    package final class TextProjectionBatch {
        fileprivate let source: LoomRuntime
        fileprivate lazy var document: Document = {
            var document = source.document
            document.nodes.append(Node(kind: .list, props: [Prop(.spacing, .constant(.int(0)))]))
            document.root = Int32(document.nodes.count - 1)
            return document
        }()
        fileprivate lazy var scan = LoomDocumentScan(document)
        fileprivate var admitted: (slots: [Value], sizes: [Int], remaining: Int)?

        package init(_ source: LoomRuntime) {
            self.source = source
        }

        fileprivate var slots: [Value] {
            let values = source.slots
            if values.count == document.state.count { return values }
            return document.state.indices.map { values.indices.contains($0) ? values[$0] : document.state[$0].initial }
        }
    }

    package func projectLazyRow(_ list: Element, index: Int, environment: LoomEnvironment, maximumElements: Int, batch: TextProjectionBatch) -> (runtime: LoomRuntime, row: Element)? {
        guard batch.source === self, trust == .app, !hasPendingChanges, !hasPendingLazyRowRemovals, !hasLazyRowResources,
              list.isLazy, index >= 0, index < list.rowCount, let parent = list.layoutParent, parent.kind == .list, !list.isLazyGrid else { return nil }
        let node = nodes[Int(list.node)]
        let value = structuralValue(list, node, .items)
        let mapped = list.displayOrder.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? index
        guard let item = item(of: value, at: mapped) else { return nil }
        let projection = LoomRuntime(document: batch.document, lazy: false, trust: .user, sharesStaticStyles: true, projectionBatch: batch, maximumElements: maximumElements)
        guard projection.exceeded == nil else { return nil }
        projection.hostEnvironment = nil
        projection.environment = environment
        let projectedList = Element(node: list.node, kind: .group, scope: LocalScope.make(list.scope))
        projectedList.storedStyle.font = list.effectiveFont
        projectedList.storedStyle.fontSet = true
        projectedList.storedStyle.foreground = list.effectiveForeground
        projection.root.children = [projectedList]
        projectedList.parent = projection.root
        projection.meterEnter()
        let row = projection.makeRow(projectedList, node: node, item: item, index: index)
        projection.meterLeave()
        projectedList.children = [row]
        projection.recomputeSubtree(projectedList)
        projection.recomputeSubtree(projection.root)
        guard projection.exceeded == nil else { return nil }
        return (projection, row)
    }

    public func endInsertions() {
        pruneLazyLists()
        for fe in lazyLists {
            guard fe.insertedSpan != nil else { continue }
            fe.insertedSpan = nil
        }
    }

    public func unrealize(_ e: Element, row i: Int) {
        guard !isPreparingLazyRowResource, let count = e.lazyRows?.count, i >= 0, i < count, let row = e.lazyRows?[i],
              e.lazyState.isRegisteredLazyList else { return }
        e.setLazyRow(i, nil)
        let n = e.children.count
        var a = 0, b = n - 1
        var children: [Element] = []
        swap(&children, &e.storedChildren)
        while a <= b {
            if children[a] === row { children.remove(at: a); break }
            if children[b] === row { children.remove(at: b); break }
            a += 1
            b -= 1
        }
        swap(&children, &e.storedChildren)
        parkLazyRow(row, list: e)
        mark(e, .children, sameRowOrder: true)
    }

    private func parkLazyRow(_ row: Element, list: Element) {
        let count = removeCounting(row)
        dropGeometryTargets(in: row)
        guard !document.hasAppearanceHandlers || !(row.keepsScope || handlesAppearance(row)) else { return }
        guard !runsExclusiveAction(row) else { return }
        let id = ObjectIdentifier(list)
        let structure = rowTemplateHasConditionals(list.node) ? lazyRowStructure(row) : .empty
        var pool = parkedLazyRows.removeValue(forKey: id) ?? []
        pool.append(ParkedLazyRow(row: row, structure: structure, elementCount: count))
        let limit = parkedLazyRowLimit(for: list)
        if pool.count > limit {
            let extra = pool.count - limit
            for dropped in pool.prefix(extra) { discardNestedParkedLazyRows(dropped.row) }
            pool.removeFirst(extra)
        }
        parkedLazyRows[id] = pool
        if list.rowCount == 0 { discardParkedLazyRows(list) }
    }

    private func handlesAppearance(_ e: Element) -> Bool {
        e.style.onAppear != nil || e.style.onDisappear != nil || e.children.contains(where: handlesAppearance)
    }

    private func runsExclusiveAction(_ row: Element) -> Bool {
        guard let running = asyncState?.activeExclusive, !running.isEmpty else { return false }
        return running.contains { key in
            var element = key.element?.element
            while let current = element, current !== row { element = current.parent }
            return element != nil
        }
    }

    private func noteLazyRowWindow(_ list: Element) {
        let id = ObjectIdentifier(list)
        parkedLazyRowWindows[id] = max(parkedLazyRowWindows[id] ?? 0, list.children.count)
    }

    private func parkedLazyRowLimit(for list: Element) -> Int {
        let window = max(parkedLazyRowWindows[ObjectIdentifier(list)] ?? 0, list.children.count, list.renderedRange.count, list.createdRange.count)
        return max(parkedLazyRowFloor, window)
    }

    private func discardParkedLazyRows(_ list: Element) {
        let id = ObjectIdentifier(list)
        parkedLazyRows[id] = nil
        parkedLazyRowWindows[id] = nil
    }

    private func discardNestedParkedLazyRows(_ row: Element) {
        if row.isLazy { discardParkedLazyRows(row) }
        Element.withEach(row.children) { discardNestedParkedLazyRows($0) }
    }

    private func discardParkedLazyRows(reading changed: SlotSet) {
        for (list, pool) in parkedLazyRows {
            let current = pool.filter { !$0.row.subtreeDeps.intersects(changed) }
            if current.count < pool.count { parkedLazyRows[list] = current.isEmpty ? nil : current }
        }
    }

    private func reuseLazyRow(_ list: Element, node: Node, item: Value, index: Int) -> Element? {
        let id = ObjectIdentifier(list)
        guard !refreshing, let match = parkedLazyRowIndex(list, node: node, item: item, index: index),
              let entry = parkedLazyRows[id]?.remove(at: match) else { return nil }
        if parkedLazyRows[id]?.isEmpty == true { parkedLazyRows[id] = nil }
        let row = entry.row
        guard retireParkedLazyRowResources(row), !row.subtreeDeps.intersects(activeSlotChanges),
              !row.subtreeDeps.intersects(changedSlots) else {
            discardNestedParkedLazyRows(row)
            return nil
        }
        rebindLazyRow(row, elementCount: entry.elementCount, list: list, node: node, item: item, index: index)
        return row
    }

    private func parkedLazyRowIndex(_ list: Element, node: Node, item: Value, index: Int) -> Int? {
        guard let pool = parkedLazyRows[ObjectIdentifier(list)], !pool.isEmpty else { return nil }
        guard rowTemplateHasConditionals(list.node),
              let planned = plannedLazyRowStructure(list, node: node, item: item, index: index) else { return pool.count - 1 }
        return pool.lastIndex { $0.structure == planned }
    }

    private func rebindLazyRow(_ row: Element, elementCount: Int, list: Element, node: Node, item: Value, index: Int) {
        dropPendingRemoved(row)
        liveElements += elementCount
        prepareReboundLazyRow(row)
        row.parent = list
        let scope = row.scope
        let base = Int(node.locals)
        scope.copyPrefix(from: list.scope, count: base)
        scope.set(base, item)
        scope.set(base + 1, .int(index))
        row.key = rowKey(node, scope: scope, item: item)
        prepareLazyRowResources(row, list: list, item: item)
        let earlierValueChanges = valueChanges.count
        Element.withEach(row.children) { child in
            update(child, changed: SlotSet(), localsChanged: true)
        }
        valueChanges.removeSubrange(earlierValueChanges...)
        refreshReboundLazyRow(row)
        recomputeSubtree(row)
    }

    private func prepareReboundLazyRow(_ e: Element) {
        e.resetSingleForReuse()
        if !e.storedStyle.tooltip.isEmpty { realizedTooltipCount += 1 }
        let census = PointerCensus(of: e)
        if !census.isEmpty { countPointerCensus(from: [], to: census) }
        Element.withEach(e.children) { prepareReboundLazyRow($0) }
    }

    private func prepareLazyRowResources(_ row: Element, list: Element, item: Value) {
        guard let resources = lazyRowResources, let binding = resources.bindings[ObjectIdentifier(list)], trust == .app, lazyAllowed else { return }
        precondition(Thread.isMainThread)
        let lifetime = LoomLazyRowLifetime(key: row.key)
        resources.live[ObjectIdentifier(row)] = LazyRowResources.Lease(lifetime: lifetime, retire: binding.retire)
        resources.preparing = true
        binding.prepare(lifetime, item)
        resources.preparing = false
    }

    private func retireParkedLazyRowResources(_ row: Element) -> Bool {
        guard let resources = lazyRowResources, let removal = resources.removals.removeValue(forKey: ObjectIdentifier(row)) else { return true }
        let outerChanges = lazyRowRetirementChanges
        lazyRowRetirementChanges = (SlotSet(), false)
        for lease in removal.leases { lease.end() }
        if lazyRowResources === resources, !resources.isActive { lazyRowResources = nil }
        let changes = lazyRowRetirementChanges
        lazyRowRetirementChanges = outerChanges
        guard let changes else { return true }
        lazyRowRetirementChanges?.slots.formUnion(changes.slots)
        if changes.refreshedEnvironment { lazyRowRetirementChanges?.refreshedEnvironment = true }
        return !changes.refreshedEnvironment && !row.subtreeDeps.intersects(changes.slots)
    }

    private func dropPendingRemoved(_ row: Element) {
        guard !pending.removed.isEmpty else { return }
        var list: [Element] = []
        swap(&list, &pending.removed)
        if let index = list.lastIndex(where: { $0 === row }) {
            list.remove(at: index)
        }
        swap(&list, &pending.removed)
    }

    private func refreshReboundLazyRow(_ row: Element) {
        func visit(_ e: Element) {
            e.dirty.formUnion([.created, .paint, .layout])
            e.needsLayout = true
            e.subtreeNeedsLayout = true
            e.cullPlain = 0
            e.rendered = false
            e.touched = true
            e.measuredFor = nil
            e.textLayout = nil
            if e.kind == .scroll { registerScrollTarget(e) }
            if e.isLazy { registerLazyList(e) }
            if e.style.geometryBinding != nil || e.style.scrollBinding != nil {
                geometryTargets.append(LoomGeometryTarget(e))
            }
            if e.kind == .forEach, let binding = forEachBinding(e.node) {
                boundLists[binding.target, default: [:]][ObjectIdentifier(e)] = e
            }
            if !e.selectorKeys.isEmpty {
                var keys: [(slot: Int, key: Value)] = []
                swap(&keys, &e.selectorKeys)
                for k in keys { removeSelector(e, from: &selectors[k.slot, default: [:]][k.key]) }
                swap(&keys, &e.selectorKeys)
            }
            let plan = propPlan(Int(e.node))
            if e !== row { e.mayPaint = plan.mayPaint }
            if !plan.selectors.isEmpty {
                for selector in plan.selectors {
                    register(e, slot: selector.slot, key: selector.key.value(slots, e.locals))
                }
            }
            if !isBuildingInitialTree { notePendingChanged(e) }
            Element.withEach(e.children) { visit($0) }
        }
        visit(row)
    }

    private func dropGeometryTargets(in root: Element) {
        guard !geometryTargets.isEmpty else { return }
        var ids = Set<ObjectIdentifier>()
        func collect(_ e: Element) {
            if e.style.geometryBinding != nil || e.style.scrollBinding != nil {
                ids.insert(ObjectIdentifier(e))
            }
            Element.withEach(e.children) { collect($0) }
        }
        collect(root)
        guard !ids.isEmpty else { return }
        geometryTargets.removeAll { target in
            guard let element = target.element else { return true }
            return ids.contains(ObjectIdentifier(element))
        }
    }

    private func rowTemplateHasConditionals(_ nodeId: Int32) -> Bool {
        if let cached = lazyRowHasConditionals[nodeId] { return cached }
        var found = false
        func walk(_ id: Int32) {
            guard !found else { return }
            let child = nodes[Int(id)]
            if child.kind == .conditional {
                found = true
                return
            }
            if child.kind == .forEach { return }
            for grandchild in child.children { walk(grandchild) }
        }
        for child in nodes[Int(nodeId)].children { walk(child) }
        lazyRowHasConditionals[nodeId] = found
        return found
    }

    private func lazyRowStructure(_ row: Element) -> LazyRowStructure {
        var keys = LazyRowStructure.empty
        func walk(_ e: Element) {
            if e.kind == .conditional { keys.append(e.key == .bool(true)) }
            Element.withEach(e.children) { walk($0) }
        }
        Element.withEach(row.children) { walk($0) }
        return keys
    }

    private func plannedLazyRowStructure(_ list: Element, node: Node, item: Value, index: Int) -> LazyRowStructure? {
        let base = Int(node.locals)
        let needed = base + 2
        let scope: LocalScope
        if let cached = structureProbeScope, cached.count >= needed {
            scope = cached
        } else {
            scope = LocalScope.make(capacity: needed)
            structureProbeScope = scope
        }
        scope.setCount(needed)
        scope.copyPrefix(from: list.scope, count: base)
        scope.set(base, item)
        scope.set(base + 1, .int(index))
        defer {
            for i in 0..<needed { scope.set(i, .null) }
        }
        var keys = LazyRowStructure.empty
        var unknown = false
        func walk(_ id: Int32, _ scope: LocalScope) {
            guard !unknown else { return }
            let child = nodes[Int(id)]
            switch child.kind {
            case .bind, .forEach:
                unknown = true
            case .conditional:
                let cond = plannedCondition(child, scope: scope)
                keys.append(cond)
                let branch = cond ? child.children.first : (child.children.count > 1 ? child.children[1] : nil)
                guard let branch else { return }
                let branchNode = nodes[Int(branch)]
                if branchNode.kind == .group {
                    for grandchild in branchNode.children { walk(grandchild, scope) }
                } else {
                    walk(branch, scope)
                }
            default:
                for grandchild in child.children { walk(grandchild, scope) }
            }
        }
        for child in node.children { walk(child, scope) }
        return unknown ? nil : keys
    }

    private func plannedCondition(_ node: Node, scope: LocalScope) -> Bool {
        switch node.prop(.condition) {
        case let .constant(value):
            return value.isTruthy
        case let .expr(index):
            return eval(index, scope).isTruthy
        case let .binding(slot):
            return slots.indices.contains(Int(slot)) ? slots[Int(slot)].isTruthy : false
        default:
            return false
        }
    }
    private struct SelectorView {
        let element: Element
        let position: Int
    }

    private var selectors: [Int: [Value: [ObjectIdentifier: SelectorView]]] = [:]
    private var selectorCount = 0
    private var selectorSeen: [Int: Value] = [:]
    private var pending = UpdateResult()
    private var pendingAnimation: Double = 0
    private var actionEffects = 0
    private var pendingAnimationCurve: LoomCurve?
    private let exprs: [Expr]
    private var fusedExprs: [Expr] = []
    private var fuseState: [UInt8] = []
    private var propPlans: [NodePropPlan?] = []

    private struct PropPlan {
        let key: PropKey
        let binding: Bool
        let source: Int32
    }

    private final class StaticStyle {
        let style: Style
        init(_ style: Style) { self.style = style }
    }

    private final class NodePropPlan {
        static let empty = NodePropPlan()
        let dynamic: [PropPlan]
        let deps: SlotSet
        let selectors: [(slot: Int, key: Operand)]
        let usesLocals: Bool
        let mayPaint: Bool
        let staticPrefix: Int
        let staticStyle: StaticStyle?

        init(dynamic: [PropPlan] = [], deps: SlotSet = .empty, selectors: [(slot: Int, key: Operand)] = [],
             usesLocals: Bool = false, mayPaint: Bool = false, staticPrefix: Int = 0, staticStyle: StaticStyle? = nil) {
            self.dynamic = dynamic
            self.deps = deps
            self.selectors = selectors
            self.usesLocals = usesLocals
            self.mayPaint = mayPaint
            self.staticPrefix = staticPrefix
            self.staticStyle = staticStyle
        }

        func sharing(_ style: Style) -> NodePropPlan {
            NodePropPlan(dynamic: dynamic, deps: deps, selectors: selectors, usesLocals: usesLocals, mayPaint: mayPaint,
                         staticPrefix: staticPrefix, staticStyle: StaticStyle(style))
        }
    }

    @inline(__always)
    private func propPlan(_ n: Int) -> NodePropPlan {
        if n < propPlans.count, let plan = propPlans[n] { return plan }
        return buildPropPlan(n)
    }

    @inline(__always)
    private func initialPropPlan(_ n: Int) -> NodePropPlan {
        guard n < propPlans.count, let plan = propPlans[n] else { return buildPropPlan(n) }
        return plan.staticPrefix > 0 && plan.staticStyle == nil ? buildStaticStyle(n, plan) : plan
    }

    @inline(never)
    private func buildStaticStyle(_ n: Int, _ plan: NodePropPlan) -> NodePropPlan {
        var style = Style()
        for p in nodes[n].props.prefix(plan.staticPrefix) {
            guard case let .constant(v) = p.value else { continue }
            switch p.key {
            case .condition, .items, .key, .rowHeight: continue
            default: style.apply(p.key, v)
            }
        }
        if style.alignCode == Style.alignUnparsed { style.cacheAlignCode(Style.alignCode(style.align)) }
        let shared = plan.sharing(style)
        var plans: [NodePropPlan?] = []
        swap(&plans, &propPlans)
        plans[n] = shared
        swap(&plans, &propPlans)
        return shared
    }

    @inline(never)
    private func shareStaticStyle(_ e: Element, _ plan: NodePropPlan) -> Int {
        guard let shared = plan.staticStyle else { return -1 }
        e.storedStyle = shared.style
        return plan.staticPrefix - 1
    }

    private static func staticPrefix(_ node: Node) -> Int {
        guard node.kind != .bind else { return 0 }
        var count = 0, applied = 0
        var dynamicText = false
        scan: for p in node.props {
            if count == 0, node.kind == .text, p.key == .text, case .expr = p.value {
                dynamicText = true
                count += 1
                continue
            }
            guard case .constant = p.value else { break }
            if dynamicText && (p.key == .text || p.key == .spans || p.key == .busy) { break }
            switch p.key {
            case .loadMore, .tooltip, .binding, .svg, .scrollBinding, .geometryBinding: break scan
            case .condition, .items, .key, .rowHeight: break
            default: applied += 1
            }
            count += 1
        }
        return applied > 0 ? count : 0
    }

    var staticStyleCount: Int { propPlans.reduce(0) { $0 + ($1?.staticStyle == nil ? 0 : 1) } }

    @inline(never)
    private func buildPropPlan(_ n: Int) -> NodePropPlan {
        let node = nodes[n]
        var dynamic: [PropPlan] = []
        var deps = SlotSet()
        var selectors: [(slot: Int, key: Operand)] = []
        var usesLocals = false
        var mayPaint = shaderTextureLayers?.contains(n) == true
        for p in node.props {
            switch p.value {
            case let .expr(x):
                dynamic.append(PropPlan(key: p.key, binding: false, source: x))
                let ex = exprs[Int(x)]
                usesLocals = usesLocals || ex.usesLocals
                if node.kind != .bind, p.key != .rowHeight, let selector = ex.selector, ex.deps.isOnly(selector.slot) {
                    selectors.append(selector)
                } else {
                    deps.formUnion(ex.deps)
                }
                switch p.key {
                case .background, .borderWidth, .opacity, .shadow, .scale, .rotation, .offsetX, .offsetY, .zIndex: mayPaint = true
                default: break
                }
            case let .binding(slot) where node.kind != .bind:
                dynamic.append(PropPlan(key: p.key, binding: true, source: slot))
                deps.insert(Int(slot))
            default: break
            }
        }
        let prefix = sharesStaticStyles ? LoomRuntime.staticPrefix(node) : 0
        let plan = dynamic.isEmpty && prefix == 0 && !mayPaint ? NodePropPlan.empty :
            NodePropPlan(dynamic: dynamic, deps: deps, selectors: selectors, usesLocals: usesLocals, mayPaint: mayPaint, staticPrefix: prefix)
        var plans: [NodePropPlan?] = []
        swap(&plans, &propPlans)
        if plans.isEmpty { plans = [NodePropPlan?](repeating: nil, count: nodes.count) }
        plans[n] = plan
        swap(&plans, &propPlans)
        return plan
    }
    private let nodes: [Node]
    private let sharesStaticStyles: Bool
    private var treeState: [UInt8] = []

    private func setTreeState(_ i: Int, _ v: UInt8) {
        var states: [UInt8] = []
        swap(&states, &treeState)
        states[i] = v
        swap(&states, &treeState)
    }
    private var trees: [FastTree?] = []
    @inline(never)
    private func buildTree(_ i: Int) -> FastTree? {
        setTreeState(i, LoomRuntime.treeNone)
        guard case .none = exprs[i].fast, let t = FastTree.build(exprs[i].code) else { return nil }
        if trees.isEmpty { trees = [FastTree?](repeating: nil, count: exprs.count) }
        trees[i] = t
        setTreeState(i, LoomRuntime.treeReady)
        return t
    }

    private func runTree(_ tree: FastTree, _ locals: ValueBuffer) -> Value {
        let start = VM.stepLimit - Swift.max(VM.stepLimit, LoomRuntimeLimits.appExpressionSteps)
        var steps = start
        let value = tree.eval(slots, locals, tree.usesEnvironment ? hostEnvironment ?? environment : nil, &steps)
        work += steps - start
        return value
    }

    private static let treeWarm = 256
    private static let fuseAfter: UInt8 = 16

    private func noteInterpreted(_ i: Int) {
        if fuseState.isEmpty { fuseState = [UInt8](repeating: 0, count: exprs.count) }
        let state = fuseState[i]
        guard state < LoomRuntime.fuseAfter else { return }
        if state + 1 == LoomRuntime.fuseAfter { fuse(from: i) } else { fuseState[i] = state + 1 }
    }

    @inline(never)
    private func fuse(from root: Int) {
        if fuseState.isEmpty { fuseState = [UInt8](repeating: 0, count: exprs.count) }
        var pending = [root]
        while let i = pending.popLast() {
            guard exprs.indices.contains(i), fuseState[i] != LoomRuntime.treeReady else { continue }
            fuseState[i] = LoomRuntime.treeReady
            if fusedExprs.isEmpty { fusedExprs = exprs }
            fusedExprs[i] = exprs[i].fusing()
            for c in exprs[i].callees() { pending.append(c.index) }
        }
    }
    private static let treeAfter: UInt8 = 8
    private static let treeReady: UInt8 = 254
    private static let treeNone: UInt8 = 255
    private let prepared: LoomPreparedDocument?
    private let sharedKernels: [LoomPreparedDocument.CachedKernel?]
    private var kernelState: [UInt8] = []
    private var kernels: [Kernel?] = []
    private static let kernelAfter: UInt8 = 16
    private static let kernelSpeculative: UInt8 = 252
    private static let kernelPlain: UInt8 = 253

    @inline(__always)
    private func kernel(_ i: Int) -> Kernel? {
        guard compiledTiers, i >= 0, i < exprs.count, exprs[i].compiles else { return nil }
        if kernelState.count != exprs.count { kernelState = [UInt8](repeating: 0, count: exprs.count) }
        let state = kernelState[i]
        if state == LoomRuntime.kernelSpeculative || state == LoomRuntime.kernelPlain { return i < kernels.count ? kernels[i] : nil }
        if state >= LoomRuntime.treeNone { return nil }
        if state == 0, storedTrust == .app, i < sharedKernels.count, let cached = sharedKernels[i] { return adoptKernel(i, cached) }
        if !(storedTrust == .app && exprs[i].iterates), state + 1 < LoomRuntime.kernelAfter {
            kernelState[i] = state + 1
            return nil
        }
        return buildKernel(i, speculate: true)
    }

    @inline(never)
    private func adoptKernel(_ i: Int, _ cached: LoomPreparedDocument.CachedKernel) -> Kernel? {
        guard case let .built(template) = cached else {
            kernelState[i] = LoomRuntime.treeNone
            return nil
        }
        let k = template.instance()
        if kernels.count != exprs.count { kernels = [Kernel?](repeating: nil, count: exprs.count) }
        kernels[i] = k
        kernelState[i] = LoomRuntime.kernelSpeculative
        adoptedKernels += 1
        prepared?.noteAdopted()
        return k
    }

    private(set) var adoptedKernels = 0
    var compiledKernelCount: Int { kernels.reduce(0) { $0 + ($1 == nil ? 0 : 1) } }

    @inline(never)
    private func buildKernel(_ i: Int, speculate: Bool) -> Kernel? {
        kernelState[i] = LoomRuntime.treeNone
        let built: Kernel?
        if let prepared {
            built = prepared.kernel(i, exprs, speculate: speculate)
        } else {
            built = Kernel.build(i, exprs, speculate: speculate)
        }
        guard let k = built else { return nil }
        if kernels.count != exprs.count { kernels = [Kernel?](repeating: nil, count: exprs.count) }
        kernels[i] = k
        kernelState[i] = speculate ? LoomRuntime.kernelSpeculative : LoomRuntime.kernelPlain
        return k
    }

    @inline(never)
    private func kernelMissed(_ i: Int, _ k: Kernel) {
        guard k.deopts >= 8, k.deopts * 4 >= k.runs else { return }
        kernels[i] = nil
        if kernelState[i] == LoomRuntime.kernelSpeculative {
            _ = buildKernel(i, speculate: false)
        } else {
            kernelState[i] = LoomRuntime.treeNone
        }
    }

    var compiledTiers = true
    private var inPlaceState: [UInt8] = []
    private(set) var inPlaceKernels: [Int32: Kernel] = [:]

    @inline(__always)
    private func assign(_ s: Int32, _ e: Int32, _ locals: [Value]) {
        if trust == .app, compiledTiers, assignInPlace(s, e, locals) { return }
        set(slot: Int(s), eval(e, locals))
    }

    private func assignInPlace(_ s: Int32, _ e: Int32, _ locals: [Value]) -> Bool {
        let i = Int(e)
        guard i >= 0, i < exprs.count, s >= 0, Int(s) < slots.count else { return false }
        if inPlaceState.count != exprs.count { inPlaceState = [UInt8](repeating: 0, count: exprs.count) }
        let state = inPlaceState[i]
        if state == LoomRuntime.treeNone { return false }
        let code = exprs[i].code
        guard code.count == 2, case .slot(s) = code[0], case .each(.map, _, _) = code[1] else {
            if state == 0 { inPlaceState[i] = LoomRuntime.treeNone }
            return false
        }
        #if DEBUG || LOOM_DIAGNOSTICS
        if diagnostics != nil { return false }
        #endif
        guard !isPreparingLazyRowResource, case .list = slots[Int(s)] else { return false }
        if state < LoomRuntime.kernelAfter {
            inPlaceState[i] = state + 1
            return false
        }
        if state == LoomRuntime.kernelAfter {
            inPlaceState[i] = LoomRuntime.treeNone
            guard let k = Kernel.buildInPlace(i, exprs, slot: s) else { return false }
            k.scratch = KLoopRun(limit: 0, start: 0)
            inPlaceKernels[e] = k
            inPlaceState[i] = LoomRuntime.kernelSpeculative
        }
        guard let k = inPlaceKernels[e], let r = k.scratch else { return false }
        r.reset()
        var taken = Value.null
        swap(&taken, &slots[Int(s)])
        guard case var .list(items) = taken else {
            slots[Int(s)] = taken
            return false
        }
        taken = .null
        let start = VM.stepLimit - Swift.max(VM.stepLimit, LoomRuntimeLimits.appExpressionSteps)
        var steps = start
        let env = hostEnvironment ?? environment
        let ok = k.runInPlace(&items, slots, ValueBuffer(locals), env, exprs, &steps, r)
        slots[Int(s)] = .list(items)
        stats.evaluations += 1
        guard ok else {
            if k.deopts >= 8, k.deopts * 4 >= k.runs {
                inPlaceKernels[e] = nil
                inPlaceState[i] = LoomRuntime.treeNone
            }
            return false
        }
        work += steps - start
        if r.changed { noteListEdit(Int(s)) }
        return true
    }

    private var loopState: [UInt8] = []
    private(set) var loopKernels: [Int32: KLoop] = [:]

    @inline(__always)
    private func runLoopKernel(_ action: Int32, _ locals: inout [Value]) {
        let a = Int(action)
        guard a >= 0, a < document.actions.count else { return }
        if loopState.count != document.actions.count { loopState = [UInt8](repeating: 0, count: document.actions.count) }
        let state = loopState[a]
        if state == LoomRuntime.treeNone { return }
        enterLoopKernel(a, state, &locals)
    }

    @inline(never)
    private func enterLoopKernel(_ a: Int, _ state: UInt8, _ locals: inout [Value]) {
        #if DEBUG || LOOM_DIAGNOSTICS
        if diagnostics != nil { return }
        #endif
        if isPreparingLazyRowResource { return }
        if state == 0 {
            loopState[a] = KLoop.header(document.actions, a) == nil ? LoomRuntime.treeNone : 1
            return
        }
        if state < LoomRuntime.kernelAfter {
            loopState[a] = state + 1
            return
        }
        if state == LoomRuntime.kernelAfter {
            guard buildLoopKernel(a, locals, speculate: true) else { return }
        }
        guard let loop = loopKernels[Int32(a)] else { return }
        guard loop.localCount <= LoomRuntimeLimits.actionLocals else { return }
        while locals.count < loop.localCount { locals.append(.null) }
        let r = KLoopRun(limit: LoomRuntime.actionStepLimit - actionSteps, start: VM.stepLimit - Swift.max(VM.stepLimit, LoomRuntimeLimits.appExpressionSteps))
        let env = hostEnvironment ?? environment
        let program = exprs
        var taken: [Value] = []
        swap(&taken, &slots)
        let ok = loop.run(&taken, &locals, env, program, r)
        swap(&taken, &slots)
        actionSteps += r.asteps
        work += r.work
        stats.evaluations += r.iterations
        for s in r.dirty { noteListEdit(Int(s)) }
        if !ok, loop.deopts >= 8, loop.deopts * 4 >= loop.runs {
            loopKernels[Int32(a)] = nil
            if loopState[a] == LoomRuntime.kernelSpeculative {
                _ = buildLoopKernel(a, locals, speculate: false)
            } else {
                loopState[a] = LoomRuntime.treeNone
            }
        }
    }

    private func buildLoopKernel(_ a: Int, _ locals: [Value], speculate: Bool) -> Bool {
        loopState[a] = LoomRuntime.treeNone
        guard let loop = KLoop.build(a, document.actions, exprs, locals, slots, speculate: speculate) else { return false }
        loopKernels[Int32(a)] = loop
        loopState[a] = speculate ? LoomRuntime.kernelSpeculative : LoomRuntime.kernelPlain
        return true
    }

    private func noteListEdit(_ slot: Int) {
        guard slot >= 0, slot < slots.count else { return }
        if let mainState = offMainMain, !mainState.suppressInvalidation { invalidateOffMainSlot(slot, mainState) }
        let wasClean = changedSlots.isEmpty
        changedFields[slot] = nil
        invalidateListState(slot: slot, fields: nil)
        noteChangedSlot(slot)
        if wasClean { delegate?.loomRuntimeNeedsFlush(self) }
    }

    @inline(__always)
    private func runKernel(_ i: Int, _ locals: ValueBuffer, allowance: Int) -> Value? {
        guard let k = kernel(i) else { return nil }
        let start = VM.stepLimit - Swift.max(VM.stepLimit, allowance)
        var steps = start
        if let r = k.run(slots, locals, hostEnvironment ?? environment, fusedExprs.isEmpty ? exprs : fusedExprs, &steps) {
            work += steps - start
            return r
        }
        kernelMissed(i, k)
        return nil
    }

    private let maximumElements: Int

    public convenience init(document: Document, environment: LoomEnvironment? = nil, initialState: [String: Value] = [:], lazy: Bool = true, libraries: LoomLibraries? = nil, trust: LoomTrust = .untrusted, maximumElements: Int = LoomRuntimeLimits.elements, profiler: LoomProfiler? = nil, spanTextLayout: LoomSpanTextLayout? = nil, imageSizes: ((String) -> CGSize?)? = nil) {
        self.init(document: document, environment: environment, initialState: initialState, lazy: lazy, libraries: libraries, trust: trust, sharesStaticStyles: true, projectionBatch: nil, maximumElements: maximumElements, profiler: profiler, spanTextLayout: spanTextLayout, imageSizes: imageSizes)
    }

    convenience init(document: Document, trust: LoomTrust, sharesStaticStyles: Bool) {
        self.init(document: document, trust: trust, sharesStaticStyles: sharesStaticStyles, projectionBatch: nil)
    }

    private init(document: Document, environment: LoomEnvironment? = nil, initialState: [String: Value] = [:], lazy: Bool = true, libraries: LoomLibraries? = nil, trust: LoomTrust = .untrusted, sharesStaticStyles: Bool, projectionBatch: TextProjectionBatch?, maximumElements: Int = LoomRuntimeLimits.elements, profiler: LoomProfiler? = nil, spanTextLayout: LoomSpanTextLayout? = nil, imageSizes: ((String) -> CGSize?)? = nil) {
        let prepared = projectionBatch == nil ? LoomDocumentCache.prepared(document) : nil
        self.prepared = prepared
        sharedKernels = prepared?.speculativeKernels() ?? []
        self.maximumElements = min(max(1, maximumElements), LoomRuntimeLimits.elements)
        self.profiler = profiler
        self.sharesStaticStyles = sharesStaticStyles
        shaderTextureLayers = trust == .app ? document.meta["shaderTextureLayers"]?.asList.map { list in
            Set(list.prefix(document.nodes.count).compactMap { value in
                guard case let .int(index) = value, document.nodes.indices.contains(index) else { return nil }
                return index
            })
        } : nil
        self.document = document
        self.libraries = libraries
        storedTrust = trust
        self.lazyAllowed = lazy
        self.exprs = document.exprs
        self.nodes = document.nodes
        let scan = projectionBatch?.scan ?? prepared?.scan ?? LoomDocumentScan(document)
        self.hasPagers = scan.hasPagers
        self.declinesFocus = scan.declinesFocus
        self.hasLoadMore = scan.hasLoadMore
        self.hasGeometryBindings = scan.hasGeometryBindings
        self.hasBlocksPaging = scan.hasBlocksPaging
        self.hasSwallowsScroll = scan.hasSwallowsScroll
        self.hasDragThresholds = scan.hasDragThresholds
        self.hasBusy = scan.hasBusy
        self.hasBeenBusy = scan.hasConstantBusy
        self.hasTransitions = scan.hasTransitions
        self.hasOpacity = scan.hasOpacity
        self.hasTabOptOuts = scan.hasTabOptOuts
        self.hasAdjustables = scan.hasAdjustables
        self.environment = environment
        self.imageSizes = imageSizes
        self.spanTextLayout = spanTextLayout
        self.slots = projectionBatch?.slots ?? document.state.map { initialState[$0.name] ?? $0.initial }
        if trust < .app { resetSlotLimits(reusing: projectionBatch) }
        resolveHost()
        meterEnter()
        self.root = instantiate(document.root, scope: LocalScope.empty, parent: nil)
        meterLeave()
        isBuildingInitialTree = false
        var fresh = UpdateResult()
        swap(&fresh, &pending)
        pending.needsLayout = true
    }

    private func resetSlotLimits(reusing batch: TextProjectionBatch? = nil) {
        if let admitted = batch?.admitted {
            if LazyEdit.sameListStorage(admitted.slots, slots) {
                slotSizes = admitted.sizes
                remainingStateBytes = admitted.remaining
                return
            }
            batch?.admitted = nil
        }
        remainingStateBytes = LoomRuntimeLimits.stateBytes
        slotSizes = []
        for i in slots.indices {
            let size: Int
            if let admitted = LoomRuntimeLimits.externalSize(slots[i], byteLimit: remainingStateBytes) {
                size = admitted
            } else {
                slots[i] = .null
                size = 0
                exceeded = "state memory limit"
            }
            remainingStateBytes -= size
            slotSizes.append(size)
        }
        if exceeded == nil { batch?.admitted = (slots, slotSizes, remainingStateBytes) }
    }

    public func value(of name: String) -> Value? {
        document.slot(named: name).map { slots[$0] }
    }

    public func set(_ name: String, _ value: Value) {
        if let s = document.slot(named: name) { set(slot: s, value) }
    }

    public func set(_ name: String, _ value: Value, animation: Double) {
        guard let s = document.slot(named: name) else { return }
        let requested = pendingAnimation
        if animation > 0 { pendingAnimation = max(requested, animation) }
        if !set(slot: s, value) { pendingAnimation = requested }
    }

    public func animateNextFlush(_ duration: Double, curve: LoomCurve? = nil) {
        guard duration.isFinite, duration > 0 else { return }
        pendingAnimation = max(pendingAnimation, duration)
        if let curve { pendingAnimationCurve = curve }
    }

    public func setKeyedListSnapshot(_ name: String, _ value: Value) {
        guard let slot = document.slot(named: name) else { return }
        guard LoomListOps.enabled, let targets = offMainHub().targetsBySlot[slot] else {
            set(slot: slot, value)
            return
        }
        switch LoomOffMainListDiffer.diffSlot(old: slots[slot], new: value, targets: targets, exprs: exprs) {
        case .unchanged:
            break
        case .full:
            set(slot: slot, value)
        case let .delta(delta):
            if !delta.fieldPatches.isEmpty { applyRecordFields(slot: slot, patches: delta.fieldPatches) }
            for (field, ops) in delta.listOps { applyListOps(slot: slot, field: field, ops) }
        }
    }

    public func publish(_ name: String, _ value: Value) {
        guard let s = document.slot(named: name) else { return }
        publish(slot: s, value)
    }

    public func publish(slot: Int, _ value: Value) {
        if Thread.isMainThread {
            if let successor, document.state.indices.contains(slot) {
                successor.set(document.state[slot].name, value)
            } else {
                set(slot: slot, value)
            }
        } else {
            publishOffMain(slot: slot, value, notifyChange: false)
        }
    }

    private func publishOffMain(slot: Int, _ value: Value, notifyChange: Bool, token: SourceToken? = nil) {
        guard slot >= 0, slot < document.state.count else { return }
        guard LoomListOps.enabled, LoomListOps.offMain, let targets = offMainHub().targetsBySlot[slot], !targets.isEmpty else {
            DispatchQueue.main.async { [self] in
                if token?.live == false { return }
                if let successor {
                    if !notifyChange { successor.set(document.state[slot].name, value) }
                    return
                }
                if notifyChange { deliver(slot, value) } else { set(slot: slot, value) }
            }
            return
        }
        let state = offMainHub().state(for: slot)
        state.lock.lock()
        let base = state.synced && state.publisher === token ? state.shadow : nil
        let baseEpoch = state.epoch
        state.lock.unlock()
        var delivery = LoomSlotDelivery.full(value)
        if let base { delivery = LoomOffMainListDiffer.diffSlot(old: base, new: value, targets: targets, exprs: exprs) }
        state.lock.lock()
        if state.epoch != baseEpoch || !state.synced || state.publisher !== token { delivery = .full(value) }
        if case .unchanged = delivery {
            state.lock.unlock()
            return
        }
        let expected = state.epoch
        let dropValue = state.shadow
        state.shadow = value
        state.synced = true
        state.publisher = token
        state.epoch &+= 1
        if state.epoch == 0 { state.epoch = 1 }
        let ticket = state.epoch
        state.inFlight += 1
        state.lock.unlock()
        _ = dropValue
        DispatchQueue.main.async { [self] in
            applyOffMain(slot: slot, state: state, delivery: delivery, value: value, expected: expected, ticket: ticket, notifyChange: notifyChange, token: token)
        }
    }

    private func applyOffMain(slot: Int, state: OffMainSlotState, delivery: LoomSlotDelivery, value: Value, expected: UInt64, ticket: UInt64, notifyChange: Bool, token: SourceToken?) {
        if token?.live == false || successor != nil {
            state.lock.lock()
            state.inFlight -= 1
            state.lock.unlock()
            if !notifyChange, let successor { successor.set(document.state[slot].name, value) }
            return
        }
        if notifyChange { traceInput?("source", document.state[slot].name, [value]) }
        let mainState: OffMainMainState
        if let existing = offMainMain {
            mainState = existing
        } else {
            let created = OffMainMainState()
            offMainMain = created
            mainState = created
        }
        var changed = false
        let prevSuppress = mainState.suppressInvalidation
        mainState.suppressInvalidation = true
        switch delivery {
        case .unchanged:
            break
        case let .full(value):
            changed = set(slot: slot, value)
            mainState.tickets[slot] = ticket
            state.lock.lock()
            state.inFlight -= 1
            if state.epoch == ticket { state.synced = true }
            state.lock.unlock()
        case let .delta(delta):
            if mainState.tickets[slot] == expected {
                if !delta.fieldPatches.isEmpty {
                    if applyRecordFields(slot: slot, patches: delta.fieldPatches) { changed = true }
                }
                for (field, ops) in delta.listOps where !ops.isEmpty {
                    if applyListOps(slot: slot, field: field, ops) { changed = true }
                }
                mainState.tickets[slot] = ticket
                state.lock.lock()
                state.inFlight -= 1
                state.lock.unlock()
            } else {
                var resync: Value? = nil
                state.lock.lock()
                state.inFlight -= 1
                if state.epoch == ticket {
                    resync = state.shadow
                    state.synced = true
                }
                state.lock.unlock()
                if let resync {
                    changed = set(slot: slot, resync)
                    mainState.tickets[slot] = ticket
                }
            }
        }
        mainState.suppressInvalidation = prevSuppress
        if mainState.tickets[slot] == ticket {
            var released = slots[slot]
            state.lock.lock()
            if state.epoch == ticket { swap(&released, &state.shadow) }
            state.lock.unlock()
            _ = released
        }
        if changed && notifyChange && runsChange && slot < document.state.count {
            handle("change", [.string(document.state[slot].name)])
        }
    }

    private func invalidateOffMainSlot(_ slot: Int, _ mainState: OffMainMainState) {
        mainState.tickets[slot] = 0
        LoomRuntime.offMainHubLock.lock()
        let hub = _offMainHub
        LoomRuntime.offMainHubLock.unlock()
        guard let state = hub?.existingState(for: slot) else { return }
        var drop: Value = .null
        state.lock.lock()
        state.synced = false
        if state.inFlight == 0 {
            drop = state.shadow
            state.shadow = .null
        }
        state.lock.unlock()
        if case let .list(l) = drop, l.count >= LazyEdit.discardMinimum {
            LazyEdit.discard(l)
        } else if case let .record(r) = drop {
            for v in r.values {
                if case let .list(l) = v, l.count >= LazyEdit.discardMinimum {
                    LazyEdit.discard(l)
                }
            }
        }
    }

    @discardableResult
    func applyRecordFields(slot: Int, patches: [(field: String, value: Value)]) -> Bool {
        guard slot >= 0, slot < slots.count, !patches.isEmpty else { return false }
        var slotVal = Value.null
        swap(&slotVal, &slots[slot])
        guard case var .record(rec) = slotVal else {
            swap(&slotVal, &slots[slot])
            return false
        }
        #if DEBUG || LOOM_DIAGNOSTICS
        let previous = diagnostics?.onEntry == nil ? nil : slotVal
        #endif
        slotVal = .null
        var changedKeysList: [String] = []
        changedKeysList.reserveCapacity(patches.count)
        for (field, value) in patches {
            if let existing = rec[field], LazyEdit.same(existing, value) { continue }
            rec[field] = value
            changedKeysList.append(field)
        }
        #if DEBUG || LOOM_DIAGNOSTICS
        if !changedKeysList.isEmpty, let previous { observeState(slot, .record(rec), replacing: previous) }
        #endif
        slots[slot] = .record(rec)
        guard !changedKeysList.isEmpty else { return false }
        if let mainState = offMainMain, !mainState.suppressInvalidation { invalidateOffMainSlot(slot, mainState) }
        let wasClean = changedSlots.isEmpty
        if changedSlots.contains(slot) {
            if var pending = changedFields[slot] {
                for f in changedKeysList where !pending.contains(f) { pending.append(f) }
                changedFields[slot] = pending
            }
        } else {
            changedFields[slot] = changedKeysList
        }
        invalidateListState(slot: slot, fields: changedKeysList)
        noteChangedSlot(slot)
        if wasClean { delegate?.loomRuntimeNeedsFlush(self) }
        return true
    }

    @discardableResult
    public func set(slot: Int, _ value: Value) -> Bool {
        guard !isPreparingLazyRowResource, slot >= 0, slot < slots.count else { return false }
        var size: Int?
        if trust < .app {
            guard !running || lastActionError == nil else { return false }
            let available = remainingStateBytes + slotSizes[slot]
            guard let measured = LoomRuntimeLimits.externalSize(value, byteLimit: available) else {
                if running { lastActionError = "state memory limit" }
                return false
            }
            size = measured
        }
        let fields: [String]?
        if case let .record(old) = slots[slot], case let .record(new) = value {
            if old.sameStorage(as: new) { return false }
            let keys = LoomRuntime.changedKeys(old, new)
            guard !keys.isEmpty else { return false }
            fields = keys
        } else if case let .list(old) = slots[slot], case let .list(new) = value {
            if LazyEdit.sameListStorage(old, new) { return false }
            guard old != new else { return false }
            fields = nil
        } else {
            guard slots[slot] != value else { return false }
            fields = nil
        }
        if let size {
            remainingStateBytes += slotSizes[slot] - size
            slotSizes[slot] = size
        }
        if let mainState = offMainMain, !mainState.suppressInvalidation { invalidateOffMainSlot(slot, mainState) }
        let wasClean = changedSlots.isEmpty
        if changedSlots.contains(slot) {
            if let fields, var pending = changedFields[slot] {
                for f in fields where !pending.contains(f) { pending.append(f) }
                changedFields[slot] = pending
            } else {
                changedFields[slot] = nil
            }
        } else {
            changedFields[slot] = fields
        }
        invalidateListState(slot: slot, fields: fields)
        #if DEBUG || LOOM_DIAGNOSTICS
        if diagnostics != nil { observeState(slot, value, replacing: slots[slot]) }
        #endif
        slots[slot] = value
        noteChangedSlot(slot)
        if wasClean { delegate?.loomRuntimeNeedsFlush(self) }
        return true
    }

    private func invalidateListState(slot: Int, fields: [String]?) {
        if !pendingListOps.isEmpty {
            let drop = pendingListOps.keys.filter { $0.matches(slot: slot, fields: fields) }
            for t in drop {
                pendingListOps.removeValue(forKey: t)
                clearBoundListValues(for: t)
            }
        }
        if !keyIndices.isEmpty {
            let drop = keyIndices.keys.filter { $0.matches(slot: slot, fields: fields) }
            for t in drop { keyIndices.removeValue(forKey: t) }
        }
    }

    private func clearBoundListValues(for target: ListTarget) {
        guard let bound = boundLists[target] else { return }
        for fe in bound.values {
            if let binding = forEachBinding(fe.node), binding.itemsValueIndex < fe.values.count {
                fe.setValue(binding.itemsValueIndex, .null)
            }
        }
    }

    private func setBoundListValues(for target: ListTarget, to value: Value) {
        guard let bound = boundLists[target] else { return }
        for fe in bound.values {
            if let binding = forEachBinding(fe.node), binding.itemsValueIndex < fe.values.count {
                fe.setValue(binding.itemsValueIndex, value)
            }
        }
    }

    private func forEachBinding(_ nodeId: Int32) -> (target: ListTarget, itemsValueIndex: Int)? {
        if let cached = forEachBindings[nodeId] { return cached }
        let node = nodes[Int(nodeId)]
        var found: (target: ListTarget, itemsValueIndex: Int)? = nil
        if node.kind == .forEach {
            var slot = 0
            for p in node.props {
                switch p.value {
                case let .expr(x):
                    if p.key == .items, let target = ListTarget.from(expr: exprs[Int(x)]) {
                        found = (target, slot)
                    }
                    slot += 1
                case .binding:
                    slot += 1
                default:
                    break
                }
            }
        }
        forEachBindings[nodeId] = found
        return found
    }

    private func keyExtractor(for target: ListTarget) -> ListKeyExtractor {
        if let ex = listKeyExtractors[target] { return ex }
        if let fe = boundLists[target]?.values.min(by: { $0.node < $1.node }) {
            let result = ListKeyExtractor.from(node: nodes[Int(fe.node)], exprs: exprs)
            listKeyExtractors[target] = result
            return result
        }
        var found: ListKeyExtractor? = nil
        for (idx, node) in nodes.enumerated() where node.kind == .forEach {
            guard let binding = forEachBinding(Int32(idx)), binding.target == target else { continue }
            found = ListKeyExtractor.from(node: node, exprs: exprs)
            break
        }
        let result = found ?? .field(LoomFieldSite.make("id"))
        listKeyExtractors[target] = result
        return result
    }

    @discardableResult
    public func setListSnapshot(_ slotName: String, previous: [Value], next: [Value], changedRows: Range<Int>) -> Bool {
        guard !isPreparingLazyRowResource, let slot = document.slot(named: slotName) else { return false }
        let value = Value.list(next)
        let target = ListTarget(slot: slot, field: nil)
        guard trust == .app, LoomListOps.enabled, !changedSlots.contains(slot),
              case let .list(current) = slots[slot], LazyEdit.sameListStorage(current, previous),
              current.count == next.count, changedRows.lowerBound >= 0, changedRows.upperBound <= next.count,
              let lists = boundLists[target], !lists.isEmpty, lazyRowResources == nil else {
            return set(slot: slot, value)
        }

        var ops: [ResolvedListOp] = []
        for index in changedRows {
            let old = current[index], new = next[index]
            if LazyEdit.same(old, new) { continue }
            for list in lists.values {
                let node = nodes[Int(list.node)]
                guard !rowKeyNeedsEval(node) else { return set(slot: slot, value) }
                var locals = rowLocals(list, node: node, item: old, index: index)
                let key = rowKey(node, locals: locals, item: old)
                locals[locals.count - 2] = new
                if key != rowKey(node, locals: locals, item: new) { return set(slot: slot, value) }
            }
            let fields: [String]?
            if case let .record(a) = old, case let .record(b) = new {
                let keys = Self.changedKeys(a, b)
                if keys.isEmpty { continue }
                fields = keys
            } else {
                if old == new { continue }
                fields = nil
            }
            ops.append(.update(at: index, item: new, changedFields: fields))
        }
        guard !ops.isEmpty else { return false }

        let wasClean = changedSlots.isEmpty
        if let mainState = offMainMain, !mainState.suppressInvalidation { invalidateOffMainSlot(slot, mainState) }
        #if DEBUG || LOOM_DIAGNOSTICS
        if diagnostics != nil { observeState(slot, value, replacing: slots[slot]) }
        #endif
        slots[slot] = value
        keyIndices.removeValue(forKey: target)
        setBoundListValues(for: target, to: value)
        pendingListOps[target] = PendingListOpBatch(oldCount: current.count, ops: ops, structural: false, rekeyedLists: [])
        noteChangedSlot(slot)
        if current.count >= LazyEdit.discardMinimum { LazyEdit.discard(current) }
        if wasClean { delegate?.loomRuntimeNeedsFlush(self) }
        return true
    }

    @discardableResult
    public func applyListOps(_ slotName: String, _ ops: [LoomListOp]) -> Bool {
        guard let s = document.slot(named: slotName) else { return false }
        return applyListOps(slot: s, field: nil, ops)
    }

    @discardableResult
    public func applyListOps(_ slotName: String, field: String, _ ops: [LoomListOp]) -> Bool {
        guard let s = document.slot(named: slotName) else { return false }
        return applyListOps(slot: s, field: field, ops)
    }

    @discardableResult
    public func applyListOps(slot: Int, field: String? = nil, _ ops: [LoomListOp]) -> Bool {
        guard !isPreparingLazyRowResource, slot >= 0, slot < slots.count, !ops.isEmpty else { return false }
        let target = ListTarget(slot: slot, field: field)
        let needsFullReconcile = changedSlots.contains(slot) && pendingListOps[target] == nil
            && (field.flatMap { changedFields[slot]?.contains($0) } ?? true)
        let extractor = keyExtractor(for: target)
        if case let .expr(_, _, itemOnly) = extractor, needsFullReconcile || !itemOnly {
            return applyListOpsWithExpressionKey(slot: slot, field: field, extractor: extractor, ops)
        }
        #if DEBUG || LOOM_DIAGNOSTICS
        let previousSlot = needsFullReconcile && diagnostics != nil ? slots[slot] : .null
        #endif
        if !needsFullReconcile { clearBoundListValues(for: target) }
        var slotVal = Value.null
        swap(&slotVal, &slots[slot])
        var recHolder: LoomRecord?
        var fieldIdx = -1
        var list: [Value]
        if let field {
            guard case var .record(rec) = slotVal, let index = rec.shape.index(of: field) else {
                swap(&slotVal, &slots[slot])
                if !needsFullReconcile, case let .record(r) = slots[slot], let v = r[field] { setBoundListValues(for: target, to: v) }
                return false
            }
            slotVal = .null
            guard let taken = rec.takeList(at: index) else {
                slots[slot] = .record(rec)
                if !needsFullReconcile, let v = rec[field] { setBoundListValues(for: target, to: v) }
                return false
            }
            recHolder = rec
            fieldIdx = index
            list = taken
        } else {
            guard case let .list(taken) = slotVal else {
                swap(&slotVal, &slots[slot])
                if !needsFullReconcile { setBoundListValues(for: target, to: slots[slot]) }
                return false
            }
            slotVal = .null
            list = taken
        }

        let oldCount = list.count
        var keyIndex = keyIndices[target]
        var originalRows: [Int: Value] = [:]
        var originalList: [Value]?
        var contentOnly = false
        var patchIndex: ListPatchIndex?
        if needsFullReconcile {
            var inserts = false, removes = false, moves = false
            for op in ops {
                switch op {
                case .insert: inserts = true
                case .remove: removes = true
                case .move: moves = true
                case .update, .patch: break
                }
            }
            contentOnly = !moves && !inserts && !removes
            if moves || (inserts && removes) { originalList = list }
        }
        func itemKey(_ item: Value, _ index: Int) -> Value {
            extractor.key(of: item, index: index, eval: { x, locals in self.eval(x, locals) })
        }
        func findIndex(key: Value, hint: Int?) -> Int? {
            if let h = hint, h >= 0, h < list.count, itemKey(list[h], h) == key { return h }
            if needsFullReconcile {
                if ops.count == 1 { return list.indices.first { itemKey(list[$0], $0) == key } }
                if contentOnly {
                    if patchIndex == nil { patchIndex = ListPatchIndex(ops: ops, list: list, keyOf: itemKey) }
                    return patchIndex?.index(of: key) { list.indices.first { itemKey(list[$0], $0) == key } }
                }
            }
            if keyIndex == nil {
                let built = ChunkedKeyIndex(list, key: itemKey)
                keyIndex = built
                if !needsFullReconcile { keyIndices[target] = built }
            }
            if let ki = keyIndex, let idx = ki.index(of: key), idx < list.count, itemKey(list[idx], idx) == key {
                return idx
            }
            if keyIndex?.hasDuplicates == true {
                for idx in 0..<list.count where itemKey(list[idx], idx) == key { return idx }
            }
            return nil
        }

        var resolved: [ResolvedListOp] = []
        if !needsFullReconcile { resolved.reserveCapacity(ops.count) }
        var structural = false
        var rekeyedLists = Set<ObjectIdentifier>()
        let resourceLists = lazyRowResources.flatMap { resources in
            boundLists[target]?.filter { resources.bindings[$0.key] != nil }
        } ?? [:]
        func checkResourceKey(_ old: Value, _ new: Value, at index: Int) {
            for (id, list) in resourceLists where !rekeyedLists.contains(id) {
                let node = nodes[Int(list.node)]
                guard !rowKeyNeedsEval(node) else { continue }
                var locals = rowLocals(list, node: node, item: old, index: index)
                let oldKey = rowKey(node, locals: locals, item: old)
                locals[locals.count - 2] = new
                if rowKey(node, locals: locals, item: new) != oldKey { rekeyedLists.insert(id) }
            }
        }

        var nextOp = 0
        while nextOp < ops.count {
            let op = ops[nextOp]
            nextOp += 1
            switch op {
            case let .insert(at, record):
                guard list.count < VM.collectionLimit else { continue }
                let idx = Swift.max(0, Swift.min(list.count, at))
                if !needsFullReconcile { resolved.append(.insert(at: idx, item: record)) }
                structural = true
                keyIndex?.insert(itemKey(record, idx), at: idx)
                guard nextOp < ops.count, case let .insert(next, _) = ops[nextOp], list.count + 1 < VM.collectionLimit,
                      ListGap.isWorthMoving(from: idx + 1, to: Swift.max(0, Swift.min(list.count + 1, next)), count: list.count + 1) else {
                    list.insert(record, at: idx)
                    continue
                }
                var records = [record], indices = [idx], gapStart = idx + 1
                while nextOp < ops.count, list.count + records.count < VM.collectionLimit,
                      case let .insert(at, item) = ops[nextOp] {
                    let next = Swift.max(0, Swift.min(list.count + records.count, at))
                    guard ListGap.isWorthMoving(from: gapStart, to: next, count: list.count + records.count) else { break }
                    records.append(item)
                    indices.append(next)
                    gapStart = next + 1
                    if !needsFullReconcile { resolved.append(.insert(at: next, item: item)) }
                    keyIndex?.insert(itemKey(item, next), at: next)
                    nextOp += 1
                }
                list.insert(records, atEach: indices, placeholder: .null)
            case let .remove(key, at):
                guard let idx = findIndex(key: key, hint: at) else { continue }
                if !needsFullReconcile { resolved.append(.remove(at: idx)) }
                structural = true
                keyIndex?.remove(at: idx)
                var gap = idx..<(idx + 1)
                while nextOp < ops.count, case let .remove(key, at) = ops[nextOp] {
                    let remaining = list.count - gap.count
                    guard let next = at ?? keyIndex?.index(of: key), next >= 0, next < remaining,
                          ListGap.isWorthMoving(from: gap.lowerBound, to: next, count: remaining) else { break }
                    let position = next < gap.lowerBound ? next : next + gap.count
                    guard itemKey(list[position], next) == key else { break }
                    list.growGap(gap, over: next, placeholder: .null)
                    gap = next..<(next + gap.count + 1)
                    if !needsFullReconcile { resolved.append(.remove(at: next)) }
                    keyIndex?.remove(at: next)
                    nextOp += 1
                }
                list.removeSubrange(gap)
            case let .move(key, to, from):
                guard let src = findIndex(key: key, hint: from), list.count > 1 else { continue }
                let dst = Swift.max(0, Swift.min(list.count - 1, to))
                guard src != dst else { continue }
                let moved = list.remove(at: src)
                list.insert(moved, at: dst)
                keyIndex?.move(from: src, to: dst)
                if !needsFullReconcile { resolved.append(.move(from: src, to: dst, key: key)) }
                structural = true
            case let .update(key, record, at):
                guard let idx = findIndex(key: key, hint: at) else { continue }
                let old = list[idx]
                if LazyEdit.same(old, record) { continue }
                var changedKeysList: [String]? = nil
                if !needsFullReconcile, case let .record(oldRec) = old, case let .record(newRec) = record {
                    let keys = LoomRuntime.changedKeys(oldRec, newRec)
                    if keys.isEmpty { continue }
                    changedKeysList = keys
                }
                checkResourceKey(old, record, at: idx)
                if needsFullReconcile && !structural && originalList == nil && originalRows[idx] == nil {
                    originalRows[idx] = old
                }
                list[idx] = record
                keyIndex?.replace(at: idx, with: itemKey(record, idx))
                patchIndex?.replace(old: itemKey(old, idx), new: itemKey(record, idx), at: idx)
                if !needsFullReconcile { resolved.append(.update(at: idx, item: record, changedFields: changedKeysList)) }
            case let .patch(key, fields, at):
                guard !fields.isEmpty, let idx = findIndex(key: key, hint: at) else { continue }
                let old = list[idx]
                guard case var .record(rec) = old else { continue }
                var changedKeysList: [String] = []
                changedKeysList.reserveCapacity(fields.count)
                for (k, v) in fields {
                    if let cur = rec[k], LazyEdit.same(cur, v) { continue }
                    rec[k] = v
                    changedKeysList.append(k)
                }
                guard !changedKeysList.isEmpty else { continue }
                let updated = Value.record(rec)
                checkResourceKey(old, updated, at: idx)
                if needsFullReconcile && !structural && originalList == nil && originalRows[idx] == nil {
                    originalRows[idx] = old
                }
                list[idx] = updated
                keyIndex?.replace(at: idx, with: itemKey(updated, idx))
                patchIndex?.replace(old: itemKey(old, idx), new: itemKey(updated, idx), at: idx)
                if !needsFullReconcile { resolved.append(.update(at: idx, item: updated, changedFields: changedKeysList)) }
            }
        }

        let applied: Bool
        if !needsFullReconcile {
            applied = !resolved.isEmpty
        } else if let originalList {
            applied = list != originalList
        } else {
            applied = structural || originalRows.contains { list[$0.key] != $0.value }
        }

        let newListVal = Value.list(list)
        let newSlot: Value
        if var rec = recHolder {
            rec.putValue(newListVal, at: fieldIdx)
            newSlot = .record(rec)
        } else {
            newSlot = newListVal
        }
        #if DEBUG || LOOM_DIAGNOSTICS
        if diagnostics != nil, !needsFullReconcile || applied {
            observeState(slot, newSlot, replacing: previousSlot)
        }
        #endif
        slots[slot] = newSlot
        if !needsFullReconcile { setBoundListValues(for: target, to: newListVal) }

        guard applied else { return false }
        if let mainState = offMainMain, !mainState.suppressInvalidation { invalidateOffMainSlot(slot, mainState) }

        if needsFullReconcile {
            invalidateListState(slot: slot, fields: field.map { [$0] })
            return true
        }

        if var existing = pendingListOps.removeValue(forKey: target) {
            existing.ops.append(contentsOf: resolved)
            existing.rekeyedLists.formUnion(rekeyedLists)
            if structural { existing.structural = true }
            pendingListOps[target] = existing
        } else {
            pendingListOps[target] = PendingListOpBatch(oldCount: oldCount, ops: resolved, structural: structural, rekeyedLists: rekeyedLists)
        }

        let wasClean = changedSlots.isEmpty
        if let field {
            if changedSlots.contains(slot) {
                if var pending = changedFields[slot] {
                    if !pending.contains(field) { pending.append(field) }
                    changedFields[slot] = pending
                }
            } else {
                changedFields[slot] = [field]
            }
        } else {
            changedFields[slot] = nil
        }
        noteChangedSlot(slot)
        if wasClean { delegate?.loomRuntimeNeedsFlush(self) }
        return true
    }

    private struct ListPatchIndex {
        private enum Match {
            case missing
            case unique(Int)
            case ambiguous
        }

        private var matches: [Value: Match] = [:]

        init(ops: [LoomListOp], list: [Value], keyOf: (Value, Int) -> Value) {
            matches.reserveCapacity(ops.count)
            for op in ops {
                switch op {
                case let .update(key, _, _), let .patch(key, _, _): matches[key] = .missing
                default: break
                }
            }
            for index in list.indices {
                let key = keyOf(list[index], index)
                switch matches[key] {
                case .missing?: matches[key] = .unique(index)
                case .unique?: matches[key] = .ambiguous
                default: break
                }
            }
        }

        func index(of key: Value, scan: () -> Int?) -> Int? {
            switch matches[key] {
            case let .unique(index)?: return index
            case .ambiguous?: return scan()
            default: return nil
            }
        }

        mutating func replace(old: Value, new: Value, at index: Int) {
            guard old != new else { return }
            if case .unique? = matches[old] { matches[old] = .missing }
            switch matches[new] {
            case .missing?: matches[new] = .unique(index)
            case .unique?: matches[new] = .ambiguous
            default: break
            }
        }
    }

    private func applyListOpsWithExpressionKey(slot: Int, field: String?, extractor: ListKeyExtractor, _ ops: [LoomListOp]) -> Bool {
        var list: [Value]
        if let field {
            guard case let .record(rec) = slots[slot], let cur = rec[field]?.asList else { return false }
            list = cur
        } else {
            guard case let .list(cur) = slots[slot] else { return false }
            list = cur
        }
        func itemKey(_ item: Value, _ index: Int) -> Value {
            extractor.key(of: item, index: index, eval: { x, locals in self.eval(x, locals) })
        }
        var patchIndex: ListPatchIndex?
        var scanned = 0
        var considerIndex = trust == .app && !list.isEmpty
        var remaining = ops.count
        func indexedKey(_ item: Value, _ index: Int) -> Value {
            let key = itemKey(item, index)
            switch key {
            case .int, .string: return key
            default: return .null
            }
        }
        func canIndex() -> Bool {
            guard case let .expr(x, _, _) = extractor, exprs[Int(x)].fast != .none else { return false }
            return ops.allSatisfy {
                switch $0 {
                case .patch(.string, _, _), .patch(.int, _, _), .update(.string, _, _), .update(.int, _, _): return true
                default: return false
                }
            }
        }
        func findIndex(key: Value, hint: Int?) -> Int? {
            if let h = hint, h >= 0, h < list.count, itemKey(list[h], h) == key { return h }
            if considerIndex, scanned >= 2 * list.count, remaining > 0 {
                considerIndex = false
                if canIndex() { patchIndex = ListPatchIndex(ops: ops, list: list, keyOf: indexedKey) }
            }
            if let patchIndex {
                return patchIndex.index(of: key) { list.indices.first { itemKey(list[$0], $0) == key } }
            }
            let match = list.indices.first { itemKey(list[$0], $0) == key }
            scanned += match.map { $0 + 1 } ?? list.count
            return match
        }
        var applied = false
        for op in ops {
            remaining -= 1
            switch op {
            case let .insert(at, record):
                guard list.count < VM.collectionLimit else { continue }
                list.insert(record, at: Swift.max(0, Swift.min(list.count, at)))
                applied = true
            case let .remove(key, at):
                guard let idx = findIndex(key: key, hint: at) else { continue }
                list.remove(at: idx)
                applied = true
            case let .move(key, to, from):
                guard let src = findIndex(key: key, hint: from), list.count > 1 else { continue }
                let dst = Swift.max(0, Swift.min(list.count - 1, to))
                guard src != dst else { continue }
                list.insert(list.remove(at: src), at: dst)
                applied = true
            case let .update(key, record, at):
                guard let idx = findIndex(key: key, hint: at), !LazyEdit.same(list[idx], record) else { continue }
                patchIndex?.replace(old: key, new: indexedKey(record, idx), at: idx)
                list[idx] = record
                applied = true
            case let .patch(key, fields, at):
                guard !fields.isEmpty, let idx = findIndex(key: key, hint: at), case var .record(rec) = list[idx] else { continue }
                var changed = false
                for (k, v) in fields {
                    if let cur = rec[k], LazyEdit.same(cur, v) { continue }
                    rec[k] = v
                    changed = true
                }
                if changed {
                    patchIndex?.replace(old: key, new: indexedKey(.record(rec), idx), at: idx)
                    list[idx] = .record(rec)
                    applied = true
                }
            }
        }
        guard applied else { return false }
        if let field, case var .record(rec) = slots[slot] {
            rec[field] = .list(list)
            return set(slot: slot, .record(rec))
        }
        return set(slot: slot, .list(list))
    }

    static func changedKeys(_ old: LoomRecord, _ new: LoomRecord) -> [String] {
        if old.sameStorage(as: new) { return [] }
        var keys: [String] = []
        if old.shape === new.shape {
            let a = old.values, b = new.values
            for i in 0..<a.count where !LazyEdit.same(a[i], b[i]) { keys.append(old.shape.keys[i]) }
            return keys
        }
        for (k, v) in old where new[k].map({ !LazyEdit.same(v, $0) }) ?? true { keys.append(k) }
        for (k, _) in new where old[k] == nil { keys.append(k) }
        return keys
    }

    @inline(__always)
    private func affected(_ ex: Expr, _ x: Int32, _ changed: SlotSet) -> Bool {
        guard ex.deps.intersects(changed) else { return false }
        if !fieldsKnown { return true }
        if ex.wholeDeps.intersects(changed) { return !ex.refinable || refinedAffected(x, changed) }
        return fieldsAffected(ex, changed)
    }

    private func refinedAffected(_ x: Int32, _ changed: SlotSet) -> Bool {
        if refinedDeps.count != exprs.count { refinedDeps = [ExprFieldDeps?](repeating: nil, count: exprs.count) }
        guard x >= 0, Int(x) < refinedDeps.count else { return true }
        let deps: ExprFieldDeps
        if let known = refinedDeps[Int(x)] {
            deps = known
        } else {
            deps = argumentReads.slotDeps(x)
            refinedDeps[Int(x)] = deps
        }
        if deps.whole.intersects(changed) { return true }
        for f in deps.fields where changed.contains(f.slot) {
            guard f.slot < flushFields.count, let keys = flushFields[f.slot] else { return true }
            if keys.contains(f.name) { return true }
        }
        return false
    }

    @inline(__always)
    private func localAffected(_ ex: Expr, _ x: Int32) -> Bool {
        guard ex.usesLocals else { return false }
        if localPatchLocal < 0 { return true }
        if localPatchRecords.isEmpty { return localPatchMatches(ex) }
        return recordPatchMatches(x)
    }

    private func localReads(_ x: Int32) -> LocalReadSummary {
        if localReadSummaries.count != exprs.count { localReadSummaries = [LocalReadSummary?](repeating: nil, count: exprs.count) }
        guard x >= 0, Int(x) < localReadSummaries.count else { return LocalReadSummary(reads: nil) }
        if let known = localReadSummaries[Int(x)] { return known }
        let summary = LocalReadSummary(reads: argumentReads.localReads(x))
        localReadSummaries[Int(x)] = summary
        return summary
    }

    private func recordPatchMatches(_ x: Int32) -> Bool {
        guard let reads = localReads(x).reads else { return true }
        for (local, read) in reads {
            if localPatchWhole.contains(local) { return true }
            if local == localPatchLocal {
                if read.touches(localPatchFields) { return true }
                continue
            }
            for change in localPatchRecords where change.local == local {
                if read.touches(change.keys) { return true }
            }
        }
        return false
    }

    private func notePatchedLocal(_ local: Int, old: Value, new: Value) {
        if !localPatchWhole.contains(local), case let .record(a) = old, case let .record(b) = new {
            let keys = LoomRuntime.changedKeys(a, b)
            if let k = localPatchRecords.firstIndex(where: { $0.local == local }) {
                for key in keys where !localPatchRecords[k].keys.contains(key) { localPatchRecords[k].keys.append(key) }
            } else {
                localPatchRecords.append(LocalRecordChange(local: local, keys: keys, old: old))
            }
            return
        }
        localPatchRecords.removeAll { $0.local == local }
        localPatchWhole.insert(local)
    }

    @inline(__always)
    private func operandMatchesLocalPatch(_ op: Operand) -> Bool {
        switch op {
        case let .local(l):
            return l == localPatchLocal || localPatchWhole.contains(l)
        case let .localField(l, site):
            if localPatchWhole.contains(l) { return true }
            return l == localPatchLocal && localPatchFields.contains(site.name)
        default:
            return false
        }
    }

    private func localPatchMatches(_ ex: Expr) -> Bool {
        switch ex.fast {
        case let .operand(o):
            return operandMatchesLocalPatch(o)
        case let .binary(a, b, _):
            return operandMatchesLocalPatch(a) || operandMatchesLocalPatch(b)
        case .none:
            return codeMatchesLocalPatch(ex.code, depth: 0)
        }
    }

    private func codeMatchesLocalPatch(_ code: [Instr], depth: Int) -> Bool {
        let count = code.count
        var n = 0
        while n < count {
            switch code[n] {
            case let .local(l):
                let idx = Int(l)
                if localPatchWhole.contains(idx) { return true }
                if idx == localPatchLocal {
                    if n + 1 < count, case let .field(f) = code[n + 1] {
                        if localPatchFields.contains(f.name) { return true }
                    } else {
                        return true
                    }
                }
            case let .each(_, f, base):
                if depth < 8 && Int(f) < exprs.count && (localPatchLocal < Int(base) || !localPatchWhole.isEmpty) {
                    if codeMatchesLocalPatch(exprs[Int(f)].code, depth: depth + 1) { return true }
                }
            default:
                break
            }
            n += 1
        }
        return false
    }

    private func fieldsAffected(_ ex: Expr, _ changed: SlotSet) -> Bool {
        for f in ex.fieldDeps where changed.contains(f.slot) {
            guard f.slot < flushFields.count, let keys = flushFields[f.slot] else { return true }
            if keys.contains(f.name) { return true }
        }
        return false
    }

    private lazy var handlerNames = Set(document.handlers.map(\.name))

    public func hasHandler(_ name: String) -> Bool {
        handlerNames.contains(name)
    }

    @discardableResult
    public func handle(_ name: String, _ arguments: [Value] = [], directInput: Bool = false) -> Bool {
        guard !isPreparingLazyRowResource, let h = document.handlers.first(where: { $0.name == name }) else { return false }
        #if DEBUG || LOOM_DIAGNOSTICS
        observeEvent(name, arguments, handled: true)
        #endif
        let args = Array(arguments.prefix(h.parameters)) + Array(repeating: Value.null, count: max(0, h.parameters - arguments.count))
        perform(action: h.action, on: nil, arguments: args, directInput: directInput)
        return true
    }

    public private(set) var isHandlingDirectInput = false
    public private(set) var userActions: UInt64 = 0
    public private(set) var userActionUptime: Double = 0

    public func perform(action: Int32, on element: Element?, arguments: [Value] = [], directInput: Bool = false) {
        guard !isPreparingLazyRowResource, document.actions.indices.contains(Int(action)) else { return }
        #if DEBUG || LOOM_DIAGNOSTICS
        if let debugger = diagnostics?.actionDebugger {
            guard debugger.pausedAction == nil else { return }
            let hasElement = element != nil
            if debugger.intercept(action, resume: { [weak self, weak element] in
                guard !hasElement || element != nil else { return }
                self?.performNow(action: action, on: element, arguments: arguments)
            }) { return }
        }
        #endif
        traceInput?("input", String(action), [.string(element?.style.id ?? "")] + arguments)
        let previous = isHandlingDirectInput
        isHandlingDirectInput = directInput
        if directInput {
            userActions &+= 1
            userActionUptime = ProcessInfo.processInfo.systemUptime
        }
        defer { isHandlingDirectInput = previous }
        performNow(action: action, on: element, arguments: arguments)
    }

    private func debugHandler(_ action: Int32, arguments: [Value]) -> Bool {
        #if DEBUG || LOOM_DIAGNOSTICS
        if diagnostics?.actionDebugger != nil {
            perform(action: action, on: nil, arguments: arguments)
            return true
        }
        #endif
        return false
    }

    private func performNow(action: Int32, on element: Element?, arguments: [Value]) {
        let act = document.actions[Int(action)]
        var locals = element.map { Array($0.scope) } ?? []
        if !dropsArguments(action, on: element) { locals += arguments }
        if act.isAsync {
            performAsync(action: action, on: element, initialLocals: locals)
            return
        }
        runTurn(act.ops, locals: locals)
    }

    private func dropsArguments(_ action: Int32, on element: Element?) -> Bool {
        guard let element, element.storedStyle.onTap == action else { return false }
        return element.storedStyle.onChange != action && !element.storedStyle.tapPoint
    }

    private func runTurn(_ ops: [ActionOp], locals: [Value]) {
        meterEnter()
        defer { meterLeave() }
        let outer = running
        if !outer {
            running = true
            actionSteps = 0
            if trust < .app { beginRestrictedAction() }
        }
        var locals = locals
        run(ops, locals: &locals)
        if !outer { running = false }
    }

    public static let actionStepLimit = 100_000
    private var running = false
    private var actionSteps = 0
    private var vmStack = VMValues()
    private var search = LoomSearch()

    private func beginRestrictedAction() {
        actionWorkStart = work
        lastActionError = nil
    }

    private func actionCanProceed() -> Bool {
        if trust == .app { return actionSteps <= Self.actionStepLimit }
        if let exceeded { lastActionError = exceeded }
        if actionSteps > Self.actionStepLimit || work - actionWorkStart > LoomRuntimeLimits.actionWork {
            lastActionError = "action instruction limit"
        }
        return lastActionError == nil
    }

    @inline(__always)
    private func eval(_ e: Int32, _ scope: LocalScope) -> Value {
        scope.withValues { eval(e, $0) }
    }

    @inline(__always)
    private func eval(_ e: Int32, _ locals: [Value]) -> Value {
        eval(e, ValueBuffer(locals))
    }

    private func eval(_ e: Int32, _ locals: ValueBuffer) -> Value {
        if let profiler { return profiledEval(e, locals, profiler) }
        stats.evaluations += 1
        if trust < .app {
            if exceeded != nil || (running && !actionCanProceed()) { return .null }
            if !running && work - frameWorkStart > LoomRuntimeLimits.frameWork {
                exceeded = "frame instruction limit"
                return .null
            }
            if work >= nextCheck {
                nextCheck = work + 65_536
                if meterExpired {
                    exceeded = "evaluation ran longer than \(LoomRuntimeLimits.evaluationSeconds) s"
                    return .null
                }
            }
            let i = Int(e)
            guard exprs.indices.contains(i) else { return .null }
            let before = work
            if let value = runKernel(i, locals, allowance: VM.stepLimit) {
                if running {
                    guard actionCanProceed() else { return .null }
                }
                return value
            }
            noteInterpreted(i)
            var spent = 0
            var stack = VMValues()
            swap(&stack, &vmStack)
            let value = fusedExprs.isEmpty
                ? VM.eval(exprs[i], slots: slots, locals: locals, env: hostEnvironment ?? environment, program: exprs, work: &spent, stack: &stack)
                : VM.eval(fusedExprs[i], slots: slots, locals: locals, env: hostEnvironment ?? environment, program: fusedExprs, work: &spent, stack: &stack)
            swap(&stack, &vmStack)
            work += spent
            if running {
                if work - before > VM.stepLimit { lastActionError = "expression instruction limit" }
                guard actionCanProceed() else { return .null }
            }
            return value
        }
        let i = Int(e)
        guard i >= 0 && i < exprs.count else { return .null }
        if stats.evaluations > LoomRuntime.treeWarm {
            if treeState.isEmpty { treeState = [UInt8](repeating: 0, count: exprs.count) }
            let state = treeState[i]
            if state == LoomRuntime.treeReady, let t = trees[i] { return runTree(t, locals) }
            if state < LoomRuntime.treeAfter {
                setTreeState(i, state + 1)
            } else if state == LoomRuntime.treeAfter {
                if let t = buildTree(i) { return runTree(t, locals) }
                fuse(from: i)
            }
        }
        var steps = 1
        let fast: Value?
        switch exprs[i].fast {
        case let .operand(o): fast = o.value(slots, locals, &steps)
        case let .binary(a, b, op):
            let x = a.value(slots, locals, &steps), y = b.value(slots, locals, &steps)
            steps += VM.binaryCost(op, x, y)
            fast = VM.binary(op, x, y)
        case .none: fast = nil
        }
        if let v = fast {
            work += steps
            return v
        }
        if let value = search.eval(i, slots: slots, locals: locals, program: exprs, work: &work) {
            return value
        }
        if let value = runKernel(i, locals, allowance: LoomRuntimeLimits.appExpressionSteps) {
            return value
        }
        noteInterpreted(i)
        var spent = 0
        var stack = VMValues()
        swap(&stack, &vmStack)
        let value = fusedExprs.isEmpty
            ? VM.eval(exprs[i], slots: slots, locals: locals, env: hostEnvironment ?? environment, program: exprs, work: &spent, allowance: LoomRuntimeLimits.appExpressionSteps, stack: &stack)
            : VM.eval(fusedExprs[i], slots: slots, locals: locals, env: hostEnvironment ?? environment, program: fusedExprs, work: &spent, allowance: LoomRuntimeLimits.appExpressionSteps, stack: &stack)
        swap(&stack, &vmStack)
        work += spent
        return value
    }

    private lazy var callCancelAwaits: () -> Void = { [weak self] in
        self?.cancelPendingAwaits()
    }

    private lazy var callSend: (String, [Value]) -> Void = { [weak self] name, values in
        DispatchQueue.main.async { self?.handle(name, values) }
    }

    private func listCount(_ slot: Int) -> Int? {
        if case let .list(l) = slots[slot] { return l.count }
        return nil
    }

    private func listItem(_ slot: Int, _ index: Value) -> (Int, Value)? {
        guard case let .list(l) = slots[slot], let i = index.asInt, i >= 0, i < l.count else { return nil }
        return (i, l[i])
    }

    private func appendItem(slot: Int, eval: () -> Value) {
        guard let count = listCount(slot) else {
            let item = eval()
            let l = [item]
            if admitsEdit(item, .list(l)) { set(slot: slot, .list(l)) }
            return
        }
        guard count < VM.collectionLimit else { return }
        let item = eval()
        editList(slot: slot, written: item, removed: nil, added: item) { $0.append(item) }
    }

    private func removeItem(slot: Int, at index: Value) {
        guard let (i, old) = listItem(slot, index) else { return }
        editList(slot: slot, written: .null, removed: old, added: nil) { $0.remove(at: i) }
    }

    private func editItem(slot: Int, at index: Value, written: Value, _ edit: (inout Value) -> Bool) {
        guard let (i, old) = listItem(slot, index) else { return }
        var item = old
        guard edit(&item), item != old else { return }
        editList(slot: slot, written: written, removed: old, added: item) { $0[i] = item }
    }

    private func checkedCopy(_ slot: Int, _ mutate: (inout [Value]) -> Void) -> [Value] {
        guard case var .list(l) = slots[slot] else { return [] }
        mutate(&l)
        return l
    }

    private func editList(slot: Int, written: Value, removed: Value?, added: Value?, _ mutate: (inout [Value]) -> Void) {
        guard !isPreparingLazyRowResource, slot >= 0, slot < slots.count, listCount(slot) != nil else { return }
        #if DEBUG || LOOM_DIAGNOSTICS
        if diagnostics != nil {
            let l = checkedCopy(slot, mutate)
            if added == nil || admitsEdit(written, .list(l)) { set(slot: slot, .list(l)) }
            return
        }
        #endif
        var size = 0
        if trust < .app {
            guard !running || lastActionError == nil else { return }
            let before = removed.flatMap(LoomRuntimeLimits.itemSize) ?? 0
            guard let after = added.map(LoomRuntimeLimits.itemSize) ?? 0 else {
                if running { lastActionError = "state memory limit" }
                return
            }
            size = slotSizes[slot] - before + after
            guard size <= remainingStateBytes + slotSizes[slot] else {
                if running { lastActionError = "state memory limit" }
                return
            }
        }
        if let added, trust < .app || written.isCollection {
            let nodes = LoomRuntimeLimits.itemNodes(added)
            if let removed {
                if nodes > LoomRuntimeLimits.itemNodes(removed) {
                    guard LoomRuntimeLimits.admits(.list(checkedCopy(slot, mutate))) else { return }
                }
            } else {
                guard nodes < LoomRuntimeLimits.valueNodes,
                      LoomRuntimeLimits.consumed(slots[slot]) <= LoomRuntimeLimits.valueNodes - nodes else { return }
            }
        }
        var value = Value.null
        swap(&value, &slots[slot])
        guard case var .list(l) = value else {
            swap(&value, &slots[slot])
            return
        }
        value = .null
        mutate(&l)
        if trust < .app {
            remainingStateBytes += slotSizes[slot] - size
            slotSizes[slot] = size
        }
        if let mainState = offMainMain, !mainState.suppressInvalidation { invalidateOffMainSlot(slot, mainState) }
        let wasClean = changedSlots.isEmpty
        changedFields[slot] = nil
        invalidateListState(slot: slot, fields: nil)
        slots[slot] = .list(l)
        noteChangedSlot(slot)
        if wasClean { delegate?.loomRuntimeNeedsFlush(self) }
    }

    @inline(__always)
    private func admitsEdit(_ written: Value, _ result: @autoclosure () -> Value) -> Bool {
        if trust >= .app, !written.isCollection { return true }
        return LoomRuntimeLimits.admits(result())
    }

    private func runScheduled(_ ops: [ActionOp], locals: [Value]) {
        let previous = isHandlingDirectInput
        isHandlingDirectInput = false
        defer { isHandlingDirectInput = previous }
        runTurn(ops, locals: locals)
        delegate?.loomRuntimeNeedsFlush(self)
    }

    private func schedule(_ kind: LoomTimerKind, key: Int32?, delay: Int32, target: LoomTimerTarget, ops: [ActionOp], locals: inout [Value]) {
        var result = LoomActionTimers.Scheduling.rejected
        let seconds = eval(delay, locals).asDouble
        let name = key.flatMap { eval($0, locals).asString }
        if let seconds, (key == nil || (name?.utf8.count ?? Int.max) <= 128),
           !retiredForTimers, Thread.isMainThread, trust == .app || LoomRuntimeLimits.admits(.list(locals)) {
            let scheduler = actionTimers ?? LoomActionTimers(clock: actionTimerClock)
            let snapshot = locals
            result = scheduler.schedule(kind, key: name, seconds: seconds, trust: trust) { [weak self] handle in
                guard let self else { return }
                var capture = snapshot
                target.storeLocally(handle, in: &capture)
                self.traceInput?("timer", String(describing: kind), [.double(seconds), .string(name ?? "")])
                self.runScheduled(ops, locals: capture)
            }
            if case .scheduled = result, actionTimers == nil {
                actionTimers = scheduler
                delegate?.loomRuntimeWillScheduleActions(self)
            }
        }
        let handle: Value
        switch result {
        case let .scheduled(value): handle = value
        case .rejected:
            if trust < .app { lastActionError = "timer limit" }
            handle = .null
        case .suppressed:
            if case .bind = target { locals.append(.null) }
            return
        }
        if case let .state(index) = target { set(slot: Int(index), handle) }
        target.storeLocally(handle, in: &locals)
        if kind == .throttle, !handle.isNull {
            run(ops, locals: &locals)
        }
    }

    @inline(__always)
    private func apply(_ op: ActionOp, _ locals: inout [Value]) {
        switch op {
        case let .set(s, e): assign(s, e, locals)
        case let .append(s, e):
            appendItem(slot: Int(s), eval: { eval(e, locals) })
        case let .remove(s, e):
            removeItem(slot: Int(s), at: eval(e, locals))
        case let .toggle(s): set(slot: Int(s), .bool(!slots[Int(s)].isTruthy))
        case let .emit(name, args):
            let values = args.map { eval($0, locals) }
            if handlerDepth < 8, let h = document.handlers.first(where: { $0.name == name }) {
                #if DEBUG || LOOM_DIAGNOSTICS
                observeEvent(name, values, handled: true)
                #endif
                handlerDepth += 1
                let handlerArgs = Array(values.prefix(h.parameters)) + Array(repeating: Value.null, count: max(0, h.parameters - values.count))
                let handlerAction = document.actions[Int(h.action)]
                if !debugHandler(h.action, arguments: handlerArgs) {
                    if handlerAction.isAsync {
                        performAsync(action: h.action, on: nil, initialLocals: handlerArgs)
                    } else {
                        var handlerLocals = handlerArgs
                        run(handlerAction.ops, locals: &handlerLocals)
                    }
                }
                handlerDepth -= 1
            } else {
                #if DEBUG || LOOM_DIAGNOSTICS
                observeEvent(name, values, handled: false)
                #endif
                actionEffects &+= 1
                delegate?.loomRuntime(self, emitted: name, args: values)
            }
        case let .setField(s, i, f, e):
            let newValue = eval(e, locals)
            let index = eval(i, locals)
            switch listCount(Int(s)) != nil ? .null : slots[Int(s)] {
            case .null:
                editItem(slot: Int(s), at: index, written: newValue) { item in
                    guard case var .record(r) = item else { return false }
                    item = .null
                    r[f] = newValue
                    item = .record(r)
                    return true
                }
            case var .record(r):
                let indexExpr = Int(i)
                guard exprs.indices.contains(indexExpr) else { break }
                if index.isNull, exprs[indexExpr].code == [.push(.null)] {
                    r[f] = newValue
                } else {
                    let key = index.text
                    guard case var .record(item)? = r[key] else { break }
                    item[f] = newValue
                    r[key] = .record(item)
                }
                guard admitsEdit(newValue, .record(r)) else { break }
                set(slot: Int(s), .record(r))
            default: break
            }
        case let .timer(kind, key, delay, target, inner):
            schedule(kind, key: key, delay: delay, target: target, ops: inner, locals: &locals)
        case let .cancelTimer(expr):
            actionTimers?.cancel(eval(expr, locals))
        case let .setIndex(s, i, e):
            let newValue = eval(e, locals)
            let index = eval(i, locals)
            switch listCount(Int(s)) != nil ? .null : slots[Int(s)] {
            case .null:
                editItem(slot: Int(s), at: index, written: newValue) { item in
                    item = newValue
                    return true
                }
            case var .record(r):
                r[index.text] = newValue
                guard r.count <= VM.collectionLimit, admitsEdit(newValue, .record(r)) else { break }
                set(slot: Int(s), .record(r))
            default: break
            }
        case let .setLocal(i, e):
            setLocal(&locals, i, eval(e, locals))
        case let .host(f, args):
            guard Int(f) < hostActions.count, let body = hostActions[Int(f)] else { break }
            let values = args.map { eval($0, locals) }
            guard actionCanProceed() else { break }
            actionEffects &+= 1
            body(values, LoomCall(origin: delegate, trust: trust, cancelAwaits: callCancelAwaits, send: callSend))
        case .animate, .ifElse, .bind, .awaitHost, .awaitGroup, .jump:
            break
        }
    }

    private func run(_ ops: [ActionOp], locals: inout [Value]) {
        guard locals.count <= LoomRuntimeLimits.actionLocals else { return }
        let scope = locals.count
        defer { if locals.count > scope { locals.removeLast(locals.count - scope) } }
        for op in ops {
            actionSteps += 1
            guard actionCanProceed() else { return }
            switch op {
            case let .animate(d, inner):
                let requested = pendingAnimation, effects = actionEffects
                pendingAnimation = max(requested, Double(d) / 1000)
                run(inner, locals: &locals)
                if actionEffects == effects { pendingAnimation = requested }
            case let .ifElse(c, t, o):
                run(eval(c, locals).isTruthy ? t : o, locals: &locals)
            case let .bind(e):
                guard locals.count < LoomRuntimeLimits.actionLocals else { return }
                locals.append(eval(e, locals))
            case let .jump(target):
                runAsyncTrampoline(startAction: target, locals: &locals, exclusiveKey: nil)
            default: apply(op, &locals)
            }
        }
    }

    private enum AsyncStepResult {
        case finished
        case jump(Int32)
        case suspended
        case aborted
    }

    @inline(__always)
    private func setLocal(_ locals: inout [Value], _ index: Int32, _ value: Value) {
        let idx = Int(index)
        guard idx >= 0 && idx < LoomRuntimeLimits.actionLocals else { return }
        if idx < locals.count {
            locals[idx] = value
        } else {
            while locals.count < idx { locals.append(.null) }
            locals.append(value)
        }
    }

    private func performAsync(action: Int32, on element: Element?, initialLocals: [Value]) {
        guard Int(action) < document.actions.count else { return }
        guard initialLocals.count <= LoomRuntimeLimits.actionLocals, asyncState?.closed != true, replacement == nil else { return }
        let act = document.actions[Int(action)]
        let key: LoomExclusiveKey?
        if act.exclusive {
            let k = LoomExclusiveKey(action: action, element: element?.link)
            let state = ensureAsyncState()
            if state.activeExclusive.contains(k) { return }
            state.activeExclusive.insert(k)
            key = k
        } else {
            key = nil
        }
        var locals = initialLocals
        runAsyncTrampoline(startAction: action, locals: &locals, exclusiveKey: key)
    }

    private func runAsyncTrampoline(startAction: Int32, locals: inout [Value], exclusiveKey: LoomExclusiveKey?, debugEntry: Bool = false) {
        meterEnter()
        defer { meterLeave() }
        let outer = running
        if !outer {
            running = true
            actionSteps = 0
            if trust < .app { beginRestrictedAction() }
        }
        defer { if !outer { running = false } }
        var current = startAction
        #if DEBUG || LOOM_DIAGNOSTICS
        var canPause = debugEntry
        #endif
        while current >= 0 && Int(current) < document.actions.count {
            if asyncState?.closed == true || replacement != nil {
                if let key = exclusiveKey { asyncState?.activeExclusive.remove(key) }
                return
            }
            #if DEBUG || LOOM_DIAGNOSTICS
            if canPause, let debugger = diagnostics?.actionDebugger {
                let snapshot = locals
                let action = current
                if debugger.intercept(action, resume: { [weak self] in
                    var restored = snapshot
                    self?.runAsyncTrampoline(startAction: action, locals: &restored, exclusiveKey: exclusiveKey)
                    if let self { self.delegate?.loomRuntimeNeedsFlush(self) }
                }) { return }
            }
            canPause = true
            #endif
            if trust == .app, compiledTiers { runLoopKernel(current, &locals) }
            let step = runAsyncOps(document.actions[Int(current)].ops, locals: &locals, exclusiveKey: exclusiveKey)
            switch step {
            case let .jump(next):
                actionSteps += 1
                guard actionCanProceed() else {
                    if let key = exclusiveKey { asyncState?.activeExclusive.remove(key) }
                    return
                }
                current = next
            case .suspended:
                return
            case .finished, .aborted:
                if let key = exclusiveKey { asyncState?.activeExclusive.remove(key) }
                return
            }
        }
        if let key = exclusiveKey { asyncState?.activeExclusive.remove(key) }
    }

    private func runAsyncOps(_ ops: [ActionOp], locals: inout [Value], exclusiveKey: LoomExclusiveKey?) -> AsyncStepResult {
        for op in ops {
            actionSteps += 1
            guard actionCanProceed() else { return .aborted }
            switch op {
            case let .animate(d, inner):
                let requested = pendingAnimation, effects = actionEffects
                pendingAnimation = max(requested, Double(d) / 1000)
                let base = locals.count
                let r = runAsyncOps(inner, locals: &locals, exclusiveKey: exclusiveKey)
                if actionEffects == effects { pendingAnimation = requested }
                guard case .finished = r else { return r }
                locals.removeLast(locals.count - base)
            case let .ifElse(c, t, o):
                let base = locals.count
                let r = runAsyncOps(eval(c, locals).isTruthy ? t : o, locals: &locals, exclusiveKey: exclusiveKey)
                guard case .finished = r else { return r }
                locals.removeLast(locals.count - base)
            case let .bind(e):
                guard locals.count < LoomRuntimeLimits.actionLocals else { return .aborted }
                locals.append(eval(e, locals))
            case let .jump(target):
                return .jump(target)
            case let .awaitHost(function, args, timeout, resultLocal, resume, catchLocal, onError):
                return dispatchAwait(
                    branches: [LoomAwaitBranch(function: function, args: args)],
                    race: nil,
                    timeout: timeout,
                    resultLocal: resultLocal,
                    resume: resume,
                    catchLocal: catchLocal,
                    onError: onError,
                    locals: &locals,
                    exclusiveKey: exclusiveKey
                )
            case let .awaitGroup(race, branches, timeout, resultLocal, resume, catchLocal, onError):
                return dispatchAwait(branches: branches, race: race, timeout: timeout, resultLocal: resultLocal, resume: resume,
                                     catchLocal: catchLocal, onError: onError, locals: &locals, exclusiveKey: exclusiveKey)
            default: apply(op, &locals)
            }
        }
        return .finished
    }

    private func dispatchAwait(branches: [LoomAwaitBranch], race: Bool?, timeout: Int32, resultLocal: Int32, resume: Int32, catchLocal: Int32, onError: Int32, locals: inout [Value], exclusiveKey: LoomExclusiveKey?) -> AsyncStepResult {
        func failNow(_ message: String) -> AsyncStepResult {
            if onError >= 0 {
                if catchLocal >= 0 { setLocal(&locals, catchLocal, .string(message)) }
                return .jump(onError)
            }
            return .aborted
        }
        let arguments = branches.map { $0.args.map { eval($0, locals) } }
        guard actionCanProceed() else { return .aborted }
        if trust < .app, LoomRuntimeLimits.externalSize(.list(locals), byteLimit: 1 << 20) == nil { return failNow("limit") }
        let state = ensureAsyncState()
        let maxSeconds = LoomRuntimeLimits.maxAwaitTimeout(for: trust)
        let seconds: Double
        if timeout >= 0 {
            let tv = eval(timeout, locals)
            if tv == .null {
                seconds = min(state.defaultAwaitTimeout, maxSeconds)
            } else if let d = tv.asDouble, d.isFinite, d > 0 {
                seconds = min(d, maxSeconds)
            } else {
                return failNow("timeout")
            }
        } else {
            seconds = min(state.defaultAwaitTimeout, maxSeconds)
        }
        guard seconds.isFinite && seconds > 0 else { return failNow("timeout") }
        var bodies: [([Value], LoomCall) -> Void] = []
        for branch in branches {
            let index = Int(branch.function)
            guard state.hostAsyncAllowed.indices.contains(index), state.hostAsyncAllowed[index] else { return failNow("denied") }
            guard state.hostAsync.indices.contains(index), let body = state.hostAsync[index] else { return failNow("unimplemented") }
            bodies.append(body)
        }
        guard !state.closed && replacement == nil, actionCanProceed() else { return .aborted }
        guard !branches.isEmpty, state.pendingCost + branches.count <= LoomRuntimeLimits.maxPendingAwaits(for: trust) else { return failNow("limit") }
        guard state.takeRateToken(trust: trust, count: branches.count) else { return failNow("rate") }

        let callId = state.nextCallId
        state.nextCallId &+= 1
        let token = LoomCallToken { [weak self] result in
            self?.enqueueAsyncCompletion(id: callId, result: result, immediateOnMain: false)
        }
        let cont = LoomPendingAwait(
            id: callId,
            token: token,
            locals: locals,
            resultLocal: resultLocal,
            resume: resume,
            catchLocal: catchLocal,
            onError: onError,
            exclusiveKey: exclusiveKey,
            cost: branches.count
        )
        let waivable = trust >= .app
        let expire: () -> Void = { [weak self, weak token] in
            guard let self, let token, !(waivable && token.waivesTimeout), token.claimTimeout() else { return }
            self.enqueueAsyncCompletion(id: callId, result: .failure(LoomCallError(value: .string("timeout"))), immediateOnMain: true)
        }
        state.pending[callId] = cont
        if let cancel = developerAwaitClock?(min(seconds, 3600), expire) {
            cont.cancelTimer = cancel
        } else {
            let timer = DispatchSource.makeTimerSource(queue: .main)
            let ns = UInt64(min(seconds, 3600.0) * 1_000_000_000)
            timer.schedule(deadline: .now() + .nanoseconds(Int(min(ns, UInt64(Int.max)))))
            timer.setEventHandler(handler: expire)
            cont.cancelTimer = { timer.cancel() }
            timer.resume()
        }

        let group = race.map { LoomAsyncGroup(parent: token, race: $0, count: branches.count) }
        for index in bodies.indices {
            if index > 0, token.isCancelled { break }
            let branchToken = group?.tokens[index] ?? token
            let call = LoomCall(id: callId, origin: delegate, trust: trust, token: branchToken, send: { [weak self] name, values in
                DispatchQueue.main.async {
                    guard !branchToken.isCancelled else { return }
                    self?.handle(name, values)
                }
            })
            bodies[index](arguments[index], call)
        }
        return .suspended
    }

    private func enqueueAsyncCompletion(id: UInt64, result: Result<Value, LoomCallError>, immediateOnMain: Bool) {
        guard let state = asyncState else { return }
        let shouldSchedule = state.enqueue(id: id, result: result)
        if immediateOnMain && Thread.isMainThread {
            drainAsyncCompletions()
        } else if shouldSchedule {
            DispatchQueue.main.async { [weak self] in
                self?.drainAsyncCompletions()
            }
        }
    }

    private func drainAsyncCompletions() {
        let previous = isHandlingDirectInput
        isHandlingDirectInput = false
        defer { isHandlingDirectInput = previous }
        guard let state = asyncState, !state.closed, replacement == nil else { return }
        var processed = 0
        while processed < 4096 {
            let batch = state.takeCompleted()
            if batch.isEmpty { break }
            for (callId, result) in batch {
                if state.closed || replacement != nil { return }
                guard let cont = state.pending.removeValue(forKey: callId) else { continue }
                cont.stopTimer()
                processed += 1
                let checked: Result<Value, LoomCallError>
                switch result {
                case let .success(value) where trust < .app && LoomRuntimeLimits.externalSize(value, byteLimit: 1 << 20) == nil:
                    checked = .failure(LoomCallError(value: .string("limit")))
                case let .failure(error) where trust < .app && LoomRuntimeLimits.externalSize(error.value, byteLimit: 1 << 20) == nil:
                    checked = .failure(LoomCallError(value: .string("limit")))
                default: checked = result
                }
                switch checked {
                case let .success(value):
                    if cont.resultLocal >= 0 { setLocal(&cont.locals, cont.resultLocal, value) }
                    runAsyncTrampoline(startAction: cont.resume, locals: &cont.locals, exclusiveKey: cont.exclusiveKey, debugEntry: true)
                case let .failure(err):
                    if cont.onError >= 0 {
                        if cont.catchLocal >= 0 { setLocal(&cont.locals, cont.catchLocal, err.value) }
                        runAsyncTrampoline(startAction: cont.onError, locals: &cont.locals, exclusiveKey: cont.exclusiveKey, debugEntry: true)
                    } else if let key = cont.exclusiveKey {
                        state.activeExclusive.remove(key)
                    }
                }
            }
        }
        if processed > 0 {
            delegate?.loomRuntimeNeedsFlush(self)
        }
        state.queueLock.lock()
        let more = !state.completed.isEmpty && !state.closed
        if more && !state.drainScheduled {
            state.drainScheduled = true
            state.queueLock.unlock()
            DispatchQueue.main.async { [weak self] in self?.drainAsyncCompletions() }
        } else {
            state.queueLock.unlock()
        }
    }

    public func writeBinding(_ element: Element, _ value: Value, newValue: Value? = nil) {
        guard let slot = element.storedStyle.binding else { return }
        set(slot: Int(slot), value)
        if let a = element.storedStyle.onChange { perform(action: a, on: element, arguments: [newValue ?? value]) }
    }

    public func writeChartRange(_ element: Element, _ range: ClosedRange<Double>) {
        let value: Value = .list([.double(range.lowerBound), .double(range.upperBound)])
        if let slot = element.storedStyle.chartRangeBinding {
            set(slot: Int(slot), value)
        }
        if let a = element.storedStyle.onChange { perform(action: a, on: element, arguments: [value]) }
    }

    public func writeChartVisible(_ element: Element, _ ids: [String]) {
        let value: Value = .list(ids.map { .string($0) })
        if let slot = element.storedStyle.chartVisibleBinding {
            set(slot: Int(slot), value)
        }
        if let a = element.storedStyle.onChange { perform(action: a, on: element, arguments: [value]) }
    }

    public func performChartZoom(_ element: Element, x: Double, index: Int) {
        guard let a = element.storedStyle.onZoom else { return }
        perform(action: a, on: element, arguments: [.double(x), .int(index)])
    }

    public func performChartZoomOut(_ element: Element) {
        guard let a = element.storedStyle.onZoomOut else { return }
        perform(action: a, on: element, arguments: [])
    }

    private struct ValueChange {
        let element: Element
        let action: Int32
        let old: Value
        let new: Value
    }

    private var valueChanges: [ValueChange] = []

    @inline(never)
    private func noteValueChange(_ e: Element, dynamicIndex: Int, old: Value, new: Value) {
        let plan = propPlan(Int(e.node)).dynamic
        var rank = 0
        for d in plan.prefix(dynamicIndex) where d.key == .changeOf { rank += 1 }
        for p in nodes[Int(e.node)].props where p.key == .onChangeOf {
            guard case let .action(a) = p.value else { continue }
            if rank == 0 {
                valueChanges.append(ValueChange(element: e, action: a, old: old, new: new))
                return
            }
            rank -= 1
        }
    }

    @inline(never)
    private func runValueChanges() {
        var pass = 0
        while !valueChanges.isEmpty && pass < 8 {
            pass += 1
            var batch: [ValueChange] = []
            swap(&batch, &valueChanges)
            for change in batch where isInTree(change.element) {
                perform(action: change.action, on: change.element, arguments: [change.new, change.old])
            }
            applyChangedSlots()
        }
        valueChanges.removeAll()
    }

    private func isInTree(_ e: Element) -> Bool {
        var top = e
        while let parent = top.parent { top = parent }
        return top === root
    }

    public var hasPendingChanges: Bool { !changedSlots.isEmpty || pending.needsLayout || !pending.changed.isEmpty || !valueChanges.isEmpty }

    private func applyChangedSlots() {
        if sourcesStarted && !changedSlots.isEmpty && sourceDeps.intersects(changedSlots) {
            var pass = 0
            while pass < 8 && refreshSources(changedSlots) { pass += 1 }
        }
        if !changedSlots.isEmpty {
            var changed = SlotSet()
            swap(&changed, &changedSlots)
            if !changedFields.isEmpty {
                if flushFields.count != slots.count { flushFields = [[String]?](repeating: nil, count: slots.count) }
                for (slot, keys) in changedFields where slot < flushFields.count { flushFields[slot] = keys }
                fieldsKnown = true
                changedFields.removeAll(keepingCapacity: true)
            }
            if !pendingListOps.isEmpty {
                swap(&flushListOps, &pendingListOps)
                hasFlushListOps = true
                for (target, batch) in flushListOps where batch.hasReconciledLists {
                    var source = slots[target.slot]
                    if let field = target.field, case let .record(record) = source { source = record[field] ?? .null }
                    if case let .list(items) = source { flushListOps[target]?.activeItems = items }
                }
            }
            let saved = beginMarks()
            let outerChanges = activeSlotChanges
            activeSlotChanges.formUnion(changed)
            lazyRowRetirementChanges?.slots.formUnion(changed)
            update(root, changed: changed, localsChanged: false)
            runSelectors(changed)
            activeSlotChanges = outerChanges
            discardParkedLazyRows(reading: changed)
            if hasFlushListOps {
                hasFlushListOps = false
                flushListOps.removeAll(keepingCapacity: true)
            }
            if fieldsKnown {
                fieldsKnown = false
                for i in flushFields.indices where flushFields[i] != nil { flushFields[i] = nil }
            }
            markEpoch = saved
            if !boundaries.isEmpty { handOffBoundaries() }
        }
    }

    public func flush() -> UpdateResult {
        guard !isPreparingLazyRowResource else { return UpdateResult() }
        stats.flushes += 1
        if trust < .app { frameWorkStart = work }
        meterEnter()
        defer { meterLeave() }
        applyChangedSlots()
        if !valueChanges.isEmpty { runValueChanges() }
        var result = UpdateResult()
        swap(&result, &pending)
        result.animation = pendingAnimation
        if var curve = pendingAnimationCurve, result.animation > 0 {
            curve.duration = result.animation
            result.animationCurve = curve
        }
        pendingAnimation = 0
        pendingAnimationCurve = nil
        return result
    }

    private func beginMarks() -> UInt32 {
        let saved = markEpoch
        if markCounter >= UInt32.max >> 1 {
            markCounter = 0
            func reset(_ e: Element) {
                e.markStamp = 0
                for c in e.children { reset(c) }
            }
            if let r = root { reset(r) }
            boundaryEpoch = 0
        }
        markCounter += 1
        markEpoch = markCounter
        return saved
    }

    private enum ParentLayoutChange {
        case none, placement, visibility

        mutating func recordBeforeApplying(_ key: PropKey, to element: Element) {
            switch key {
            case .hidden:
                self = .visibility
            case .alignSelf, .grow, .priority, .maxWidth, .maxHeight,
                 .margin, .marginH, .marginV, .marginTop, .marginBottom, .marginLeading, .marginTrailing,
                 .width, .height, .minHeight, .maskContent, .pixelSnap, .counter:
                if self == .none { self = .placement }
            case .minWidth:
                if element.layoutParentKind != .vstack, self == .none { self = .placement }
            default:
                break
            }
        }
    }

    private func mark(_ e: Element, _ d: Dirty, parentChange: ParentLayoutChange = .none, sameRowOrder: Bool = false, paint: UInt8 = Element.otherPaint) {
        #if DEBUG || LOOM_DIAGNOSTICS
        if !d.isEmpty, let trace = diagnostics?.onDirty { trace(LoomDiagnostics.label(e), d) }
        #endif
        if d.contains(.paint) { e.storedPaintKinds = (e.dirty.contains(.paint) ? e.storedPaintKinds : 0) | paint }
        if e.dirty.isSubset(of: .moved) { notePendingChanged(e) }
        e.dirty.formUnion(d)
        e.styleStamp &+= 1
        if e.styleStamp == .max { e.styleStamp = 0 }
        let layout = d.contains(.layout) || d.contains(.children)
        if layout {
            pending.needsLayout = true
            if d.contains(.children), !sameRowOrder, e.isLazy { e.lazyState.invalidateCreatedRange() }
            if d.contains(.children) || parentChange == .visibility {
                if d.contains(.children) || e.layoutParentKind == .fits { hierarchyGeneration &+= 1 }
                if d.contains(.children), scrollTargetBranches.contains(e.node) { scrollTargetGeneration &+= 1 }
                e.cachedLayoutChildren = nil
                var q = e.parent
                while let x = q {
                    x.cachedLayoutChildren = nil
                    if !x.kind.isTransparent { break }
                    q = x.parent
                }
            }
        }
        let epoch = markEpoch
        if epoch == 0 {
            if layout { e.needsLayout = true }
            var t: Element? = e
            while let x = t {
                x.touched = true
                x.cullPlain = 0
                if layout {
                    x.measuredFor = nil
                    x.subtreeNeedsLayout = true
                }
                t = x.parent
            }
            return
        }
        let full = epoch << 1 | 1
        if layout {
            if boundaries.count < LayoutBoundary.limit {
                markLayout(e, full: full, skipChild: parentChange != .none)
                e.needsLayout = true
                return
            }
            e.needsLayout = true
        }
        let want = layout ? full : epoch << 1
        var t: Element? = e
        while let x = t {
            let stamp = x.markStamp
            if stamp == full || stamp == want { break }
            x.touched = true
            x.cullPlain = 0
            if layout {
                x.measuredFor = nil
                x.subtreeNeedsLayout = true
            }
            x.markStamp = want
            t = x.parent
        }
    }

    private func markLayout(_ e: Element, full: UInt32, skipChild: Bool) {
        var x = e
        var skip = skipChild
        while true {
            if x.markStamp == full && !skip { return }
            x.touched = true
            x.cullPlain = 0
            let saved = !skip && LoomRuntime.mayBeLayoutBoundary(x) ? SavedMeasures(x) : nil
            x.measuredFor = nil
            x.subtreeNeedsLayout = true
            x.markStamp = full
            if x.layoutHeld && !skip && !e.isScrolled(inside: x) { return }
            skip = false
            guard let up = x.parent else { return }
            if let saved, acceptBoundary(x, above: up, full: full) {
                boundaries.append(LayoutBoundary(element: x, saved: saved))
                return
            }
            x = up
        }
    }

    @inline(__always)
    static func mayBeLayoutBoundary(_ x: Element) -> Bool {
        guard !x.needsLayout, !x.kind.isTransparent, !x.storedStyle.hidden, x.storedStyle.layoutBox == nil, x.kind != .fits, !x.bit(Element.widenedBit) else { return false }
        switch x.layoutParentKind {
        case .vstack?, .hstack?, .button?: return true
        case .zstack?: return !belowWidenedZStack(x) || LayoutEngine.intrinsic(x, depth: 0)
        default: return false
        }
    }

    static func belowWidenedZStack(_ x: Element) -> Bool {
        var p = x.layoutParent
        var depth = 0
        while let z = p, z.kind == .zstack, depth < 4 {
            if z.bit(Element.widenedBit) { return true }
            p = z.layoutParent
            depth += 1
        }
        return false
    }

    @inline(__always)
    static func readsBaselines(_ p: Element) -> Bool {
        (p.kind == .hstack || p.kind == .hlist || p.kind == .button) && p.baselineAligned
    }

    private func acceptBoundary(_ c: Element, above: Element, full: UInt32) -> Bool {
        let cached = boundaryEpoch == full
        var y = above
        var via: Element? = nil
        while y.kind.isTransparent {
            if y.markStamp == full { return false }
            if cached && y === boundaryVia { return boundaryAllowed(c) }
            guard let up = y.parent else { return false }
            y.touched = true
            via = y
            y = up
        }
        if cached && y === boundaryParent { return boundaryAllowed(c) }
        guard !y.needsLayout, y.measuredFor != nil, y.markStamp != full else { return false }
        let first = y.layoutChildren.first
        if LoomRuntime.readsBaselines(y) || (first === c && LoomRuntime.baselineReachable(y)) { return false }
        boundaryEpoch = full
        boundaryParent = y
        boundaryVia = via
        boundaryFirst = first === c ? nil : first
        let touchedOnly = full & ~1
        var u: Element? = y
        while let z = u {
            let st = z.markStamp
            if st == full || st == touchedOnly { break }
            z.touched = true
            z.markStamp = touchedOnly
            u = z.parent
        }
        return true
    }

    @inline(__always)
    private func boundaryAllowed(_ c: Element) -> Bool {
        if c === boundaryFirst {
            if let p = boundaryParent, LoomRuntime.baselineReachable(p) { return false }
            boundaryFirst = nil
        }
        return true
    }

    private func handOffBoundaries() {
        boundaryEpoch = 0
        boundaryParent = nil
        boundaryVia = nil
        boundaryFirst = nil
        guard let r = root else {
            boundaries.removeAll()
            return
        }
        if r.boundaryCount + boundaries.count > LayoutBoundary.limit {
            var all: [LayoutBoundary] = []
            r.takeBoundaries(&all)
            all.append(contentsOf: boundaries)
            boundaries = []
            for b in all {
                var p: Element? = b.element.parent
                while let a = p {
                    a.measuredFor = nil
                    a.subtreeNeedsLayout = true
                    p = a.parent
                }
            }
            return
        }
        r.adoptBoundaries(&boundaries)
    }

    static func baselineReachable(_ e: Element) -> Bool {
        var x = e
        while let q = x.layoutParent {
            switch q.kind {
            case .hstack, .hlist, .button:
                if q.baselineAligned { return true }
            case .vstack, .zstack, .group, .list:
                break
            case .fits:
                let c = q.layoutChildren
                guard q.fitsChoice < c.count, c[q.fitsChoice] === x else { return false }
                x = q
                continue
            default:
                return false
            }
            guard q.layoutChildren.first === x else { return false }
            x = q
        }
        return false
    }

    public func clearDirty(_ e: Element) { e.dirty = [] }

    private func registerScrollTarget(_ element: Element) {
        var parent = element.parent
        while let ancestor = parent {
            if ancestor.kind == .conditional || ancestor.kind == .forEach {
                scrollTargetBranches.insert(ancestor.node)
            }
            parent = ancestor.parent
        }
    }

    private func instantiate(_ index: Int32, scope: LocalScope, parent: Element?) -> Element {
        let node = nodes[Int(index)]
        let e = Element(node: index, kind: node.kind, scope: node.kind == .bind ? LocalScope.make(capacity: Int(node.locals) + node.props.count) : scope)
        e.parent = parent
        if e.kind == .scroll { registerScrollTarget(e) }
        e.dirty = [.created, .paint, .layout]
        stats.elements += 1
        liveElements += 1
        if liveElements > maximumElements, trust < .app, exceeded == nil { exceeded = "more than \(maximumElements) elements" }
        if !isBuildingInitialTree { notePendingChanged(e) }
        if node.kind == .bind {
            evaluateBind(e, node: node, outer: scope, changed: nil, localsChanged: false)
        } else {
            evaluateProps(e, node: node, changed: nil)
        }
        if node.kind == .forEach, let binding = forEachBinding(index) {
            boundLists[binding.target, default: [:]][ObjectIdentifier(e)] = e
        }
        if !node.children.isEmpty || node.kind == .conditional || node.kind == .forEach {
            if exceeded == nil || trust == .app { buildChildren(e, node: node) }
        }
        recomputeSubtree(e)
        return e
    }

    private func canAddElement() -> Bool {
        guard trust < .app, liveElements >= maximumElements else { return true }
        if exceeded == nil { exceeded = "more than \(maximumElements) elements" }
        return false
    }

    private func buildElements<S: Sequence>(_ elements: S, _ build: (S.Element) -> Element) -> [Element] {
        if trust == .app { return elements.map(build) }
        var result: [Element] = []
        for element in elements {
            guard canAddElement() else { break }
            result.append(build(element))
        }
        return result
    }

    private func buildChildren(_ e: Element, node: Node) {
        switch node.kind {
        case .conditional:
            let cond = structuralValue(e, node, .condition).isTruthy
            let branch = cond ? node.children.first : (node.children.count > 1 ? node.children[1] : nil)
            e.key = .bool(cond)
            let children = branch.map { nodes[Int($0)].kind == .group ? nodes[Int($0)].children : [$0] } ?? []
            e.children = buildElements(children) { instantiate($0, scope: e.scope, parent: e) }
        case .forEach:
            let items = rawItems(e, node: node)
            recordListReconciliation(e, items: items)
            if lazyAllowed && (e.layoutParent?.kind == .list || e.layoutParent?.kind == .hlist) {
                e.lazyRows = [Element?](repeating: nil, count: items.count)
                e.rowHeights = hintedHeights(e, items)
                e.children = []
                registerLazyList(e)
                let sticky = stickyTemplate(e.node, node).deps
                var merged = SlotSet()
                swap(&merged, &e.deps)
                merged.formUnion(sticky)
                swap(&merged, &e.deps)
                refreshSticky(e, node: node, items: items)
            } else {
                e.children = buildElements(eager(items, node).enumerated()) { i, item in makeRow(e, node: node, item: item, index: i) }
            }
        default:
            e.children = buildElements(node.children) { instantiate($0, scope: e.scope, parent: e) }
        }
    }

    private func hasHeightHint(_ e: Element) -> Bool {
        rowHeightHint != nil || nodes[Int(e.node)].prop(.rowHeight) != nil
    }

    private func storedRowHeight(_ value: Value) -> CGFloat {
        guard let height = value.asFiniteDouble, height >= 0, height <= Double(Int32.max) else { return 0 }
        return LayoutEngine.stored(CGFloat(height))
    }

    private func directRowField(_ node: Node, _ prop: PropValue?) -> LoomFieldSite? {
        guard trust == .app, profiler == nil, case let .expr(x)? = prop, exprs.indices.contains(Int(x)),
              case let .operand(.localField(slot, field)) = exprs[Int(x)].fast,
              slot == Int(node.locals) else { return nil }
        return field
    }

    @inline(__always)
    private func rowFieldValue(_ item: Value, _ field: LoomFieldSite) -> Value {
        if let value = field.read(value: item) { return value }
        var steps = 0
        return VM.chargedField(item, field, &steps)
    }

    private func hintedHeights(_ e: Element, _ items: [Value]) -> [CGFloat] {
        let node = nodes[Int(e.node)]
        switch node.prop(.rowHeight) {
        case let .constant(value):
            return [CGFloat](repeating: storedRowHeight(value), count: items.count)
        case let .expr(x):
            if let field = directRowField(node, .expr(x)) {
                return items.map { storedRowHeight(rowFieldValue($0, field)) }
            }
            var locals = rowLocals(e, node: node, item: .null, index: 0)
            return items.map { item in
                locals[Int(node.locals)] = item
                return storedRowHeight(eval(x, locals))
            }
        default:
            guard let hint = rowHeightHint else { return [CGFloat](repeating: 0, count: items.count) }
            return items.map { hint(e, $0).map(LayoutEngine.stored) ?? 0 }
        }
    }

    @inline(__always)
    private func hintedHeight(_ e: Element, _ item: Value) -> CGFloat {
        let node = nodes[Int(e.node)]
        switch node.prop(.rowHeight) {
        case let .constant(value): return storedRowHeight(value)
        case let .expr(x): return storedRowHeight(eval(x, rowLocals(e, node: node, item: item, index: 0)))
        default: return rowHeightHint?(e, item).map(LayoutEngine.stored) ?? 0
        }
    }

    private func rowHeightInputsChanged(_ e: Element, node: Node, changed: SlotSet, localsChanged: Bool) -> Bool {
        guard e.isLazy, case let .expr(x) = node.prop(.rowHeight) else { return false }
        return refreshing || (localsChanged && node.locals > 0) || affected(exprs[Int(x)], x, changed)
    }

    private func refreshRowHeights(_ e: Element, node: Node, changed: SlotSet, localsChanged: Bool, items: [Value]? = nil) {
        guard rowHeightInputsChanged(e, node: node, changed: changed, localsChanged: localsChanged) else { return }
        e.rowHeights = hintedHeights(e, items ?? forEachItems(e, node: node))
        e.offsetsValid = false
        mark(e, .layout)
    }

    public func rowTextSources(_ fe: Element, range: Range<Int>) -> (slots: [Value], rows: [[Value]])? {
        guard let lazyRows = fe.lazyRows else { return nil }
        let node = nodes[Int(fe.node)]
        let source = structuralValue(fe, node, .items)
        let count = itemCount(of: source)
        let order = displayOrder(fe, count: count)
        var rows: [[Value]] = []
        for i in range.clamped(to: 0..<min(count, lazyRows.count)) where lazyRows[i] == nil {
            guard let value = item(of: source, at: order?[i] ?? i) else { continue }
            rows.append(rowLocals(fe, node: node, item: value, index: i))
        }
        return (slots, rows)
    }

    public func rowKey(of row: Element) -> Value? {
        guard let fe = row.parent, fe.isLazy, row.scope.count >= 2 else { return nil }
        return rowKey(nodes[Int(fe.node)], scope: row.scope, item: row.scope[row.scope.count - 2])
    }

    public func lazyIndex(of key: Value, in fe: Element, hint: Int? = nil) -> Int? {
        guard fe.isLazy, let rows = fe.lazyRows else { return nil }
        if let h = hint, h >= 0, h < rows.count, let r = rows[h], rowKey(of: r) == key { return h }
        for r in fe.children where rowKey(of: r) == key { return r.locals.last?.asInt }
        let node = nodes[Int(fe.node)]
        let items = forEachItems(fe, node: node)
        for (i, item) in items.enumerated() where rows.count > i && rows[i] == nil {
            if rowKey(node, locals: rowLocals(fe, node: node, item: item, index: i), item: item) == key { return i }
        }
        return nil
    }

    public func textExpr(of e: Element) -> Expr? { contentExpr(.text, of: e) }

    public func spansExpr(of e: Element) -> Expr? { contentExpr(.spans, of: e) }

    private func contentExpr(_ key: PropKey, of e: Element) -> Expr? {
        guard e.kind == .text, let p = nodes[Int(e.node)].prop(key), case let .expr(x) = p else { return nil }
        return exprs[Int(x)]
    }

    private func eager(_ items: [Value], _ node: Node, holding rows: Int = 0) -> [Value] {
        guard trust < .app else { return items }
        let room = rows + max(0, maximumElements - liveElements) / (1 + node.children.count)
        guard items.count > room else { return items }
        if exceeded == nil { exceeded = "more than \(maximumElements) elements" }
        return Array(items.prefix(room))
    }

    private func forEachItem(_ e: Element, node: Node, at i: Int) -> Value? {
        let v = structuralValue(e, node, .items)
        var at = i
        if !pendingListOps.isEmpty, let binding = forEachBinding(e.node), let batch = pendingListOps[binding.target] {
            let applied = batch.reconciliation(of: e)?.applied ?? 0
            guard let mapped = LoomRuntime.indexAfter(i, batch.ops.dropFirst(applied)) else { return nil }
            at = mapped
        }
        if let order = e.displayOrder {
            guard order.count == itemCount(of: v) else {
                e.displayOrder = nil
                return item(of: v, at: i)
            }
            guard i >= 0, i < order.count else { return nil }
            at = order[i]
        }
        return item(of: v, at: at)
    }

    private func item(of v: Value, at i: Int) -> Value? {
        guard i >= 0 else { return nil }
        if case let .list(l) = v { return i < l.count ? l[i] : nil }
        if let n = v.asInt, n > 0 { return i < min(n, VM.collectionLimit) ? .int(i) : nil }
        return nil
    }

    private func itemCount(of v: Value) -> Int {
        if case let .list(l) = v { return l.count }
        if let n = v.asInt, n > 0 { return min(n, VM.collectionLimit) }
        return 0
    }

    static func indexAfter(_ index: Int, _ ops: ArraySlice<ResolvedListOp>) -> Int? {
        var i = index
        for op in ops {
            switch op {
            case let .remove(at):
                if i == at { return nil }
                if i > at { i -= 1 }
            case let .insert(at, _):
                if i >= at { i += 1 }
            case let .move(from, to, _):
                if i == from {
                    i = to
                } else {
                    if i > from { i -= 1 }
                    if i >= to { i += 1 }
                }
            case .update:
                break
            }
        }
        return i
    }

    private func rawItems(_ e: Element, node: Node) -> [Value] {
        let v = structuralValue(e, node, .items)
        if case let .list(l) = v { return l }
        if let n = v.asInt, n > 0 { return (0..<min(n, VM.collectionLimit)).map { .int($0) } }
        return []
    }

    private func displayOrder(_ e: Element, count: Int) -> [Int]? {
        guard let order = e.displayOrder else { return nil }
        guard order.count == count else {
            e.displayOrder = nil
            return nil
        }
        return order
    }

    private func itemsInDisplayOrder(_ e: Element, _ items: [Value]) -> [Value] {
        return displayOrder(e, count: items.count)?.map { items[$0] } ?? items
    }

    private func forEachItems(_ e: Element, node: Node) -> [Value] {
        itemsInDisplayOrder(e, rawItems(e, node: node))
    }

    private func recordListReconciliation(_ e: Element, items: [Value]) {
        guard hasFlushListOps || !pendingListOps.isEmpty, let target = forEachBinding(e.node)?.target else { return }
        pendingListOps[target]?.recordReconciliation(of: e)
        flushListOps[target]?.recordReconciliation(of: e, items: items)
    }

    public func itemCount(_ e: Element) -> Int {
        guard e.kind == .forEach else { return 0 }
        return itemCount(of: structuralValue(e, nodes[Int(e.node)], .items))
    }

    @discardableResult
    public func moveRow(_ e: Element, from: Int, to: Int) -> Bool {
        guard !isPreparingLazyRowResource, e.kind == .forEach, from != to else { return false }
        let node = nodes[Int(e.node)]
        let count = itemCount(of: structuralValue(e, node, .items))
        guard from >= 0, to >= 0, from < count, to < count else { return false }
        var order = e.displayOrder ?? Array(0..<count)
        order.insert(order.remove(at: from), at: to)
        e.displayOrder = order.elementsEqual(0..<count) ? nil : order
        guard !e.isLazy, e.children.count == count else {
            let items = rawItems(e, node: node)
            recordListReconciliation(e, items: items)
            reconcile(e, node: node, changed: SlotSet(), localsChanged: false, updatedItems: itemsInDisplayOrder(e, items))
            recomputeUp(e)
            return true
        }
        var rows = e.children
        rows.insert(rows.remove(at: from), at: to)
        e.children = rows
        for k in min(from, to)...max(from, to) {
            let row = rows[k]
            let last = row.scope.count - 1
            guard last >= 0, row.scope[last] != .int(k) else { continue }
            row.scope.set(last, .int(k))
            for c in row.children {
                update(c, changed: SlotSet(), localsChanged: true)
            }
            recomputeSubtree(row)
        }
        mark(e, .children)
        recomputeUp(e)
        return true
    }

    public func performMove(_ e: Element, from: Int, to: Int) {
        guard !isPreparingLazyRowResource, e.kind == .forEach, let a = e.storedStyle.onMove, Int(a) < document.actions.count else { return }
        let base = Int(nodes[Int(e.node)].locals)
        var locals = Array(e.locals.prefix(base))
        while locals.count < base { locals.append(.null) }
        locals += [.int(from), .int(to)]
        if document.actions[Int(a)].isAsync {
            performAsync(action: a, on: e, initialLocals: locals)
        } else {
            runTurn(document.actions[Int(a)].ops, locals: locals)
        }
    }

    private func rowLocals(_ e: Element, node: Node, item: Value, index: Int) -> [Value] {
        let base = Int(node.locals)
        var l: [Value] = []
        l.reserveCapacity(base + 2)
        l.append(contentsOf: e.locals.prefix(base))
        while l.count < base { l.append(.null) }
        l.append(item)
        l.append(.int(index))
        return l
    }

    private func rowKey(_ node: Node, locals: [Value], item: Value) -> Value {
        guard let p = node.prop(.key) else { return item }
        switch p {
        case let .expr(x): return plainRowKey(node, x, item) ?? eval(x, locals)
        case let .constant(v): return v
        default: return item
        }
    }

    private func rowKey(_ node: Node, scope: LocalScope, item: Value) -> Value {
        guard let p = node.prop(.key) else { return item }
        switch p {
        case let .expr(x): return plainRowKey(node, x, item) ?? eval(x, scope)
        case let .constant(v): return v
        default: return item
        }
    }

    /// Only for app documents: untrusted ones count every evaluation against their limits.
    @inline(__always)
    private func plainRowKey(_ node: Node, _ x: Int32, _ item: Value) -> Value? {
        guard trust >= .app, profiler == nil, x >= 0, Int(x) < exprs.count else { return nil }
        switch exprs[Int(x)].fast {
        case let .operand(.local(l)) where l == Int(node.locals):
            return item
        case let .operand(.localField(l, site)) where l == Int(node.locals):
            return rowFieldValue(item, site)
        case .none:
            let code = exprs[Int(x)].code
            guard code.count == 4, case let .push(.string(prefix)) = code[0],
                  case let .local(slot) = code[1], Int(slot) == Int(node.locals),
                  case let .field(site) = code[2], case .concat(2) = code[3] else { return nil }
            return VM.joined(prefix, rowFieldValue(item, site).text)
        default:
            return nil
        }
    }

    private func rowScope(_ e: Element, node: Node, item: Value, index: Int) -> LocalScope {
        let base = Int(node.locals)
        let scope = LocalScope.make(capacity: base + 2)
        scope.copyPrefix(from: e.scope, count: base)
        scope.set(base, item)
        scope.set(base + 1, .int(index))
        return scope
    }

    private func makeRow(_ e: Element, node: Node, item: Value, index: Int, resources: LazyRowResources? = nil) -> Element {
        let scope = rowScope(e, node: node, item: item, index: index)
        let row = Element(node: e.node, kind: .group, scope: scope)
        row.parent = e
        row.key = rowKey(node, scope: scope, item: item)
        stats.elements += 1
        liveElements += 1
        if let resources, let binding = resources.bindings[ObjectIdentifier(e)], trust == .app, lazyAllowed {
            precondition(Thread.isMainThread)
            let lifetime = LoomLazyRowLifetime(key: row.key)
            resources.live[ObjectIdentifier(row)] = LazyRowResources.Lease(lifetime: lifetime, retire: binding.retire)
            resources.preparing = true
            binding.prepare(lifetime, item)
            resources.preparing = false
        }
        row.children = buildElements(node.children) { instantiate($0, scope: scope, parent: row) }
        recomputeSubtree(row)
        return row
    }

    public private(set) var geometryTargets: [LoomGeometryTarget] = []

    public func pruneGeometryTargets() {
        geometryTargets.removeAll { $0.element == nil }
    }

    private func updateLoadMore(_ e: Element, _ value: Value) {
        let wasInactive = e.storedStyle.loadMore == .null
        let inactive = value == .null
        e.updateStyle { $0.loadMore = value }
        if wasInactive != inactive {
            if !inactive { registerScrollTarget(e) }
            scrollTargetGeneration &+= 1
        }
    }

    private func updateTooltip(_ e: Element, _ value: Value) {
        let wasEmpty = e.storedStyle.tooltip.isEmpty
        let text = value.text
        e.updateStyle { $0.tooltip = text }
        if wasEmpty != text.isEmpty { realizedTooltipCount += wasEmpty ? 1 : -1 }
    }

    private func countPointerCensus(from old: PointerCensus, to census: PointerCensus) {
        guard census != old else { return }
        for i in pointerCensusCounts.indices {
            let flag = PointerCensus(rawValue: 1 << i)
            pointerCensusCounts[i] += (census.contains(flag) ? 1 : 0) - (old.contains(flag) ? 1 : 0)
        }
    }

    @inline(__always)
    private func applyProp(_ e: Element, _ i: Int, _ key: PropKey, _ v: Value, initial: Bool, dirty: inout Dirty, inherited: inout Bool, parentChange: inout ParentLayoutChange, census: inout PointerCensus?) {
            if !initial && e.values[i] == v { return }
            if !initial, key == .changeOf { noteValueChange(e, dynamicIndex: i, old: e.values[i], new: v) }
            if !e.values.isEmpty { e.setValue(i, v) }
            if !initial, key == .id, e.kind == .scroll { scrollTargetGeneration &+= 1 }
            switch key {
            case .loadMore:
                updateLoadMore(e, v)
                if !initial { dirty.formUnion(.paint) }
            case .scrollBinding, .geometryBinding:
                e.updateStyle { $0.apply(key, v) }
            case .tooltip:
                updateTooltip(e, v)
                if !initial { dirty.formUnion(.paint) }
            case .busy:
                if v.isTruthy != e.storedStyle.busy {
                    e.updateStyle { $0.apply(key, v) }
                    busyGeneration &+= 1
                    if v.isTruthy { hasBeenBusy = true }
                    if !initial { dirty.formUnion(.paint) }
                }
            case .condition, .items, .key, .rowHeight, .changeOf, .onChangeOf:
                return
            case .binding:
                e.updateStyle { $0.apply(.value, v) }
                if e.kind == .textField || e.kind == .text {
                    e.updateStyle { $0.apply(.text, v) }
                    dirty.formUnion(.paintLayout)
                } else if e.kind.isFieldInput {
                    e.updateStyle { $0.apply(.text, v) }
                    dirty.formUnion(.paint)
                } else {
                    dirty.formUnion(hasPagers && e.isPager ? .paintLayout : .paint)
                }
            case .value where hasPagers && e.isPager:
                e.updateStyle { $0.apply(.value, v) }
                if !initial { dirty.formUnion(.paintLayout) }
            case .svg:
                let index = v.asInt ?? -1
                e.updateStyle { $0.vector = index >= 0 && index < document.vectors.count ? document.vectors[index] : nil }
                dirty.formUnion(.paintLayout)
            case .opacity:
                e.updateStyle { $0.apply(key, v) }
                if !initial { dirty.formUnion(.opacity) }
            case .anchor where e.kind == .scroll:
                let wasBottom = e.anchorsBottom
                e.updateStyle { $0.apply(key, v) }
                if !initial { dirty.formUnion(wasBottom == e.anchorsBottom ? .paint : .paintLayout) }
            case .spacing where e.kind == .hlist || (e.kind == .list && !e.storedStyle.gridMode):
                e.updateStyle { $0.apply(key, v) }
                for rows in lazyLists where rows.layoutParent === e {
                    rows.reflowFrom = 0
                    rows.reflowThrough = Int.max
                }
                dirty.formUnion(.paintLayout)
            case .value where e.kind == .image:
                e.updateStyle { $0.apply(key, v) }
                if !initial { dirty.formUnion(e.storedStyle.checkmark.isEmpty ? .paint : .transform) }
            case .image where e.kind == .image && e.storedStyle.width != nil && e.storedStyle.height != nil:
                e.updateStyle { $0.apply(key, v) }
                if !initial { dirty.formUnion(.paint) }
            case .value where e.kind == .slider && e.storedStyle.linear != .null:
                e.updateStyle { $0.apply(key, v) }
                if !initial { dirty.formUnion(.transform) }
            case .linear where e.kind == .slider && e.storedStyle.linear != .null && v != .null:
                e.updateStyle { $0.apply(key, v) }
                if !initial { dirty.formUnion(.transform) }
            case .playback where e.kind == .slider && e.storedStyle.linear != .null:
                e.updateStyle { $0.apply(key, v) }
                if !initial { dirty.formUnion(.transform) }
            case .chartRange where e.kind == .chart || e.kind == .chartPreview:
                e.updateStyle { $0.apply(key, v) }
                if !initial { dirty.formUnion(.transform) }
            case .cube:
                e.updateStyle { $0.apply(key, v) }
                if !initial { dirty.formUnion(.transform) }
            case .transform, .rotation3D:
                let old = key == .transform ? e.style.transform : e.style.rotation3D
                if !initial {
                    if old != .null && v != .null && e.kind != .scene3D {
                        dirty.formUnion(.transform)
                    } else {
                        dirty.formUnion(key.affectsLayout ? .paintLayout : .paint)
                        parentChange.recordBeforeApplying(key, to: e)
                    }
                }
                e.updateStyle { $0.apply(key, v) }
            case .scale, .scaleX, .scaleY, .rotation, .offsetX, .offsetY:
                e.updateStyle { $0.apply(key, v) }
                if !initial { dirty.formUnion(key.affectsLayout ? .paintLayout : .transform) }
            case .font, .fontSize, .fontWeight, .monospaced, .fontDesign, .fontFeatures, .lineHeight, .lineHeightPoints, .foreground:
                e.updateStyle { $0.apply(key, v) }
                if !initial {
                    dirty.formUnion(key.affectsLayout ? .paintLayout : .paint)
                    inherited = true
                }
            default:
                if census == nil { census = PointerCensus(of: e) }
                if !initial {
                    dirty.formUnion(key.affectsLayout ? .paintLayout : .paint)
                    parentChange.recordBeforeApplying(key, to: e)
                }
                e.updateStyle { $0.apply(key, v) }
                if !initial { reapplyOverlapping(e, key, after: i) }
            }
            }

    private func reapplyOverlapping(_ e: Element, _ key: PropKey, after index: Int) {
        let overlapping = key.overlapping
        guard !overlapping.isEmpty else { return }
        var slot = -1
        for p in nodes[Int(e.node)].props {
            let value: Value
            switch p.value {
            case .action: continue
            case let .constant(c): value = c
            case .expr, .binding:
                slot += 1
                value = e.values[slot]
                if slot == index { continue }
            }
            if slot >= index, overlapping.contains(p.key) { e.updateStyle { $0.apply(p.key, value) } }
        }
    }

    private func updateProps(_ e: Element, changed: SlotSet, localsChanged: Bool) {
        let plan = propPlan(Int(e.node)).dynamic
        var censusBefore: PointerCensus? = nil
        var dirty = Dirty(rawValue: 0)
        var paint: UInt8 = 0
        var inherited = false
        var parentChange = ParentLayoutChange.none
        var k = 0
        while k < plan.count {
            let d = plan[k]
            let i = k
            k += 1
            let v: Value
            if d.binding {
                guard changed.contains(Int(d.source)) else { continue }
                v = slots[Int(d.source)]
                if d.key == .chartRange { e.updateStyle { $0.chartRangeBinding = d.source } }
                else if d.key == .chartVisible { e.updateStyle { $0.chartVisibleBinding = d.source } }
                else { e.storedStyle.binding = d.source }
            } else {
                let x = d.source
                let ex = exprs[Int(x)]
                guard refreshing || (localsChanged && localAffected(ex, x)) || affected(ex, x, changed) else { continue }
                if localsChanged, let sel = ex.selector, ex.deps.isOnly(sel.slot) { refreshSelectors(e, slot: sel.slot) }
                v = eval(x, e.locals)
            }
            var step = Dirty(rawValue: 0)
            applyProp(e, i, d.key, v, initial: false, dirty: &step, inherited: &inherited, parentChange: &parentChange, census: &censusBefore)
            if step.contains(.paint) { paint |= d.key == .shader ? Element.shaderPaint : d.key == .background ? Element.backgroundPaint : d.key == .text && e.kind == .text ? Element.textPaint : Element.otherPaint }
            dirty.formUnion(step)
        }
        if !dirty.isEmpty {
            mark(e, dirty, parentChange: parentChange, paint: paint == 0 ? Element.otherPaint : paint)
            if inherited && !e.children.isEmpty {
                e.forEachDescendant { d in
                    if d.kind == .text || d.kind == .image || d.kind == .textField || d.kind == .segments || d.kind == .svg || d.kind == .glassWave { mark(d, [.paint, .layout]) }
                }
            }
        }
        if let censusBefore { countPointerCensus(from: censusBefore, to: PointerCensus(of: e)) }
    }

    private func evaluateProps(_ e: Element, node: Node, changed: SlotSet?, localsChanged: Bool = false) {
        #if DEBUG || LOOM_DIAGNOSTICS
        let before = stats.evaluations
        defer {
            if let trace = diagnostics?.onEvaluation, stats.evaluations > before {
                trace(LoomDiagnostics.label(e), stats.evaluations - before)
            }
        }
        #endif
        let initial = changed == nil
        let changed = changed ?? SlotSet()
        var censusBefore: PointerCensus? = initial ? [] : nil
        var i = -1
        var slot = -1
        if initial && !node.props.isEmpty {
            let plan = initialPropPlan(Int(e.node))
            if !plan.dynamic.isEmpty { e.values = [Value](repeating: .null, count: plan.dynamic.count) }
            e.deps = plan.deps
            e.usesLocals = plan.usesLocals
            e.mayPaint = plan.mayPaint
            for selector in plan.selectors {
                register(e, slot: selector.slot, key: selector.key.value(slots, e.locals))
            }
            if plan.staticStyle != nil {
                i = shareStaticStyle(e, plan)
                if case let .expr(x) = node.props[0].value {
                    let text = eval(x, e.locals)
                    slot = 0
                    e.setValue(slot, text)
                    e.storedStyle.text = text.text
                }
            }
        }
        var dirty = Dirty(rawValue: 0)
        var inherited = false
        var parentChange = ParentLayoutChange.none
        let props = node.props
        var registeredGeometry = false
        while i + 1 < props.count {
            i += 1
            let p = props[i]
            let v: Value
            switch p.value {
            case let .action(a):
                if initial {
                    switch p.key {
                    case .onChange: e.updateStyle { $0.onChange = a }
                    case .onMenu: e.updateStyle { $0.onMenu = a }
                    case .onLink: e.updateStyle { $0.onLink = a }
                    case .onTextAction: e.updateStyle { $0.onTextAction = a }
                    case .onDrag: e.updateStyle { $0.onDrag = a }
                    case .onMove: e.updateStyle { $0.onMove = a }
                    case .onReveal: e.updateStyle { $0.onReveal = a }
                    case .onLongPress: e.updateStyle { $0.onLongPress = a }
                    case .onSwipe: e.updateStyle { $0.onSwipe = a }
                    case .onRemove: e.updateStyle { $0.onRemove = a }
                    case .onFocus: e.updateStyle { $0.onFocus = a }
                    case .onHover:
                        e.updateStyle { $0.onHover = a }
                        hoverHandlers = true
                    case .onScrub:
                        e.updateStyle { $0.onScrub = a }
                        scrubHandlers = true
                    case .onPage: e.updateStyle { $0.onPage = a }
                    case .onDrop:
                        e.updateStyle { $0.onDrop = a }
                        dropTargets = true
                    case .onDropHover:
                        e.updateStyle { $0.onDropHover = a }
                        dropTargets = true
                    case .onAccessibilityAction: e.updateStyle { $0.onAccessibilityAction = a }
                    case .onAccessibilityPress: e.updateStyle { $0.onAccessibilityPress = a }
                    case .onAccessibilityAdjust: e.updateStyle { $0.onAccessibilityAdjust = a }
                    case .onDoubleTap: e.updateStyle { $0.onDoubleTap = a }
                    case .onMagnify:
                        e.updateStyle { $0.onMagnify = a }
                        pinchHandlers = true
                    case .onRotate:
                        e.updateStyle { $0.onRotate = a }
                        pinchHandlers = true
                    case .onPress:
                        e.updateStyle { $0.onPress = a }
                        pressHandlers = true
                    case .onScroll:
                        e.updateStyle { $0.onScroll = a }
                        scrollHandlers = true
                    case .onLook:
                        e.updateStyle { $0.onLook = a }
                        lookHandlers = true
                    case .onZoom: e.updateStyle { $0.onZoom = a }
                    case .onZoomOut: e.updateStyle { $0.onZoomOut = a }
                    case .onAppear: e.updateStyle { $0.onAppear = a }
                    case .onFlight: e.updateStyle { $0.onFlight = a }
                    case .onDisappear: e.updateStyle { $0.onDisappear = a }
                    case .onChangeOf: break
                    default: e.storedStyle.onTap = a
                    }
                }
                continue
            case let .constant(c):
                guard initial else { continue }
                v = c
            case let .expr(x):
                slot += 1
                if p.key == .rowHeight { continue }
                let ex = exprs[Int(x)]
                guard initial || refreshing || (localsChanged && localAffected(ex, x)) || affected(ex, x, changed) else { continue }
                if !initial, localsChanged, let sel = ex.selector, ex.deps.isOnly(sel.slot) { refreshSelectors(e, slot: sel.slot) }
                v = eval(x, e.locals)
            case let .binding(s):
                slot += 1
                guard initial || changed.contains(Int(s)) else { continue }
                v = slots[Int(s)]
                if p.key == .chartRange { e.updateStyle { $0.chartRangeBinding = s } }
                else if p.key == .chartVisible { e.updateStyle { $0.chartVisibleBinding = s } }
                else { e.storedStyle.binding = s }
            }
            if case .constant = p.value {} else {
                if !initial && e.values[slot] == v { continue }
                if !initial, p.key == .changeOf { noteValueChange(e, dynamicIndex: slot, old: e.values[slot], new: v) }
                if !e.values.isEmpty { e.setValue(slot, v) }
            }
            switch p.key {
            case .loadMore:
                updateLoadMore(e, v)
                if !initial { dirty.formUnion(.paint) }
            case .scrollBinding, .geometryBinding:
                e.updateStyle { $0.apply(p.key, v) }
                if initial && !registeredGeometry {
                    geometryTargets.append(LoomGeometryTarget(e))
                    registeredGeometry = true
                }
            case .tooltip:
                updateTooltip(e, v)
                if !initial { dirty.formUnion(.paint) }
            case .busy:
                if v.isTruthy != e.storedStyle.busy {
                    e.updateStyle { $0.apply(p.key, v) }
                    busyGeneration &+= 1
                    if v.isTruthy { hasBeenBusy = true }
                    if !initial { dirty.formUnion(.paint) }
                }
            case .condition, .items, .key, .rowHeight, .changeOf, .onChangeOf:
                continue
            case .binding:
                e.updateStyle { $0.apply(.value, v) }
                if e.kind == .textField || e.kind == .text {
                    e.updateStyle { $0.apply(.text, v) }
                    dirty.formUnion(.paintLayout)
                } else if e.kind.isFieldInput {
                    e.updateStyle { $0.apply(.text, v) }
                    dirty.formUnion(.paint)
                } else {
                    dirty.formUnion(hasPagers && e.isPager ? .paintLayout : .paint)
                }
            case .value where hasPagers && e.isPager:
                e.updateStyle { $0.apply(.value, v) }
                if !initial { dirty.formUnion(.paintLayout) }
            case .svg:
                let index = v.asInt ?? -1
                e.updateStyle { $0.vector = index >= 0 && index < document.vectors.count ? document.vectors[index] : nil }
                dirty.formUnion(.paintLayout)
            case .opacity:
                e.updateStyle { $0.apply(p.key, v) }
                if !initial { dirty.formUnion(.opacity) }
            case .value where e.kind == .image:
                e.updateStyle { $0.apply(p.key, v) }
                if !initial { dirty.formUnion(e.storedStyle.checkmark.isEmpty ? .paint : .transform) }
            case .value where e.kind == .slider && e.storedStyle.linear != .null:
                e.updateStyle { $0.apply(p.key, v) }
                if !initial { dirty.formUnion(.transform) }
            case .linear where e.kind == .slider && e.storedStyle.linear != .null && v != .null:
                e.updateStyle { $0.apply(p.key, v) }
                if !initial { dirty.formUnion(.transform) }
            case .playback where e.kind == .slider && e.storedStyle.linear != .null:
                e.updateStyle { $0.apply(p.key, v) }
                if !initial { dirty.formUnion(.transform) }
            case .cube:
                e.updateStyle { $0.apply(p.key, v) }
                if !initial { dirty.formUnion(.transform) }
            case .scale, .scaleX, .scaleY, .rotation, .offsetX, .offsetY:
                e.updateStyle { $0.apply(p.key, v) }
                if !initial { dirty.formUnion(p.key.affectsLayout ? .paintLayout : .transform) }
            case .font, .fontSize, .fontWeight, .monospaced, .fontDesign, .fontFeatures, .lineHeight, .lineHeightPoints, .foreground:
                e.updateStyle { $0.apply(p.key, v) }
                if !initial {
                    dirty.formUnion(p.key.affectsLayout ? .paintLayout : .paint)
                    inherited = true
                }
            default:
                if censusBefore == nil { censusBefore = PointerCensus(of: e) }
                if !initial {
                    dirty.formUnion(p.key.affectsLayout ? .paintLayout : .paint)
                    parentChange.recordBeforeApplying(p.key, to: e)
                }
                e.updateStyle { $0.apply(p.key, v) }
                if !initial { reapplyOverlapping(e, p.key, after: slot) }
            }
        }
        if !initial && !dirty.isEmpty {
            mark(e, dirty, parentChange: parentChange)
            if inherited && !e.children.isEmpty {
                e.forEachDescendant { d in
                    if d.kind == .text || d.kind == .image || d.kind == .textField || d.kind == .segments || d.kind == .svg || d.kind == .glassWave { mark(d, [.paint, .layout]) }
                }
            }
        }
        if let censusBefore { countPointerCensus(from: censusBefore, to: PointerCensus(of: e)) }
    }

    @discardableResult
    private func evaluateBind(_ e: Element, node: Node, outer: LocalScope?, changed: SlotSet?, localsChanged: Bool) -> Bool {
        #if DEBUG || LOOM_DIAGNOSTICS
        let before = stats.evaluations
        defer {
            if let trace = diagnostics?.onEvaluation, stats.evaluations > before {
                trace(LoomDiagnostics.label(e), stats.evaluations - before)
            }
        }
        #endif
        let initial = changed == nil
        let base = Int(node.locals)
        let scope = e.scope
        if initial || localsChanged { scope.copyPrefix(from: outer ?? scope, count: base) }
        if initial {
            e.values = [Value](repeating: .null, count: node.props.count)
            let plan = propPlan(Int(e.node))
            e.deps = plan.deps
            e.usesLocals = plan.usesLocals
        }
        var rebound = false
        var redo = localsChanged
        for (i, p) in node.props.enumerated() {
            var v = e.values[i]
            switch p.value {
            case let .constant(c): v = c
            case let .expr(x):
                let ex = exprs[Int(x)]
                if initial || refreshing || (redo && localAffected(ex, x)) || changed.map({ affected(ex, x, $0) }) ?? true {
                    scope.setCount(base + i)
                    v = eval(x, scope)
                }
            default: break
            }
            if !initial && v != e.values[i] {
                rebound = true
                redo = true
                if localPatchLocal >= 0 { notePatchedLocal(base + i, old: e.values[i], new: v) }
            }
            e.setValue(i, v)
            scope.set(base + i, v)
        }
        scope.setCount(base + node.props.count)
        return rebound
    }

    private func notePendingChanged(_ e: Element) {
        var list: [Element] = []
        swap(&list, &pending.changed)
        list.append(e)
        swap(&list, &pending.changed)
    }

    private func notePendingRemoved(_ e: Element) {
        var list: [Element] = []
        swap(&list, &pending.removed)
        list.append(e)
        swap(&list, &pending.removed)
    }

    private func notePendingMove(_ move: LoomLazyRowMove) {
        var list: [LoomLazyRowMove] = []
        swap(&list, &pending.lazyRowMoves)
        list.append(move)
        swap(&list, &pending.lazyRowMoves)
    }

    private func selectorKey(_ value: Value) -> Value {
        guard case let .double(number) = value, let integer = Int(exactly: number) else { return value }
        return .int(integer)
    }

    private func register(_ e: Element, slot: Int, key value: Value) {
        if case let .double(number) = value, number.isNaN { return }
        let key = selectorKey(value)
        var keys: [(slot: Int, key: Value)] = []
        swap(&keys, &e.selectorKeys)
        keys.append((slot, key))
        swap(&keys, &e.selectorKeys)
        selectorCount += 1
        selectors[slot, default: [:]][key, default: [:]][ObjectIdentifier(e)] = SelectorView(element: e, position: selectorCount)
        if selectorSeen[slot] == nil { selectorSeen[slot] = selectorKey(slots[slot]) }
    }

    private func removeSelector(_ e: Element, from bucket: inout [ObjectIdentifier: SelectorView]?) {
        bucket?[ObjectIdentifier(e)] = nil
        if bucket?.isEmpty == true { bucket = nil }
    }

    private func unregister(_ e: Element, slot: Int) {
        var keys: [(slot: Int, key: Value)] = []
        swap(&keys, &e.selectorKeys)
        keys.removeAll { k in
            guard k.slot == slot else { return false }
            removeSelector(e, from: &selectors[slot, default: [:]][k.key])
            return true
        }
        swap(&keys, &e.selectorKeys)
    }

    private func refreshSelectors(_ e: Element, slot: Int) {
        unregister(e, slot: slot)
        for selector in propPlan(Int(e.node)).selectors where selector.slot == slot {
            register(e, slot: slot, key: selector.key.value(slots, e.locals))
        }
    }

    private func unregisterSubtree(_ e: Element) -> Int {
        if realizedTooltipCount > 0 && !e.storedStyle.tooltip.isEmpty { realizedTooltipCount -= 1 }
        countPointerCensus(from: PointerCensus(of: e), to: [])
        if !e.selectorKeys.isEmpty {
            var keys: [(slot: Int, key: Value)] = []
            swap(&keys, &e.selectorKeys)
            for k in keys { removeSelector(e, from: &selectors[k.slot, default: [:]][k.key]) }
        }
        if e.kind == .forEach {
            if let binding = forEachBinding(e.node) { boundLists[binding.target]?[ObjectIdentifier(e)] = nil }
            if !listProjections.isEmpty { _ = takeProjection(ObjectIdentifier(e)) }
            if e.isLazy {
                retireLazyList(e)
                if let i = lazyLists.firstIndex(where: { $0 === e }) { editLazyLists { _ = $0.remove(at: i) } }
            }
        }
        lazyRowResources?.unregister(e)
        var count = 1
        Element.withEach(e.children) { count += unregisterSubtree($0) }
        return count
    }

    private func runSelectors(_ changed: SlotSet) {
        for slot in changed.slots {
            guard let index = selectors[slot] else { continue }
            let old = selectorSeen[slot] ?? .null
            let new = selectorKey(slots[slot])
            selectorSeen[slot] = new
            var hit: [Element] = []
            for key in old == new ? [new] : [old, new] {
                if let bucket = index[key] { hit += bucket.values.sorted { $0.position < $1.position }.map(\.element) }
            }
            for e in hit where e.selectorKeys.contains(where: { $0.slot == slot }) {
                update(e, changed: SlotSet(slot), localsChanged: false, force: true)
            }
        }
    }

    private func structuralValue(_ e: Element, _ node: Node, _ key: PropKey) -> Value {
        var slot = 0
        for p in node.props {
            switch p.value {
            case let .constant(c):
                if p.key == key { return c }
            case .expr, .binding:
                if p.key == key { return slot < e.values.count ? e.values[slot] : .null }
                slot += 1
            case .action:
                if p.key == key { return .null }
            }
        }
        return .null
    }

    private func recomputeUp(_ e: Element) {
        if trust < .app, exceeded != nil || meterExpired {
            if exceeded == nil { exceeded = "evaluation ran longer than \(LoomRuntimeLimits.evaluationSeconds) s" }
            return
        }
        var p: Element? = e
        while let x = p {
            let before = x.subtreeDeps
            let beforeLocals = x.subtreeUsesLocals
            if x === e || x.kind != .forEach || !recomputeFromEdgeRows(x) {
                recomputeSubtree(x)
            }
            if x !== e && before == x.subtreeDeps && beforeLocals == x.subtreeUsesLocals { break }
            p = x.parent
        }
    }

    private var lastRowInputs: (node: Int32, deps: SlotSet, usesLocals: Bool)?

    private func rowInputs(_ id: Int32) -> (deps: SlotSet, usesLocals: Bool)? {
        if let last = lastRowInputs, last.node == id { return (last.deps, last.usesLocals) }
        var deps = SlotSet()
        var usesLocals = false
        var remaining = 32
        func collect(_ child: Int32) -> Bool {
            let index = Int(child)
            guard remaining > 0, nodes.indices.contains(index) else { return false }
            remaining -= 1
            let node = nodes[index]
            guard node.kind != .forEach else { return false }
            if !node.props.isEmpty {
                guard propPlans.indices.contains(index), let plan = propPlans[index] else { return false }
                deps.formUnion(plan.deps)
                usesLocals = usesLocals || plan.usesLocals
            }
            return node.children.allSatisfy(collect)
        }
        guard nodes[Int(id)].children.allSatisfy(collect) else { return nil }
        lastRowInputs = (id, deps, usesLocals)
        return (deps, usesLocals)
    }

    private func recomputeFromEdgeRows(_ list: Element) -> Bool {
        guard list.children.count >= 32, let first = list.children.first, let last = list.children.last,
              let inputs = rowInputs(list.node) else { return false }
        let usesLocals = list.usesLocals || first.subtreeUsesLocals || last.subtreeUsesLocals
        guard usesLocals || !inputs.usesLocals else { return false }
        var deps = list.deps
        deps.formUnion(first.subtreeDeps)
        deps.formUnion(last.subtreeDeps)
        var possible = deps
        possible.formUnion(inputs.deps)
        guard possible == deps else { return false }
        list.subtreeDeps = deps
        list.subtreeUsesLocals = usesLocals
        return true
    }

    private func addDepsUp(_ e: Element, from child: Element) {
        if trust < .app, exceeded != nil || meterExpired {
            if exceeded == nil { exceeded = "evaluation ran longer than \(LoomRuntimeLimits.evaluationSeconds) s" }
            return
        }
        let d = child.subtreeDeps, u = child.subtreeUsesLocals
        var p: Element? = e
        while let x = p {
            let before = x.subtreeDeps
            let beforeLocals = x.subtreeUsesLocals
            var merged = SlotSet()
            swap(&merged, &x.subtreeDeps)
            merged.formUnion(d)
            swap(&merged, &x.subtreeDeps)
            x.subtreeUsesLocals = beforeLocals || u
            if x !== e && before == x.subtreeDeps && beforeLocals == x.subtreeUsesLocals { break }
            p = x.parent
        }
    }

    private func recomputeSubtree(_ e: Element) {
        var d = e.deps
        var u = e.usesLocals
        Element.withEach(e.children) { c in
            d.formUnion(c.subtreeDeps)
            u = u || c.subtreeUsesLocals
        }
        e.subtreeDeps = d
        e.subtreeUsesLocals = u
    }

    private func remove(_ e: Element) {
        _ = removeCounting(e)
    }

    private func removeCounting(_ e: Element) -> Int {
        let count = unregisterSubtree(e)
        liveElements -= count
        if let resources = lazyRowResources {
            resources.removed(e)
            if !resources.isActive { lazyRowResources = nil }
        }
        e.parent = nil
        notePendingRemoved(e)
        return count
    }

    private func update(_ e: Element, changed: SlotSet, localsChanged: Bool, force: Bool = false) {
        guard refreshing || force || localsChanged || e.subtreeDeps.intersects(changed) else { return }
        updateElement(e, changed: changed, localsChanged: localsChanged, force: force)
    }

    private func updateElement(_ e: Element, changed: SlotSet, localsChanged: Bool, force: Bool) {
        let own = refreshing || force || e.deps.intersects(changed) || (localsChanged && e.usesLocals)
        if e.kind == .bind {
            let savedWhole = localPatchWhole
            let savedRecords = localPatchRecords
            let fresh = localPatchLocal < 0 && own && !localsChanged && !refreshing && !force
            if fresh {
                localPatchLocal = LoomRuntime.bindLocalsPatch
                localPatchWhole = SlotSet()
            }
            let rebound = (own || localsChanged) && evaluateBind(e, node: nodes[Int(e.node)], outer: e.parent?.scope, changed: changed, localsChanged: localsChanged)
            let childLocals = localsChanged || rebound
            Element.withEach(e.children) { c in
                update(c, changed: changed, localsChanged: childLocals)
            }
            localPatchWhole = savedWhole
            localPatchRecords = savedRecords
            if fresh { localPatchLocal = -1 }
            return
        }
        let binding = hasFlushListOps && e.kind == .forEach ? forEachBinding(e.node) : nil
        let batch = binding.flatMap { flushListOps[$0.target] }
        let reconciliation = batch?.reconciliation(of: e)
        let applied = reconciliation?.applied ?? 0
        var reflectedItems: [Value]?
        if let binding, let batch, applied < batch.ops.count {
            updateForEachExtraProps(e, changed: changed, localsChanged: localsChanged)
            let node = nodes[Int(e.node)]
            if e.isLazyGrid { e.captureGridAnchor(editing: true) }
            let handled = e.isLazy
                ? applied == 0 && applyLazyOps(e, node: node, target: binding.target, batch: batch, changed: changed, localsChanged: localsChanged)
                : applied == 0 && applyEagerOps(e, node: node, target: binding.target, batch: batch, changed: changed, localsChanged: localsChanged)
            if handled { return }
            e.displayOrder = nil
            let savedLocal = localPatchLocal
            localPatchLocal = -1
            let updatedItems = applied > 0 ? batch.activeItems : nil
            reconcile(e, node: node, changed: changed, localsChanged: localsChanged, updatedItems: updatedItems)
            localPatchLocal = savedLocal
            recomputeUp(e)
            return
        } else if let batch, let items = reconciliation?.items ?? batch.activeItems {
            reflectedItems = itemsInDisplayOrder(e, items)
            if own { updateForEachExtraProps(e, changed: changed, localsChanged: localsChanged) }
        }
        var itemsChanged = false
        var previousItems: [Value]? = nil
        var precomputedEdit: LazyEdit? = nil
        var wholeList = false
        if own && e.kind != .forEach && (e.kind != .group || nodes[Int(e.node)].kind == .group) {
            updateProps(e, changed: changed, localsChanged: localsChanged)
        } else if own && e.kind == .forEach && reflectedItems == nil {
            let node = nodes[Int(e.node)]
            let before = structuralValue(e, node, .items)
            if (hasFlushListOps || !listProjections.isEmpty),
               let projected = projectedList(e, before: before, changed: changed, localsChanged: localsChanged) {
                updateForEachExtraProps(e, changed: changed, localsChanged: localsChanged)
                e.setValue(projected.index, projected.value)
            } else {
                evaluateProps(e, node: node, changed: changed, localsChanged: localsChanged)
            }
            do {
                let after = structuralValue(e, node, .items)
                if LazyEdit.identical(before, after) {
                    itemsChanged = false
                } else if case let .list(old) = before, case let .list(new) = after {
                    if LazyEdit.sameListStorage(old, new) {
                        itemsChanged = false
                    } else if e.isLazy, e.offsetsValid, e.displayOrder == nil, !old.isEmpty, !new.isEmpty, e.rowCount == old.count {
                        let edit = LazyEdit.find(old, new)
                        if edit.oldEnd == edit.start && edit.newEnd == edit.start {
                            itemsChanged = false
                        } else {
                            itemsChanged = true
                            previousItems = old
                            if (edit.oldEnd - edit.start) * 2 <= old.count && (edit.newEnd - edit.start) * 2 <= new.count {
                                precomputedEdit = edit
                            } else {
                                wholeList = true
                            }
                        }
                    } else {
                        itemsChanged = old != new
                        if itemsChanged { previousItems = old }
                    }
                } else {
                    itemsChanged = after != before
                    if itemsChanged, case let .list(l) = before { previousItems = l }
                }
            }
        }
        switch e.kind {
        case .conditional where own:
            let node = nodes[Int(e.node)]
            let cond = structuralValue(e, node, .condition).isTruthy
            if e.key != .bool(cond) {
                if document.hasAppearanceHandlers, e.children.contains(where: handlesAppearance) { e.keepRowScopes() }
                for c in e.children { remove(c) }
                let savedLocal = localPatchLocal
                localPatchLocal = -1
                buildChildren(e, node: node)
                localPatchLocal = savedLocal
                mark(e, .children)
                recomputeUp(e)
                return
            }
        case .forEach where itemsChanged:
            if e.isLazyGrid { e.captureGridAnchor(editing: true) }
            let node = nodes[Int(e.node)]
            let ordered = e.displayOrder == nil
            e.displayOrder = nil
            let savedLocal = localPatchLocal
            localPatchLocal = -1
            reconcile(e, node: node, changed: changed, localsChanged: localsChanged, previous: ordered && !wholeList ? previousItems : nil, edit: ordered ? precomputedEdit : nil)
            localPatchLocal = savedLocal
            refreshRowHeights(e, node: node, changed: changed, localsChanged: localsChanged)
            recomputeUp(e)
            if let old = previousItems, old.count >= LazyEdit.discardMinimum { LazyEdit.discard(old) }
            return
        case .forEach where e.isLazy:
            let node = nodes[Int(e.node)]
            if own { refreshRowHeights(e, node: node, changed: changed, localsChanged: localsChanged, items: reflectedItems) }
            if e.sectionRows != nil && (refreshing || localsChanged || stickyInputsChanged(e, node: node, changed: changed)) {
                updateSticky(e, from: 0) { refreshSticky(e, node: node, items: reflectedItems ?? forEachItems(e, node: node)) }
            }
        default:
            break
        }
        if force || e.children.isEmpty { return }
        let rows = e.kind == .forEach
        if !localsChanged && !refreshing {
            Element.withEach(e.children) { c in
                if c.subtreeDeps.intersects(changed) {
                    let before = stats.evaluations
                    updateElement(c, changed: changed, localsChanged: false, force: false)
                    if rows && stats.evaluations != before { stats.rowUpdates += 1 }
                }
            }
            return
        }
        let outerCount = localsChanged && rows ? Int(nodes[Int(e.node)].locals) : -1
        if outerCount >= 0 && !refreshing && (localPatchLocal < 0 || localPatchLocal == LoomRuntime.bindLocalsPatch) {
            updateRowsForOuterLocals(e, base: outerCount, changed: changed)
            return
        }
        Element.withEach(e.children) { c in
            if outerCount >= 0 && c.kind == .group { c.scope.copyPrefix(from: e.scope, count: outerCount) }
            let before = stats.evaluations
            updateElement(c, changed: changed, localsChanged: localsChanged, force: false)
            if rows && stats.evaluations != before { stats.rowUpdates += 1 }
        }
    }

    private func takeProjection(_ id: ObjectIdentifier) -> ListProjection? {
        var all: [ObjectIdentifier: ListProjection] = [:]
        swap(&all, &listProjections)
        let taken = all.removeValue(forKey: id)
        swap(&all, &listProjections)
        return taken
    }

    private func projectedList(_ element: Element, before: Value, changed: SlotSet, localsChanged: Bool) -> (index: Int, value: Value)? {
        let id = ObjectIdentifier(element)
        var projection = takeProjection(id)
        guard trust == .app, hasFlushListOps, !refreshing, !localsChanged,
              let prop = propPlan(Int(element.node)).dynamic.enumerated().first(where: { $0.element.key == .items && !$0.element.binding }) else { return nil }
        let expression = exprs[Int(prop.element.source)]
        let code = expression.code
        guard (code.count == 2 || code.count == 3), case let .slot(slot) = code[0],
              case let .each(operation, bodyIndex, base)? = code.last, operation == .filter || operation == .sortBy else { return nil }

        var source = slots[Int(slot)]
        var field: String?
        if code.count == 3 {
            guard case let .field(site) = code[1], case let .record(record) = source else { return nil }
            source = site.read(record)
            field = site.name
        }
        let target = ListTarget(slot: Int(slot), field: field)
        guard let batch = flushListOps[target], case let .list(items) = source else { return nil }

        let body = exprs[Int(bodyIndex)]
        guard body.code.allSatisfy({ instruction in
            switch instruction {
            case let .local(local): return local == Int32(base)
            case .slot, .push, .field, .unary, .binary, .jump, .jumpIfFalse, .shortCircuit: return true
            default: return false
            }
        }) else { return nil }
        var locals = [Value](repeating: .null, count: Int(base) + 2)
        func evaluate(_ item: Value) -> (Value, Int)? {
            locals[Int(base)] = item
            var steps = 0
            let value = VM.eval(body, slots: slots, locals: locals, env: nil, work: &steps)
            work += steps
            stats.evaluations += 1
            guard steps <= VM.stepLimit else { return nil }
            return (value, steps + 1 + VM.cost(value))
        }

        let result: [Value]
        if projection != nil, !affected(body, bodyIndex, changed), case let .list(previous) = before,
           let applied = projection?.apply(batch, to: previous, source: items, evaluate: evaluate), projection?.sourceCount == items.count {
            result = applied
        } else {
            projection = ListProjection(operation: operation, source: items, overhead: code.count, evaluate: evaluate)
            guard let projection else { return nil }
            result = projection.items(in: items)
        }
        var all: [ObjectIdentifier: ListProjection] = [:]
        swap(&all, &listProjections)
        all[id] = projection
        swap(&all, &listProjections)
        return (prop.offset, .list(result))
    }

    private func updateForEachExtraProps(_ e: Element, changed: SlotSet, localsChanged: Bool) {
        let plan = propPlan(Int(e.node)).dynamic
        var censusBefore: PointerCensus? = nil
        var dirty = Dirty(rawValue: 0)
        var inherited = false
        var parentChange = ParentLayoutChange.none
        var k = 0
        while k < plan.count {
            let d = plan[k]
            let i = k
            k += 1
            if d.key == .items || d.key == .key || d.key == .rowHeight { continue }
            let v: Value
            if d.binding {
                guard changed.contains(Int(d.source)) else { continue }
                v = slots[Int(d.source)]
                if d.key == .chartRange { e.updateStyle { $0.chartRangeBinding = d.source } }
                else if d.key == .chartVisible { e.updateStyle { $0.chartVisibleBinding = d.source } }
                else { e.storedStyle.binding = d.source }
            } else {
                let x = d.source
                let ex = exprs[Int(x)]
                guard refreshing || (localsChanged && localAffected(ex, x)) || affected(ex, x, changed) else { continue }
                v = eval(x, e.locals)
            }
            applyProp(e, i, d.key, v, initial: false, dirty: &dirty, inherited: &inherited, parentChange: &parentChange, census: &censusBefore)
        }
        if !dirty.isEmpty {
            mark(e, dirty, parentChange: parentChange)
        }
        if let censusBefore { countPointerCensus(from: censusBefore, to: PointerCensus(of: e)) }
    }

    private func updateRowWithPatch(_ row: Element, itemSlot: Int, fields: [String]?, changed: SlotSet) {
        let savedLocal = localPatchLocal
        let savedFields = localPatchFields
        let savedWhole = localPatchWhole
        let savedRecords = localPatchRecords
        localPatchRecords = []
        if let fields {
            localPatchLocal = itemSlot
            localPatchFields = fields
            localPatchWhole = SlotSet()
        } else {
            localPatchLocal = -1
        }
        let before = stats.evaluations
        Element.withEach(row.children) { c in
            update(c, changed: changed, localsChanged: true)
        }
        localPatchLocal = savedLocal
        localPatchFields = savedFields
        localPatchWhole = savedWhole
        localPatchRecords = savedRecords
        if stats.evaluations != before { stats.rowUpdates += 1 }
        recomputeSubtree(row)
    }

    private struct RowTemplate {
        var reads = SlotSet()
        var scoped = false
    }

    private var rowTemplates: [Int32: RowTemplate] = [:]
    private static let outerLocalsPatch = Int.max
    private static let bindLocalsPatch = Int.max - 1

    private func rowTemplate(_ id: Int32, _ node: Node) -> RowTemplate {
        if let template = rowTemplates[id] { return template }
        var template = RowTemplate()
        let limit = Int32(node.locals) + 2
        func scan(_ x: Int32, depth: Int) {
            guard x >= 0, Int(x) < exprs.count, depth < 16 else {
                for local in 0..<Int(limit) { template.reads.insert(local) }
                return
            }
            for instruction in exprs[Int(x)].code {
                switch instruction {
                case let .local(local), let .localField(local, _), let .localIndex(local, _):
                    if local >= 0 && local < limit { template.reads.insert(Int(local)) }
                case let .each(_, body, _):
                    scan(body, depth: depth + 1)
                default:
                    break
                }
            }
        }
        func visit(_ id: Int32) {
            let child = nodes[Int(id)]
            if child.kind == .bind || child.kind == .forEach { template.scoped = true }
            for prop in child.props {
                if case let .expr(x) = prop.value { scan(x, depth: 0) }
            }
            for grandchild in child.children { visit(grandchild) }
        }
        for child in node.children { visit(child) }
        rowTemplates[id] = template
        return template
    }

    private struct OuterLocalChanges {
        private let outer: [Value]
        private var seen: [Value]
        private var known: [Bool]
        private var differs: [Bool]

        init<C: Collection>(_ values: C) where C.Element == Value {
            outer = Array(values)
            seen = [Value](repeating: .null, count: outer.count)
            known = [Bool](repeating: false, count: outer.count)
            differs = known
        }

        mutating func apply(to scope: LocalScope) -> SlotSet {
            var touched = SlotSet()
            let count = Swift.min(outer.count, scope.count)
            var k = 0
            while k < count {
                let old = scope[k]
                if !LazyEdit.identical(old, outer[k]) {
                    let changed: Bool
                    if known[k] && LazyEdit.identical(seen[k], old) {
                        changed = differs[k]
                    } else {
                        changed = !LazyEdit.same(old, outer[k])
                        seen[k] = old
                        known[k] = true
                        differs[k] = changed
                    }
                    scope.set(k, outer[k])
                    if changed { touched.insert(k) }
                }
                k += 1
            }
            return touched
        }
    }

    @discardableResult
    private func updateRowLocals(_ row: Element, template: RowTemplate, touched: SlotSet, changed: SlotSet, records: SlotSet = SlotSet()) -> Bool {
        guard touched.intersects(template.reads) else {
            if template.scoped && !touched.isEmpty { relocal(row, row.scope, slots: touched.slots) }
            Element.withEach(row.children) { c in update(c, changed: changed, localsChanged: false) }
            return false
        }
        let savedLocal = localPatchLocal
        let savedFields = localPatchFields
        let savedWhole = localPatchWhole
        let savedRecords = localPatchRecords
        localPatchLocal = LoomRuntime.outerLocalsPatch
        localPatchFields = []
        if records.isEmpty {
            localPatchWhole = touched
            localPatchRecords = []
        } else {
            localPatchWhole = touched.subtracting(records)
        }
        Element.withEach(row.children) { c in update(c, changed: changed, localsChanged: true) }
        localPatchLocal = savedLocal
        localPatchFields = savedFields
        localPatchWhole = savedWhole
        localPatchRecords = savedRecords
        return true
    }

    private func recordLocalsKept(_ scope: LocalScope) -> SlotSet {
        var kept = SlotSet()
        for change in localPatchRecords where change.local < scope.count && LazyEdit.identical(scope[change.local], change.old) {
            kept.insert(change.local)
        }
        return kept
    }

    @discardableResult
    private func updateMatchedRow(_ row: Element, template: RowTemplate, locals: [Value], outer: inout OuterLocalChanges, changed: SlotSet) -> Bool {
        let itemSlot = locals.count - 2
        let scope = row.scope
        guard itemSlot >= 0, scope.count == locals.count, LazyEdit.same(scope[itemSlot], locals[itemSlot]) else {
            let rowChanged = scope.adopt(locals)
            Element.withEach(row.children) { c in update(c, changed: changed, localsChanged: rowChanged) }
            return rowChanged
        }
        var touched = outer.apply(to: scope)
        if !LazyEdit.identical(scope[itemSlot], locals[itemSlot]) { scope.set(itemSlot, locals[itemSlot]) }
        if scope[itemSlot + 1] != locals[itemSlot + 1] {
            scope.set(itemSlot + 1, locals[itemSlot + 1])
            touched.insert(itemSlot + 1)
        }
        return updateRowLocals(row, template: template, touched: touched, changed: changed)
    }

    private func updateRowsForOuterLocals(_ e: Element, base: Int, changed: SlotSet) {
        let node = nodes[Int(e.node)]
        var outer = OuterLocalChanges(rowLocals(e, node: node, item: .null, index: 0).prefix(base))
        let template = rowTemplate(e.node, node)
        Element.withEach(e.children) { row in
            let before = stats.evaluations
            if row.kind == .group, row.scope !== e.scope, row.scope.count >= base + 2 {
                let records = localPatchRecords.isEmpty ? SlotSet() : recordLocalsKept(row.scope)
                updateRowLocals(row, template: template, touched: outer.apply(to: row.scope), changed: changed, records: records)
            } else {
                if row.kind == .group { row.scope.copyPrefix(from: e.scope, count: base) }
                updateElement(row, changed: changed, localsChanged: true, force: false)
            }
            if stats.evaluations != before { stats.rowUpdates += 1 }
        }
    }

    private func applyLazyOps(_ e: Element, node: Node, target: ListTarget, batch: PendingListOpBatch, changed: SlotSet, localsChanged: Bool) -> Bool {
        guard e.isLazy, e.offsetsValid, e.displayOrder == nil, !localsChanged, !refreshing, !rowKeyNeedsEval(node),
              !batch.rekeyedLists.contains(ObjectIdentifier(e)) else { return false }
        let oldCount = batch.oldCount
        guard oldCount > 0, case let .list(items) = structuralValue(e, node, .items), !items.isEmpty else { return false }
        let st = e.lazyState
        guard st.lazyRows?.count == oldCount, st.rowHeights.count == oldCount, st.rowOffsets.count == oldCount else { return false }
        if batch.structural && batch.ops.count * 2 > oldCount && batch.ops.count > 64 { return false }

        let base = Int(node.locals)
        let itemSlot = base
        let indexSlot = base + 1
        let otherChanged = !changed.isEmpty

        if !batch.structural {
            applyStickyOps(e, node: node, items: items, batch: batch, changed: changed)
            let estimate = e.estimatedRowHeight > 0 ? e.estimatedRowHeight : 44
            if batch.ops.count == 1, case let .update(idx, item, fields) = batch.ops[0], idx >= 0, idx < oldCount {
                var touchedId: ObjectIdentifier? = nil
                if let row = st.lazyRows?[idx] {
                    row.scope.set(itemSlot, item)
                    row.key = rowKey(node, scope: row.scope, item: item)
                    updateRowWithPatch(row, itemSlot: itemSlot, fields: fields, changed: changed)
                    if otherChanged { touchedId = ObjectIdentifier(row) }
                } else {
                    let oldH = st.rowHeights[idx]
                    let newH = hintedHeight(e, item)
                    if oldH.bitPattern != newH.bitPattern {
                        let oldEff = LayoutEngine.measured(oldH) ? oldH : estimate
                        let newEff = LayoutEngine.measured(newH) ? newH : estimate
                        st.setRowHeight(idx, newH)
                        if oldEff != newEff {
                            e.reflowFrom = Swift.min(e.reflowFrom, idx)
                            e.reflowThrough = Swift.max(e.reflowThrough, idx)
                            mark(e, .layout)
                        }
                    }
                }
                if otherChanged {
                    Element.withEach(e.children) { row in
                        if ObjectIdentifier(row) != touchedId && row.subtreeDeps.intersects(changed) {
                            let before = stats.evaluations
                            updateElement(row, changed: changed, localsChanged: false, force: false)
                            if stats.evaluations != before { stats.rowUpdates += 1 }
                        }
                    }
                }
                recomputeUp(e)
                return true
            }

            var updatedFields: [ObjectIdentifier: [String]?] = [:]
            var updatedRows: [Element] = []
            for op in batch.ops {
                guard case let .update(idx, item, fields) = op, idx >= 0, idx < oldCount else { continue }
                if let row = st.lazyRows?[idx] {
                    row.scope.set(itemSlot, item)
                    row.key = rowKey(node, scope: row.scope, item: item)
                    let id = ObjectIdentifier(row)
                    if let existing = updatedFields[id] {
                        if var merged = existing, let fields {
                            for f in fields where !merged.contains(f) { merged.append(f) }
                            updatedFields[id] = .some(merged)
                        } else {
                            updatedFields[id] = .some(nil)
                        }
                    } else {
                        updatedFields[id] = .some(fields)
                        updatedRows.append(row)
                    }
                } else {
                    let oldH = st.rowHeights[idx]
                    let newH = hintedHeight(e, item)
                    if oldH.bitPattern != newH.bitPattern {
                        let oldEff = LayoutEngine.measured(oldH) ? oldH : estimate
                        let newEff = LayoutEngine.measured(newH) ? newH : estimate
                        st.setRowHeight(idx, newH)
                        if oldEff != newEff {
                            e.reflowFrom = Swift.min(e.reflowFrom, idx)
                            e.reflowThrough = Swift.max(e.reflowThrough, idx)
                            mark(e, .layout)
                        }
                    }
                }
            }
            for row in updatedRows {
                let fields = updatedFields[ObjectIdentifier(row)] ?? nil
                updateRowWithPatch(row, itemSlot: itemSlot, fields: fields, changed: changed)
            }
            if otherChanged {
                Element.withEach(e.children) { row in
                    if updatedFields[ObjectIdentifier(row)] == nil && row.subtreeDeps.intersects(changed) {
                        let before = stats.evaluations
                        updateElement(row, changed: changed, localsChanged: false, force: false)
                        if stats.evaluations != before { stats.rowUpdates += 1 }
                    }
                }
            }
            recomputeUp(e)
            return true
        }

        let oldSpan = e.realizedSpan
        let oldFirst = oldSpan?.lowerBound ?? Int.max
        let oldLast = oldSpan?.upperBound ?? -1
        let estimate = e.estimatedRowHeight > 0 ? e.estimatedRowHeight : 44

        var rowsOpt: [Element?]? = nil
        swap(&rowsOpt, &st.lazyRows)
        guard var rows = rowsOpt else { return false }
        var heights: [CGFloat] = []
        var offsets: [CGFloat] = []
        swap(&heights, &st.rowHeights)
        swap(&offsets, &st.rowOffsets)

        var dirtyLo = Int.max
        var dirtyHi = -1
        var shiftLo = Int.max
        var shiftHi = -1
        var insertedLo = Int.max
        var insertedHi = -1
        var removedStash: [Value: [(row: Element, height: CGFloat)]] = [:]
        var updatedFields: [ObjectIdentifier: [String]?] = [:]
        var updatedRows: [Element] = []

        func noteRowUpdate(_ row: Element, fields: [String]?) {
            let id = ObjectIdentifier(row)
            if let existing = updatedFields[id] {
                if var merged = existing, let fields {
                    for f in fields where !merged.contains(f) { merged.append(f) }
                    updatedFields[id] = .some(merged)
                } else {
                    updatedFields[id] = .some(nil)
                }
            } else {
                updatedFields[id] = .some(fields)
                updatedRows.append(row)
            }
        }

        let extractor = keyExtractor(for: target)
        func recordRemoval(at idx: Int, row: Element?, height: CGFloat) {
            if let row { removedStash[row.key, default: []].append((row, height)) }
            if dirtyHi >= idx { dirtyHi -= 1 }
            dirtyLo = Swift.min(dirtyLo, idx)
            dirtyHi = Swift.max(dirtyHi, idx - 1)
            shiftLo = Swift.min(shiftLo, idx)
            shiftHi = Int.max
            if insertedLo <= insertedHi {
                if idx < insertedLo { insertedLo -= 1 }
                if idx <= insertedHi { insertedHi -= 1 }
            }
        }

        func recordInsertion(at idx: Int, item: Value) -> (Element?, CGFloat) {
            if dirtyHi >= idx { dirtyHi += 1 }
            dirtyLo = Swift.min(dirtyLo, idx)
            dirtyHi = Swift.max(dirtyHi, idx)
            shiftLo = Swift.min(shiftLo, idx + 1)
            shiftHi = Int.max
            if !removedStash.isEmpty {
                let k = extractor.key(of: item, index: idx, eval: { x, locals in self.eval(x, locals) })
                if var bucket = removedStash[k], !bucket.isEmpty {
                    let match = bucket.removeFirst()
                    if bucket.isEmpty { removedStash.removeValue(forKey: k) } else { removedStash[k] = bucket }
                    match.row.scope.set(itemSlot, item)
                    shiftLo = Swift.min(shiftLo, idx)
                    noteRowUpdate(match.row, fields: nil)
                    if insertedLo <= insertedHi {
                        if idx <= insertedLo { insertedLo += 1 }
                        if idx <= insertedHi { insertedHi += 1 }
                    }
                    return (match.row, match.height)
                }
            }
            if insertedLo <= insertedHi {
                if idx <= insertedLo { insertedLo += 1 }
                if idx <= insertedHi { insertedHi += 1 }
            }
            insertedLo = Swift.min(insertedLo, idx)
            insertedHi = Swift.max(insertedHi, idx)
            return (nil, hintedHeight(e, item))
        }

        var nextOp = 0
        while nextOp < batch.ops.count {
            let op = batch.ops[nextOp]
            nextOp += 1
            switch op {
            case let .remove(idx):
                recordRemoval(at: idx, row: rows[idx], height: heights[idx])
                var gap = idx..<(idx + 1)
                while nextOp < batch.ops.count, case let .remove(next) = batch.ops[nextOp],
                      ListGap.isWorthMoving(from: gap.lowerBound, to: next, count: rows.count - gap.count) {
                    let position = next < gap.lowerBound ? next : next + gap.count
                    recordRemoval(at: next, row: rows[position], height: heights[position])
                    rows.growGap(gap, over: next, placeholder: nil)
                    heights.growGap(gap, over: next, placeholder: 0)
                    offsets.growGap(gap, over: next, placeholder: 0)
                    gap = next..<(next + gap.count + 1)
                    nextOp += 1
                }
                rows.removeSubrange(gap)
                heights.removeSubrange(gap)
                offsets.removeSubrange(gap)
            case let .insert(idx, item):
                let first = recordInsertion(at: idx, item: item)
                guard nextOp < batch.ops.count, case let .insert(next, _) = batch.ops[nextOp],
                      ListGap.isWorthMoving(from: idx + 1, to: next, count: rows.count + 1) else {
                    rows.insert(first.0, at: idx)
                    heights.insert(first.1, at: idx)
                    offsets.insert(0, at: idx)
                    continue
                }
                var addedRows = [first.0], addedHeights = [first.1], indices = [idx], gapStart = idx + 1
                while nextOp < batch.ops.count, case let .insert(next, item) = batch.ops[nextOp],
                      ListGap.isWorthMoving(from: gapStart, to: next, count: rows.count + indices.count) {
                    let (row, height) = recordInsertion(at: next, item: item)
                    addedRows.append(row)
                    addedHeights.append(height)
                    indices.append(next)
                    gapStart = next + 1
                    nextOp += 1
                }
                rows.insert(addedRows, atEach: indices, placeholder: nil)
                heights.insert(addedHeights, atEach: indices, placeholder: 0)
                offsets.insert([CGFloat](repeating: 0, count: indices.count), atEach: indices, placeholder: 0)
            case let .move(from, to, key):
                let r = rows.remove(at: from)
                rows.insert(r, at: to)
                let h = heights.remove(at: from)
                heights.insert(h, at: to)
                let o = offsets.remove(at: from)
                offsets.insert(o, at: to)
                notePendingMove(LoomLazyRowMove(list: e, key: key, row: r, oldOffset: o))
                let lo = Swift.min(from, to)
                let hi = Swift.max(from, to)
                dirtyLo = Swift.min(dirtyLo, lo)
                dirtyHi = Swift.max(dirtyHi, hi)
                shiftLo = Swift.min(shiftLo, lo)
                shiftHi = Swift.max(shiftHi, hi)
                if insertedLo <= insertedHi {
                    if from >= insertedLo && from <= insertedHi {
                        insertedLo = Swift.min(insertedLo, to)
                        insertedHi = Swift.max(insertedHi, to)
                    } else {
                        if from < insertedLo { insertedLo -= 1 }
                        if from <= insertedHi { insertedHi -= 1 }
                        if to <= insertedLo { insertedLo += 1 }
                        if to <= insertedHi { insertedHi += 1 }
                    }
                }
            case let .update(idx, item, fields):
                if let row = rows[idx] {
                    row.scope.set(itemSlot, item)
                    row.key = rowKey(node, scope: row.scope, item: item)
                    noteRowUpdate(row, fields: fields)
                } else {
                    let oldH = heights[idx]
                    let newH = hintedHeight(e, item)
                    if oldH.bitPattern != newH.bitPattern {
                        let oldEff = LayoutEngine.measured(oldH) ? oldH : estimate
                        let newEff = LayoutEngine.measured(newH) ? newH : estimate
                        heights[idx] = newH
                        if oldEff != newEff {
                            dirtyLo = Swift.min(dirtyLo, idx)
                            dirtyHi = Swift.max(dirtyHi, idx)
                        }
                    }
                }
            }
        }

        let newCount = rows.count
        var rowsBack: [Element?]? = rows
        swap(&rowsBack, &st.lazyRows)
        swap(&heights, &st.rowHeights)
        swap(&offsets, &st.rowOffsets)
        st.realizedKnown = false

        if !removedStash.isEmpty {
            var dead = Set<ObjectIdentifier>()
            for bucket in removedStash.values {
                for (row, _) in bucket {
                    dead.insert(ObjectIdentifier(row))
                    remove(row)
                }
            }
            var ci = 0
            var children: [Element] = []
            swap(&children, &e.storedChildren)
            while ci < children.count {
                if dead.contains(ObjectIdentifier(children[ci])) {
                    children.swapAt(ci, children.count - 1)
                    children.removeLast()
                } else {
                    ci += 1
                }
            }
            swap(&children, &e.storedChildren)
        }

        if !e.children.isEmpty && shiftLo <= shiftHi {
            let hi = Swift.min(shiftHi, newCount - 1)
            let smallShift = hi >= shiftLo && hi - shiftLo + 1 <= 4
            let readsIndex = rowsReadIndex(e.node, node)
            let actionsReadIndex = !readsIndex && (smallShift || rowsActionsReadIndex(e.node, node))
            let stepCount = batch.ops.count
            var scanned = 0
            func syncRow(at idx: Int) {
                guard let row = st.lazyRows?[idx] else { return }
                scanned += 1
                guard row.scope[indexSlot] != .int(idx) else { return }
                row.scope.set(indexSlot, .int(idx))
                if readsIndex {
                    noteRowUpdate(row, fields: nil)
                } else if actionsReadIndex {
                    relocal(row, row.scope, count: indexSlot + 1)
                }
            }
            if hi >= shiftLo && hi - shiftLo + 1 <= e.children.count {
                var idx = shiftLo
                while idx <= hi {
                    syncRow(at: idx)
                    idx += 1
                }
            } else {
                let bandLo = Swift.max(0, Swift.min(oldFirst, dirtyLo) - stepCount)
                let bandHi = Swift.min(newCount - 1, Swift.max(oldLast, dirtyHi) + stepCount)
                if bandLo <= bandHi {
                    var idx = bandLo
                    while idx <= bandHi {
                        syncRow(at: idx)
                        idx += 1
                    }
                }
                if scanned < e.children.count {
                    var idx = 0
                    while idx < newCount {
                        if idx < bandLo || idx > bandHi { syncRow(at: idx) }
                        idx += 1
                    }
                }
            }
        }

        for row in updatedRows {
            guard row.parent === e else { continue }
            let fields = updatedFields[ObjectIdentifier(row)] ?? nil
            updateRowWithPatch(row, itemSlot: itemSlot, fields: fields, changed: changed)
        }
        if otherChanged {
            Element.withEach(e.children) { row in
                if updatedFields[ObjectIdentifier(row)] == nil && row.subtreeDeps.intersects(changed) {
                    let before = stats.evaluations
                    updateElement(row, changed: changed, localsChanged: false, force: false)
                    if stats.evaluations != before { stats.rowUpdates += 1 }
                }
            }
        }

        if dirtyLo <= newCount {
            e.requestReflow(from: dirtyLo, through: dirtyHi, countChanged: newCount != oldCount)
        }
        if insertedLo <= insertedHi {
            let span = e.realizedSpan
            let firstMatched = span?.lowerBound ?? Int.max
            let lastMatched = span?.upperBound ?? -1
            let lower = Swift.max(insertedLo, oldFirst == 0 ? 0 : firstMatched)
            let upper = Swift.min(insertedHi, oldLast == oldCount - 1 ? Int.max : lastMatched)
            e.insertedSpan = lower <= upper ? lower...upper : nil
        }
        applyStickyOps(e, node: node, items: items, batch: batch, changed: changed)
        mark(e, .children)
        recomputeUp(e)
        return true
    }

    private func applyEagerOps(_ e: Element, node: Node, target: ListTarget, batch: PendingListOpBatch, changed: SlotSet, localsChanged: Bool) -> Bool {
        guard !e.isLazy, e.displayOrder == nil, !localsChanged, !refreshing, !rowKeyNeedsEval(node) else { return false }
        guard e.children.count == batch.oldCount, maximumElements == LoomRuntimeLimits.elements || !batch.structural else { return false }
        guard case let .list(items) = structuralValue(e, node, .items) else { return false }
        if trust < .app && items.count > eager(items, node, holding: e.children.count).count { return false }

        let base = Int(node.locals)
        let itemSlot = base
        let indexSlot = base + 1
        let otherChanged = !changed.isEmpty

        if !batch.structural {
            if batch.ops.count == 1, case let .update(idx, item, fields) = batch.ops[0], idx >= 0, idx < e.children.count {
                let row = e.children[idx]
                row.scope.set(itemSlot, item)
                row.key = rowKey(node, scope: row.scope, item: item)
                updateRowWithPatch(row, itemSlot: itemSlot, fields: fields, changed: changed)
                if otherChanged {
                    let touchedId = ObjectIdentifier(row)
                    Element.withEach(e.children) { c in
                        if ObjectIdentifier(c) != touchedId && c.subtreeDeps.intersects(changed) {
                            let before = stats.evaluations
                            updateElement(c, changed: changed, localsChanged: false, force: false)
                            if stats.evaluations != before { stats.rowUpdates += 1 }
                        }
                    }
                }
                recomputeUp(e)
                return true
            }

            var updatedFields: [ObjectIdentifier: [String]?] = [:]
            var updatedRows: [Element] = []
            for op in batch.ops {
                guard case let .update(idx, item, fields) = op, idx >= 0, idx < e.children.count else { continue }
                let row = e.children[idx]
                row.scope.set(itemSlot, item)
                row.key = rowKey(node, scope: row.scope, item: item)
                let id = ObjectIdentifier(row)
                if let existing = updatedFields[id] {
                    if var merged = existing, let fields {
                        for f in fields where !merged.contains(f) { merged.append(f) }
                        updatedFields[id] = .some(merged)
                    } else {
                        updatedFields[id] = .some(nil)
                    }
                } else {
                    updatedFields[id] = .some(fields)
                    updatedRows.append(row)
                }
            }
            for row in updatedRows {
                let fields = updatedFields[ObjectIdentifier(row)] ?? nil
                updateRowWithPatch(row, itemSlot: itemSlot, fields: fields, changed: changed)
            }
            if otherChanged {
                Element.withEach(e.children) { c in
                    if updatedFields[ObjectIdentifier(c)] == nil && c.subtreeDeps.intersects(changed) {
                        let before = stats.evaluations
                        updateElement(c, changed: changed, localsChanged: false, force: false)
                        if stats.evaluations != before { stats.rowUpdates += 1 }
                    }
                }
            }
            recomputeUp(e)
            return true
        }

        var children = e.children
        var removedStash: [Value: [Element]] = [:]
        var updatedFields: [ObjectIdentifier: [String]?] = [:]
        var insertedRows: Set<ObjectIdentifier> = []
        var updatedRows: [Element] = []
        var shiftLo = Int.max
        var shiftHi = -1

        func noteRowUpdate(_ row: Element, fields: [String]?) {
            let id = ObjectIdentifier(row)
            if let existing = updatedFields[id] {
                if var merged = existing, let fields {
                    for f in fields where !merged.contains(f) { merged.append(f) }
                    updatedFields[id] = .some(merged)
                } else {
                    updatedFields[id] = .some(nil)
                }
            } else {
                updatedFields[id] = .some(fields)
                updatedRows.append(row)
            }
        }

        let extractor = keyExtractor(for: target)
        for op in batch.ops {
            switch op {
            case let .remove(idx):
                let row = children.remove(at: idx)
                removedStash[row.key, default: []].append(row)
                shiftLo = Swift.min(shiftLo, idx)
                shiftHi = Int.max
            case let .insert(idx, item):
                shiftLo = Swift.min(shiftLo, idx + 1)
                shiftHi = Int.max
                var matched: Element? = nil
                if !removedStash.isEmpty {
                    let k = extractor.key(of: item, index: idx, eval: { x, locals in self.eval(x, locals) })
                    if var bucket = removedStash[k], !bucket.isEmpty {
                        matched = bucket.removeFirst()
                        if bucket.isEmpty { removedStash.removeValue(forKey: k) } else { removedStash[k] = bucket }
                    }
                }
                if let row = matched {
                    row.scope.set(itemSlot, item)
                    children.insert(row, at: idx)
                    shiftLo = Swift.min(shiftLo, idx)
                    noteRowUpdate(row, fields: nil)
                } else {
                    let savedLocal = localPatchLocal
                    localPatchLocal = -1
                    let row = makeRow(e, node: node, item: item, index: idx)
                    localPatchLocal = savedLocal
                    children.insert(row, at: idx)
                    insertedRows.insert(ObjectIdentifier(row))
                }
            case let .move(from, to, _):
                children.insert(children.remove(at: from), at: to)
                shiftLo = Swift.min(shiftLo, Swift.min(from, to))
                shiftHi = Swift.max(shiftHi, Swift.max(from, to))
            case let .update(idx, item, fields):
                let row = children[idx]
                row.scope.set(itemSlot, item)
                row.key = rowKey(node, scope: row.scope, item: item)
                noteRowUpdate(row, fields: fields)
            }
        }

        for bucket in removedStash.values {
            for row in bucket { remove(row) }
        }

        if shiftLo <= shiftHi && !children.isEmpty {
            let hi = Swift.min(shiftHi, children.count - 1)
            let smallShift = hi >= shiftLo && hi - shiftLo + 1 <= 4
            let readsIndex = rowsReadIndex(e.node, node)
            let actionsReadIndex = !readsIndex && (smallShift || rowsActionsReadIndex(e.node, node))
            if shiftLo <= hi {
                for idx in shiftLo...hi {
                    let row = children[idx]
                    guard row.scope[indexSlot] != .int(idx) else { continue }
                    row.scope.set(indexSlot, .int(idx))
                    if readsIndex {
                        noteRowUpdate(row, fields: nil)
                    } else if actionsReadIndex {
                        relocal(row, row.scope, count: indexSlot + 1)
                    }
                }
            }
        }

        e.children = children
        for row in updatedRows {
            guard row.parent === e else { continue }
            let id = ObjectIdentifier(row)
            let earlierValueChanges = valueChanges.count
            updateRowWithPatch(row, itemSlot: itemSlot, fields: updatedFields[id] ?? nil, changed: changed)
            if insertedRows.contains(id) { valueChanges.removeSubrange(earlierValueChanges...) }
        }
        if otherChanged {
            Element.withEach(e.children) { row in
                let id = ObjectIdentifier(row)
                if updatedFields[id] == nil && row.subtreeDeps.intersects(changed) && !insertedRows.contains(id) {
                    let before = stats.evaluations
                    updateElement(row, changed: changed, localsChanged: false, force: false)
                    if stats.evaluations != before { stats.rowUpdates += 1 }
                }
            }
        }
        mark(e, .children)
        recomputeUp(e)
        return true
    }

    private func reconcileLazy(_ e: Element, node: Node, items: [Value], changed: SlotSet, refreshHints: Bool) {
        var old = RowKeyQueues<(Element, CGFloat)>(capacity: e.children.count)
        var reusableCount = 0
        var oldFirst = Int.max, oldLast = -1
        let oldCount = e.rowCount
        for (i, r) in (e.lazyRows ?? []).enumerated() {
            if let row = r {
                old.append(row.key, (row, e.rowHeights[i]))
                reusableCount += 1
                oldFirst = min(oldFirst, i)
                oldLast = i
            }
        }
        var rows = [Element?](repeating: nil, count: items.count)
        var heights = hintedHeights(e, items)
        var children: [Element] = []
        if !old.isEmpty {
            var inserted = false
            var firstMatched = Int.max, lastMatched = -1
            var locals = rowLocals(e, node: node, item: .null, index: 0)
            let itemSlot = locals.count - 2
            var outer = OuterLocalChanges(locals.prefix(itemSlot))
            let template = rowTemplate(e.node, node)
            for (i, item) in items.enumerated() {
                locals[itemSlot] = item
                locals[itemSlot + 1] = .int(i)
                let key = rowKey(node, locals: locals, item: item)
                guard let index = old.popFirst(key) else {
                    inserted = true
                    continue
                }
                let (row, h) = old.payloads[index]
                let before = stats.evaluations
                let rowChanged = updateMatchedRow(row, template: template, locals: locals, outer: &outer, changed: changed)
                if stats.evaluations != before { stats.rowUpdates += 1 }
                recomputeSubtree(row)
                rows[i] = row
                if (!refreshHints && !rowChanged) || !hasHeightHint(e) { heights[i] = rowChanged ? 0 : h }
                children.append(row)
                firstMatched = min(firstMatched, i)
                lastMatched = i
                if children.count == reusableCount, i + 1 < items.count,
                   node.prop(.key) == nil || ListKeyExtractor.pure(node: node, exprs: exprs) != nil {
                    inserted = true
                    break
                }
            }
            if inserted {
                let lower = oldFirst == 0 ? 0 : firstMatched
                let upper = oldLast == oldCount - 1 ? Int.max : lastMatched
                e.insertedSpan = lower <= upper ? lower...upper : nil
            }
        }
        old.forEachRemaining { remove($0.0) }
        e.lazyRows = rows
        e.rowHeights = heights
        e.children = children
        e.offsetsValid = false
        if items.isEmpty { discardParkedLazyRows(e) }
        refreshSticky(e, node: node, items: items)
        mark(e, .children)
    }

    private func requiredBindings(_ node: Node, expressions: inout [Int32], from first: Int) -> [Int] {
        var required: [Int] = []
        for index in node.props.indices.reversed() {
            let local = Int32(node.locals) + Int32(index)
            if expressions[first...].contains(where: { expressionReadsLocal($0, index: local) }) {
                required.append(index)
                if case let .expr(x) = node.props[index].value { expressions.append(x) }
            }
        }
        return required.reversed()
    }

    @inline(__always)
    private func appendBindings(_ nd: Node, required: [Int], to bound: inout [Value]) {
        let base = Int(nd.locals)
        for index in required {
            while bound.count < base + index { bound.append(.null) }
            switch nd.props[index].value {
            case let .expr(x): bound.append(eval(x, bound))
            case let .constant(v): bound.append(v)
            default: bound.append(.null)
            }
        }
    }

    @inline(__always)
    private func boundLocals(_ nd: Node, _ locals: [Value], required: [Int]) -> [Value] {
        guard let last = required.last else { return locals }
        let base = Int(nd.locals)
        var bound: [Value] = []
        bound.reserveCapacity(base + last + 1)
        bound.append(contentsOf: locals.prefix(base))
        appendBindings(nd, required: required, to: &bound)
        return bound
    }

    private struct StickyTemplate {
        var hasSticky = false
        var hasSection = false
        var hasHeaders: Bool { hasSticky || hasSection }
        var deps = SlotSet()
        var expressions: [Int32] = []
        var readsIndex = false
        var neighbours: StickyNeighbours?
    }

    private struct StickyNeighbours {
        var reach = 1
        var otherDeps = SlotSet()
    }

    private var stickyTemplates: [Int32: StickyTemplate] = [:]
    private var headerlessConditionals: Set<Int32> = []
    private var headerBindings: [Int32: [Int]] = [:]

    private func stickyTemplate(_ id: Int32, _ node: Node) -> StickyTemplate {
        if let template = stickyTemplates[id] { return template }
        var template = StickyTemplate()
        func note(_ prop: PropValue?) {
            guard case let .expr(x)? = prop else { return }
            template.expressions.append(x)
        }
        func visit(_ id: Int32) -> Bool {
            let child = nodes[Int(id)]
            if child.kind == .conditional || child.kind == .group || child.kind == .bind {
                let first = template.expressions.count
                var hasHeaders = false
                for branch in child.children where visit(branch) { hasHeaders = true }
                guard hasHeaders else {
                    if child.kind == .conditional { headerlessConditionals.insert(id) }
                    return false
                }
                if child.kind == .conditional { note(child.prop(.condition)) }
                if child.kind == .bind {
                    headerBindings[id] = requiredBindings(child, expressions: &template.expressions, from: first)
                }
                return true
            }
            let sticky = child.prop(.sticky)
            let section = child.prop(.section)
            if sticky != nil { template.hasSticky = true }
            if section != nil { template.hasSection = true }
            note(sticky)
            note(section)
            return sticky != nil || section != nil
        }
        for child in node.children { _ = visit(child) }
        for x in template.expressions {
            template.deps.formUnion(exprs[Int(x)].deps)
            template.readsIndex = template.readsIndex || expressionReadsLocal(x, index: Int32(node.locals) + 1)
        }
        if template.readsIndex { template.neighbours = stickyNeighbours(id, node, template.expressions) }
        stickyTemplates[id] = template
        return template
    }

    private func stickyNeighbours(_ id: Int32, _ node: Node, _ expressions: [Int32]) -> StickyNeighbours? {
        guard let target = forEachBinding(id)?.target else { return nil }
        var neighbours = StickyNeighbours()
        for x in expressions {
            guard let reach = neighbourReach(exprs[Int(x)].code, target: target, index: Int32(node.locals) + 1) else { return nil }
            neighbours.reach = Swift.max(neighbours.reach, reach)
            neighbours.otherDeps.formUnion(exprs[Int(x)].deps.subtracting(SlotSet(target.slot)))
        }
        return neighbours
    }

    private func neighbourReach(_ code: [Instr], target: ListTarget, index: Int32) -> Int? {
        var jumps = Set<Int>()
        for instruction in code {
            switch instruction {
            case let .jump(to), let .jumpIfFalse(to), let .shortCircuit(_, to): jumps.insert(Int(to))
            case .push, .slot, .local, .field, .index, .unary, .binary, .call, .concat: break
            default: return nil
            }
        }
        var reach = 0
        var at = 0
        while at < code.count {
            let start = at
            switch code[at] {
            case let .slot(slot) where Int(slot) == target.slot:
                at += 1
                if let name = target.field {
                    guard at < code.count, case let .field(site) = code[at], site.name == name else { return nil }
                    at += 1
                }
                guard at + 1 < code.count, case .local(index) = code[at] else { return nil }
                at += 1
                if case .index = code[at] {
                    at += 1
                } else {
                    guard at + 2 < code.count, case let .push(.int(step)) = code[at], (-8...8).contains(step),
                          case let .binary(op) = code[at + 1], op == .add || op == .sub, case .index = code[at + 2] else { return nil }
                    reach = Swift.max(reach, abs(step))
                    at += 3
                }
            case .local(index):
                guard at + 2 < code.count, case .push(.int(0)) = code[at + 1],
                      case let .binary(op) = code[at + 2], op == .eq || op == .ne else { return nil }
                at += 3
            default:
                at += 1
            }
            if at - start > 1, (start + 1..<at).contains(where: { jumps.contains($0) }) { return nil }
        }
        return reach
    }

    private func stickyInputsChanged(_ e: Element, node: Node, changed: SlotSet) -> Bool {
        let template = stickyTemplate(e.node, node)
        return template.deps.intersects(changed) && template.expressions.contains { affected(exprs[Int($0)], $0, changed) }
    }

    private func revealRowField(_ node: Node) -> LoomFieldSite? {
        guard node.children.count == 1 else { return nil }
        let row = nodes[Int(node.children[0])]
        guard case let .expr(expression)? = row.prop(.id), exprs.indices.contains(Int(expression)),
              case let .operand(.localField(slot, field)) = exprs[Int(expression)].fast,
              slot == Int(node.locals) else { return nil }

        var remaining = 128
        func hasSingleID(_ node: Node, depth: Int) -> Bool {
            guard remaining > 0, depth < 32, depth == 0 || node.prop(.id) == nil else { return false }
            switch node.kind {
            case .conditional, .forEach, .bind, .fits:
                return false
            default:
                break
            }
            remaining -= 1
            return node.children.allSatisfy { hasSingleID(nodes[Int($0)], depth: depth + 1) }
        }
        return hasSingleID(row, depth: 0) ? field : nil
    }

    private func makeRevealRowOffsets(_ items: [Value], field: LoomFieldSite) -> [String: Int]? {
        var offsets: [String: Int] = [:]
        offsets.reserveCapacity(items.count)
        for (index, item) in items.enumerated() {
            guard case let .record(record) = item else { return nil }
            let value = field.read(record)
            switch value {
            case .list, .record:
                return nil
            default:
                break
            }
            guard offsets.updateValue(index, forKey: value.text) == nil else { return nil }
        }
        return offsets
    }

    private func revealRowOffsets(_ list: Element, _ node: Node, _ items: [Value]) -> [String: Int]? {
        guard trust == .app, !running, !hasLazyRowResources, !hasFlushListOps, pendingListOps.isEmpty,
              list.displayOrder == nil, (256...65_536).contains(items.count) else { return nil }
        switch list.revealRowLookup {
        case let .indexed(offsets):
            return offsets
        case let .candidate(field):
            let offsets = makeRevealRowOffsets(items, field: field)
            list.revealRowLookup = offsets.map(RevealRowLookup.indexed) ?? .unavailable
            return offsets
        case .unavailable:
            return nil
        case nil:
            list.revealRowLookup = revealRowField(node).map(RevealRowLookup.candidate) ?? .unavailable
            return nil
        }
    }

    private enum RevealPlan {
        case view(PropValue?, [RevealPlan])
        case conditional(PropValue?, [RevealPlan])
        case bind(Int32, [Int], [RevealPlan])
        case loop(Int32, PropValue?, [RevealPlan])
        case none
    }

    private func revealPlans(_ children: NodeChildren, resolveBindings: Bool) -> [RevealPlan] {
        var expressions: [Int32] = []
        func note(_ prop: PropValue?) {
            if case let .expr(x)? = prop { expressions.append(x) }
        }
        func plan(_ i: Int32, depth: Int) -> RevealPlan {
            guard depth < 32 else { return .none }
            let node = nodes[Int(i)]
            let first = expressions.count
            let children = node.children.map { plan($0, depth: depth + 1) }
            let hasIDs = children.contains {
                if case .none = $0 { return false }
                return true
            }
            switch node.kind {
            case .conditional:
                guard hasIDs else { return .none }
                let condition = node.prop(.condition)
                note(condition)
                return .conditional(condition, children)
            case .forEach:
                guard hasIDs else { return .none }
                let items = node.prop(.items)
                note(items)
                return .loop(i, items, children)
            case .bind:
                guard hasIDs else { return .none }
                guard resolveBindings else { return .view(nil, children) }
                let required = requiredBindings(node, expressions: &expressions, from: first)
                if required.isEmpty && children.count == 1 { return children[0] }
                return .bind(i, required, children)
            default:
                let id = node.prop(.id)
                guard id != nil || hasIDs else { return .none }
                note(id)
                return .view(id, children)
            }
        }
        return children.compactMap { child in
            let result = plan(child, depth: 0)
            if case .none = result { return nil }
            return result
        }
    }

    public func realizeRow(withId id: String, in only: Element? = nil) -> Element? {
        guard !isPreparingLazyRowResource else { return nil }
        func carries(_ plan: RevealPlan, _ locals: inout [Value]) -> Bool {
            switch plan {
            case let .conditional(condition, children):
                let cond: Value
                switch condition {
                case let .constant(v)?: cond = v
                case let .expr(x)?: cond = eval(x, locals)
                default: cond = .null
                }
                let branch = cond.isTruthy ? 0 : 1
                return branch < children.count && carries(children[branch], &locals)
            case let .bind(i, required, children):
                let nd = nodes[Int(i)]
                let saved = locals.count
                if saved > Int(nd.locals) {
                    var bound = boundLocals(nd, locals, required: required)
                    return children.contains { carries($0, &bound) }
                }
                appendBindings(nd, required: required, to: &locals)
                let found = children.contains { carries($0, &locals) }
                locals.removeLast(locals.count - saved)
                return found
            case let .loop(i, items, children):
                let base = Int(nodes[Int(i)].locals)
                var row = Array(locals.prefix(base))
                while row.count < base + 2 { row.append(.null) }
                let list: Value
                switch items {
                case let .constant(v)?: list = v
                case let .expr(x)?: list = eval(x, row)
                default: return false
                }
                return (0..<itemCount(of: list)).contains { index in
                    row[base] = item(of: list, at: index) ?? .null
                    row[base + 1] = .int(index)
                    return children.contains { carries($0, &row) }
                }
            case let .view(prop, children):
                switch prop {
                case let .constant(v)?: if v.text == id { return true }
                case let .expr(x)?: if eval(x, locals).text == id { return true }
                default: break
                }
                return children.contains { carries($0, &locals) }
            case .none:
                return false
            }
        }
        let lists = only.map { scope in
            scope.isLazy ? [scope] : lazyForEaches.filter { sequence(first: $0, next: { $0.parent }).contains { $0 === scope } }
        }
        for fe in lists ?? lazyForEaches {
            guard let rows = fe.lazyRows else { continue }
            let node = nodes[Int(fe.node)]
            let items = forEachItems(fe, node: node)
            guard items.count == rows.count else { continue }
            if let offsets = revealRowOffsets(fe, node, items) {
                if let index = offsets[id], rows.indices.contains(index), rows[index] == nil { return realize(fe, row: index) }
                continue
            }
            guard !items.isEmpty else { continue }
            let resolveBindings = lazyRowResources?.bindings[ObjectIdentifier(fe)] == nil
            let plans = revealPlans(node.children, resolveBindings: resolveBindings)
            guard !plans.isEmpty else { continue }
            var locals = rowLocals(fe, node: node, item: .null, index: 0)
            let itemSlot = locals.count - 2
            for i in 0..<items.count where rows[i] == nil {
                locals[itemSlot] = items[i]
                locals[itemSlot + 1] = .int(i)
                if plans.contains(where: { carries($0, &locals) }) { return realize(fe, row: i) }
            }
        }
        return nil
    }

    private func stickyValue(_ i: Int32, _ locals: [Value], _ key: PropKey = .sticky) -> Value? {
        func value(_ p: PropValue?) -> Value {
            switch p {
            case let .constant(v)?: return v
            case let .expr(x)?: return eval(x, locals)
            default: return .null
            }
        }
        var current = i
        while true {
            let nd = nodes[Int(current)]
            switch nd.kind {
            case .conditional:
                guard !headerlessConditionals.contains(current) else { return nil }
                let branch = value(nd.prop(.condition)).isTruthy ? nd.children.first : (nd.children.count > 1 ? nd.children[1] : nil)
                guard let branch else { return nil }
                current = branch
            case .bind:
                guard let required = headerBindings[current] else { return nil }
                let bound = boundLocals(nd, locals, required: required)
                for child in nd.children { if let v = stickyValue(child, bound, key) { return v } }
                return nil
            case .group:
                for c in nd.children { if let v = stickyValue(c, locals, key) { return v } }
                return nil
            default:
                guard let p = nd.prop(key) else { return nil }
                return value(p)
            }
        }
    }

    private struct StickyRows {
        var sticky: [Int] = []
        var sections: [Int] = []
        var fixed: [Int] = []

        mutating func appendHeader(_ index: Int, sticky: Value) {
            sections.append(index)
            self.sticky.append(index)
            if sticky == .string("fixed") { fixed.append(index) }
        }

        mutating func replace(_ range: Range<Int>, with middle: StickyRows, newEnd: Int) {
            sticky = LoomRuntime.patched(sticky, start: range.lowerBound, oldEnd: range.upperBound, newEnd: newEnd, middle.sticky)
            sections = LoomRuntime.patched(sections, start: range.lowerBound, oldEnd: range.upperBound, newEnd: newEnd, middle.sections)
            fixed = LoomRuntime.patched(fixed, start: range.lowerBound, oldEnd: range.upperBound, newEnd: newEnd, middle.fixed)
        }

        mutating func reverse(in range: Range<Int>) {
            func mirrored(_ indices: [Int]) -> [Int] {
                indices.reversed().map { range.lowerBound + (range.upperBound - 1 - $0) }
            }
            sticky = mirrored(sticky)
            sections = mirrored(sections)
            fixed = mirrored(fixed)
        }

        mutating func move(from: Int, to: Int) {
            let moved = StickyRows(sticky: sticky.contains(from) ? [to] : [],
                                   sections: sections.contains(from) ? [to] : [],
                                   fixed: fixed.contains(from) ? [to] : [])
            replace(from..<(from + 1), with: StickyRows(), newEnd: from)
            replace(to..<to, with: moved, newEnd: to + 1)
        }
    }

    private struct EditedRows {
        let reach: Int
        private var ranges: [Range<Int>] = []

        init(reach: Int) { self.reach = reach }

        mutating func replace(_ old: Range<Int>, newEnd: Int) {
            guard reach > 0 else { return }
            let delta = newEnd - old.upperBound
            for i in ranges.indices {
                let range = ranges[i]
                let lower = range.lowerBound < old.lowerBound ? range.lowerBound : range.lowerBound >= old.upperBound ? range.lowerBound + delta : old.lowerBound
                let upper = range.upperBound <= old.lowerBound ? range.upperBound : range.upperBound >= old.upperBound ? range.upperBound + delta : newEnd
                ranges[i] = lower..<Swift.max(lower, upper)
            }
            ranges.append(old.lowerBound..<newEnd)
            if ranges.count > 32 {
                ranges = [ranges.reduce(ranges[0]) { Swift.min($0.lowerBound, $1.lowerBound)..<Swift.max($0.upperBound, $1.upperBound) }]
            }
        }

        func neighbourhoods(count: Int) -> [Range<Int>] {
            var merged: [Range<Int>] = []
            for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                let near = (range.lowerBound - reach..<range.upperBound + reach).clamped(to: 0..<count)
                if let last = merged.last, near.lowerBound <= last.upperBound {
                    merged[merged.count - 1] = last.lowerBound..<Swift.max(last.upperBound, near.upperBound)
                } else if !near.isEmpty {
                    merged.append(near)
                }
            }
            return merged
        }
    }

    private func noteStickyRow(_ node: Node, template: StickyTemplate, index: Int, locals: [Value], rows: inout StickyRows) {
        if template.hasSticky {
            for child in node.children {
                guard let value = stickyValue(child, locals) else { continue }
                if value.isTruthy {
                    rows.appendHeader(index, sticky: value)
                    return
                }
                break
            }
        }
        guard template.hasSection else { return }
        for child in node.children {
            guard let value = stickyValue(child, locals, .section) else { continue }
            if value.isTruthy { rows.sections.append(index) }
            break
        }
    }

    private func directHeaderField(_ node: Node, _ template: StickyTemplate) -> LoomFieldSite? {
        guard node.children.count == 1, template.hasSticky != template.hasSection else { return nil }
        let child = nodes[Int(node.children[0])]
        switch child.kind {
        case .conditional, .bind, .group: return nil
        default: return directRowField(node, child.prop(template.hasSticky ? .sticky : .section))
        }
    }

    private func singleHeaderIndex(_ node: Node) -> Int? {
        var index: Int?
        for id in node.children {
            let child = nodes[Int(id)]
            switch child.kind {
            case .conditional:
                guard index == nil, child.children.count == 1,
                      case let .expr(x)? = child.prop(.condition) else { return nil }
                switch exprs[Int(x)].fast {
                case let .binary(.local(slot), .constant(.int(value)), .eq),
                     let .binary(.constant(.int(value)), .local(slot), .eq):
                    guard slot == Int(node.locals) + 1 else { return nil }
                    index = value
                default: return nil
                }
            case .bind, .group: return nil
            default:
                if child.prop(.sticky) != nil || child.prop(.section) != nil { return nil }
            }
        }
        return index
    }

    private func stickyRows(_ e: Element, node: Node, items: [Value], range: Range<Int>) -> StickyRows {
        let template = stickyTemplate(e.node, node)
        var rows = StickyRows()
        if let field = directHeaderField(node, template) {
            for index in range {
                let value = rowFieldValue(items[index], field)
                guard value.isTruthy else { continue }
                if template.hasSticky {
                    rows.appendHeader(index, sticky: value)
                } else {
                    rows.sections.append(index)
                }
            }
            return rows
        }
        if template.readsIndex, trust == .app, profiler == nil, let index = singleHeaderIndex(node) {
            if range.contains(index) {
                let locals = rowLocals(e, node: node, item: items[index], index: index)
                noteStickyRow(node, template: template, index: index, locals: locals, rows: &rows)
            }
            return rows
        }
        var locals = rowLocals(e, node: node, item: .null, index: 0)
        let itemSlot = locals.count - 2
        for index in range {
            locals[itemSlot] = items[index]
            locals[itemSlot + 1] = .int(index)
            noteStickyRow(node, template: template, index: index, locals: locals, rows: &rows)
        }
        return rows
    }

    private func setStickyRows(_ rows: StickyRows, on e: Element) {
        e.stickyRows = rows.sticky.isEmpty && !rows.sections.isEmpty ? nil : rows.sticky
        e.sectionRows = rows.sections
        e.fixedStickyRows = rows.fixed
    }

    private func refreshSticky(_ e: Element, node: Node, items: [Value]) {
        guard stickyTemplate(e.node, node).hasHeaders else { return }
        setStickyRows(stickyRows(e, node: node, items: items, range: items.indices), on: e)
    }

    private func updateSticky(_ e: Element, from index: Int, structural: Bool = false, _ update: () -> Void) {
        if structural && !e.isLazyGrid {
            update()
            return
        }
        let oldSections = e.sectionRows
        let oldSticky = e.stickyRows
        let oldFixed = e.stickyFixed
        update()
        if e.sectionRows != oldSections {
            for row in e.children { row.invalidateLayout() }
            e.reflowFrom = Swift.min(e.reflowFrom, index)
            e.reflowThrough = Int.max
            mark(e, .layout)
        } else if e.stickyRows != oldSticky || e.stickyFixed != oldFixed {
            mark(e, .paint)
        }
    }

    private func applyStickyOps(_ e: Element, node: Node, items: [Value], batch: PendingListOpBatch, changed: SlotSet) {
        guard let sections = e.sectionRows else { return }
        let template = stickyTemplate(e.node, node)
        var edited: EditedRows?
        if stickyInputsChanged(e, node: node, changed: changed) || (batch.structural && template.readsIndex) {
            if let neighbours = template.neighbours, !neighbours.otherDeps.intersects(changed) {
                edited = EditedRows(reach: neighbours.reach)
            }
        } else {
            edited = EditedRows(reach: 0)
        }
        guard var edited else {
            updateSticky(e, from: 0, structural: batch.structural) { refreshSticky(e, node: node, items: items) }
            return
        }

        var rows = StickyRows(sticky: e.stickyRows ?? [], sections: sections, fixed: e.fixedStickyRows)
        var locals = rowLocals(e, node: node, item: .null, index: 0)
        let itemSlot = locals.count - 2
        var first = Int.max
        func appendHeader(at index: Int, item: Value, to group: inout StickyRows, position: Int) {
            locals[itemSlot] = item
            locals[itemSlot + 1] = .int(index)
            noteStickyRow(node, template: template, index: position, locals: locals, rows: &group)
        }
        var nextOp = 0
        while nextOp < batch.ops.count {
            let op = batch.ops[nextOp]
            nextOp += 1
            switch op {
            case let .insert(index, item):
                var inserted = StickyRows()
                appendHeader(at: index, item: item, to: &inserted, position: index)
                var end = index + 1
                var prepending = false
                while nextOp < batch.ops.count, case let .insert(next, item) = batch.ops[nextOp] {
                    if end == index + 1 { prepending = next == index }
                    guard next == (prepending ? index : end) else { break }
                    appendHeader(at: next, item: item, to: &inserted, position: end)
                    end += 1
                    nextOp += 1
                }
                if prepending { inserted.reverse(in: index..<end) }
                rows.replace(index..<index, with: inserted, newEnd: end)
                edited.replace(index..<index, newEnd: end)
                first = min(first, index)
            case let .remove(index):
                var lower = index, upper = index + 1
                while nextOp < batch.ops.count, case let .remove(next) = batch.ops[nextOp] {
                    if next == lower { upper += 1 }
                    else if next == lower - 1 { lower -= 1 }
                    else { break }
                    nextOp += 1
                }
                rows.replace(lower..<upper, with: StickyRows(), newEnd: lower)
                edited.replace(lower..<upper, newEnd: lower)
                first = min(first, lower)
            case let .move(from, to, _):
                rows.move(from: from, to: to)
                edited.replace(from..<(from + 1), newEnd: from)
                edited.replace(to..<to, newEnd: to + 1)
                first = min(first, from, to)
            case let .update(index, item, _):
                var updated = StickyRows()
                appendHeader(at: index, item: item, to: &updated, position: index)
                rows.replace(index..<(index + 1), with: updated, newEnd: index + 1)
                edited.replace(index..<(index + 1), newEnd: index + 1)
                first = min(first, index)
            }
        }
        for range in edited.neighbourhoods(count: items.count) {
            rows.replace(range, with: stickyRows(e, node: node, items: items, range: range), newEnd: range.upperBound)
            first = min(first, range.lowerBound)
        }
        updateSticky(e, from: first, structural: batch.structural) { setStickyRows(rows, on: e) }
    }

    private static func patched(_ s: [Int], start p: Int, oldEnd: Int, newEnd: Int, _ middle: [Int]) -> [Int] {
        func lower(_ x: Int) -> Int {
            var a = 0, b = s.count
            while a < b {
                let m = (a + b) / 2
                if s[m] < x { a = m + 1 } else { b = m }
            }
            return a
        }
        let lo = lower(p), hi = lower(oldEnd)
        let delta = newEnd - oldEnd
        if (delta == 0 || hi == s.count) && s[lo..<hi].elementsEqual(middle) { return s }
        var out = Array(s[..<lo])
        out.reserveCapacity(s.count + middle.count - (hi - lo))
        out += middle
        if delta == 0 { out += s[hi...] } else { for i in s[hi...] { out.append(i + delta) } }
        return out
    }

    private func patchSticky(_ e: Element, node: Node, items: [Value], previous: [Value], edit: LazyEdit, reach: Int, updateHeight: (Int) -> Void) {
        guard let sections = e.sectionRows else { return }
        let template = stickyTemplate(e.node, node)
        let p = edit.start, oldEnd = edit.oldEnd, newEnd = edit.newEnd
        var rows = StickyRows(sticky: e.stickyRows ?? [], sections: sections, fixed: e.fixedStickyRows)
        var first = p
        if reach > 0 {
            var edited = EditedRows(reach: reach)
            if p < oldEnd || p < newEnd {
                rows.replace(p..<oldEnd, with: StickyRows(), newEnd: newEnd)
                edited.replace(p..<oldEnd, newEnd: newEnd)
            }
            edit.forEachAlignedChange(previous, items) { j in
                first = min(first, j)
                edited.replace(j..<(j + 1), newEnd: j + 1)
                updateHeight(j)
            }
            for range in edited.neighbourhoods(count: items.count) {
                rows.replace(range, with: stickyRows(e, node: node, items: items, range: range), newEnd: range.upperBound)
                first = min(first, range.lowerBound)
            }
        } else {
            rows.replace(p..<oldEnd, with: stickyRows(e, node: node, items: items, range: p..<newEnd), newEnd: newEnd)
            var locals = rowLocals(e, node: node, item: .null, index: 0)
            let itemSlot = locals.count - 2
            edit.forEachAlignedChange(previous, items) { j in
                first = min(first, j)
                locals[itemSlot] = items[j]
                locals[itemSlot + 1] = .int(j)
                var header = StickyRows()
                noteStickyRow(node, template: template, index: j, locals: locals, rows: &header)
                rows.replace(j..<(j + 1), with: header, newEnd: j + 1)
                updateHeight(j)
            }
        }
        updateSticky(e, from: first, structural: true) { setStickyRows(rows, on: e) }
    }

    private func reconcileLazyEdit(_ e: Element, node: Node, items: [Value], previous: [Value], changed: SlotSet, localsChanged: Bool, precomputed: LazyEdit? = nil) -> Bool {
        let m = previous.count, n = items.count
        guard m > 0, n > 0, e.rowCount == m, e.rowHeights.count == m, e.rowOffsets.count == m, e.offsetsValid else { return false }
        let edit = precomputed ?? LazyEdit.find(previous, items)
        let p = edit.start, oldEnd = edit.oldEnd, newEnd = edit.newEnd
        let delta = n - m
        let base = Int(node.locals)
        let itemSlot = base, indexSlot = base + 1
        let outer = rowLocals(e, node: node, item: .null, index: 0).prefix(base)
        var outerChanges = OuterLocalChanges(outer)
        let template = rowTemplate(e.node, node)
        let keyNeedsEval = rowKeyNeedsEval(node)
        var kept: [(row: Element, from: Int, to: Int)] = []
        kept.reserveCapacity(e.children.count)
        var middle = RowKeyQueues<(Element, Int)>(capacity: max(0, min(e.children.count, oldEnd - p)))
        var oldFirst = Int.max, oldLast = -1
        var locals = rowLocals(e, node: node, item: .null, index: 0)
        for row in e.children {
            guard row.locals.count == indexSlot + 1, let i = row.locals[indexSlot].asInt, i >= 0, i < m, e.lazyRows?[i] === row else { return false }
            oldFirst = min(oldFirst, i)
            oldLast = max(oldLast, i)
            if i >= p && i < oldEnd {
                middle.append(row.key, (row, i))
                continue
            }
            let j = i < p ? i : i + delta
            guard j >= 0, j < n else { return false }
            if keyNeedsEval || !LazyEdit.same(row.locals[itemSlot], items[j]) {
                locals[itemSlot] = items[j]
                locals[indexSlot] = .int(j)
                guard rowKey(node, locals: locals, item: items[j]) == row.key else { return false }
            }
            kept.append((row, i, j))
        }
        var middleRows = [Element?](repeating: nil, count: newEnd - p)
        var middleHeights = [CGFloat](repeating: 0, count: newEnd - p)
        var inserted = false
        if newEnd > p {
            if middle.isEmpty {
                inserted = true
                if hasHeightHint(e) { for j in p..<newEnd { middleHeights[j - p] = hintedHeight(e, items[j]) } }
            } else {
                for j in p..<newEnd {
                    locals[itemSlot] = items[j]
                    locals[indexSlot] = .int(j)
                    let key = rowKey(node, locals: locals, item: items[j])
                    guard let index = middle.popFirst(key) else {
                        inserted = true
                        middleHeights[j - p] = hintedHeight(e, items[j])
                        continue
                    }
                    let (row, i) = middle.payloads[index]
                    kept.append((row, i, j))
                    middleRows[j - p] = row
                    let hinted = hasHeightHint(e) && !LazyEdit.same(row.locals[itemSlot], items[j]) ? hintedHeight(e, items[j]) : 0
                    middleHeights[j - p] = hinted > 0 ? hinted : e.rowHeights[i]
                    if hinted > 0 { row.subtreeNeedsLayout = true }
                }
            }
        }
        middle.forEachRemaining { remove($0.0) }
        var firstMatched = Int.max, lastMatched = -1
        var children: [Element] = []
        children.reserveCapacity(kept.count)
        for (row, i, j) in kept {
            firstMatched = min(firstMatched, j)
            lastMatched = max(lastMatched, j)
            children.append(row)
            let item = items[j]
            let before = stats.evaluations
            defer { if stats.evaluations != before { stats.rowUpdates += 1 } }
            if !LazyEdit.same(row.locals[itemSlot], item) {
                row.scope.assign(outer)
                row.scope.set(itemSlot, item)
                row.scope.set(indexSlot, .int(j))
                Element.withEach(row.children) { c in
                    update(c, changed: changed, localsChanged: true)
                }
            } else {
                var touched = outerChanges.apply(to: row.scope)
                if !LazyEdit.identical(row.locals[itemSlot], item) { row.scope.set(itemSlot, item) }
                if i != j {
                    row.scope.set(indexSlot, .int(j))
                    touched.insert(indexSlot)
                }
                updateRowLocals(row, template: template, touched: touched, changed: changed)
            }
            recomputeSubtree(row)
        }
        let placed = e.lazyState.rowsPlaced
        var replacedLo = Int.max, replacedHi = -1
        if delta == 0, let current = e.lazyRows {
            for j in p..<newEnd where middleRows[j - p] !== current[j] {
                replacedLo = min(replacedLo, j)
                replacedHi = max(replacedHi, j)
            }
        }
        e.lazyRows?.replaceSubrange(p..<oldEnd, with: middleRows)
        e.rowHeights.replaceSubrange(p..<oldEnd, with: middleHeights)
        if delta == 0 {
            e.lazyState.rowsPlaced = placed
        } else {
            e.rowOffsets.replaceSubrange(p..<oldEnd, with: repeatElement(CGFloat(0), count: newEnd - p))
        }
        if newEnd > p || oldEnd > p {
            e.requestReflow(from: p, through: newEnd - 1, countChanged: delta != 0)
        }
        let hasHeaders = e.sectionRows != nil || e.stickyRows != nil
        if hasHeaders || hasHeightHint(e) {
            let state = e.lazyState
            func updateHeight(_ j: Int) {
                guard hasHeightHint(e), state.lazyRows?[j] == nil else { return }
                let height = hintedHeight(e, items[j])
                guard height.bitPattern != state.rowHeights[j].bitPattern else { return }
                state.setRowHeight(j, height)
                state.reflowFrom = min(state.reflowFrom, j)
                state.reflowThrough = max(state.reflowThrough, j)
            }
            if e.sectionRows != nil && !refreshing && !localsChanged {
                let sticky = stickyTemplate(e.node, node)
                let inputsChanged = stickyInputsChanged(e, node: node, changed: changed)
                if inputsChanged || (delta != 0 && sticky.readsIndex) {
                    if let neighbours = sticky.neighbours, !neighbours.otherDeps.intersects(changed) {
                        patchSticky(e, node: node, items: items, previous: previous, edit: edit, reach: neighbours.reach, updateHeight: updateHeight)
                    } else {
                        updateSticky(e, from: 0, structural: true) { refreshSticky(e, node: node, items: items) }
                        if hasHeightHint(e) { edit.forEachAlignedChange(previous, items, updateHeight) }
                    }
                } else {
                    patchSticky(e, node: node, items: items, previous: previous, edit: edit, reach: 0, updateHeight: updateHeight)
                }
            } else {
                if hasHeaders {
                    updateSticky(e, from: 0, structural: true) { refreshSticky(e, node: node, items: items) }
                }
                if hasHeightHint(e) { edit.forEachAlignedChange(previous, items, updateHeight) }
            }
        }
        e.children = children
        if inserted {
            let lower = max(p, oldFirst == 0 ? 0 : firstMatched)
            let upper = min(newEnd - 1, oldLast == m - 1 ? Int.max : lastMatched)
            e.insertedSpan = lower <= upper ? lower...upper : nil
        }
        if delta == 0 {
            if replacedLo <= replacedHi { e.lazyState.excludeCreated(replacedLo..<(replacedHi + 1)) }
            mark(e, .children, sameRowOrder: true)
        } else {
            mark(e, .children)
        }
        return true
    }

    private func relocal(_ e: Element, _ scope: LocalScope, count: Int) {
        for c in e.children {
            if c.scope !== e.scope { c.scope.copyPrefix(from: scope, count: count) }
            relocal(c, scope, count: count)
        }
    }

    private func relocal(_ e: Element, _ scope: LocalScope, slots: [Int]) {
        for c in e.children {
            if c.scope !== e.scope {
                for slot in slots where slot < scope.count { c.scope.set(slot, scope[slot]) }
            }
            relocal(c, scope, slots: slots)
        }
    }

    private var indexReaders: [Int32: Bool] = [:]
    private var indexActionReaders: [Int32: Bool] = [:]

    private func rowsActionsReadIndex(_ id: Int32, _ node: Node) -> Bool {
        if let r = indexActionReaders[id] { return r }
        let index = Int32(Int(node.locals) + 1)
        func readsExpr(_ x: Int32, depth: Int = 0) -> Bool {
            guard Int(x) < exprs.count else { return false }
            let ex = exprs[Int(x)]
            guard ex.usesLocals else { return false }
            guard depth < 16 else { return true }
            for i in ex.code {
                switch i {
                case let .local(l) where l == index: return true
                case let .each(_, f, _) where Int(f) < exprs.count: if readsExpr(f, depth: depth + 1) { return true }
                default: break
                }
            }
            return false
        }
        var visited = Set<Int32>()
        func readsOps(_ ops: [ActionOp]) -> Bool {
            for op in ops {
                switch op {
                case let .set(_, e), let .append(_, e), let .remove(_, e), let .bind(e):
                    if readsExpr(e) { return true }
                case let .emit(_, args), let .host(_, args):
                    if args.contains(where: { readsExpr($0) }) { return true }
                case let .setField(_, i, _, e), let .setIndex(_, i, e):
                    if readsExpr(i) || readsExpr(e) { return true }
                case let .setLocal(l, e):
                    if l == index || readsExpr(e) { return true }
                case let .animate(_, inner):
                    if readsOps(inner) { return true }
                case let .ifElse(c, t, o):
                    if readsExpr(c) || readsOps(t) || readsOps(o) { return true }
                case let .timer(_, key, delay, _, inner):
                    if readsExpr(delay) || key.map({ readsExpr($0) }) == true || readsOps(inner) { return true }
                case let .cancelTimer(expr):
                    if readsExpr(expr) { return true }
                case .toggle:
                    break
                case let .awaitGroup(_, branches, timeout, _, resume, _, onError):
                    if branches.contains(where: { $0.args.contains(where: { readsExpr($0) }) }) || (timeout >= 0 && readsExpr(timeout)) { return true }
                    if resume >= 0, Int(resume) < document.actions.count, visited.insert(resume).inserted, readsOps(document.actions[Int(resume)].ops) { return true }
                    if onError >= 0, Int(onError) < document.actions.count, visited.insert(onError).inserted, readsOps(document.actions[Int(onError)].ops) { return true }
                case let .awaitHost(_, args, timeout, _, resume, _, onError):
                    if args.contains(where: { readsExpr($0) }) || (timeout >= 0 && readsExpr(timeout)) { return true }
                    if resume >= 0, Int(resume) < document.actions.count, visited.insert(resume).inserted, readsOps(document.actions[Int(resume)].ops) { return true }
                    if onError >= 0, Int(onError) < document.actions.count, visited.insert(onError).inserted, readsOps(document.actions[Int(onError)].ops) { return true }
                case let .jump(target):
                    if target >= 0, Int(target) < document.actions.count, visited.insert(target).inserted, readsOps(document.actions[Int(target)].ops) { return true }
                }
            }
            return false
        }
        func visit(_ i: Int32) -> Bool {
            let nd = nodes[Int(i)]
            for p in nd.props {
                if case let .action(a) = p.value, Int(a) < document.actions.count, readsOps(document.actions[Int(a)].ops) {
                    return true
                }
            }
            return nd.children.contains { visit($0) }
        }
        let r = node.children.contains { visit($0) }
        indexActionReaders[id] = r
        return r
    }

    private func expressionReadsLocal(_ x: Int32, index: Int32, depth: Int = 0) -> Bool {
        let ex = exprs[Int(x)]
        guard ex.usesLocals else { return false }
        guard depth < 16 else { return true }
        for instruction in ex.code {
            switch instruction {
            case let .local(local) where local == index: return true
            case let .each(_, body, base) where body >= 0 && Int(body) < exprs.count && index < Int32(base):
                if expressionReadsLocal(body, index: index, depth: depth + 1) { return true }
            default: break
            }
        }
        return false
    }

    private func rowsReadIndex(_ id: Int32, _ node: Node) -> Bool {
        if let r = indexReaders[id] { return r }
        let index = Int32(node.locals) + 1
        func visit(_ i: Int32) -> Bool {
            let nd = nodes[Int(i)]
            for p in nd.props { if case let .expr(x) = p.value, expressionReadsLocal(x, index: index) { return true } }
            return nd.children.contains { visit($0) }
        }
        let r = node.children.contains { visit($0) }
        indexReaders[id] = r
        return r
    }

    private func rowKeyNeedsEval(_ node: Node) -> Bool {
        guard let p = node.prop(.key) else { return false }
        guard case let .expr(x) = p else { return false }
        let ex = exprs[Int(x)]
        let index = Int32(Int(node.locals) + 1)
        return !ex.deps.isEmpty || ex.calls || ex.code.contains { if case let .local(l) = $0 { return l == index } else { return false } }
    }

    private func reconcile(_ e: Element, node: Node, changed: SlotSet, localsChanged: Bool,
                           updatedItems: [Value]? = nil, previous: [Value]? = nil, edit: LazyEdit? = nil) {
        let updated = updatedItems ?? forEachItems(e, node: node)
        let items = e.isLazy ? updated : eager(updated, node, holding: e.children.count)
        if e.isLazy {
            if let previous = previous, reconcileLazyEdit(e, node: node, items: items, previous: previous, changed: changed, localsChanged: localsChanged, precomputed: edit) { return }
            let refreshHints = updatedItems != nil && rowHeightInputsChanged(e, node: node, changed: changed, localsChanged: localsChanged)
            reconcileLazy(e, node: node, items: items, changed: changed, refreshHints: refreshHints)
            return
        }
        let current = e.children
        var next: [Element] = []
        var structural = items.count != current.count
        var waiting = RowKeyQueues<Element>(capacity: 0)
        var inOrder = true
        var locals = rowLocals(e, node: node, item: .null, index: 0)
        let itemSlot = locals.count - 2
        var outer = OuterLocalChanges(locals.prefix(itemSlot))
        let template = rowTemplate(e.node, node)
        for (i, item) in items.enumerated() {
            locals[itemSlot] = item
            locals[itemSlot + 1] = .int(i)
            let key = rowKey(node, locals: locals, item: item)
            var match: Element? = nil
            if inOrder {
                if i < current.count && current[i].key == key {
                    let row = current[i]
                    if itemSlot == 0, !refreshing, !row.subtreeDeps.intersects(changed),
                       row.scope.count == 2, row.scope[1] == .int(i), LazyEdit.same(row.scope[0], item) {
                        if !LazyEdit.identical(row.scope[0], item) { row.scope.set(0, item) }
                        continue
                    }
                    match = row
                } else {
                    inOrder = false
                    next.reserveCapacity(items.count)
                    next.append(contentsOf: current.prefix(i))
                    waiting = RowKeyQueues(capacity: current.count - min(i, current.count))
                    for row in current[min(i, current.count)...] { waiting.append(row.key, row) }
                }
            }
            if !inOrder, let index = waiting.popFirst(key) {
                match = waiting.payloads[index]
            }
            if let row = match {
                if !structural && (i >= current.count || current[i] !== row) { structural = true }
                let before = stats.evaluations
                updateMatchedRow(row, template: template, locals: locals, outer: &outer, changed: changed)
                if stats.evaluations != before { stats.rowUpdates += 1 }
                recomputeSubtree(row)
                if !inOrder { next.append(row) }
            } else if canAddElement() {
                structural = true
                next.append(makeRow(e, node: node, item: item, index: i))
            }
        }
        if inOrder {
            if items.count < current.count {
                for row in current[items.count...] { remove(row) }
                e.children = Array(current.prefix(items.count))
            }
        } else {
            waiting.forEachRemaining(remove)
            e.children = next
        }
        if structural { mark(e, .children) }
    }
}

struct LocalReadSummary {
    let reads: [(local: Int, reads: LoomReads)]?
}

struct LocalRecordChange {
    let local: Int
    var keys: [String]
    let old: Value
}

final class HostEnvironment: LoomEnvironment, LoomSeedObserver {
    func seed(_ value: Int) { (inner as? LoomSeedObserver)?.seed(value) }
    var inner: LoomEnvironment?
    let pure: [(([Value]) -> Value)?]
    let regexPrograms = LoomRegex.ProgramCache()

    init(inner: LoomEnvironment?, pure: [(([Value]) -> Value)?]) {
        self.inner = inner
        self.pure = pure
    }

    func localized(_ key: String) -> String { inner?.localized(key) ?? key }

    var loomLocale: Locale { inner?.loomLocale ?? LoomEnvironmentDefaults.locale }
    var loomTimeZone: TimeZone { inner?.loomTimeZone ?? LoomEnvironmentDefaults.timeZone }
    func formatted(_ key: String, _ args: [Value]) -> String? { inner?.formatted(key, args) }

    var imageSizes: ((String) -> CGSize?)?

    func imageSize(_ name: String) -> CGSize? { imageSizes?(name) ?? inner?.imageSize(name) }

    func host(_ index: Int32, _ args: [Value]) -> Value {
        guard index >= 0, Int(index) < pure.count, let body = pure[Int(index)] else { return .null }
        return body(args)
    }
}

extension LoomRuntime {
    private func profiledEval(_ e: Int32, _ locals: ValueBuffer, _ profiler: LoomProfiler) -> Value {
        stats.evaluations += 1
        let i = Int(e)
        guard i >= 0 && i < exprs.count else { return .null }
        let failed = exceeded
        if trust < .app {
            if exceeded != nil || (running && !actionCanProceed()) { return .null }
            if !running && work - frameWorkStart > LoomRuntimeLimits.frameWork {
                exceeded = "frame instruction limit"
                profiler.record(LoomRuntimeFault(message: "frame instruction limit", frames: profiler.trace(.instructionLimit, frames: [e], arguments: [], document: document, redactor: redactor()).frames))
                return .null
            }
        }
        let probe = profiler.probe
        probe.prepare(exprs.count)
        let before = work
        var spent = 0
        var stack = VMValues()
        swap(&stack, &vmStack)
        stack.probe = probe
        probe.beginEvaluation(e)
        let value = VM.eval(exprs[i], slots: slots, locals: locals, env: hostEnvironment ?? environment, program: exprs, work: &spent,
                            allowance: trust < .app ? VM.stepLimit : LoomRuntimeLimits.appExpressionSteps, stack: &stack)
        let pending = probe.endEvaluation()
        stack.probe = nil
        swap(&stack, &vmStack)
        work += spent
        if let pending {
            profiler.record(profiler.trace(pending.fault, frames: pending.frames, arguments: pending.arguments, document: document, redactor: redactor()))
        }
        if trust < .app && running {
            if work - before > VM.stepLimit { lastActionError = "expression instruction limit" }
            guard actionCanProceed() else {
                if failed == nil, pending == nil, let message = exceeded ?? lastActionError {
                    profiler.record(LoomRuntimeFault(message: message, frames: profiler.trace(.instructionLimit, frames: [e], arguments: [], document: document, redactor: redactor()).frames))
                }
                return .null
            }
        }
        return value
    }
}
