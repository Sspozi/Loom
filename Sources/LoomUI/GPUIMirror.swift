#if (DEBUG || LOOM_BENCH) && os(macOS)
import AppKit
import LoomGeometry

extension GPUIDisplayEncoder: GPUIRecordWriter {}

extension GPUILayerState: GPUIRosterMember, GPUIRecordedLayer {
    var firstRecord: Int? { emitted?.items.lowerBound }
    var hasNoRecords: Bool { emitted?.isEmpty == true }
    func forgetRecords() { emitted = nil }
}

protocol GPUIMirrorHook: AnyObject {
    func paint(_ node: GPUIMirrorNode, in mirror: GPUIMirror) -> GPUIMirrorPainted
    func clip(_ mask: GPUILayerState, of owner: GPUIMirrorNode, in mirror: GPUIMirror) -> (rect: CGRect, radii: GPUIRadii)?
    func shown(_ layer: CALayer, delay: Double, in mirror: GPUIMirror) -> CALayer?
}

extension GPUIMirrorHook {
    func clip(_ mask: GPUILayerState, of owner: GPUIMirrorNode, in mirror: GPUIMirror) -> (rect: CGRect, radii: GPUIRadii)? { nil }
    func shown(_ layer: CALayer, delay: Double, in mirror: GPUIMirror) -> CALayer? { nil }
}

extension GPUIMirrorSpace: GPUIDrawnSpace {}

extension GPUILayerState: GPUIDrawnNode {
    var box: CGRect { geometry.bounds }
    var frame: CGRect { GPUIReach.frame(of: geometry.bounds, anchor: geometry.anchor, position: geometry.position) }
    var isTransformed: Bool { !geometry.transformIsIdentity }
    var castsShadow: Bool { shadow != nil }
    var drawsFreely: Bool { drawing != nil || contents?.fills == false }
}

extension GPUIMirror: GPUIDrawnTree {
    func readIfStale(_ node: GPUILayerState) {
        if node.isStale { node.read(in: self, delay: delay) }
    }

    func pictureArea(of node: GPUILayerState) -> CGRect? {
        guard let contents = node.contents, !contents.fills, contents.image != nil else { return nil }
        if node.drawing == nil, contents.rect == GPUIPicturePart.whole, let spilled = overflow(of: node, in: node.box) { return spilled }
        return area(of: contents, showing: GPUIPicturePart.whole, in: node.box)
    }

    func drawingArea(of node: GPUILayerState) -> CGRect? {
        node.drawing.map { overflow(of: node, in: node.box) ?? Self.placed($0.size, $0.gravity, in: node.box) }
    }

    func space(of child: GPUILayerState, in parent: GPUILayerState, _ space: GPUIMirrorSpace) -> GPUIMirrorSpace {
        space.child(child.geometry, of: parent.geometry).space
    }
}

struct GPUIMirrorFrame {
    let parts: [NSData]
    let natives: [CGRect]
    let animates: Bool
    var isUnchanged = false
    var data: Data { parts.reduce(into: Data()) { $0.append($1 as Data) } }
    var byteCount: Int { parts.reduce(0) { $0 + $1.length } }
}

extension GPUIItem: GPUIWrapping {
    var wrapper: GPUIWrapper? {
        switch self {
        case let .pushTransform(transform): return .transform(transform)
        case .popTransform: return .endTransform
        case let .pushOpacity(opacity): return .opacity(opacity)
        case .popOpacity: return .endOpacity
        default: return nil
        }
    }
}

final class GPUIMirror {
    struct Statistics: Equatable {
        var visited = 0
        var drawn = 0
        var skipped = 0
        var unsupported = 0
        var reused = 0
        var overflowHits = 0
        var overflowMisses = 0
        var walkSeconds = 0.0
        var uploadSeconds = 0.0
    }

    static var makeHook: () -> GPUIMirrorHook? = {
        (NSClassFromString("LoomGPUIMirrorShapes") as? NSObject.Type)?.init() as? GPUIMirrorHook
    }
    static var nativeClasses: [AnyClass] = [
        CAMetalLayer.self, CAEmitterLayer.self, NSText.self,
    ] + ["AVPlayerLayer", "AVSampleBufferDisplayLayer", "AVCaptureVideoPreviewLayer", "CAOpenGLLayer", "CALayerHost", "WKWebView", "NSTextInsertionIndicator"].compactMap { NSClassFromString($0) }
    static var materialClasses: [AnyClass] = [NSVisualEffectView.self, LoomGlassLayer.self]
        + ["NSGlassEffectView"].compactMap { NSClassFromString($0) }

    private static let backdropClass: AnyClass? = NSClassFromString("CABackdropLayer")

    let resources = GPUIMirrorResources()
    private let videoFrames = GPUIVideoFrames()
    var hook: GPUIMirrorHook?
    private(set) var time = 0.0
    private(set) var scale: CGFloat = 1
    private(set) var statistics = Statistics()
    private(set) var items: [GPUIItem] = []
    private var natives: [CGRect] = []
    private var lastItems: [GPUIItem] = []
    private var lastNatives: [CGRect] = []
    private var shownNatives: [CGRect] = []
    private var reuses = GPUIRepeats()
    private var emitted: [GPUILayerState] = []
    private var roster = GPUIRoster<GPUILayerState>()
    private var dropped = GPUIDropped<GPUILayerState>()
    private(set) var missedChanges = 0
    private var rootState: GPUILayerState?
    private var volatile = 0
    private var extent = CGRect.null
    private var isSnapped = false
    private var pushes = 0
    private(set) var now = 0.0
    private(set) var timing = 0
    private var adoptions = 0
    private var isStill = false
    private var encodesInPlace = false
    private var lastSize = CGSize.zero
    private var lastScale: CGFloat = 0
    private var animates = false
    private var sequence: UInt64 = 0
    private var delay = 0.0
    private var onlyChild: [ObjectIdentifier: CALayer?] = [:]
    private var kinds: [ObjectIdentifier: GPUIMirrorKind] = [:]
    private var glassContainers: [ObjectIdentifier: Bool] = [:]
    private let colors = GPUIColors()
    private let encoder = GPUIDisplayEncoder()

    init() {
        hook = Self.makeHook()
        GPUIMirrorChanges.shared.add(self)
    }

    deinit {
        GPUIMirrorChanges.shared.remove(ObjectIdentifier(self))
        forgetTree()
    }

    func reset() {
        resources.reset()
        encodeAgain()
        forgetTree()
    }

    private func forgetTree() {
        for state in roster.members { state.detach() }
        roster.removeAll()
        rootState = nil
        dropped.removeAll()
        emitted.removeAll()
        isStill = false
    }

    func encodeAgain() {
        isStill = false
        encodesInPlace = false
    }

    func frame(root: CALayer, size: CGSize, scale: CGFloat, time: Double) -> GPUIMirrorFrame {
        guard needsWalk(root, size: size, scale: scale) else {
            statistics = Statistics()
            return GPUIMirrorFrame(parts: [], natives: shownNatives, animates: false, isUnchanged: true)
        }
        let result = frame(root: root, size: size, scale: scale, time: time, sink: encoder)
        let taking = CACurrentMediaTime()
        let taken = encoder.take()
        statistics.uploadSeconds += CACurrentMediaTime() - taking
        return GPUIMirrorFrame(parts: taken, natives: result.natives, animates: result.animates, isUnchanged: !encoder.changes)
    }

    private func needsWalk(_ root: CALayer, size: CGSize, scale: CGFloat) -> Bool {
        applyChanges()
        guard isStill, encodesInPlace, let rootState, rootState.layer === root, !rootState.isDirty,
              size == lastSize, max(1, scale) == lastScale else { return true }
        return checkRoster()
    }

    private func applyChanges() {
        guard let changes = GPUIMirrorChanges.shared.take(self) else { return forgetTree() }
        for change in changes { roster[change.id]?.expire(change.parts) }
    }

    func frame(root: CALayer, size: CGSize, scale: CGFloat, time: Double, sink: GPUIDisplaySink) -> (natives: [CGRect], animates: Bool) {
        let started = CACurrentMediaTime()
        applyChanges()
        self.time = time
        now = CACurrentMediaTime()
        timing = GPUIMirrorChanges.shared.timing + adoptions
        self.scale = max(1, scale)
        lastSize = size
        lastScale = self.scale
        sequence += 1
        statistics = Statistics()
        swap(&items, &lastItems)
        swap(&natives, &lastNatives)
        items.removeAll(keepingCapacity: true)
        natives.removeAll(keepingCapacity: true)
        reuses.removeAll(keepingCapacity: true)
        emitted.removeAll(keepingCapacity: true)
        animates = false
        volatile = 0
        extent = .null
        isSnapped = false
        delay = 0
        onlyChild.removeAll(keepingCapacity: true)
        colors.trim()
        resources.beginFrame()
        videoFrames.beginFrame()
        walkRoot(root, size: size)
        checkRoster()
        let walked = CACurrentMediaTime()
        sink.begin(sequence: sequence, time: time)
        resources.register(in: sink)
        draw(in: sink)
        resources.release(in: sink)
        sink.end()
        statistics.walkSeconds = walked - started
        statistics.uploadSeconds = CACurrentMediaTime() - walked
        let continues = animates || resources.hasPendingWork
        isStill = !continues && volatile == 0
        forgetDropped(all: !continues)
        return (shownNatives, continues)
    }

