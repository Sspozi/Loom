import Foundation
import LoomCore
import LoomCoreAnimationCA

public protocol LoomHostedPlaybackLayer: LoomHostedLayer {
    var onPlaybackEvent: ((Value) -> Void)? { get set }
}

public protocol LoomHostedHitShape: LoomHostedLayer {
    func takesPointer(at point: CGPoint) -> Bool
}

extension LoomView {
    @inline(__always) static func inHitShape(_ e: Element, _ p: CGPoint) -> Bool {
        if e.kind == .media, let shape = (e.renderObject as? LoomLayer)?.hosted as? LoomHostedHitShape {
            return shape.takesPointer(at: p)
        }
        return !e.style.roundHit || inHitCircle(e.frame.size, p)
    }
}

public protocol LoomHostedMotionLayer: LoomHostedLayer {
    func resize(to size: CGSize, curve: LoomCurve?)
    func setShown(_ shown: Bool)
}

public extension LoomHostedMotionLayer {
    func setShown(_ shown: Bool) {}
}

public typealias LoomHostedLayerFactory = (_ element: Element) -> LoomHostedLayer?
public typealias LoomHostedLayerFilter = (_ element: Element) -> Bool

final class NativePlayback {
    weak var control: LoomNativePlaybackControl?
    weak var element: Element?
    var playing = false
    var visibleSince: CFTimeInterval = 0

    init(_ control: LoomNativePlaybackControl) {
        self.control = control
    }
}

final class HostedPlaybackSlack {
    private let visible: CGRect
    private let paced: Bool
    private let generation = LoomLayer.geometryGeneration
    private weak var content: CALayer?
    private var range: LoomHostedRange?
    private var usable = true

    init(visible: CGRect, paced: Bool) {
        self.visible = visible
        self.paced = paced
    }

    func limit(_ rect: CGRect, inside: Bool, of area: CGRect, content: CALayer?, origin: CGPoint?) {
        guard usable, let content, let origin, range == nil || self.content === content else {
            usable = false
            return
        }
        self.content = content
        var limited = range ?? LoomHostedRange()
        limited.limit(rect, inside: inside, of: area, origin: origin)
        range = limited
    }

    func holds(visible: CGRect, paced: Bool, root: CALayer) -> Bool {
        guard usable, paced == self.paced, visible == self.visible, generation == LoomLayer.geometryGeneration else { return false }
        guard let range else { return true }
        guard let content, let origin = HostedPlaybackSlack.origin(of: content, in: root) else { return false }
        return range.contains(origin)
    }

    static func origin(of content: CALayer, in root: CALayer) -> CGPoint? {
        LoomHostedPlayback.scrollOrigin(zero: content.convert(CGPoint.zero, to: root), unit: content.convert(CGPoint(x: 1, y: 1), to: root))
    }
}

extension Renderer {
    func hostMedia(_ e: Element, _ l: LoomLayer) {
        let key = e.style.image
        let change = LoomHostedLayersPlan.sourceChange(from: l.hostedKey, to: key, isPlayback: l.hosted is LoomHostedPlaybackLayer)
        if change == .keepsPlayer { l.hostedKey = key }
        if change == .replaces {
            stopHosted(l)
            if let old = l.hosted?.layer, old.superlayer === l {
                if l.surface?.sampling.isEmpty == false { LoomSurfaceValues.applySampling("", to: old) }
                old.removeFromSuperlayer()
            }
            l.hosted = offersHostedLayer(e) ? hostedLayers?(e) : nil
            l.hostedKey = key
            if let h = l.hosted {
                l.insertSublayer(h.layer, at: 0)
                if let sampling = l.surface?.sampling, LoomHostedLayersPlan.shouldApplySampling(sampling) { LoomSurfaceValues.applySampling(sampling, to: h.layer) }
                h.hosted(in: mediaOwnerView?.appKitView)
                if h is LoomHostedMotionLayer { motionHosts.add(l) }
                if let player = h as? LoomHostedPlaybackLayer {
                    player.onPlaybackEvent = { [weak self, weak l] event in
                        guard let self, let element = l?.owner else { return }
                        self.onMediaPlaybackEvent?(element, event)
                    }
                }
                if h.playsMedia {
                    if h.playsInBackgroundWindow { playsInBackgroundWindow = true }
                    if let ancestorID = h.playbackVisibleAncestorID {
                        var ancestor = e.parent
                        while let candidate = ancestor, candidate.style.id != ancestorID {
                            ancestor = candidate.parent
                        }
                        l.hostedPlaybackAncestor = ancestor
                        viewportPlaybackHosts.add(l)
                    } else {
                        addPlayingHost(l)
                        unplaceHost(l)
                    }
                    inlineMediaAdded()
                }
            }
        }
        guard let h = l.hosted else {
            dataHostedLayers.remove(l)
            return
        }
        if LoomMediaSource(key)?.isData == true { dataHostedLayers.add(l) } else { dataHostedLayers.remove(l) }
        LoomLayerTransaction.begin(animated: false)
        if let motion = h as? LoomHostedMotionLayer {
            let size = l.bounds.size
            if l.hostedSize != size {
                let curve = l.hostedSize == nil || !l.animating ? nil : l.curve.flatMap { $0.duration > 0 ? $0 : nil }
                l.hostedSize = size
                motion.resize(to: size, curve: curve)
            }
        } else if h.layer.frame != l.bounds {
            h.layer.frame = l.bounds
        }
        h.update(e, size: l.bounds.size, scale: scale, space: space, theme: theme)
        LoomLayerTransaction.commit()
        if h is LoomHostedMotionLayer { showHosted(l, hostsShown) }
    }

