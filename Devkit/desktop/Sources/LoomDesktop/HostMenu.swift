import CLoomHost
import Foundation
import LoomCore

final class HostMenu {
    struct Item {
        let entry: LoomMenuEntry
        let id: Value
        let detail: String
        let checked: Bool
        let destructive: Bool
        let picks: Bool
        let wrap: Double
        let children: [Item]

        static func read(_ values: [Value]) -> [Item] {
            var items: [Item] = []
            for (index, value) in values.enumerated() {
                let fields = (value.fields ?? ["title": value]).filter { $0.value != .null }
                if let kind = ["strip", "media", "slider"].first(where: { fields[$0] != nil }) {
                    Log.note("menu row with \(kind) is not drawn")
                    continue
                }
                func flag(_ name: String, _ missing: Bool = false) -> Bool { fields[name]?.isTruthy ?? missing }
                let spans = fields["spans"]?.asList?.compactMap { $0.fields?["text"]?.text ?? $0.asString }.joined() ?? ""
                let children = read(fields["items"]?.asList ?? [])
                var entry = LoomMenuEntry(title: fields["title"]?.text ?? spans, enabled: flag("enabled", true), separator: flag("separator"),
                                          key: fields["key"]?.text ?? "", submenu: children.map(\.entry), data: .int(items.count))
                entry.inert = flag("header")
                entry.picksWithSubmenu = !children.isEmpty && fields["id"] != nil && flag("picks", true)
                items.append(Item(entry: entry, id: fields["id"] ?? .int(index), detail: fields["detail"]?.text ?? "", checked: flag("checked"),
                                  destructive: flag("destructive"), picks: flag("picks", true), wrap: fields["wrap"]?.asDouble ?? 0, children: children))
            }
            return LoomMenuEntry.purify(items.map(\.entry)).compactMap { $0.data.asInt.map { items[$0] } }
        }
    }

    struct Row {
        let item: Item
        let y: Double
        let height: Double
        let title: TextBlock?
        let detail: TextBlock?
        let key: TextBlock?
    }

    final class Panel {}

    struct Level {
        let panel = Panel()
        let rows: [Row]
        let entries: [LoomMenuEntry]
        let height: Double
        let parentRow: Int?
        var frame: CGRect
        var scroll = 0.0
        var selected: Int?

        var overflow: Double { max(0, height - Double(frame.height)) }

        func frame(of row: Int) -> CGRect { CGRect(x: frame.minX, y: frame.minY + CGFloat(rows[row].y - scroll), width: frame.width, height: CGFloat(rows[row].height)) }

        func row(at p: CGPoint) -> Int? {
            pointerRows(at: p, includingHighlight: false).hovered
        }

        func pointerRows(at p: CGPoint, includingHighlight: Bool) -> (hovered: Int?, highlighted: Int?) {
            guard frame.contains(p) else { return (nil, nil) }
            return LoomMenuSubtree.pointerRows(rects: { frame(of: $0) }, entries: entries, at: p, includingHighlight: includingHighlight)
        }

        mutating func reveal(_ row: Int) {
            let shown = rows[row], page = Double(frame.height)
            scroll = max(0, min(overflow, shown.y < scroll + HostMenu.inset ? shown.y - HostMenu.inset : max(scroll, shown.y + shown.height + HostMenu.inset - page)))
        }
    }

    static let inset = 5.0
    static let side = 9.0
    static let row = 28.0
    static let line = 9.0
    static let margin = 4.0
    static let corner = 12.0
    static let minWidth = 110.0
    static let maxHeight = 600.0

    private(set) var levels: [Level] = []
    private(set) weak var opener: Screen?
    private let size: CGSize
    private let type: Typesetter
    private let clock: Clock
    let rightToLeft: Bool
    private let origin: CGPoint
    private var pointer: CGPoint?
    private var pressedInside = false
    private var opening: (() -> Void)?
    private var closing: (panel: Panel, cancel: () -> Void)?
    private var keyboard = LoomMenuKeyboard(submenus: true)
    private var done: ((Value?) -> Void)?

