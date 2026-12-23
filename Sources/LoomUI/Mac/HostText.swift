import AppKit
import LoomCore

public final class LoomHostGlyphInk {
    let bounds: CGRect

    init(_ bounds: CGRect) {
        self.bounds = bounds
    }
}

public struct LoomHostTextAction {
    public enum Area: Equatable {
        case range(NSRange)
        case rect(CGRect)
    }

    public let area: Area
    public let id: String
    public let payload: Value
    public let cursor: String
    public let label: String?

    public init(range: NSRange, id: String, payload: Value = .null, cursor: String = "pointingHand", label: String? = nil) {
        area = .range(range)
        self.id = id
        self.payload = payload
        self.cursor = cursor
        self.label = label
    }

    public init(rect: CGRect, id: String, payload: Value = .null, cursor: String = "pointingHand", label: String? = nil) {
        area = .rect(rect)
        self.id = id
        self.payload = payload
        self.cursor = cursor
        self.label = label
    }
}

public final class LoomTextKitParagraph {
    private let storage: NSTextStorage
    private let manager = NSLayoutManager()
    public let container: NSTextContainer

    public init(_ label: LoomCoreTextBackend.Label, width: CGFloat, padding: CGFloat) {
        storage = NSTextStorage(attributedString: label.bridged)
        container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = padding
        manager.backgroundLayoutEnabled = false
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
    }

    public var size: CGSize {
        manager.ensureLayout(for: container)
        return manager.usedRect(for: container).size
    }

    public func layout(size: CGSize) -> LoomHostTextLayout? {
        let breaker = LoomTypesetter.Breaker(CTTypesetterCreateWithAttributedString(storage), length: storage.length)
        var lines: [CTLine] = []
        var origins: [CGPoint] = []
        var height: CGFloat = 0
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { [manager, container] _, used, _, glyphs, _ in
            let range = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            lines.append(breaker.line(at: range.location, count: range.length))
            origins.append(CGPoint(x: used.minX + container.lineFragmentPadding, y: used.minY + manager.location(forGlyphAt: glyphs.location).y))
            height = max(height, used.height)
        }
        var result = LoomHostTextLayout(lines: lines, origins: origins, size: size, lineHeight: height, string: storage, paletteIdentity: 0, supported: true)?.withFixedColors()
        result?.nativeParagraph = self
        return result
    }

    public var boundingRect: CGRect {
        manager.boundingRect(forGlyphRange: manager.glyphRange(for: container), in: container)
    }

    public func draw(in context: CGContext, at origin: CGPoint) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        manager.drawGlyphs(forGlyphRange: manager.glyphRange(for: container), at: origin)
        NSGraphicsContext.restoreGraphicsState()
    }
}

public struct LoomHostTextLayout {
    fileprivate(set) var nativeParagraph: LoomTextKitParagraph?
    public let lines: [CTLine]
    public let origins: [CGPoint]
    public let size: CGSize
    public let lineHeight: CGFloat
    public let string: NSString
    var sourceSpans: LoomParsedSpans?
    var quotes: [TextQuote] = []
    var quoteScale: CGFloat = 2

    mutating func attach(_ spans: LoomParsedSpans, quotes: [TextQuote], scale: CGFloat) {
        sourceSpans = spans
        self.quotes = quotes
        quoteScale = scale
        estimatedCost += spans.count * MemoryLayout<LoomRun>.stride + quotes.count * MemoryLayout<TextQuote>.stride
    }

    public private(set) var links: [(range: NSRange, target: String)]
    public private(set) var actions: [LoomHostTextAction] = []
    public private(set) var backgroundFills: [(rect: CGRect, color: CGColor)]
    public private(set) var fills: [(rect: CGRect, color: CGColor)]
    public let lineFills: [[(rect: CGRect, color: CGColor)]]
    public private(set) var paletteIdentity: Int
    private var usesFixedColors = false
    public let supported: Bool
    public private(set) var spoilers: [(range: NSRange, rect: CGRect)]
    public private(set) var spoilerColor: CGColor?
    public let spoilerMaskBounds: CGRect?
    let onSpoilerReveal: (() -> Void)?
    public private(set) var emojis: [(range: NSRange, id: String, rect: CGRect)]
    public let inlineMediaTint: CGColor?
    public private(set) var decoration: LoomHostTextDecoration?
    private(set) var estimatedCost: Int
    private(set) var glyphInk: LoomHostGlyphInk?
    private(set) var usesRectangularSelection = false
    private(set) var selectionGeometry: LoomHostTextDecoration.SelectionGeometry?