    var hostsShown: Bool {
        if hostView is LoomView { return (hostView as? LoomView)?.showsHostedLayers ?? false }
        return layerHostShown
    }

    func updateHostedVisibility() {
        guard motionHosts.count > 0 else { return }
        let shown = hostsShown
        for l in motionHosts.allObjects { showHosted(l, shown) }
    }

    private func showHosted(_ l: LoomLayer, _ shown: Bool) {
        guard let motion = l.hosted as? LoomHostedMotionLayer, l.hostedShown != shown else { return }
        l.hostedShown = shown
        motion.setShown(shown)
    }

    func reloadHostedMedia(dataID: String) {
        LoomLayerTransaction.begin(animated: false)
        for l in dataHostedLayers.allObjects {
            guard let h = l.hosted, let e = l.owner, e.kind == .media, LoomMediaSource(e.style.image)?.dataID == dataID else { continue }
            h.update(e, size: l.bounds.size, scale: scale, space: space, theme: theme)
        }
        LoomLayerTransaction.commit()
    }

    func unhost(_ l: LoomLayer) {
        stopHosted(l)
        if let old = l.hosted?.layer, old.superlayer === l {
            if l.surface?.sampling.isEmpty == false { LoomSurfaceValues.applySampling("", to: old) }
            old.removeFromSuperlayer()
        }
        l.hosted = nil
        l.hostedKey = nil
        dataHostedLayers.remove(l)
    }

    func stopHosted(_ l: LoomLayer) {
        if let motion = l.hosted as? LoomHostedMotionLayer {
            motionHosts.remove(l)
            l.hostedSize = nil
            if l.hostedShown {
                l.hostedShown = false
                if motion.layer.superlayer === l { motion.setShown(false) }
            }
        }
        removePlayingHost(l)
        guard let h = l.hosted, h.playsMedia else { return }
        activeHosts.remove(l)
        viewportPlaybackHosts.remove(l)
        l.hostedPlaybackAncestor = nil
        if l.hostedPlaying {
            l.hostedPlaying = false
            if h.layer.superlayer === l { h.setPlayable(false) }
        }
    }

    var hostsLeaveTheirTree: Bool { !raised.isEmpty || !lowered.isEmpty || !presentations.isEmpty }

    func noteHostGeometry(_ e: Element, _ l: LoomLayer, fresh: Bool) {
        if !hostsLeaveTheirTree, e.children.isEmpty || (fresh && !e.children.contains { $0.rendered }) {
            unplaceHost(l)
        } else if hostsLeaveTheirTree || !unplaceHosts(in: e, l) {
            LoomLayer.geometryGeneration &+= 1
        }
    }

    private func unplaceHost(_ l: LoomLayer) {
        l.hostedGeneration = -1
        if activeSlack != nil || idleSlack != nil, l.playingHostIndex != nil { unplacedHosts.append(l) }
    }

    private func unplaceHosts(in e: Element, _ l: LoomLayer) -> Bool {
        var elements = [e]
        var next = 0
        while next < elements.count {
            elements.append(contentsOf: elements[next].children)
            guard elements.count <= 16 else { return false }
            next += 1
        }
        unplaceHost(l)
        for x in elements.dropFirst() {
            if let layer = x.renderObject as? LoomLayer { unplaceHost(layer) }
        }
        return true
    }

