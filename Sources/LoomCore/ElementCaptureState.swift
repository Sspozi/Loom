import Foundation
import LoomGeometry

public enum LoomCaptureNodeKind: Equatable, Hashable, Sendable {
    case plain
    case shape
    case gradient
}

public enum LoomCaptureKeyPolicy {
    public static let plainKeys: [String] = [
        "bounds", "position", "anchorPoint", "zPosition", "transform", "sublayerTransform", "contentsGravity", "contentsRect", "contentsCenter", "contentsScale",
        "magnificationFilter", "minificationFilter", "backgroundColor", "borderColor", "borderWidth", "cornerRadius", "maskedCorners", "masksToBounds",
        "opacity", "hidden", "doubleSided", "geometryFlipped", "shadowColor", "shadowOpacity", "shadowOffset", "shadowRadius", "shadowPath", "allowsGroupOpacity",
        "shouldRasterize", "rasterizationScale"
    ]

    public static let shapeKeys: [String] = [
        "path", "fillColor", "fillRule", "strokeColor", "lineWidth", "lineCap", "lineJoin", "miterLimit", "strokeStart", "strokeEnd", "lineDashPattern", "lineDashPhase"
    ]

    public static let gradientKeys: [String] = [
        "colors", "locations", "startPoint", "endPoint", "type"
    ]

    public static func keys(for kind: LoomCaptureNodeKind, includeCornerCurve: Bool) -> [String] {
        var keys = plainKeys
        if includeCornerCurve { keys.append("cornerCurve") }
        switch kind {
        case .plain:
            break
        case .shape:
            keys += shapeKeys
        case .gradient:
            keys += gradientKeys
        }
        return keys
    }
}

public struct LoomCaptureTraversal {
    public static let reach: CGFloat = 64

    public let stop: ObjectIdentifier
    public let skipped: Set<ObjectIdentifier>
    public let ancestors: Set<ObjectIdentifier>
    public var clip: CGRect?
    public var reached = false
    public var copied = 0

    public init(stop: ObjectIdentifier, skipped: Set<ObjectIdentifier>, ancestors: Set<ObjectIdentifier>, clip: CGRect? = nil) {
        self.stop = stop
        self.skipped = skipped
        self.ancestors = ancestors
        self.clip = clip
    }

    public mutating func recordCopied() {
        copied += 1
    }

    public mutating func shouldStop(at id: ObjectIdentifier) -> Bool {
        if reached { return true }
        if id == stop {
            reached = true
            return true
        }
        return false
    }

    public func excludes(
        id: ObjectIdentifier,
        isHidden: Bool,
        bounds: CGRect,
        masksToBounds: Bool,
        hasSublayers: Bool,
        localClip: CGRect?
    ) -> (skip: Bool, clip: CGRect?) {
        if isHidden || skipped.contains(id) { return (true, nil) }
        guard let localClip else { return (false, nil) }
        if ancestors.contains(id) { return (false, localClip) }
        let outside = !bounds.insetBy(dx: -Self.reach, dy: -Self.reach).intersects(localClip)
        return (outside && (masksToBounds || !hasSublayers), localClip)
    }
}

public enum LoomCaptureCanvasGeometry {
    public static func pixelSize(boundsSize: CGSize, scale: CGFloat) -> (width: Int, height: Int) {
        let width = Int(exactly: ceil(boundsSize.width * scale)) ?? 0
        let height = Int(exactly: ceil(boundsSize.height * scale)) ?? 0
        return (width, height)
    }

    public static func holderFrame(pixelWidth: Int, pixelHeight: Int, scale: CGFloat) -> CGRect {
        CGRect(x: 0, y: 0, width: CGFloat(pixelWidth) / scale, height: CGFloat(pixelHeight) / scale)
    }
}

public struct LoomCaptureRendererCache<Renderer> {
    public static var idle: Double { 2.0 }

    private var kept: (renderer: Renderer, device: ObjectIdentifier)?
    private var latestRelease = 0
    public private(set) var renderersMade = 0

    public init() {}

    public mutating func acquire(
        device: ObjectIdentifier,
        reuse: (Renderer) -> Void,
        make: () -> Renderer
    ) -> Renderer {
        if let kept, kept.device == device {
            reuse(kept.renderer)
            return kept.renderer
        }
        let made = make()
        renderersMade += 1
        kept = (made, device)
        return made
    }

    public mutating func clear() {
        kept = nil
    }

    public mutating func requestRelease() -> Int {
        latestRelease += 1
        return latestRelease
    }

    @discardableResult
    public mutating func release(_ request: Int) -> Bool {
        guard request == latestRelease else { return false }
        clear()
        return true
    }
}