    private func draw(in sink: GPUIDisplaySink) {
        let encodes = sink === encoder
        defer { encodesInPlace = encodes }
        guard encodes, encodesInPlace else {
            for item in items { sink.draw(item) }
            return
        }
        reuses.write(items, over: lastItems, to: encoder)
    }

    @discardableResult
    private func checkRoster() -> Bool {
        var missed = false
        for _ in 0 ..< roster.checksPerFrame {
            let state = roster.nextToCheck()
            guard !state.isStale, !state.isAnimated else { continue }
            let fresh = GPUILayerState(state.layer, colors: colors)
            fresh.isRoot = state.isRoot
            fresh.parent = state.parent
            fresh.read(in: self)
            if !fresh.matches(state) || !state.hasCurrentTree {
                missedChanges += 1
                state.expire()
                animates = true
                missed = true
            }
        }
        return missed
    }

    private func state(for layer: CALayer, parent: GPUILayerState?) -> GPUILayerState {
        let id = ObjectIdentifier(layer)
        if let known = roster[id] {
            if known.parent !== parent {
                adoptions += 1
                timing += 1
                known.parent = parent
            }
            return known
        }
        let state = GPUILayerState(layer, colors: colors)
        state.parent = parent
        roster.add(state, as: id)
        return state
    }

    private func drop(_ state: GPUILayerState, from parent: GPUILayerState) {
        let id = ObjectIdentifier(state.layer)
        guard state.parent === parent, roster[id] === state else { return }
        roster.remove(state, as: id)
        state.parent = nil
        state.emitted = nil
        for child in state.children { drop(child, from: state) }
        if let mask = state.mask { drop(mask, from: state) }
        state.detach()
        dropped.append(state)
    }

    private func forgetDropped(all: Bool) {
        dropped.release(all: all)
    }

    func children(of state: GPUILayerState) -> [GPUILayerState] {
        guard state.needsChildren else { return state.children }
        state.needsChildren = false
        let sublayers = state.layer.sublayers ?? []
        let old = state.children
        let change = GPUIListChange(from: old.lazy.map { $0.parent === state ? ObjectIdentifier($0.layer) : nil },
                                    to: sublayers.lazy.map { Optional(ObjectIdentifier($0)) })
        guard change.head < old.count || change.head < sublayers.count else { return old }
        let new = sublayers[change.head ..< sublayers.count - change.tail], gone = change.head ..< old.count - change.tail
        let added = new.map { self.state(for: $0, parent: state) }
        state.children.replaceSubrange(gone, with: added)
        state.checksBlend = true
        state.checksOrder = true
        if !gone.isEmpty {
            let kept = Set(new.map(ObjectIdentifier.init))
            for child in old[gone] where !kept.contains(ObjectIdentifier(child.layer)) { drop(child, from: state) }
        }
        return state.children
    }

    private func mask(of state: GPUILayerState) -> GPUILayerState? {
        guard state.needsMask else { return state.mask }
        state.needsMask = false
        let layer = state.layer.mask
        guard state.mask?.layer !== layer else { return state.mask }
        if let old = state.mask { drop(old, from: state) }
        state.mask = layer.map { self.state(for: $0, parent: state) }
        return state.mask
    }

    func isLeaf(_ state: GPUILayerState) -> Bool { mask(of: state) == nil && children(of: state).isEmpty }

    private func refresh(_ state: GPUILayerState) {
        if state.isStale || state.isAnimated || state.isHostedGlass { state.read(in: self, delay: delay) }
        state.isDirty = false
        if state.isAnimated { volatile += 1 }
    }

    private func forgetReuse(from first: Int) {
        reuses.forget(from: first)
        emitted.forget(from: first)
    }

