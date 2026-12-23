import LoomGeometry

public protocol TextMeasurer: AnyObject {
    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize
    func textBrokeLines(_ element: Element) -> Bool?
    func imageSize(_ element: Element) -> CGSize
    func imagePlaced(_ element: Element)
    func measureControl(_ element: Element, maxWidth: CGFloat) -> CGSize?
    func firstBaseline(_ element: Element) -> CGFloat?
    func fieldBaseline(_ element: Element, height: CGFloat) -> CGFloat?
}

public extension TextMeasurer {
    func textBrokeLines(_ element: Element) -> Bool? { nil }
    func imagePlaced(_ element: Element) {}
    func measureControl(_ element: Element, maxWidth: CGFloat) -> CGSize? { nil }
    func firstBaseline(_ element: Element) -> CGFloat? { nil }
    func fieldBaseline(_ element: Element, height: CGFloat) -> CGFloat? { nil }
}

enum MeasureWidthRange: UInt8 {
    case exact, narrower, idealRow
}

public final class LayoutEngine {
    public let measurer: TextMeasurer
    private var storedMeasureCount = 0
    package private(set) var alternativeSwitchCount = 0
    public private(set) var measureCount: Int {
        get { storedMeasureCount }
        set { storedMeasureCount = newValue }
    }
    private var storedPlaceCount = 0
    private var storedArrangeCount = 0
    public var placeCount: Int { storedPlaceCount }
    public var arrangeCount: Int { storedArrangeCount }
    public var scale: CGFloat = 2
    public var interfaceScale: CGFloat = 1
    public var fractionalFrames = false
    public var visibleResizeOnly = false {
        didSet { bandsStacks = visibleResizeOnly }
    }
    private var bandsStacks = false
    public var visibleReflowOnly = false
    public var resizeMargin: CGFloat = 250
    private var storedRightToLeft = false
    public var rightToLeft: Bool {
        get { storedRightToLeft }
        set { storedRightToLeft = newValue }
    }
    private var activeScrollV: (scroll: Element, viewport: CGFloat)? = nil
    private var activeScrollH: (scroll: Element, viewport: CGFloat)? = nil
    private var deferredResize: [Element] = []
    public var holdsHiddenPages = false
    var hiddenPagesWithScrollWork: [Element] = []
    private var parkedPagers: [ElementLink] = []
    private var parkedPagerIDs: Set<ObjectIdentifier> = []

    public var hasDeferredResize: Bool { !deferredResize.isEmpty }

    static let movedLimit = 32
    private var movesRecorded = false
    private var movesOverflowed = false
    private var movesShifted = false
    private var movedElements: [Element] = []

    public func recordMoves() {
        movesRecorded = true
        movesOverflowed = false
        movesShifted = false
        movedElements.removeAll(keepingCapacity: true)
    }

    public func takeMoves(keepingOrigins: Bool = false) -> [Element]? {
        movesRecorded = false
        var moved: [Element] = []
        swap(&moved, &movedElements)
        return movesOverflowed || (keepingOrigins && movesShifted) ? nil : moved
    }

    @inline(__always)
    private func noteMove(_ e: Element, to origin: CGPoint) {
        guard movesRecorded else { return }
        if e.frame.origin != origin { movesShifted = true }
        if movedElements.count < LayoutEngine.movedLimit { movedElements.append(e) } else { movesOverflowed = true }
    }

    func markDeferred(_ target: Element) {
        guard !target.resizeDeferred else { return }
        target.resizeDeferred = true
        deferredResize.append(target)
    }

    public func takeDeferredResize() -> Bool {
        guard !deferredResize.isEmpty else { return false }
        for e in deferredResize where e.kind == .vstack {
            guard let anchor = LayoutEngine.resizeAnchor(in: e) else { continue }
            if let k = resizeAnchors.firstIndex(where: { $0.scroll === anchor.scroll }) {
                if anchor.depth < resizeAnchors[k].depth { resizeAnchors[k] = anchor }
            } else {
                resizeAnchors.append(anchor)
            }
        }
        for e in deferredResize where e.kind == .vstack && !LayoutEngine.belowDeferredStack(e) {
            e.invalidateSubtreeLayout()
        }
        for e in deferredResize {
            e.resizeDeferred = false
            if e.lazyRows != nil { e.lazyState.rowsPlaced = false }
            e.invalidateLayout()
        }
        deferredResize.removeAll(keepingCapacity: true)
        return true
    }

    static func belowDeferredStack(_ e: Element) -> Bool {
        var p = e.parent
        while let a = p {
            if a.resizeDeferred && a.kind == .vstack { return true }
            p = a.parent
        }
        return false
    }

    private func revisitDeferredStacks() {
        for e in deferredResize where e.kind == .vstack && !e.needsLayout {
            e.needsLayout = true
            var p = e.parent
            while let a = p, !a.subtreeNeedsLayout {
                a.subtreeNeedsLayout = true
                p = a.parent
            }
        }
    }

    struct ResizeAnchor {
        let scroll: Element
        let stack: Element
        let child: Element
        let y: CGFloat
        let offset: CGFloat
        let depth: Int
    }

    private var resizeAnchors: [ResizeAnchor] = []

    static func contentTop(_ e: Element) -> (scroll: Element, y: CGFloat, depth: Int)? {
        var y: CGFloat = 0
        var depth = 0
        var node = e
        while let p = node.layoutParent {
            y += node.frame.minY
            if p.kind == .scroll { return (p, y, depth) }
            if p.kind == .hscroll { return nil }
            node = p
            depth += 1
        }
        return nil
    }

    static func resizeAnchor(in deferred: Element) -> ResizeAnchor? {
        var stack = deferred
        var node = deferred
        while let p = node.layoutParent, p.kind != .scroll {
            if p.kind == .hscroll { return nil }
            if p.kind == .vstack { stack = p }
            node = p
        }
        guard let (scroll, top, depth) = contentTop(stack), !scroll.anchorsBottom else { return nil }
        let offset = scroll.scrollOffset.y
        guard offset > 0.5 else { return nil }
        for c in stack.layoutChildren where !c.needsLayout && c.frame != .zero && top + c.frame.maxY > offset {
            return ResizeAnchor(scroll: scroll, stack: stack, child: c, y: top + c.frame.minY, offset: offset, depth: depth)
        }
        return nil
    }

    private func restoreResizeAnchors() {
        var anchors: [ResizeAnchor] = []
        swap(&anchors, &resizeAnchors)
        for a in anchors {
            guard a.child.layoutParent === a.stack, let (scroll, top, _) = LayoutEngine.contentTop(a.stack), scroll === a.scroll else { continue }
            let target = min(max(0, a.offset + top + a.child.frame.minY - a.y), scroll.maxScrollOffset)
            guard target != scroll.scrollOffset.y else { continue }
            scroll.scrollOffset.y = target
            var q: Element? = scroll
            while let y = q {
                y.touched = true
                q = y.parent
            }
        }
    }

    func visibleBand(_ list: Element, horizontal: Bool, lazyRows: Bool = false) -> (lo: CGFloat, hi: CGFloat)? {
        let tight = lazyRows && visibleReflowOnly && !horizontal
        guard visibleResizeOnly || tight else { return nil }
        let active = horizontal ? activeScrollH : activeScrollV
        guard let (scroll, viewport) = active, viewport > 0 else { return nil }
        var offset = horizontal ? list.storedStyle.padding.leading : list.storedStyle.padding.top
        var node = list
        while true {
            offset += horizontal ? node.frame.minX : node.frame.minY
            guard let parent = node.layoutParent else { return nil }
            if parent === scroll { break }
            if parent.kind == (horizontal ? .hscroll : .scroll) { return nil }
            node = parent
        }
        var top = (horizontal ? scroll.scrollOffset.x : scroll.scrollOffset.y) - offset
        if horizontal, list.storedDirection & Element.directionRTL != 0 { top = list.frame.width - 2 * list.storedStyle.padding.leading - top - viewport }
        let margin = tight ? 0 : max(resizeMargin, viewport * 0.35)
        return (top - margin, top + viewport + margin)
    }

    public init(measurer: TextMeasurer) { self.measurer = measurer }

    public func layout(_ root: Element, in size: CGSize) {
        if visibleResizeOnly, !deferredResize.isEmpty { revisitDeferredStacks() }
        holdHiddenPages(root)
        if holdsHiddenPages { revealPendingPagerPages(in: root) }
        if root.boundaryCount > 0 { relayoutBoundaries(root) }
        let s = self.size(root, size)
        place(root, CGRect(origin: .zero, size: CGSize(width: size.width.isFinite ? size.width : s.width, height: size.height.isFinite ? size.height : s.height)))
        if !resizeAnchors.isEmpty { restoreResizeAnchors() }
    }

    public static let panel3DWidth: CGFloat = 320

    private struct Settling {
        let element: Element
        let saved: SavedMeasures
        let depth: Int
    }

    private func relayoutBoundaries(_ root: Element) {
        var list: [LayoutBoundary] = []
        root.takeBoundaries(&list)
        var queued = Set<ObjectIdentifier>()
        if list.count == 1 {
            var next = list[0].element.measuredFor == nil ? settle(list[0].element, list[0].saved, depth: 0, queued: &queued) : nil
            while let s = next { next = settle(s.element, s.saved, depth: s.depth, queued: &queued) }
        } else {
            var items: [Settling] = []
            items.reserveCapacity(list.count)
            for b in list {
                guard b.element.measuredFor == nil, let d = LayoutEngine.depth(b.element, under: root) else { continue }
                items.append(Settling(element: b.element, saved: b.saved, depth: d))
            }
            items.sort { $0.depth > $1.depth }
            var raised: [Settling] = []
            var i = 0, r = 0
            while i < items.count || r < raised.count {
                let s: Settling
                if r < raised.count, i >= items.count || raised[r].depth >= items[i].depth {
                    s = raised[r]
                    r += 1
                } else {
                    s = items[i]
                    i += 1
                    guard s.element.measuredFor == nil else { continue }
                }
                if let up = settle(s.element, s.saved, depth: s.depth, queued: &queued) {
                    queued.insert(ObjectIdentifier(up.element))
                    raised.append(up)
                }
            }
        }
        root.returnBoundaries(&list)
    }

    static func depth(_ e: Element, under root: Element) -> Int? {
        var d = 0
        var x = e
        while let p = x.parent {
            d += 1
            x = p
        }
        return x === root ? d : nil
    }

    private func settle(_ x: Element, _ saved: SavedMeasures, depth: Int, queued: inout Set<ObjectIdentifier>) -> Settling? {
        guard let first = x.parent else { return nil }
        if !x.storedStyle.hidden, answersAsBefore(x, saved) {
            place(x, logicalFrame(x))
            return nil
        }
        var p: Element? = first
        var d = depth - 1
        while let a = p {
            if a.kind.isTransparent {
                a.measuredFor = nil
                a.subtreeNeedsLayout = true
                p = a.parent
                d -= 1
                continue
            }
            guard a.bit(Element.measuredBit) else {
                a.subtreeNeedsLayout = true
                if queued.contains(ObjectIdentifier(a)) { return nil }
                p = a.parent
                d -= 1
                continue
            }
            let checked = !visibleResizeOnly && a.parent != nil && LoomRuntime.mayBeLayoutBoundary(a) && !LoomRuntime.baselineReachable(a) ? SavedMeasures(a) : nil
            a.measuredFor = nil
            a.subtreeNeedsLayout = true
            if let checked { return Settling(element: a, saved: checked, depth: d) }
            p = a.parent
            d -= 1
        }
        return nil
    }

    private func answersAsBefore(_ x: Element, _ saved: SavedMeasures) -> Bool {
        if size(x, saved.p0) != saved.a0 || x.widthRange != saved.range0 { return false }
        if saved.count > 1, size(x, saved.p1) != saved.a1 || x.widthRange != saved.range1 { return false }
        if saved.count > 2, size(x, saved.p2) != saved.a2 || x.widthRange != saved.range2 { return false }
        if saved.count > 1 { _ = size(x, saved.p0) }
        return true
    }

    public func size(_ e: Element, _ p: CGSize) -> CGSize {
        if rightToLeft || e.storedDirection != 0 { resolveDirection(e) }
        if e.bit(Element.measuredBit) {
            let m = e.storedProposal
            if m == p, e.measureMemo?.recalled != true { return e.measured }
            if !LoomRuntime.baselineReachable(e) {
                if m == p || LayoutEngine.answers(e, m, e.measured, e.widthRange, p) { return e.measured }
                if let memo = e.measureMemo, memo.count > 0, memo.recall(e, p) { return e.measured }
            }
        }
        return measure(e, p)
    }

    private func size(_ e: Element, height: CGFloat) -> CGSize {
        let p = e.storedProposal
        guard e.kind != .text, e.bit(Element.measuredBit), p.height != height else { return e.measured }
        return size(e, CGSize(width: p.width, height: height))
    }

    @inline(never)
    private func measure(_ e: Element, _ p: CGSize) -> CGSize {
        measureCount += 1
        var range = MeasureWidthRange.exact
        let r: CGSize
        if let box = e.storedStyle.layoutBox {
            r = boxSize(e, p, box)
        } else {
            r = sizeIn(e, p, width: e.storedStyle.width, height: e.storedStyle.height, range: &range)
        }
        e.remember(p, r, range)
        return r
    }

