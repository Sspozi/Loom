import Foundation

enum LoomLinkScanner {
    static let schemes: Set<String> = ["http", "https", "ftp", "tg"]

    static let zones = Set("""
    ae ai ar at au be bg bid biz bo br bs ca cc ch cl club cm cn co com cx cz de dk edu ee es eu fi fm fr gdn gl google gov gr \
    hk hn hr hu id ie il in info io ir is it jo jp kr la lc li link lk loan lt lu lv ly ma me ms mx my net nl no nz online org \
    ph pk pl pn pt pw ro rs ru sa se sg si site sk so social st tech th tm tn to tr tt tv tw ua uk us uy va vip vn wang win xin xyz za \
    рф рус укр भारत ભારત ਭਾਰਤ ไทย امارات السعودية مليسيا مصر
    """.split(separator: " ").map(String.init))

    static let zonesInAnyCase: Set<String> = ["com", "net", "org"]

    static func ranges(in units: [UInt16]) -> [NSRange] {
        var found: [NSRange] = []
        var start = 0
        while start < units.count {
            if isBreak(units[start]) {
                start += 1
                continue
            }
            var end = start + 1
            while end < units.count, !isBreak(units[end]) { end += 1 }
            scan(units, start ..< end, into: &found)
            start = end
        }
        return found
    }

    private static func scan(_ units: [UInt16], _ word: Range<Int>, into found: inout [NSRange]) {
        var cursor = word.lowerBound
        var free = word.lowerBound
        var mailNameEnd = word.lowerBound
        while cursor < word.upperBound {
            guard hostScalar(in: units, at: cursor, before: word.upperBound) != nil else {
                cursor += 1
                continue
            }
            let atom = cursor ..< atomEnd(units, from: cursor, before: word.upperBound)
            let link: Range<Int>?
            if hasSchemeMark(units, at: atom.upperBound, before: word.upperBound) {
                link = schemeLink(units, atom, word)
                if link == nil {
                    cursor = tailEnd(units, from: atom.upperBound + 3, before: word.upperBound)
                    free = cursor
                    continue
                }
            } else if atom.upperBound < word.upperBound, units[atom.upperBound] == 58,
                      atom.count >= 6,
                      atom.upperBound - 6 == atom.lowerBound || !isASCIIAlphanumeric(units[atom.upperBound - 7]),
                      text(units, (atom.upperBound - 6) ..< atom.upperBound) == "mailto" {
                link = mailtoLink(units, at: atom.upperBound, before: word.upperBound)
                if link == nil {
                    cursor = atom.upperBound + 1
                    while cursor < word.upperBound {
                        let unit = units[cursor]
                        if unit == 40 || unit == 91 || unit == 123 || openingBracket(for: unit) != nil { break }
                        cursor += 1
                    }
                    free = cursor
                    continue
                }
            } else if atom.upperBound < word.upperBound, units[atom.upperBound] == 64 {
                link = mailLink(units, at: atom.upperBound, from: free, before: word.upperBound)
            } else {
                var mail: Range<Int>?
                if atom.upperBound >= mailNameEnd, atom.upperBound < word.upperBound, units[atom.upperBound] != 35 {
                    mailNameEnd = atom.upperBound
                    while mailNameEnd < word.upperBound, isMailUnit(units, at: mailNameEnd, from: free) { mailNameEnd += 1 }
                    if mailNameEnd < word.upperBound, units[mailNameEnd] == 64 {
                        mail = mailLink(units, at: mailNameEnd, from: free, before: word.upperBound)
                    }
                }
                link = mail ?? hostLink(units, atom, word)
            }
            if let link {
                found.append(NSRange(location: link.lowerBound, length: link.count))
                free = link.upperBound
            }
            cursor = max(atom.upperBound, free)
        }
    }

    private static func schemeLink(_ units: [UInt16], _ atom: Range<Int>, _ word: Range<Int>) -> Range<Int>? {
        var start = atom.upperBound
        while start > atom.lowerBound, isASCIIAlphanumeric(units[start - 1]) { start -= 1 }
        guard schemes.contains(text(units, start ..< atom.upperBound)) else { return nil }
        let host = atom.upperBound + 3
        guard host < word.upperBound, isASCIIAlphanumeric(units[host]) || units[host] == 91 || units[host] >= 0x80 else { return nil }
        return start ..< tailEnd(units, from: host, before: word.upperBound)
    }

    private static func mailLink(_ units: [UInt16], at sign: Int, from limit: Int, before end: Int) -> Range<Int>? {
        var start = sign
        while start > limit, isMailUnit(units, at: start - 1, from: limit) { start -= 1 }
        while start < sign, !isMailLetter(units, at: start), units[start] != 95 { start += 1 }
        guard start < sign, let domain = mailDomain(units, at: sign, before: end) else { return nil }
        return start ..< domain.upperBound
    }

