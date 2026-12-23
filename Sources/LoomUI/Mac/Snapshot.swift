import AppKit
import LoomCore
import LoomCoreAnimationCA

public extension NSView {
    func snapshotBitmap(in region: CGRect) -> NSBitmapImageRep? {
        guard let rep = bitmapImageRepForCachingDisplay(in: region) else { return nil }
        cacheDisplay(in: region, to: rep)
        return rep
    }

    func snapshot(in region: CGRect) -> NSImage? {
        guard let rep = snapshotBitmap(in: region) else { return nil }
        let image = NSImage(size: region.size)
        image.addRepresentation(rep)
        return image
    }

    func snapshotLayers() -> CGImage? {
        guard let layer else { return nil }
        let scale = backingScaleFactor
        let size = CGSize(width: (bounds.width * scale).rounded() / scale, height: (bounds.height * scale).rounded() / scale)
        return LoomRaster.image(in: CGRect(origin: .zero, size: size), scale: scale) { context in
            displayLayersForSnapshot()
            layer.render(in: context)
        }
    }

    private func displayLayersForSnapshot() {
        layer?.setNeedsDisplay()
        layer?.displayIfNeeded()
        subviews.forEach { $0.displayLayersForSnapshot() }
    }

    var backingScaleFactor: CGFloat {
        window == nil ? System.backingScale : convertToBacking(CGSize(width: 1, height: 1)).width
    }

    var background: CGColor {
        get {
            if let view = self as? LoomBackgroundColorView {
                return view.backgroundColor
            }
            return layer?.backgroundColor ?? .white
        }
        set {
            if let view = self as? LoomBackgroundColorView {
                view.backgroundColor = newValue
            } else {
                layer?.backgroundColor = newValue
            }
        }
    }
}

extension LoomView {
    @_spi(LoomTools) public func snapshotPNG(scale: CGFloat, drawsNativeControls: Bool = false) -> Data? {
        snapshotImage(scale: scale, drawsNativeControls: drawsNativeControls).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    @_spi(LoomTools) public func snapshotImage(scale: CGFloat, drawsNativeControls: Bool = false, space: CGColorSpace = LoomRasterSpace.sRGB) -> CGImage? {
        let size = bounds.size
        guard let (w, h, scale) = AutomationSnapshotPlan.viewPixels(size: size, scale: scale) else { return nil }
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(theme.color(nil, default: "background"))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        if content.isGeometryFlipped == false && isFlipped {
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        CATransaction.flush()
        if !renderer.metalGlass.isEmpty {
            renderer.drawMetalGlass(still: true)
            CATransaction.flush()
        }
        if LoomMetalGlass.enabled {
            LoomMetalLens.drawAll()
            CATransaction.flush()
        }
        belowView?.content.render(in: ctx)
        let reordered = LoomView.orderSublayersByZPosition(content)
        content.render(in: ctx)
        if !reordered.isEmpty {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (layer, sublayers) in reordered { layer.sublayers = sublayers }
            CATransaction.commit()
        }
        var raisedViews: [NSView] = []
        if let raisedView { raisedViews.append(raisedView) }
        for container in mediaContainers.values where container.superview === self {
            if let raised = container.document.raised, raised.superview === container.document { raisedViews.append(raised) }
        }
        for v in scrollRaisedViews.values {
            if let container = v.superview?.superview, container.superview === self { raisedViews.append(v) }
        }
        if drawsNativeControls { drawNativeControls(in: ctx, scale: scale) { view in !raisedViews.contains { view.isDescendant(of: $0) } } }
        if let raisedView {
            raisedView.content.render(in: ctx)
            if drawsNativeControls { drawNativeControls(in: ctx, scale: scale) { $0.isDescendant(of: raisedView) } }
        }
        for container in mediaContainers.values where container.superview === self {
            guard let raised = container.document.raised, raised.superview === container.document else { continue }
            let origin = CGPoint(x: container.frame.minX + container.document.frame.minX, y: container.frame.minY + container.document.frame.minY)
            ctx.saveGState()
            ctx.clip(to: container.frame)
            ctx.translateBy(x: origin.x, y: origin.y)
            raised.content.render(in: ctx)
            ctx.restoreGState()
            if drawsNativeControls { drawNativeControls(in: ctx, scale: scale) { $0.isDescendant(of: raised) } }
        }
        for v in scrollRaisedViews.values {
            guard let container = v.superview?.superview, container.superview === self else { continue }
            let origin = v.convert(CGPoint.zero, to: self)
            ctx.saveGState()
            ctx.clip(to: container.frame)
            ctx.translateBy(x: origin.x, y: origin.y)
            v.content.render(in: ctx)
            ctx.restoreGState()
            if drawsNativeControls { drawNativeControls(in: ctx, scale: scale) { $0.isDescendant(of: v) } }
        }
        return ctx.makeImage()
    }

    private func drawNativeControls(in ctx: CGContext, scale: CGFloat, where included: (NSView) -> Bool) {
        let flippedSpace = content.isGeometryFlipped == false && isFlipped
        var seen = Set<ObjectIdentifier>()
        let views = natives.values.map(\.view) + fields.values.map { $0 as NSView }
        for view in views where included(view) && seen.insert(ObjectIdentifier(view)).inserted {
            guard !view.isHiddenOrHasHiddenAncestor, view.alphaValue > 0, view.isDescendant(of: self), view.bounds.width > 0, view.bounds.height > 0 else { continue }
            let visible = view.visibleRect
            guard !visible.isEmpty, let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((view.bounds.width * scale).rounded(.up)),
                                                               pixelsHigh: Int((view.bounds.height * scale).rounded(.up)), bitsPerSample: 8, samplesPerPixel: 4,
                                                               hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)
            else { continue }
            rep.size = view.bounds.size
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let image = rep.cgImage else { continue }
            let frame = view.convert(view.bounds, to: self)
            let clip = view.convert(visible, to: self)
            ctx.saveGState()
            ctx.clip(to: clip)
            ctx.setAlpha(view.alphaValue)
            if flippedSpace == view.isFlipped {
                ctx.translateBy(x: frame.minX, y: frame.maxY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(image, in: CGRect(origin: .zero, size: frame.size))
            } else {
                ctx.draw(image, in: frame)
            }
            ctx.restoreGState()
        }
    }
    @_spi(LoomTools) public func automationKey(_ name: String) -> Bool {
        guard let chord = LoomKeyChord(name) else { return false }
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: chord.modifiers.rawValue), timestamp: 0,
                                          windowNumber: window?.windowNumber ?? 0, context: nil, characters: chord.characters,
                                          charactersIgnoringModifiers: chord.characters, isARepeat: false, keyCode: chord.keyCode) else { return false }
        keyDown(with: event)
        return true
    }
}
