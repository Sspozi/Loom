import Foundation
import LoomCore

class HostTextIdentity: NSObject {
    let id: String
    let generation: UInt64
    let paletteIdentity: Int
    let filterID: AnyHashable?
    let smooth: Bool
    let font: FontSpec

    init(id: String, generation: UInt64, paletteIdentity: Int, filterID: AnyHashable?, smooth: Bool, font: FontSpec) {
        self.id = id
        self.generation = generation
        self.paletteIdentity = paletteIdentity
        self.filterID = filterID
        self.smooth = smooth
        self.font = font
    }

    override var hash: Int {
        var hasher = Hasher()
        hasher.combine(id)
        hasher.combine(generation)
        hasher.combine(paletteIdentity)
        hasher.combine(filterID)
        hasher.combine(smooth)
        hasher.combine(font)
        return hasher.finalize()
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? HostTextIdentity else { return false }
        return matchesRegistration(id: other.id, generation: other.generation, paletteIdentity: other.paletteIdentity, filterID: other.filterID)
            && smooth == other.smooth && font == other.font
    }

    func matchesRegistration(id: String, generation: UInt64, paletteIdentity: Int, filterID: AnyHashable?) -> Bool {
        self.id == id && self.generation == generation && self.paletteIdentity == paletteIdentity && self.filterID == filterID
    }
}

public struct TextKey: Hashable {
    struct ContentHash: Hashable {
        var value: Int?

        static func == (a: ContentHash, b: ContentHash) -> Bool { true }
        func hash(into h: inout Hasher) {}
    }

    var text: String { didSet { contentHash.value = nil } }
    var font: FontSpec
    var lineLimit: Int
    var align: Align
    var strike: Bool
    var underline: Bool
    var markdown: String = ""
    var ink: ColorRef? = nil
    var boldInk: ColorRef? = nil
    var spans: Value = .null { didSet { contentHash.value = nil } }
    var linkWeight: String = ""
    var truncation: UInt8 = 0
    var smooth: Bool = false
    var host: HostTextIdentity? = nil
    var legacyStrike = false
    var firstLineIndent: CGFloat = 0
    var hostFallback = false
    var naturalAlignment = false
    var secret = false
    var linkInk: ColorRef? = nil
    var kern: CGFloat = 0
    private(set) var contentHash = ContentHash()

    static let balance: UInt8 = 3
    static let clip: UInt8 = 4
    var truncates: Bool { truncation == 1 || truncation == 2 }

    var highlights: (text: LoomRichText, plain: TextKey)? {
        guard case let .list(items) = spans, markdown.isEmpty, kern == 0, !strike, !underline, !truncates, host == nil, !secret,
              items.contains(where: { if case let .record(span) = $0 { return span["background"] != nil } else { return false } }) else { return nil }
        let text = LoomSpans.parse(spans)
        guard text.runs.contains(where: { $0.background != nil }) else { return nil }
        let onlyPaints = text.runs.allSatisfy { run in
            var paint = LoomRun(location: run.location, length: run.length)
            paint.color = run.color
            paint.background = run.background
            paint.backgroundPadding = run.backgroundPadding
            return paint == run && (run.background == nil || run.backgroundPadding == 0)
        }
        guard onlyPaints else { return nil }
        var plain = self
        plain.spans = .list([.record(["text": .string(text.string)])])
        return (text, plain)
    }

    private var freshContentHash: Int { spans.isNull ? text.hashValue : spans.hashValue }

    func hashingContentOnce() -> TextKey {
        guard contentHash.value == nil else { return self }
        var key = self
        key.contentHash.value = freshContentHash
        return key
    }

    public func hash(into h: inout Hasher) {
        h.combine(contentHash.value ?? freshContentHash)
        h.combine(font.size)
        h.combine(lineLimit)
        if firstLineIndent > 0 { h.combine(firstLineIndent) }
        if let host { h.combine(host) }
        if naturalAlignment { h.combine(naturalAlignment) }
        if kern != 0 { h.combine(kern) }
    }
}