    @inline(__always)
    static func answers(_ e: Element, _ m: CGSize, _ a: CGSize, _ range: MeasureWidthRange, _ p: CGSize) -> Bool {
        if range != .exact, p.height == m.height, p.width >= a.width,
           p.width < m.width || (range == .idealRow && p.width.isFinite) { return true }
        if sameAnswer(e, m, p) { return true }
        if e.kind == .text {
            if m.height == p.height {
                return m.width == .infinity && p.width >= a.width && naturalText(e)
            }
            guard heightFree(e) else { return false }
            return m.width == p.width || (m.width == .infinity && p.width >= a.width && naturalText(e))
        }
        if e.kind == .spacer || (e.kind == .media && e.storedStyle.height != nil) {
            return e.storedStyle.layoutBox == nil &&
                e.storedStyle.width?.isFinite != false && e.storedStyle.maxWidth != .infinity &&
                e.storedStyle.height?.isFinite != false && e.storedStyle.maxHeight != .infinity
        }
        guard e.kind == .zstack, m.width == .infinity, p.width >= a.width, intrinsic(e, depth: 0) else { return false }
        e.setBit(Element.widenedBit, true)
        return true
    }

    @inline(__always)
    private func measureText(_ e: Element, _ maxWidth: CGFloat) -> CGSize {
        e.textMeasureWidth = -.infinity
        let r = measurer.measureText(e, maxWidth: maxWidth)
        e.textMeasureWidth = e.textMeasureWidth == -.infinity ? LayoutEngine.textWidthKey(maxWidth) : .nan
        if let memo = e.measureMemo {
            memo.textFloor = .nan
            if e.storedStyle.maxWidth == .infinity, r.width < maxWidth, !e.textMeasureWidth.isNaN,
               LayoutEngine.canReuseTextWidth(e), measurer.textBrokeLines(e) == false {
                memo.textFloor = LayoutEngine.textWidthKey(r.width)
            }
        }
        return r
    }

    /// A text keeps the layout of its last measure. When that layout may not break lines as the text's
    /// current frame does, mark the path down to it for layout, so placing it at the same frame doesn't skip it.
    private func keepTextPlaceable(_ e: Element, _ r: CGSize, _ width: CGFloat) {
        let padding = e.storedStyle.padding
        let fw = max(0, e.frame.width - padding.horizontal)
        if r.width == fw && r.height == max(0, e.frame.height - padding.vertical) && width >= fw { return }
        var x: Element? = e
        while let y = x {
            x = y.parent
            if y.kind.isTransparent { continue }
            if y.needsLayout || y.subtreeNeedsLayout { continue }
            y.subtreeNeedsLayout = true
        }
    }

    @inline(__always)
    static func textWidthKey(_ width: CGFloat) -> Float {
        Float(exactly: Double(width)) ?? .nan
    }

    private func boxSize(_ e: Element, _ p: CGSize, _ box: (margin: Insets?, width: CGFloat?, height: CGFloat?)) -> CGSize {
        var range = MeasureWidthRange.exact
        var proposal = p
        if let m = box.margin {
            proposal.width = max(0, proposal.width - m.horizontal)
            proposal.height = max(0, proposal.height - m.vertical)
        }
        var r: CGSize
        if (box.width != nil && p.width.isFinite) || (box.height != nil && p.height.isFinite) {
            var width = e.storedStyle.width, height = e.storedStyle.height
            if let w = box.width, p.width.isFinite { width = (p.width * w).rounded(.down) }
            if let h = box.height, p.height.isFinite { height = (p.height * h).rounded(.down) }
            r = sizeIn(e, proposal, width: width, height: height, range: &range)
        } else {
            r = sizeIn(e, proposal, width: e.storedStyle.width, height: e.storedStyle.height, range: &range)
        }
        if let m = box.margin {
            r.width = max(0, r.width + m.horizontal)
            r.height = max(0, r.height + m.vertical)
        }
        return r
    }

    private func sizeIn(_ e: Element, _ p: CGSize, width: CGFloat?, height: CGFloat?, range: inout MeasureWidthRange) -> CGSize {
        let maxWidth = e.storedStyle.maxWidth, maxHeight = e.storedStyle.maxHeight, padding = e.storedStyle.padding
        var inner = p
        if let w = width, w.isFinite { inner.width = w }
        if let w = e.storedStyle.minWidth, keepsMinimumWidth(e) { inner.width = max(inner.width, w) }
        if let w = maxWidth, w.isFinite { inner.width = min(inner.width, w) }
        if let h = height, h.isFinite { inner.height = h }
        if let h = maxHeight, h.isFinite { inner.height = min(inner.height, h) }
        inner.width = max(0, inner.width - padding.horizontal)
        inner.height = max(0, inner.height - padding.vertical)
        let fixed = e.kind == .zstack && LayoutEngine.hasFixedSize(e, in: p, width: width, height: height)
        let content = e.kind == .svg ? svgSize(e, inner, width: width, height: height) : arrange(e, inner, place: false, fixed: fixed, range: &range)
        var w = content.width + padding.horizontal
        var h = content.height + padding.vertical
        if let fw = width { w = fw.isFinite ? fw : (p.width.isFinite ? p.width : w) } else if maxWidth == .infinity, p.width.isFinite { w = max(w, p.width) }
        if let fh = height { h = fh.isFinite ? fh : (p.height.isFinite ? p.height : h) } else if maxHeight == .infinity, p.height.isFinite { h = max(h, p.height) }
        if let a = e.storedStyle.aspect, a > 0 {
            if height == nil, width != nil || content.height == 0 || takesOnlyOfferedHeight(e) {
                h = min(max(w, e.storedStyle.minWidth ?? 0), maxWidth ?? .infinity) / a
            } else if width == nil, height != nil {
                if let m = e.storedStyle.minHeight { h = max(h, m) }
                if let m = maxHeight, m.isFinite { h = min(h, m) }
                w = h * a
            }
        }
        if let m = e.storedStyle.minWidth { w = max(w, m) }
        if let m = maxWidth, m.isFinite { w = min(w, m) }
        if let m = e.storedStyle.minHeight { h = max(h, m) }
        if let m = maxHeight, m.isFinite { h = min(h, m) }
        if range != .exact, max(0, w - padding.horizontal) < content.width || !p.width.isFinite {
            range = .exact
        }
        return CGSize(width: max(0, w), height: max(0, h))
    }

    private func keepsMinimumWidth(_ e: Element) -> Bool {
        guard e.storedStyle.maxWidth != .infinity else { return false }
        switch e.layoutParentKind {
        case .hstack?, .button?, .zstack?, .scroll?, .wrap?: return true
        case .vstack?: return (e.storedStyle.alignSelfValue.map { Align($0, axis: 0) } ?? e.layoutParent?.alignment(axis: 0)) != .stretch
        default: return false
        }
    }

    private func takesOnlyOfferedHeight(_ e: Element) -> Bool {
        guard e.kind == .rect || e.kind == .particles, e.storedStyle.maxHeight != .infinity else { return false }
        switch e.layoutParentKind {
        case .vstack: return e.storedStyle.grow <= 0
        case .list: return false
        default: return true
        }
    }

    private func svgSize(_ e: Element, _ inner: CGSize, width: CGFloat?, height: CGFloat?) -> CGSize {
        guard let vector = e.storedStyle.vector else { return .zero }
        let natural = vector.size
        let ratio = natural.height > 0 ? natural.width / natural.height : 1
        if width?.isFinite == true, height == nil, inner.width.isFinite {
            return CGSize(width: inner.width, height: ratio > 0 ? inner.width / ratio : natural.height)
        }
        if height?.isFinite == true, width == nil, inner.height.isFinite {
            return CGSize(width: inner.height * ratio, height: inner.height)
        }
        return natural
    }

    @inline(__always)
    static func sameAnswer(_ e: Element, _ m: CGSize, _ p: CGSize) -> Bool {
        let s = e.storedStyle
        guard m.width == p.width || s.width?.isFinite == true else { return false }
        guard m.height == p.height || s.height?.isFinite == true else { return false }
        return s.layoutBox == nil
    }

    @inline(__always)
    static func heightFree(_ e: Element) -> Bool {
        e.storedStyle.height == nil && e.storedStyle.maxHeight == nil && e.storedStyle.layoutBox == nil && e.storedStyle.counter.isEmpty
    }

    static func intrinsic(_ e: Element, depth: Int) -> Bool {
        let w = e.storedStyle.width, h = e.storedStyle.height
        let plain = e.storedStyle.rare == nil
        if let w = w, let h = h, w.isFinite, h.isFinite { return plain || e.storedStyle.layoutBox == nil }
        guard w == nil, h == nil, e.storedStyle.maxWidth == nil, e.storedStyle.maxHeight == nil, plain || e.storedStyle.layoutBox == nil else { return false }
        switch e.kind {
        case .text:
            return plain || canReuseTextWidth(e)
        case .image, .toggle, .spinner, .radialProgress, .infiniteProgress, .voiceBlob, .fireTimer, .timePicker, .codeField:
            return true
        case .zstack:
            guard depth < 4 else { return false }
            var all = true
            Element.withEach(e.layoutChildren) { c in
                if all, c.storedStyle.rare == nil || !c.storedStyle.maskContent, !intrinsic(c, depth: depth + 1) { all = false }
            }
            return all
        default:
            return false
        }
    }

    static func hasFixedSize(_ e: Element, in p: CGSize, width: CGFloat?, height: CGFloat?) -> Bool {
        let fixesWidth = width.map { $0.isFinite || p.width.isFinite } ?? false
        let fixesHeight = height.map { $0.isFinite || p.height.isFinite } ?? false
        if fixesWidth && fixesHeight { return true }
        guard let aspect = e.storedStyle.aspect, aspect > 0 else { return false }
        return fixesWidth ? height == nil : fixesHeight && width == nil
    }

    static func fillsBox(_ e: Element) -> Bool {
        let s = e.storedStyle
        return s.maxWidth == .infinity && s.maxHeight == .infinity && s.width == nil && s.height == nil && s.aspect == nil && s.layoutBox == nil
    }

    static func isFillingPicture(_ e: Element) -> Bool {
        guard fillsBox(e) else { return false }
        if e.kind == .image { return true }
        return e.kind == .zstack && e.layoutChildren.allSatisfy { $0.kind == .rect || $0.kind == .circle || isFillingPicture($0) }
    }

    static func naturalText(_ e: Element) -> Bool {
        e.storedStyle.width == nil && e.storedStyle.maxWidth == nil && e.storedStyle.layoutBox == nil && canReuseTextWidth(e)
    }

    private static func canReuseTextWidth(_ e: Element) -> Bool {
        e.storedStyle.counter.isEmpty && e.storedStyle.firstLineIndent == 0
    }

    @inline(__always)
    static func settled(_ e: Element, _ frame: CGRect) -> Bool {
        guard !e.needsLayout, !e.subtreeNeedsLayout, e.storedStyle.layoutBox == nil else { return false }
        if e.mirroredInParent, let parent = e.layoutParent {
            var mirrored = frame
            mirrored.origin.x = mirrorWidth(parent) - frame.maxX
            return e.frame == mirrored
        }
        return e.frame == frame
    }

    @inline(__always)
    private func markMoved(_ e: Element, to origin: CGPoint) {
        noteMove(e, to: origin)
        e.dirty.insert(.moved)
        touch(e)
    }

    @inline(__always)
    private func touch(_ e: Element) {
        e.touched = true
        var p = e.parent
        while let x = p, x.kind.isTransparent || !x.touched {
            x.touched = true
            p = x.parent
        }
    }

    public func place(_ e: Element, _ frame: CGRect) {
        var frame = e.storedStyle.margin.map { m in CGRect(x: frame.minX + m.leading, y: frame.minY + m.top, width: max(0, frame.width - m.horizontal), height: max(0, frame.height - m.vertical)) } ?? frame
        if rightToLeft || e.storedDirection != 0 { frame = directed(e, frame) }
        storedPlaceCount &+= 1
        if e.frame != frame {
            if e.frame != .zero, e.layoutParentKind == .list || e.layoutParentKind == .hlist { rowsResized = true }
            markMoved(e, to: frame.origin)
        }
        if !e.subtreeNeedsLayout && !e.needsLayout && e.frame.size == frame.size {
            let pendingPage = e.isPager && e.layoutChildren.contains { page in
                e.pageAttached(page) && (page.measuredFor == nil || page.needsLayout || page.subtreeNeedsLayout || page.resizeDeferred)
            }
            if !pendingPage {
                e.frame = frame
                return
            }
        }
        let previousWidth = e.frame.width
        let previousHeight = e.frame.height
        e.frame = frame
        let padding = e.storedStyle.padding
        let inner = CGSize(width: max(0, frame.width - padding.horizontal), height: max(0, frame.height - padding.vertical))
        if e.kind == .text {
            let width = LayoutEngine.textWidthKey(inner.width)
            if e.textMeasureWidth != width,
               !e.textMeasureWidth.isFinite || !(width >= (e.measureMemo?.textFloor ?? .nan)) {
                _ = measureText(e, inner.width)
            }
        } else {
            storedArrangeCount &+= 1
            var range = MeasureWidthRange.exact
            _ = arrange(e, inner, place: true, range: &range, previousWidth: previousWidth, previousHeight: previousHeight)
        }
        e.needsLayout = false
        e.subtreeNeedsLayout = false
    }

