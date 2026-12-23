import LoomGeometry
import Foundation
import LoomCore

extension LoomSoftwarePasses {
    static let queue = DispatchQueue(label: "loom.shader.software", qos: .userInitiated)

    static func accepts(_ value: Value, name: String) -> Bool { LoomSoftwarePassPolicy.accepts(value, name: name) }

    static func supports(name: String, passes: [LoomShaderPass]) -> Bool { LoomSoftwarePassPolicy.supports(name: name, passes: passes) }

    static func bitmap(_ image: CGImage) -> Bitmap? {
        let width = image.width, height = image.height
        guard LoomSoftwarePassPolicy.acceptsPixels(width: width, height: height, maxPixels: maxPixels) else { return nil }
        let rowBytes = width * 4
        let readable = LoomSoftwarePassPolicy.isReadableRGBA32(bitsPerComponent: image.bitsPerComponent, bitsPerPixel: image.bitsPerPixel,
                                                             bytesPerRow: image.bytesPerRow, width: width,
                                                             isPremultipliedLast: image.alphaInfo == .premultipliedLast,
                                                             isDefaultByteOrder: image.bitmapInfo.intersection(.byteOrderMask).isEmpty)
        let source: CGImage
        if readable {
            source = image
        } else {
            guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: rowBytes,
                                      space: LoomRasterSpace.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.setBlendMode(.copy)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let drawn = ctx.makeImage() else { return nil }
            source = drawn
        }
        guard let data = source.dataProvider?.data as Data? else { return nil }
        return bitmap(bytes: [UInt8](data), width: width, height: height, stride: source.bytesPerRow)
    }

    static func image(_ bitmap: Bitmap) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(rgbaBytes(bitmap)) as CFData) else { return nil }
        return CGImage(width: bitmap.width, height: bitmap.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bitmap.width * 4,
                       space: LoomRasterSpace.sRGB, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func apply(_ passes: [LoomShaderPass], to image: CGImage, size: CGSize, scale: CGFloat) -> CGImage? {
        let largest = LoomSoftwarePassPolicy.largestRadius(passes)
        let factor = downscaleFactor(largestRadius: largest, width: image.width, height: image.height, scale: scale)
        let reduced: CGImage
        if let target = LoomSoftwarePassPolicy.downscaleTarget(width: image.width, height: image.height, factor: factor) {
            guard let downscaled = downscale(image, width: target.width, height: target.height) else { return nil }
            reduced = downscaled
        } else {
            reduced = image
        }
        guard var bitmap = bitmap(reduced) else { return nil }
        for pass in passes {
            guard pass.name == nil else { return nil }
            blur(&bitmap, pass: pass, size: size, scale: scale)
        }
        return self.image(bitmap)
    }

    static func downscale(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: LoomRasterSpace.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.setBlendMode(.copy)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    static func blur(_ bitmap: inout Bitmap, pass: LoomShaderPass, size: CGSize, scale: CGFloat) {
        let within = LoomShaderChainPlan.normalizedWithin(pass.within, size: size)
        blur(&bitmap, radius: pass.radius, radiusY: pass.radiusY, within: within, extendsEdges: pass.extendsEdges,
             linearLight: pass.linearLight, size: size, scale: scale)
    }
}
