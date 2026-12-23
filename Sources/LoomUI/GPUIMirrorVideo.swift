#if (DEBUG || LOOM_BENCH) && os(macOS)
import AVFoundation
import VideoToolbox

struct GPUIVideoFrame {
    let buffer: AnyObject
    let image: CGImage
    let gravity: LoomGravity
    var drawn: CGImage?
}

final class GPUIVideoFrames {
    static var plays: (CALayer) -> Bool = { layer in
        guard #available(macOS 14.4, *) else { return false }
        guard let video = layer as? AVSampleBufferDisplayLayer else { return false }
        return !video.preventsCapture
    }
    static var displayed: (CALayer) -> (buffer: AnyObject, image: () -> CGImage?, gravity: LoomGravity)? = GPUIVideoFrames.sampleBufferFrame

    private var shown: [ObjectIdentifier: GPUIVideoFrame] = [:]
    private var next: [ObjectIdentifier: GPUIVideoFrame] = [:]

    func beginFrame() {
        swap(&shown, &next)
        next.removeAll(keepingCapacity: true)
    }

    func frame(of layer: CALayer) -> GPUIVideoFrame? {
        let id = ObjectIdentifier(layer)
        guard let current = Self.displayed(layer) else { return nil }
        if let known = shown[id], known.buffer === current.buffer {
            next[id] = known
            return known
        }
        guard let image = current.image() else {
            if let known = shown[id] { next[id] = known }
            return shown[id]
        }
        let made = GPUIVideoFrame(buffer: current.buffer, image: image, gravity: current.gravity, drawn: shown[id]?.drawn)
        next[id] = made
        return made
    }

    func drew(_ image: CGImage, of layer: CALayer) {
        next[ObjectIdentifier(layer)]?.drawn = image
    }

    private static func sampleBufferFrame(_ layer: CALayer) -> (buffer: AnyObject, image: () -> CGImage?, gravity: LoomGravity)? {
        guard #available(macOS 14.4, *), let video = layer as? AVSampleBufferDisplayLayer, !video.preventsCapture,
              let buffer = video.sampleBufferRenderer.displayedPixelBuffer() else { return nil }
        let gravity: LoomGravity
        switch video.videoGravity {
        case .resizeAspectFill: gravity = .fill
        case .resize: gravity = .resize
        default: gravity = .aspect
        }
        return (buffer, { image(of: buffer) }, gravity)
    }

    private static func image(of buffer: CVPixelBuffer) -> CGImage? {
        var image: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image) == noErr else { return nil }
        return image
    }
}
#endif