    private func resolveDirection(_ e: Element) {
        let parent = e.layoutParent
        let inherited: Bool = parent.map { $0.storedDirection & Element.directionRTL != 0 } ?? rightToLeft
        let own = e.storedStyle.layoutDirection
        let rtl = rightToLeft && (own == Style.inheritedDirection ? inherited : own == Style.rightToLeftDirection)
        let pages: Bool = parent.map { $0.kind == .hscroll && $0.storedStyle.pager } ?? false
        let bits = (rtl ? Element.directionRTL : 0) | (parent != nil && inherited && !pages ? Element.directionMirrored : 0)
        guard e.storedDirection != bits else { return }
        let ownChanged = (e.storedDirection ^ bits) & Element.directionRTL != 0
        e.storedDirection = bits
        guard ownChanged else { return }
        touch(e)
        if e.storedStyle.anchor != .null { e.dirty.insert(.paint) }
        if e.kind == .hscroll, !e.storedStyle.pager {
            e.contentSize = .zero
            e.scrollOffset.x = 0
            e.revealed = (nil, 0)
        }
        if !e.needsLayout { e.invalidateSubtreeLayout() }
    }

    private func directed(_ e: Element, _ frame: CGRect) -> CGRect {
        resolveDirection(e)
        guard e.storedDirection & Element.directionMirrored != 0, let p = e.layoutParent else { return frame }
        return CGRect(x: LayoutEngine.mirrorWidth(p) - frame.maxX, y: frame.minY, width: frame.width, height: frame.height)
    }

    package static func mirrorWidth(_ p: Element) -> CGFloat {
        p.kind == .hscroll ? max(p.contentSize.width, p.frame.width) : p.frame.width
    }

    func logicalFrame(_ e: Element) -> CGRect {
        guard e.storedDirection & Element.directionMirrored != 0, let p = e.layoutParent else { return e.frame }
        let f = e.frame
        return CGRect(x: LayoutEngine.mirrorWidth(p) - f.maxX, y: f.minY, width: f.width, height: f.height)
    }

    private func isFixedSpacer(_ c: Element, vertical: Bool) -> Bool {
        c.kind == .spacer && (vertical ? c.storedStyle.height : c.storedStyle.width)?.isFinite == true
    }

    private func limitsCross(_ c: Element, vertical: Bool) -> Bool {
        let s = c.storedStyle
        if vertical { return s.width?.isFinite == true || s.widthPercent != nil || s.maxWidth != nil }
        return s.height?.isFinite == true || s.heightPercent != nil || s.maxHeight != nil
    }

    private func sharesBaseline(_ c: Element) -> Bool {
        guard c.storedStyle.alignSelfValue == nil else { return false }
        guard c.storedStyle.maxHeight != .infinity else { return holdsText(c) }
        switch c.kind {
        case .divider: return limitsCross(c, vertical: false)
        case .rect, .particles: return limitsCross(c, vertical: false) || c.storedStyle.aspect != nil
        default: return true
        }
    }

    private func holdsText(_ e: Element) -> Bool {
        switch e.kind {
        case .text, .textField: return true
        case .vstack, .hstack, .zstack, .button, .group, .list, .hlist, .fits: return e.layoutChildren.contains(where: holdsText)
        default: return false
        }
    }

    private func isFlexible(_ c: Element, vertical: Bool) -> Bool {
        if isFixedSpacer(c, vertical: vertical) { return false }
        if c.kind == .spacer || c.storedStyle.grow > 0 { return true }
        if (vertical ? c.storedStyle.height : c.storedStyle.width) == .infinity { return true }
        if (vertical ? c.storedStyle.maxHeight : c.storedStyle.maxWidth) == .infinity { return true }
        return vertical && c.kind == .fits && c.layoutChildren.contains { isFlexible($0, vertical: true) }
    }

    private func fillsFitsHeight(_ c: Element, in fits: Element) -> Bool {
        if c.storedStyle.maxHeight == .infinity { return true }
        guard let parent = fits.layoutParent, parent.kind == .vstack else { return false }
        return isFlexible(c, vertical: true)
    }

    private func isRigid(_ c: Element) -> Bool {
        switch c.kind {
        case .image, .toggle, .spinner, .circle, .media, .segments, .svg, .radialProgress, .infiniteProgress, .voiceBlob, .fireTimer, .timePicker, .codeField: return true
        default: return c.storedStyle.width?.isFinite == true || c.storedStyle.widthPercent != nil
        }
    }

    package func asksNaturalWidth(_ e: Element, within root: Element? = nil) -> Bool {
        var child = e
        while child !== root, let parent = child.layoutParent {
            let style = child.storedStyle
            if style.width?.isFinite == true || style.maxWidth?.isFinite == true { return false }
            switch parent.kind {
            case .hlist, .hscroll: return true
            case .hstack, .button: if !isFlexible(child, vertical: false), !isRigid(child) { return true }
            default: break
            }
            child = parent
        }
        return false
    }

    static func isBaseline(_ v: Value) -> Bool {
        guard case let .string(t) = v else { return false }
        return t == "firstBaseline" || t == "baseline" || t == "lastBaseline"
    }

    private func measureFit(_ e: Element, _ children: [Element], _ inner: CGSize) -> (Int, CGSize) {
        var choice = children.count - 1
        var chosen = CGSize.zero
        for (i, c) in children.enumerated() {
            let cs = self.size(c, CGSize(width: inner.width, height: .infinity))
            if i == children.count - 1 || !inner.width.isFinite || cs.width <= inner.width + 0.5 {
                choice = i
                chosen = cs
                break
            }
        }
        if inner.height.isFinite {
            let c = children[choice]
            if c.storedStyle.height == .infinity {
                chosen = self.size(c, inner)
            } else if fillsFitsHeight(c, in: e) {
                chosen = CGSize(width: self.size(c, CGSize(width: inner.width, height: inner.height)).width, height: inner.height)
            } else if chosen.height > inner.height + 0.5 {
                chosen = self.size(c, CGSize(width: inner.width, height: inner.height))
            }
        }
        return (choice, chosen)
    }

    private func firstBaseline(_ e: Element, _ size: CGSize, depth: Int) -> CGFloat? {
        guard depth < 16 else { return nil }
        let margin = e.storedStyle.margin
        let top = e.storedStyle.padding.top + (margin?.top ?? 0)
        switch e.kind {
        case .text:
            return measurer.firstBaseline(e).map { $0 + top }
        case .textField:
            let frameHeight = max(0, size.height - (margin?.vertical ?? 0))
            return measurer.fieldBaseline(e, height: frameHeight).map { $0 + (margin?.top ?? 0) }
        case .vstack, .hstack, .zstack, .button, .group, .list, .hlist, .fits:
            let children = e.layoutChildren
            let rowBaseline = (e.kind == .hstack || e.kind == .hlist || e.kind == .button) && e.baselineAligned
            guard var c = (rowBaseline ? children.first(where: sharesBaseline) : nil) ?? children.first else { return nil }
            var childSize = c.measured
            let inner = CGSize(width: max(0, size.width - (margin?.horizontal ?? 0) - e.storedStyle.padding.horizontal),
                               height: max(0, size.height - (margin?.vertical ?? 0) - e.storedStyle.padding.vertical))
            switch e.kind {
            case .fits:
                let (choice, chosen) = measureFit(e, children, inner)
                c = children[choice]
                childSize = chosen
            case .zstack:
                childSize = self.size(c, inner)
            case .hstack, .button, .vstack:
                if rowBaseline, isFlexible(e, vertical: false) || children.contains(where: { isFlexible($0, vertical: false) }) {
                    return allocatedRowBaseline(e, children, inner, depth: depth).map { top + $0 }
                }
                if !e.baselineAligned {
                    var range = MeasureWidthRange.exact
                    _ = arrange(e, inner, place: false, range: &range)
                    childSize = c.measured
                }
            default:
                break
            }
            guard let b = firstBaseline(c, childSize, depth: depth + 1) else { return nil }
            if e.kind == .vstack { return top + columnStart(e, children, inner.height) + b }
            if e.kind == .list || e.kind == .fits { return top + b }
            if rowBaseline {
                var ascent = max(0, b)
                for x in children where x !== c && sharesBaseline(x) {
                    if x.kind == .circle, x.storedStyle.height?.isFinite != true,
                       e.kind == .hlist || !inner.width.isFinite || !isFlexible(x, vertical: false) {
                        let width = e.kind == .hlist ? .infinity : percentMain(x, vertical: false, inner.width)
                        ascent = max(ascent, self.size(x, CGSize(width: width, height: inner.height)).height)
                    } else {
                        let size = self.size(x, height: inner.height)
                        ascent = max(ascent, firstBaseline(x, size, depth: depth + 1) ?? size.height)
                    }
                }
                return top + ascent
            }
            let a = c.storedStyle.alignSelfValue.map { Align($0, axis: 1) } ?? e.alignment(axis: 1)
            return top + offset(a, inner.height - childSize.height, overflow: e.storedStyle.alignsOverflow) + b
        default:
            return nil
        }
    }

    private struct RowProposal: Hashable {
        let row: ObjectIdentifier
        let width: CGFloat
        let height: CGFloat
    }

    private var baselineSlots: [RowProposal: [CGSize]]?

    private func allocatedRowBaseline(_ e: Element, _ children: [Element], _ inner: CGSize, depth: Int) -> CGFloat? {
        let key = RowProposal(row: ObjectIdentifier(e), width: inner.width, height: inner.height)
        let sizes: [CGSize]
        if let saved = baselineSlots?[key], saved.count == children.count {
            sizes = saved
        } else {
            var scratch = takeStackScratch(children.count)
            defer { scratchBuffers.append(scratch) }
            var range = MeasureWidthRange.exact
            let spacing = e.storedStyle.spacing ?? (e.kind == .button ? 6 : 8)
            _ = stack(e, children, inner, vertical: false, spacing: spacing, pass: .childSizes, origin: .zero,
                      range: &range, sizes: &scratch.sizes, indices: &scratch.indices, order: &scratch.order, priorities: &scratch.priorities, deferred: &scratch.deferred, baselines: &scratch.baselines)
            sizes = Array(scratch.sizes.prefix(children.count))
            baselineSlots?[key] = sizes
        }
        let first = children.firstIndex(where: sharesBaseline) ?? 0
        guard let baseline = firstBaseline(children[first], sizes[first], depth: depth + 1) else { return nil }
        var ascent = max(0, baseline)
        for i in children.indices where i != first && sharesBaseline(children[i]) {
            let size = sizes[i]
            ascent = max(ascent, firstBaseline(children[i], size, depth: depth + 1) ?? size.height)
        }
        return ascent
    }

    private func justifiedStart(_ e: Element, _ free: CGFloat) -> CGFloat {
        if e.storedStyle.alignsOverflow && free < -0.5 {
            switch e.storedStyle.justify {
            case "start", "top", "leading", "spaceBetween": return 0
            case "end", "bottom", "trailing": return free
            default: return center(free)
            }
        }
        guard free > 0.5 else { return 0 }
        switch e.storedStyle.justify {
        case "start", "top", "leading", "spaceBetween": return 0
        case "end", "bottom", "trailing": return free
        default: return center(free, pixel: e.storedStyle.pixelCenter, round: e.storedStyle.pixelCenter && e.storedStyle.roundCenter)
        }
    }

    private func columnStart(_ e: Element, _ children: [Element], _ height: CGFloat) -> CGFloat {
        guard height.isFinite, !children.contains(where: { isFlexible($0, vertical: true) }) else { return 0 }
        var used = (e.storedStyle.spacing ?? 8) * CGFloat(children.count - 1)
        for c in children { used += c.measured.height }
        return justifiedStart(e, height - used)
    }

    private func percentMain(_ c: Element, vertical: Bool, _ mainAvail: CGFloat) -> CGFloat {
        guard let box = c.storedStyle.layoutBox, (vertical ? box.height : box.width) != nil else { return .infinity }
        return mainAvail
    }

