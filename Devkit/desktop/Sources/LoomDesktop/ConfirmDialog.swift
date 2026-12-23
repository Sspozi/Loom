import CLoomHost
import Foundation
import LoomCore

protocol HostPanel: AnyObject {
    var opener: Screen? { get }
    var staysInBackground: Bool { get }
    func move(_ p: CGPoint)
    func press(_ p: CGPoint) -> Bool
    func release(_ p: CGPoint)
    func scroll(_ p: CGPoint, dy: Double)
    func type(_ text: String)
    func press(_ press: LoomMenuKeyPress)
    func fit(in size: CGSize)
    func finish(_ value: Value?)
    func paint(with painter: Painter, over root: Element, on canvas: Canvas)
}

extension HostMenu: HostPanel {
    var staysInBackground: Bool { false }

    func fit(in size: CGSize) { finish(nil) }

    func paint(with painter: Painter, over root: Element, on canvas: Canvas) { painter.paint(self, over: root, on: canvas) }
}

final class ConfirmDialog: HostPanel {
    struct Wording {
        let title: String
        let text: String
        let ok: String
        let cancel: String
        let destructive: Bool

        init?(_ arguments: [Value], appName: String) {
            guard arguments.count > 1 else { return nil }
            func word(_ index: Int, _ usual: String) -> String {
                arguments.count > index && !arguments[index].text.isEmpty ? arguments[index].text : usual
            }
            (title, text) = (arguments[0] == .null ? appName : arguments[0].text, arguments[1].text)
            (ok, cancel) = (word(2, "OK"), word(4, "Cancel"))
            destructive = arguments.count > 3 && arguments[3].isTruthy
        }
    }

    struct Button {
        let confirms: Bool
        let title: TextBlock
        let frame: CGRect
    }

    static let width = 280.0
    static let margin = 16.0
    static let inset = 20.0
    static let gap = 8.0
    static let row = 32.0
    static let corner = 12.0

    private(set) weak var opener: Screen?
    private(set) var layout = ModalContainerLayout(container: .zero, bordered: false, footerHeight: 0)
    private(set) var texts: [TextBlock] = []
    private(set) var buttons: [Button] = []
    let wording: Wording
    private let type: Typesetter
    private let rightToLeft: Bool
    private var size = CGSize.zero
    private var hovered: Bool?
    private var pressed: Bool?
    private var done: ((Bool) -> Void)?

    var staysInBackground: Bool { true }
    var frame: CGRect { layout.container }

    init(_ wording: Wording, from opener: Screen, in size: CGSize, type: Typesetter, done: @escaping (Bool) -> Void) {
        (self.wording, self.opener, self.type, rightToLeft, self.done) = (wording, opener, type, opener.rightToLeft, done)
        fit(in: size)
    }

    func fit(in size: CGSize) {
        self.size = size
        let palette = type.palette, width = max(Self.inset * 3, min(Self.width, Double(size.width) - Self.margin * 2)), inner = width - Self.inset * 2
        func block(_ text: String, _ font: FontSpec, _ ink: Ink, width: Double, lines: Int) -> TextBlock {
            type.block(Typesetter.Key(spans: [Span(text: text, face: palette.face(font), ink: ink)], width: width, limit: lines))
        }
        let strong = FontSpec(weight: "semibold"), label = wording.destructive ? Ink(1, 1, 1) : palette.ink(.token("filledButtonText"), "accentText")
        let ok = block(wording.ok, strong, label, width: inner - Self.gap * 2, lines: 1)
        let cancel = block(wording.cancel, strong, palette.ink(.token("text"), "text"), width: inner - Self.gap * 2, lines: 1)
        let half = (inner - Self.gap) / 2, stacked = Double(max(ok.size.width, cancel.size.width)) > half - Self.gap * 2
        let footer = stacked ? Self.row * 2 + Self.gap : Self.row
        texts = wording.title.isEmpty ? [] : [block(wording.title, FontSpec(size: 15, weight: "semibold"), palette.ink(.token("text"), "text"), width: inner, lines: 2)]
        let room = Double(size.height) - Self.margin * 2 - Self.inset * 3 - footer - Double(texts.first?.size.height ?? 0) - Self.gap
        if !wording.text.isEmpty {
            func text(_ lines: Int) -> TextBlock { block(wording.text, FontSpec(), palette.ink(.token("text"), "text"), width: inner, lines: lines) }
            let whole = text(0)
            texts.append(Double(whole.size.height) > room && whole.lines > 1 ? text(max(1, Int(room / whole.height))) : whole)
        }
        let heights = texts.map { Double($0.size.height) }, body = heights.reduce(0, +) + Self.gap * Double(max(0, texts.count - 1))
        let height = min(Self.inset * 2 + body + (texts.isEmpty ? 0 : Self.inset) + footer, max(Self.inset * 2 + footer, Double(size.height) - Self.margin * 2))
        layout = ModalContainerLayout(container: ModalContainerLayout.centered(CGSize(width: width, height: height), in: size), bordered: false, footerHeight: footer + Self.inset)
        let left = Double(frame.minX) + Self.inset, top = Double(frame.minY + layout.footer.minY)
        if stacked {
            buttons = [Button(confirms: true, title: ok, frame: CGRect(x: left, y: top, width: inner, height: Self.row)),
                       Button(confirms: false, title: cancel, frame: CGRect(x: left, y: top + Self.row + Self.gap, width: inner, height: Self.row))]
        } else {
            let first = CGRect(x: left, y: top, width: half, height: Self.row), last = first.offsetBy(dx: half + Self.gap, dy: 0)
            buttons = [Button(confirms: true, title: ok, frame: rightToLeft ? first : last), Button(confirms: false, title: cancel, frame: rightToLeft ? last : first)]
        }
    }

