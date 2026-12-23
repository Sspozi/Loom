import Foundation
import LoomCore

public final class TextSystem: TextMeasurer {
    public var theme: LoomTheme {
        get {
            lock.lock()
            defer { lock.unlock() }
            return current
        }
        set {
            lock.lock()
            var theme = newValue
            swap(&theme, &current)
            paletteKey = nil
            imageSizes.removeAll(keepingCapacity: true)
            lock.unlock()
        }
    }
    private struct ImageSizeKey: Hashable {
        let name: String
        let scale: CGFloat
    }
    private struct MeasuredThemedImage {
        weak var element: Element?
        let size: CGSize
    }
    private var measuredThemedImages: [ObjectIdentifier: MeasuredThemedImage] = [:]
    private var themedImagePruneThreshold = 256
    private var current: LoomTheme
    private var paletteKey: Int?
    private var imageSizes: [ImageSizeKey: CGSize] = [:]
    weak var images: LoomImageSource? {
        didSet {
            if images !== oldValue { clearImageSizeCache() }
        }
    }
    var scale: CGFloat = 2 {
        didSet {
            if scale != oldValue { clearImageSizeCache() }
        }
    }

    func clearImageSizeCache() {
        lock.lock()
        imageSizes.removeAll(keepingCapacity: true)
        lock.unlock()
    }
    var sharedBoxes: LoomSharedTextBoxes? = .shared
    private let hostTextRegistry: LoomHostText?
    private var hostRegistry: LoomHostText { hostTextRegistry ?? LoomHostText.shared }
    private lazy var hostBoxes = HostTextBoxCache()
    var hostBoxKeyCount: Int {
        lock.lock()
        let cache = hostBoxes
        lock.unlock()
        return hostRegistry.boxKeyCount(in: cache)
    }
    var onHostLayoutInvalidated: ((Element) -> Void)?
    private var hostTrust: LoomTrust = .untrusted
    private var mainThreadHostText = false
    var hostTextTrust: LoomTrust {
        get {
            lock.lock()
            defer { lock.unlock() }
            return hostTrust
        }
        set {
            lock.lock()
            hostTrust = newValue
            lock.unlock()
        }
    }

    var requiresMainThreadHostText: Bool {
        lock.lock()
        defer { lock.unlock() }
        return mainThreadHostText
    }

    func setRequiresMainThreadHostText(_ required: Bool) {
        precondition(Thread.isMainThread)
        lock.lock()
        defer { lock.unlock() }
        guard mainThreadHostText != required else { return }
        mainThreadHostText = required
        generation += 1
    }

    private func canResolveHostLocked() -> Bool {
        hostTrust >= .app && (!mainThreadHostText || Thread.isMainThread)
    }
    private struct Entry {
        var boxes: [TextBox]
        var older: Int32
        var newer: Int32
        var units: Int = 0
        var spans = false
    }
    private struct BoxCache {
        var index = TextBoxIndex()
        var entries: [Entry] = []
        var freeSlots: [Int32] = []
        var oldest: Int32 = -1
        var newest: Int32 = -1

        mutating func unlink(_ i: Int32) {
            let older = entries[Int(i)].older, newer = entries[Int(i)].newer
            if older >= 0 { entries[Int(older)].newer = newer } else { oldest = newer }
            if newer >= 0 { entries[Int(newer)].older = older } else { newest = older }
        }

        func find(_ key: TextKey) -> Int32? {
            index.find(key.hashValue) { entries[$0].boxes[0].key == key }
        }

        mutating func remove(_ i: Int32) {
            unlink(i)
            index.remove(i, hash: entries[Int(i)].boxes[0].key.hashValue)
            entries[Int(i)].boxes = []
            freeSlots.append(i)
        }

        mutating func linkNewest(_ i: Int32) {
            entries[Int(i)].older = newest
            entries[Int(i)].newer = -1
            if newest >= 0 { entries[Int(newest)].newer = i } else { oldest = i }
            newest = i
        }

        mutating func touch(_ i: Int32) {
            guard i != newest else { return }
            unlink(i)
            linkNewest(i)
        }
    }
    private struct WrappedText {
        let label: LoomCoreTextBackend.Label
        let width: CGFloat
        let palette: Int
        let lines: [LoomShapedLine]
    }

    private var previousWrap: WrappedText?
    private var alternateWrap: WrappedText?
    private var boxCache = BoxCache()
    private let lock = NSLock()
    private var warmedCount = 0
    private var fonts: [FontSpec: (LoomFont, LoomCoreTextBackend.Style, CGFloat, CGFloat)] = [:]
    private var plainEllipses: [ObjectIdentifier: (font: LoomFont, line: LoomShapedLine)] = [:]
    private var cacheCount = 0
    var cacheLimit = 4000
    private var cacheUnits = 0
    private var cacheSpanUnits = 0
    var cacheUnitLimit = 300_000
    private var evictionCount = 0
    private var generation = 0
    private var typesetters = TypesetterCache()
    private var liveResizing = false
    private var learned: [Int32: [CGFloat]] = [:]
    private(set) var learnedVersion = 0
    private var layoutCount = 0
    public private(set) var mainLayouts = 0
    var storedHits = 0
    public private(set) var hits: Int {
        get { storedHits }
        set { storedHits = newValue }
    }

    public var measureNativeControl: LoomNativeControlMeasure?
    public var measureMedia: LoomNativeControlMeasure?
    var measureChildDocument: LoomNativeControlMeasure?

    public var warmed: Int {
        lock.lock()
        defer { lock.unlock() }
        return warmedCount
    }

    var evictions: Int {
        lock.lock()
        defer { lock.unlock() }
        return evictionCount
    }

    public var layouts: Int {
        lock.lock()
        defer { lock.unlock() }
        return layoutCount
    }

    public init(theme: LoomTheme) {
        self.current = theme
        self.hostTextRegistry = nil
    }

    private func truncationToken(font: LoomFont, attributes: LoomCoreTextBackend.Style) -> LoomShapedLine {
        let plain = attributes.plain
        if plain {
            let id = ObjectIdentifier(font)
            lock.lock()
            let cached = plainEllipses[id]
            lock.unlock()
            if let cached, cached.font === font { return cached.line }
            let line = attributes.truncationToken
            lock.lock()
            if plainEllipses.count >= 64 { plainEllipses.removeAll(keepingCapacity: true) }
            plainEllipses[id] = (font, line)
            lock.unlock()
            return line
        }
        return attributes.truncationToken
    }

    init(theme: LoomTheme, hostTextRegistry: LoomHostText?) {
        self.current = theme
        self.hostTextRegistry = hostTextRegistry
    }

    public func measureControl(_ element: Element, maxWidth: CGFloat) -> CGSize? {
        if element.kind == .media { return measureChildDocument?(element, maxWidth) ?? measureMedia?(element, maxWidth) }
        if element.kind == .stepSlider {
            _ = stepSliderBox(element)
            return measureNativeControl?(element, maxWidth)
        }
        if element.kind == .segments, !element.style.glassSize.isEmpty, let size = MetalGlassSegmentSize(name: element.style.glassSize) {
            let titles = segmentsBox(element).key.titles
            let c = LoomGlassSegmentedText.layout(titles, size: size).controlSize
            return CGSize(width: ceil(c.width * 2) / 2, height: c.height)
        }
        if element.kind == .segments {
            let segments = segmentsBox(element)
            if element.style.overlapping {
                let height = element.style.compact ? LoomSegmentsGeometry.compactHeight : LoomSegmentsGeometry.height
                return CGSize(width: segments.overlappingFrames.last?.maxX ?? 0, height: height)
            }
            if let style = segments.key.compactStyle {
                return CGSize(width: min(maxWidth, style.slotWidths(segments.sizes).reduce(0, +)), height: style.height)
            }
        }
        if element.kind == .tokenField { return LoomTokenFieldControl.measure(element, maxWidth: maxWidth, theme: current) }
        if element.kind == .chartLegend { return ChartLegendLayer.measure(element, maxWidth: maxWidth) }
        if element.kind == .chart { return ChartLegendLayer.measureChart(element, maxWidth: maxWidth) }
        if let m = measureNativeControl?(element, maxWidth) { return m }
        if element.kind == .segments, !element.style.overlapping, element.style.width == nil, element.style.maxWidth != .infinity, element.style.widthPercent == nil {
            let segments = segmentsBox(element)
            if let size = LoomSegmentsGeometry.contentSize(labelWidths: segments.sizes.map(\.width), fits: segments.hasIcons || element.style.fit,
                                                           compact: element.style.compact, maxWidth: maxWidth) { return size }
        }
        if element.kind == .textField, LoomMultilineField.applies(element) {
            return LoomMultilineField.size(element, font: cachedFont(element.effectiveFont), maxWidth: maxWidth)
        }
        return nil
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        fonts.removeAll()
        plainEllipses.removeAll()
        previousWrap = nil
        alternateWrap = nil
        typesetters = TypesetterCache()
        var fresh = BoxCache()
        swap(&fresh, &boxCache)
        cacheCount = 0
        cacheUnits = 0
        cacheSpanUnits = 0
        imageSizes.removeAll(keepingCapacity: true)
        generation += 1
        learned.removeAll()
        learnedVersion += 1
    }

