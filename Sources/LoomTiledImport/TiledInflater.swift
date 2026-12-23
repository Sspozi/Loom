struct TiledInflater {
    private struct Codes {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []

        init?(_ lengths: ArraySlice<Int>, isMeta: Bool = false) {
            for length in lengths { counts[length] += 1 }
            counts[0] = 0
            var left = 1
            for length in 1...15 {
                left = left * 2 - counts[length]
                if left < 0 { return nil }
            }
            let used = counts.reduce(0, +)
            if left > 0, used > 0, isMeta || used != counts[1] { return nil }
            var next = [Int](repeating: 0, count: 17)
            for length in 1...15 { next[length + 1] = next[length] + counts[length] }
            symbols = [Int](repeating: 0, count: used)
            for (symbol, length) in lengths.enumerated() where length > 0 {
                symbols[next[length]] = symbol
                next[length] += 1
            }
        }
    }

    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    private static let metaOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
    private static let fixedLiterals = Codes([Int](repeating: 8, count: 144)[...] + [Int](repeating: 9, count: 112) + [Int](repeating: 7, count: 24) + [Int](repeating: 8, count: 8))
    private static let fixedDistances = Codes([Int](repeating: 5, count: 32)[...])

    private let input: ArraySlice<UInt8>
    private let expected: Int
    private var cursor: Int
    private var held = 0
    private var heldCount = 0
    private var output: [UInt8] = []

    static func zlib(_ input: [UInt8], expected: Int) -> [UInt8]? {
        guard input.count > 6, input[0] & 0x0F == 8, input[0] >> 4 <= 7, input[1] & 0x20 == 0, (Int(input[0]) << 8 | Int(input[1])) % 31 == 0,
              let output = raw(input[2..<(input.count - 4)], expected: expected) else { return nil }
        let stored = input.suffix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return adler32(output) == stored ? output : nil
    }

    static func raw(_ input: ArraySlice<UInt8>, expected: Int) -> [UInt8]? {
        guard expected > 0 else { return nil }
        var inflater = TiledInflater(input: input, expected: expected, cursor: input.startIndex)
        guard inflater.run(), inflater.cursor == input.endIndex, inflater.output.count == expected else { return nil }
        return inflater.output
    }

    static func adler32(_ bytes: [UInt8]) -> UInt32 {
        var low: UInt32 = 1
        var high: UInt32 = 0
        for byte in bytes {
            low = (low + UInt32(byte)) % 65521
            high = (high + low) % 65521
        }
        return high << 16 | low
    }

    static func crc32(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        ~bytes.reduce(~UInt32(0)) { crcTable[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
    }

    private static let crcTable: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
    }

    private init(input: ArraySlice<UInt8>, expected: Int, cursor: Int) {
        self.input = input
        self.expected = expected
        self.cursor = cursor
    }

    private mutating func bits(_ count: Int) -> Int? {
        while heldCount < count {
            guard cursor < input.endIndex else { return nil }
            held |= Int(input[cursor]) << heldCount
            cursor += 1
            heldCount += 8
        }
        let value = held & ((1 << count) - 1)
        held >>= count
        heldCount -= count
        return value
    }

    private mutating func symbol(_ codes: Codes) -> Int? {
        var code = 0
        var first = 0
        var index = 0
        for length in 1...15 {
            guard let bit = bits(1) else { return nil }
            code |= bit
            let count = codes.counts[length]
            if code - first < count { return codes.symbols[index + code - first] }
            index += count
            first = (first + count) << 1
            code <<= 1
        }
        return nil
    }

    private mutating func run() -> Bool {
        while true {
            guard let last = bits(1), let kind = bits(2) else { return false }
            switch kind {
            case 0:
                guard copyStored() else { return false }
            case 1:
                guard let literals = Self.fixedLiterals, let distances = Self.fixedDistances, expand(literals, distances) else { return false }
            case 2:
                guard let (literals, distances) = readCodes(), expand(literals, distances) else { return false }
            default:
                return false
            }
            if last == 1 { return true }
        }
    }

    private mutating func copyStored() -> Bool {
        held = 0
        heldCount = 0
        guard let count = bits(16), let check = bits(16), count == ~check & 0xFFFF,
              count <= input.endIndex - cursor, count <= expected - output.count else { return false }
        output += input[cursor..<(cursor + count)]
        cursor += count
        return true
    }

    private mutating func readCodes() -> (Codes, Codes)? {
        guard let literalCount = bits(5).map({ $0 + 257 }), let distanceCount = bits(5).map({ $0 + 1 }), let metaCount = bits(4).map({ $0 + 4 }),
              literalCount <= 286, distanceCount <= 30 else { return nil }
        var metaLengths = [Int](repeating: 0, count: 19)
        for index in 0..<metaCount {
            guard let length = bits(3) else { return nil }
            metaLengths[Self.metaOrder[index]] = length
        }
        guard let meta = Codes(metaLengths[...], isMeta: true) else { return nil }
        var lengths: [Int] = []
        while lengths.count < literalCount + distanceCount {
            guard let code = symbol(meta) else { return nil }
            var value = 0
            var times = 1
            switch code {
            case 16:
                guard let last = lengths.last, let extra = bits(2) else { return nil }
                (value, times) = (last, extra + 3)
            case 17:
                guard let extra = bits(3) else { return nil }
                times = extra + 3
            case 18:
                guard let extra = bits(7) else { return nil }
                times = extra + 11
            default:
                value = code
            }
            guard times <= literalCount + distanceCount - lengths.count else { return nil }
            lengths += repeatElement(value, count: times)
        }
        guard lengths[256] > 0, let literals = Codes(lengths[..<literalCount]), let distances = Codes(lengths[literalCount...]) else { return nil }
        return (literals, distances)
    }

    private mutating func expand(_ literals: Codes, _ distances: Codes) -> Bool {
        while true {
            guard let code = symbol(literals) else { return false }
            if code == 256 { return true }
            if code < 256 {
                guard output.count < expected else { return false }
                output.append(UInt8(code))
                continue
            }
            guard code - 257 < Self.lengthBase.count, let lengthBits = bits(Self.lengthExtra[code - 257]),
                  let far = symbol(distances), far < Self.distanceBase.count, let distanceBits = bits(Self.distanceExtra[far]) else { return false }
            let length = Self.lengthBase[code - 257] + lengthBits
            let distance = Self.distanceBase[far] + distanceBits
            guard distance <= output.count, length <= expected - output.count else { return false }
            for _ in 0..<length { output.append(output[output.count - distance]) }
        }
    }
}
