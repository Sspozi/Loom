import Foundation
import LoomCore
import LoomGeometry

protocol LoomGlassNeighbor: AnyObject {
    associatedtype Related
    var superlayer: Related? { get }
    var sublayers: [Related]? { get }
    var bounds: CGRect { get }
    var isHidden: Bool { get }
    var opacity: Float { get }
    var masksToBounds: Bool { get }
    var borderWidth: CGFloat { get }
    var shadowOpacity: Float { get }
    var isLoomLayer: Bool { get }
    var hasGlassMask: Bool { get }
    var hasGlassContents: Bool { get }
    var glassBackgroundAlpha: CGFloat { get }
    var onlyShiftsGlass: Bool { get }
    var animatesGlass: Bool { get }
    func convert(_ rect: CGRect, to layer: Related?) -> CGRect
}

extension LoomTransform3D {
    var onlyTranslates: Bool {
        m11 == 1 && m12 == 0 && m13 == 0 && m14 == 0 && m21 == 0 && m22 == 1 && m23 == 0 && m24 == 0
            && m31 == 0 && m32 == 0 && m33 == 1 && m34 == 0 && m43 == 0 && m44 == 1
    }
}

enum LoomGlassGroupSearch {
    static let depthLimit = 64

    static func canShare(_ e: Element, clips: Bool) -> Bool {
        if clips || LoomGlassTouchPlan.isInteractive(e) { return false }
        if case .record = e.style.mask { return false }
        return true
    }

    static func nearest<Group>(above e: Element, group: (Element) -> Group?) -> Group? {
        var parent = e.parent
        var depth = 0
        while let x = parent, depth < depthLimit {
            if x.style.glassGroup > 0 { return nil }
            if x.style.glassGroup >= 0, let found = group(x) { return found }
            if LoomGlassTouchPlan.isInteractive(x) { return nil }
            parent = x.parent
            depth += 1
        }
        return nil
    }
}

struct LoomGlassSurroundings<Layer: LoomGlassNeighbor> where Layer.Related == Layer {
    let group: Layer

    func showsUnchanged(_ glass: Layer) -> Bool {
        var current: Layer? = glass
        while let layer = current, layer !== group {
            if layer.isHidden || layer.opacity < 1 || layer.hasGlassMask || (layer !== glass && layer.masksToBounds)
                || !layer.onlyShiftsGlass || layer.animatesGlass { return false }
            current = layer.superlayer
        }
        return current === group
    }

    func isCovered(_ glass: Layer, frame: CGRect, hosts: Set<ObjectIdentifier>, members: Set<ObjectIdentifier>) -> Bool {
        for layer in group.sublayers ?? [] {
            if let found = search(layer, for: glass, frame: frame, hosts: hosts, members: members) { return found == .content }
        }
        return true
    }

    private enum Found { case content, glass }

    private func search(_ layer: Layer, for glass: Layer, frame: CGRect, hosts: Set<ObjectIdentifier>, members: Set<ObjectIdentifier>) -> Found? {
        if layer === glass { return .glass }
        if layer.isHidden || hosts.contains(ObjectIdentifier(layer)) { return nil }
        let own = layer.convert(layer.bounds, to: group)
        if !members.contains(ObjectIdentifier(layer)), draws(layer), own.intersects(frame) { return .content }
        guard layer.isLoomLayer, !layer.masksToBounds || own.intersects(frame) || holds(glass, in: layer) else { return nil }
        for child in layer.sublayers ?? [] {
            if let found = search(child, for: glass, frame: frame, hosts: hosts, members: members) { return found }
        }
        return nil
    }

    private func draws(_ layer: Layer) -> Bool {
        !layer.isLoomLayer || layer.hasGlassContents || layer.borderWidth > 0 || layer.shadowOpacity > 0 || layer.glassBackgroundAlpha > 0
    }

    private func holds(_ glass: Layer, in ancestor: Layer) -> Bool {
        var current = glass.superlayer
        while let layer = current {
            if layer === ancestor { return true }
            current = layer.superlayer
        }
        return false
    }
}