    private func arrange(_ e: Element, _ inner: CGSize, place: Bool, fixed: Bool = false, range: inout MeasureWidthRange, previousWidth: CGFloat = 0, previousHeight: CGFloat = 0) -> CGSize {
        let padding = e.storedStyle.padding
        let origin = CGPoint(x: padding.leading, y: padding.top)
        switch e.kind {
        case .vstack:
            let spacing = e.storedStyle.spacing ?? 8
            let children = e.layoutChildren
            if !bandsStacks, let first = children.first {
                if !place, inner.height == .infinity {
                    return measureColumn(e, children, inner, spacing: spacing, range: &range)
                }
                if place, !rightToLeft, children.count > 1, first.measured.width == inner.width,
                   placeNaturalColumn(children, inner, spacing: spacing, origin: origin) {
                    return inner
                }
            }
            return stack(e, inner, vertical: true, spacing: spacing, place: place, origin: origin, range: &range)
        case .list:
            return list(e, inner, place: place, origin: origin)
        case .hlist:
            return list(e, inner, place: place, origin: origin, horizontal: true)
        case .hstack, .button:
            return stack(e, inner, vertical: false, spacing: e.storedStyle.spacing ?? (e.kind == .button ? 6 : 8), place: place, origin: origin, range: &range)
        case .scene3D where e.storedStyle.scene3d != .null:
            if place, e.storedStyle.panel3d != .null {
                Element.forEachPanel3D(in: e) { p in
                    let s = self.size(p, CGSize(width: LayoutEngine.panel3DWidth, height: .infinity))
                    self.place(p, CGRect(origin: .zero, size: s))
                }
            }
            return CGSize(width: inner.width.isFinite ? inner.width : 320, height: inner.height.isFinite ? inner.height : 320)
        case .zstack, .group, .conditional, .forEach, .bind, .scene3D:
            let children = e.layoutChildren
            guard !children.isEmpty else { return .zero }
            var scratch = takeScratch(children.count)
            defer { scratchBuffers.append(scratch) }
            return overlay(e, children, inner, place: place, fixed: fixed, origin: origin, range: &range, sizes: &scratch.sizes)
        case .fits:
            let children = e.layoutChildren
            guard !children.isEmpty else {
                if place, e.fitsChoice != 0 {
                    e.fitsChoice = 0
                    alternativeSwitchCount &+= 1
                }
                return .zero
            }
            let (choice, chosen) = measureFit(e, children, inner)
            if place {
                if e.fitsChoice != choice {
                    e.fitsChoice = choice
                    alternativeSwitchCount &+= 1
                }
                for (i, c) in children.enumerated() {
                    if i == choice {
                        let w = c.storedStyle.maxWidth == .infinity && inner.width.isFinite ? inner.width : min(chosen.width, inner.width.isFinite ? inner.width : chosen.width)
                        self.place(c, CGRect(x: origin.x, y: origin.y, width: w, height: chosen.height))
                    } else {
                        self.place(c, CGRect(x: origin.x, y: origin.y, width: 0, height: 0))
                    }
                }
            }
            return chosen
        case .segments:
            if let m = measurer.measureControl(e, maxWidth: inner.width) { return m }
            let count = CGFloat(max(1, e.storedStyle.stepCount))
            return CGSize(width: count * 68 + 6, height: e.storedStyle.compact ? 30 : 40)
        case .scroll:
            let prevScrollV = activeScrollV
            if visibleResizeOnly || visibleReflowOnly, inner.height.isFinite { activeScrollV = (e, inner.height) }
            defer { activeScrollV = prevScrollV }
            let children = e.layoutChildren
            let p = CGSize(width: inner.width, height: .infinity)
            var y: CGFloat = e.contentInsetTop
            var w: CGFloat = 0
            let priorOffset = e.scrollOffset.y
            let bottom = place && inner.height.isFinite && e.anchorsBottom
            if bottom {
                var total = e.contentInsetTop + e.contentInsetBottom
                var fills = false
                for c in children {
                    total += self.size(c, p).height
                    if (c.storedStyle.maxHeight ?? c.storedStyle.height) == .infinity { fills = true }
                }
                let lead = fills ? 0 : max(0, inner.height - total)
                y += lead
                e.contentLead = lead
            } else if place && e.contentLead != 0 {
                e.contentLead = 0
            }
            for c in children {
                let cs = self.size(c, p)
                let fillsViewport = (c.storedStyle.maxHeight ?? c.storedStyle.height) == .infinity && inner.height.isFinite
                let h = fillsViewport ? max(cs.height, inner.height - y - e.contentInsetBottom) : cs.height
                if place { self.place(c, CGRect(x: origin.x, y: origin.y + y, width: inner.width.isFinite ? max(cs.width, c.storedStyle.maxWidth == .infinity ? inner.width : cs.width) : cs.width, height: h)) }
                y += h
                w = max(w, cs.width)
            }
            let contentHeight = y + e.contentInsetBottom
            if place {
                let oldMax = max(0, e.contentSize.height - previousHeight)
                let over = e.elasticOffsets ? (priorOffset < 0 ? priorOffset : max(0, priorOffset - oldMax)) : 0
                e.contentSize = CGSize(width: w, height: contentHeight + padding.vertical)
                let maxY = max(0, e.contentSize.height - e.frame.height)
                if over < 0 {
                    e.scrollOffset.y = over
                } else if over > 0 {
                    e.scrollOffset.y = maxY + over
                } else if bottom && e.sticksToBottom {
                    e.scrollOffset.y = maxY
                } else {
                    e.scrollOffset.y = min(max(0, e.scrollOffset.y), maxY)
                    if bottom && e.scrollOffset.y >= maxY - 0.5 { e.sticksToBottom = true }
                }
            }
            return CGSize(width: inner.width.isFinite ? inner.width : w, height: inner.height.isFinite ? inner.height : contentHeight)
        case .hscroll where e.storedStyle.pager:
            return pager(e, inner, place: place, origin: origin)
        case .hscroll:
            let prevScrollH = activeScrollH
            if visibleResizeOnly, inner.width.isFinite { activeScrollH = (e, inner.width) }
            defer { activeScrollH = prevScrollH }
            let children = e.layoutChildren
            let p = CGSize(width: .infinity, height: inner.height)
            var x: CGFloat = 0
            var h: CGFloat = 0
            let mirrored = place && e.storedDirection & Element.directionRTL != 0
            let oldContentWidth = e.contentSize.width
            let keep = place && e.frame.width < previousWidth ? visibleReveal(in: e, width: previousWidth) : nil
            if mirrored {
                var total: CGFloat = 0
                for c in children { total += self.size(c, p).width }
                e.contentSize.width = total + e.storedStyle.padding.horizontal
            }
            for c in children {
                let cs = self.size(c, p)
                let ch = c.storedStyle.maxHeight == .infinity && inner.height.isFinite ? inner.height : cs.height
                if place { self.place(c, CGRect(x: origin.x + x, y: origin.y, width: cs.width, height: ch)) }
                x += cs.width
                h = max(h, ch)
            }
            if place {
                e.contentSize = CGSize(width: x + e.storedStyle.padding.horizontal, height: (inner.height.isFinite ? inner.height : h) + e.storedStyle.padding.vertical)
                let maxX = max(0, e.contentSize.width - e.frame.width)
                if mirrored {
                    let oldMaxX = max(0, oldContentWidth - previousWidth)
                    e.scrollOffset.x = oldContentWidth == 0 ? maxX : e.scrollOffset.x + (maxX - oldMaxX)
                }
                reveal(e, maxX: maxX, keeping: keep)
                e.scrollOffset.x = min(max(0, e.scrollOffset.x), maxX)
                e.scrollOffset.y = 0
            }
            return CGSize(width: inner.width.isFinite ? inner.width : x, height: inner.height.isFinite ? inner.height : h)
        case .grid:
            return grid(e, inner, place: place, origin: origin)
        case .wrap:
            return wrap(e, inner, place: place, origin: origin)
        case .text:
            let r = measureText(e, inner.width)
            if r.width < inner.width, !e.textMeasureWidth.isNaN,
               LayoutEngine.acceptsRange(e), LayoutEngine.canReuseTextWidth(e), measurer.textBrokeLines(e) == false {
                if inner.width.isFinite { range = .narrower }
                if e.parent != nil, !e.textMeasureWidth.isNaN { e.textMeasureWidth = LayoutEngine.textWidthKey(r.width) }
            }
            if !e.needsLayout && !e.subtreeNeedsLayout { keepTextPlaceable(e, r, inner.width) }
            return r
        case .image:
            guard place, LayoutEngine.fillsBox(e) else { return measurer.imageSize(e) }
            measurer.imagePlaced(e)
            return inner
        case .media:
            if e.storedStyle.height == nil, let m = measurer.measureControl(e, maxWidth: inner.width) { return m }
            return .zero
        case .spacer, .svg:
            return .zero
        case .divider:
            return e.isInRow ? CGSize(width: 1, height: inner.height.isFinite ? inner.height : 16) : CGSize(width: inner.width.isFinite ? inner.width : 0, height: 1)
        case .toggle:
            return CGSize(width: 44, height: 24)
        case .spinner:
            return CGSize(width: 20, height: 20)
        case .radialProgress, .infiniteProgress, .voiceBlob:
            return CGSize(width: 40, height: 40)
        case .waveform:
            return CGSize(width: inner.width.isFinite ? inner.width : 200, height: 34)
        case .storyRing:
            return CGSize(width: 40, height: 40)
        case .glassWave:
            let wave = LoomGlassWaveSpec(e.storedStyle.glassWave)
            return CGSize(width: wave.disc != nil ? wave.height : inner.width.isFinite ? inner.width : 200, height: wave.height)
        case .fireTimer:
            return CGSize(width: 50, height: 50)
        case .pieChart:
            return CGSize(width: inner.width.isFinite ? inner.width : 200, height: 200)
        case .chart:
            let w = inner.width.isFinite ? inner.width : 320
            if let m = measurer.measureControl(e, maxWidth: w) { return m }
            if e.storedStyle.chartOptions != .null {
                let opts = ChartOptions.parse(e.storedStyle.chartOptions)
                if !opts.error.isEmpty { return CGSize(width: w, height: 338) }
                if opts.loading {
                    return CGSize(width: w, height: ChartLegendLayout.skeletonHeight(width: w, seriesCount: opts.skeletonSeries))
                }
            }
            return CGSize(width: w, height: ChartLegendLayout.chartPlotHeight)
        case .chartPreview:
            return CGSize(width: inner.width.isFinite ? inner.width : 320, height: ChartLegendLayout.previewHeight)
        case .chartLegend:
            let w = inner.width.isFinite ? inner.width : 320
            if let m = measurer.measureControl(e, maxWidth: w) { return m }
            let titles = ChartLegendLayout.titles(from: e.storedStyle.series)
            return CGSize(width: w, height: ChartLegendLayout.frames(width: w, titles: titles).height)
        case .searchField:
            return CGSize(width: inner.width.isFinite ? inner.width : 200, height: 30)
        case .timePicker:
            return CGSize(width: 120, height: 30)
        case .colorPicker:
            return CGSize(width: inner.width.isFinite ? inner.width : 350, height: 122)
        case .codeField:
            return CGSize(width: CGFloat(e.storedStyle.columns) * 48 + 12, height: 40)
        case .keyEntry:
            return CGSize(width: inner.width.isFinite ? inner.width : 100, height: inner.height.isFinite ? inner.height : 30)
        case .tokenField:
            let w = inner.width.isFinite ? inner.width : 200
            return measurer.measureControl(e, maxWidth: w) ?? CGSize(width: w, height: 30)
        case .slider:
            return CGSize(width: inner.width.isFinite ? inner.width : 160, height: 22)
        case .stepSlider:
            if let m = measurer.measureControl(e, maxWidth: inner.width) { return m }
            return CGSize(width: inner.width.isFinite ? inner.width : 160, height: max(0, (e.storedStyle.stepsTitled ? 70 : 40) - e.storedStyle.padding.vertical))
        case .progress:
            return CGSize(width: inner.width.isFinite ? inner.width : 160, height: 6)
        case .textField:
            if let m = measurer.measureControl(e, maxWidth: inner.width) { return m }
            return CGSize(width: inner.width.isFinite ? inner.width : 200, height: 28)
        case .rect, .circle, .particles:
            let w = inner.width.isFinite ? inner.width : 0
            let h = inner.height.isFinite ? inner.height : 0
            if e.kind == .circle, e.storedStyle.width == nil || e.storedStyle.height == nil {
                let diameter = inner.width.isFinite ? min(w, h == 0 ? w : h) : h
                return CGSize(width: diameter, height: diameter)
            }
            return CGSize(width: w, height: h)
        }
    }

    private func overlay(_ e: Element, _ children: [Element], _ inner: CGSize, place: Bool, fixed: Bool, origin: CGPoint, range: inout MeasureWidthRange, sizes: inout [CGSize]) -> CGSize {
        var size = CGSize.zero
        var i = 0
        let boxed = fixed || (place && inner.width.isFinite && inner.height.isFinite)
        Element.withEach(children) { c in
            defer { i += 1 }
            if c.storedStyle.maskContent { sizes[i] = .zero; return }
            let cs = boxed && c.awaitsMeasure && LayoutEngine.isFillingPicture(c) ? inner : self.size(c, inner)
            sizes[i] = cs
            size.width = max(size.width, cs.width)
            size.height = max(size.height, cs.height)
        }
        if !place, size.width < inner.width, inner.width.isFinite, LayoutEngine.canNarrowBox(e, children, inner.width) {
            range = .narrower
        }
        if place {
            let ax = e.alignment(axis: 0)
            let ay = e.alignment(axis: 1)
            let box = CGSize(width: inner.width.isFinite ? inner.width : size.width, height: inner.height.isFinite ? inner.height : size.height)
            let round = e.storedStyle.pixelCenter && e.storedStyle.roundCenter
            let roundX = e.storedStyle.pixelCenter && e.storedStyle.roundCenterX
            let overflow = e.storedStyle.alignsOverflow
            for (c, cs) in zip(children, sizes) {
                if c.storedStyle.maskContent {
                    _ = self.size(c, box)
                    self.place(c, CGRect(origin: origin, size: box))
                    continue
                }
                let w = c.storedStyle.maxWidth == .infinity ? box.width : min(cs.width, inner.width.isFinite ? max(cs.width, 0) : cs.width)
                let h = c.storedStyle.maxHeight == .infinity ? box.height : cs.height
                let exact = fractionalFrames && c.storedStyle.fractionalFrame
                if let own = c.storedStyle.alignSelfValue {
                    self.place(c, CGRect(x: origin.x + offset(Align(own, axis: 0), inner.width - w, exact: exact, overflow: overflow), y: origin.y + offset(Align(own, axis: 1), inner.height - h, exact: exact, overflow: overflow), width: w, height: h))
                    continue
                }
                let availableY = inner.height - h
                let y: CGFloat
                if roundX, ay == .center, availableY.isFinite, !exact {
                    y = availableY - (availableY / 2 * scale).rounded(.down) / scale
                } else {
                    y = offset(ay, availableY, round: round, exact: exact, overflow: overflow)
                }
                self.place(c, CGRect(x: origin.x + offset(ax, inner.width - w, round: round || roundX, exact: exact, overflow: overflow), y: origin.y + y, width: w, height: h))
            }
        }
        return size
    }

