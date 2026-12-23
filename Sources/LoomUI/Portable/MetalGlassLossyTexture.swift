struct MetalGlassLossyTexture: Equatable {
    static let block = 64

    let width: Int
    let height: Int
    let mips: Int

    static func capture(width: Int, height: Int) -> MetalGlassLossyTexture {
        MetalGlassLossyTexture(width: padded(width), height: padded(height), mips: 1)
    }

    var key: String { "lossy/\(width)x\(height)/\(mips)" }

    private static func padded(_ side: Int) -> Int {
        (side + block - 1) / block * block
    }
}