    public init?(
        lines: [CTLine], origins: [CGPoint], size: CGSize, lineHeight: CGFloat,
        string: String, paletteIdentity: Int, supported: Bool,
        links: [(range: NSRange, target: String)] = [], fills: [(rect: CGRect, color: CGColor)] = [],
        backgroundFills: [(rect: CGRect, color: CGColor)] = [], vouchedKeys: Set<String> = [],
        spoilers: [(range: NSRange, rect: CGRect)] = [], spoilerColor: CGColor? = nil,
        emojis: [(range: NSRange, id: String, rect: CGRect)] = [], decoration: LoomHostTextDecoration? = nil,
        lineFills: [[(rect: CGRect, color: CGColor)]] = [], spoilerMaskBounds: CGRect? = nil,
        inlineMediaTint: CGColor? = nil, onSpoilerReveal: (() -> Void)? = nil
    ) {
        self.init(lines: lines, origins: origins, size: size, lineHeight: lineHeight, string: string, paletteIdentity: paletteIdentity,
                  supported: supported, links: links, fills: fills, backgroundFills: backgroundFills, vouchedKeys: vouchedKeys,
                  spoilers: spoilers, spoilerColor: spoilerColor, emojis: emojis, decoration: decoration, lineFills: lineFills,
                  spoilerMaskBounds: spoilerMaskBounds, inlineMediaTint: inlineMediaTint, onSpoilerReveal: onSpoilerReveal, trusted: false)
    }

    public init?(
        lines: [CTLine], origins: [CGPoint], size: CGSize, lineHeight: CGFloat,
        string: NSAttributedString, paletteIdentity: Int, supported: Bool,
        links: [(range: NSRange, target: String)] = [], fills: [(rect: CGRect, color: CGColor)] = [],
        backgroundFills: [(rect: CGRect, color: CGColor)] = [], vouchedKeys: Set<String> = [],
        spoilers: [(range: NSRange, rect: CGRect)] = [], spoilerColor: CGColor? = nil,
        emojis: [(range: NSRange, id: String, rect: CGRect)] = [], decoration: LoomHostTextDecoration? = nil,
        lineFills: [[(rect: CGRect, color: CGColor)]] = [], spoilerMaskBounds: CGRect? = nil,
        inlineMediaTint: CGColor? = nil, onSpoilerReveal: (() -> Void)? = nil
    ) {
        if supported, !Self.supportsAttributes(of: string, vouchedKeys: vouchedKeys) { return nil }
        self.init(lines: lines, origins: origins, size: size, lineHeight: lineHeight, string: string.string, paletteIdentity: paletteIdentity,
                  supported: supported, links: links, fills: fills, backgroundFills: backgroundFills, vouchedKeys: vouchedKeys,
                  spoilers: spoilers, spoilerColor: spoilerColor, emojis: emojis, decoration: decoration, lineFills: lineFills,
                  spoilerMaskBounds: spoilerMaskBounds, inlineMediaTint: inlineMediaTint, onSpoilerReveal: onSpoilerReveal, trusted: false)
    }

    init?(
        lines: [CTLine], origins: [CGPoint], size: CGSize, lineHeight: CGFloat,
        string: String, paletteIdentity: Int, supported: Bool,
        links: [(range: NSRange, target: String)] = [], fills: [(rect: CGRect, color: CGColor)] = [],
        backgroundFills: [(rect: CGRect, color: CGColor)] = [], vouchedKeys: Set<String> = [],
        spoilers: [(range: NSRange, rect: CGRect)] = [], spoilerColor: CGColor? = nil,
        emojis: [(range: NSRange, id: String, rect: CGRect)] = [], decoration: LoomHostTextDecoration? = nil,
        lineFills: [[(rect: CGRect, color: CGColor)]] = [], spoilerMaskBounds: CGRect? = nil,
        inlineMediaTint: CGColor? = nil, onSpoilerReveal: (() -> Void)? = nil, trusted: Bool
    ) {
        let lines = supported ? lines : []
        if supported, !trusted {
            guard lineFills.isEmpty || lineFills.count == lines.count else { return nil }
        }

        var glyphCount = 0
        for line in lines {
            if !trusted {
                for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                    guard Self.supportsAttributes(CTRunGetAttributes(run) as NSDictionary, vouchedKeys: vouchedKeys) else { return nil }
                }
            }
            glyphCount += CTLineGetGlyphCount(line)
        }

