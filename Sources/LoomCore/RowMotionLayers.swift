import Foundation
import LoomGeometry

package struct LoomRowCapture {
    package let frame: CGRect
    package let wasClipping: Bool
    package let drawnFrames: [ObjectIdentifier: CGRect]
    package let nativeFrames: [ObjectIdentifier: CGRect]
    package let inner: [ObjectIdentifier: CGFloat]

    package init(frame: CGRect, wasClipping: Bool, drawnFrames: [ObjectIdentifier: CGRect], nativeFrames: [ObjectIdentifier: CGRect], inner: [ObjectIdentifier: CGFloat]) {
        self.frame = frame
        self.wasClipping = wasClipping
        self.drawnFrames = drawnFrames
        self.nativeFrames = nativeFrames
        self.inner = inner
    }

    package func heldShift<Layer: AnyObject>(to target: CGRect, drawnBy layers: [Layer]?, settled: (Layer) -> CGRect?) -> CGFloat? {
        guard let layers else { return frame.minY - target.minY }
        for layer in layers {
            if let from = drawnFrames[ObjectIdentifier(layer)], let to = settled(layer) { return from.minY - to.minY }
        }
        return nil
    }

    package func innerStart(of layer: AnyObject, from old: CGRect, to target: CGRect, settled: CGRect) -> CGFloat {
        drawnFrames[ObjectIdentifier(layer)]?.minY ?? (old.minY + settled.minY - target.minY)
    }

    package static func clipRegion(of row: CGRect, height: CGFloat, down: CGFloat) -> CGRect {
        let wide = row.insetBy(dx: -row.width, dy: 0)
        return CGRect(x: wide.minX, y: down > 0 ? row.minY : row.maxY - height, width: wide.width, height: height)
    }
}

package struct LoomRowInnerMotion<Layer: AnyObject> {
    package let children: (Layer) -> [Layer]
    package let top: (Layer) -> CGFloat?

    package init(children: @escaping (Layer) -> [Layer], top: @escaping (Layer) -> CGFloat?) {
        self.children = children
        self.top = top
    }

    package func capture(_ layer: Layer, into tops: inout [ObjectIdentifier: CGFloat], depth: Int = 0) {
        guard depth < 12 else { return }
        for child in children(layer) {
            guard tops.count < 160 else { return }
            if let top = top(child) { tops[ObjectIdentifier(child)] = top }
            capture(child, into: &tops, depth: depth + 1)
        }
    }

    package func hold(_ layer: Layer, start: CGFloat, end: CGFloat, captured: [ObjectIdentifier: CGFloat], depth: Int = 0, settle: (_ child: Layer, _ parent: Layer, _ distance: CGFloat) -> Void) {
        guard depth < 12 else { return }
        for child in children(layer) {
            guard let target = top(child) else { continue }
            let carried = start + (target - end)
            let old = captured[ObjectIdentifier(child)]
            if let old { settle(child, layer, abs(old - carried) > 0.5 ? old - carried : 0) }
            hold(child, start: old ?? carried, end: target, captured: captured, depth: depth + 1, settle: settle)
        }
    }
}

package enum LoomRowLayers {
    package static func movesLayer(_ keyPath: String) -> Bool {
        keyPath.hasPrefix("position") || keyPath.hasPrefix("transform") || keyPath == "bounds" || keyPath.hasPrefix("bounds.")
    }

    package static func drawn<Layer: AnyObject>(in element: Element, parent: (Layer) -> Layer?) -> [Layer] {
        var layers: [Layer] = []
        func collect(_ element: Element, under coveringLayer: Layer?) {
            var coveringLayer = coveringLayer
            if let layer = element.renderObject as? Layer, element.rendered, parent(layer) != nil,
               coveringLayer.map({ !isDescendant(layer, of: $0, parent: parent) }) ?? true {
                layers.append(layer)
                coveringLayer = layer
            }
            for child in element.children { collect(child, under: coveringLayer) }
        }
        collect(element, under: nil)
        return layers
    }

    package static func hosted<Layer: AnyObject>(in element: Element, outside rowLayers: [Layer], parent: (Layer) -> Layer?, layer hostedLayer: (Element) -> Layer?) -> [Layer] {
        var layers: [Layer] = []
        func collect(_ child: Element) {
            guard child.kind == .media, let layer = hostedLayer(child), parent(layer) != nil, !layers.contains(where: { $0 === layer }),
                  !rowLayers.contains(where: { isDescendant(layer, of: $0, parent: parent) }) else { return }
            layers.append(layer)
        }
        collect(element)
        element.forEachDescendant(collect)
        return layers
    }

    package static func isDescendant<Layer: AnyObject>(_ layer: Layer, of ancestor: Layer, parent: (Layer) -> Layer?) -> Bool {
        var current: Layer? = layer
        while let node = current {
            if node === ancestor { return true }
            current = parent(node)
        }
        return false
    }
}