    private func walkRoot(_ root: CALayer, size: CGSize) {
        if rootState?.layer !== root {
            forgetTree()
            rootState = state(for: root, parent: nil)
            rootState?.isRoot = true
        }
        guard let rootState else { return }
        refresh(rootState)
        let bounds = rootState.geometry.bounds
        let flipped = root.contentsAreFlipped()
        let local = flipped
            ? CGAffineTransform(translationX: -bounds.origin.x, y: -bounds.origin.y)
            : CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -bounds.origin.x, ty: bounds.origin.y + bounds.size.height)
        let space = GPUIMirrorSpace(local: local, clip: CGRect(origin: .zero, size: size), flipped: flipped)
        paint(GPUIMirrorNode(state: rootState, space: space), sublayers: children(of: rootState))
        let inverse = local.inverted()
        shownNatives = natives.map { $0.applying(inverse) }
    }

    func classify(_ layer: CALayer) -> (kind: GPUIMirrorKind, isGlassContainer: Bool) {
        let known = classified(type(of: layer))
        guard known == .plain else { return (known, false) }
        if layer is LoomGlassHostLayer {
            return ((layer.superlayer as? LoomLayer)?.surface?.hostedGlass?.layer === layer ? .material : .plain, false)
        }
        var isContainer = false
        if let delegate = layer.delegate {
            let delegateType = type(of: delegate)
            let owner = classified(delegateType)
            if owner != .plain { return (owner, false) }
            if let glassContainer = Self.glassContainer {
                let key = ObjectIdentifier(delegateType)
                if let cached = glassContainers[key] {
                    isContainer = cached
                } else {
                    isContainer = (delegate as? NSView)?.isKind(of: glassContainer) == true
                    glassContainers[key] = isContainer
                }
            }
        }
        return (layer.backgroundFilters?.isEmpty ?? true ? .plain : .material, isContainer)
    }

    func isSystemMaterial(_ layer: CALayer) -> Bool {
        guard layer.delegate == nil, let first = layer.sublayers?.first else { return false }
        return classified(type(of: first)) == .backdrop
    }

    private func classified(_ type: AnyClass) -> GPUIMirrorKind {
        let key = ObjectIdentifier(type)
        if let kind = kinds[key] { return kind }
        let kind: GPUIMirrorKind
        if let backdrop = Self.backdropClass, type.isSubclass(of: backdrop) { kind = .backdrop }
        else if Self.nativeClasses.contains(where: { type.isSubclass(of: $0) }) { kind = .native }
        else if Self.materialClasses.contains(where: { type.isSubclass(of: $0) }) { kind = .material }
        else if type.isSubclass(of: CAShapeLayer.self) { kind = .shape }
        else if type.isSubclass(of: CAGradientLayer.self) { kind = .gradient }
        else if type.isSubclass(of: CAReplicatorLayer.self) { kind = .replicator }
        else if type.isSubclass(of: CAEmitterLayer.self) { kind = .emitter }
        else if type.isSubclass(of: CATransformLayer.self) { kind = .transform }
        else { kind = .plain }
        kinds[key] = kind
        return kind
    }

    func keepAnimating() { animates = true }

    func presented(_ layer: CALayer, delay: Double) -> CALayer {
        animates = true
        if delay != 0 || layer is CAShapeLayer, let delayed = hook?.shown(layer, delay: delay, in: self) { return delayed }
        return layer.presentation() ?? layer
    }

    func color(_ color: CGColor?) -> UInt32 { colors.color(color) }

    func emit(_ item: GPUIItem) { items.append(item) }

    func recolor(from index: Int, _ convert: (UInt32) -> UInt32) {
        forgetReuse(from: index)
        for position in items.indices.dropFirst(index) {
            switch items[position] {
            case var .quad(quad):
                quad.fill = convert(quad.fill)
                quad.border = convert(quad.border)
                quad.shadow.color = convert(quad.shadow.color)
                items[position] = .quad(quad)
            case var .gradient(gradient):
                for stop in gradient.stops.indices { gradient.stops[stop].color = convert(gradient.stops[stop].color) }
                items[position] = .gradient(gradient)
            case var .path(path):
                path.color = convert(path.color)
                items[position] = .path(path)
            case var .beginShadow(shadow):
                shadow.color = convert(shadow.color)
                items[position] = .beginShadow(shadow)
            case var .backdrop(backdrop):
                backdrop.tint = convert(backdrop.tint)
                backdrop.fallback = convert(backdrop.fallback)
                items[position] = .backdrop(backdrop)
            default:
                break
            }
        }
    }

    func withLocalSpace(_ node: GPUIMirrorNode, _ draw: (GPUIMirrorNode) -> Void) {
        let transform = node.space.local
        guard abs(transform.a * transform.d - transform.b * transform.c) > 1e-9 else { return }
        var inner = node
        inner.space.local = .identity
        inner.space.flipped = true
        inner.space.projection = nil
        inner.space.surface = transform.concatenating(node.space.surface)
        inner.space.clip = node.space.clip.applying(transform.inverted())
        scoped(.pushTransform(transform), .popTransform) { draw(inner) }
    }

    func scoped(_ push: GPUIItem, _ pop: GPUIItem, _ draw: () -> Void) {
        let mark = items.count
        items.append(push)
        if case .pushTransform = push {
            pushes += 1
            draw()
            pushes -= 1
        } else {
            draw()
        }
        if items.count == mark + 1 { items.removeLast() } else { items.append(pop) }
    }

    func children(of node: GPUIMirrorNode, transform: CATransform3D = CATransform3DIdentity, opacity: Float = 1, delay: Double = 0) {
        children(of: node, transform: transform, opacity: opacity, delay: delay, sublayers: children(of: node.state))
    }

    private func children(of node: GPUIMirrorNode, transform: CATransform3D = CATransform3DIdentity, opacity: Float = 1, delay: Double = 0, sublayers: [GPUILayerState], flattened: GPUILayerState? = nil) {
        guard !sublayers.isEmpty, opacity > 0 else { return }
        let saved = self.delay
        self.delay += delay
        defer { self.delay = saved }
        let state = node.state
        var space = node.space
        if !CATransform3DIsIdentity(transform) {
            let anchor = state.geometry.anchor
            let x = node.bounds.origin.x + anchor.x * node.bounds.size.width, y = node.bounds.origin.y + anchor.y * node.bounds.size.height
            let around = CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-x, -y, 0), transform), CATransform3DMakeTranslation(x, y, 0))
            space.local = GPUIMirrorSpace.flattened(LoomTransform3D(around), around: CGPoint(x: node.bounds.midX, y: node.bounds.midY)).concatenating(space.local)
        }
        grouped(opacity) {
            var ordered = sublayers
            if !onlyChild.isEmpty, let child = onlyChild[ObjectIdentifier(node.layer)] {
                volatile += 1
                ordered = sublayers.filter { $0.layer === child }
            } else if sublayers.count > 1, state.checksOrder {
                for sublayer in sublayers where sublayer.isStale { sublayer.read(in: self, delay: self.delay) }
                if sublayers.contains(where: { $0.geometry.zPosition != 0 }) {
                    ordered = sublayers.enumerated().sorted {
                        ($0.element.geometry.zPosition, $0.offset) < ($1.element.geometry.zPosition, $1.offset)
                    }.map(\.element)
                } else {
                    state.checksOrder = false
                }
            }
            for sublayer in ordered {
                visit(sublayer, parent: state, space: space)
                if sublayer === flattened { items.append(.popLayer) }
            }
        }
    }

    private func grouped(_ opacity: Float, _ draw: () -> Void) {
        guard opacity < 1 else { return draw() }
        let mark = items.count
        items.append(.pushOpacity(opacity))
        draw()
        if items.count == mark + 1 {
            items.removeLast()
        } else if items.count == mark + 2, let faded = Self.faded(items[mark + 1], opacity) {
            items.removeLast()
            items[mark] = faded
            forgetReuse(from: mark)
        } else if let resource = Self.sliced(items[(mark + 1)...]) {
            items.remove(at: mark)
            forgetReuse(from: mark)
            for index in mark ..< items.count {
                if case var .image(image) = items[index], image.resource == resource {
                    image.opacity *= opacity
                    items[index] = .image(image)
                }
            }
        } else {
            items.append(.popOpacity)
        }
    }

    private static func sliced(_ items: ArraySlice<GPUIItem>) -> GPUIResource? {
        guard items.count <= 9, case let .image(first)? = items.first, first.source.width < 1 || first.source.height < 1 else { return nil }
        for (index, item) in items.enumerated() {
            guard case let .image(image) = item, image.resource == first.resource else { return nil }
            for case let .image(other) in items.dropFirst(index + 1) where image.rect.insetBy(dx: 0.01, dy: 0.01).intersects(other.rect) { return nil }
        }
        return first.resource
    }

    static func faded(_ item: GPUIItem, _ opacity: Float) -> GPUIItem? {
        switch item {
        case var .quad(quad):
            let parts = [quad.fill, quad.borderWidth > 0 ? quad.border : 0, quad.shadow.color].filter { $0 & 0xFF != 0 }
            guard parts.count < 2 else { return nil }
            quad.fill = GPUIColor.faded(quad.fill, opacity)
            quad.border = GPUIColor.faded(quad.border, opacity)
            quad.shadow.color = GPUIColor.faded(quad.shadow.color, opacity)
            return .quad(quad)
        case var .image(image):
            image.opacity *= opacity
            return .image(image)
        case var .text(run):
            guard !run.layered else { return nil }
            run.opacity *= opacity
            return .text(run)
        case var .path(path):
            path.color = GPUIColor.faded(path.color, opacity)
            return .path(path)
        case var .gradient(gradient):
            for index in gradient.stops.indices { gradient.stops[index].color = GPUIColor.faded(gradient.stops[index].color, opacity) }
            return .gradient(gradient)
        default:
            return nil
        }
    }

    func include(_ rect: CGRect) { extent = extent.union(rect) }

    private func reuse(_ state: GPUILayerState, in space: GPUIMirrorSpace) -> Bool {
        guard delay == 0, let known = state.emitted, let move = known.move(to: space, in: sequence, scale: scale) else { return false }
        let start = items.count, native = natives.count
        if move.leaves {
            statistics.reused += 1
            var next = known
            next.leave(in: sequence, depth: pushes, items: start, natives: native, space: space, extent: move.extent)
            keep(state, as: next)
            return true
        }
        if move.shift != .zero {
            guard copy(known.items, by: move.shift) else { return false }
        } else if !known.items.isEmpty {
            repeatItems(known.items)
        }
        if !known.natives.isEmpty { natives.append(contentsOf: lastNatives[known.natives]) }
        keep(state, known, items: start, natives: native, in: space, extent: move.extent)
        return true
    }

    private func rewrap(_ state: GPUILayerState, in space: GPUIMirrorSpace) -> Bool {
        guard state.isAnimated, delay == 0, let known = state.emitted,
              let next = known.rewrap(lastItems, in: space, frame: sequence, scale: scale, pushesTransform: state.pushesTransform,
                                      opacity: (state.emittedOpacity, state.opacity)) else { return false }
        let start = items.count
        if let transform = next.transform { items.append(.pushTransform(transform)) }
        if let opacity = next.opacity { items.append(.pushOpacity(opacity)) }
        if next.shift == .zero {
            repeatItems(next.content)
        } else if !copy(next.content, by: next.shift) {
            items.removeSubrange(start...)
            return false
        }
        if next.opacity != nil { items.append(.popOpacity) }
        if next.transform != nil { items.append(.popTransform) }
        keep(state, known, items: start, natives: natives.count, in: space, extent: next.extent)
        state.emittedOpacity = state.opacity
        return true
    }

    private func repeatItems(_ range: Range<Int>) {
        reuses.append((items.count, range))
        for item in lastItems[range] { resources.keep(item) }
        items.append(contentsOf: lastItems[range])
    }

    private func keep(_ state: GPUILayerState, _ known: GPUIEmission, items start: Int, natives native: Int, in space: GPUIMirrorSpace, extent moved: CGRect) {
        statistics.reused += 1
        statistics.unsupported += known.unsupported
        statistics.drawn += known.drawn
        var next = known
        next.reuse(in: sequence, depth: pushes, items: start, natives: native, space: space, extent: moved)
        keep(state, as: next)
    }

    private func keep(_ state: GPUILayerState, as next: GPUIEmission) {
        state.emitted = next
        extent = extent.union(next.extent)
        isSnapped = isSnapped || next.isSnapped
        emitted.append(state)
    }

    private func copy(_ range: Range<Int>, by shift: CGPoint) -> Bool {
        guard !range.isEmpty else { return true }
        let start = items.count
        var depth = 0
        for item in lastItems[range] {
            resources.keep(item)
            switch item {
            case var .pushTransform(transform):
                if depth == 0 {
                    transform.tx += shift.x
                    transform.ty += shift.y
                }
                depth += 1
                items.append(.pushTransform(transform))
            case .popTransform:
                depth -= 1
                items.append(item)
            case var .quad(quad) where depth == 0:
                quad.rect = quad.rect.offsetBy(dx: shift.x, dy: shift.y)
                items.append(.quad(quad))
            case var .image(image) where depth == 0:
                image.rect = image.rect.offsetBy(dx: shift.x, dy: shift.y)
                items.append(.image(image))
            case var .text(run) where depth == 0:
                run.rect = run.rect.offsetBy(dx: shift.x, dy: shift.y)
                items.append(.text(run))
            case var .ring(ring) where depth == 0:
                ring.rect = ring.rect.offsetBy(dx: shift.x, dy: shift.y)
                items.append(.ring(ring))
            case var .gradient(gradient) where depth == 0:
                gradient.rect = gradient.rect.offsetBy(dx: shift.x, dy: shift.y)
                items.append(.gradient(gradient))
            case let .pushClip(rect, radii) where depth == 0:
                items.append(.pushClip(rect.offsetBy(dx: shift.x, dy: shift.y), radii))
            case .path where depth == 0, .backdrop where depth == 0:
                items.removeSubrange(start...)
                return false
            default:
                items.append(item)
            }
        }
        return true
    }

    private func visit(_ state: GPUILayerState, parent: GPUILayerState, space: GPUIMirrorSpace) {
        let clean = !state.isDirty
        let before = volatile
        let waits = state.isAnimated && !state.isStale && !state.isHostedGlass
        if !waits { refresh(state) }
        guard !state.isHidden else { return }
        statistics.visited += 1
        if state.isAnimated, staysOutside(state, of: parent, in: space) {
            statistics.skipped += 1
            animates = true
            state.isDirty = false
            state.emitted = nil
            volatile = before
            return
        }
        if waits { refresh(state) }
        guard state.opacity > 0.001, state.kind != .backdrop else { return }
        let placed = space.child(state.geometry, of: parent.geometry)
        guard !placed.facesAway else { return }
        let redrawn = state.takeRedraw()
        if clean, !redrawn, state.opacity == state.emittedOpacity ? reuse(state, in: placed.space) || rewrap(state, in: placed.space) : rewrap(state, in: placed.space) { return }
        let start = items.count, native = natives.count
        let unsupported = statistics.unsupported, drawn = statistics.drawn
        let outer = extent, wasSnapped = isSnapped
        extent = .null
        isSnapped = false
        defer {
            extent = outer.union(extent)
            isSnapped = isSnapped || wasSnapped
        }
        if let known = state.emitted, known.hasMoved(before: sequence) {
            for child in state.children { child.emitted?.follow(known) }
            state.mask?.emitted?.follow(known)
        }
        state.emitted = nil
        emit(state, space: placed.space)
        guard volatile == before + (state.isAnimated ? 1 : 0), delay == 0, placed.space.projection == nil else { return }
        state.emittedOpacity = state.opacity
        state.emitted = GPUIEmission(in: sequence, depth: pushes, items: start ..< items.count, natives: native ..< natives.count, extent: extent, isSnapped: isSnapped,
                                     space: placed.space, unsupported: statistics.unsupported - unsupported, drawn: statistics.drawn - drawn)
        emitted.append(state)
    }

    private func staysOutside(_ state: GPUILayerState, of parent: GPUILayerState, in space: GPUIMirrorSpace) -> Bool {
        guard delay == 0, space.projection == nil, parent.geometry.sublayerTransformIsIdentity, let reached = reach(of: state) else { return false }
        let area = space.rect(reached)
        guard !area.intersects(space.clip) else { return false }
        include(area)
        return true
    }

    private func reach(of state: GPUILayerState) -> CGRect? {
        if let known = state.knownArea { return known }
        let area = measuredReach(of: state)
        state.knownArea = .some(area)
        return area
    }

    private func measuredReach(of state: GPUILayerState) -> CGRect? {
        let rest = state.rest
        guard state.kind == .plain, state.shadowOpacity <= 0, !rest.isFlipped, case let .bounded(scale, positions) = state.reach,
              state.masksToBounds || children(of: state).isEmpty else { return nil }
        let bounds = rest.bounds
        var extent = bounds
        if !state.masksToBounds, let contents = overflow(of: state, in: bounds) { extent = extent.union(contents) }
        guard rest.transformIsIdentity else {
            guard scale == nil, positions == nil else { return nil }
            return GPUIMirrorSpace(clip: .infinite).child(rest, of: GPUILayerGeometry()).space.rect(extent)
        }
        return GPUIReach.moving(extent, of: bounds, anchor: rest.anchor, position: rest.position, scale: scale, positions: positions)
    }

    private func emit(_ state: GPUILayerState, space: GPUIMirrorSpace) {
        let node = GPUIMirrorNode(state: state, space: space)
        let rect = node.rect
        guard rect.origin.x.isFinite, rect.origin.y.isFinite, rect.size.width.isFinite, rect.size.height.isFinite else { return }
        include(rect)
        if !rect.intersects(space.clip) {
            if state.masksToBounds || node.kind == .native {
                prepare(state)
                statistics.skipped += 1
                return
            }
            if state.shadowOpacity <= 0, !node.kind.isSpecial, !contentsOverflow(node), children(of: state).isEmpty {
                prepare(state)
                statistics.skipped += 1
                return
            }
        }
        let sublayers = node.kind == .native ? [] : children(of: state)
        guard let blend = blend(of: state) else { return placed(node, opacity: state.opacity, sublayers: sublayers) }
        guard case let .some(mode) = blend else { return }
        scoped(.pushBlend(mode, state.opacity), .popBlend) { placed(node, opacity: 1, sublayers: sublayers) }
    }

    private func prepare(_ state: GPUILayerState) {
        guard let contents = state.contents, !contents.isPrepared, let image = contents.image else { return }
        contents.isPrepared = true
        state.preparedImage = resources.prepare(image, replacing: state.preparedImage)
    }

    private func placed(_ target: GPUIMirrorNode, opacity: Float, sublayers: [GPUILayerState]) {
        var node = target
        node.state.pushesTransform = false
        if node.kind == .transform {
            grouped(opacity) { children(of: node, sublayers: sublayers) }
            return
        }
        guard needsPush(node) || node.state.animatesTransform && !sublayers.isEmpty else {
            return masked(node, opacity: opacity, sublayers: sublayers)
        }
        node.state.pushesTransform = true
        guard let pushed = node.space.pushed() else { return }
        node.space = pushed.space
        let outer = extent
        extent = .null
        scoped(.pushTransform(pushed.transform), .popTransform) { masked(node, opacity: opacity, sublayers: sublayers) }
        extent = extent.isNull ? outer : outer.union(extent.applying(pushed.transform))
    }

    private func blend(of state: GPUILayerState) -> GPUIBlend?? {
        guard let name = state.filter else { return .none }
        if let blend = state.blend { return .some(blend) }
        guard name.lowercased().contains("out") else { return .none }
        statistics.unsupported += 1
        return .some(.none)
    }

    private func covers(_ state: GPUILayerState, _ bounds: CGRect) -> Bool {
        guard !state.isHidden, state.opacity == 1, state.filter == nil, state.cornerRadius == 0, state.geometry.transformIsIdentity,
              state.frame.insetBy(dx: -0.01, dy: -0.01).contains(bounds), state.layer.mask == nil else { return false }
        if state.background & 0xFF == 0xFF { return true }
        if state.kind == .gradient, let colors = (state.shown as? CAGradientLayer)?.colors as? [CGColor], colors.count > 1 {
            return colors.allSatisfy { color($0) & 0xFF == 0xFF }
        }
        return isOpaque(state)
    }

    private func isOpaque(_ state: GPUILayerState) -> Bool {
        guard state.kind == .plain, let contents = state.contents, contents.fills, !contents.isSurface else { return false }
        return resources.contents(contents, of: state)?.opaque == true
    }

    private func flattens(_ node: GPUIMirrorNode, sublayers: [GPUILayerState]) -> GPUILayerState? {
        guard node.state.checksBlend, (1 ... 32).contains(sublayers.count), node.kind == .plain, onlyChild.isEmpty, delay == 0 else { return nil }
        for sublayer in sublayers where sublayer.isStale { sublayer.read(in: self, delay: delay) }
        guard let last = sublayers.lastIndex(where: { $0.blend != nil && !$0.isHidden }) else {
            node.state.checksBlend = false
            return nil
        }
        let blended = sublayers[...last]
        guard blended.allSatisfy({ $0.geometry.zPosition == 0 && children(of: $0).isEmpty && $0.kind != .native }),
              node.state.background & 0xFF == 0xFF || isOpaque(node.state) || blended.contains(where: { covers($0, node.bounds) }) else { return nil }
        return sublayers[last]
    }

    private func needsPush(_ node: GPUIMirrorNode) -> Bool {
        let upright = node.space.upright
        guard GPUIMirrorSpace.isAligned(upright) else { return true }
        guard abs(upright.a - upright.d) > 1e-6 * upright.a else { return false }
        return node.state.shadowOpacity > 0 || node.state.cornerRadius > 0 || node.state.borderWidth > 0
    }

    private func masked(_ node: GPUIMirrorNode, opacity: Float, sublayers: [GPUILayerState]) {
        guard node.kind != .native, let mask = mask(of: node.state) else {
            grouped(opacity) { paint(node, sublayers: sublayers) }
            return
        }
        if mask.isDirty { mask.emitted = nil }
        refresh(mask)
        guard mask.kind != .native else {
            grouped(opacity) { paint(node, sublayers: sublayers) }
            return
        }
        guard !mask.isHidden else { return }
        if let clip = hook?.clip(mask, of: node, in: self) ?? plainClip(mask, of: node) {
            var inner = node
            inner.space.clip = node.space.clip.intersection(clip.rect)
            include(clip.rect)
            guard !inner.space.clip.isEmpty else { return }
            let outer = extent
            grouped(opacity) { scoped(.pushClip(clip.rect, clip.radii), .popClip) { paint(inner, sublayers: sublayers) } }
            extent = outer
            return
        }
        let mark = items.count
        items.append(.beginMask)
        let unsupported = statistics.unsupported
        visit(mask, parent: node.state, space: node.space)
        if items.count == mark + 1 {
            items.removeLast()
            if statistics.unsupported > unsupported { grouped(opacity) { paint(node, sublayers: sublayers) } }
            return
        }
        let content = items.count
        items.append(.maskContent)
        grouped(opacity) { paint(node, sublayers: sublayers) }
        if items.count == content + 1 {
            items.removeSubrange(mark...)
            forgetReuse(from: mark)
        } else {
            items.append(.endMask)
        }
    }

    private func plainClip(_ mask: GPUILayerState, of node: GPUIMirrorNode) -> (rect: CGRect, radii: GPUIRadii)? {
        guard mask.kind == .plain, mask.contents == nil, mask.drawing == nil, mask.opacity == 1, mask.shadowOpacity == 0, mask.background & 0xFF == 0xFF,
              isLeaf(mask) else { return nil }
        let clip = GPUIMirrorNode(state: mask, space: node.space.child(mask.geometry, of: node.state.geometry).space)
        guard GPUIMirrorSpace.isAligned(clip.space.upright), !needsPush(clip) else { return nil }
        return (clip.rect, clip.radii)
    }

    private static let glassContainer: AnyClass? = NSClassFromString("NSGlassEffectContainerView")

    private func glass(_ node: GPUIMirrorNode) -> UInt32 {
        guard #available(macOS 26.0, *), let view = node.layer.delegate as? NSView else { return 0 }
        let content: NSView?
        var tint: CGColor?
        if let effect = view as? NSGlassEffectView {
            content = effect.contentView
            tint = effect.tintColor?.cgColor
        } else if let container = view as? NSGlassEffectContainerView {
            content = container.contentView
        } else {
            return 0
        }
        var path: [(CALayer, CALayer)] = []
        var child = content?.layer
        while let current = child, current !== node.layer, let parent = current.superlayer {
            path.append((parent, current))
            child = parent
        }
        if child === node.layer {
            for (parent, only) in path { onlyChild[ObjectIdentifier(parent)] = .some(only) }
        } else {
            onlyChild[ObjectIdentifier(node.layer)] = .some(nil)
        }
        return color(tint)
    }

    private func paint(_ node: GPUIMirrorNode, sublayers: [GPUILayerState]) {
        guard let cast = castShadow(of: node, sublayers: sublayers) else { return paintContent(node, sublayers: sublayers) }
        let rect = node.rect
        let reach = CGFloat(3 * cast.blur)
        let cover = outline(of: node.state, in: node.space)
        let shaded = GPUIReach.shadow(of: cover, x: cast.x, y: cast.y, reach: reach)
        include(cover.union(shaded))
        guard cover.union(shaded).intersects(node.space.clip) else {
            statistics.skipped += 1
            markClean(sublayers)
            return
        }
        var inner = node
        let shift = CGAffineTransform(translationX: rect.minX, y: rect.minY)
        inner.space.local = node.space.local.concatenating(shift.inverted())
        inner.space.surface = shift.concatenating(node.space.surface)
        let clip = node.space.clip
        if cover.width * cover.height <= 4 * clip.width * clip.height {
            inner.space.clip = Self.everywhere
        } else {
            include(.infinite)
            inner.space.clip = clip.applying(shift.inverted()).insetBy(dx: -reach - abs(CGFloat(cast.x)), dy: -reach - abs(CGFloat(cast.y)))
        }
        let native = natives.count, first = items.count, outer = extent
        scoped(.pushTransform(shift), .popTransform) {
            scoped(.beginShadow(cast), .endShadow) {
                if cast.hidesContent, let path = node.state.shadow?.path { shadowPath(path, in: inner) }
                else { paintContent(inner, sublayers: sublayers) }
            }
        }
        extent = outer
        if cast.hidesContent { return paintContent(node, sublayers: sublayers) }
        guard natives.count > native else { return }
        volatile += 1
        forgetReuse(from: first)
        let visible = clip.applying(node.space.surface)
        for index in native ..< natives.count {
            let area = natives[index].intersection(visible)
            natives[index] = area.isNull ? .zero : area
        }
    }

    private func markClean(_ states: [GPUILayerState]) {
        for state in states {
            state.isDirty = false
            markClean(state.children)
        }
    }

    private static let everywhere = CGRect(x: -1e6, y: -1e6, width: 2e6, height: 2e6)

    private func shadowPath(_ path: CGPath, in node: GPUIMirrorNode) {
        let item = GPUIItem.path(GPUIPath(resource: resources.path(path), color: 0x000000FF))
        withLocalSpace(node) { _ in items.append(item) }
    }

    private func paintContent(_ node: GPUIMirrorNode, sublayers: [GPUILayerState]) {
        let state = node.state
        let isGlass = node.kind == .material || state.isGlassContainer
        if isGlass || state.isHostedGlass { volatile += 1 }
        if node.kind == .plain, !isGlass, !state.masksToBounds, state.shadowOpacity == 0,
           state.background == 0, state.borderWidth == 0, state.contents == nil, state.drawing == nil,
           !state.checksBlend || sublayers.isEmpty {
            let first = items.count
            if !sublayers.isEmpty { children(of: node, sublayers: sublayers) }
            if items.count > first { statistics.drawn += 1 }
            return
        }
        let glassTint = isGlass ? glass(node) : 0
        let rect = node.rect
        if node.kind == .native {
            if GPUIVideoFrames.plays(node.layer) {
                volatile += 1
                animates = true
                if let video = videoFrames.frame(of: node.layer) { return paint(video, in: node) }
            }
            let area = rect.intersection(node.space.clip)
            if !area.isNull, !area.isEmpty { natives.append(area.applying(node.space.surface)) }
            return
        }
        let first = items.count
        let masks = state.masksToBounds
        let visible = rect.intersects(node.space.clip)
        let radii = visible || masks || state.shadowOpacity > 0 ? node.radii : .zero
        var quad = GPUIQuad(rect: rect, radii: radii)
        if visible, node.kind != .material || hook == nil { quad.fill = state.background }
        if !masks, state.shadowOpacity > 0 { shadow(node, into: &quad) }
        let hasBase = quad.fill != 0 || quad.shadow.color != 0
        if hasBase { items.append(.quad(quad)) }
        let base = items.count
        var walks = true
        let clips = masks && (!radii.isZero || !rect.contains(node.space.clip))
        var inner = node
        if masks {
            if !clips, rect.width > 0 { include(.infinite) }
            inner.space.clip = node.space.clip.intersection(rect)
        }
        let outer = extent
        let contents = visible || (!masks && contentsOverflow(node)) ? contents(of: node) : nil
        if node.kind.isSpecial {
            let draw = {
                switch self.hook?.paint(inner, in: self) ?? .unsupported {
                case .unsupported: self.statistics.unsupported += 1
                case .paint: break
                case .subtree: walks = false
                }
            }
            if clips { scoped(.pushClip(rect, radii), .popClip, draw) } else { draw() }
            if visible, glassTint != 0 { items.append(.quad(GPUIQuad(rect: rect, radii: radii, fill: glassTint))) }
        }
        let hasChildren = walks && !sublayers.isEmpty
        let flattened = hasChildren && visible ? flattens(node, sublayers: sublayers) : nil
        let draw = {
            if flattened != nil {
                self.items.append(.pushLayer)
                if state.background & 0xFF == 0xFF { self.items.append(.quad(GPUIQuad(rect: rect, fill: state.background))) }
            }
            if let contents { self.image(contents, in: inner, rounded: false) }
            if let drawing = state.drawing { self.draw(drawing, in: inner) }
            if hasChildren { self.children(of: inner, sublayers: sublayers, flattened: flattened) }
        }
        if clips, !inner.space.clip.isEmpty {
            if !hasChildren, state.drawing == nil, let contents, image(contents, in: inner, rounded: true) {} else {
                scoped(.pushClip(rect, radii), .popClip, draw)
            }
        } else if !masks || !inner.space.clip.isEmpty {
            draw()
        }
        if masks { extent = outer }
        if visible, state.borderWidth > 0, state.border != 0 {
            let width = Float(state.borderWidth * node.space.scale)
            if hasBase, items.count == base, quad.rect == rect {
                quad.borderWidth = width
                quad.border = state.border
                items[base - 1] = .quad(quad)
            } else {
                items.append(.quad(GPUIQuad(rect: rect, radii: radii, borderWidth: width, border: state.border)))
            }
        }
        if items.count > first { statistics.drawn += 1 }
    }

    private func shadow(_ node: GPUIMirrorNode, into quad: inout GPUIQuad) {
        guard let (box, radii) = shadowBox(of: node), let drawn = drawnShadow(of: node) else { return }
        let reach = GPUIReach.shadow(of: box, x: drawn.x, y: drawn.y, reach: 3 * CGFloat(drawn.blur))
        include(reach)
        guard reach.intersects(node.space.clip) else { return }
        if box == quad.rect, radii == quad.radii {
            quad.shadow = drawn
        } else {
            items.append(.quad(GPUIQuad(rect: box, radii: radii, shadow: drawn)))
        }
    }

    private func drawnShadow(of node: GPUIMirrorNode) -> GPUIShadow? {
        guard let shadow = node.state.shadow else { return nil }
        let tint = GPUIColor.faded(shadow.color, node.state.shadowOpacity)
        guard tint & 0xFF != 0 else { return nil }
        let scale = node.space.scale
        return GPUIShadow(x: Float(shadow.offset.width * scale), y: Float(shadow.offset.height * scale * (node.space.flipped ? 1 : -1)),
                          blur: Float(shadow.radius * scale), color: tint)
    }

    private func shadowBox(of node: GPUIMirrorNode) -> (CGRect, GPUIRadii)? {
        let state = node.state
        if let shadow = state.shadow, shadow.path != nil {
            guard let (rect, radius) = shadow.outline else { return nil }
            return (node.space.rect(rect), node.space.radii(radius, corners: CACornerMask(rawValue: 15), size: rect.size))
        }
        guard state.kind == .plain, !overflows(state), state.background & 0xFF == 0xFF || isOpaque(state) else { return nil }
        return (node.rect, node.radii)
    }

    private func castShadow(of node: GPUIMirrorNode, sublayers: [GPUILayerState]) -> GPUICastShadow? {
        let state = node.state
        guard state.shadowOpacity > 0, !state.masksToBounds, node.kind != .native, let shadow = drawnShadow(of: node), shadowBox(of: node) == nil else { return nil }
        if let path = state.shadow?.path, path.isEmpty { return nil }
        return GPUICastShadow(x: shadow.x, y: shadow.y, blur: min(512, shadow.blur), color: shadow.color, hidesContent: state.shadow?.path != nil)
    }

    private func contentsOverflow(_ node: GPUIMirrorNode) -> Bool {
        guard let area = overflow(of: node.state, in: node.bounds) else { return false }
        let target = node.space.rect(area)
        include(target)
        return target.intersects(node.space.clip)
    }

    private func overflow(of state: GPUILayerState, in bounds: CGRect) -> CGRect? {
        spill(of: state, in: bounds).area
    }

    private func spill(of state: GPUILayerState, in bounds: CGRect) -> GPUILayerSpill {
        if let known = state.spill, known.bounds == bounds {
            statistics.overflowHits += 1
            return known
        }
        statistics.overflowMisses += 1
        let measured = GPUILayerSpill(bounds: bounds, area: measureOverflow(of: state, in: bounds))
        state.spill = measured
        return measured
    }

    private func measureOverflow(of state: GPUILayerState, in bounds: CGRect) -> CGRect? {
        if let drawing = state.drawing { return Self.placed(drawing.size, drawing.gravity, in: bounds) }
        guard let contents = state.contents else { return nil }
        return area(of: contents, showing: contents.rect, in: bounds)
    }

    private func area(of contents: GPUILayerContents, showing part: CGRect, in bounds: CGRect) -> CGRect? {
        guard !contents.fills, let image = contents.image else { return nil }
        let natural = LoomContentsOverflow.naturalSize(pixelWidth: CGFloat(image.width), pixelHeight: CGFloat(image.height),
                                                       contentsRect: part, scale: contents.scale)
        guard natural.width > 0, natural.height > 0 else { return nil }
        return Self.placed(natural, contents.gravity, in: bounds)
    }

    private func draw(_ drawing: GPUILayerDrawing, in node: GPUIMirrorNode) {
        let target = node.space.rect(overflow(of: node.state, in: node.bounds) ?? Self.placed(drawing.size, drawing.gravity, in: node.bounds))
        if let text = drawing.value as? GPUIText {
            emit(text, in: target, node.space.clip)
        } else if let drawn = drawing.value as? GPUIRingDrawing {
            include(target)
            guard target.intersects(node.space.clip) else { return }
            var ring = drawn.ring
            ring.rect = target
            ring.radius *= Float(node.space.scale)
            ring.width *= Float(node.space.scale)
            items.append(.ring(ring))
        } else if let scene = drawing.value as? GPUIFlatScene {
            let clip = node.space.clip.intersection(target)
            guard !clip.isEmpty else { return include(target) }
            var inner = node
            inner.space.clip = clip
            let draw = { for part in scene.parts { self.emit(part, of: inner, at: target.origin) } }
            let scale = node.space.scale
            guard scene.needsClip || target.width < scene.size.width * scale || target.height < scene.size.height * scale else { return draw() }
            include(target)
            if clip == node.space.clip { draw() } else { scoped(.pushClip(target, .zero), .popClip, draw) }
        }
    }

    private func emit(_ text: GPUIText, in target: CGRect, _ clip: CGRect) {
        guard !text.spots.isEmpty, target.width > 0, target.height > 0 else { return }
        include(target)
        guard target.intersects(clip) else { return }
        items.append(.text(GPUITextRun(resource: resources.text(text), rect: target, size: CGSize(width: text.width, height: text.height), layered: text.layered)))
    }

    private func emit(_ part: GPUIFlatScene.Part, of node: GPUIMirrorNode, at origin: CGPoint) {
        let ratio = node.space.scale, clip = node.space.clip
        func placed(_ rect: CGRect) -> CGRect {
            CGRect(x: origin.x + rect.minX * ratio, y: origin.y + rect.minY * ratio, width: rect.width * ratio, height: rect.height * ratio)
        }
        switch part {
        case var .quad(quad):
            quad.rect = placed(quad.rect)
            include(quad.rect)
            guard quad.rect.intersects(clip) else { return }
            quad.radii = quad.radii.scaled(by: Float(ratio))
            quad.borderWidth *= Float(ratio)
            items.append(.quad(quad))
        case let .image(image, rect, source, radius, opacity):
            let target = placed(rect)
            include(target)
            guard target.intersects(clip) else { return }
            guard let shown = resources.picture(image, in: node.layer) else {
                volatile += 1
                return
            }
            items.append(.image(GPUIImage(resource: shown.resource, rect: target, radii: GPUIRadii(all: radius * Float(ratio)), source: source, opacity: opacity)))
        case let .text(text, rect):
            emit(text, in: placed(rect), clip)
        case let .group(opacity, parts):
            grouped(opacity) { for part in parts { emit(part, of: node, at: origin) } }
        }
    }

    private func contents(of node: GPUIMirrorNode) -> GPUIMirrorResources.Shown? {
        guard let contents = node.state.contents else { return nil }
        let shown = resources.contents(contents, of: node.state)
        if shown == nil || node.state.pendingImage != nil || contents.isSurface { volatile += 1 }
        return shown
    }

    @discardableResult
    private func image(_ contents: GPUIMirrorResources.Shown, in node: GPUIMirrorNode, rounded: Bool) -> Bool {
        let bounds = node.bounds
        guard let placement = node.state.contents, bounds.size.width > 0, bounds.size.height > 0,
              let part = GPUIPicturePart(placement.rect, of: contents.size, scale: placement.scale, flipped: node.space.flipped) else { return true }
        if placement.center != GPUIPicturePart.whole, placement.fills {
            guard !rounded else { return false }
            slices(contents, part, center: GPUIPicturePart.upright(placement.center, flipped: node.space.flipped), in: node)
            return true
        }
        let image = placement.image
        let matchesImage = image.map { contents.size.width == CGFloat($0.width) && contents.size.height == CGFloat($0.height) } ?? false
        let cached = !placement.fills && node.state.drawing == nil && matchesImage ? overflow(of: node.state, in: bounds) : nil
        let target = node.space.rect(placement.fills ? bounds : (cached ?? Self.placed(part.natural, placement.gravity, in: bounds)))
        return emit(contents, part.source, at: target, in: node, rounded: rounded)
    }

    static func placed(_ size: CGSize, _ gravity: LoomGravity, in bounds: CGRect) -> CGRect {
        LoomContentsOverflow.placed(size, gravity: LoomContentsGravity(rawValue: gravity.rawValue) ?? .center, in: bounds)
    }

    private func emit(_ contents: GPUIMirrorResources.Shown, _ part: CGRect, at target: CGRect, in node: GPUIMirrorNode, rounded: Bool) -> Bool {
        let rect = node.rect
        guard let cut = GPUIPictureCut(part, at: target, within: rounded ? rect : nil) else { return true }
        include(cut.limits)
        guard cut.limits.intersects(node.space.clip) else { return true }
        let radii = rounded ? node.radii : .zero
        if !radii.isZero, cut.leavesGap(in: rect) { return false }
        items.append(.image(GPUIImage(resource: contents.resource, rect: cut.limits, radii: radii, source: cut.source)))
        return true
    }

    private func paint(_ video: GPUIVideoFrame, in node: GPUIMirrorNode) {
        let rect = node.rect
        include(rect)
        guard rect.intersects(node.space.clip) else { return }
        let fresh = resources.picture(video.image, in: node.layer)
        if fresh != nil { videoFrames.drew(video.image, of: node.layer) }
        guard let shown = fresh ?? video.drawn.flatMap({ resources.picture($0, in: node.layer) }) else { return }
        let target = video.gravity == .resize ? rect : node.space.rect(Self.placed(shown.size, video.gravity, in: node.bounds))
        let whole = GPUIPicturePart.whole
        if emit(shown, whole, at: target, in: node, rounded: true) { return }
        scoped(.pushClip(rect, node.radii), .popClip) { _ = emit(shown, whole, at: target, in: node, rounded: false) }
    }

    private func slices(_ contents: GPUIMirrorResources.Shown, _ part: GPUIPicturePart, center: CGRect, in node: GPUIMirrorNode) {
        isSnapped = true
        let slices = GPUIPictureSlices(part, of: contents.size, center: center, in: node.rect,
                                       scale: CGSize(width: node.space.scale, height: abs(node.space.local.d)), device: CGFloat(scale))
        for row in 0 ..< 3 {
            for column in 0 ..< 3 {
                guard let target = slices.target(row: row, column: column), target.intersects(node.space.clip) else { continue }
                items.append(.image(GPUIImage(resource: contents.resource, rect: target, source: slices.source(row: row, column: column))))
            }
        }
    }
}

