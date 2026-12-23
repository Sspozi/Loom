import LoomCore
@_exported import enum LoomCore.ScrollDirection
@_exported import struct LoomCore.ScrollPosition
@_exported import enum LoomCore.TableSavingSide
@_exported import struct LoomCore.TableScrollFocus
@_exported import class LoomCore.TableScrollListener
@_exported import enum LoomCore.TableScrollState

extension LoomView {
    func mediaContainer(for e: Element, placed: inout Set<ObjectIdentifier>) -> (view: LoomMediaScrollContainer, content: CALayer)? {
        guard let (x, s) = LoomMediaScrollPolicy.container(for: e, mediaFollowsScroll: mediaFollowsScroll, hostedViewsFollowScroll: hostedViewsFollowScroll, layer: {
            ($0.renderObject as? ScrollLayer).map { ($0, $0.horizontal, $0.superlayer != nil) }
        }) else { return nil }
        let id = ObjectIdentifier(x)
        if let settled = mediaContainers.settled(id, in: placed) { return (settled, s.content) }
        let container = mediaContainer(scroll: x, layer: s)
        if placed.insert(id).inserted {
            container.place(frame: mediaContainerFrame(x), content: s.content)
            applyContainerScale(container, scroll: x)
            clipMediaContainer(container, scroll: s)
        }
        return (container, s.content)
    }
}

extension LoomView {
    func clipMediaContainer(_ container: LoomMediaScrollContainer, scroll: CALayer) {
        guard let containerLayer = container.layer else { return }
        let space = containerLayer.superlayer == nil ? scroll : containerLayer
        container.clip(to: LoomMediaScrollGeometry(above: scroll, upTo: renderer.root.superlayer, parent: { $0.superlayer }, clips: { layer in
            layer.masksToBounds ? layer.convert(layer.bounds, to: space) : nil
        }))
    }

    func mediaContainer(scroll x: Element, layer s: ScrollLayer) -> LoomMediaScrollContainer {
        let (container, isNew) = mediaContainers.open(ObjectIdentifier(x)) { LoomMediaScrollContainer(frame: .zero) }
        if isNew {
            addSubview(container)
            installMediaScrollOverlay(in: container)
        }
        if s.mirrorDocument !== container.document { s.mirrorDocument = container.document }
        return container
    }

    func scrollRaisedLayerHost(_ x: Element) -> CALayer? {
        guard let s = x.renderObject as? ScrollLayer, LoomMediaScrollContainerPolicy.allowsRaisedHost(
            isVerticalScroll: x.kind == .scroll && !s.horizontal, attached: s.superlayer != nil,
            mediaFollowsScroll: mediaFollowsScroll, hostedViewsFollowScroll: hostedViewsFollowScroll
        ) else { return nil }
        let container = mediaContainer(scroll: x, layer: s)
        container.place(frame: mediaContainerFrame(x), content: s.content)
        applyContainerScale(container, scroll: x)
        return container.document.raisedLayer(owner: self, scroll: x)
    }

    func syncScrollRaised(animation: Double) {
        renderer.syncScrollRaised(animation: animation)
        for container in mediaContainers.values {
            guard let raised = container.document.raised else { continue }
            LoomMediaScrollContainerPolicy.syncRaised(
                scroll: raised.scroll, liveScrolls: renderer.scrollRaised.values.lazy.map(\.scroll),
                attachedLayer: { scroll -> ScrollLayer? in
                    guard let layer = scroll.renderObject as? ScrollLayer, layer.superlayer != nil else { return nil }
                    return layer
                },
                place: { scroll, layer in
                    container.place(frame: mediaContainerFrame(scroll), content: layer.content)
                    applyContainerScale(container, scroll: scroll)
                },
                prune: { container.document.pruneRaised(live: $0) }
            )
        }
    }

    func installMediaScrollOverlay(in container: LoomMediaScrollContainer? = nil) {
        guard let overlay = mediaScrollOverlay, let container = mediaContainers.overlayHost(opened: container) else { return }
        container.document.overlay = overlay
        if overlay.superview !== container.document {
            container.document.addSubview(overlay)
        }
    }
}
