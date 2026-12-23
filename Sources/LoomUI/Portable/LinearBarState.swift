import Foundation
import LoomCore

struct LoomLinearPaint: Equatable {
    let tint: ColorRef?
    let background: ColorRef?
    let fetching: Value
    let preview: Value
}

struct LoomLinearPicture {
    private var name = ""
    private(set) var isShown = false

    mutating func forget() { name = "" }

    mutating func needsUpdate(to next: String, scale: CGFloat, shownScale: CGFloat) -> Bool {
        guard next != name || (isShown && shownScale != scale) else { return false }
        name = next
        return true
    }

    mutating func load<Image>(_ images: ((String) -> Image?)?) -> Image? {
        let image = name.isEmpty ? nil : images?(name)
        isShown = image != nil
        return image
    }
}

struct LoomLinearTrack<Place: Equatable> {
    enum Step: Equatable {
        case keep
        case drop
        case run(from: Place)
    }

    private(set) var isRunning = false

    mutating func resume(attached: @autoclosure () -> Bool) -> Bool {
        isRunning = isRunning && attached()
        return isRunning
    }

    mutating func move(from start: Place, to end: Place, animated: Bool, differs: (Place, Place) -> Bool = { $0 != $1 }) -> Step {
        if animated {
            guard differs(start, end) else { return .keep }
            isRunning = true
            return .run(from: start)
        }
        return stop() ? .drop : .keep
    }

    mutating func start() { isRunning = true }

    mutating func stop() -> Bool {
        defer { isRunning = false }
        return isRunning
    }
}

struct LoomLinearTracks {
    var width = LoomLinearTrack<CGFloat>()
    var position = LoomLinearTrack<CGPoint>()

    static func differs(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) > CGFloat.ulpOfOne }

    func carry(_ run: LoomLinearPlayback, at time: Double, hasScrubber: Bool, widthAttached: @autoclosure () -> Bool, positionAttached: @autoclosure () -> Bool) -> Bool {
        guard run.isRunning(at: time), width.isRunning, !hasScrubber || position.isRunning else { return false }
        return widthAttached() && (!hasScrubber || positionAttached())
    }
}