        self.lines = lines
        self.origins = supported ? origins : []
        self.size = CGSize(width: ceil(size.width), height: ceil(size.height))
        self.lineHeight = lineHeight
        self.string = string as NSString
        self.links = supported ? links : []
        self.backgroundFills = supported ? backgroundFills : []
        self.fills = supported ? fills : []
        self.lineFills = supported ? lineFills : []
        self.paletteIdentity = paletteIdentity
        self.supported = supported
        self.spoilers = supported ? spoilers : []
        self.spoilerColor = supported ? spoilerColor : nil
        self.spoilerMaskBounds = supported ? spoilerMaskBounds : nil
        self.onSpoilerReveal = supported && !spoilers.isEmpty ? onSpoilerReveal : nil
        self.emojis = supported ? emojis : []
        self.inlineMediaTint = supported && !emojis.isEmpty ? inlineMediaTint : nil
        self.decoration = supported ? decoration : nil
        let fillCount = self.lineFills.reduce(self.backgroundFills.count + self.fills.count) { $0 + $1.count }
        let lineFillCost = self.lineFills.count * MemoryLayout<[(CGRect, CGColor)]>.stride
        let extraCost = lineFillCost + self.spoilers.count * MemoryLayout<(NSRange, CGRect)>.stride + self.emojis.count * (MemoryLayout<(NSRange, String, CGRect)>.stride + 32)
            + (self.decoration?.cost ?? 0)
        self.estimatedCost = string.utf16.count * 2 + glyphCount * 24 + 512 + fillCount * MemoryLayout<(CGRect, CGColor)>.stride + extraCost
    }

    private static let fastSupportedTypes: Set<CFTypeID> = [CTFontGetTypeID(), CGColor.typeID, CFStringGetTypeID(), CFNumberGetTypeID(), CFBooleanGetTypeID(), CFURLGetTypeID()]

    static func supportsAttributes(of string: NSAttributedString, vouchedKeys: Set<String>) -> Bool {
        let length = string.length
        var location = 0
        while location < length {
            var range = CFRange(location: 0, length: 0)
            let attributes = CFAttributedStringGetAttributes(string, location, &range) as NSDictionary
            guard supportsAttributes(attributes, vouchedKeys: vouchedKeys) else { return false }
            location = max(location + 1, range.location + range.length)
        }
        return true
    }

    static func supportsAttributes(_ attributes: NSDictionary, vouchedKeys: Set<String>) -> Bool {
        var supported = true
        attributes.enumerateKeysAndObjects { key, value, stop in
            if !vouchedKeys.isEmpty, let name = key as? String, vouchedKeys.contains(name) { return }
            if !isSupportedAttributeObject(value as AnyObject) {
                supported = false
                stop.pointee = true
            }
        }
        return supported
    }

    private static func isSupportedAttributeObject(_ object: AnyObject) -> Bool {
        if fastSupportedTypes.contains(CFGetTypeID(object)) { return true }
        if object.isKind(of: NSColor.self) || object.isKind(of: NSParagraphStyle.self) { return true }
        return isSupportedAttribute(object)
    }

    private static func isSupportedAttribute(_ value: Any) -> Bool {
        switch value {
        case is NSFont, is NSColor, is NSNumber, is NSString, is NSURL, is NSParagraphStyle:
            return true
        default:
            let type = CFGetTypeID(value as CFTypeRef)
            return type == CTFontGetTypeID() || type == CGColor.typeID
        }
    }

    public func embeddedRect(for range: NSRange) -> CGRect? {
        guard range.location >= 0, range.location < string.length,
              range.length > 0, range.length <= string.length - range.location,
              lines.count == origins.count else { return nil }
        return TextBox.embeddedRects([range], lines: lines, origins: origins)[0]
    }

    public func measuredGlyphInk() -> LoomHostGlyphInk {
        glyphInk ?? LoomHostGlyphInk(TextBox.inkBounds(lines: lines, origins: origins))
    }

    public func withGlyphInk(_ ink: LoomHostGlyphInk) -> Self {
        var result = self
        result.glyphInk = ink
        return result
    }

    public func withLinks(_ links: [(range: NSRange, target: String)], paletteIdentity identity: Int) -> Self {
        var result = self
        result.links = supported ? links : []
        result.paletteIdentity = identity
        result.usesFixedColors = false
        return result
    }

    public func withFills(_ fills: [(rect: CGRect, color: CGColor)], backgroundFills: [(rect: CGRect, color: CGColor)] = []) -> Self {
        guard supported else { return self }
        var result = self
        result.fills = fills
        result.backgroundFills = backgroundFills
        result.estimatedCost += (fills.count + backgroundFills.count - self.fills.count - self.backgroundFills.count) * MemoryLayout<(CGRect, CGColor)>.stride
        return result
    }

    public func withSpoilers(_ spoilers: [(range: NSRange, rect: CGRect)], color: CGColor?) -> Self {
        guard supported, !spoilers.isEmpty else { return self }
        var result = self
        result.spoilers = spoilers
        result.spoilerColor = color
        result.estimatedCost += (spoilers.count - self.spoilers.count) * MemoryLayout<(NSRange, CGRect)>.stride
        return result
    }

    public func withEmojis(_ emojis: [(range: NSRange, id: String, rect: CGRect)]) -> Self {
        guard supported else { return self }
        var result = self
        result.emojis = emojis
        result.estimatedCost += (emojis.count - self.emojis.count) * (MemoryLayout<(NSRange, String, CGRect)>.stride + 32)
        return result
    }

    public func withActions(_ actions: [LoomHostTextAction]) -> Self {
        var result = self
        result.actions = supported ? actions : []
        result.estimatedCost += (result.actions.count - self.actions.count) * 96
        return result
    }

    public func withPaletteIdentity(_ identity: Int) -> Self {
        var result = self
        result.paletteIdentity = identity
        result.usesFixedColors = false
        return result
    }

    public func withHighlight(_ rects: [CGRect], color: CGColor) -> Self {
        guard supported, !rects.isEmpty else { return self }
        let inner = decoration
        let bounds = rects.reduce(inner?.bounds ?? .null) { $0.union($1) }
        var result = self
        result.decoration = LoomHostTextDecoration(
            bounds: bounds, cost: inner?.cost ?? 1024, selectionGeometry: inner?.selectionGeometry,
            drawsLiveWithConcealedSpoilers: inner?.drawsLiveWithConcealedSpoilers ?? false, clipsGlyphsToSelection: inner?.clipsGlyphsToSelection ?? false
        ) { context, pass, drawGlyphs in
            if pass == .full {
                context.setFillColor(color)
                rects.forEach { context.fill($0) }
            }
            if let inner { inner.draw(context, pass, drawGlyphs) } else { drawGlyphs() }
        }
        return result
    }

    public func withSelectionGeometry(_ geometry: LoomHostTextDecoration.SelectionGeometry) -> Self {
        guard supported else { return self }
        var result = self
        result.selectionGeometry = geometry
        return result
    }

    public func withGlyphsClippedToSelection() -> Self {
        var result = self
        let inner = decoration
        result.decoration = LoomHostTextDecoration(bounds: inner?.bounds ?? CGRect(origin: .zero, size: size), cost: inner?.cost ?? 0,
                                                  selectionGeometry: inner?.selectionGeometry,
                                                  drawsLiveWithConcealedSpoilers: inner?.drawsLiveWithConcealedSpoilers ?? false,
                                                  clipsGlyphsToSelection: true) { context, pass, draw in
            if let inner { inner.draw(context, pass, draw) } else { draw() }
        }
        return result
    }

    public func withRectangularSelection() -> Self {
        var result = self
        result.usesRectangularSelection = true
        return result
    }

    public func withFixedColors() -> Self {
        var result = self
        result.usesFixedColors = true
        return result
    }

    func matchesPalette(_ identity: Int) -> Bool {
        usesFixedColors || paletteIdentity == identity
    }
}