final class LoomGPUISurfaceLayer: CAMetalLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }

    override func nextDrawable() -> CAMetalDrawable? {
        let drawable = super.nextDrawable()
        if #available(macOS 10.15.4, *), let onPresent = LoomBenchDriver.onPresent { drawable?.addPresentedHandler { onPresent($0.presentedTime) } }
        return drawable
    }
}

final class LoomGPUIPlainLayer: CALayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomGPUINativeMask {
    private let layer = LoomGPUIPlainLayer()
    private var shown: [CGRect]?

    func apply(_ natives: [CGRect], to root: CALayer) {
        if layer.frame != root.bounds {
            layer.bounds = root.bounds
            layer.position = CGPoint(x: root.bounds.midX, y: root.bounds.midY)
        }
        if shown != natives {
            shown = natives
            var holes = layer.sublayers ?? []
            while holes.count > natives.count { holes.removeLast().removeFromSuperlayer() }
            while holes.count < natives.count {
                let hole = LoomGPUIPlainLayer()
                hole.backgroundColor = CGColor(gray: 0, alpha: 1)
                layer.addSublayer(hole)
                holes.append(hole)
            }
            for (hole, frame) in zip(holes, natives) { hole.frame = frame }
        }
        if root.mask !== layer { root.mask = layer }
    }

