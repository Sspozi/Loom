import Foundation
import LoomCore

struct LoomSampledParts<Layer: LoomSampledLayer> {
    typealias Track = LoomSampledKeyframeTrack<Layer>

    private(set) var rest: LoomKeyframes
    private let keyframes: LoomKeyframes
    private let channels: [Track.Channel]
    private var frameKeys: [Double] = []
    private var frames: [Any] = []

    init(_ keyframes: LoomKeyframes, mirrored: Bool) {
        self.keyframes = keyframes
        (channels, rest) = Track.splitChannels(keyframes, mirrored: mirrored)
    }

    var isEmpty: Bool { channels.isEmpty && frames.isEmpty }

    mutating func takeText(_ pictures: [Any]) {
        frames = pictures
        frameKeys = keyframes.stepKeys(pictures.count)
        rest.lists["text"] = nil
    }

    func copies(draw: (Value) -> [Any]?) -> (frames: [Any], offsets: [Track.Channel], fades: [Track.Channel])? {
        guard let copies = keyframes.copies, !frames.isEmpty, let y = channels.first(where: { $0.name == "y" })?.track, y.values.count == copies.spacing.count,
              let pictures = draw(copies.color), let made = Track.copyChannels(copies, alongside: y) else { return nil }
        return (pictures, made.offsets, made.fades)
    }

    func track(on layer: Layer, of element: Element, longest: Double, most: Float, begin: (Double?) -> Double) -> Track {
        let timed = keyframes.limited(duration: longest, repeats: most)
        let track = Track(layer: layer, start: begin(keyframes.since) + timed.delay, keyframes: timed, channels: channels, frameKeys: frameKeys, frames: frames)
        if timed.followsTimeline { track.clock = element.timelineAncestor }
        return track
    }
}

extension LoomKeyframes {
    static func pictures<Picture>(of texts: [Value], draw: (String) -> Picture?) -> [Any] {
        var drawn: [String: Any] = [:]
        return texts.map { value in
            let text = value.asString ?? ""
            if let known = drawn[text] { return known }
            let picture: Any = draw(text).map { $0 as Any } ?? NSNull()
            drawn[text] = picture
            return picture
        }
    }
}
