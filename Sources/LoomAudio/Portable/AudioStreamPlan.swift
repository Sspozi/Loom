import Foundation

struct LoomAudioInputs {
    private var free: [Int]
    private var count: Int

    init(count: Int) {
        free = Array(0..<count)
        self.count = count
    }

    var isFull: Bool { free.isEmpty }

    mutating func takeHighest() -> Int {
        if free.isEmpty {
            free = Array(count..<count * 2)
            count *= 2
        }
        return free.removeLast()
    }

    mutating func giveBack(_ input: Int) {
        free.append(input)
    }
}

struct LoomAudioReadHead {
    let frames: Int
    let loops: Bool
    private(set) var cursor: Int

    init(_ clip: LoomAudioClip, loop: Bool, from offset: Double) {
        self.init(frames: clip.sourceFrames, rate: clip.sourceRate, loop: loop, from: offset)
    }

    init(frames: Int, rate: Int, loop: Bool, from offset: Double) {
        self.frames = frames
        loops = loop
        cursor = min(frames, max(0, Int(offset * Double(rate))))
    }

    mutating func take(_ room: Int) -> Range<Int>? {
        guard room > 0, frames > 0 else { return nil }
        if cursor >= frames {
            guard loops else { return nil }
            cursor = 0
        }
        let start = cursor
        cursor += min(room, frames - start)
        return start..<cursor
    }
}