    var currentGeneration: Int {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    func setLiveResizing(_ active: Bool) {
        lock.lock()
        liveResizing = active
        if active { generation += 1 }
        lock.unlock()
    }

    func learnedWidths(_ node: Int32) -> [CGFloat] {
        learned[node] ?? []
    }

    func forgetWidths() {
        learned.removeAll()
        learnedVersion += 1
    }

    func cachedWidths(_ k: TextKey) -> [CGFloat] {
        lock.lock()
        defer { lock.unlock() }
        let cache = boxCache
        guard let i = cache.find(k) else { return [] }
        return cache.entries[Int(i)].boxes.map { $0.width }
    }

    func dropSizedBoxes() {
        lock.lock()
        defer { lock.unlock() }
        var c = BoxCache()
        swap(&c, &boxCache)
        defer { swap(&c, &boxCache) }
        for i in c.entries.indices where !c.entries[i].boxes.isEmpty {
            let boxes = c.entries[i].boxes
            let kept = boxes.filter { $0.width == .greatestFiniteMagnitude }
            guard kept.count != boxes.count else { continue }
            tally(kept.count - boxes.count, c.entries[i])
            if kept.isEmpty {
                c.remove(Int32(i))
            } else {
                c.entries[i].boxes = kept
            }
        }
    }

    func learnWrappedWidth(_ node: Int32, _ key: TextKey, _ width: CGFloat) {
        lock.lock()
        let resizing = liveResizing
        lock.unlock()
        guard !resizing else { return }
        if cached(key, width: width)?.wrapped == true { learn(node, width) }
    }

    func learn(_ node: Int32, _ width: CGFloat) {
        var widths = learned[node] ?? []
        guard !widths.contains(width) else { return }
        widths.append(width)
        if widths.count > 3 { widths.removeFirst() }
        learned[node] = widths
        learnedVersion += 1
    }

    private func key(_ e: Element) -> TextKey { key(e, e.style) }

    private var secretTexts: [String: String] = [:]

    func setSecretText(_ text: String?, for name: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard secretTexts[name] != text else { return false }
        secretTexts[name] = text
        return true
    }

    func secretText(for name: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return secretTexts[name]
    }

    func secretText(for name: String, format: String) -> String? {
        guard let secret = secretText(for: name) else { return nil }
        guard let placeholder = format.range(of: "%@") else { return secret }
        return format.replacingCharacters(in: placeholder, with: secret)
    }

    private func key(_ e: Element, _ s: ElementStyle) -> TextKey {
        let secretName = s.secretText
        if !secretName.isEmpty {
            var secretKey = TextKey(text: secretText(for: secretName, format: s.secretFormat) ?? "", font: e.effectiveFont, lineLimit: s.lineLimit, align: s.textAlign, strike: s.strikethrough, underline: s.underline, truncation: s.truncation, smooth: s.smoothFonts, legacyStrike: s.legacyStrike, firstLineIndent: s.firstLineIndent, naturalAlignment: s.naturalTextAlignment)
            secretKey.secret = true
            secretKey.kern = s.kerning
            return secretKey
        }
        let spans = s.spans
        let text = spans.isNull ? s.rawText : ""
        var k = TextKey(text: text, font: e.effectiveFont, lineLimit: s.lineLimit, align: s.textAlign, strike: s.strikethrough, underline: s.underline, markdown: s.markdown, ink: TextSystem.ink(text, e, s), boldInk: s.markdownInk, spans: spans, linkWeight: s.markdownLink, truncation: s.truncation, smooth: s.smoothFonts, legacyStrike: s.legacyStrike, firstLineIndent: s.firstLineIndent, naturalAlignment: s.naturalTextAlignment, linkInk: s.markdownLinkInk)
        k.kern = s.kerning
        return k
    }

    private typealias HostEntry = (layout: LoomHostTextLayout, generation: UInt64)

    private struct HostSnapshot {
        let resolves: Bool
        let paletteIdentity: Int
        let filter: LoomHostTextContentFilter?
    }

    private func hostSnapshot(generation g: Int? = nil) -> HostSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return HostSnapshot(resolves: (g == nil || g == generation) && canResolveHostLocked(),
                            paletteIdentity: current.identity, filter: current.hostTextContentFilter)
    }

    private func hostEntryLocked(_ id: String) -> HostEntry? {
        guard canResolveHostLocked(), let entry = hostRegistry.entry(id), entry.layout.supported,
              entry.layout.matchesPalette(current.identity) else { return nil }
        return entry
    }

    private func matchesHostLocked(_ host: HostTextIdentity, id: String, entry: HostEntry) -> Bool {
        host.matchesRegistration(id: id, generation: entry.generation, paletteIdentity: entry.layout.paletteIdentity, filterID: current.hostTextContentFilter?.id)
    }

    private func hostEntry(_ id: String, _ snapshot: HostSnapshot) -> HostEntry? {
        guard snapshot.resolves, let entry = hostRegistry.entry(id), entry.layout.supported,
              entry.layout.matchesPalette(snapshot.paletteIdentity) else { return nil }
        return entry
    }

    private func hostStatus(_ id: String?, existing: HostTextIdentity?, for e: Element) -> (matches: Bool, resolves: Bool) {
        guard let id else { return (existing == nil, false) }
        let snapshot = hostSnapshot()
        if let existing = existing as? RegisteredHostTextIdentity,
           existing.id == id, existing.paletteIdentity == snapshot.paletteIdentity, snapshot.resolves,
           hostRegistry.isNewestRegistration(existing.generation) {
            let matches = existing.filterID == snapshot.filter?.id
                && existing.smooth == e.style.smoothFonts && existing.font == e.effectiveFont
            return (matches, true)
        }
        guard let entry = hostEntry(id, snapshot) else { return (existing == nil, false) }
        guard let existing else { return (false, true) }
        let matches = existing.matchesRegistration(id: id, generation: entry.generation, paletteIdentity: entry.layout.paletteIdentity, filterID: snapshot.filter?.id)
            && existing.smooth == e.style.smoothFonts && existing.font == e.effectiveFont
        return (matches, true)
    }

    private func hostBox(_ k: TextKey, id: String, generation g: Int?, reusing old: TextBox?) -> TextBox? {
        let snapshot = hostSnapshot(generation: g)
        guard snapshot.resolves else { return nil }
        lock.lock()
        let cache = hostBoxes
        lock.unlock()
        let filter = snapshot.filter
        return hostRegistry.cachedBox(id, cache: cache) { layout, generation in
            guard layout.supported, layout.matchesPalette(snapshot.paletteIdentity) else { return nil }
            if let old, let host = old.key.host,
               host.matchesRegistration(id: id, generation: generation, paletteIdentity: layout.paletteIdentity, filterID: filter?.id),
               host.smooth == k.smooth, host.font == k.font { return old }
            let identity: HostTextIdentity
            if hostRegistry.keepsTextForRegistration {
                identity = RegisteredHostTextIdentity(id: id, generation: generation, paletteIdentity: layout.paletteIdentity, filterID: filter?.id, smooth: k.smooth, font: k.font)
            } else {
                identity = HostTextIdentity(id: id, generation: generation, paletteIdentity: layout.paletteIdentity, filterID: filter?.id, smooth: k.smooth, font: k.font)
            }
            return cache.box(for: identity) {
                var key = k
                key.host = identity
                let box = TextBox(key: key, width: layout.size.width, lines: layout.lines, origins: layout.origins, size: layout.size)
                box.paletteIdentity = layout.paletteIdentity
                box.links = layout.links.filter { link in
                    let range = link.range
                    return range.location >= 0 && range.location <= layout.string.length && range.length > 0 && range.length <= layout.string.length - range.location
                }
                box.actions = layout.actions.filter { action in
                    guard case let .range(range) = action.area else { return true }
                    return range.location >= 0 && range.location <= layout.string.length && range.length > 0 && range.length <= layout.string.length - range.location
                }
                box.quotes = layout.quotes
                box.imageScale = layout.quoteScale
                box.hostSpans = layout.sourceSpans
                box.backgroundFills = layout.backgroundFills
                box.fills = layout.fills
                box.hostLineFills = layout.lineFills
                if !layout.spoilers.isEmpty {
                    box.spoilers = layout.spoilers.map { $0.range }
                    box.hostSpoilerRects = layout.spoilers.map { $0.rect }
                    box.hostSpoilerColor = layout.spoilerColor
                    box.hostSpoilerMaskBounds = layout.spoilerMaskBounds
                    box.hostSpoilerReveal = layout.onSpoilerReveal
                }
                if !layout.emojis.isEmpty {
                    box.emojis = layout.emojis.map { (range: $0.range, id: $0.id) }
                    box.hostEmojiRects = layout.emojis.map { $0.rect }
                    box.hostInlineMediaTint = layout.inlineMediaTint
                }
                box.nativeParagraph = layout.nativeParagraph
                box.hostDecoration = layout.decoration
                box.hostSelectionGeometry = layout.selectionGeometry
                box.hostGlyphInk = layout.glyphInk?.bounds
                box.usesRectangularSelection = layout.usesRectangularSelection
                box.hostContentFilter = filter
                box.string = layout.string
                box.lineHeight = layout.lineHeight
                return box
            }
        }
    }

    private func resolveHost(_ k: TextKey, generation: Int? = nil, reusing old: TextBox? = nil) -> (key: TextKey, host: TextBox?) {
        guard let id = LoomHostText.id(k.spans) else { return (k, nil) }
        if let box = hostBox(k, id: id, generation: generation, reusing: old) { return (k, box) }
        return (hostFallbackKey(k), nil)
    }

    private func hostFallbackKey(_ k: TextKey) -> TextKey {
        var fallback = k
        if case let .list(items) = k.spans, case var .record(record) = items[0] {
            record["host"] = nil
            record["gen"] = nil
            fallback.spans = .list([.record(record)])
        }
        fallback.host = nil
        fallback.hostFallback = true
        return fallback.hashingContentOnce()
    }

    static let parallelMinimum = 16
    var deferring = false
    private var deferred: [(element: Element, key: TextKey, width: CGFloat)] = []

    func needsShaping(_ e: Element) -> TextKey? {
        let old = e.textLayout as? TextBox
        let stampMatches = e.textStamp == e.styleStamp
        let stale = old.map { $0.themed && $0.key.host == nil && $0.paletteIdentity != self.current.identity } ?? false
        if stampMatches, let old, !old.checksHostRegistration, !stale { return nil }
        let s = e.style
        guard s.counter.isEmpty else { return nil }
        if let id = LoomHostText.id(s.spans) {
            let host = hostStatus(id, existing: old?.key.host, for: e)
            if host.matches, host.resolves || (stampMatches && old?.checksHostRegistration == true) {
                e.textStamp = e.styleStamp
                return nil
            }
            let k = key(e, s)
            let resolvedKey = host.resolves ? k : hostFallbackKey(k)
            if host.matches, old?.key == resolvedKey {
                e.textStamp = e.styleStamp
                return nil
            }
            e.invalidateLayout()
            e.dirty.insert(.layout)
            return resolvedKey
        }
        let k = key(e, s)
        if old?.key == k, !stale {
            e.textStamp = e.styleStamp
            return nil
        }
        return k
    }

