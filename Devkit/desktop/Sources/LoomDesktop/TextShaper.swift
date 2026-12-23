import CLoomHost
import Foundation
import LoomCore

final class HostTextShaper: LoomTextShaper {
    struct Cut: Hashable {
        let face: Face
        let italic: Bool
    }

    struct Metrics {
        let ascent: Double
        let descent: Double
        let font: LoomFont
    }

    struct Paragraph: Hashable {
        let text: String
        let face: Int
        let kern: Double

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.face == rhs.face && lhs.kern == rhs.kern && lhs.text.utf8.elementsEqual(rhs.text.utf8)
        }
    }

    private var cuts: [Cut] = []
    private var metrics: [Metrics] = []
    private var indices: [Cut: Int] = [:]
    private(set) var known: [Paragraph: [LoomGlyphCluster]] = [:]
    private var kept: [Paragraph: [LoomGlyphCluster]] = [:]
    private var remembers = true
    static let capacity = 1024

    func withoutRemembering<T>(_ body: () -> T) -> T {
        let before = remembers
        remembers = false
        defer { remembers = before }
        return body()
    }

    func index(_ cut: Cut) -> Int {
        if let index = indices[cut] { return index }
        let face = cut.face
        let made = loom_text_face(face.family, Float(face.size), Float(face.weight), Self.flags(cut))
        #if canImport(AppKit)
        let font = LoomFont.systemFont(ofSize: CGFloat(face.size))
        #else
        let font = LoomFont(name: face.family, size: CGFloat(face.size), ascender: CGFloat(made.ascent), descender: -CGFloat(made.descent),
                            capHeight: CGFloat(made.cap_height))
        #endif
        cuts.append(cut)
        metrics.append(Metrics(ascent: Double(made.ascent), descent: Double(made.descent), font: font))
        indices[cut] = cuts.count - 1
        return cuts.count - 1
    }

    func metrics(_ face: Face) -> Metrics { metrics[index(Cut(face: face, italic: false))] }

    func style(_ face: Face, italic: Bool = false, kern: Double = 0, attachment: Double? = nil, gap: Double = 0) -> LoomClusterStyle {
        let index = index(Cut(face: face, italic: italic))
        var style = LoomClusterStyle(font: metrics[index].font, kern: CGFloat(kern))
        style.face = index
        style.attachment = attachment.map { CGFloat($0) }
        style.gap = CGFloat(gap)
        return style
    }

    func clusters(of text: String, style: LoomClusterStyle) -> [LoomGlyphCluster] {
        let kern = Double(style.kern)
        if !text.utf8.contains(0x0A) {
            return paragraph(Paragraph(text: text, face: style.face, kern: kern))
        }
        let length = text.utf16.count
        var result: [LoomGlyphCluster] = []
        var location = 0
        for part in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let string = String(part)
            let shaped = paragraph(Paragraph(text: string, face: style.face, kern: kern))
            if location == 0 {
                result = shaped
            } else {
                for cluster in shaped {
                    result.append(LoomGlyphCluster(range: NSRange(location: location + cluster.range.location, length: cluster.range.length),
                                                   advance: cluster.advance, rightToLeft: cluster.rightToLeft))
                }
            }
            location += string.utf16.count
            if location < length {
                let space = paragraph(Paragraph(text: " ", face: style.face, kern: kern)).first?.advance ?? 0
                result.append(LoomGlyphCluster(range: NSRange(location: location, length: 1), advance: space))
            }
            location += 1
        }
        return result
    }

    func lineBreaks(in text: String) -> [Int]? { (0..<loom_text_breaks(Self.plain(text))).map { Int(loom_text_break($0)) } }

    static func plain(_ text: String) -> String { text.utf8.contains(0) ? text.replacingOccurrences(of: "\0", with: " ") : text }

    private static func flags(_ cut: Cut) -> UInt32 { (cut.italic ? 1 : 0) | (cut.face.tabular ? 8 : 0) }

    private func paragraph(_ key: Paragraph) -> [LoomGlyphCluster] {
        guard !key.text.isEmpty else { return [] }
        if let made = known[key] { return made }
        let made = kept[key] ?? shape(key)
        guard remembers else { return made }
        if known.count >= Self.capacity {
            kept = known
            known = [:]
        }
        known[key] = made
        return made
    }

    private func shape(_ key: Paragraph) -> [LoomGlyphCluster] {
        let cut = cuts[key.face]
        let count = loom_text_shape(Self.plain(key.text), cut.face.family, Float(cut.face.size), Float(cut.face.weight), Self.flags(cut), Float(key.kern))
        return (0..<count).map { index in
            let cluster = loom_text_cluster(index)
            return LoomGlyphCluster(range: NSRange(location: Int(cluster.start), length: Int(cluster.length)), advance: CGFloat(cluster.advance), rightToLeft: cluster.rtl)
        }
    }
}