    private func button(at p: CGPoint) -> Bool? { buttons.first { $0.frame.contains(p) }?.confirms }

    func move(_ p: CGPoint) { hovered = button(at: p) }

    func press(_ p: CGPoint) -> Bool {
        pressed = button(at: p)
        return true
    }

    func release(_ p: CGPoint) {
        guard let choice = pressed else { return }
        pressed = nil
        if button(at: p) == choice { finish(.bool(choice)) }
    }

    func scroll(_ p: CGPoint, dy: Double) {}

    func type(_ text: String) {}

    func press(_ press: LoomMenuKeyPress) {
        switch press.key {
        case "return" where !press.isRepeat: finish(.bool(true))
        case "escape": finish(nil)
        default: break
        }
    }

    func finish(_ value: Value?) {
        let done = done
        self.done = nil
        done?(value?.isTruthy == true)
    }

    func paint(with painter: Painter, over root: Element, on canvas: Canvas) {
        let palette = type.palette, text = palette.ink(.token("text"), "text"), radii = Radii(Self.corner)
        canvas.fill(CGRect(origin: .zero, size: size), Ink(0, 0, 0, palette.isDark ? 0.45 : 0.25))
        canvas.shadow(frame, radius: radii.tl, dx: 0, dy: 3, blur: 14, Ink(0, 0, 0, 0.24))
        canvas.fill(frame, radii, palette.ink(.token("card"), "card").opaque(1), border: 0.5, borderInk: palette.ink(.token("separator"), "separator"))
        let fill = wording.destructive ? palette.ink(.token("red"), "red") : palette.ink(.token("filledButton"), "accent")
        canvas.clipping(CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: layout.footer.minY), Radii()) { canvas in
            var y = Double(frame.minY) + Self.inset
            for block in texts {
                canvas.text(block, x: Double(frame.minX) + Self.inset, y: y, width: Double(frame.width) - Self.inset * 2, align: .center)
                y += Double(block.size.height) + Self.gap
            }
        }
        for button in buttons {
            let isPressed = pressed == button.confirms && hovered == button.confirms, lit = isPressed ? 0.2 : hovered == button.confirms ? 0.1 : 0
            canvas.fill(button.frame, Radii(8), button.confirms ? fill.mixed(Ink(0, 0, 0), lit) : text.faded(0.08 + lit / 2))
            canvas.text(button.title, x: Double(button.frame.minX), y: Double(button.frame.midY) - button.title.height / 2, width: Double(button.frame.width), align: .center)
        }
    }
}

extension Screen {
    var confirmation: ConfirmDialog? { painter.hostMenu as? ConfirmDialog }

    @discardableResult
    func confirm(_ arguments: [Value], answered: @escaping (Bool) -> Void) -> Bool {
        let top = top
        guard let wording = ConfirmDialog.Wording(arguments, appName: top.title) else { return false }
        let dialog = ConfirmDialog(wording, from: self, in: top.viewport, type: top.type) { [weak top] confirmed in
            top?.painter.hostMenu = nil
            loom_host_redraw()
            answered(confirmed)
        }
        top.present(dialog)
        return true
    }

    func present(_ panel: HostPanel) {
        painter.hostMenu?.finish(nil)
        settlePress()
        hideTooltips()
        painter.menu = nil
        painter.hostMenu = panel
        loom_host_redraw()
    }

    static func implementConfirm(in registry: LoomLibraries) {
        if registry.function("ui.confirm", kind: .action) != nil {
            registry.implementAction("ui.confirm") { arguments, call in
                guard let event = arguments.first?.asString else { return }
                (call.origin as? Screen)?.confirm(Array(arguments.dropFirst())) { if $0 { call.send(event, []) } }
            }
        }
        if registry.function("ui.confirm", kind: .async) != nil {
            registry.implementAsync("ui.confirm") { arguments, call in
                call.waiveTimeout()
                guard let screen = call.origin as? Screen, screen.confirm(arguments, answered: { call.reply(.bool($0)) }) else { return call.reply(.bool(false)) }
            }
        }
    }
}