    func remove() {
        guard let superlayer = layer.superlayer, superlayer.mask === layer else { return }
        superlayer.mask = nil
    }
}

final class GPUIWindowMirror: GPUIWindowBackend {
    struct Target {
        let window: NSWindow
        let root: CALayer
        let frame: CALayer
    }

    private let surfaceLayer = GPUIWindowMirror.makeSurfaceLayer()
    private let mask = LoomGPUINativeMask()
    let mirror = GPUIMirror()
    private weak var root: CALayer?
    private var clock: LoomFrameClock?
    private(set) var handle: NSNumber?
    private var geometry: GPUIWindowGeometry?
    private var isShown = false
    private var log = GPUIFrameLog()
    var submitSeconds = 0.0
    var showsFrames: Bool { handle != nil }

    static func visibleTarget(for window: NSWindow) -> Target? {
        guard window.isVisible, !window.isMiniaturized, LoomFrameClock.assumeVisible || window.occlusionState.contains(.visible),
              let content = window.contentView, let root = content.layer else { return nil }
        if root.superlayer == nil { content.superview?.wantsLayer = true }
        guard let frame = root.superlayer else { return nil }
        return Target(window: window, root: root, frame: frame)
    }

    private static func makeSurfaceLayer() -> LoomGPUISurfaceLayer {
        let layer = LoomGPUISurfaceLayer()
        layer.isOpaque = false
        layer.anchorPoint = .zero
        layer.colorspace = LoomRasterSpace.sRGB
        return layer
    }