    func updateHostedPlayback(visible: CGRect?) {
        var scrollOrigins = LoomHostedScrollOrigins()
        var starts = LoomHostedStarts(dwell: visible == nil ? 0 : hostedStartDwell, budget: hostedStartBudget, clock: hostedStartClock)
        let dwell = starts.dwell
        var scansIdle = visible != nil
        if dwell > 0 {
            hostedStartScans &+= 1
            scansIdle = starts.budget > 0 && hostedStartScans % Renderer.idleHostScanInterval == 0
            if !scansIdle, activeHosts.count < playingHosts.count { heldHostedStarts = true }
        }
        let tracked = hostsLeaveTheirTree || backgroundPlayback || !Renderer.skipsStableHostedPlayback ? nil : visible
        let activeHold = tracked.map { activeSlack?.holds(visible: $0, paced: dwell > 0, root: root) ?? false } ?? false
        let idleHold = tracked.map { idleSlack?.holds(visible: $0, paced: dwell > 0, root: root) ?? false } ?? false
        var hosts = activeHold ? unplacedHosts.filter(\.hostedPlaying) : activeHosts.allObjects
        if scansIdle { hosts += (idleHold ? unplacedHosts : playingHosts).filter { !$0.hostedPlaying } }
        hostedPlaybackSkips &+= max(0, (scansIdle ? playingHosts.count : activeHosts.count) - hosts.count)
        if !activeHold { activeSlack = tracked.map { HostedPlaybackSlack(visible: $0, paced: dwell > 0) } }
        if !idleHold { idleSlack = scansIdle ? tracked.map { HostedPlaybackSlack(visible: $0, paced: dwell > 0) } : nil }
        if scansIdle || idleSlack == nil {
            unplacedHosts.removeAll(keepingCapacity: true)
        } else {
            unplacedHosts.removeAll(where: \.hostedPlaying)
        }
        for l in hosts {
            guard let h = l.hosted, h.playsMedia else {
                removePlayingHost(l)
                activeHosts.remove(l)
                continue
            }
            var playable = false
            var leaves = false
            if backgroundPlayback, !h.playsInBackgroundWindow {
                playable = false
            } else if visible != nil, let target = playbackPresentation(for: l) {
                playable = Self.attachedScrollContent(l, to: target) != nil
            } else if let visible {
                if l.hostedGeneration != LoomLayer.geometryGeneration {
                    l.hostedGeneration = LoomLayer.geometryGeneration
                    l.hostedScrollContent = nil
                    l.hostedScrollID = nil
                    if let content = Renderer.attachedScrollContent(l, to: root) {
                        if content === root {
                            l.hostedRect = l.convert(l.bounds, to: root)
                        } else {
                            l.hostedRect = l.convert(l.bounds, to: content)
                            l.hostedScrollContent = content
                            l.hostedScrollID = ObjectIdentifier(content)
                        }
                    } else {
                        l.hostedRect = raisedFrame(l, frame: l.bounds) ?? .null
                    }
                }
                var rect = l.hostedRect
                var origin: CGPoint?
                if let id = l.hostedScrollID, !rect.isNull {
                    origin = hostedScrollOrigin(l, id: id, scrollOrigins: &scrollOrigins)
                    if let origin {
                        rect = rect.offsetBy(dx: origin.x, dy: origin.y)
                    } else {
                        rect = l.hostedScrollContent?.convert(rect, to: root) ?? .null
                    }
                }
                hostedPlaybackChecks &+= 1
                let area = LoomHostedPlayback.area(visible, playing: l.hostedPlaying && dwell == 0)
                playable = !rect.isNull && rect.intersects(area)
                if !rect.isNull, l.hostedScrollID != nil {
                    let kept = LoomHostedPlayback.area(visible, playing: playable && dwell == 0)
                    (playable ? activeSlack : idleSlack)?.limit(rect, inside: playable, of: kept, content: l.hostedScrollContent, origin: origin)
                }
                if playable, dwell > 0, !l.hostedPlaying { leaves = leavesBeforeFirstFrame(rect, visible: visible) }
            }
            if !playable { l.hostedVisibleSince = 0 }
            guard playable != l.hostedPlaying else { continue }
            if playable, dwell > 0, !starts.admits(since: &l.hostedVisibleSince, leaves: leaves) {
                heldHostedStarts = true
                idleSlack = nil
                continue
            }
            l.hostedPlaying = playable
            if playable { activeHosts.add(l) } else { activeHosts.remove(l) }
            h.setPlayable(playable)
        }
    }

    private func hostedScrollOrigin(_ l: LoomLayer, id: ObjectIdentifier, scrollOrigins: inout LoomHostedScrollOrigins) -> CGPoint? {
        scrollOrigins.origin(of: id) { l.hostedScrollContent.flatMap { HostedPlaybackSlack.origin(of: $0, in: root) } }
    }

    static let idleHostScanInterval = 3

    func updateViewportHostedPlayback(visible: CGRect?) {
        guard let view = hostView as? LoomView else { return }
        for l in viewportPlaybackHosts.allObjects {
            guard let h = l.hosted else {
                viewportPlaybackHosts.remove(l)
                continue
            }
            let playable = visible.map { viewport in
                if let target = playbackPresentation(for: l) {
                    return Self.attachedScrollContent(l, to: target) != nil
                }
                guard let anchor = l.hostedPlaybackAncestor, Self.attachedScrollContent(l, to: root) != nil else { return false }
                return LoomHostedPlayback.shows(anchor, in: viewport) { view.rect(of: $0) }
            } ?? false
            if playable || l.hostedPlaying {
                l.hostedPlaying = playable
                h.setPlayable(playable)
            }
        }
    }
}
