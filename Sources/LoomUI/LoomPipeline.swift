import Foundation
import LoomCore

final class LoomPipeline {
    let textSystem: TextSystem
    let layoutEngine: LayoutEngine
    let renderer: Renderer

    static let shapingQueue = DispatchQueue(label: "loom.text.shape", qos: .userInitiated)
    private static var startedTextPreparation = false

    init(document: Document, theme: LoomTheme, renderer: Renderer, trust: LoomTrust, images: LoomImageSource?, hostedLayers: LoomHostedLayerFactory?,
         hostTextRegistry: LoomHostText?, fractionalFrames: Bool, scale: CGFloat?, pagers: Bool) {
        LoomPipeline.prepareText(for: document)
        textSystem = TextSystem(theme: theme, hostTextRegistry: hostTextRegistry)
        textSystem.hostTextTrust = trust
        textSystem.images = images
        layoutEngine = LayoutEngine(measurer: textSystem)
        self.renderer = renderer
        if LoomPipelinePolicy.usesFractionalFrames(requested: fractionalFrames, document: document) {
            layoutEngine.fractionalFrames = true
            renderer.fractionalFrames = true
        }
        if let scale {
            renderer.scale = scale
            layoutEngine.scale = scale
        }
        textSystem.scale = renderer.scale
        renderer.textSystem = textSystem
        renderer.pagers = pagers
        renderer.trust = trust
        renderer.images = images
        renderer.hostedLayers = hostedLayers
        mediaDataObserver = NotificationCenter.default.addObserver(forName: LoomMediaData.didChange, object: nil, queue: nil) { [weak renderer] notification in
            guard let renderer, let id = LoomPipelineMediaNotification.changedDataID(
                hasHostedLayers: renderer.hostedLayers != nil, userInfoValue: notification.userInfo?[LoomMediaData.changedIDKey]) else { return }
            renderer.reloadHostedMedia(dataID: id)
        }
    }

    private var mediaDataObserver: NSObjectProtocol?

    deinit {
        if let mediaDataObserver { NotificationCenter.default.removeObserver(mediaDataObserver) }
    }

    static func prepareText(for document: Document) {
        guard let emphasized = LoomPipelinePolicy.textPreparationPlan(alreadyStarted: startedTextPreparation, document: document) else { return }
        startedTextPreparation = true
        shapingQueue.async { TextSystem.prepareGlyphDrawing(emphasized: emphasized) }
    }

    var scale: CGFloat { renderer.scale }

    @discardableResult
    func setScale(_ scale: CGFloat, root: Element) -> Bool {
        guard LoomPipelinePolicy.shouldUpdateScale(current: renderer.scale, next: scale) else { return false }
        renderer.scale = scale
        layoutEngine.scale = scale
        textSystem.scale = scale
        root.invalidateSubtreeLayout()
        renderer.rescale(root)
        return true
    }

    func recolor(_ theme: LoomTheme, root: Element) -> LoomRecolorResult {
        textSystem.theme = theme
        renderer.theme = theme
        var result = renderer.recolor()
        result.reshaped += adoptUndrawnText(root, identity: theme.identity)
        return result
    }

    private func adoptUndrawnText(_ root: Element, identity: Int) -> Int {
        var reshaped = 0
        root.forEachDescendant { e in
            guard let b = e.textLayout as? TextBox, LoomPipelinePolicy.shouldInvalidateThemedText(
                themed: b.themed, hasHost: b.key.host != nil, boxPaletteIdentity: b.paletteIdentity, targetIdentity: identity), !textSystem.adopt(b) else { return }
            e.invalidateLayout()
            e.dirty.insert(.layout)
            reshaped += 1
        }
        return reshaped
    }

    func retheme(_ next: LoomTheme, runtime: LoomRuntime, keepsLayout: Bool, beforeRenderer: () -> Void = {}) {
        textSystem.theme = next
        textSystem.reset()
        beforeRenderer()
        let plan = LoomPipelinePolicy.rethemePlan(currentImageScale: renderer.theme.imageScale, nextImageScale: next.imageScale, keepsLayout: keepsLayout)
        renderer.theme = next
        if plan.rescale {
            renderer.rescale(runtime.root)
        } else {
            renderer.detach(runtime.root)
        }
        if plan.touchSubtree { LoomPipeline.touchSubtree(runtime.root) }
        if plan.invalidateAllLayout { runtime.invalidateAllLayout() }
        LoomPipeline.invalidateThemedText(runtime.root, identity: next.identity)
    }

    static func touchSubtree(_ e: Element) {
        e.forEachDescendant { $0.touched = true }
        e.touched = true
    }

    static func invalidateThemedText(_ root: Element, identity: Int) {
        root.forEachDescendant { e in
            guard let b = e.textLayout as? TextBox, LoomPipelinePolicy.shouldInvalidateThemedText(
                themed: b.themed, hasHost: b.key.host != nil, boxPaletteIdentity: b.paletteIdentity, targetIdentity: identity) else { return }
            e.invalidateLayout()
            e.dirty.insert(.layout)
        }
    }
}

extension LoomThemeChange {
    init(from old: LoomTheme, to next: LoomTheme) {
        self.init(sameFonts: next.sameFonts(old), sameFontFamily: next.nativeFonts == old.nativeFonts && next.fontFamily == old.fontFamily,
                  sameImageScale: next.imageScale == old.imageScale, sameSegments: next.compactSegmentStyle == old.compactSegmentStyle,
                  sameFilter: next.colorFilter == old.colorFilter)
    }
}
