import Foundation

private extension CGRect {
    var glassBox: [Double] { [Double(minX), Double(minY), Double(width), Double(height)] }

    init(glassBox b: [Double]) {
        self.init(x: b[0], y: b[1], width: b[2], height: b[3])
    }
}

public struct GlassSceneLayout {
    public let look: MetalGlassLook
    public let smoothness: Double
    public let single: Bool
    private var frames: [(frame: [Double], cornerRadius: Double)] = []

    public init(look: MetalGlassLook, spacing: CGFloat, single: Bool) {
        self.look = look
        self.smoothness = spacing >= 0 ? Double(spacing) : 8
        self.single = single
    }

    public static func usable(_ frame: CGRect) -> Bool {
        frame.width >= 1 && frame.height >= 1 &&
            MetalGlassPathSDF.usable([Double(frame.minX), Double(frame.minY), Double(frame.maxX), Double(frame.maxY)])
    }

    public static func radius(_ radius: CGFloat, in frame: CGRect) -> CGFloat {
        max(0, min(radius, min(frame.width, frame.height) / 2))
    }

    public static func rounded(_ frame: CGRect, radius: CGFloat) -> MetalGlassElement {
        MetalGlassElement(frame: frame.glassBox, cornerRadius: Double(Self.radius(radius, in: frame)))
    }

    public mutating func add(_ frame: CGRect, radius: CGFloat = 0) {
        frames.append((frame.glassBox, Double(Self.radius(radius, in: frame))))
    }

    public func buildableGroup<Path>(_ boxes: [CGRect], paths: [(path: Path, box: CGRect)], check: (Path, CGRect) -> Bool) -> Bool {
        guard let first = boxes.first else { return true }
        let union = boxes.dropFirst().reduce(first) { $0.union($1) }
        let m = Double(min(union.width, union.height))
        return paths.allSatisfy { path, box in
            let rect = MetalGlassPathSDF.groupImageRect(box: box.glassBox, m: m, spacing: smoothness, dark: look.dark)
            return check(path, CGRect(glassBox: rect))
        }
    }

    public var union: CGRect {
        frames.reduce(CGRect.null) { $0.union(CGRect(glassBox: $1.frame)) }
    }

    public func plan(size: CGSize, scale: Double, gamma: Double, pressScale: Double, members: Int, clipPath: Bool = false, groupLimit: Double = 4096) -> (core: MetalGlassPlan, group: MetalGlassGroupLayout?)? {
        guard !frames.isEmpty, size.width >= 1, size.height >= 1 else { return nil }
        var elements = frames
        var innerMin: Double?
        let grouped = members == frames.count && members > 1
        if grouped {
            for element in frames {
                let box = CGRect(glassBox: element.frame)
                innerMin = min(innerMin ?? .infinity, Double(min(box.width, box.height)))
            }
            elements = [(union.glassBox, 0)]
        }
        var scene = look.recipe(smoothness: smoothness).scene(canvas: [Double(size.width), Double(size.height)], scale: scale,
                                                              elements: elements, layerScale: single ? pressScale : 1)
        scene.renderOptions.targetGamma = gamma
        if let innerMin { scene.tuneGroup(innerMinimum: innerMin) }
        if single && look.contentLensing { scene.foreground = .contentLensing }
        if clipPath {
            for name in ["ShadowOpacity", "RingShadowOpacity"] where scene.inputs.numbers[name] != nil { scene.inputs.numbers[name] = 0 }
        }
        guard let core = MetalGlassPlan(scene: scene, pad: 8) else { return nil }
        guard grouped else { return (core, nil) }
        let group = MetalGlassGroupLayout(boxes: frames.map(\.frame), spacing: smoothness, dark: look.dark)
        guard group.rect[2] * scale <= groupLimit, group.rect[3] * scale <= groupLimit else { return (core, nil) }
        return (core, group)
    }

    public static func singleField(_ rect: CGRect, scale: CGFloat) -> Bool {
        let w = rect.width * scale, h = rect.height * scale
        return w > 2 && h > 2 && w <= 4096 && h <= 4096
    }
}

extension MetalGlassPlan {
    public func lens(frame: CGRect, bounds: CGRect) -> (rect: CGRect, local: CGPoint, frame: CGRect) {
        let rect = CGRect(glassBox: contentRect(glass: frame.glassBox))
        let shifted = localRect(frame)
        let sx = bounds.width / max(frame.width, 1), sy = bounds.height / max(frame.height, 1)
        let local = CGPoint(x: bounds.minX + (rect.minX - shifted.minX) * sx, y: bounds.minY + (rect.minY - shifted.minY) * sy)
        return (rect, local, shifted)
    }

    public func localRect(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: -CGFloat(canvas[0]), dy: -CGFloat(canvas[1]))
    }

    public func localRect(_ box: [Double]) -> CGRect { localRect(CGRect(glassBox: box)) }

    public func roundedMember(_ element: MetalGlassElement) -> MetalGlassElement {
        var local = element
        local.frame[0] -= canvas[0]
        local.frame[1] -= canvas[1]
        local.gradientOvalization = root.elements[0].gradientOvalization
        return local
    }
}
