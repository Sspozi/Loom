import AVFoundation
import LoomCore

public typealias LoomSampleBuffer = CMSampleBuffer
public typealias LoomVideoLayer = AVSampleBufferDisplayLayer

public final class LoomCaptureMask: AVSampleBufferDisplayLayer {
    package final class Request {
        package weak var element: Element?
        package init(element: Element) { self.element = element }
    }

    public final class Placeholder: CALayer {
        public override func action(forKey event: String) -> CAAction? {
            NSNull()
        }
    }

    private static let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "loom.capture-mask"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 4
        return q
    }()
    private static var requestKey = 0

    package static var isAvailable: Bool {
        if #available(macOS 10.15, *) { return opaqueSample != nil }
        return false
    }

    package static func make(deliver: @escaping (@escaping () -> Void) -> Void, _ done: @escaping (LoomCaptureMask) -> Void) {
        queue.addOperation {
            guard #available(macOS 10.15, *), let sample = opaqueSample else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let mask = LoomCaptureMask()
            mask.preventsCapture = true
            mask.videoGravity = .resize
            if let timebase = stoppedTimebase { mask.controlTimebase = timebase }
            CATransaction.commit()
            if #available(macOS 14.0, *) {
                mask.sampleBufferRenderer.enqueue(sample)
            } else {
                mask.enqueue(sample)
            }
            deliver { done(mask) }
        }
    }

    public static func drainForTesting() {
        queue.waitUntilAllOperationsAreFinished()
    }

    package static func request(on layer: CALayer) -> Request? {
        objc_getAssociatedObject(layer, &requestKey) as? Request
    }

    package static func setRequest(_ request: Request?, on layer: CALayer) {
        if request == nil, objc_getAssociatedObject(layer, &requestKey) == nil { return }
        objc_setAssociatedObject(layer, &requestKey, request, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    package static func host(of layer: CALayer) -> CALayer { (layer.mask as? LoomCaptureMask) ?? layer }

    package static func install(_ mask: CALayer, on layer: CALayer) {
        let host = host(of: layer)
        mask.frame = host === layer ? layer.bounds : layer.bounds.offsetBy(dx: -host.frame.minX, dy: -host.frame.minY)
        if !(host.mask is Placeholder), host.mask !== mask { host.mask = mask }
    }

    public override func action(forKey event: String) -> CAAction? {
        NSNull()
    }

    private static let stoppedTimebase: CMTimebase? = {
        guard let timebase = hostClockTimebase() else { return nil }
        CMTimebaseSetRate(timebase, rate: 0)
        return timebase
    }()

    private static func hostClockTimebase() -> CMTimebase? {
        if #available(macOS 12.0, *) {
            return try? CMTimebase(sourceClock: CMClockGetHostTimeClock())
        }
        if #available(macOS 10.15, *) {
            return try? CMTimebase(masterClock: CMClockGetHostTimeClock())
        }
        return nil
    }

    private static let opaqueSample: CMSampleBuffer? = {
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, attributes, &pixelBuffer) == kCVReturnSuccess, let pixelBuffer else { return nil }
        guard CVPixelBufferLockBaseAddress(pixelBuffer, []) == kCVReturnSuccess else { return nil }
        if let pixels = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(pixels, 255, CVPixelBufferGetDataSize(pixelBuffer))
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescriptionOut: &format) == noErr, let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr, let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary], let attachment = attachments.first {
            attachment[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        return sample
    }()
}
