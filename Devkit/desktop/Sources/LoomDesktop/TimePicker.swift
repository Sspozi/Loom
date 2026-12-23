import Foundation
import LoomCore

struct TimeLayout {
    typealias Piece = (block: TextBlock, frame: CGRect)
    let fields: [Piece]
    let colons: [Piece]
    private let frames: LoomTimePickerLayout?

    init(_ e: Element, _ type: Typesetter) {
        let face = Face(family: Palette.system, size: 13, weight: 400), ink = Ink(0, 0, 0)
        let digits = LoomTimeValue(e.style.markers).digits.map { type.line($0, face, ink) }, colon = type.line(":", face, ink)
        frames = LoomTimePickerLayout(size: e.frame.size, fields: digits.map { CGSize(width: $0.size.width + 6, height: $0.size.height + 4) }, separator: colon.size)
        fields = zip(digits, frames?.fields ?? []).map { ($0, $1) }
        colons = zip(digits.dropFirst(), frames?.separators ?? []).map { (colon, $1) }
    }

    func field(at point: CGPoint) -> Int? { frames?.field(at: point) }
}

final class TimeEntry {
    private(set) weak var element: Element?
    let session: UInt32
    private var state = LoomTimePickerState()

    init(_ element: Element, index: Int, session: UInt32) {
        self.element = element
        self.session = session
        sync(element)
        state.begin(at: index)
    }

    var index: Int? { state.focusedField }

    func sync(_ element: Element) { _ = state.show(LoomTimeValue(element.style.markers)) }

    func select(_ next: Int) { _ = state.select(next) }

    func key(_ name: String, back: Bool) {
        switch name {
        case "left": select(state.neighbor(right: false))
        case "right": select(state.neighbor(right: true))
        case "tab": select(state.neighbor(right: !back))
        default: break
        }
    }

    func type(_ text: String) -> Value? {
        guard text.count == 1, let digit = text.first?.wholeNumberValue, digit < 10, let entry = state.type(digit) else { return nil }
        if entry.advances { select(state.neighbor(right: true)) }
        return apply(entry.time)
    }

    func adjust(_ part: Int, _ action: Access.Action, to value: Double) -> Value? {
        switch action {
        case .increment: return state.adjust(part, up: true).map(apply)
        case .decrement: return state.adjust(part, up: false).map(apply)
        case .edit: return state.enter(value, in: part).map(apply)
        default: return nil
        }
    }

    private func apply(_ time: LoomTimeValue) -> Value {
        state.apply(time)
        return time.value
    }
}

extension Access {
    func timeFields(_ e: Element) -> [Node] {
        let s = e.style, time = LoomTimeValue(s.markers), pose = place(e), active = timeEntry?.element === e ? timeEntry?.index : nil
        func name(_ word: String) -> String { strings["VoiceOver.Common." + word] ?? word }
        let picker = Node(element: e, screen: screen, role: .group, frame: pose.bounds(CGRect(origin: .zero, size: e.frame.size)), label: s.accessibilityLabel.isEmpty ? name("Time") : s.accessibilityLabel,
                          value: time.digits.joined(separator: ":"), help: s.accessibilityHelp, enabled: !s.disabled, allowed: .reveal)
        let units = ["Hours", "Minutes", "Seconds"].map(name)
        return [picker] + TimeLayout(e, type).fields.enumerated().map { index, field in
            let value = time.fields[index]
            return Node(element: e, screen: screen, part: UInt32(index + 1), role: .slider, frame: pose.bounds(field.frame), label: units[index], value: String(value), enabled: !s.disabled,
                        focused: index == active, range: (Double(value), 0, Double(LoomTimeValue.limit(index))), allowed: s.disabled ? .reveal : [.focus, .adjust, .edit, .reveal])
        }
    }
}

extension Painter {
    func timePicker(_ e: Element, _ canvas: Canvas) {
        var c = canvas
        if e.style.disabled { c.alpha *= 0.5 }
        let layout = TimeLayout(e, type), active = timeEntry?.element === e ? timeEntry?.index : nil
        func draw(_ piece: TimeLayout.Piece, _ ink: String) {
            c.text(piece.block, x: Double(piece.frame.minX), y: Double(piece.frame.midY - piece.block.size.height / 2), width: Double(piece.frame.width), align: .center,
                   tint: palette.ink(nil, ink))
        }
        for (index, field) in layout.fields.enumerated() {
            if index == active { c.fill(field.frame, Radii(4), palette.ink(nil, "accent")) }
            draw(field, index == active ? "accentText" : "text")
        }
        for colon in layout.colons { draw(colon, "secondary") }
    }
}