    init?(_ items: [Item], from opener: Screen, at p: CGPoint, in size: CGSize, type: Typesetter, clock: Clock, done: @escaping (Value?) -> Void) {
        guard !items.isEmpty else { return nil }
        (self.opener, self.size, self.type, self.clock, rightToLeft, origin, self.done) = (opener, size, type, clock, opener.rightToLeft, p, done)
        var level = measure(items, parentRow: nil)
        let width = Double(level.frame.width), height = Double(level.frame.height)
        func fit(_ at: Double, _ length: Double, _ limit: Double) -> Double {
            max(Self.margin, at + length <= limit - Self.margin ? at : at - length >= Self.margin ? at - length : limit - length - Self.margin)
        }
        let x = rightToLeft && Double(p.x) - width >= Self.margin ? Double(p.x) - width : fit(Double(p.x), width, Double(size.width))
        level.frame.origin = CGPoint(x: x, y: fit(Double(p.y), height, Double(size.height)))
        levels = [level]
    }

    private func measure(_ items: [Item], parentRow: Int?) -> Level {
        let palette = type.palette, face = palette.face(.init()), limit = max(60, Double(size.width) - Self.margin * 2 - (Self.inset + Self.side) * 2)
        func block(_ text: String, _ ink: Ink, width: Double = .infinity, lines: Int = 1) -> TextBlock {
            type.block(Typesetter.Key(spans: [Span(text: text, face: face, ink: ink)], width: min(limit, width), limit: lines))
        }
        var y = Self.inset, width = Self.minWidth, rows: [Row] = []
        for item in items {
            guard !item.entry.separator else {
                rows.append(Row(item: item, y: y, height: Self.line, title: nil, detail: nil, key: nil))
                y += Self.line
                continue
            }
            let on = item.entry.enabled && !item.entry.inert, name = item.entry.title
            let ink = !on ? palette.ink(.token("secondary"), "secondary") : item.destructive ? palette.ink(.token("red"), "red") : palette.ink(.token("text"), "text")
            let title = item.wrap > 0 ? block(name, ink, width: item.wrap, lines: 0) : block(name.count > 30 && !item.entry.inert ? name.prefix(27) + "..." : name, ink)
            let detail = item.detail.isEmpty ? nil : block(item.detail, palette.ink(.token("secondary"), "secondary"))
            let key = item.entry.key.isEmpty ? nil : block(Self.shortcut(item.entry.key), palette.ink(.token("secondary"), "secondary"))
            let height = max(Self.row, Double(title.size.height + (detail?.size.height ?? 0)) + 10)
            let trailing = (key.map { Double($0.size.width) + 20 } ?? 0) + (item.children.isEmpty ? 0 : 23) + (item.checked ? 23 : 0)
            width = max(width, (Self.inset + Self.side) * 2 + Double(max(title.size.width, detail?.size.width ?? 0)).rounded(.up) + trailing)
            rows.append(Row(item: item, y: y, height: height, title: title, detail: detail, key: key))
            y += height
        }
        let height = y + Self.inset, page = max(Self.row, min(Self.maxHeight, Double(size.height) - Self.margin * 2))
        return Level(rows: rows, entries: items.map(\.entry), height: height, parentRow: parentRow,
                     frame: CGRect(x: 0, y: 0, width: min(width, Double(size.width) - Self.margin * 2), height: min(height, page)))
    }

    static func shortcut(_ key: String) -> String {
        #if os(macOS)
        return key
        #else
        let names: [Character: String] = ["⌘": "Ctrl+", "⌃": "Ctrl+", "⇧": "Shift+", "⌥": "Alt+", "↩": "Enter", "⌤": "Enter", "⌫": "Backspace", "⌦": "Delete"]
        return key.map { names[$0] ?? String($0) }.joined()
        #endif
    }

    private func present(from index: Int, row: Int) {
        let parent = levels[index]
        guard parent.rows.indices.contains(row), parent.entries[row].enabled, !parent.rows[row].item.children.isEmpty else { return }
        if index + 1 < levels.count {
            if levels[index + 1].parentRow == row { return }
            levels.removeSubrange((index + 1)...)
        }
        var level = measure(parent.rows[row].item.children, parentRow: row)
        let item = parent.frame(of: row), width = level.frame.width, overlap = CGFloat(Self.inset), margin = CGFloat(Self.margin)
        let after = item.maxX - overlap, before = item.minX + overlap - width
        let fitsAfter = after + width <= size.width - margin, fitsBefore = before >= margin
        let x = rightToLeft ? (fitsBefore || !fitsAfter ? before : after) : (fitsAfter || !fitsBefore ? after : before)
        level.frame.origin = CGPoint(x: max(margin, min(size.width - width - margin, x)),
                                     y: max(margin, min(size.height - level.frame.height - margin, item.minY - 8)))
        levels.append(level)
        levels[index].selected = row
    }

