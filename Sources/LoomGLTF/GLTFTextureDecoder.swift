import Foundation
import LoomModelPayload

enum GLTFTextureDecoder {
    static func rgba(_ data: Data, maxDimension: Int, maxSourcePixels: Int) -> ModelPreviewPayload.Texture? {
        #if canImport(ImageIO) && canImport(CoreGraphics)
        return GLTFImageIODecoder.rgba(data, maxDimension: maxDimension, maxSourcePixels: maxSourcePixels)
        #else
        let bytes = [UInt8](data)
        let source = GLTFPNG.rgba(bytes, maxSourcePixels: maxSourcePixels) ?? GLTFJPEG.rgba(bytes, maxSourcePixels: maxSourcePixels)
        guard let image = source?.fitted(maxDimension) else { return nil }
        return ModelPreviewPayload.Texture(width: image.width, height: image.height, pixels: Data(image.pixels))
        #endif
    }
}

#if canImport(ImageIO) && canImport(CoreGraphics)
import ImageIO

enum GLTFImageIODecoder {
    static let allowedTypes: Set<String> = ["public.png", "public.jpeg", "org.webmproject.webp"]

    static func rgba(_ data: Data, maxDimension: Int, maxSourcePixels: Int) -> ModelPreviewPayload.Texture? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let type = CGImageSourceGetType(source) as String?, allowedTypes.contains(type),
              CGImageSourceGetCount(source) >= 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, sourceOptions) as? [CFString: Any],
              let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              w >= 1, h >= 1, w <= 16384, h <= 16384, w * h <= maxSourcePixels else { return nil }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: false,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        let isDeepGray = (props[kCGImagePropertyDepth] as? NSNumber)?.intValue == 16 && props[kCGImagePropertyColorModel] as? String == kCGImagePropertyColorModelGray as String
        guard let image = isDeepGray ? CGImageSourceCreateImageAtIndex(source, 0, sourceOptions)
            : CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else { return nil }
        let scale = min(1, Double(maxDimension) / Double(max(image.width, image.height)))
        let width = max(1, min(maxDimension, Int((Double(image.width) * scale).rounded())))
        let height = max(1, min(maxDimension, Int((Double(image.height) * scale).rounded())))
        let count = width * height * 4
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pointer = context.data else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ModelPreviewPayload.Texture(width: width, height: height, pixels: Data(bytes: pointer, count: count))
    }
}
#endif
