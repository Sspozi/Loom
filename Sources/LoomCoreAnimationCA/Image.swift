import AppKit
import LoomCore

public enum LoomAssets {
    public static func data(_ name: String) -> Data? { NSDataAsset(name: name)?.data }
}

public struct LoomImage: Hashable {
    public let nsImage: NSImage

    public init(_ image: NSImage) { nsImage = image }
    public init(_ image: CGImage, size: CGSize) { self.init(NSImage(cgImage: image, size: size)) }
    public init(size: CGSize) { self.init(NSImage(size: size)) }

    public init?(data: Data) {
        guard let image = NSImage(data: data) else { return nil }
        self.init(image)
    }

    public init?(named name: String, in bundle: Bundle? = nil) {
        guard let image = bundle.map({ $0.image(forResource: name) }) ?? NSImage(named: name) else { return nil }
        self.init(image)
    }

    @available(macOS 11.0, *)
    public init?(symbol name: String, size: CGFloat, weight: LoomFontWeight) {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight.native)) else { return nil }
        self.init(image)
    }

    public var size: CGSize { nsImage.size }
    public var cgImage: CGImage? { nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) }
    public func cgImage(scale: CGFloat, size: CGSize? = nil) -> CGImage? {
        var rect = CGRect(origin: .zero, size: size ?? nsImage.size)
        return nsImage.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: scale)])
    }

    package func draw(in rect: CGRect, of context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        nsImage.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
    }

    public var identity: AnyObject { nsImage }
    public var pattern: CGColor { NSColor(patternImage: nsImage).cgColor }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.nsImage === rhs.nsImage }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(nsImage)) }

    public struct Weak {
        private weak var native: NSImage?
        public init(_ image: LoomImage) { native = image.nsImage }
        public var image: LoomImage? { native.map { LoomImage($0) } }
    }
}