    static func pageSlot(_ page: Int, selected: Int) -> Int {
        selected + max(-1, min(1, page - selected))
    }

    public static func pagerRest(_ e: Element, page: Int, width: CGFloat) -> CGFloat {
        CGFloat(e.rightToLeft ? max(0, e.pageCount - 1 - page) : page) * width
    }

    public static func pagerScroll(_ e: Element, page: Int, offset: CGFloat, width: CGFloat) -> CGFloat {
        e.rightToLeft ? pagerRest(e, page: page, width: width) + offset : CGFloat(page) * width - offset
    }

    private func pager(_ e: Element, _ inner: CGSize, place: Bool, origin: CGPoint) -> CGSize {
        let pages = e.layoutChildren
        var natural = CGSize.zero
        if !inner.width.isFinite || !inner.height.isFinite {
            if !e.measuresPages {
                e.measuresPages = true
                releaseHeldLayouts(in: e)
            }
            for c in pages {
                let cs = size(c, inner)
                natural = CGSize(width: max(natural.width, cs.width), height: max(natural.height, cs.height))
            }
        }
        let w = inner.width.isFinite ? inner.width : natural.width
        let h = inner.height.isFinite ? inner.height : natural.height
        guard place else { return CGSize(width: w, height: h) }
        if e.pagerShown >= pages.count || e.pagerKeep >= pages.count {
            e.pagerShown = -1
            e.pagerKeep = -1
            e.pagerOffset = 0
            e.revealAnimationFrom = .nan
            e.setPagerShift(0)
            e.scrollOffset = .zero
            e.contentSize = .zero
        }
        guard !pages.isEmpty else { return CGSize(width: w, height: h) }
        let selected = e.selectedPage
        let shown = e.pagerShown
        let rtl = e.rightToLeft
        let last = pages.count - 1
        if shown >= 0, shown != selected {
            let slot = LayoutEngine.pageSlot(shown, selected: selected)
            if e.revealAnimationFrom.isNaN {
                let from = rtl ? CGFloat(last - slot) * w + e.pagerOffset : CGFloat(slot) * w - e.pagerOffset
                e.revealAnimationFrom = from
                e.setPagerShift(from - e.scrollOffset.x)
            } else {
                let shift = CGFloat(rtl ? shown - slot : slot - shown) * w
                e.revealAnimationFrom += shift
                e.setPagerShift(shift)
            }
            e.pagerKeep = shown
            e.pagerOffset = 0
        }
        e.pagerShown = selected
        let proposal = CGSize(width: w, height: h)
        for (i, c) in pages.enumerated() {
            let index = LayoutEngine.pageSlot(i, selected: selected)
            let slot = CGRect(origin: CGPoint(x: origin.x + CGFloat(rtl ? last - index : index) * w, y: origin.y), size: proposal)
            if holdsHiddenPages, !e.measuresPages, !e.pageAttached(c) {
                parkHiddenPage(e, c, slot)
                continue
            }
            if visibleResizeOnly, !e.pageAttached(c), deferDetachedPage(c, slot) { continue }
            if c.resizeDeferred { c.resizeDeferred = false }
            _ = size(c, proposal)
            self.place(c, slot)
        }
        e.contentSize = CGSize(width: CGFloat(pages.count) * w + e.storedStyle.padding.horizontal, height: h + e.storedStyle.padding.vertical)
        let maxX = max(0, e.contentSize.width - e.frame.width)
        e.scrollOffset = CGPoint(x: min(max(0, LayoutEngine.pagerScroll(e, page: selected, offset: e.pagerOffset, width: w)), maxX), y: 0)
        return CGSize(width: w, height: h)
    }

    private func noteParkedPager(_ pager: Element) {
        let link = pager.link
        guard parkedPagerIDs.insert(ObjectIdentifier(link)).inserted else { return }
        parkedPagers.append(link)
    }

    private func revealPendingPagerPages(in root: Element) {
        guard !parkedPagers.isEmpty else { return }
        parkedPagers.removeAll { link in
            let id = ObjectIdentifier(link)
            guard let pager = link.element, pager.topmostParent === root, pager.isPager, !pager.measuresPages else {
                parkedPagerIDs.remove(id)
                return true
            }
            if pager.layoutChildren.contains(where: { page in
                pager.pageAttached(page) && (page.measuredFor == nil || page.needsLayout || page.subtreeNeedsLayout || page.resizeDeferred)
            }) {
                pager.invalidateLayout()
            }
            let parked = pager.layoutChildren.contains { !pager.pageAttached($0) }
            if !parked { parkedPagerIDs.remove(id) }
            return !parked
        }
    }

    private func parkHiddenPage(_ pager: Element, _ c: Element, _ slot: CGRect) {
        noteParkedPager(pager)
        let target = c.storedStyle.margin.map { m in CGRect(x: slot.minX + m.leading, y: slot.minY + m.top, width: max(0, slot.width - m.horizontal), height: max(0, slot.height - m.vertical)) } ?? slot
        if c.frame.size != target.size {
            c.needsLayout = true
            c.subtreeNeedsLayout = true
            c.measuredFor = nil
            if c.frame.size != .zero { c.resizeDeferred = true }
        }
        if c.frame != target {
            if c.frame.origin != target.origin { noteMove(c, to: target.origin) }
            c.frame = target
            c.dirty.insert(.moved)
            touch(c)
        }
    }

    private func deferDetachedPage(_ c: Element, _ slot: CGRect) -> Bool {
        let target = c.storedStyle.margin.map { m in CGRect(x: slot.minX + m.leading, y: slot.minY + m.top, width: max(0, slot.width - m.horizontal), height: max(0, slot.height - m.vertical)) } ?? slot
        guard c.frame.size != .zero, c.frame.size != target.size else { return false }
        markDeferred(c)
        if c.frame.origin != target.origin {
            noteMove(c, to: target.origin)
            c.frame.origin = target.origin
            c.dirty.insert(.moved)
            touch(c)
        }
        return true
    }

    private func visibleReveal(in e: Element, width: CGFloat) -> Element? {
        guard let id = e.revealed.id, !id.isEmpty, id == e.style.text,
              let target = LayoutEngine.descendant(of: e, id: id) else { return nil }
        let f = revealFrame(target, in: e)
        let x = e.scrollOffset.x
        return f.width > 0 && f.minX >= x - 0.5 && f.maxX <= x + width + 0.5 ? target : nil
    }

    private func revealFrame(_ target: Element, in e: Element) -> CGRect {
        var f = target.frame
        var p = target.layoutParent
        while let x = p, x !== e {
            f = f.offsetBy(dx: x.frame.minX, dy: 0)
            p = x.layoutParent
        }
        return f
    }

    private func reveal(_ e: Element, maxX: CGFloat, keeping target: Element?) {
        let id = e.style.text
        let content = e.contentSize.width
        let last = e.revealed
        if id.isEmpty {
            if let lastID = last.id, !lastID.isEmpty { e.revealed = (id, content) }
            return
        }
        let viewport = e.frame.width
        if last.id == id, last.width == content {
            if let target {
                let f = revealFrame(target, in: e)
                e.scrollOffset.x = min(f.minX, max(e.scrollOffset.x, f.maxX - viewport))
            }
            return
        }
        guard viewport > 0, let target = LayoutEngine.descendant(of: e, id: id) else { return }
        e.revealed = (id, content)
        guard content >= viewport else { return }
        let f = revealFrame(target, in: e)
        let visible = e.scrollOffset.x
        let offset: CGFloat
        if e.storedStyle.justify == "center" {
            offset = min(max(f.midX - viewport / 2, 0), maxX)
            guard offset != visible else { return }
            if last.id != nil { e.revealAnimationFrom = visible }
        } else {
            if f.minX >= visible - 0.5 && f.maxX <= visible + viewport + 0.5 { return }
            var x = f.minX
            if f.width <= viewport {
                x = f.maxX > viewport / 2 ? f.minX - ((viewport - f.width) / 2).rounded(.down) : 0
            }
            offset = min(max(x, 0), maxX).rounded()
            guard offset != visible else { return }
        }
        e.scrollOffset.x = offset
        var q: Element? = e
        while let y = q { y.touched = true; q = y.parent }
    }

    static func descendant(of e: Element, id: String) -> Element? {
        for c in e.layoutChildren {
            if c.storedStyle.id == id { return c }
            if let d = descendant(of: c, id: id) { return d }
        }
        return nil
    }

    private func center(_ free: CGFloat, pixel: Bool = false, round: Bool = false) -> CGFloat {
        let unit = interfaceScale != 1 || (pixel && !round) ? max(1, scale) : 1
        return (free / 2 * unit).rounded(round ? .toNearestOrAwayFromZero : .down) / unit
    }

    private func offset(_ a: Align, _ free: CGFloat, pixel: Bool = false, round: Bool = false, exact: Bool = false, overflow: Bool = false) -> CGFloat {
        guard free.isFinite else { return 0 }
        if free < 0 {
            guard overflow else { return 0 }
            switch a {
            case .start, .stretch: return 0
            case .center: return exact ? free / 2 : center(free)
            case .end: return free
            }
        }
        guard free > 0 else { return 0 }
        switch a {
        case .start, .stretch: return 0
        case .center: return exact ? free / 2 : center(free, pixel: pixel, round: round)
        case .end: return free
        }
    }

    private func columnBand(_ e: Element, _ children: [Element]) -> (lo: CGFloat, hi: CGFloat)? {
        let s = e.storedStyle
        guard s.height == nil, s.minHeight == nil, s.maxHeight == nil, s.layoutBox?.height == nil, s.aspect == nil, let band = visibleBand(e, horizontal: false) else { return nil }
        for c in children where c.storedStyle.layoutBox?.height != nil || isFlexible(c, vertical: true) { return nil }
        return band
    }

    private static func acceptsRange(_ e: Element) -> Bool {
        e.storedStyle.width == nil && e.storedStyle.maxWidth == nil &&
        e.storedStyle.aspect == nil && e.storedStyle.layoutBox == nil
    }

    private static func canNarrowBox(_ e: Element, _ children: [Element], _ innerWidth: CGFloat) -> Bool {
        guard acceptsRange(e) else { return false }
        if !e.bit(Element.measuredBit), e.frame.width - e.storedStyle.padding.horizontal == innerWidth,
           e.parent == nil { return false }
        return children.allSatisfy { child in
            child.widthRange != .exact || (child.storedStyle.width?.isFinite == true && child.storedStyle.layoutBox == nil)
        }
    }

    private struct Scratch {
        var sizes: [CGSize] = []
        var indices: [Int] = []
        var order: [Int] = []
        var priorities: [CGFloat] = []
        var deferred: [Bool] = []
        var baselines: [CGFloat] = []
    }

    private var scratchBuffers: [Scratch] = []
    private var lazyPlacements: [(Element, Int, CGFloat, CGFloat)] = []
    private var lazyChanged: [(Int, CGFloat)] = []
    private var lazyProcessed: [Element] = []

    private func takeScratch(_ count: Int) -> Scratch {
        var scratch = scratchBuffers.popLast() ?? Scratch()
        if scratch.sizes.count < count { scratch.sizes = Array(repeating: .zero, count: count) }
        return scratch
    }

    private func measureColumn(_ e: Element, _ children: [Element], _ inner: CGSize,
                               spacing: CGFloat, range: inout MeasureWidthRange) -> CGSize {
        var height = CGFloat(children.count - 1) * spacing
        var width: CGFloat = 0
        Element.withEach(children) { child in
            let answer = size(child, inner)
            width = max(width, answer.width)
            height += answer.height
        }
        if width < inner.width, inner.width.isFinite, LayoutEngine.canNarrowBox(e, children, inner.width) {
            range = .narrower
        }
        return CGSize(width: width, height: height)
    }

    private func placeNaturalColumn(_ children: [Element], _ inner: CGSize, spacing: CGFloat, origin: CGPoint) -> Bool {
        let proposal = CGSize(width: inner.width, height: .infinity)
        var scratch = takeScratch(children.count)
        defer { scratchBuffers.append(scratch) }
        var height = CGFloat(children.count - 1) * spacing
        var i = 0
        Element.withEach(children) { child in
            guard i >= 0, child.measuredFor == proposal, child.measured.width == inner.width,
                  child.storedDirection == 0, child.storedStyle.layoutBox == nil,
                  !isFlexible(child, vertical: true) else { i = -1; return }
            scratch.sizes[i] = child.measured
            height += child.measured.height
            i += 1
        }
        guard i == children.count, height == inner.height else { return false }
        var y = origin.y
        i = 0
        Element.withEach(children) { child in
            let frame = CGRect(x: origin.x, y: y, width: inner.width, height: scratch.sizes[i].height)
            if child.needsLayout || child.subtreeNeedsLayout || child.frame.size != frame.size {
                place(child, frame)
            } else if child.frame.origin != frame.origin {
                markMoved(child, to: frame.origin)
                child.frame = frame
            }
            y += frame.height + spacing
            i += 1
        }
        return true
    }

    private enum StackPass {
        case childSizes, measure, place
    }

    private func takeStackScratch(_ count: Int) -> Scratch {
        var scratch = takeScratch(count)
        if scratch.indices.count < count { scratch.indices = Array(repeating: 0, count: count) }
        return scratch
    }