    func release() {
        clock = nil
        mask.remove()
        surfaceLayer.removeFromSuperlayer()
        if let handle { _ = LoomGPUIRenderer.call(["destroy", handle]) }
        handle = nil
        surfaceLayer.drawableSize = CGSize(width: 1, height: 1)
    }

    func startClock(_ tick: @escaping () -> Void) -> (() -> Void)? {
        clock?.add(maxFps: 0) { _ in tick() }
    }

    func present(_ target: Target, at driven: Double?, ticking: Bool, stop: () -> Void) -> GPUIWindowFrame {
        let root = target.root
        let changedRoot = self.root !== root
        if changedRoot {
            guard let content = target.window.contentView else { return .unavailable }
            mask.remove()
            self.root = root
            stop()
            clock = LoomFrameClock(view: content)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let status = place(target) { return status }
        guard let handle, let geometry, LoomGPUIRenderer.isReady(handle) else { return .waiting }
        let time = driven ?? (ticking && !changedRoot ? clock?.frameTarget ?? CACurrentMediaTime() : CACurrentMediaTime())
        if !isShown { mirror.encodeAgain() }
        let frame = mirror.frame(root: root, size: root.bounds.size, scale: geometry.scale, time: time)
        let changed = !isShown || !frame.isUnchanged
        if changed {
            let started = CACurrentMediaTime()
            let accepted = LoomGPUIRenderer.succeeds(["submit", handle, frame.parts])
            submitSeconds = CACurrentMediaTime() - started
            guard accepted else {
                NSLog("Loom GPUI: the renderer refused a frame of %d bytes", frame.byteCount)
                _ = LoomGPUIRenderer.call(["destroy", handle])
                self.handle = nil
                isShown = false
                mirror.reset()
                return .refused
            }
            isShown = true
        }
        if GPUIFrameLog.enabled { log.add(mirror.statistics, mirror.resources, submit: submitSeconds, bytes: frame.byteCount, surface: handle) }
        mask.apply(frame.natives, to: root)
        return .presented(changed: changed, animates: frame.animates)
    }

    private func place(_ target: Target) -> GPUIWindowFrame? {
        let root = target.root
        let frameLayer = target.frame
        let scale = target.window.backingScaleFactor
        let siblings = frameLayer.sublayers ?? []
        let index = siblings.firstIndex { $0 === root } ?? 0
        if index == 0 || siblings[index - 1] !== surfaceLayer { frameLayer.insertSublayer(surfaceLayer, below: root) }
        if surfaceLayer.frame != root.frame { surfaceLayer.frame = root.frame }
        guard let next = GPUIWindowGeometry(size: root.bounds.size, scale: scale) else { return .unavailable }
        if handle != nil, geometry == next { return nil }
        surfaceLayer.contentsScale = scale
        let arguments: [Any] = [next.width, next.height, Double(scale)]
        if let handle {
            guard LoomGPUIRenderer.succeeds(["resize", handle] + arguments) else { return .unavailable }
        } else {
            let made = LoomGPUIRenderer.call(["create", surfaceLayer] + arguments) as? NSNumber
            guard let made, made.uint64Value != 0 else {
                NSLog("Loom GPUI: no surface for a window, it stays on Core Animation")
                if let content = target.window.contentView { DispatchQueue.main.async { LoomGPUIHost.returnToPictures(content) } }
                return .failed
            }
            handle = made
        }
        geometry = next
        isShown = false
        return nil
    }
}

extension LoomGPUIHost {
    private static let afterCommit = 2_000_001
    private static var observer: CFRunLoopObserver?
    private static var closing: NSObjectProtocol?