public struct LoomHostTextDecoration {
    public enum Pass {
        case full
        case glyphsOnly
    }

    public struct SelectionGeometry {
        let paintX: (Int, CGPoint) -> CGFloat
        let dragX: (Int) -> CGFloat
        let constrainsLeadingEdge: (Int) -> Bool

        public init(paintX: @escaping (Int, CGPoint) -> CGFloat, dragX: @escaping (Int) -> CGFloat,
                    constrainsLeadingEdge: @escaping (Int) -> Bool) {
            self.paintX = paintX
            self.dragX = dragX
            self.constrainsLeadingEdge = constrainsLeadingEdge
        }
    }

    public let bounds: CGRect
    public let cost: Int
    let selectionGeometry: SelectionGeometry?
    let drawsLiveWithConcealedSpoilers: Bool
    let clipsGlyphsToSelection: Bool
    public let draw: (CGContext, Pass, () -> Void) -> Void

    public init(bounds: CGRect, cost: Int = 1024, selectionGeometry: SelectionGeometry? = nil,
                drawsLiveWithConcealedSpoilers: Bool = false, draw: @escaping (CGContext, Pass, () -> Void) -> Void) {
        self.init(bounds: bounds, cost: cost, selectionGeometry: selectionGeometry, drawsLiveWithConcealedSpoilers: drawsLiveWithConcealedSpoilers,
                  clipsGlyphsToSelection: false, draw: draw)
    }

    public init(bounds: CGRect, cost: Int = 1024, selectionGeometry: SelectionGeometry? = nil,
                drawsLiveWithConcealedSpoilers: Bool = false, clipsGlyphsToSelection: Bool,
                draw: @escaping (CGContext, Pass, () -> Void) -> Void) {
        self.bounds = bounds
        self.cost = max(0, cost)
        self.selectionGeometry = selectionGeometry
        self.drawsLiveWithConcealedSpoilers = drawsLiveWithConcealedSpoilers
        self.clipsGlyphsToSelection = clipsGlyphsToSelection
        self.draw = draw
    }
}

final class HostTextBoxCache: NSObject {
    private struct WeakBox {
        weak var box: TextBox?
    }

    private static let limit = 256
    private let lock = NSLock()
    private var boxes: [HostTextIdentity: WeakBox] = [:]
    private var registeredBoxes: [String: TextBox] = [:]
    private var recent: [TextBox] = []
    private var insertsSincePrune = 0

    var keyCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return boxes.count + registeredBoxes.count
    }

    func box(for identity: HostTextIdentity, make: () -> TextBox) -> TextBox {
        lock.lock()
        let existing = boxLocked(for: identity)
        lock.unlock()
        if let existing { return existing }
        let made = make()
        var replaced: TextBox?
        var pruned: [HostTextIdentity: WeakBox] = [:]
        lock.lock()
        defer {
            lock.unlock()
            withExtendedLifetime((replaced, pruned)) {}
        }
        if let raced = boxLocked(for: identity) { return raced }
        if identity is RegisteredHostTextIdentity {
            replaced = registeredBoxes.updateValue(made, forKey: identity.id)
            return made
        }
        boxes[identity] = WeakBox(box: made)
        insertsSincePrune += 1
        if insertsSincePrune == Self.limit {
            pruned = boxes
            boxes = boxes.filter { $0.value.box != nil }
            insertsSincePrune = 0
        }
        return made
    }

    private func boxLocked(for identity: HostTextIdentity) -> TextBox? {
        if identity is RegisteredHostTextIdentity {
            guard let box = registeredBoxes[identity.id], box.key.host == identity else { return nil }
            return box
        }
        return boxes[identity]?.box
    }

    fileprivate func retain(_ box: TextBox) {
        var dropped: TextBox?
        lock.lock()
        defer {
            lock.unlock()
            withExtendedLifetime(dropped) {}
        }
        guard recent.last !== box else { return }
        if let index = recent.firstIndex(where: { $0 === box }) {
            recent.remove(at: index)
        } else if recent.count == Self.limit {
            dropped = recent.removeFirst()
        }
        recent.append(box)
    }

    fileprivate func remove(_ id: String, through generation: UInt64) {
        var dropped: [TextBox] = []
        lock.lock()
        defer {
            lock.unlock()
            withExtendedLifetime(dropped) {}
        }
        if let box = registeredBoxes[id], (box.key.host?.generation ?? 0) <= generation {
            registeredBoxes.removeValue(forKey: id)
            dropped.append(box)
        }
        recent.removeAll { box in
            guard let host = box.key.host, host.id == id, host.generation <= generation else { return false }
            dropped.append(box)
            return true
        }
    }
}