    private func level(at p: CGPoint) -> Int? { levels.lastIndex { $0.frame.contains(p) } }

    func move(_ p: CGPoint) {
        guard pointer != p else { return }
        pointer = p
        opening?()
        opening = nil
        guard let index = level(at: p) else {
            levels[levels.count - 1].selected = nil
            return
        }
        let child = levels.indices.contains(index + 1) ? levels[index + 1] : nil
        let rows = levels[index].pointerRows(at: p, includingHighlight: true)
        let move = LoomMenuSubtree.pointerMove(over: rows, entries: levels[index].entries, selected: levels[index].selected, childRow: child?.parentRow)
        levels[index].selected = move.highlighted ?? (child?.parentRow == rows.hovered ? rows.hovered : nil)
        if move.leavesSubmenu, let child { close(child.panel) }
        guard let row = move.opening else { return }
        opening = clock.schedule(LoomMenuSubtree.openDelay) { [weak self] in
            guard let self, let pointer, self.level(at: pointer) == index, levels[index].row(at: pointer) == row else { return }
            present(from: index, row: row)
        }
    }

    private func close(_ panel: Panel) {
        guard closing?.panel !== panel else { return }
        closing?.cancel()
        closing = (panel, clock.schedule(LoomMenuSubtree.closeDelay) { [weak self] in
            guard let self else { return }
            closing = nil
            guard let pointer, let index = levels.firstIndex(where: { $0.panel === panel }), index > 0,
                  (level(at: pointer) ?? 0) < index, levels[index - 1].row(at: pointer) != levels[index].parentRow else { return }
            levels.removeSubrange(index...)
        })
    }

    private func cancelTimers() {
        opening?()
        closing?.cancel()
        (opening, closing) = (nil, nil)
    }

    func press(_ p: CGPoint) -> Bool {
        pressedInside = level(at: p) != nil
        if !pressedInside { finish(nil) }
        return pressedInside
    }

    func release(_ p: CGPoint) {
        guard pressedInside || hypot(p.x - origin.x, p.y - origin.y) > 4 else { return }
        pressedInside = false
        guard let index = level(at: p), let row = levels[index].row(at: p) else { return }
        activate(index, row, byPointer: true)
    }

    private func activate(_ index: Int, _ row: Int, byPointer: Bool) {
        let item = levels[index].rows[row].item
        switch LoomMenuSubtree.activation(item.entry, byMouse: byPointer) {
        case .ignore: break
        case .pick: if item.picks { finish(item.id) }
        case let .submenu(focus):
            present(from: index, row: row)
            if focus == .keyboard, let opened = levels.last, opened.parentRow == row, case let .select(first) = action(LoomMenuKeyPress(key: "down"), on: opened) { select(first) }
        }
    }

    private func action(_ press: LoomMenuKeyPress, on level: Level) -> LoomMenuKeyboard.Action {
        keyboard.press(press, entries: level.entries, selected: level.selected, parentRow: level.parentRow, rtl: rightToLeft)
    }

    func scroll(_ p: CGPoint, dy: Double) {
        guard let index = level(at: p) else { return }
        levels[index].scroll = max(0, min(levels[index].overflow, levels[index].scroll - dy))
        if index + 1 < levels.count { levels.removeSubrange((index + 1)...) }
        levels[index].selected = levels[index].row(at: p).flatMap { levels[index].entries[$0].enabled ? $0 : nil }
    }

    private func select(_ row: Int?) {
        levels[levels.count - 1].selected = row
        if let row { levels[levels.count - 1].reveal(row) }
    }

    func type(_ text: String) {
        cancelTimers()
        guard let level = levels.last, case let .search(row?) = keyboard.type(text, at: clock.now, entries: level.entries, selected: level.selected) else { return }
        select(row)
    }