    @inline(never)
    private func stack(_ e: Element, _ inner: CGSize, vertical: Bool, spacing: CGFloat, place: Bool, origin: CGPoint, range: inout MeasureWidthRange) -> CGSize {
        let children = e.layoutChildren
        guard !children.isEmpty else { return .zero }
        var scratch = takeStackScratch(children.count)
        defer { scratchBuffers.append(scratch) }
        let startsBaselinePass = !vertical && e.baselineAligned && baselineSlots == nil
        if startsBaselinePass { baselineSlots = [:] }
        defer { if startsBaselinePass { baselineSlots = nil } }
        let pass: StackPass = place ? .place : .measure
        if vertical {
            return stack(e, children, inner, vertical: true, spacing: spacing, pass: pass, origin: origin, range: &range, sizes: &scratch.sizes, indices: &scratch.indices, order: &scratch.order, priorities: &scratch.priorities, deferred: &scratch.deferred, baselines: &scratch.baselines)
        }
        return stack(e, children, inner, vertical: false, spacing: spacing, pass: pass, origin: origin, range: &range, sizes: &scratch.sizes, indices: &scratch.indices, order: &scratch.order, priorities: &scratch.priorities, deferred: &scratch.deferred, baselines: &scratch.baselines)
    }

    @inline(__always)
    private func stack(_ e: Element, _ children: [Element], _ inner: CGSize, vertical: Bool, spacing: CGFloat, pass: StackPass, origin: CGPoint, range: inout MeasureWidthRange, sizes: inout [CGSize], indices: inout [Int], order: inout [Int], priorities: inout [CGFloat], deferred: inout [Bool], baselines: inout [CGFloat]) -> CGSize {
        let place = pass == .place
        let mainAvail = vertical ? inner.height : inner.width
        let crossAvail = vertical ? inner.width : inner.height
        let totalSpacing = spacing * CGFloat(children.count - 1)
        var flexCount = 0
        var used: CGFloat = totalSpacing
        var percentFill = false

        func proposal(main: CGFloat) -> CGSize {
            vertical ? CGSize(width: crossAvail, height: main) : CGSize(width: main, height: crossAvail)
        }
        func main(_ s: CGSize) -> CGFloat { vertical ? s.height : s.width }

        func addFlexible(_ index: Int) {
            sizes[index] = .zero
            indices[flexCount] = index
            flexCount += 1
        }

        let count = children.count
        var idealFitsAt: (fixed: CGFloat, ideal: CGFloat)?
        let band = vertical && bandsStacks ? columnBand(e, children) : nil
        var anyDeferred = false
        if vertical || !mainAvail.isFinite {
            var i = 0
            if let b = band {
                if deferred.count < count {
                    deferred = [Bool](repeating: false, count: count)
                } else {
                    for idx in 0..<count { deferred[idx] = false }
                }
                var y: CGFloat = 0
                Element.withEach(children) { c in
                    defer { i += 1 }
                    if mainAvail.isFinite && isFlexible(c, vertical: vertical) { addFlexible(i); return }
                    if c.frame != .zero, c.kind != .spacer {
                        let margin = c.storedStyle.margin
                        let length = c.frame.height + (margin?.vertical ?? 0)
                        if y + length < b.lo || y > b.hi {
                            sizes[i] = CGSize(width: min(c.frame.width + (margin?.horizontal ?? 0), crossAvail), height: length)
                            deferred[i] = true
                            anyDeferred = true
                            used += length
                            y += length + spacing
                            return
                        }
                    }
                    let pm = percentMain(c, vertical: vertical, mainAvail)
                    if pm.isFinite { percentFill = true }
                    sizes[i] = size(c, proposal(main: pm))
                    used += main(sizes[i])
                    y += main(sizes[i]) + spacing
                }
                if anyDeferred { markDeferred(e) }
            } else {
                Element.withEach(children) { c in
                    defer { i += 1 }
                    if mainAvail.isFinite && isFlexible(c, vertical: vertical) { addFlexible(i); return }
                    let pm = percentMain(c, vertical: vertical, mainAvail)
                    if pm.isFinite { percentFill = true }
                    sizes[i] = size(c, proposal(main: pm))
                    used += main(sizes[i])
                }
            }
        } else {
            var shrinkCount = 0
            func shrinkable(_ k: Int) -> Int { indices[count - 1 - k] }
            var i = 0
            Element.withEach(children) { c in
                defer { i += 1 }
                if isFlexible(c, vertical: false) { addFlexible(i); return }
                if isRigid(c) {
                    let pm = percentMain(c, vertical: false, mainAvail)
                    if pm.isFinite { percentFill = true }
                    sizes[i] = size(c, proposal(main: pm))
                    used += sizes[i].width
                } else {
                    indices[count - 1 - shrinkCount] = i
                    shrinkCount += 1
                }
            }
            var idealSum: CGFloat = 0
            for k in 0..<shrinkCount {
                let i = shrinkable(k)
                let w = size(children[i], proposal(main: .infinity)).width
                sizes[i].width = w
                idealSum += w
            }
            let left = max(0, mainAvail - used)
            if idealSum <= left || (idealSum - left <= mainAvail.ulp * 4 && used != used.rounded()) {
                if !place, flexCount == 0, !percentFill, !e.baselineAligned, LayoutEngine.acceptsRange(e) {
                    idealFitsAt = (used, idealSum)
                }
                for k in 0..<shrinkCount {
                    let i = shrinkable(k)
                    sizes[i] = size(children[i], proposal(main: sizes[i].width))
                    used += sizes[i].width
                }
            } else if shrinkCount == 1 {
                let i = shrinkable(0)
                sizes[i] = size(children[i], proposal(main: min(sizes[i].width, left.rounded(.down))))
                used += sizes[i].width
            } else if shrinkCount == 2 {
                let a = shrinkable(0), b = shrinkable(1)
                let pa = children[a].layoutPriority, pb = children[b].layoutPriority
                let reversed = pa != pb ? pb > pa : sizes[b].width < sizes[a].width
                let first = reversed ? b : a, second = reversed ? a : b
                let share = pa > pb || pb > pa ? left : (left / 2).rounded(.down)
                sizes[first] = size(children[first], proposal(main: min(sizes[first].width, share)))
                used += sizes[first].width
                let rest = (left - sizes[first].width).rounded(.down)
                sizes[second] = size(children[second], proposal(main: min(sizes[second].width, rest)))
                used += sizes[second].width
            } else {
                var remaining = left
                order.removeAll(keepingCapacity: true)
                if order.capacity < shrinkCount { order.reserveCapacity(shrinkCount) }
                for idx in 0..<shrinkCount { order.append(idx) }
                order.sort {
                    let a = children[shrinkable($0)].layoutPriority, b = children[shrinkable($1)].layoutPriority
                    return a != b ? a > b : sizes[shrinkable($0)].width < sizes[shrinkable($1)].width
                }
                var count = order.count
                func priorityAt(_ position: Int) -> CGFloat { children[shrinkable(order[position])].layoutPriority }
                var grouped = true
                var position = 0
                while grouped && position < order.count {
                    let p = priorityAt(position)
                    if p.isNaN || (position > 0 && priorityAt(position - 1) < p) { grouped = false }
                    position += 1
                }
                if !grouped {
                    priorities.removeAll(keepingCapacity: true)
                    for idx in 0..<order.count {
                        let p = priorityAt(idx)
                        if !p.isNaN { priorities.append(p) }
                    }
                    priorities.sort()
                }
                var groupEnd = 0
                position = 0
                for k in order {
                    defer { position += 1 }
                    let i = shrinkable(k)
                    let priority = children[i].layoutPriority
                    let lowerRest: Int
                    if grouped {
                        if position == groupEnd {
                            groupEnd += 1
                            while groupEnd < order.count && priorityAt(groupEnd) == priority { groupEnd += 1 }
                        }
                        lowerRest = order.count - groupEnd
                    } else if priority.isNaN {
                        lowerRest = 0
                    } else {
                        var lo = 0, hi = priorities.count
                        while lo < hi {
                            let mid = (lo + hi) / 2
                            if priorities[mid] < priority { lo = mid + 1 } else { hi = mid }
                        }
                        lowerRest = min(lo, count - 1)
                    }
                    let share = lowerRest > 0 && lowerRest == count - 1 ? remaining : (remaining / CGFloat(count - lowerRest)).rounded(.down)
                    sizes[i] = size(children[i], proposal(main: min(sizes[i].width, share)))
                    remaining -= sizes[i].width
                    used += sizes[i].width
                    count -= 1
                }
            }
        }

        if mainAvail.isFinite && flexCount > 0 {
            func weight(_ c: Element) -> CGFloat { max(c.storedStyle.grow, c.kind == .spacer || c.storedStyle.grow == 0 ? 1 : 0) }
            func limit(_ c: Element) -> CGFloat {
                guard let cap = vertical ? c.storedStyle.maxHeight : c.storedStyle.maxWidth else { return .infinity }
                let margin = c.storedStyle.margin
                return cap + ((vertical ? margin?.vertical : margin?.horizontal) ?? 0)
            }
            func floorLength(_ c: Element) -> CGFloat {
                guard let least = vertical ? c.storedStyle.minHeight : c.storedStyle.minWidth else { return 0 }
                let margin = c.storedStyle.margin
                return min(least + ((vertical ? margin?.vertical : margin?.horizontal) ?? 0), limit(c))
            }
            var total: CGFloat = 0
            for k in 0..<flexCount { total += weight(children[indices[k]]) }
            var free = max(0, mainAvail - used)
            var checked = 0
            while checked != flexCount {
                checked = flexCount
                var excess: CGFloat = 0
                for k in 0..<checked {
                    let c = children[indices[k]]
                    let share = free * weight(c) / total
                    excess += min(max(share, floorLength(c)), limit(c)) - share
                }
                var open = 0
                for k in 0..<checked {
                    let i = indices[k]
                    let c = children[i]
                    let w = weight(c)
                    let length = excess > 0 ? floorLength(c) : limit(c)
                    if excess > 0 ? length > free * w / total : length <= free * w / total {
                        let s = size(c, proposal(main: length))
                        let m = excess > 0 && c.kind != .spacer ? max(main(s), length) : length
                        sizes[i] = vertical ? CGSize(width: s.width, height: m) : CGSize(width: m, height: s.height)
                        free = max(0, free - m)
                        total -= w
                        continue
                    }
                    indices[open] = i
                    open += 1
                }
                flexCount = open
            }
            let ceilShares = e.storedStyle.ceilShares
            let unit: CGFloat = e.storedStyle.pixelShares || interfaceScale != 1 ? max(1, scale) : 1
            let free0 = free, total0 = total
            for k in 0..<flexCount where total > 0 {
                let i = indices[k]
                let w = weight(children[i])
                let share = ceilShares ? (free0 * w / total0).rounded(.up) : (free * w / total * unit).rounded(.down) / unit
                let s = size(children[i], proposal(main: share))
                let m = min(limit(children[i]), children[i].kind == .spacer ? share : max(main(s), share))
                sizes[i] = vertical ? CGSize(width: s.width, height: m) : CGSize(width: m, height: s.height)
                free = max(0, free - m)
                total -= w
            }
        }

        if pass == .childSizes { return .zero }
        var sum: CGFloat = 0
        var cross: CGFloat = 0
        var j = 0
        while j < count {
            sum += main(sizes[j])
            cross = max(cross, vertical ? sizes[j].width : sizes[j].height)
            j += 1
        }
        if mainAvail.isFinite { used = totalSpacing + sum }
        if let fit = idealFitsAt, fit.ideal <= max(0, used - fit.fixed) {
            range = .idealRow
        } else if vertical, !place, band == nil, cross < crossAvail, crossAvail.isFinite,
                  LayoutEngine.canNarrowBox(e, children, inner.width) {
            range = .narrower
        }
        var contentMain = used
        if percentFill, used < mainAvail { contentMain = mainAvail }
        var hasBaselines = false
        var ascent: CGFloat = 0
        if !vertical, e.baselineAligned {
            if baselines.count < children.count {
                baselines = [CGFloat](repeating: 0, count: children.count)
            } else {
                for idx in 0..<children.count { baselines[idx] = 0 }
            }
            var descent: CGFloat = 0
            for (i, c) in children.enumerated() where sharesBaseline(c) {
                baselines[i] = firstBaseline(c, sizes[i], depth: 0) ?? sizes[i].height
                ascent = max(ascent, baselines[i])
                descent = max(descent, sizes[i].height - baselines[i])
            }
            hasBaselines = true
            cross = max(cross, ascent + descent)
        }

        if place {
            let align = e.alignment(axis: vertical ? 0 : 1)
            let crossBox = crossAvail.isFinite ? crossAvail : cross
            let free = mainAvail.isFinite ? mainAvail - used : 0
            var pos: CGFloat = 0
            var gap = spacing
            let overflow = e.storedStyle.alignsOverflow
            if flexCount == 0 && !anyDeferred {
                pos = justifiedStart(e, free)
                if free > 0.5, e.storedStyle.justify == "spaceBetween", children.count > 1 { gap += free / CGFloat(children.count - 1) }
            }
            let pixel = e.storedStyle.pixelCenter
            let roundCenter = pixel && e.storedStyle.roundCenter
            var i = 0
            Element.withEach(children) { c in
                var s = sizes[i]
                i += 1
                if anyDeferred, deferred[i - 1] {
                    c.needsLayout = true
                    c.subtreeNeedsLayout = true
                    pos += s.height + gap
                    return
                }
                let own = c.storedStyle.alignSelfValue.map { Align($0, axis: vertical ? 0 : 1) } ?? align
                let fill = own == .stretch || (vertical ? c.storedStyle.maxWidth : c.storedStyle.maxHeight) == .infinity || c.kind == .divider && !limitsCross(c, vertical: vertical)
                if vertical {
                    if fill { s.width = crossBox }
                    let x = offset(own, crossBox - s.width, pixel: pixel, round: roundCenter, exact: fractionalFrames && c.storedStyle.fractionalFrame, overflow: overflow)
                    let r = CGRect(x: origin.x + x, y: origin.y + pos, width: s.width, height: s.height)
                    if !LayoutEngine.settled(c, r) { self.place(c, r) }
                    pos += s.height + gap
                } else if hasBaselines, sharesBaseline(c) {
                    self.place(c, CGRect(x: origin.x + pos, y: origin.y + ascent - baselines[i - 1], width: s.width, height: s.height))
                    pos += s.width + gap
                } else {
                    if fill { s.height = crossBox }
                    let y = offset(own, crossBox - s.height, pixel: pixel, round: roundCenter, exact: fractionalFrames && c.storedStyle.fractionalFrame, overflow: overflow)
                    let r = CGRect(x: origin.x + pos, y: origin.y + y, width: s.width, height: s.height)
                    if !LayoutEngine.settled(c, r) { self.place(c, r) }
                    pos += s.width + gap
                }
            }
        }
        return vertical ? CGSize(width: cross, height: contentMain) : CGSize(width: contentMain, height: cross)
    }