public final class LoomHostText {
    public static let shared = LoomHostText()
    private static let generationLock = NSLock()
    private static var generation: UInt64 = 0
    private let lock = NSLock()

    private struct Retired {
        let id: String
        let generation: UInt64
        let layout: LoomHostTextLayout
        let caches: [HostTextBoxCache]
    }

    private static func nextGenerations(_ count: Int) -> UInt64? {
        generationLock.lock()
        defer { generationLock.unlock() }
        guard UInt64(count) <= UInt64.max - generation else { return nil }
        let first = generation + 1
        generation += UInt64(count)
        return first
    }

    private struct Entry {
        let layout: LoomHostTextLayout
        let generation: UInt64
        var previous: String?
        var next: String?
        weak var firstBoxCache: HostTextBoxCache?
        var boxCaches: NSHashTable<HostTextBoxCache>?
    }

    private let limit: Int
    private let costLimit: Int
    let keepsTextForRegistration: Bool
    private var entries: [String: Entry] = [:]
    private var oldest: String?
    private var newest: String?
    private var totalCost = 0
    private var newestRegistration: UInt64 = 0

    public convenience init(limit: Int = 4000, costLimit: Int = 24 * 1024 * 1024) {
        self.init(limit: limit, costLimit: costLimit, keepsTextForRegistration: false)
    }

    public init(limit: Int = 4000, costLimit: Int = 24 * 1024 * 1024, keepsTextForRegistration: Bool) {
        self.limit = max(0, limit)
        self.costLimit = max(0, costLimit)
        self.keepsTextForRegistration = keepsTextForRegistration
    }

    func isNewestRegistration(_ generation: UInt64) -> Bool {
        guard keepsTextForRegistration else { return false }
        lock.lock()
        defer { lock.unlock() }
        return newestRegistration == generation
    }

    @discardableResult
    public func register(_ id: String, _ layout: LoomHostTextLayout) -> UInt64 {
        var retired: [Retired] = []
        lock.lock()
        let generation = Self.nextGenerations(1) ?? UInt64.max
        remove(id, into: &retired)
        linkNewest(id, Entry(layout: layout, generation: generation))
        totalCost += layout.estimatedCost
        while let oldest, entries.count > limit || totalCost > costLimit {
            remove(oldest, into: &retired)
        }
        lock.unlock()
        Self.release(retired)
        return generation
    }

    public func admit(_ batch: [(id: String, layout: LoomHostTextLayout)]) -> [UInt64]? {
        var ids: Set<String> = []
        ids.reserveCapacity(batch.count)
        var batchCost = 0
        for (id, layout) in batch {
            guard ids.insert(id).inserted else { return nil }
            batchCost += layout.estimatedCost
        }
        lock.lock()
        defer { lock.unlock() }
        guard batch.count <= limit - entries.count, batchCost <= costLimit - totalCost,
              !batch.contains(where: { entries[$0.id] != nil }),
              let first = Self.nextGenerations(batch.count) else { return nil }

        var generations: [UInt64] = []
        generations.reserveCapacity(batch.count)
        var generation = first
        for (id, layout) in batch {
            linkNewest(id, Entry(layout: layout, generation: generation))
            totalCost += layout.estimatedCost
            generations.append(generation)
            generation &+= 1
        }
        return generations
    }

    public func unregister(_ id: String) {
        var retired: [Retired] = []
        lock.lock()
        _ = Self.nextGenerations(1)
        remove(id, into: &retired)
        lock.unlock()
        Self.release(retired)
    }

    public func removeScope(_ scope: String) {
        var retired: [Retired] = []
        lock.lock()
        _ = Self.nextGenerations(1)
        let ids = entries.keys.filter { id in
            guard let separator = id.unicodeScalars.firstIndex(of: "/") else { return false }
            return id[..<separator] == scope
        }
        for id in ids { remove(id, into: &retired) }
        lock.unlock()
        Self.release(retired)
    }

    public func purge(keepingNewest count: Int) {
        var retired: [Retired] = []
        lock.lock()
        while let oldest, entries.count > max(0, count) {
            remove(oldest, into: &retired)
        }
        lock.unlock()
        Self.release(retired)
    }

    private static func release(_ retired: [Retired]) {
        for entry in retired {
            for cache in entry.caches { cache.remove(entry.id, through: entry.generation) }
        }
    }

