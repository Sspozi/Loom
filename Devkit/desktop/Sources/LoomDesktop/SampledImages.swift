import CLoomHost
import LoomCore
import LoomGeometry

final class SampledImages {
    private struct Key: Hashable {
        let id: UInt32
        let step: LoomImageSampling.Step
    }

    private var made: [Key: UInt32] = [:]

    func discard(_ id: UInt32) { made = made.filter { $0.key.id != id } }

    func picture(_ id: UInt32, _ sampling: LoomImageSampling, shown: CGSize, registered: LoomLottieImage? = nil) -> UInt32 {
        guard sampling != .linear, loom_image_frame_count(id) <= 1 else { return id }
        let width = Int(loom_image_width(id)), height = Int(loom_image_height(id))
        guard let step = sampling.step(width: width, height: height, shown: shown) else { return id }
        let key = Key(id: id, step: step)
        if let known = made[key] { return known }
        let count = width * height * 4
        var pixels = [UInt8](repeating: 0, count: count)
        guard loom_image_copy(id, &pixels, count), let picture = LoomImageSampling.apply(step, to: pixels, width: width, height: height) else { return id }
        let sampled = registered.map { loom_image_lottie_sample_made($0, picture.pixels, picture.pixels.count, UInt32(picture.width)) }
            ?? loom_image_made(picture.pixels, picture.pixels.count, UInt32(picture.width))
        guard sampled > 0 else { return id }
        made[key] = sampled
        return sampled
    }
}

extension Painter {
    func sampled(_ id: UInt32, _ sampling: LoomImageSampling, _ c: Canvas, _ picture: CGRect, registered: LoomLottieImage? = nil) -> UInt32 {
        let pixels = CGFloat(c.t.magnitude) * scale
        return sampling == .linear ? id : images.samples.picture(id, sampling, shown: CGSize(width: picture.width * pixels, height: picture.height * pixels), registered: registered)
    }
}
