import Foundation
import LoomCore

public extension LoomImage {
    init(_ image: CGImage) { self.init(image, size: image.systemSize) }

    init?(vector: LoomVector, scaling: LoomVectorTable.Scaling = .vector, raster: LoomIconRaster = .shared) {
        guard let image = LoomIconImage.make(vector, scaling: scaling, raster: raster) else { return nil }
        self.init(image)
    }

    func precomposed(_ color: CGColor? = nil, flipVertical: Bool = false, flipHorizontal: Bool = false, scale: CGFloat = System.backingScale, zoom: CGFloat = 1) -> CGImage {
        nsImage.precomposed(color, flipVertical: flipVertical, flipHorizontal: flipHorizontal, scale: scale, zoom: zoom)
    }
}

extension LoomCaptureMask {
    static func make(_ done: @escaping (LoomCaptureMask) -> Void) {
        make(deliver: LoomImagePipeline.onMain, done)
    }
}

public final class LoomImageLoad {
    private let display = ImageLayer()
    private let request = LoomImageRequestSlot<CGImage?>()
    public var layer: CALayer { display }
    public var didDisplay: ((CGImage) -> Void)? { didSet { noteDisplay() } }
    public var image: CGImage? {
        get { display.contents as! CGImage? }
        set { display.applyLoaded(newValue, animated: false); noteDisplay() }
    }

    public init() {
        display.anchorPoint = .zero
    }

    public var preventsCapture = false {
        didSet {
            guard oldValue != preventsCapture else { return }
            clear()
            guard preventsCapture, #available(macOS 10.15, *) else { display.mask = nil; return }
            let placeholder = LoomCaptureMask.Placeholder()
            display.mask = placeholder
            LoomCaptureMask.make { [weak display, weak placeholder] mask in
                guard let display, let placeholder, display.mask === placeholder else { return }
                mask.frame = display.bounds
                display.mask = mask
            }
        }
    }

    public func noteDisplay() {
        if let image { didDisplay?(image) }
    }

    public func clear() {
        cancel()
        image = nil
    }

    public func cancel() {
        request.cancel()
    }

    public func load(_ start: (@escaping (CGImage?, Bool) -> Void) -> LoomImageRequest?) {
        request.load(start) { [weak self] image, animated in
            guard let self else { return }
            display.applyLoaded(image, animated: animated && display.contents != nil)
            noteDisplay()
        }
    }

    static weak var loading: ImageLayer?
    static var offered: CGImage?

    public static var rasterSpace: CGColorSpace? {
        loading?.rasterSpace
    }

    public static var shownImage: CGImage? {
        guard let layer = loading, layer.offersShown, let contents = layer.contents else { return nil }
        let object = contents as AnyObject
        guard CFGetTypeID(object) == CGImage.typeID else { return nil }
        let image = object as! CGImage
        offered = image
        return image
    }
}

public extension LoomImageOptions {
    func cornerPath(in rect: CGRect) -> CGPath { LoomCornerRadii(self).path(rect) }
}

public protocol LoomInlineMedia: LoomHostedContent {
    func setPlayable(_ playable: Bool)
}

extension LoomCornerRadii {
    init(_ options: LoomImageOptions) {
        self.init()
        topLeading = options.topLeft
        topTrailing = options.topRight
        bottomLeading = options.bottomLeft
        bottomTrailing = options.bottomRight
    }
}