    private func list(_ e: Element, _ inner: CGSize, place: Bool, origin: CGPoint, horizontal: Bool = false) -> CGSize {
        if !horizontal && e.storedStyle.gridMode {
            if e.children.count == 1, let c = e.children.first, c.isLazy, !c.storedStyle.hidden { return lazyGrid(e, c, inner, place: place, origin: origin) }
            return eagerGrid(e, inner, place: place, origin: origin)
        }
        let spacing = e.storedStyle.spacing ?? 0
        let width = horizontal ? inner.height : inner.width
        let proposal = horizontal ? CGSize(width: .infinity, height: width) : CGSize(width: width, height: .infinity)
        var y: CGFloat = 0
        var maxW: CGFloat = 0
        var first = true

        func put(_ c: Element) {
            let s = size(c, proposal)
            let main = horizontal ? s.width : s.height, cross = horizontal ? s.height : s.width
            if place { self.place(c, LayoutEngine.listRect(origin, main: y, length: main, cross: width.isFinite ? width : cross, horizontal: horizontal)) }
            y += main
            maxW = max(maxW, cross)
        }

        let single = e.children.count == 1 && e.children[0].isLazy
        let sections = !single && width.isFinite
        let band = visibleBand(e, horizontal: horizontal)
        let rowBand = visibleBand(e, horizontal: horizontal, lazyRows: true)

        func visit(_ c: Element) {
            if c.storedStyle.hidden {
                if c.lazyRows != nil {
                    c.lazyState.offsetsPlaced = false
                    if sections { c.offsetsValid = false }
                }
                return
            }
            if let rows = c.lazyRows {
                let n = rows.count
                let st = c.lazyState
                let base = first ? y : y + spacing
                if sections && n > 0 && c.offsetsValid && st.rowOffsets.count == n && st.rowHeights.count == n {
                    if st.listBase != base { shift(c, by: base - st.listBase) }
                    if fastLazy(c, spacing: spacing, proposal: proposal, width: width, place: place, origin: origin, horizontal: horizontal, band: rowBand) {
                        if !place { deferPlacement(e, c) }
                        first = false
                        y = c.totalHeight
                        return
                    }
                }
                st.invalidateCreatedRange()
                var offsets: [CGFloat] = []
                var heights: [CGFloat] = []
                swap(&offsets, &st.rowOffsets)
                swap(&heights, &st.rowHeights)
                let resized = offsets.count != n || heights.count != n
                if offsets.count != n { offsets = [CGFloat](repeating: 0, count: n) }
                if heights.count != n { heights = [CGFloat](repeating: 0, count: n) }
                var estimated = st.estimatedRowHeight
                for i in 0..<n {
                    if !first { y += spacing }
                    first = false
                    offsets[i] = y
                    if let row = rows[i] {
                        let start = y
                        for rc in row.layoutChildren { put(rc) }
                        let h = y - start
                        heights[i] = LayoutEngine.stored(h)
                        if estimated == 0 { estimated = h }
                    } else {
                        let h = heights[i]
                        y += LayoutEngine.measured(h) ? h : (estimated > 0 ? estimated : 44)
                    }
                }
                swap(&offsets, &st.rowOffsets)
                swap(&heights, &st.rowHeights)
                st.estimatedRowHeight = estimated
                st.offsetsPlaced = true
                if n > 0 || resized { st.rowsPlaced = false }
                if sections {
                    listWalks += 1
                    st.listBase = base
                    c.offsetsValid = true
                    c.reflowFrom = Int.max
                    c.reflowThrough = -1
                    c.totalHeight = n > 0 ? y : base
                } else if !single {
                    c.offsetsValid = false
                }
            } else if c.kind.isTransparent {
                for cc in c.children { visit(cc) }
            } else {
                if !first { y += spacing }
                first = false
                if let b = band, c.frame != .zero {
                    let len = horizontal ? c.frame.width : c.frame.height
                    if y + len < b.lo || y > b.hi {
                        if place {
                            c.needsLayout = true
                            c.subtreeNeedsLayout = true
                        }
                        markDeferred(e)
                        y += len
                        maxW = max(maxW, horizontal ? c.frame.height : c.frame.width)
                        return
                    }
                }
                put(c)
            }
        }

        if single, let c = e.children.first, c.offsetsValid, !c.storedStyle.hidden, c.rowOffsets.count == c.rowCount, c.lazyState.listBase == 0, fastLazy(c, spacing: spacing, proposal: proposal, width: width, place: place, origin: origin, horizontal: horizontal, band: rowBand) {
            if !place { deferPlacement(e, c) }
            let cross = width.isFinite ? width : realizedCross(c, proposal, horizontal: horizontal)
            return horizontal ? CGSize(width: c.totalHeight, height: cross) : CGSize(width: cross, height: c.totalHeight)
        }
        for c in e.children { visit(c) }
        if single, let c = e.children.first {
            listWalks += 1
            c.lazyState.listBase = 0
            c.offsetsValid = true
            c.reflowFrom = Int.max
            c.reflowThrough = -1
            c.totalHeight = y
        }
        let cross = width.isFinite ? width : maxW
        return horizontal ? CGSize(width: y, height: cross) : CGSize(width: cross, height: y)
    }

    private func realizedCross(_ rows: Element, _ proposal: CGSize, horizontal: Bool) -> CGFloat {
        var cross: CGFloat = 0
        for row in rows.children {
            for child in row.layoutChildren {
                let measured = size(child, proposal)
                cross = max(cross, horizontal ? measured.height : measured.width)
            }
        }
        return cross
    }

    private func deferPlacement(_ e: Element, _ c: Element) {
        guard c.lazyState.placeFrom != Int.max, !e.needsLayout else { return }
        e.needsLayout = true
        var p = e.parent
        while let a = p, !a.subtreeNeedsLayout {
            a.subtreeNeedsLayout = true
            p = a.parent
        }
    }

    private func shift(_ c: Element, by d: CGFloat) {
        let s = c.lazyState
        s.invalidateCreatedRange()
        var offsets: [CGFloat] = []
        swap(&offsets, &s.rowOffsets)
        var i = 0
        while i < offsets.count {
            offsets[i] += d
            i += 1
        }
        swap(&offsets, &s.rowOffsets)
        s.listBase += d
        s.totalHeight += d
        s.rowsPlaced = false
    }

    @inline(__always)
    static func listRect(_ origin: CGPoint, main: CGFloat, length: CGFloat, cross: CGFloat, horizontal: Bool) -> CGRect {
        horizontal ? CGRect(x: origin.x + main, y: origin.y, width: length, height: cross) : CGRect(x: origin.x, y: origin.y + main, width: cross, height: length)
    }

    public internal(set) var listWalks = 0
    private var storedRowsResized = false
    public var rowsResized: Bool {
        get { storedRowsResized }
        set { storedRowsResized = newValue }
    }

    @inline(__always)
    static func stored(_ h: CGFloat) -> CGFloat { h == 0 ? -0.0 : h }

    @inline(__always)
    public static func measured(_ h: CGFloat) -> Bool { h.bitPattern != 0 }


    private func isOutside(_ row: Element, at i: Int, of c: Element, _ band: (lo: CGFloat, hi: CGFloat)) -> Bool {
        let s = c.lazyState
        guard row !== s.pinnedRow else { return false }
        let y = s.rowOffsets[i], h = s.rowHeights[i]
        let estimate = c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44
        guard y + (LayoutEngine.measured(h) ? h : estimate) < band.lo || y > band.hi else { return false }
        guard visibleReflowOnly else { return true }
        let top = c.layoutParent?.storedStyle.padding.top ?? 0
        return row.layoutChildren.allSatisfy { $0.frame != .zero && ($0.frame.maxY - top < band.lo || $0.frame.minY - top > band.hi) }
    }

    public func revisitRows(of c: Element, from lo: CGFloat, to hi: CGFloat) -> Bool {
        guard c.resizeDeferred, c.rowOffsets.count == c.rowCount, c.rowHeights.count == c.rowCount else { return false }
        let shown = c.children.contains { row in
            guard row.needsLayout, let i = row.locals.last?.asInt, i >= 0, i < c.rowCount else { return false }
            return !isOutside(row, at: i, of: c, (lo, hi))
        }
        if shown { c.invalidateLayout() }
        return shown
    }

    private func fastLazy(_ c: Element, spacing: CGFloat, proposal: CGSize, width: CGFloat, place: Bool, origin: CGPoint, horizontal: Bool, band: (lo: CGFloat, hi: CGFloat)? = nil) -> Bool {
        let s = c.lazyState
        let extent = c.layoutParent.flatMap { horizontal && $0.rightToLeft ? $0.frame.width : nil } ?? width
        let full = c.estimatedRowHeight == 0 || !s.rowsPlaced || s.placedProposal != proposal || (place && (s.placedOrigin != origin || s.placedWidth != extent))
        let count = s.lazyRows?.count ?? 0
        guard s.rowHeights.count == count, s.rowOffsets.count == count else { return false }
        if full { s.invalidateCreatedRange() }
        if !place, s.placedProposal != proposal { s.rowsPlaced = false }
        let activeBand = c.estimatedRowHeight > 0 ? band : nil
        var placements: [(Element, Int, CGFloat, CGFloat)] = []
        var changed: [(Int, CGFloat)] = []
        var processed: [Element] = []
        swap(&placements, &lazyPlacements)
        swap(&changed, &lazyChanged)
        swap(&processed, &lazyProcessed)
        placements.removeAll(keepingCapacity: true)
        changed.removeAll(keepingCapacity: true)
        processed.removeAll(keepingCapacity: true)
        defer {
            placements.removeAll(keepingCapacity: true)
            changed.removeAll(keepingCapacity: true)
            processed.removeAll(keepingCapacity: true)
            swap(&placements, &lazyPlacements)
            swap(&changed, &lazyChanged)
            swap(&processed, &lazyProcessed)
        }
        var firstRow: (Int, CGFloat) = (Int.max, 0)
        if place && full {
            placements.reserveCapacity(c.children.count)
            processed.reserveCapacity(c.children.count)
        }
        let estimate = c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44
        let rows = c.children
        for n in rows.indices {
            if !full && !rows[n].subtreeNeedsLayout { continue }
            let row = rows[n]
            guard let i = row.locals.last?.asInt, i >= 0, i < count else { return false }
            if let b = activeBand, isOutside(row, at: i, of: c, b) {
                if place {
                    row.needsLayout = true
                    row.subtreeNeedsLayout = true
                }
                markDeferred(c)
                continue
            }
            if place { processed.append(row) }
            var h: CGFloat = 0
            for rc in row.layoutChildren {
                let sz = size(rc, proposal)
                let main = horizontal ? sz.width : sz.height
                if place { placements.append((rc, i, h, main)) }
                h += main
            }
            let old = s.rowHeights[i]
            let expected = LayoutEngine.measured(old) ? old : estimate
            if h == expected {
                s.setRowHeight(i, LayoutEngine.stored(h))
            } else {
                changed.append((i, LayoutEngine.stored(h)))
                if LayoutEngine.measured(old) { rowsResized = true }
            }
            if c.estimatedRowHeight == 0 && h > 0 && i < firstRow.0 { firstRow = (i, h) }
        }
        if !place, s.placedProposal != proposal { s.rowsPlaced = false }
        if c.estimatedRowHeight == 0 && firstRow.1 > 0 {
            c.estimatedRowHeight = firstRow.1
            if firstRow.1 != estimate {
                for (i, h) in changed { s.setRowHeight(i, h) }
                c.reflowFrom = Int.max
                c.reflowThrough = -1
                s.invalidateCreatedRange()
                refill(c, spacing: spacing)
                if place {
                    let offsets = s.rowOffsets
                    for (rc, i, y, h) in placements { self.place(rc, LayoutEngine.listRect(origin, main: offsets[i] + y, length: h, cross: width.isFinite ? width : (horizontal ? rc.measured.height : rc.measured.width), horizontal: horizontal)) }
                    finishPlacement(s, processed, origin: origin, width: extent, proposal: proposal)
                } else {
                    s.rowsPlaced = false
                }
                syncLazyTotal(c)
                return true
            }
        }
        var from = Int.max, through = -1
        for (i, h) in changed {
            s.setRowHeight(i, h)
            from = Swift.min(from, i)
            through = Swift.max(through, i)
        }
        let forced = c.reflowFrom
        if forced != Int.max {
            let last = c.reflowThrough
            c.reflowFrom = Int.max
            c.reflowThrough = -1
            from = Swift.min(from, Swift.min(forced, count - 1))
            through = Swift.max(through, Swift.min(last, count - 1))
        }
        if from != Int.max && from >= 0 {
            var startY = s.listBase
            if from > 0 {
                let h = s.rowHeights[from - 1]
                startY = s.rowOffsets[from - 1] + (LayoutEngine.measured(h) ? h : estimate) + spacing
            }
            let last = Swift.max(through, from)
            if let moved = firstMovedRow(s, from: from, startY: startY, through: last, spacing: spacing, estimate: estimate) {
                s.excludeCreated(moved..<count)
            }
            let shifted = reflow(c, from: from, startY: startY, through: last, spacing: spacing)
            s.placeFrom = Swift.min(s.placeFrom, from)
            s.placeThrough = shifted ? Int.max : Swift.max(s.placeThrough, last)
        }
        if place {
            let offsets = s.rowOffsets
            for (rc, i, y, h) in placements { self.place(rc, LayoutEngine.listRect(origin, main: offsets[i] + y, length: h, cross: width.isFinite ? width : (horizontal ? rc.measured.height : rc.measured.width), horizontal: horizontal)) }
            if !full && s.placeFrom != Int.max {
                let start = s.placeFrom
                let stop = s.placeThrough
                for row in c.children where !row.subtreeNeedsLayout {
                    guard let i = row.locals.last?.asInt, i >= start, i <= stop, i < count else { continue }
                    if let b = activeBand, isOutside(row, at: i, of: c, b) {
                        row.needsLayout = true
                        row.subtreeNeedsLayout = true
                        markDeferred(c)
                        continue
                    }
                    var y: CGFloat = 0
                    for rc in row.layoutChildren {
                        let sz = size(rc, proposal)
                        let main = horizontal ? sz.width : sz.height
                        self.place(rc, LayoutEngine.listRect(origin, main: offsets[i] + y, length: main, cross: width.isFinite ? width : (horizontal ? rc.measured.height : rc.measured.width), horizontal: horizontal))
                        y += main
                    }
                }
            }
            finishPlacement(s, processed, origin: origin, width: extent, proposal: proposal)
        }
        syncLazyTotal(c)
        return true
    }