    private static func mailtoLink(_ units: [UInt16], at colon: Int, before end: Int) -> Range<Int>? {
        guard var cursor = mailtoRecipientEnd(units, from: colon + 1, before: end) else { return nil }
        while cursor < end, units[cursor] == 44,
              let next = mailtoRecipientEnd(units, from: cursor + 1, before: end) {
            cursor = next
        }
        if cursor < end, units[cursor] == 63 {
            cursor = tailEnd(units, from: cursor, before: end, mailtoQuery: true)
        }
        return (colon - 6) ..< cursor
    }

    private static func mailtoRecipientEnd(_ units: [UInt16], from start: Int, before end: Int) -> Int? {
        var sign = start
        while sign < end, isMailUnit(units, at: sign, from: start) {
            guard units[sign] != 35 else { return nil }
            sign += 1
        }
        guard start < sign, sign < end, units[sign] == 64,
              isMailLetter(units, at: start) || units[start] == 95 || units[start] == 37 else { return nil }
        return mailDomain(units, at: sign, before: end)?.upperBound
    }

    private static func mailDomain(_ units: [UInt16], at sign: Int, before end: Int) -> Range<Int>? {
        guard units[sign - 1] != 46, sign + 1 < end, hostScalar(in: units, at: sign + 1, before: end) != nil else { return nil }
        return domain(units, (sign + 1) ..< atomEnd(units, from: sign + 1, before: end))
    }

    private static func hostLink(_ units: [UInt16], _ atom: Range<Int>, _ word: Range<Int>) -> Range<Int>? {
        if atom.lowerBound > word.lowerBound, units[atom.lowerBound - 1] == 64 { return nil }
        guard let domain = domain(units, atom), isKnown(units, domain) else { return nil }
        var end = domain.upperBound
        guard end == atom.upperBound else { return domain }
        if end < word.upperBound, units[end] == 58 {
            var port = end + 1
            while port < word.upperBound, isDigit(units[port]) { port += 1 }
            if (2 ... 6).contains(port - end), port == word.upperBound || hostScalar(in: units, at: port, before: word.upperBound) == nil { end = port }
        }
        guard end < word.upperBound, units[end] == 35 || units[end] == 47 || units[end] == 63 else { return domain.lowerBound ..< end }
        return domain.lowerBound ..< tailEnd(units, from: end, before: word.upperBound)
    }

    private static func domain(_ units: [UInt16], _ atom: Range<Int>) -> Range<Int>? {
        var end = atom.upperBound
        while units[end - 1] == 45 { end -= 1 }
        var labels: [ArraySlice<UInt16>] = []
        for label in units[atom.lowerBound ..< end].split(separator: 46, omittingEmptySubsequences: false) + [[]] {
            if !label.isEmpty {
                guard hostScalar(in: units, at: label.startIndex, before: label.endIndex) != nil,
                      isHostEnd(in: units, at: label.index(before: label.endIndex), after: label.startIndex) else { return nil }
                labels.append(label)
            } else {
                if labels.count > 1 { return labels[0].startIndex ..< labels[labels.count - 1].endIndex }
                labels.removeAll()
            }
        }
        return nil
    }

    private static func isKnown(_ units: [UInt16], _ domain: Range<Int>) -> Bool {
        let labels = units[domain].split(separator: 46).map { String(decoding: $0, as: UTF16.self) }
        let zone = labels[labels.count - 1]
        return zones.contains(zone) || zonesInAnyCase.contains(zone.lowercased()) || (labels.count > 2 && labels[0].lowercased() == "www")
    }

    static func hasCompleteLinkTail(_ units: [UInt16], in range: Range<Int>) -> Bool {
        guard !units[range].contains(where: isBreak) else { return false }
        var limit = range.upperBound
        while limit < units.count, openingBracket(for: units[limit]) != nil { limit += 1 }
        return tailEnd(units, from: range.lowerBound, before: limit) == range.upperBound
    }

    private static func tailEnd(_ units: [UInt16], from start: Int, before limit: Int, mailtoQuery: Bool = false) -> Int {
        var open: [UInt16] = []
        var end = start
        while end < limit {
            let unit = units[end]
            let opens = unit == 40 || unit == 91 || unit == 123
            if mailtoQuery, unit == 44 || opens {
                var colon = end + 1
                while colon < limit, isASCIIAlphanumeric(units[colon]) { colon += 1 }
                if colon > end + 1, hasSchemeMark(units, at: colon, before: limit) { break }
            }
            if let opening = openingBracket(for: unit) {
                guard open.last == opening else { break }
                open.removeLast()
            } else if opens {
                open.append(unit)
            }
            end += 1
        }
        while end > start, isTrailing(units[end - 1]) { end -= 1 }
        return end
    }