    func cachedFont(_ spec: FontSpec) -> LoomFont {
        lock.lock()
        let known = fonts[spec]?.0
        lock.unlock()
        return known ?? theme.font(spec)
    }

    func refreshPaintOnly(_ e: Element) {
        guard !e.dirty.contains(.layout), let old = e.textLayout as? TextBox else { return }
        let s = e.style
        guard s.counter.isEmpty else { return }
        let k: TextKey
        let id = LoomHostText.id(s.spans)
        if id != nil || old.key.host != nil {
            let host = hostStatus(id, existing: old.key.host, for: e)
            guard host.matches else {
                e.invalidateLayout()
                e.dirty.insert(.layout)
                onHostLayoutInvalidated?(e)
                return
            }
            if host.resolves {
                e.textStamp = e.styleStamp
                return
            }
            k = hostFallbackKey(key(e, s))
        } else {
            k = key(e, s)
        }
        if old.key == k {
            e.textStamp = e.styleStamp
            return
        }
        _ = box(e, key: k, width: old.width)
    }

    private static func width(_ maxWidth: CGFloat) -> CGFloat {
        maxWidth.isFinite ? max(0, maxWidth.rounded(.down)) : .greatestFiniteMagnitude
    }

    private func current(_ e: Element, width: CGFloat, maxWidth: CGFloat) -> TextBox? {
        guard e.textStamp == e.styleStamp, let b = e.textLayout as? TextBox,
              b.serves(b.key.host == nil ? width : maxWidth) else { return nil }
        if b.themed, b.key.host == nil, b.paletteIdentity != self.current.identity { return nil }
        if b.checksHostRegistration {
            guard let id = b.key.host?.id ?? LoomHostText.id(e.style.spans),
                  hostStatus(id, existing: b.key.host, for: e).matches else { return nil }
        }
        return b
    }

    private func attachHost(_ box: TextBox, to e: Element) {
        e.textLayout = box
        e.textStamp = e.styleStamp
    }

    static var prepareWorkerLimit = 4

    private struct PrepareWork {
        let key: TextKey
        var existingIdeal: TextBox?
        var needsIdeal: Bool
        var widths: [CGFloat]
        let ownerJob: Int
        let ownerExact: Bool
    }

    private final class PrepareChunkResult {
        var ideals: [(job: Int, box: TextBox)] = []
        var boxes: [TextBox] = []
    }

    func prepare(_ jobs: [(key: TextKey, widths: [CGFloat])], exact: Set<Int> = [], attach owners: [Element]? = nil) {
        var work: [PrepareWork] = []
        var first: [TextKey: (job: Int, work: Int)] = [:]
        first.reserveCapacity(jobs.count)
        var ideal = [TextBox?](repeating: nil, count: owners == nil ? 0 : jobs.count)
        var duplicates: [(job: Int, of: Int)] = []
        for (j, job) in jobs.enumerated() {
            let key = job.key.hashingContentOnce()
            let probed = job.widths.isEmpty
            if probed, let b = cached(key, width: .greatestFiniteMagnitude) {
                if owners != nil { ideal[j] = b }
                continue
            }
            let isExact = !probed && exact.contains(j)
            if let f = first[key] {
                if owners != nil { duplicates.append((j, f.job)) }
                var wi = f.work
                if !isExact {
                    if wi >= 0 {
                        if !work[wi].needsIdeal && work[wi].existingIdeal == nil {
                            if let b = cached(key, width: .greatestFiniteMagnitude) {
                                work[wi].existingIdeal = b
                            } else {
                                work[wi].needsIdeal = true
                            }
                        }
                    } else if cached(key, width: .greatestFiniteMagnitude) == nil {
                        wi = work.count
                        first[key] = (f.job, wi)
                        work.append(PrepareWork(key: key, existingIdeal: nil, needsIdeal: true, widths: [], ownerJob: -1, ownerExact: false))
                    }
                }
                if !probed {
                    let known = wi >= 0 ? work[wi].existingIdeal : nil
                    for w in job.widths {
                        if let known, known.serves(w) { continue }
                        if wi >= 0, work[wi].widths.contains(w) { continue }
                        if cached(key, width: w) != nil { continue }
                        if wi < 0 {
                            wi = work.count
                            first[key] = (f.job, wi)
                            work.append(PrepareWork(key: key, existingIdeal: cached(key, width: .greatestFiniteMagnitude), needsIdeal: false, widths: [w], ownerJob: -1, ownerExact: false))
                        } else {
                            work[wi].widths.append(w)
                        }
                    }
                }
                continue
            }
            let knownIdeal: TextBox?
            let needsIdeal: Bool
            var pendingWidths: [CGFloat] = []
            var ownerJob = -1
            if isExact {
                let firstWidth = job.widths[0]
                if let b = cached(key, width: firstWidth) {
                    if owners != nil { ideal[j] = b }
                    knownIdeal = b.width == .greatestFiniteMagnitude ? b : nil
                    needsIdeal = false
                    for w in job.widths where w != firstWidth {
                        if b.serves(w) || pendingWidths.contains(w) { continue }
                        if cached(key, width: w) == nil { pendingWidths.append(w) }
                    }
                } else {
                    knownIdeal = cached(key, width: .greatestFiniteMagnitude)
                    needsIdeal = false
                    for w in job.widths {
                        if let knownIdeal, knownIdeal.serves(w) { continue }
                        if pendingWidths.contains(w) { continue }
                        if w == firstWidth || cached(key, width: w) == nil { pendingWidths.append(w) }
                    }
                    if owners != nil { ownerJob = j }
                }
            } else {
                if !probed, let b = cached(key, width: .greatestFiniteMagnitude) {
                    knownIdeal = b
                    needsIdeal = false
                    if owners != nil { ideal[j] = b }
                } else {
                    knownIdeal = nil
                    needsIdeal = true
                    if owners != nil { ownerJob = j }
                }
                for w in job.widths {
                    if let knownIdeal, knownIdeal.serves(w) { continue }
                    if pendingWidths.contains(w) { continue }
                    if cached(key, width: w) == nil { pendingWidths.append(w) }
                }
            }
            guard needsIdeal || !pendingWidths.isEmpty else {
                first[key] = (j, -1)
                continue
            }
            first[key] = (j, work.count)
            work.append(PrepareWork(key: key, existingIdeal: knownIdeal, needsIdeal: needsIdeal, widths: pendingWidths, ownerJob: ownerJob, ownerExact: isExact))
        }
        if !work.isEmpty {
            let workers = min(work.count, max(1, Self.prepareWorkerLimit))
            if workers == 1 {
                var produced: [TextBox] = []
                produced.reserveCapacity(work.count)
                autoreleasepool {
                    for item in work {
                        let out = layoutGroup(item.key, existingIdeal: item.existingIdeal, needsIdeal: item.needsIdeal, widths: item.widths, generation: nil)
                        if item.ownerJob >= 0, let b = item.ownerExact ? (out.boxes.first ?? out.ideal) : out.ideal { ideal[item.ownerJob] = b }
                        produced.append(contentsOf: out.boxes)
                    }
                }
                insertBatch(produced, generation: nil)
            } else {
                let chunks = (0..<workers).map { _ in PrepareChunkResult() }
                let total = work.count
                DispatchQueue.concurrentPerform(iterations: workers) { worker in
                    let chunk = chunks[worker]
                    let start = worker * total / workers
                    let end = (worker + 1) * total / workers
                    chunk.boxes.reserveCapacity(end - start)
                    autoreleasepool {
                        for idx in start..<end {
                            let item = work[idx]
                            let out = layoutGroup(item.key, existingIdeal: item.existingIdeal, needsIdeal: item.needsIdeal, widths: item.widths, generation: nil)
                            if item.ownerJob >= 0, let b = item.ownerExact ? (out.boxes.first ?? out.ideal) : out.ideal { chunk.ideals.append((item.ownerJob, b)) }
                            chunk.boxes.append(contentsOf: out.boxes)
                        }
                    }
                }
                var totalBoxes = 0
                for chunk in chunks { totalBoxes += chunk.boxes.count }
                var allBoxes: [TextBox] = []
                allBoxes.reserveCapacity(totalBoxes)
                for chunk in chunks {
                    for pair in chunk.ideals { ideal[pair.job] = pair.box }
                    allBoxes.append(contentsOf: chunk.boxes)
                }
                insertBatch(allBoxes, generation: nil)
            }
        }
        guard let owners else { return }
        for d in duplicates { ideal[d.job] = ideal[d.of] }
        for j in 0..<owners.count {
            guard let b = ideal[j] else { continue }
            let e = owners[j]
            guard e.awaitsMeasure else { continue }
            e.textLayout = b
            e.textStamp = e.styleStamp
        }
    }

    func isCached(_ k: TextKey, width: CGFloat) -> Bool { cached(k, width: TextSystem.width(width)) != nil }

    func cachedBox(_ k: TextKey, width: CGFloat, generation: Int? = nil) -> TextBox? {
        cached(k, width: TextSystem.width(width), generation: generation)
    }

    func takeDeferred() -> [(element: Element, key: TextKey, width: CGFloat)] {
        defer { deferred = [] }
        return deferred
    }

    private func estimate(_ e: Element, key k: TextKey, width: CGFloat) -> CGSize? {
        if let b = e.textLayout as? TextBox, b.key == k, b.serves(width) { return nil }
        guard cached(k, width: width) == nil, let ideal = cached(k, width: .greatestFiniteMagnitude), ideal.lineHeight > 0 else { return nil }
        deferred.append((e, k.hashingContentOnce(), width))
        var lines = max(1, Int((ideal.size.width / max(1, width)).rounded(.up)))
        if k.lineLimit > 0 { lines = min(lines, k.lineLimit) } else if k.truncates { lines = 1 }
        let spacing = k.font.lineHeightBits != 0 ? 0 : floor(ideal.lineHeight * 0.12)
        return CGSize(width: min(ideal.size.width, width), height: CGFloat(lines) * (ideal.lineHeight + spacing))
    }