    private func syncLazyTotal(_ c: Element) {
        let s = c.lazyState
        let count = s.rowOffsets.count
        guard count > 0, s.rowHeights.count == count else {
            c.totalHeight = s.listBase
            return
        }
        let h = s.rowHeights[count - 1]
        let estimate = c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44
        c.totalHeight = s.rowOffsets[count - 1] + (LayoutEngine.measured(h) ? h : estimate)
    }

    private func finishPlacement(_ s: ScrollState, _ processed: [Element], origin: CGPoint, width: CGFloat, proposal: CGSize) {
        for row in processed {
            row.subtreeNeedsLayout = false
            row.needsLayout = false
        }
        s.rowsPlaced = true
        s.placeFrom = Int.max
        s.placeThrough = -1
        s.placedOrigin = origin
        s.placedWidth = width
        s.placedProposal = proposal
    }

    private func refill(_ c: Element, spacing: CGFloat) {
        let n = c.rowCount
        guard n > 0, c.rowHeights.count == n else { return }
        let estimate = Double(c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44)
        let st = c.lazyState
        var offsets: [CGFloat] = []
        swap(&offsets, &st.rowOffsets)
        if offsets.count != n { offsets = [CGFloat](repeating: 0, count: n) }
        var extent = 0.0
        let scale = -0.5 * estimate
        let bias = 0.5 * estimate + Double(spacing)
        let heights = st.rowHeights
        var running = 0.0
        for index in 0..<n {
            let height = Double(heights[index])
            extent = (height >= 0.25 ? 1.0 : -1.0) * scale + bias + height
            offsets[index] = CGFloat(running)
            running += extent
        }
        let base = st.listBase
        if base != 0 {
            for index in 0..<n { offsets[index] += base }
        }
        let total = offsets[n - 1] + CGFloat(extent) - spacing
        swap(&offsets, &st.rowOffsets)
        c.totalHeight = total
        if let first = st.rowHeights.firstIndex(where: { $0 < 0.25 && LayoutEngine.measured($0) }) {
            reflow(c, from: first, startY: st.rowOffsets[first], through: n - 1, spacing: spacing)
        }
    }

    private func firstMovedRow(_ s: ScrollState, from: Int, startY: CGFloat, through: Int, spacing: CGFloat, estimate: CGFloat) -> Int? {
        let offsets = s.rowOffsets
        let heights = s.rowHeights
        let count = offsets.count
        guard count == heights.count, from >= 0, from < count, through >= from else { return nil }
        let end = Swift.min(through, count - 1) + 1
        var y = startY
        var i = from
        while i < end {
            if offsets[i] != y { return i }
            let h = heights[i]
            y += (LayoutEngine.measured(h) ? h : estimate) + spacing
            i += 1
        }
        return end < count && offsets[end] != y ? end : nil
    }

    @discardableResult
    private func reflow(_ c: Element, from: Int, startY: CGFloat, through: Int, spacing: CGFloat) -> Bool {
        let heights = c.rowHeights
        let estimate = c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44
        let st = c.lazyState
        let count = st.rowOffsets.count
        guard count == heights.count, from >= 0, from < count, through >= from else { return false }
        let end = min(through, count - 1) + 1
        var offsets: [CGFloat] = []
        swap(&offsets, &st.rowOffsets)
        var total = c.totalHeight
        var shifted = false
        var y = startY
        for i in from..<end {
            offsets[i] = y
            let h = heights[i]
            y += (LayoutEngine.measured(h) ? h : estimate) + spacing
        }
        if end == count {
            total = y - spacing
        } else {
            let shift = y - offsets[end]
            if shift != 0 {
                shifted = true
                total += shift
                for i in end..<count { offsets[i] += shift }
            }
        }
        swap(&offsets, &st.rowOffsets)
        c.totalHeight = total
        return shifted
    }

    private func grid(_ e: Element, _ inner: CGSize, place: Bool, origin: CGPoint) -> CGSize {
        let children = e.layoutChildren
        let n = e.storedStyle.columns
        let spacing = e.storedStyle.spacing ?? 8
        let width = inner.width.isFinite ? inner.width : CGFloat(n) * 80
        let colW = max(0, (width - spacing * CGFloat(n - 1)) / CGFloat(n))
        let proposal = CGSize(width: colW, height: .infinity)
        var y: CGFloat = 0
        var row = 0
        while row * n < children.count {
            let slice = children[(row * n)..<min(children.count, row * n + n)]
            var rowHeight: CGFloat = 0
            for c in slice {
                rowHeight = max(rowHeight, size(c, proposal).height)
            }
            if place {
                for (k, c) in slice.enumerated() {
                    let x = CGFloat(k) * (colW + spacing)
                    self.place(c, CGRect(x: origin.x + x, y: origin.y + y, width: colW, height: rowHeight))
                }
            }
            y += rowHeight + spacing
            row += 1
        }
        return CGSize(width: width, height: children.isEmpty ? 0 : max(0, y - spacing))
    }

    private func wrap(_ e: Element, _ inner: CGSize, place: Bool, origin: CGPoint) -> CGSize {
        let children = e.layoutChildren
        let spacing = e.storedStyle.spacing ?? 6
        let limit = inner.width.isFinite ? inner.width : .greatestFiniteMagnitude
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, maxW: CGFloat = 0
        for c in children {
            let fills = c.storedStyle.width == .infinity || c.storedStyle.maxWidth == .infinity
            let rest = fills && inner.width.isFinite ? c.storedStyle.minWidth : nil
            if let rest, x > 0, limit - x < rest {
                y += lineH + spacing
                x = 0
                lineH = 0
            }
            var s = size(c, CGSize(width: rest == nil ? inner.width : max(0, limit - x), height: .infinity))
            if x > 0 && x + s.width > limit + limit.ulp * 4 {
                y += lineH + spacing
                x = 0
                lineH = 0
                if rest != nil { s = size(c, CGSize(width: inner.width, height: .infinity)) }
            }
            if place { self.place(c, CGRect(x: origin.x + x, y: origin.y + y, width: s.width, height: s.height)) }
            x += s.width + spacing
            lineH = max(lineH, s.height)
            maxW = max(maxW, x - spacing)
        }
        return CGSize(width: maxW, height: y + lineH)
    }
}

extension Align {
    init(_ v: Value, axis: Int) {
        if case let .string(raw) = v, let known = Align.common(raw, axis: axis) {
            self = known
            return
        }
        let t = v.text.lowercased()
        if t.isEmpty { self = .start; return }
        if t == "center" || t == "middle" { self = .center; return }
        if t == "stretch" || t == "fill" { self = .stretch; return }
        if axis == 0 {
            self = t.contains("leading") || t.contains("start") || t.contains("left") ? .start : (t.contains("trailing") || t.contains("end") || t.contains("right") ? .end : .center)
        } else {
            self = t.contains("top") ? .start : (t.contains("bottom") ? .end : (t.hasSuffix("leading") || t.hasSuffix("trailing") ? .center : .center))
        }
    }

    private static func common(_ raw: String, axis: Int) -> Align? {
        switch raw {
        case "": return .start
        case "center", "middle": return .center
        case "stretch", "fill": return .stretch
        case "leading": return axis == 0 ? .start : .center
        case "trailing": return axis == 0 ? .end : .center
        case "top": return axis == 0 ? .center : .start
        case "bottom": return axis == 0 ? .center : .end
        case "topLeading": return .start
        case "topTrailing": return axis == 0 ? .end : .start
        case "bottomLeading": return axis == 0 ? .start : .end
        case "bottomTrailing": return .end
        default: return nil
        }
    }
}

final class MeasureMemo {
    private(set) var count: UInt8 = 0
    private(set) var recalled = false
    fileprivate var range1 = MeasureWidthRange.exact
    fileprivate var range2 = MeasureWidthRange.exact
    fileprivate var textFloor = Float.nan
    fileprivate var proposal1 = CGSize.zero
    fileprivate var answer1 = CGSize.zero
    fileprivate var proposal2 = CGSize.zero
    fileprivate var answer2 = CGSize.zero

    func reset() {
        count = 0
        recalled = false
    }

    static let overflowed: UInt8 = 3

    @inline(__always)
    func push(_ p: CGSize, _ a: CGSize, _ range: MeasureWidthRange) {
        if count < 2 || range2 != .idealRow || range1 == .idealRow || proposal2.height != p.height {
            range2 = range1
            proposal2 = proposal1
            answer2 = answer1
        }
        range1 = range
        proposal1 = p
        answer1 = a
        recalled = false
        count = count < 2 ? count + 1 : MeasureMemo.overflowed
    }

    func recall(_ e: Element, _ p: CGSize) -> Bool {
        let p0 = e.storedProposal, a0 = e.measured
        if proposal1 == p || LayoutEngine.answers(e, proposal1, answer1, range1, p) {
            let oldRange = e.widthRange
            e.setMeasurement(proposal1, answer1, range1)
            recalled = true
            range1 = oldRange
            proposal1 = p0
            answer1 = a0
            return true
        }
        guard count > 1, proposal2 == p || LayoutEngine.answers(e, proposal2, answer2, range2, p) else { return false }
        let oldRange = e.widthRange
        e.setMeasurement(proposal2, answer2, range2)
        recalled = true
        range2 = range1
        range1 = oldRange
        proposal2 = proposal1
        answer2 = answer1
        proposal1 = p0
        answer1 = a0
        return true
    }
}

struct SavedMeasures {
    var p0 = CGSize.zero, a0 = CGSize.zero
    var p1 = CGSize.zero, a1 = CGSize.zero
    var p2 = CGSize.zero, a2 = CGSize.zero
    var count: UInt8 = 0
    var range0 = MeasureWidthRange.exact
    var range1 = MeasureWidthRange.exact
    var range2 = MeasureWidthRange.exact

    init?(_ e: Element) {
        guard e.bit(Element.measuredBit) else { return nil }
        range0 = e.widthRange
        p0 = e.storedProposal
        a0 = e.measured
        count = 1
        guard let m = e.measureMemo, m.count > 0 else { return }
        guard m.count < MeasureMemo.overflowed else { return nil }
        range1 = m.range1
        p1 = m.proposal1
        a1 = m.answer1
        count = 2
        guard m.count > 1 else { return }
        range2 = m.range2
        p2 = m.proposal2
        a2 = m.answer2
        count = 3
    }
}

extension Element {
    @inline(__always)
    func remember(_ p: CGSize, _ r: CGSize, _ range: MeasureWidthRange) {
        if bit(Element.measuredBit) {
            let memo: MeasureMemo
            if let m = measureMemo {
                memo = m
            } else {
                memo = MeasureMemo()
                measureMemo = memo
            }
            memo.push(storedProposal, measured, widthRange)
        }
        setMeasurement(p, r, range)
    }
}
