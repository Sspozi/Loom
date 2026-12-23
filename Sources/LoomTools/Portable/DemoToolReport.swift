import Foundation
import LoomCompiler
import LoomCore

enum DemoToolReport {
    typealias Source = (name: String, slot: String, arguments: [Value], value: Value, connected: Bool)
    typealias ScheduledTimer = (id: String, kind: LoomTimerKind?, key: String?)
    typealias PendingAwait = (id: UInt64, exclusive: Bool, timed: Bool)

    static func rasterScale(_ scale: CGFloat?) -> CGFloat? {
        scale.flatMap { $0.isFinite ? min(3, max(1, $0)) : nil }
    }

    static func properties(_ element: Element, frame: CGRect, layers: Int, redactor: LoomRedactor) -> String {
        let style = element.style
        let layout = String(format: "%.1f, %.1f · %.1f × %.1f", Double(frame.minX), Double(frame.minY), Double(frame.width), Double(frame.height))
        let text = style.secure ? LoomRuntime.redacted : redactor.text(style.text)
        return [
            EditorTreeModel.label(element) + "  ·  node #\(element.node)",
            "frame         " + layout,
            "text          " + String(text.prefix(300)),
            "visibility    " + (style.hidden ? "hidden" : element.rendered ? "rendered" : "culled"),
            "opacity       \(style.opacity)    disabled \(style.disabled)",
            "layers        \(layers)",
            "AX label      " + redactor.text(style.accessibilityLabel),
        ].joined(separator: "\n")
    }

    static func presentation(locale: String?, isRTL: Bool, scale: CGFloat?, keys: Bool, bounds: Bool, performance: Bool) -> String {
        func state(_ enabled: Bool) -> String { enabled ? "on" : "off" }
        return "Locale  \(locale ?? "system")   ·   Direction  \(isRTL ? "RTL" : "LTR")   ·   Raster  \(scale.map { "\(Int($0))×" } ?? "display")\n"
            + "Localization keys  \(state(keys))   ·   Bounds  \(state(bounds))   ·   Performance  \(state(performance))"
    }

    static func store(_ entries: [String: Value]) -> String {
        entries.isEmpty ? "No stored keys" : entries.keys.sorted().prefix(200).map { "\($0)  =  \(entries[$0]!.literalPrefix(280))" }.joined(separator: "\n")
    }

    static func sources(_ sources: [Source], signature: (String) -> String?, limit: (String) -> String?) -> String {
        guard !sources.isEmpty else { return "No source subscriptions in this document" }
        return sources.map { source in
            let args = source.arguments.map { $0.literalPrefix(90) }.joined(separator: ", ")
            return "\(signature(source.name) ?? source.name) → \(source.slot)  [\(source.connected ? "connected" : "inactive")]\n"
                + "  \(limit(source.name) ?? sourceLimit(source.name, arguments: source.arguments))\n"
                + "  args (\(args)) · last \(source.value.literalPrefix(400))"
        }.joined(separator: "\n\n")
    }

    static func sourceLimit(_ name: String, arguments: [Value]) -> String {
        switch name {
        case "time.tick", "time.now": return String(format: "Effective interval %.0f ms · 33 ms floor", max(33, arguments.first?.asDouble ?? 1000))
        case "time.frame": return "Maximum \(arguments.first?.text ?? "display") fps (0 uses display rate)"
        default: return "Rate limit is defined by the host"
        }
    }

    static func tasks(timers: [ScheduledTimer], awaits: [PendingAwait]) -> String {
        let rows = ["\(timers.count) scheduled timers · \(awaits.count) pending awaits"]
            + timers.map { "timer  \($0.kind.map { String(describing: $0) } ?? "scheduled")  \($0.key ?? "")  \($0.id)" }
            + awaits.map { "await #\($0.id)  \($0.exclusive ? "exclusive" : "shared")  \($0.timed ? "with timeout" : "")" }
        return rows.joined(separator: "\n")
    }

    static func replay(_ steps: [DemoReplayLog.Step], recording: Bool) -> String {
        (recording ? "Recording  ·  " : "") + "\(steps.count) steps\n" + steps.map(\.code).joined(separator: "\n")
    }

    static func diagnostics(_ messages: [(text: String, hasFix: Bool)]) -> String {
        messages.isEmpty ? "No compiler diagnostics" : messages.enumerated().map { index, message in
            "\(index + 1). \(message.text)\(message.hasFix ? "\n   Quick fix available" : "")"
        }.joined(separator: "\n\n")
    }

