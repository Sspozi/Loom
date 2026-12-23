import CLoomHost
import PlatformServices

public final class HostCursor: PlatformCursor {
    public enum Change: Equatable {
        case ask(UInt32), hold(UInt32), release
    }

    private let base: PlatformCursor
    private let apply: (Change) -> Void
    private var pushed: [UInt32] = []

    public init(base: PlatformCursor, apply: @escaping (Change) -> Void) {
        self.base = base
        self.apply = apply
    }

    public convenience init(over base: PlatformCursor) {
        self.init(base: base) { change in
            switch change {
            case .ask(let kind): loom_cursor_ask(kind)
            case .hold(let kind): loom_cursor_hold(kind)
            case .release: loom_cursor_release()
            }
        }
    }

    public func set(_ shape: PlatformCursorShape) {
        let kind = Self.kind(shape)
        guard !pushed.isEmpty else { return apply(.ask(kind)) }
        pushed[pushed.count - 1] = kind
        apply(.hold(kind))
    }

    public func push(_ shape: PlatformCursorShape) {
        pushed.append(Self.kind(shape))
        apply(.hold(pushed[pushed.count - 1]))
    }

    public func pop() {
        guard pushed.popLast() != nil else { return }
        apply(pushed.last.map { .hold($0) } ?? .release)
    }

    public func hide() { base.hide() }
    public func unhide() { base.unhide() }

    static func kind(_ shape: PlatformCursorShape) -> UInt32 {
        let kind = switch shape {
        case .arrow: LOOM_CURSOR_ARROW
        case .pointingHand: LOOM_CURSOR_POINTING_HAND
        case .iBeam: LOOM_CURSOR_I_BEAM
        case .openHand: LOOM_CURSOR_OPEN_HAND
        case .closedHand: LOOM_CURSOR_CLOSED_HAND
        case .crosshair: LOOM_CURSOR_CROSSHAIR
        case .operationNotAllowed: LOOM_CURSOR_NOT_ALLOWED
        case .dragCopy: LOOM_CURSOR_DRAG_COPY
        case .contextualMenu: LOOM_CURSOR_CONTEXTUAL_MENU
        case .resizeLeftRight, .frameResize(.left), .frameResize(.right): LOOM_CURSOR_RESIZE_LEFT_RIGHT
        case .resizeUpDown, .frameResize(.top), .frameResize(.bottom): LOOM_CURSOR_RESIZE_UP_DOWN
        case .frameResize(.topLeft), .frameResize(.bottomRight): LOOM_CURSOR_RESIZE_NWSE
        case .frameResize(.topRight), .frameResize(.bottomLeft): LOOM_CURSOR_RESIZE_NESW
        }
        return UInt32(kind)
    }
}