    private func linkNewest(_ id: String, _ entry: Entry) {
        var entry = entry
        entry.previous = newest
        entry.next = nil
        entries[id] = entry
        if let newest {
            entries[newest]?.next = id
        } else {
            oldest = id
        }
        newest = id
        if keepsTextForRegistration { newestRegistration = entry.generation }
    }

    private func remove(_ id: String, into retired: inout [Retired]) {
        guard let entry = entries.removeValue(forKey: id) else { return }
        unlink(entry)
        totalCost -= entry.layout.estimatedCost
        var caches = entry.boxCaches?.allObjects ?? []
        if let first = entry.firstBoxCache { caches.append(first) }
        retired.append(Retired(id: id, generation: entry.generation, layout: entry.layout, caches: caches))
    }

    private func unlink(_ entry: Entry) {
        if let previous = entry.previous {
            entries[previous]?.next = entry.next
        } else {
            oldest = entry.next
        }
        if let next = entry.next {
            entries[next]?.previous = entry.previous
        } else {
            newest = entry.previous
            if keepsTextForRegistration {
                newestRegistration = newest.flatMap { entries[$0]?.generation } ?? 0
            }
        }
    }

    public func entry(_ id: String) -> (layout: LoomHostTextLayout, generation: UInt64)? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entryLocked(id) else { return nil }
        return (entry.layout, entry.generation)
    }

    private func entryLocked(_ id: String) -> Entry? {
        guard let entry = entries[id] else { return nil }
        if id != newest {
            unlink(entry)
            linkNewest(id, entry)
        }
        return entry
    }

    func cachedBox(_ id: String, cache: HostTextBoxCache, resolve: (LoomHostTextLayout, UInt64) -> TextBox?) -> TextBox? {
        lock.lock()
        guard let entry = entryLocked(id) else {
            lock.unlock()
            return nil
        }
        attach(cache, to: id, entry: entry)
        lock.unlock()
        guard let box = resolve(entry.layout, entry.generation) else { return nil }
        if !keepsTextForRegistration { cache.retain(box) }
        lock.lock()
        let current = entries[id]?.generation == entry.generation
        lock.unlock()
        if !current { cache.remove(id, through: entry.generation) }
        return box
    }

    private func attach(_ cache: HostTextBoxCache, to id: String, entry: Entry) {
        if let caches = entry.boxCaches {
            caches.add(cache)
        } else if let first = entry.firstBoxCache {
            if first !== cache {
                let caches = NSHashTable<HostTextBoxCache>.weakObjects()
                caches.add(first)
                caches.add(cache)
                entries[id]?.firstBoxCache = nil
                entries[id]?.boxCaches = caches
            }
        } else {
            entries[id]?.firstBoxCache = cache
        }
    }

    func boxKeyCount(in cache: HostTextBoxCache) -> Int {
        cache.keyCount
    }

    public func layout(_ id: String) -> LoomHostTextLayout? {
        entry(id)?.layout
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    public var cost: Int {
        lock.lock()
        defer { lock.unlock() }
        return totalCost
    }

    public func removeAll() {
        purge(keepingNewest: 0)
    }

    public static let spanShape = LoomShape.of(sorted: ["gen", "host", "text"])

    @inline(__always)
    public static func span(id: String, generation: Int, text: String) -> Value {
        .record(LoomRecord(shape: spanShape, values: [.int(generation), .string(id), .string(text)]))
    }

    @inline(__always)
    public static func span(id: String, generation: UInt64, text: String) -> Value {
        span(id: id, generation: Int(generation), text: text)
    }

    @inline(__always)
    public static func spans(id: String, generation: Int, text: String) -> Value {
        .list([span(id: id, generation: generation, text: text)])
    }

    @inline(__always)
    public static func spans(id: String, generation: UInt64, text: String) -> Value {
        .list([span(id: id, generation: Int(generation), text: text)])
    }

    static func id(_ spans: Value) -> String? {
        guard case let .list(items) = spans, items.count == 1, case let .record(record) = items[0],
              let id = record["host"]?.asString, !id.isEmpty else { return nil }
        return id
    }
}

public struct LoomHostTextContentFilter {
    public let id: AnyHashable
    let applyBGRA: (inout [UInt8], Int, Int, Int) -> Void

    public init(id: AnyHashable, applyBGRA: @escaping (inout [UInt8], Int, Int, Int) -> Void) {
        self.id = id
        self.applyBGRA = applyBGRA
    }