    private static func openingBracket(for unit: UInt16) -> UInt16? {
        switch unit {
        case 41: return 40
        case 93: return 91
        case 125: return 123
        default: return nil
        }
    }

    private static func atomEnd(_ units: [UInt16], from start: Int, before limit: Int) -> Int {
        var end = start
        var labelScriptClass: Int?
        var followsBase = false
        while end < limit {
            let unit = units[end]
            if unit == 46 {
                labelScriptClass = nil
                followsBase = false
                end += 1
                continue
            }
            if unit == 45 || unit == 95 {
                followsBase = false
                end += 1
                continue
            }
            guard let scalar = hostScalar(in: units, at: end, before: limit, afterBase: followsBase) else { break }
            if let scriptClass = scalar.scriptClass {
                if let current = labelScriptClass, current != scriptClass { break }
                labelScriptClass = scriptClass
            }
            followsBase = true
            end += scalar.width
        }
        return end
    }

    private static func hasSchemeMark(_ units: [UInt16], at index: Int, before limit: Int) -> Bool {
        index + 2 < limit && units[index] == 58 && units[index + 1] == 47 && units[index + 2] == 47
    }

    private static func text(_ units: [UInt16], _ range: Range<Int>) -> String {
        String(decoding: units[range], as: UTF16.self).lowercased()
    }

    private static func isDigit(_ unit: UInt16) -> Bool { unit >= 48 && unit <= 57 }

    private static func isASCIIAlphanumeric(_ unit: UInt16) -> Bool {
        isDigit(unit) || (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122)
    }

    private static func hostScalar(in units: [UInt16], at index: Int, before limit: Int, afterBase: Bool = false) -> (scriptClass: Int?, width: Int)? {
        let unit = units[index]
        if unit < 0x80 { return isASCIIAlphanumeric(unit) ? (isDigit(unit) ? nil : 0, 1) : nil }
        let value: UInt32
        if (0xD800 ... 0xDBFF).contains(unit) {
            guard index + 1 < limit else { return nil }
            let low = units[index + 1]
            guard (0xDC00 ... 0xDFFF).contains(low) else { return nil }
            value = 0x10000 + ((UInt32(unit) - 0xD800) << 10) + UInt32(low) - 0xDC00
        } else {
            value = UInt32(unit)
        }
        guard let scalar = UnicodeScalar(value) else { return nil }
        let width = UTF16.width(scalar)
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark:
            return afterBase && !scalar.properties.isDefaultIgnorableCodePoint ? (nil, width) : nil
        default:
            guard scalar.properties.isAlphabetic else { return nil }
            return (value >= 0x10000 ? 2 : value >= 0x2E80 ? 1 : 0, width)
        }
    }

    private static func isHostEnd(in units: [UInt16], at index: Int, after start: Int) -> Bool {
        let lead = (0xDC00 ... 0xDFFF).contains(units[index]) && index > start && (0xD800 ... 0xDBFF).contains(units[index - 1]) ? index - 1 : index
        return hostScalar(in: units, at: lead, before: index + 1, afterBase: lead > start) != nil
    }

    private static func isMailLetter(_ units: [UInt16], at index: Int, afterBase: Bool = false) -> Bool {
        units[index] < 0x2E80 && hostScalar(in: units, at: index, before: index + 1, afterBase: afterBase) != nil
    }

    private static func isMailUnit(_ units: [UInt16], at index: Int, from start: Int) -> Bool {
        switch units[index] {
        case 35, 37, 38, 39, 43, 45, 46, 95: return true
        case 0 ..< 0x80: return isASCIIAlphanumeric(units[index])
        default:
            let followsBase = index > start && isMailLetter(units, at: index - 1, afterBase: true)
            return isMailLetter(units, at: index, afterBase: followsBase)
        }
    }

    private static func isTrailing(_ unit: UInt16) -> Bool {
        switch unit {
        case 33, 39, 40, 44, 46, 58, 59, 63, 91, 123, 0x2019, 0x2026: return true
        default: return false
        }
    }

    private static func isBreak(_ unit: UInt16) -> Bool {
        switch unit {
        case 0 ... 32, 34, 60, 62, 96, 0x7F ... 0xA0, 0xAB, 0xBB, 0x1680, 0x2000 ... 0x200C, 0x200E, 0x200F, 0x201C ... 0x201F, 0x2028 ... 0x202F,
             0x2039, 0x203A, 0x205F ... 0x2064, 0x2066 ... 0x2069, 0x3000 ... 0x3020, 0xFE30 ... 0xFE4F, 0xFEFF ... 0xFF0F, 0xFF1A ... 0xFF20, 0xFF3B ... 0xFF40, 0xFF5B ... 0xFF65: return true
        default: return false
        }
    }
}