    static func attach(_ window: NSWindow) {
        guard enabled, surfaces[ObjectIdentifier(window)]?.window !== window else { return }
        guard LoomGPUIRenderer.shared != nil else {
            if LoomGPUIOverlay.enabled, let content = window.contentView { DispatchQueue.main.async { returnToPictures(content) } }
            return
        }
        surfaces[ObjectIdentifier(window)] = LoomGPUIWindowSurface(window: window)
        guard observer == nil else { return }
        observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, afterCommit) { _, _ in pass() }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: nil) { note in
            guard let window = note.object as? NSWindow else { return }
            surfaces[ObjectIdentifier(window)]?.release()
        }
    }

    static func returnToPictures(_ content: NSView) {
        GPUIText.enabled = false
        GPUIFlatScene.enabled = false
        LoomGPUIOverlay.enabled = false
        func visit(_ view: NSView) {
            if let view = view as? LoomView {
                view.renderer.rescale(view.runtime.root)
                view.update(force: true)
            }
            view.subviews.forEach(visit)
        }
        visit(content)
    }

    static func surface(for window: NSWindow) -> LoomGPUIWindowSurface? { surfaces[ObjectIdentifier(window)] }
}

public enum LoomHeadless {
    public static let enabled = LoomGPUICaptureRuntimePlan.isHeadlessEnabled(ProcessInfo.processInfo.environment[LoomGPUICaptureRuntimePlan.headlessEnvKey])
    public static let scale: CGFloat = LoomGPUICaptureRuntimePlan.defaultScale
    public static let frame = LoomGPUICaptureRuntimePlan.defaultFrame
    private static let device = MTLCreateSystemDefaultDevice()
    private static let queue = device?.makeCommandQueue()