    func box(_ e: Element, maxWidth: CGFloat) -> TextBox {
        let width = TextSystem.width(maxWidth)
        if let b = current(e, width: width, maxWidth: maxWidth) { hits += 1; return b }
        let (k, hosted) = resolveHost(key(e), reusing: e.textLayout as? TextBox)
        if let hosted {
            attachHost(hosted, to: e)
            return hosted
        }
        return box(e, key: k, width: width)
    }

    private func box(_ e: Element, key k: TextKey, width: CGFloat) -> TextBox {
        if let b = e.textLayout as? TextBox, b.key == k, b.serves(width), adopt(b) {
            hits += 1
            e.textStamp = e.styleStamp
            return b
        }
        e.textStamp = e.styleStamp
        let k = k.hashingContentOnce()
        if let b = cached(k, width: width) {
            hits += 1
            e.textLayout = b
            return b
        }
        let b = layout(k, width: width, generation: nil) ?? TextBox(key: k, width: width, lines: [], origins: [], size: .zero)
        mainLayouts += 1
        if b.wrapped && width < .greatestFiniteMagnitude { learn(e.node, width) }
        insert(b, generation: nil)
        e.textLayout = b
        return b
    }

    private func cached(_ k: TextKey, width: CGFloat, generation g: Int? = nil) -> TextBox? {
        let (k, hosted) = resolveHost(k, generation: g)
        if let hosted { return hosted.serves(width) ? hosted : nil }
        lock.lock()
        defer { lock.unlock() }
        var c = BoxCache()
        swap(&c, &boxCache)
        defer { swap(&c, &boxCache) }
        guard g == nil || g == generation, let i = c.find(k), let j = c.entries[Int(i)].boxes.firstIndex(where: { $0.serves(width) }) else { return nil }
        let b = c.entries[Int(i)].boxes[j]
        guard adoptLocked(b) else {
            if c.entries[Int(i)].boxes.count == 1 {
                c.remove(i)
            } else {
                c.entries[Int(i)].boxes.remove(at: j)
            }
            tally(-1, c.entries[Int(i)])
            return nil
        }
        c.touch(i)
        return b
    }

    @inline(__always) private func adoptLocked(_ b: TextBox) -> Bool {
        if let host = b.key.host {
            guard let entry = hostEntryLocked(host.id) else { return false }
            return matchesHostLocked(host, id: host.id, entry: entry)
        }
        guard b.paletteIdentity != current.identity else { return true }
        guard b.themed, !b.keepsColors(current) else {
            b.paletteIdentity = current.identity
            return true
        }
        guard b.recolorable, !b.backgroundInks.contains(where: { (current.colorOrNil($0)?.alpha ?? 0) == 0 }),
              !b.inkRanges.contains(where: { current.color(b.inks[$0.ink].ref, default: "text").alpha == 0 }) else { return false }
        b.recolor(current)
        return true
    }

