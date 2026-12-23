import Foundation

public enum LoomEventKind: Hashable, Sendable {
    case primaryDown, primaryDragged, primaryUp
    case secondaryDown, secondaryDragged, secondaryUp
    case otherDown, otherDragged, otherUp
    case moved, entered, exited
    case scroll, magnify, smartMagnify, rotate, swipe
    case keyDown, keyUp, modifiersChanged
    case other
}

public protocol LoomInputEvent: AnyObject {
    var eventKind: LoomEventKind { get }
    var eventWindow: LoomHostWindow? { get }
    var eventPhase: LoomEventPhase { get }
    var eventMomentum: LoomEventPhase { get }
    var eventModifiers: LoomModifierFlags { get }
    var rawScrollDelta: (x: Double, y: Double, count: Int) { get }
    var timestamp: TimeInterval { get }
    var locationInWindow: CGPoint { get }
    var eventNumber: Int { get }
    var clickCount: Int { get }
    var deltaX: CGFloat { get }
    var deltaY: CGFloat { get }
    var scrollingDeltaX: CGFloat { get }
    var scrollingDeltaY: CGFloat { get }
    var hasPreciseScrollingDeltas: Bool { get }
    var isDirectionInvertedFromDevice: Bool { get }
    var magnification: CGFloat { get }
    var rotation: Float { get }
    var keyCode: UInt16 { get }
    var isARepeat: Bool { get }
    var characters: String? { get }
    var charactersIgnoringModifiers: String? { get }
}

public struct LoomPointerCapture {
    public var lock: () -> Void
    public var unlock: () -> Void

    public init(lock: @escaping () -> Void, unlock: @escaping () -> Void) {
        self.lock = lock
        self.unlock = unlock
    }
}

public protocol LoomInputHost {
    var modifiers: LoomModifierFlags { get }
    var isActive: Bool { get }
    var eventTime: TimeInterval { get }
    var reducesMotion: Bool { get }
    var reducesTransparency: Bool { get }
    func onAccessibilityChange(_ action: @escaping () -> Void) -> LoomEventMonitor
    func hasModal(over window: LoomHostWindow) -> Bool
    func capturePointer(in window: LoomHostWindow, lost: @escaping () -> Void) -> LoomEventMonitor
    func onDeactivation(_ action: @escaping () -> Void) -> LoomEventMonitor
    func onKeyLoss(of window: LoomHostWindow, _ action: @escaping () -> Void) -> LoomEventMonitor
    func monitor(_ kinds: Set<LoomEventKind>, _ consumes: @escaping (LoomInputEvent) -> Bool) -> LoomEventMonitor
}

public extension LoomInputHost {
    var eventTime: TimeInterval { LoomHostClock.now }
}

public enum LoomKeyNames {
    private static let digits: [UInt16: Int] = [29: 0, 18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9, 82: 0, 83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9]

    public static func digit(_ keyCode: UInt16) -> Int? { digits[keyCode] }

    public static func navigation(_ keyCode: UInt16) -> String? {
        switch keyCode {
        case 123: return "left"
        case 124: return "right"
        case 125: return "down"
        case 126: return "up"
        case 53: return "escape"
        case 116: return "pageUp"
        case 121: return "pageDown"
        case 115: return "home"
        case 119: return "end"
        case 36, 76: return "return"
        case 51: return "delete"
        case 117: return "forwardDelete"
        case 49: return "space"
        default: return nil
        }
    }

    public static func shortcut(_ keyCode: UInt16, characters: String?, modifiers: LoomModifierFlags) -> String? {
        if keyCode == 48 { return "tab" }
        guard !modifiers.isDisjoint(with: [.control, .command]) else { return nil }
        guard let characters = characters?.lowercased(), characters.count == 1, let scalar = characters.unicodeScalars.first,
              ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) else {
            return modifiers.contains(.shift) ? digit(keyCode).map { "\($0)" } : nil
        }
        return characters
    }
}

public enum LoomHostClock {
    public static var now: TimeInterval { TimeInterval(LoomTraceClock.uptimeNanoseconds()) / 1_000_000_000 }
}
