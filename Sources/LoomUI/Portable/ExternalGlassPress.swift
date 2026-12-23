import Foundation
import LoomCore

enum LoomExternalGlassPress {
    static func element(id: String, in root: Element, hasHostedGlass: (Element) -> Bool) -> Element? {
        var first: Element?
        func visit(_ element: Element) -> Element? {
            if element.style.id == id {
                if first == nil { first = element }
                if hasHostedGlass(element) || LoomGlassTouchPlan.isInteractive(element) { return element }
            }
            for child in element.children {
                if let glass = visit(child) { return glass }
            }
            return nil
        }
        return visit(root) ?? first
    }

    static func target<Layer>(grouped: Bool, placed: @autoclosure () -> Layer?, own: Layer) -> Layer {
        if grouped, let placed = placed() { return placed }
        return own
    }

    static func frame(animated: Bool, presentation: @autoclosure () -> CGRect?, model: @autoclosure () -> CGRect) -> CGRect {
        if animated, let shown = presentation() { return shown }
        return model()
    }
}