    func adopt(_ b: TextBox) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return adoptLocked(b)
    }

    private func insert(_ b: TextBox, generation g: Int?) {
        guard b.key.host == nil else { return }
        lock.lock()
        defer { lock.unlock() }
        if let g = g, g != generation { return }
        var c = BoxCache()
        swap(&c, &boxCache)
        defer { swap(&c, &boxCache) }
        insertLocked(b, into: &c)
    }

    private func insertBatch(_ boxes: [TextBox], generation g: Int?) {
        guard !boxes.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        if let g = g, g != generation { return }
        var c = BoxCache()
        swap(&c, &boxCache)
        defer { swap(&c, &boxCache) }
        for b in boxes where b.key.host == nil { insertLocked(b, into: &c) }
    }

    private func insertLocked(_ b: TextBox, into c: inout BoxCache) {
        if let i = c.find(b.key) {
            if b.width == .greatestFiniteMagnitude {
                if c.entries[Int(i)].boxes.contains(where: { $0.width == .greatestFiniteMagnitude }) {
                    c.touch(i)
                    return
                }
            } else {
                let finiteLimit = liveResizing ? 1 : 2
                var finiteCount = 0
                var oldestFinite = -1
                for (j, existing) in c.entries[Int(i)].boxes.enumerated() where existing.width < .greatestFiniteMagnitude {
                    if existing.width == b.width {
                        c.touch(i)
                        return
                    }
                    if oldestFinite < 0 { oldestFinite = j }
                    finiteCount += 1
                }
                while finiteCount >= finiteLimit, oldestFinite >= 0 {
                    c.entries[Int(i)].boxes.remove(at: oldestFinite)
                    tally(-1, c.entries[Int(i)])
                    finiteCount -= 1
                    oldestFinite = c.entries[Int(i)].boxes.firstIndex(where: { $0.width < .greatestFiniteMagnitude }) ?? -1
                }
            }
            c.entries[Int(i)].boxes.append(b)
            c.touch(i)
            tally(1, c.entries[Int(i)])
        } else {
            let i: Int32
            let units = TextSystem.cacheUnits(b.key)
            let spans = !b.key.spans.isNull
            if let slot = c.freeSlots.popLast() {
                i = slot
                c.entries[Int(i)].boxes = [b]
                c.entries[Int(i)].units = units
                c.entries[Int(i)].spans = spans
            } else {
                i = Int32(c.entries.count)
                c.entries.append(Entry(boxes: [b], older: -1, newer: -1, units: units, spans: spans))
            }
            c.index.insert(i, hash: b.key.hashValue)
            c.linkNewest(i)
            tally(1, c.entries[Int(i)])
        }
        while c.oldest >= 0 && (cacheCount > cacheLimit || (cacheUnits > cacheUnitLimit && c.oldest != c.newest)) {
            evictLocked(c.oldest, from: &c)
        }
        var i = c.oldest
        while cacheSpanUnits > cacheUnitLimit && i != c.newest {
            let newer = c.entries[Int(i)].newer
            if c.entries[Int(i)].spans { evictLocked(i, from: &c) }
            i = newer
        }
    }

    private func evictLocked(_ i: Int32, from c: inout BoxCache) {
        tally(-c.entries[Int(i)].boxes.count, c.entries[Int(i)])
        c.remove(i)
        evictionCount += 1
    }

    private func tally(_ boxes: Int, _ entry: Entry) {
        cacheCount += boxes
        if entry.spans { cacheSpanUnits += boxes * entry.units } else { cacheUnits += boxes * entry.units }
    }

    static func ink(_ text: String, _ e: Element) -> ColorRef? { ink(text, e, e.style) }

    static func cacheUnits(_ key: TextKey) -> Int {
        max(1, key.text.utf16.count + LoomSpans.plainText(key.spans).utf16.count + key.markdown.utf16.count)
    }

    static func ink(_ text: String, _ e: Element, _ s: ElementStyle) -> ColorRef? {
        if case let .spans(parsed) = s.spans, parsed.isPlain, s.markdown.isEmpty { return nil }
        if !s.spans.isNull || s.markdown == LoomRichMarkdown.mode { return e.effectiveForeground ?? .token("text") }
        guard !s.markdown.isEmpty, text.contains("[") || (s.markdownInk != nil && text.contains("**")) else { return nil }
        return e.effectiveForeground ?? .token("text")
    }

    static func hasMarkup(_ e: Element) -> Bool { e.style.hasMarkup }

    static func markup(_ e: Element) -> (string: String, links: [(range: NSRange, target: String)]) {
        if !e.style.spans.isNull { let r = spanText(e.style.spans, markdown: e.style.markdown, boldInk: e.style.markdownInk, linkWeight: e.style.markdownLink); return (r.string, r.links) }
        if e.style.markdown == LoomRichMarkdown.mode { let r = LoomRichMarkdown.parse(e.style.text); return (r.string, r.links) }
        let md = LoomMarkdown.parse(e.style.text, bold: e.style.markdown != LoomMarkdown.linksOnly)
        return (md.string, md.links)
    }

    static func spanText(_ spans: Value, markdown: String, boldInk: ColorRef?, linkWeight: String = "") -> LoomRichText {
        LoomSpans.parse(spans, markdown: markdown, boldInk: boldInk, linkWeight: linkWeight)
    }

    public static func key(text: String, like e: Element) -> TextKey {
        let s = e.style
        let text = s.spans.isNull ? text : ""
        var k = TextKey(text: text, font: e.effectiveFont, lineLimit: s.lineLimit, align: s.textAlign, strike: s.strikethrough, underline: s.underline, markdown: s.markdown, ink: TextSystem.ink(text, e, s), boldInk: s.markdownInk, spans: s.spans, linkWeight: s.markdownLink, truncation: s.truncation, smooth: s.smoothFonts, legacyStrike: s.legacyStrike, firstLineIndent: s.firstLineIndent, naturalAlignment: s.naturalTextAlignment, linkInk: s.markdownLinkInk)
        k.kern = s.kerning
        return k
    }

    static func key(spans: Value, from template: TextKey, ink: ColorRef) -> TextKey {
        var k = template
        k.text = ""
        k.spans = spans
        k.ink = ink
        if case let .spans(parsed) = spans, parsed.isPlain, k.markdown.isEmpty { k.ink = nil }
        return k
    }

    public func warm(_ keys: [TextKey]) {
        warm(keys.map { ($0, []) }, generation: currentGeneration)
    }

    func warm(_ jobs: [(key: TextKey, widths: [CGFloat])], generation g: Int) {
        for (key, widths) in jobs {
            let job = (key: key.hashingContentOnce(), widths: widths)
            var ideal = cached(job.key, width: .greatestFiniteMagnitude, generation: g)
            if ideal == nil {
                guard let b = layout(job.key, width: .greatestFiniteMagnitude, generation: g) else { return }
                insert(b, generation: g)
                lock.lock(); warmedCount += 1; lock.unlock()
                ideal = b
            }
            for w in job.widths where (ideal?.size.width ?? 0) > w && cached(job.key, width: w, generation: g) == nil {
                guard let b = layout(job.key, width: w, generation: g) else { return }
                insert(b, generation: g)
                lock.lock(); warmedCount += 1; lock.unlock()
            }
        }
    }

    func warmWrapped(_ jobs: [(key: TextKey, width: CGFloat)], generation g: Int) {
        for job in jobs where cached(job.key, width: job.width, generation: g) == nil {
            guard let b = layout(job.key, width: job.width, generation: g) else { return }
            insert(b, generation: g)
            lock.lock(); warmedCount += 1; lock.unlock()
        }
    }

    func layout(_ k: TextKey, width: CGFloat, generation g: Int?) -> TextBox? {
        let (k, hosted) = resolveHost(k, generation: g)
        if let hosted { return hosted }
        lock.lock()
        if let g = g, g != generation {
            lock.unlock()
            return nil
        }
        let resizing = liveResizing
        let identity = current.identity
        let palette = paletteKey ?? {
            let key = LoomSharedTextBoxes.palette(current)
            paletteKey = key
            return key
        }()
        lock.unlock()
        guard !k.secret, let pool = sharedBoxes else {
            let natural = width < .greatestFiniteMagnitude && !k.secret && (k.lineLimit == 1 || k.truncates) ? localNaturalBox(k, palette: identity) : nil
            if let natural, natural.serves(width) { return natural }
            return shape(k, width: width, generation: g, natural: natural)
        }
        let shared = LoomSharedTextBoxes.Key(palette: palette, text: k, width: width)
        if let b = pool.get(shared), !b.themed || b.paletteIdentity == identity { return b }
        var natural: TextBox?
        if width < .greatestFiniteMagnitude {
            if let ideal = pool.get(LoomSharedTextBoxes.Key(palette: palette, text: k, width: .greatestFiniteMagnitude)),
               !ideal.themed || ideal.paletteIdentity == identity {
                if ideal.serves(width) { return ideal }
                natural = ideal
            } else if k.lineLimit == 1 || k.truncates, let ideal = localNaturalBox(k, palette: identity) {
                if ideal.serves(width) { return ideal }
                natural = ideal
            }
        }
        guard let b = k.highlights.flatMap({ highlighted(k, $0, width: width, generation: g) }) ?? shape(k, width: width, generation: g, natural: natural) else { return nil }
        if b.images.isEmpty, !resizing || b.width == .greatestFiniteMagnitude {
            pool.set(b.width == .greatestFiniteMagnitude ? LoomSharedTextBoxes.Key(palette: palette, text: k, width: .greatestFiniteMagnitude) : shared, b)
        }
        return b
    }

    private func highlighted(_ k: TextKey, _ highlights: (text: LoomRichText, plain: TextKey), width: CGFloat, generation g: Int?) -> TextBox? {
        let theme = theme, font = cachedFont(k.font), runs = highlights.text.runs
        let borders = zip(runs, runs.dropFirst()).filter { $0.color != $1.color }.map(\.1.location)
        guard theme.nativeFont(k.font) == nil, font.fontName.hasPrefix("."), runs.last.map({ NSMaxRange($0.range) }) ?? .max <= 1_024,
              borders.isEmpty || LoomGlyphCaretRules.keepsGlyphs(recoloredAt: borders, in: highlights.text.string) else { return nil }
        let plain = highlights.plain.hashingContentOnce()
        if let box = cached(plain, width: width, generation: g) { return box.highlighted(k, highlights.text, font: font, theme: theme) }
        guard let box = layout(plain, width: width, generation: g) else { return nil }
        insert(box, generation: g)
        return box.highlighted(k, highlights.text, font: font, theme: theme)
    }

    private func layoutGroup(_ k: TextKey, existingIdeal: TextBox?, needsIdeal: Bool, widths: [CGFloat], generation g: Int?) -> (ideal: TextBox?, boxes: [TextBox], aborted: Bool) {
        let (k, hosted) = resolveHost(k, generation: g)
        if let hosted { return (hosted, [], false) }
        lock.lock()
        if let g = g, g != generation {
            lock.unlock()
            return (nil, [], true)
        }
        let resizing = liveResizing
        let theme = current
        let identity = theme.identity
        let palette = paletteKey ?? {
            let key = LoomSharedTextBoxes.palette(theme)
            paletteKey = key
            return key
        }()
        let known = fonts[k.font]
        let revision = generation
        lock.unlock()
        let pool = k.secret ? nil : sharedBoxes
        var ideal = existingIdeal
        var boxes: [TextBox] = []
        if ideal == nil, needsIdeal, let pool,
           let shared = pool.get(LoomSharedTextBoxes.Key(palette: palette, text: k, width: .greatestFiniteMagnitude)),
           !shared.themed || shared.paletteIdentity == identity {
            ideal = shared
            boxes.append(shared)
        }
        var pending: [CGFloat] = []
        for w in widths {
            if let ideal, ideal.serves(w) { continue }
            if let pool, let shared = pool.get(LoomSharedTextBoxes.Key(palette: palette, text: k, width: w)),
               !shared.themed || shared.paletteIdentity == identity {
                boxes.append(shared)
                continue
            }
            pending.append(w)
        }
        var needShapeIdeal = needsIdeal && ideal == nil
        guard needShapeIdeal || !pending.isEmpty else { return (ideal, boxes, false) }
        let usesNativeFont = theme.nativeFont(k.font) != nil
        let nativeTruncationInk = usesNativeFont && !k.spans.isNull ? k.font.style.flatMap(theme.nativeRichTruncationInk) : nil
        let base = resolveFont(k.font, known: known, theme: theme, generation: g)
        var attrs = base.1
        attrs.apply(k, font: base.0)
        var shapedCount = 0
        defer {
            if shapedCount > 0 {
                lock.lock()
                layoutCount += shapedCount
                lock.unlock()
            }
        }
        func publish(_ box: TextBox, for width: CGFloat) {
            boxes.append(box)
            if let pool, box.images.isEmpty, !resizing || box.width == .greatestFiniteMagnitude {
                let keyWidth = box.width == .greatestFiniteMagnitude ? CGFloat.greatestFiniteMagnitude : width
                pool.set(LoomSharedTextBoxes.Key(palette: palette, text: k, width: keyWidth), box)
            }
        }
        if pool != nil, let highlights = k.highlights {
            if needShapeIdeal, let box = highlighted(k, highlights, width: .greatestFiniteMagnitude, generation: g) {
                (ideal, needShapeIdeal) = (box, false)
                publish(box, for: .greatestFiniteMagnitude)
            }
            pending.removeAll { w in
                if ideal?.serves(w) == true || boxes.contains(where: { $0.serves(w) }) { return true }
                guard let box = highlighted(k, highlights, width: w, generation: g) else { return false }
                publish(box, for: w)
                return true
            }
            guard needShapeIdeal || !pending.isEmpty else { return (ideal, boxes, false) }
        }
        if usesNativeFont, k.lineLimit == 1, k.align == .start, k.truncation != TextKey.clip, !k.text.isEmpty,
           k.font.lineHeightBits == 0, k.spans.isNull, k.markdown.isEmpty, k.firstLineIndent == 0, !k.strike, !k.underline, !k.text.contains(where: \.isNewline) {
            var sourceLine = ideal.flatMap { $0.key.text.utf8.elementsEqual(k.text.utf8) ? $0.lines.first : nil }
            if needShapeIdeal {
                let box = shapeNativeSingleLine(k, width: .greatestFiniteMagnitude, theme: theme, base: base, attrs: attrs, sourceLine: sourceLine)
                shapedCount += 1
                ideal = box
                sourceLine = box.lines.first
                publish(box, for: .greatestFiniteMagnitude)
            }
            for w in pending {
                if let ideal, ideal.serves(w) { continue }
                if boxes.contains(where: { $0.serves(w) }) { continue }
                let box = shapeNativeSingleLine(k, width: w, theme: theme, base: base, attrs: attrs, sourceLine: sourceLine)
                shapedCount += 1
                publish(box, for: w)
            }
            return (ideal, boxes, false)
        }
        if !needShapeIdeal, let natural = ideal {
            var unresolved: [CGFloat] = []
            for w in pending {
                if natural.serves(w) { continue }
                if boxes.contains(where: { $0.serves(w) }) { continue }
                if let truncated = truncateNatural(natural, key: k, width: w, theme: theme, base: base, attrs: attrs, usesNativeFont: usesNativeFont, nativeTruncationInk: nativeTruncationInk) {
                    shapedCount += 1
                    publish(truncated, for: w)
                } else {
                    unresolved.append(w)
                }
            }
            pending = unresolved
            if pending.isEmpty { return (ideal, boxes, false) }
        }
        let prepared = prepareLabel(k, theme: theme, base: base, attrs: attrs, usesNativeFont: usesNativeFont, nativeTruncationInk: nativeTruncationInk)
        var borrowed: TypesetterCache.Entry?
        let cacheable = !k.secret && prepared.string.length <= 1_024
        defer {
            if cacheable, let borrowed {
                lock.lock()
                typesetters.put(borrowed, for: k)
                lock.unlock()
            }
        }
        if needShapeIdeal {
            let minPending = pending.min()
            let preferTypesetter = minPending.map { prepared.limit > 1 && prepared.quoteRanges.isEmpty && CGFloat(prepared.string.length) * base.0.pointSize * 0.5 > $0 && !prepared.string.containsNewline } ?? false
            let box = shapePrepared(prepared, width: .greatestFiniteMagnitude, natural: nil, preferTypesetter: preferTypesetter, borrowed: &borrowed, previous: nil, revision: revision)
            shapedCount += 1
            ideal = box
            publish(box, for: .greatestFiniteMagnitude)
        }
        for w in pending {
            if let ideal, ideal.serves(w) { continue }
            if boxes.contains(where: { $0.serves(w) }) { continue }
            if let ideal, let truncated = truncateNatural(ideal, key: k, width: w, theme: theme, base: base, attrs: attrs, usesNativeFont: usesNativeFont, nativeTruncationInk: nativeTruncationInk) {
                shapedCount += 1
                publish(truncated, for: w)
                continue
            }
            let previous: WrappedText?
            if k.spans.isNull {
                previous = nil
            } else {
                lock.lock()
                previous = previousWrap?.width == w ? previousWrap : alternateWrap
                lock.unlock()
            }
            let box = shapePrepared(prepared, width: w, natural: ideal, preferTypesetter: false, borrowed: &borrowed, previous: previous, revision: revision)
            shapedCount += 1
            publish(box, for: w)
        }
        return (ideal, boxes, false)
    }

    private func localNaturalBox(_ key: TextKey, palette: Int) -> TextBox? {
        lock.lock()
        defer { lock.unlock() }
        guard let i = boxCache.find(key) else { return nil }
        return boxCache.entries[Int(i)].boxes.first { $0.width == .greatestFiniteMagnitude && $0.paletteIdentity == palette }
    }

    private struct TypesetterCache {
        struct Entry {
            let label: LoomCoreTextBackend.Label
            let breaker: LoomTypesetter.Breaker
        }

        private var recent: [TextKey: Entry] = [:]
        private var older: [TextKey: Entry] = [:]
        private var recentUnits = 0

        mutating func take(_ key: TextKey) -> Entry? {
            if let entry = recent.removeValue(forKey: key) {
                recentUnits -= entry.label.length
                return entry
            }
            return older.removeValue(forKey: key)
        }

        mutating func put(_ entry: Entry, for key: TextKey) {
            let units = entry.label.length
            if recent.count >= 256 || recentUnits + units > 32_768 {
                older = recent
                recent = [:]
                recentUnits = 0
            }
            if let previous = recent.updateValue(entry, forKey: key) { recentUnits -= previous.label.length }
            recentUnits += units
        }
    }

    private struct PreparedLabel {
        let key: TextKey
        let theme: LoomTheme
        let base: (LoomFont, LoomCoreTextBackend.Style, CGFloat, CGFloat)
        let attrs: LoomCoreTextBackend.Style
        let usesNativeFont: Bool
        let nativeTruncationInk: ColorRef?
        let string: LoomCoreTextBackend.Label
        let parsedLinks: [(range: NSRange, target: String)]
        let parsedSpoilers: [NSRange]
        let parsedEmojis: [(range: NSRange, id: String)]
        let parsedImages: [(range: NSRange, image: CGImage)]
        let backgrounds: [LoomSpanBackground<CGColor>]
        let inks: [TextInk]
        let backgroundInks: [ColorRef]
        let imageNames: [String]
        let hiddenBackground: Bool
        let quoteRanges: [(range: NSRange, quote: LoomQuote)]
        let strikes: Bool
        let legacyStrikes: [LoomLegacyStrike]
        let grid: LoomLineGrid
        let limit: Int
    }

    private static func grid(_ k: TextKey, _ base: (LoomFont, LoomCoreTextBackend.Style, CGFloat, CGFloat)) -> LoomLineGrid {
        LoomLineGrid(font: base.0, height: base.2, spacing: base.3, fixedHeight: k.font.lineHeightBits != 0 ? k.font.lineHeight(pointSize: base.0.pointSize) : nil)
    }

    private func resolveFont(_ spec: FontSpec, known: (LoomFont, LoomCoreTextBackend.Style, CGFloat, CGFloat)?, theme: LoomTheme, generation g: Int?) -> (LoomFont, LoomCoreTextBackend.Style, CGFloat, CGFloat) {
        if let f = known { return f }
        let font = theme.font(spec)
        let attrs = LoomCoreTextBackend.Style(font: font)
        let lh = floor(font.lineAscent + font.lineDescent)
        let base = (font, attrs, lh, floor(lh * 0.12))
        lock.lock()
        if g == nil || g == generation { fonts[spec] = base }
        lock.unlock()
        return base
    }

    private func shapeNativeSingleLine(_ k: TextKey, width: CGFloat, theme: LoomTheme,
                                       base: (LoomFont, LoomCoreTextBackend.Style, CGFloat, CGFloat),
                                       attrs: LoomCoreTextBackend.Style, sourceLine: LoomShapedLine?) -> TextBox {
        let original: LoomShapedLine
        if let sourceLine {
            original = sourceLine
        } else {
            let attributed = attrs.label(k.text)
            original = attributed.breaker.rest(at: 0)
        }
        let (line, truncated, truncationSource) = TextSystem.truncate(original, maxWidth: width, truncation: LoomCoreTextBackend.truncation(k.truncation)) {
            truncationToken(font: base.0, attributes: attrs)
        }
        let size = CGSize(width: ceil(TextSystem.attributedLineWidth(line)), height: base.2 + base.3)
        let x = TextSystem.attributedLineContainsRightToLeftRuns(line) ? line.pen(flush: 1, width: size.width) : 0
        let baseline = CGPoint(x: x, y: base.2 - base.3 * 2 + LoomTextBaseline.lift(base.0, lineHeight: base.2, spacing: base.3))
        let box = TextBox(key: k, width: truncated ? width : .greatestFiniteMagnitude, lines: [line],
                          origins: [baseline], size: size, usesNativeFont: true)
        box.lineHeight = base.2
        box.string = k.text as NSString
        box.paletteIdentity = theme.identity
        box.truncated = truncated
        box.truncationSource = truncationSource
        return box
    }

    private func truncateNatural(_ natural: TextBox, key k: TextKey, width: CGFloat, theme: LoomTheme,
                                 base: (LoomFont, LoomCoreTextBackend.Style, CGFloat, CGFloat),
                                 attrs: LoomCoreTextBackend.Style, usesNativeFont: Bool,
                                 nativeTruncationInk: ColorRef?) -> TextBox? {
        guard width < .greatestFiniteMagnitude, !natural.wrapped, natural.lines.count == 1,
              natural.inkColors == nil, natural.quotes.isEmpty, natural.images.isEmpty, natural.legacyStrikes.isEmpty,
              k.firstLineIndent == 0, k.truncation != TextKey.clip, k.truncation != TextKey.balance,
              (!usesNativeFont || (natural.inks.isEmpty && nativeTruncationInk == nil)),
              !k.spans.isNull || natural.key.text.utf8.elementsEqual(k.text.utf8) else { return nil }
        let limit = k.lineLimit > 0 ? k.lineLimit : (k.truncates ? 1 : Int.max)
        guard limit == 1, let original = natural.lines.first, width >= base.0.pointSize * 2 else { return nil }
        guard LoomTypesetter.lineWidth(original) > width else { return nil }
        guard let line = LoomCoreTextBackend.truncated(original, width: width, k.truncation, token: truncationToken(font: base.0, attributes: attrs)) else { return nil }
        let grid = Self.grid(k, base)
        let lineWidth = LoomTypesetter.lineWidth(line)
        let size = CGSize(width: ceil(min(width, lineWidth)), height: grid.advance)
        var x: CGFloat = 0
        if k.align != .start || k.naturalAlignment {
            if !k.naturalAlignment || TextSystem.attributedLineContainsRightToLeftRuns(line) {
                let free = size.width - lineWidth
                x += k.align == .center ? free / 2 : free
            }
        }
        let box = TextBox(key: k, width: width, lines: [line], origins: [CGPoint(x: x, y: grid.baseline(0))], size: size, usesNativeFont: usesNativeFont)
        box.links = natural.links
        box.spoilers = natural.spoilers
        box.emojis = natural.emojis
        box.images = natural.images
        box.imageScale = natural.imageScale
        box.backgrounds = natural.backgrounds
        box.inks = natural.inks
        box.backgroundInks = natural.backgroundInks
        box.imageNames = natural.imageNames
        box.hasStrike = natural.hasStrike
        box.legacyStrikes = natural.legacyStrikes
        box.hiddenBackground = natural.hiddenBackground
        box.paletteIdentity = theme.identity
        box.string = natural.string
        box.lineHeight = grid.lineHeight
        box.wrapped = true
        box.truncated = true
        box.truncationSource = original
        box.copyColors(from: natural, theme: theme)
        return box
    }

    private func prepareLabel(_ k: TextKey, theme: LoomTheme,
                              base: (LoomFont, LoomCoreTextBackend.Style, CGFloat, CGFloat),
                              attrs: LoomCoreTextBackend.Style, usesNativeFont: Bool,
                              nativeTruncationInk: ColorRef?) -> PreparedLabel {
        var parsedLinks: [(range: NSRange, target: String)] = []
        var parsedSpoilers: [NSRange] = []
        var parsedEmojis: [(range: NSRange, id: String)] = []
        var parsedImages: [(range: NSRange, image: CGImage)] = []
        var backgrounds: [LoomSpanBackground<CGColor>] = []
        var inks: [TextInk] = []
        var backgroundInks: [ColorRef] = []
        var imageNames: [String] = []
        var hiddenBackground = false
        var quoteRanges: [(range: NSRange, quote: LoomQuote)] = []
        var string: LoomCoreTextBackend.Label
        if case let .spans(parsed) = k.spans, parsed.isPlain, k.markdown.isEmpty {
            string = attrs.label(parsed.string)
        } else if !k.spans.isNull || k.markdown == LoomRichMarkdown.mode {
            let rich = !k.spans.isNull ? TextSystem.spanText(k.spans, markdown: k.markdown, boldInk: k.boldInk, linkWeight: k.linkWeight) : LoomRichMarkdown.parse(k.text)
            let built = LoomCoreTextBackend.richLabel(rich, k, attrs, base.0, theme: theme, scale: scale)
            string = built.label
            parsedLinks = rich.links
            parsedSpoilers = rich.spoilers
            parsedEmojis = rich.emojis
            for item in rich.images {
                if let image = theme.images?(item.name) {
                    parsedImages.append((item.range, image))
                    imageNames.append(item.name)
                }
            }
            backgrounds = built.backgrounds
            backgroundInks = built.backgroundInks
            inks = built.inks
            hiddenBackground = built.hiddenBackground
            quoteRanges = rich.quotes
        } else if !k.markdown.isEmpty, LoomMarkdown.needsParsing(k.text, bold: k.markdown != LoomMarkdown.linksOnly) {
            let md = LoomMarkdown.parse(k.text, bold: k.markdown != LoomMarkdown.linksOnly)
            string = LoomCoreTextBackend.markdown(md, key: k, style: attrs, theme: theme, inks: &inks)
            parsedLinks = md.links
        } else {
            string = attrs.label(k.text)
        }
        let strikes = !inks.isEmpty && (k.strike || string.length > 0 && string.hasStrike)
        var legacyStrikes: [LoomLegacyStrike] = []
        if k.legacyStrike, string.length > 0 { (string, legacyStrikes) = string.extractingStrikes(base: base.0) }
        let limit = k.lineLimit > 0 ? k.lineLimit : (k.truncates ? 1 : Int.max)
        return PreparedLabel(key: k, theme: theme, base: base, attrs: attrs, usesNativeFont: usesNativeFont,
                             nativeTruncationInk: nativeTruncationInk, string: string, parsedLinks: parsedLinks,
                             parsedSpoilers: parsedSpoilers, parsedEmojis: parsedEmojis, parsedImages: parsedImages,
                             backgrounds: backgrounds, inks: inks, backgroundInks: backgroundInks,
                             imageNames: imageNames, hiddenBackground: hiddenBackground, quoteRanges: quoteRanges,
                             strikes: strikes, legacyStrikes: legacyStrikes, grid: Self.grid(k, base), limit: limit)
    }

    private func shapePrepared(_ prepared: PreparedLabel, width: CGFloat, natural: TextBox?,
                               preferTypesetter: Bool, borrowed: inout TypesetterCache.Entry?,
                               previous: WrappedText?, revision: Int) -> TextBox {
        let k = prepared.key
        let theme = prepared.theme
        let base = prepared.base
        let attrs = prepared.attrs
        let string = prepared.string
        let firstLineIndent = min(k.firstLineIndent, max(0, width - 1))
        let exceedsWidth = natural.map { !$0.wrapped && k.firstLineIndent == 0 && k.spans.isNull && k.markdown.isEmpty && $0.size.width > ceil(width) } ?? false
        let cacheable = !k.secret && string.length <= 1_024
        func sharedBreaker() -> LoomTypesetter.Breaker {
            if let existing = borrowed { return existing.breaker }
            if cacheable {
                lock.lock()
                let entry = typesetters.take(k)
                lock.unlock()
                if let entry, entry.label == string {
                    borrowed = entry
                    return entry.breaker
                }
            }
            let entry = TypesetterCache.Entry(label: string, breaker: string.breaker)
            borrowed = entry
            return entry.breaker
        }
        var measuredLine: LoomShapedLine?
        if !exceedsWidth, prepared.quoteRanges.isEmpty, CGFloat(string.length) * base.0.pointSize * 0.12 <= width - firstLineIndent, !string.containsNewline {
            let line: LoomShapedLine
            let reusable = cacheable && width == .greatestFiniteMagnitude
            let isLabel = string.length < 32 && k.spans.isNull
            let isHighlighted = !prepared.backgrounds.isEmpty && k.spans.isNull
            if preferTypesetter || CGFloat(string.length) * base.0.pointSize * 0.5 > width - firstLineIndent || (reusable && prepared.limit > 1 && !isLabel && !isHighlighted) {
                line = sharedBreaker().rest(at: 0)
                if prepared.limit == 1 { measuredLine = line }
            } else {
                line = string.line
            }
            let w = LoomTypesetter.lineWidth(line)
            let occupied = w + firstLineIndent
            if occupied <= width {
                let free = ceil(occupied) - occupied
                let trailing = k.align == .end || (k.naturalAlignment && TextSystem.attributedLineContainsRightToLeftRuns(line))
                let x = firstLineIndent + (k.align == .center ? free / 2 : (trailing ? free : 0))
                let cacheWidth = firstLineIndent == k.firstLineIndent ? CGFloat.greatestFiniteMagnitude : width
                let box = TextBox(key: k, width: cacheWidth, lines: [line], origins: [CGPoint(x: x, y: prepared.grid.baseline(0))], size: CGSize(width: ceil(occupied), height: prepared.grid.advance), usesNativeFont: prepared.usesNativeFont)
                box.links = prepared.parsedLinks
                box.spoilers = prepared.parsedSpoilers
                box.emojis = prepared.parsedEmojis
                box.images = prepared.parsedImages
                box.imageScale = theme.resolvedImageScale(fallback: scale)
                box.backgrounds = prepared.backgrounds
                box.inks = prepared.inks
                box.backgroundInks = prepared.backgroundInks
                box.imageNames = prepared.imageNames
                box.hasStrike = prepared.strikes
                box.legacyStrikes = prepared.legacyStrikes
                box.hiddenBackground = prepared.hiddenBackground
                box.paletteIdentity = theme.identity
                box.string = string.string as NSString
                box.lineHeight = prepared.grid.lineHeight
                box.noteColors(string, theme)
                return box
            }
        }
        let length = string.length
        let reusable = length > 1_024 && length <= 32_768 && !k.spans.isNull && !k.secret && k.host == nil
            && prepared.limit == Int.max && k.truncation != TextKey.balance && firstLineIndent == 0
            && prepared.quoteRanges.isEmpty && prepared.parsedImages.isEmpty && prepared.parsedEmojis.isEmpty
            && string.startsWithLetter
            && string.isSingleParagraph
        var flow = LoomTextFlow<LoomShapedLine>(grid: prepared.grid, width: width)
        if reusable, let previous, previous.width == width, previous.palette == theme.identity, previous.lines.count >= 5 {
            let count = previous.lines.count - 3
            if string.matchesPrefix(of: previous.label, through: previous.lines[count + 1].characterRange.location) {
                flow.reuse(previous.lines[..<count], next: previous.lines[count].characterRange.location)
            }
        }
        let breaker = (flow.start > 0 ? string.tailBreaker(at: flow.start) : nil) ?? sharedBreaker()
        let mode = LoomCoreTextBackend.truncation(k.truncation)
        let lines: [LoomShapedLine], origins: [CGPoint], size: CGSize, truncated: Bool, truncationSource: LoomShapedLine?
        var quoteBoxes: [TextQuote] = []
        if !prepared.quoteRanges.isEmpty {
            let q = TextSystem.quotedLines(breaker, text: string.bridged, width: width, limit: prepared.limit, quotes: prepared.quoteRanges, lineHeight: prepared.grid.lineHeight, spacing: prepared.grid.spacing, truncation: Int(k.truncation), attrs: attrs, font: k.font, theme: theme)
            (lines, truncated, truncationSource, quoteBoxes) = (q.lines, q.truncated, q.source, q.boxes)
            size = CGSize(width: ceil(q.width), height: lines.isEmpty ? prepared.grid.advance : q.height)
            origins = quoteBoxes.isEmpty ? LoomTextFlow.aligned(q.lines, q.origins, width: size.width, k.align, natural: k.naturalAlignment) : q.origins
        } else {
            let breakWidth = k.truncation == TextKey.balance && prepared.limit == Int.max ? breaker.balancedWidth(width) : width
            flow.wrap(breaker, breakWidth: breakWidth, indent: firstLineIndent, limit: prepared.limit, clips: k.truncation == TextKey.clip) { start, count, lineWidth in
                let rest: LoomShapedLine
                if start == 0, let measuredLine {
                    rest = measuredLine
                } else if start == 0, exceedsWidth, let natural, let line = natural.lines.first, natural.key.text.utf8.elementsEqual(k.text.utf8) {
                    rest = line
                } else {
                    rest = breaker.rest(at: start)
                }
                func token() -> LoomShapedLine {
                    var tokenAttributes = attrs
                    if prepared.usesNativeFont && (!prepared.inks.isEmpty || prepared.nativeTruncationInk != nil) {
                        var inks = prepared.inks
                        let ink: Int
                        if let nativeTruncationInk = prepared.nativeTruncationInk {
                            ink = TextSystem.ink(nativeTruncationInk, "text", &inks)
                        } else {
                            let index = min(length - 1, breaker.clusterEnd(at: start, width: lineWidth))
                            ink = string.truncationInk(near: index)
                        }
                        tokenAttributes.setInk(ink, color: theme.color(inks[ink].ref, default: inks[ink].fallback))
                    }
                    return truncationToken(font: base.0, attributes: tokenAttributes)
                }
                let line = LoomTypesetter.paragraphEndLine(string.bridged, from: start, maxWidth: lineWidth, truncation: mode, token: token)
                    ?? LoomTypesetter.truncate(rest, maxWidth: lineWidth, truncation: mode, token: token, unfitted: { _ in breaker.line(at: start, count: count) }).line
                return (line, rest)
            }
            flow.align(k.align, natural: k.naturalAlignment)
            (lines, origins, size, truncated, truncationSource) = (flow.lines, flow.origins, flow.size, flow.truncated, flow.truncationSource)
        }
        let box = TextBox(key: k, width: width, lines: lines, origins: origins, size: size, usesNativeFont: prepared.usesNativeFont)
        box.links = prepared.parsedLinks
        box.spoilers = prepared.parsedSpoilers
        box.emojis = prepared.parsedEmojis
        box.images = prepared.parsedImages
        box.imageScale = theme.resolvedImageScale(fallback: scale)
        box.backgrounds = prepared.backgrounds
        var finalInks = prepared.inks
        if truncated, prepared.usesNativeFont, let nativeTruncationInk = prepared.nativeTruncationInk {
            _ = TextSystem.ink(nativeTruncationInk, "text", &finalInks)
        }
        box.inks = finalInks
        box.backgroundInks = prepared.backgroundInks
        box.imageNames = prepared.imageNames
        box.hasStrike = prepared.strikes
        box.legacyStrikes = prepared.legacyStrikes
        box.hiddenBackground = prepared.hiddenBackground
        box.paletteIdentity = theme.identity
        box.string = string.string as NSString
        box.lineHeight = prepared.grid.lineHeight
        box.wrapped = true
        box.truncated = truncated
        box.noteColors(string, theme)
        box.truncationSource = truncationSource
        box.quotes = quoteBoxes
        if reusable {
            #if (DEBUG || LOOM_BENCH) && os(macOS)
            box.canReuseWrappedLines = true
            #endif
            lock.lock()
            if revision == generation {
                if previousWrap?.width != width { alternateWrap = previousWrap }
                previousWrap = WrappedText(label: string, width: width, palette: theme.identity, lines: lines)
            }
            lock.unlock()
        }
        return box
    }

    private func shape(_ k: TextKey, width: CGFloat, generation g: Int?, natural: TextBox? = nil) -> TextBox? {
        lock.lock()
        if let g = g, g != generation {
            lock.unlock()
            return nil
        }
        layoutCount += 1
        let theme = current
        let known = fonts[k.font]
        let previous = k.spans.isNull ? nil : (previousWrap?.width == width ? previousWrap : alternateWrap)
        let revision = generation
        lock.unlock()
        let usesNativeFont = theme.nativeFont(k.font) != nil
        let nativeTruncationInk = usesNativeFont && !k.spans.isNull ? k.font.style.flatMap(theme.nativeRichTruncationInk) : nil
        let base = resolveFont(k.font, known: known, theme: theme, generation: g)
        var attrs = base.1
        attrs.apply(k, font: base.0)
        if usesNativeFont, k.lineLimit == 1, k.align == .start, k.truncation != TextKey.clip, !k.text.isEmpty,
           k.font.lineHeightBits == 0, k.spans.isNull, k.markdown.isEmpty, k.firstLineIndent == 0, !k.strike, !k.underline, !k.text.contains(where: \.isNewline) {
            let source = natural ?? (width < .greatestFiniteMagnitude && !k.secret ? localNaturalBox(k, palette: theme.identity) : nil)
            let sourceLine = source.flatMap { $0.key.text.utf8.elementsEqual(k.text.utf8) ? $0.lines.first : nil }
            return shapeNativeSingleLine(k, width: width, theme: theme, base: base, attrs: attrs, sourceLine: sourceLine)
        }
        if let natural, let truncated = truncateNatural(natural, key: k, width: width, theme: theme, base: base, attrs: attrs, usesNativeFont: usesNativeFont, nativeTruncationInk: nativeTruncationInk) {
            return truncated
        }
        let prepared = prepareLabel(k, theme: theme, base: base, attrs: attrs, usesNativeFont: usesNativeFont, nativeTruncationInk: nativeTruncationInk)
        var borrowed: TypesetterCache.Entry?
        let cacheable = !k.secret && prepared.string.length <= 1_024
        defer {
            if cacheable, let borrowed {
                lock.lock()
                typesetters.put(borrowed, for: k)
                lock.unlock()
            }
        }
        return shapePrepared(prepared, width: width, natural: natural, preferTypesetter: false, borrowed: &borrowed, previous: previous, revision: revision)
    }

    static func hasEmoji(_ s: ElementStyle) -> Bool {
        let spans = s.spans
        return !spans.isNull && LoomSpans.hasEmoji(spans)
    }

    static func hasSpoilers(_ s: ElementStyle) -> Bool {
        if !s.spans.isNull { return LoomSpans.hasSpoiler(s.spans) || (s.markdown == LoomRichMarkdown.mode && s.text.contains("||")) }
        return s.markdown == LoomRichMarkdown.mode && s.text.contains("||")
    }

    public func fieldBaseline(_ element: Element, height: CGFloat) -> CGFloat? {
        guard element.kind == .textField, !LoomMultilineField.applies(element),
              let metrics = Self.fieldMetrics(cachedFont(element.effectiveFont)) else { return nil }
        return (height - metrics.height) / 2 + metrics.baseline
    }

    public func firstBaseline(_ element: Element) -> CGFloat? {
        if let c = element.textLayout as? CounterBox { return c.baseline }
        return (element.textLayout as? TextBox)?.origins.first?.y
    }

    static func ink(_ ref: ColorRef?, _ fallback: String, _ inks: inout [TextInk]) -> Int {
        let ink = TextInk(ref: ref, fallback: fallback)
        if let i = inks.firstIndex(of: ink) { return i }
        inks.append(ink)
        return inks.count - 1
    }

    public func textBrokeLines(_ element: Element) -> Bool? {
        guard !deferring, element.textStamp == element.styleStamp, let box = element.textLayout as? TextBox,
              !box.checksHostRegistration, box.quotes.isEmpty, box.key.firstLineIndent == 0,
              box.key.truncation != TextKey.balance, box.size.width.rounded(.down) == box.size.width else { return nil }
        return box.truncated || box.lines.count > 1
    }

    public func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
        let width = TextSystem.width(maxWidth)
        if let b = current(element, width: width, maxWidth: maxWidth) { hits += 1; return b.size }
        if !element.style.counter.isEmpty { return counterBox(element).size }
        let (k, hosted) = resolveHost(key(element), reusing: element.textLayout as? TextBox)
        if let hosted {
            attachHost(hosted, to: element)
            return hosted.size
        }
        if deferring, let size = estimate(element, key: k, width: width) { return size }
        return box(element, key: k, width: width).size
    }

    static func key(spans: Value, style s: Style, lineLimit: Int?) -> TextKey {
        var k = TextKey(text: "", font: s.font, lineLimit: lineLimit ?? 0, align: .start, strike: false, underline: false, markdown: s.markdown, spans: spans, truncation: s.truncation)
        k.kern = s.kerning
        return k
    }

    func spanSize(_ spans: Value, style: Style, maxWidth: CGFloat, lineLimit: Int?) -> (size: CGSize, lines: Int)? {
        box(for: TextSystem.key(spans: spans, style: style, lineLimit: lineLimit), width: maxWidth).map { ($0.size, $0.lines.count) }
    }

    func box(for k: TextKey, width: CGFloat) -> TextBox? {
        let w = TextSystem.width(width)
        if let b = cached(k, width: w) { hits += 1; return b }
        guard let b = layout(k, width: w, generation: nil) else { return nil }
        insert(b, generation: nil)
        return b
    }

    func box(for k: TextKey) -> TextBox {
        if let b = cached(k, width: .greatestFiniteMagnitude) { hits += 1; return b }
        let b = layout(k, width: .greatestFiniteMagnitude, generation: nil) ?? TextBox(key: k, width: .greatestFiniteMagnitude, lines: [], origins: [], size: .zero)
        insert(b, generation: nil)
        return b
    }

    public func imageSize(_ element: Element) -> CGSize {
        let s = element.style
        let f = element.effectiveFont
        let side = f.size ?? theme.fontSizes[f.style ?? "body"]?.0 ?? 16
        if s.width == nil, s.height == nil, !s.image.isEmpty {
            let imageScale = theme.resolvedImageScale(fallback: scale)
            if let images, images.handles(s.image) {
                let key = ImageSizeKey(name: s.image, scale: imageScale)
                lock.lock()
                let cached = imageSizes[key]
                lock.unlock()
                if let cached { return cached }
                if let resolved = images.imageSize(s.image, scale: imageScale) {
                    lock.lock()
                    if imageSizes.count >= 512 { imageSizes.removeAll(keepingCapacity: true) }
                    imageSizes[key] = resolved
                    lock.unlock()
                    return resolved
                }
            } else if let size = TextSystem.themedImageSize(image: s.image, checkmark: s.checkmark, theme: theme, scale: scale) {
                noteThemedImage(element, size: size)
                return size
            } else if let size = LoomSymbolStyle.naturalSize(element) {
                return size
            }
        }
        let w = s.width.flatMap { $0.isFinite ? $0 : nil }
        let h = s.height.flatMap { $0.isFinite ? $0 : nil }
        return CGSize(width: w ?? h ?? side + 4, height: h ?? w ?? side + 4)
    }

    public func naturalImageSize(_ name: String) -> CGSize? {
        guard !name.isEmpty else { return nil }
        if let images, images.handles(name) { return images.imageSize(name, scale: theme.resolvedImageScale(fallback: scale)) }
        return TextSystem.themedImageSize(image: name, checkmark: "", theme: theme, scale: scale)
    }

    static func themedImageSize(image: String, checkmark: String, theme: LoomTheme, scale: CGFloat) -> CGSize? {
        guard let img = theme.images?(image) else { return nil }
        let imageScale = theme.resolvedImageScale(fallback: scale)
        if !checkmark.isEmpty, let mark = theme.images?(checkmark) {
            return CGSize(width: CGFloat(max(img.width, mark.width)) / imageScale, height: CGFloat(max(img.height, mark.height)) / imageScale)
        }
        return CGSize(width: CGFloat(img.width) / imageScale, height: CGFloat(img.height) / imageScale)
    }

    public func imagePlaced(_ element: Element) {
        let s = element.style
        guard s.width == nil, s.height == nil, !s.image.isEmpty, images?.handles(s.image) != true,
              let size = TextSystem.themedImageSize(image: s.image, checkmark: s.checkmark, theme: theme, scale: scale) else { return }
        noteThemedImage(element, size: size)
    }

    private func noteThemedImage(_ element: Element, size: CGSize) {
        lock.lock()
        defer { lock.unlock() }
        measuredThemedImages[ObjectIdentifier(element)] = MeasuredThemedImage(element: element, size: size)
        guard measuredThemedImages.count >= themedImagePruneThreshold else { return }
        measuredThemedImages = measuredThemedImages.filter { $0.value.element != nil }
        themedImagePruneThreshold = max(256, measuredThemedImages.count * 2)
    }

    func themedImagesResized(under next: LoomTheme) -> [Element] {
        lock.lock()
        let measured = measuredThemedImages
        lock.unlock()
        guard !measured.isEmpty else { return [] }
        var sizes: [String: CGSize?] = [:]
        var resized: [Element] = []
        for entry in measured.values {
            guard let element = entry.element else { continue }
            let s = element.style
            guard s.width == nil, s.height == nil, !s.image.isEmpty, images?.handles(s.image) != true else { continue }
            let key = s.checkmark.isEmpty ? s.image : s.image + "\n" + s.checkmark
            let size: CGSize?
            if let known = sizes[key] {
                size = known
            } else {
                size = TextSystem.themedImageSize(image: s.image, checkmark: s.checkmark, theme: next, scale: scale)
                sizes[key] = size
            }
            if size != entry.size { resized.append(element) }
        }
        return resized
    }
}
