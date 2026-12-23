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
        let flippedSpace = !content.isGeometryFlipped && isFlipped
        if flippedSpace {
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
        var composition = LoomSnapshotComposition(raised: raisedView)
        for container in mediaContainers.values where container.superview === self {
            guard let raised = container.document.raised, raised.superview === container.document else { continue }
            composition.addMedia(raised, container: container.frame, document: container.document.frame)
        }
        for view in scrollRaisedViews.values {
            guard let container = view.superview?.superview, container.superview === self else { continue }
            composition.addScroll(view, origin: view.convert(CGPoint.zero, to: self), clip: container.frame)
        }
        let controls = drawsNativeControls ? natives.values.map(\.view) + fields.values.map { $0 as NSView } : []
        composition.render(controls: controls, belongsTo: { $0.isDescendant(of: $1) }, drawLayer: { view, origin, clip in
            ctx.saveGState()
            if let clip { ctx.clip(to: clip) }
            ctx.translateBy(x: origin.x, y: origin.y)
            view.content.render(in: ctx)
            ctx.restoreGState()
        }, drawControl: { view in
            drawNativeControl(view, in: ctx, scale: scale, flippedSpace: flippedSpace)
        })
        return ctx.makeImage()
    }

    private func drawNativeControl(_ view: NSView, in ctx: CGContext, scale: CGFloat, flippedSpace: Bool) {
        guard !view.isHiddenOrHasHiddenAncestor, view.isDescendant(of: self),
              let capture = LoomSnapshotCapture(bounds: view.bounds, visible: view.visibleRect.intersection(view.bounds),
                                                scale: scale, alpha: view.alphaValue,
                                                hostFlipped: isFlipped, spaceFlipped: flippedSpace, viewFlipped: view.isFlipped,
                                                convert: { view.convert($0, to: self) }),
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: capture.width, pixelsHigh: capture.height,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = capture.source.size
        view.cacheDisplay(in: capture.source, to: rep)
        guard let image = rep.cgImage else { return }
        ctx.saveGState()
        ctx.clip(to: capture.clip)
        ctx.setAlpha(capture.alpha)
        if capture.flipped {
            ctx.translateBy(x: capture.frame.minX, y: capture.frame.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(origin: .zero, size: capture.frame.size))
        } else {
            ctx.draw(image, in: capture.frame)
        }
        ctx.restoreGState()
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
