import Foundation
import LoomGeometry

struct LoomSpinnerKey: Hashable {
    let color: UInt64
    let width: CGFloat
    let height: CGFloat
    let scale: CGFloat
}

struct LoomSpinnerFrames<Image> {
    private var kept: [LoomSpinnerKey: [Image]] = [:]

    mutating func frames(_ key: LoomSpinnerKey, draw: (Int) -> Image?) -> [Image]? {
        if let frames = kept[key] { return frames }
        var frames: [Image] = []
        for phase in 0 ..< SpinnerDrawing.finCount {
            guard let image = draw(phase) else { return nil }
            frames.append(image)
        }
        if kept.count >= 16 { kept.removeAll() }
        kept[key] = frames
        return frames
    }

    mutating func removeAll() { kept.removeAll() }
}

struct LoomSpinnerPhases<ID: Hashable> {
    private var starts: [ID: Double] = [:]

    mutating func start(of id: ID, now: @autoclosure () -> Double) -> Double {
        if let start = starts[id] { return start }
        if starts.count > 64 { starts.removeAll() }
        let start = now()
        starts[id] = start
        return start
    }
}

struct LoomSpinnerRun {
    private var key: LoomSpinnerKey?

    mutating func restarts(_ next: LoomSpinnerKey, isRunning: Bool) -> Bool {
        guard next != key || !isRunning else { return false }
        key = next
        return true
    }

    mutating func stop() { key = nil }
}

struct LoomSpinnerCycle: Equatable {
    static let framesPerSecond: Float = 25

    let duration: Double
    let keyTimes: [Double]

    init(frames: Int) {
        duration = SpinnerDrawing.stepInterval * Double(frames)
        keyTimes = (0 ... frames).map { Double($0) / Double(frames) }
    }
}

extension SpinnerDrawing {
    static func frameAlpha(fin: Int, phase: Int) -> CGFloat {
        max(alpha(at: finCount - fin, phase: phase), stoppedAlpha)
    }
}