    public static func start() {
        guard enabled else { return }
        LoomFrameClock.assumeVisible = true
        LoomFrameClock.benchRate = LoomGPUICaptureRuntimePlan.defaultBenchRate
    }

    private static let dump = ProcessInfo.processInfo.environment[LoomGPUICaptureRuntimePlan.dumpEnvKey].map { URL(fileURLWithPath: $0) }

    public static func image(of window: NSWindow) -> CGImage? {
        guard let root = window.contentView?.layer else { return nil }
        window.displayIfNeeded()
        display(root)
        CATransaction.flush()
        let mirrored = LoomGPUIHost.surface(for: window)?.showsFrames == true ? mirrored(root) : nil
        if LoomGPUIHost.enabled, mirrored == nil { return nil }
        if mirrored != nil { record(window, root) }
        return composed(window, below: mirrored, layers: layers(root, masked: true))
    }

    private static func display(_ layer: CALayer) {
        layer.displayIfNeeded()
        layer.sublayers?.forEach(display)
    }

    private static func composed(_ window: NSWindow, below: CGImage?, layers: CGImage?) -> CGImage? {
        guard let content = window.contentView, let layers else { return nil }
        let bounds = CGRect(origin: .zero, size: content.bounds.size)
        let frame = GPUICapturePlan.compositionFrame(windowSize: window.frame.size, boundsSize: bounds.size)
        return LoomRaster.image(in: frame, scale: scale, flipped: false, space: LoomRasterSpace.sRGB) { context in
            context.setFillColor(window.backgroundColor.cgColor)
            context.fill(frame)
            if let below { context.draw(below, in: bounds) }
            context.draw(layers, in: bounds)
        }
    }

    private static func pixels(_ size: CGSize) -> (width: Int, height: Int) {
        let sized = GPUICapturePlan.pixelSize(for: size, scale: scale)
        return (sized.width, sized.height)
    }

    private static func layers(_ root: CALayer, masked: Bool) -> CGImage? {
        guard #available(macOS 10.14, *) else { return nil }
        let side = pixels(root.bounds.size)
        guard side.width > 0, side.height > 0, let device, let queue, let copy = LoomLayerCopy(root, presentation: true)?.make() else { return nil }
        guard let texture = LoomElementCapture.clearedTexture(width: side.width, height: side.height, mipmapped: false, device: device, queue: queue) else { return nil }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        copy.anchorPoint = .zero
        copy.position = .zero
        copy.transform = CATransform3DMakeScale(scale, scale, 1)
        if !masked { copy.mask = nil }
        let canvas = LoomGPUIPlainLayer()
        canvas.bounds = CGRect(x: 0, y: 0, width: side.width, height: side.height)
        canvas.anchorPoint = .zero
        canvas.addSublayer(copy)
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: LoomRasterSpace.sRGB, kCARendererMetalCommandQueue: queue])
        renderer.submitCapture(canvas, flushAfterDetach: false)
        let stagingDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side.width, height: side.height, mipmapped: false)
        stagingDescriptor.usage = .shaderRead
        stagingDescriptor.storageMode = .managed
        let rowBytes = LoomBitmap.rowBytes(side.width)
        guard let staging = device.makeTexture(descriptor: stagingDescriptor),
              let total = LoomTexturePixels.bufferSize(height: side.height, bytesPerRow: rowBytes),
              let drained = queue.makeCommandBuffer(),
              let blit = drained.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: side.width, height: side.height, depth: 1),
                  to: staging, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.synchronize(resource: staging)
        blit.endEncoding()
        drained.commit()
        drained.waitUntilCompleted()
        guard drained.status == .completed else { return nil }
        var pixels = [UInt8](repeating: 0, count: total)
        staging.getBytes(&pixels, bytesPerRow: rowBytes, from: MTLRegionMake2D(0, 0, side.width, side.height), mipmapLevel: 0)
        LoomTexturePixels.flipRowsVertically(&pixels, width: side.width, height: side.height, bytesPerRow: rowBytes)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: side.width, height: side.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                       space: LoomRasterSpace.sRGB, bitmapInfo: CGBitmapInfo(rawValue: LoomBitmap.bgra),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private static func mirrored(_ root: CALayer) -> CGImage? {
        let side = pixels(root.bounds.size)
        let mirror = GPUIMirror()
        mirror.resources.asynchronousPixels = .max
        let frame = mirror.frame(root: root, size: root.bounds.size, scale: scale, time: CACurrentMediaTime())
        guard let data = LoomGPUIRenderer.call(["render", side.width, side.height, Double(scale), frame.data]) as? Data,
              GPUICapturePlan.isValidMirrorPayload(byteCount: data.count, width: side.width, height: side.height),
              let provider = CGDataProvider(data: data as CFData) else {
            NSLog("Loom GPUI capture: the renderer refused %d bytes", frame.byteCount)
            return nil
        }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: side.width, height: side.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side.width * 4,
                       space: LoomRasterSpace.sRGB, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private static func record(_ window: NSWindow, _ root: CALayer) {
        guard let dump else { return }
        if let image = composed(window, below: nil, layers: layers(root, masked: false)) {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dump.appendingPathComponent("same.png"))
        }
        var lines: [String] = []
        describe(root, depth: 0, kinds: GPUIMirror(), into: &lines)
        try? lines.joined(separator: "\n").write(to: dump.appendingPathComponent("tree.txt"), atomically: true, encoding: .utf8)
    }

    private static func describe(_ layer: CALayer, depth: Int, kinds: GPUIMirror, into lines: inout [String]) {
        guard GPUICapturePlan.shouldDescribe(isHidden: layer.isHidden, opacity: layer.opacity, depth: depth) else { return }
        lines.append(GPUICapturePlan.formatDescriptionLine(.init(
            depth: depth,
            typeName: "\(type(of: layer))",
            ownerName: layer.delegate.map { "\(type(of: $0))" },
            frame: layer.frame,
            kind: "\(kinds.classify(layer).kind)",
            backgroundHex: layer.backgroundColor.map { kinds.color($0) },
            contentsDescription: layer.contents.map { CFCopyTypeIDDescription(CFGetTypeID($0 as AnyObject)) as String? ?? "?" },
            clips: layer.masksToBounds,
            maskTypeName: layer.mask.map { "\(type(of: $0))" },
            flipped: layer.isGeometryFlipped,
            filtersText: layer.filters?.isEmpty == false ? "\(layer.filters ?? [])" : nil,
            blendText: layer.compositingFilter.map { "\($0)" },
            cornerRadius: layer.cornerRadius,
            opacity: layer.opacity,
            zPosition: layer.zPosition,
            animationKeys: layer.animationKeys()
        )))
        for child in layer.sublayers ?? [] { describe(child, depth: depth + 1, kinds: kinds, into: &lines) }
    }
}
#endif
