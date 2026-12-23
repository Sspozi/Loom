import Foundation
import LoomGeometry

@MainActor
public protocol ElementInspectionHost: AnyObject {
    var runtime: LoomRuntime { get }
    var bounds: CGRect { get }
    var activeElement: Element? { get }
    var pressed: Element? { get }
    var hovered: Element? { get }
    func drawnFrameInRoot(_ element: Element) -> CGRect
    func isInteractive(_ element: Element) -> Bool
    func inspectionColor(_ ref: ColorRef) -> [CGFloat]?
    func inspectionText(_ style: Style, fitting width: CGFloat?) -> (font: String, fullWidth: CGFloat?, lines: Int)
}

public func inspectionValues(_ rows: [[String: Any]]) -> [Value] {
    rows.compactMap { row in
        var fields = row
        if let frame = row["frame"] as? [Int] {
            for (key, number) in zip(["x", "y", "width", "height"], frame) { fields[key] = number }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: fields) else { return nil }
        return LoomJSON.decodeUTF8(data, maxBytes: 192000, maxNodes: 4096, maxDepth: 12)
    }
}

extension ElementInspectionHost {
    public func inspect(_ e: Element, frame: CGRect, path: String, question: String?, item: inout [String: Any]) {
        let s = e.style.snapshot
        let q = question?.lowercased() ?? ""
        let color = q.contains("color") || q.contains("colour")
        let text = q.contains("truncat") || q.contains("clip")
        let position = q.contains("here") || q.contains("position") || q.contains("size")
        let all = !color && !text && !position
        item["path"] = path
        if let symbols = runtime.document.symbols {
            item["source"] = symbols.nodeSites[e.node]?.description
            var components = [String]()
            var index = symbols.nodeCalls[e.node] ?? -1
            while symbols.calls.indices.contains(Int(index)), components.count < 12 {
                let call = symbols.calls[Int(index)]
                components.append(call.name + (call.site.map { "@" + $0.description } ?? ""))
                index = call.parent
            }
            if !components.isEmpty { item["components"] = components }
        }
        func name(_ node: Element) -> String { node.style.id.isEmpty ? "\(node.kind)@\(node.node)" : node.style.id }
        var visible = frame.intersection(bounds)
        var clipped = [String]()
        if !bounds.contains(frame) { clipped.append("viewport") }
        var hidden = s.hidden || s.opacity <= 0
        var parent = e.parent
        var containers = [[String: Any]]()
        func insets(_ i: Insets) -> [Double] { [i.top, i.leading, i.bottom, i.trailing].map { Double($0) } }
        while let p = parent {
            let ps = p.style.snapshot
            hidden = hidden || ps.hidden || ps.opacity <= 0
            if ps.clip || p.kind == .scroll || p.kind == .list {
                let clip = drawnFrameInRoot(p)
                if !clip.contains(frame) { clipped.append(name(p)) }
                visible = visible.intersection(clip)
            }
            if !p.kind.isTransparent, containers.count < (position || text ? 8 : 1) {
                var container: [String: Any] = ["parent": name(p), "kind": "\(p.kind)", "size": [Double(p.frame.width), Double(p.frame.height)]]
                if let gap = ps.spacing { container["spacing"] = Double(gap) }
                if ps.align != .null { container["align"] = ps.align.asString }
                if ps.padding != Insets() { container["padding"] = insets(ps.padding) }
                if ps.width != nil || ps.height != nil { container["frame"] = [axis(ps.width, ps.maxWidth), axis(ps.height, ps.maxHeight)] }
                containers.append(container)
            }
            parent = p.parent
        }
        if !bounds.intersects(frame) { item["offscreen"] = true }
        item["visible"] = !hidden && !visible.isEmpty
        if !clipped.isEmpty { item["clippedBy"] = clipped }
        if !s.accessibilityRole.isEmpty { item["role"] = s.accessibilityRole }
        if !s.accessibilityLabel.isEmpty, item["secure"] == nil { item["label"] = runtime.redactor().text(s.accessibilityLabel) }
        if let selected = s.accessibilitySelected { item["selected"] = selected }
        if all {
            if s.disabled { item["disabled"] = true }
            if e === activeElement { item["focused"] = true }
            if e === pressed { item["pressed"] = true }
            if e === hovered { item["hovered"] = true }
            if s.onHover != nil { item["hoverable"] = true }
        }
        func axis(_ fixed: CGFloat?, _ maximum: CGFloat?) -> String {
            if let fixed { return fixed.isFinite ? "fixed \(fixed)" : "fill" }
            if let maximum { return maximum.isFinite ? "max \(maximum)" : "fill" }
            return "content"
        }
        if !color {
            var layout: [String: Any] = ["width": axis(s.width, s.maxWidth), "height": axis(s.height, s.maxHeight)]
            if s.grow > 0 { layout["grow"] = Double(s.grow) }
            if s.padding != Insets() { layout["padding"] = insets(s.padding) }
            if let gap = s.spacing { layout["spacing"] = Double(gap) }
            if s.align != .null { layout["align"] = s.align.asString }
            if s.alignSelf != .null { layout["alignSelf"] = s.alignSelf.asString }
            if !containers.isEmpty { layout["containers"] = containers }
            item["layout"] = layout
        }
        var style = [String: Any]()
        func ink(_ key: String, _ ref: ColorRef?) {
            guard let ref, let rgb = inspectionColor(ref) else { return }
            style[key] = "#" + rgb.map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
            style[key + "From"] = String(describing: ref)
        }
        if all || color {
            ink("foreground", s.foreground ?? (e.kind == .text ? .token("text") : nil))
            ink("background", s.background)
            ink("tint", s.tint)
            ink("borderColor", s.borderColor)
            if s.borderWidth != 0 { style["borderWidth"] = Double(s.borderWidth) }
            if s.opacity != 1 { style["opacity"] = Double(s.opacity) }
            if s.cornerRadius != 0 { style["cornerRadius"] = Double(s.cornerRadius) }
        }
        if !color, e.kind == .text, item["secure"] == nil, !s.text.isEmpty {
            let available = max(0, e.frame.width - s.padding.horizontal)
            let metrics = inspectionText(s, fitting: s.lineLimit > 0 ? max(1, available) : nil)
            style["font"] = metrics.font
            style["fontFrom"] = s.font.style ?? (s.fontSet ? ".font" : "default")
            if let full = metrics.fullWidth {
                let truncated = s.lineLimit > 0 && (metrics.lines > s.lineLimit || (s.lineLimit == 1 && full > available + 0.5))
                item["measurement"] = ["fullWidth": Double(full), "availableWidth": Double(available), "lines": s.lineLimit, "truncated": truncated] as [String: Any]
            }
        }
        if let question, !question.isEmpty {
            if text, let measurement = item["measurement"] as? [String: Any], measurement["truncated"] as? Bool == true {
                item["why"] = "Text exceeds the available width at the configured line limit."
            } else if text {
                item["why"] = clipped.isEmpty ? "No clipping or truncation detected." : "Clipped by " + clipped.joined(separator: ", ")
            } else if color {
                item["why"] = ["foreground", "background", "tint", "borderColor"].compactMap { key in
                    (style[key + "From"] as? String).map { key + " from " + $0 }
                }.joined(separator: ", ")
            } else if position {
                item["why"] = "\(axis(s.width, s.maxWidth)) × \(axis(s.height, s.maxHeight)) in " + (containers.first?["parent"] as? String ?? "viewport")
            }
        }
        if !style.isEmpty { item["style"] = style }
    }
}