    public func draw(_ line: CTLine, in context: CGContext) {
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            draw(run, in: context, range: CFRange(location: 0, length: CTRunGetGlyphCount(run)))
        }
    }

    public func draw(_ run: CTRun, in ctx: CGContext, range: CFRange) {
        if run.hasColorGlyphs, drawColorGlyphs(run, in: ctx, range: range) { return }
        CTRunDraw(run, ctx, range)
    }

    private func drawColorGlyphs(_ run: CTRun, in ctx: CGContext, range: CFRange) -> Bool {
        var placement = ctx.textMatrix
        placement.tx = ctx.textPosition.x
        placement.ty = ctx.textPosition.y
        let bounds = CTRunGetImageBounds(run, nil, range).applying(placement).insetBy(dx: -1, dy: -1).integral
        let ctm = ctx.ctm
        let scale = max(1, abs(ctm.a * ctm.d - ctm.b * ctm.c).squareRoot())
        let width = ceil(bounds.width * scale), height = ceil(bounds.height * scale)
        guard !bounds.isNull, width > 0, height > 0, width <= 4096, height <= 4096 else { return false }
        let space = ctx.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? LoomRasterSpace.sRGB
        guard let offscreen = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: LoomBitmap.bgra) else { return false }
        offscreen.scaleBy(x: scale, y: scale)
        if ctm.d < 0 {
            offscreen.translateBy(x: 0, y: bounds.height)
            offscreen.scaleBy(x: 1, y: -1)
        }
        offscreen.translateBy(x: -bounds.minX, y: -bounds.minY)
        offscreen.textMatrix = ctx.textMatrix
        offscreen.textPosition = ctx.textPosition
        CTRunDraw(run, offscreen, range)
        guard let data = offscreen.makeImage()?.dataProvider?.data else { return false }
        let rowBytes = offscreen.bytesPerRow
        var pixels = Array(data as Data)
        guard pixels.count == rowBytes * Int(height) else { return false }
        applyBGRA(&pixels, Int(width), Int(height), rowBytes)
        guard pixels.count == rowBytes * Int(height),
              let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: Int(width), height: Int(height), bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: rowBytes, space: space, bitmapInfo: CGBitmapInfo(rawValue: LoomBitmap.bgra),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return false }
        ctx.saveGState()
        if ctm.d < 0 {
            ctx.translateBy(x: 0, y: bounds.minY + bounds.maxY)
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.draw(image, in: bounds)
        ctx.restoreGState()
        return true
    }
}

extension TextBox {
    func drawHostRun(_ run: CTRun, at origin: CGPoint, range: CFRange? = nil, in ctx: CGContext) {
        let range = range ?? CFRange(location: 0, length: CTRunGetGlyphCount(run))
        ctx.textPosition = origin
        if let filter = hostContentFilter {
            filter.draw(run, in: ctx, range: range)
        } else {
            CTRunDraw(run, ctx, range)
        }
    }
}

struct LoomInkTextLine {
    let line: CTLine
    let origin: CGPoint

    init?(label: LoomCoreTextBackend.Label, frame: CGRect, flush: CGFloat) {
        guard let layout = label.singleLine(maxWidth: frame.width), let line = layout.lines.first else { return nil }
        let x = CGFloat(CTLineGetPenOffsetForFlush(line, flush, Double(frame.width)))
        self.line = line
        origin = CGPoint(x: frame.minX + x, y: frame.minY + layout.origins[0].y)
    }

    func draw(in context: CGContext) {
        CTLineDraw(line, context)
    }
}

enum LoomHostInk {
    static var defaultFlatness: CGFloat { NSBezierPath.defaultFlatness }

    struct BezierShape {
        private let path: NSBezierPath

        static func oval(in frame: CGRect) -> BezierShape {
            BezierShape(path: NSBezierPath(ovalIn: frame))
        }

        static func roundedRect(_ frame: CGRect, radius: CGFloat) -> BezierShape {
            BezierShape(path: NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius))
        }

        func fill() { path.fill() }
        func addClip() { path.addClip() }
    }

    static func drawing(in context: CGContext, flipped: Bool?, _ body: () -> Void) -> Bool {
        if NSGraphicsContext.current?.cgContext === context {
            body()
            return true
        }
        guard let flipped else { return false }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: flipped)
        body()
        return true
    }

    static func flippedImage(size: CGSize, _ draw: @escaping (CGContext, CGRect) -> Bool) -> LoomImage {
        LoomImage(NSImage(size: size, flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            return draw(context, rect)
        })
    }
}

public struct LoomContextText {
    private enum Storage {
        case point(LoomCoreTextBackend.Label, CGPoint)
        case rect(LoomCoreTextBackend.Label, CGRect)
        case layout(AnyObject, CGPoint)
        case glyphs(NSLayoutManager, NSTextContainer, CGPoint)
    }

    private let storage: Storage
    private var calibrated = false

    public init(_ text: LoomCoreTextBackend.Label, at point: CGPoint) {
        storage = .point(text, point)
    }

    public init(_ text: LoomCoreTextBackend.Label, in rect: CGRect) {
        storage = .rect(text, rect)
    }

    @available(macOS 12, *)
    public init(_ manager: NSTextLayoutManager, at point: CGPoint) {
        storage = .layout(manager, point)
    }

    public init(_ layoutManager: NSLayoutManager, container: NSTextContainer, at point: CGPoint) {
        storage = .glyphs(layoutManager, container, point)
    }

    public func calibrated(_ enabled: Bool = true) -> LoomContextText {
        var copy = self
        copy.calibrated = enabled
        return copy
    }

    func draw(in context: CGContext, dirtyRect: CGRect) {
        guard calibrated else { return drawText(in: context, dirtyRect: dirtyRect) }
        let smooths = LoomContextTextPlan.shouldSmoothFonts(ctmA: context.ctm.a, ctmB: context.ctm.b)
        context.saveGState()
        context.setAllowsFontSubpixelPositioning(true)
        context.setShouldSubpixelPositionFonts(true)
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(smooths)
        context.setShouldSmoothFonts(smooths)
        drawText(in: context, dirtyRect: dirtyRect)
        context.restoreGState()
    }