    func press(_ press: LoomMenuKeyPress) {
        cancelTimers()
        guard let level = levels.last else { return }
        switch action(press, on: level) {
        case let .select(row): select(row)
        case let .activate(row):
            select(row)
            activate(levels.count - 1, row, byPointer: false)
        case let .back(row):
            levels.removeLast()
            select(row)
        case let .shortcut(key):
            guard let row = LoomMenuNavigation.keyEquivalent(level.entries, key: key) else { return }
            select(row)
            activate(levels.count - 1, row, byPointer: false)
        case .close: finish(nil)
        default: break
        }
    }

    func update(_ items: [Item]) {
        cancelTimers()
        pointer = nil
        guard !items.isEmpty else { return finish(nil) }
        var items = items, updated: [Level] = []
        for (index, old) in levels.enumerated() {
            var parentRow: Int?
            if index > 0 {
                guard let parent = levels[index - 1].selected ?? old.parentRow, levels[index - 1].rows.indices.contains(parent) else { break }
                let id = levels[index - 1].rows[parent].item.id
                guard let row = items.firstIndex(where: { $0.id == id && !$0.children.isEmpty }) else { break }
                parentRow = row
                items = items[row].children
            }
            var level = measure(items, parentRow: parentRow)
            let x = max(CGFloat(Self.margin), min(size.width - level.frame.width - CGFloat(Self.margin), rightToLeft ? old.frame.maxX - level.frame.width : old.frame.minX))
            level.frame.origin = CGPoint(x: x, y: max(CGFloat(Self.margin), min(size.height - level.frame.height - CGFloat(Self.margin), old.frame.minY)))
            level.scroll = min(old.scroll, level.overflow)
            level.selected = old.selected.flatMap { row in items.firstIndex { $0.id == old.rows[row].item.id && $0.entry.enabled } }
            updated.append(level)
        }
        levels = updated
    }

    func finish(_ value: Value?) {
        cancelTimers()
        let done = done
        self.done = nil
        done?(value)
    }
}

extension Painter {
    func paint(_ menu: HostMenu, over root: Element, on canvas: Canvas) {
        let line = palette.ink(.token("separator"), "separator"), text = palette.ink(.token("text"), "text")
        let side = HostMenu.inset + HostMenu.side
        for level in menu.levels {
            let frame = level.frame, radii = Radii(HostMenu.corner).clamped(frame.size)
            if !glassPanel(level, over: root, on: canvas) {
                canvas.shadow(frame, radius: radii.tl, dx: 0, dy: 3, blur: 14, Ink(0, 0, 0, 0.24))
                canvas.fill(frame, radii, palette.ink(.token("card"), "card").opaque(1), border: 0.5, borderInk: line)
            }
            canvas.clipping(frame.insetBy(dx: 0, dy: 1), Radii()) { canvas in
                for (index, row) in level.rows.enumerated() {
                    let place = level.frame(of: index)
                    guard place.intersects(frame) else { continue }
                    guard let title = row.title else {
                        canvas.fill(CGRect(x: place.minX + CGFloat(side), y: place.midY - 0.5, width: place.width - CGFloat(side) * 2, height: 1), line)
                        continue
                    }
                    if level.selected == index { canvas.fill(place.insetBy(dx: CGFloat(HostMenu.inset), dy: 1), Radii(7), text.faded(0.1)) }
                    func x(_ from: Double, _ width: CGFloat) -> Double {
                        menu.rightToLeft ? Double(place.maxX) - from - Double(width) : Double(place.minX) + from
                    }
                    var end = Double(place.width) - side
                    if !row.item.children.isEmpty {
                        let middle = Double(place.midY), tip = x(end, 0), back = menu.rightToLeft ? 4.0 : -4.0
                        loom_path_begin()
                        canvas.move(tip + back, middle - 4)
                        canvas.line(tip, middle)
                        canvas.line(tip + back, middle + 4)
                        loom_path_stroke(text.faded(row.item.entry.enabled ? 0.6 : 0.3).packed, Float(1.5 * canvas.t.magnitude), 1, 1)
                        end -= 23
                    }
                    if row.item.checked {
                        let middle = Double(place.midY), left = x(end - 9, 9)
                        loom_path_begin()
                        canvas.move(left, middle)
                        canvas.line(left + 3, middle + 3.5)
                        canvas.line(left + 9, middle - 4)
                        loom_path_stroke(palette.ink(.token("accent"), "accent").faded(row.item.entry.enabled ? 1 : 0.4).packed, Float(1.5 * canvas.t.magnitude), 1, 1)
                        end -= 23
                    }
                    if let key = row.key {
                        canvas.text(key, x: x(end - Double(key.size.width), key.size.width), y: Double(place.midY - key.size.height / 2), width: Double(key.size.width), align: .start)
                    }
                    var y = place.midY - (title.size.height + (row.detail?.size.height ?? 0)) / 2
                    for block in [title, row.detail].compactMap({ $0 }) {
                        canvas.text(block, x: x(side, block.size.width), y: Double(y), width: Double(block.size.width), align: .start)
                        y += block.size.height
                    }
                }
            }
        }
    }
}