    static func performance(frameMs: Double?, updateMs: Double, instructions: UInt64?, layers: Int) -> String {
        let frame = frameMs.map { String(format: "%.1f ms frame · ", $0) } ?? ""
        let sample = instructions.map { String(format: "%.2f M", Double($0) / 1_000_000) } ?? "—"
        return " " + frame + String(format: "%.2f ms update · ", updateMs) + "\(sample) insn/sample · \(layers) layers "
    }

    static func agentTool(_ description: String, parameters: [(name: String, type: String, description: String)], required: [String]) -> String {
        description + "\n\n" + parameters.map { name, type, description in
            "\(name)  \(type)\(required.contains(name) ? " (required)" : "")\n  \(description)"
        }.joined(separator: "\n")
    }
}

struct DemoAccessibilityRow {
    let id: ObjectIdentifier
    let role: String?
    let label: String?
    let value: Any?
    let help: String?
    let frame: CGRect
    let children: () -> [Any]

    static func outline(_ nodes: [Any], redactor: LoomRedactor, row: (Any) -> DemoAccessibilityRow?) -> String {
        var rows: [String] = []
        var seen = Set<ObjectIdentifier>()
        func visit(_ nodes: [Any], depth: Int) {
            guard depth < 12 else { return }
            for node in nodes {
                guard let element = row(node) else { continue }
                guard rows.count < 250 else { return }
                guard seen.insert(element.id).inserted else { continue }
                let label = redactor.text(element.label ?? "")
                let value = element.value.map { redactor.text(String(describing: $0)) } ?? ""
                let help = redactor.text(element.help ?? "")
                let frame = String(format: "%.0f,%.0f %.0f×%.0f", Double(element.frame.minX), Double(element.frame.minY), Double(element.frame.width), Double(element.frame.height))
                rows.append(String(repeating: "  ", count: depth) + "\(element.role ?? "AXUnknown")  \(label)  \(value)  [\(frame)]" + (help.isEmpty ? "" : "  " + help))
                visit(element.children(), depth: depth + 1)
            }
        }
        visit(nodes, depth: 0)
        return rows.isEmpty ? "No accessible elements" : rows.joined(separator: "\n")
    }
}

enum DemoQuickFix {
    static func replacement(for message: String, in text: NSString, location findLocation: () -> Int) -> (NSRange, String)? {
        guard let (typed, replacement) = names(in: message) else { return nil }
        let location = findLocation()
        let offset = location < text.length && text.character(at: location) == 46 ? location + 1 : location
        let range = NSRange(location: offset, length: typed.utf16.count)
        guard NSMaxRange(range) <= text.length, text.substring(with: range) == typed else { return nil }
        return (range, replacement)
    }

    private static func names(in message: String) -> (typed: String, replacement: String)? {
        if message.hasPrefix("padding after a fixed .frame") { return ("padding", "margin") }
        let unknownView = "unknown view ", unknownModifier = "unknown modifier ."
        let isView = message.hasPrefix(unknownView)
        guard isView || message.hasPrefix(unknownModifier) else { return nil }
        let typed = String(message.dropFirst(isView ? unknownView.count : unknownModifier.count))
        let choices = isView ? LoomSyntax.views : LoomSyntax.modifiers + Array(PropKey.aliases.keys) + ["margin"]
        let matches = Set(choices.filter { isOneEditApart(typed, $0) })
        guard matches.count == 1, let match = matches.first else { return nil }
        return (typed, match)
    }

    static func isOneEditApart(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs), b = Array(rhs)
        if a.count == b.count { return zip(a, b).filter { $0 != $1 }.count == 1 }
        guard abs(a.count - b.count) == 1 else { return false }
        let longer = a.count > b.count ? a : b
        let shorter = a.count > b.count ? b : a
        let mismatch = zip(longer, shorter).prefix { $0 == $1 }.count
        return longer.dropFirst(mismatch + 1).elementsEqual(shorter.dropFirst(mismatch))
    }
}

extension DemoReplayLog.Step {
    static func pressed(_ code: UInt16, shift: Bool, command: Bool, control: Bool, option: Bool) -> DemoReplayLog.Step? {
        let names: [UInt16: String] = [48: "tab", 49: "space", 36: "return", 76: "enter", 53: "escape", 123: "left", 124: "right", 125: "down", 126: "up", 51: "delete"]
        guard let name = names[code] else { return nil }
        let held = [(shift, "shift"), (command, "cmd"), (control, "ctrl"), (option, "option")]
        return .key((held.filter(\.0).map(\.1) + [name]).joined(separator: "+"))
    }
}

extension DemoReplayLog {
    static func recordsScrolling(_ element: Element) -> Bool {
        element.kind.isScroll && !element.style.id.isEmpty && (element.kind != .hscroll || element.style.pager || element.contentSize.width > element.frame.width)
    }
}