    private func drawText(in context: CGContext, dirtyRect: CGRect) {
        switch storage {
        case let .point(text, point):
            text.draw(at: point)
        case let .rect(text, rect):
            text.draw(in: rect)
        case let .layout(storage, origin):
            guard #available(macOS 12, *), let manager = storage as? NSTextLayoutManager else { return }
            context.saveGState()
            context.translateBy(x: origin.x, y: origin.y)
            manager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
                fragment.draw(at: fragment.layoutFragmentFrame.origin, in: context)
                return true
            }
            context.restoreGState()
        case let .glyphs(manager, container, origin):
            let visible = LoomContextTextPlan.visibleGlyphRect(dirtyRect: dirtyRect, origin: origin)
            let glyphs = manager.glyphRange(forBoundingRect: visible, in: container)
            guard LoomContextTextPlan.shouldDrawGlyphs(length: glyphs.length) else { return }
            manager.drawBackground(forGlyphRange: glyphs, at: origin)
            manager.drawGlyphs(forGlyphRange: glyphs, at: origin)
        }
    }
}

public typealias LoomContextPaint = LoomPaintPlan<LoomContextCanvas>

public struct LoomContextCanvas: LoomPaintCanvas {
    public enum Shape {
        case rect(CGRect)
        case ellipse(CGRect)
        case path(CGPath)
        case bezier(NSBezierPath)

        fileprivate func addClip(in context: CGContext) {
            switch self {
            case let .rect(rect): context.clip(to: rect)
            case let .ellipse(rect):
                context.addEllipse(in: rect)
                context.clip()
            case let .path(path):
                context.addPath(path)
                context.clip()
            case let .bezier(path): path.addClip()
            }
        }

        fileprivate func fill(in context: CGContext) {
            switch self {
            case let .rect(rect): context.fill(rect)
            case let .ellipse(rect): context.fillEllipse(in: rect)
            case let .path(path):
                context.addPath(path)
                context.fillPath()
            case let .bezier(path): path.fill()
            }
        }

        fileprivate func stroke(in context: CGContext, width: CGFloat) {
            switch self {
            case let .rect(rect): context.stroke(rect)
            case let .ellipse(rect): context.strokeEllipse(in: rect)
            case let .path(path):
                context.addPath(path)
                context.strokePath()
            case let .bezier(path):
                path.lineWidth = width
                path.stroke()
            }
        }
    }

    public enum Color {
        case appKit(NSColor)
        case coreGraphics(CGColor)

        fileprivate func setFill(in context: CGContext) {
            switch self {
            case let .appKit(color): color.setFill()
            case let .coreGraphics(color): context.setFillColor(color)
            }
        }

        fileprivate func setStroke(in context: CGContext) {
            switch self {
            case let .appKit(color): color.setStroke()
            case let .coreGraphics(color): context.setStrokeColor(color)
            }
        }
    }

    let context: CGContext

    public func save() { context.saveGState() }
    public func restore() { context.restoreGState() }
    public func translate(x: CGFloat, y: CGFloat) { context.translateBy(x: x, y: y) }
    public func scale(x: CGFloat, y: CGFloat) { context.scaleBy(x: x, y: y) }
    public func concatenate(_ transform: CGAffineTransform) { context.concatenate(transform) }
    public func clip(to shape: Shape) { shape.addClip(in: context) }
    public func clip(to rect: CGRect, mask: CGImage) { context.clip(to: rect, mask: mask) }
    public func setFill(_ color: Color) { color.setFill(in: context) }
    public func setStroke(_ color: Color) { color.setStroke(in: context) }
    public func setLine(width: CGFloat) { context.setLineWidth(width) }
    public func setLine(cap: CGLineCap) { context.setLineCap(cap) }
    public func setLine(join: CGLineJoin) { context.setLineJoin(join) }
    public func setLine(dash: [CGFloat]) { context.setLineDash(phase: 0, lengths: dash) }
    public func fill(_ shape: Shape) { shape.fill(in: context) }
    public func fill(rect: CGRect) { context.fill(rect) }
    public func stroke(_ shape: Shape, width: CGFloat) { shape.stroke(in: context, width: width) }
    public func draw(text: LoomContextText, dirtyRect: CGRect) { text.draw(in: context, dirtyRect: dirtyRect) }
    public func draw(ink: LoomContextInk, dirtyRect: CGRect) { ink.draw(in: context, dirtyRect: dirtyRect) }
}

extension LoomPaintPlan where Canvas == LoomContextCanvas {
    @discardableResult
    public func draw(in context: CGContext, dirtyRect: CGRect) -> Bool {
        LoomContextInk.drawing(in: context, flipped: nil) { replay(on: LoomContextCanvas(context: context), dirtyRect: dirtyRect) }
    }

    @discardableResult
    public func draw(in context: CGContext, dirtyRect: CGRect, flipped: Bool) -> Bool {
        LoomContextInk.drawing(in: context, flipped: flipped) { replay(on: LoomContextCanvas(context: context), dirtyRect: dirtyRect) }
    }
}
