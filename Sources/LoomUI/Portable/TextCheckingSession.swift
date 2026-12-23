import Foundation
import LoomGeometry

public struct LoomTextCheckingSession: Equatable {
    public enum Mark: Int, Equatable {
        case spelling = 1
        case grammar = 2
    }

    public enum CheckResult: Equatable {
        case spelling(NSRange)
        case grammar(range: NSRange, details: [NSRange])
    }

    public struct Flag: Equatable {
        public let range: NSRange
        public let mark: Mark

        public init(range: NSRange, mark: Mark) {
            self.range = range
            self.mark = mark
        }
    }

    public struct SubstitutionKinds: OptionSet, Equatable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        public static let quote = SubstitutionKinds(rawValue: 1 << 0)
        public static let dash = SubstitutionKinds(rawValue: 1 << 1)
        public static let correction = SubstitutionKinds(rawValue: 1 << 2)
        public static let replacement = SubstitutionKinds(rawValue: 1 << 3)
    }

    public struct SubstitutionSettings: Equatable {
        public let quote: Bool
        public let dash: Bool
        public let correction: Bool
        public let replacement: Bool

        public init(quote: Bool, dash: Bool, correction: Bool, replacement: Bool) {
            self.quote = quote
            self.dash = dash
            self.correction = correction
            self.replacement = replacement
        }
    }

    public enum SubstitutionKind: Equatable {
        case quote
        case dash
        case correction
        case replacement
    }

    public struct SubstitutionCandidate: Equatable {
        public let kind: SubstitutionKind
        public let range: NSRange
        public let replacement: String

        public init(kind: SubstitutionKind, range: NSRange, replacement: String) {
            self.kind = kind
            self.range = range
            self.replacement = replacement
        }
    }

    public struct AppliedSubstitution: Equatable {
        public let range: NSRange
        public let replacementLength: Int

        public init(range: NSRange, replacementLength: Int) {
            self.range = range
            self.replacementLength = replacementLength
        }
    }

    public var pendingRange: NSRange?
    public var skippedRange: NSRange?

    public init(pendingRange: NSRange? = nil, skippedRange: NSRange? = nil) {
        self.pendingRange = pendingRange
        self.skippedRange = skippedRange
    }

    public mutating func reset() {
        pendingRange = nil
        skippedRange = nil
    }

    public static func clamp(_ range: NSRange, length: Int) -> NSRange {
        let bound = max(0, length)
        let location = range.location == NSNotFound ? bound : min(max(0, range.location), bound)
        return NSRange(location: location, length: min(max(0, range.length), bound - location))
    }

    public mutating func recordEdit(range editedRange: NSRange, delta: Int, textLength: Int) {
        var range = editedRange
        if let pending = pendingRange {
            let shifted = pending.location >= editedRange.location
                ? NSRange(location: max(0, pending.location + delta), length: pending.length)
                : pending
            range = NSUnionRange(shifted, editedRange)
        }
        let bound = max(0, textLength)
        let location = min(max(0, range.location), bound)
        pendingRange = NSRange(location: location, length: min(max(0, range.length), bound - location))
    }

    public mutating func takePendingRange(isComposing: Bool) -> NSRange? {
        guard !isComposing, let range = pendingRange else { return nil }
        pendingRange = nil
        return range
    }

    public mutating func takeRecheckSkippedRange(selection: NSRange) -> NSRange? {
        guard let skipped = skippedRange else { return nil }
        let caret = selection.location
        if selection.length == 0, caret >= skipped.location, caret <= NSMaxRange(skipped) {
            return nil
        }
        skippedRange = nil
        return skipped
    }

    public mutating func classifyResults(_ results: [CheckResult], activeCaret: Int?, textLength: Int) -> [Flag] {
        var flags: [Flag] = []
        for result in results {
            switch result {
            case let .spelling(range):
                if let activeCaret, range.location <= activeCaret, NSMaxRange(range) >= activeCaret {
                    skippedRange = range
                    continue
                }
                let clamped = Self.clamp(range, length: textLength)
                if clamped.length > 0 {
                    flags.append(Flag(range: clamped, mark: .spelling))
                }
            case let .grammar(outer, details):
                for local in details {
                    let clamped = Self.clamp(NSRange(location: outer.location + local.location, length: local.length), length: textLength)
                    if clamped.length > 0 {
                        flags.append(Flag(range: clamped, mark: .grammar))
                    }
                }
            }
        }
        return flags
    }

    public static func nextMisspelling(in ranges: [NSRange], after selection: NSRange) -> NSRange? {
        let start = NSMaxRange(selection)
        return ranges.first(where: { $0.location >= start }) ?? ranges.first
    }

    public static func typingSubstitutionKinds(for typed: String, settings: SubstitutionSettings) -> SubstitutionKinds {
        guard let last = typed.unicodeScalars.last else { return [] }
        let boundary = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).contains(last) && typed != "'" && typed != "\""
        var kinds: SubstitutionKinds = []
        if settings.quote, typed == "\"" || typed == "'" { kinds.insert(.quote) }
        if settings.dash { kinds.insert(.dash) }
        if boundary, settings.correction { kinds.insert(.correction) }
        if boundary, settings.replacement { kinds.insert(.replacement) }
        return kinds
    }

    public static func planSubstitutions(_ candidates: [SubstitutionCandidate], caret: Int, typedLength: Int) -> [SubstitutionCandidate] {
        var accepted: [SubstitutionCandidate] = []
        for candidate in candidates {
            let range = candidate.range
            switch candidate.kind {
            case .quote:
                guard range.location <= caret - 1, NSMaxRange(range) >= caret else { continue }
            case .dash:
                guard NSMaxRange(range) >= caret - typedLength else { continue }
            case .correction, .replacement:
                guard NSMaxRange(range) == caret - typedLength else { continue }
            }
            if accepted.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) { continue }
            accepted.append(candidate)
        }
        return accepted.sorted(by: { $0.range.location > $1.range.location })
    }

    public static func adjustedCaret(from caret: Int, applied: [AppliedSubstitution], finalTextLength: Int) -> Int {
        var position = caret
        for edit in applied {
            if NSMaxRange(edit.range) <= position {
                position += edit.replacementLength - edit.range.length
            }
        }
        return min(position, finalTextLength)
    }

    public static func underlineDotRects(
        lineMinY: Double,
        lineMaxY: Double,
        baselineOffsetY: Double,
        boundsMinX: Double,
        boundsMaxX: Double,
        insetX: Double,
        originY: Double
    ) -> [LoomRect] {
        let y = min(lineMinY + baselineOffsetY + 2, lineMaxY - 2.5) + originY
        var x = boundsMinX + insetX
        var rects: [LoomRect] = []
        while x + 2.5 <= boundsMaxX + insetX {
            rects.append(LoomRect(x: x, y: y, width: 2.5, height: 2.5))
            x += 4
        }
        return rects
    }
}
