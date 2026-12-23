import Foundation

public enum GlassProgramDrawing {
    public enum EncodeResult: Equatable {
        case empty
        case encoded([UInt8])
        case noProgram
        case invalid
    }

    public static func encodeResult(frame: GlassProgramFrame, build: (GlassProgramBuilder) -> Bool) -> EncodeResult {
        let builder = GlassProgramBuilder(frame: frame)
        guard build(builder) else { return .noProgram }
        if builder.steps.isEmpty { return .empty }
        guard let bytes = builder.finish()?.encoded() else { return .invalid }
        return .encoded(bytes)
    }

    public static func encode(frame: GlassProgramFrame, build: (GlassProgramBuilder) -> Bool) -> [UInt8]? {
        switch encodeResult(frame: frame, build: build) {
        case .empty: return []
        case let .encoded(bytes): return bytes
        case .noProgram, .invalid: return nil
        }
    }

    public static func draw(frame: GlassProgramFrame, build: (GlassProgramBuilder) -> Bool, encode: (Data) -> Bool, missed: (String) -> Bool) -> Bool {
        switch encodeResult(frame: frame, build: build) {
        case .empty: return true
        case .noProgram: return missed("the glass has no program")
        case .invalid: return missed("the program is not valid")
        case let .encoded(bytes): return encode(Data(bytes)) || missed("the renderer refused the program")
        }
    }

    public static func shape<Path>(path: Path?, rect: CGRect, dark: Bool, group: [(path: Path, rect: CGRect, rounded: MetalGlassElement?)],
                                   smoothness: Double, clamp: Double, outline: (Path, CGRect) -> GlassProgramOutline?) -> GlassProgramShape? {
        if let path {
            guard let shape = outline(path, rect) else { return nil }
            return .path(shape, dark: dark)
        }
        guard !group.isEmpty else { return .analytic }
        var members: [GlassProgramMember] = []
        members.reserveCapacity(group.count)
        for member in group {
            if let element = member.rounded {
                members.append(.rounded(element, rect: member.rect.glassBox))
            } else {
                guard let shape = outline(member.path, member.rect) else { return nil }
                members.append(.path(shape))
            }
        }
        return .group(members, rect: rect.glassBox, smoothness: smoothness, clamp: clamp)
    }
}

public extension GlassProgramOutline {
    static func list(_ r: CGRect) -> [Double] { r.glassBox }
}

public extension GlassProgramContent {
    init?(bgra: Data, width: Int, height: Int, bytesPerRow: Int, rect: CGRect) {
        guard width > 0, height > 0, width <= bytesPerRow / 4 else { return nil }
        let row = width * 4
        guard bgra.count >= row, height - 1 <= (bgra.count - row) / bytesPerRow else { return nil }
        var bytes: [UInt8]
        if bytesPerRow == row {
            bytes = Array(bgra.prefix(row * height))
        } else {
            bytes = []
            bytes.reserveCapacity(row * height)
            for y in 0..<height {
                let start = bgra.startIndex + y * bytesPerRow
                bytes.append(contentsOf: bgra[start..<(start + row)])
            }
        }
        for i in stride(from: 0, to: bytes.count, by: 4) { bytes.swapAt(i, i + 2) }
        self.init(rgba: bytes, width: width, height: height, rect: rect.glassBox)
    }
}