extension Painter {
    private func glassPanel(_ level: HostMenu.Level, over root: Element, on canvas: Canvas) -> Bool {
        guard glass.enabled, Self.isShift(canvas.t) else { return false }
        let dark = palette.isDark, frame = level.frame, radii = Radii(HostMenu.corner).clamped(frame.size)
        var look = GlassLook()
        look.dark = dark
        look.keyWindow = glass.keyWindow()
        look.radius = CGFloat(radii.tl)
        guard glass.glass([GlassMember(element: root, rect: canvas.t.bounds(frame), look: look)], id: ObjectIdentifier(level.panel), spacing: nil, opacity: canvas.alpha) else { return false }
        canvas.fill(frame, radii, palette.ink(.token("background"), "background").opaque(0.35), border: 1, borderInk: Ink(1, 1, 1, dark ? 0.1 : 0.5))
        canvas.fill(frame.insetBy(dx: -0.5, dy: -0.5), Radii(radii.tl + 0.5), nil, border: 0.5, borderInk: Ink(0, 0, 0, dark ? 0.85 : 0.2))
        return true
    }
}

extension Screen {
    var top: Screen { enclosing?.top ?? self }

    @discardableResult
    func showMenu(_ values: [Value], picked: @escaping (Value?) -> Void) -> Bool {
        let top = top
        guard let menu = HostMenu(HostMenu.Item.read(values), from: self, at: placement.apply(menuPoint), in: top.viewport, type: top.type, clock: top.clock, done: { [weak top] value in
            top?.painter.hostMenu = nil
            loom_host_redraw()
            picked(value)
        }) else { return false }
        top.present(menu)
        return true
    }

    func updateMenu(_ values: [Value]) {
        guard let menu = top.hostMenu, menu.opener === self else { return }
        menu.update(HostMenu.Item.read(values))
        loom_host_redraw()
    }

    var hostMenu: HostMenu? { painter.hostMenu as? HostMenu }

    func closeStaleMenu() {
        let active = Screen.isWindowActive(), left = wasActive && !active
        wasActive = active
        guard let menu = painter.hostMenu, left && !menu.staysInBackground || menu.opener.map(contains) != true else { return }
        menu.finish(nil)
    }

    private func contains(_ screen: Screen) -> Bool { screen === self || nestedScreens.contains { $0.contains(screen) } }

    static func implementMenu(in registry: LoomLibraries) {
        if registry.function("ui.menu", kind: .action) != nil {
            registry.implementAction("ui.menu") { arguments, call in
                guard let screen = call.origin as? Screen, arguments.count > 1, let items = arguments[1].asList else { return }
                let options = arguments.count > 3 ? arguments[3].fields : nil
                let shown = screen.showMenu(items) { value in
                    if let value { call.send(arguments[0].text, [value]) }
                    if let close = options?["close"]?.asString { call.send(close, []) }
                }
                if shown, let open = options?["open"]?.asString { call.send(open, []) }
            }
        }
        if registry.function("ui.menu", kind: .async) != nil {
            registry.implementAsync("ui.menu") { arguments, call in
                call.waiveTimeout()
                guard let screen = call.origin as? Screen, let items = arguments.first?.asList,
                      screen.showMenu(items, picked: { call.reply($0 ?? .null) }) else { return call.reply(.null) }
            }
        }
        if registry.function("ui.menuUpdate", kind: .action) != nil {
            registry.implementAction("ui.menuUpdate") { arguments, call in
                if let items = arguments.first?.asList { (call.origin as? Screen)?.updateMenu(items) }
            }
        }
    }
}
