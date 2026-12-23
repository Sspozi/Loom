import Foundation
import LoomCore

public enum LoomCaches {
    private static var pressure: DispatchSourceMemoryPressure?

    public static var textBytes: Int { TextRasterizer.shared.cacheBytes }
    public static var imageBytes: Int {
        ImageLayer.cache.bytes + LoomDrawnBox.cache.bytes + FlatImageKey.cache.bytes + LoomImagePipeline.cachedBytes
            + RadialRaster.cache.bytes + BarLayer.knobs.bytes + LoomStoryRingImage.cache.bytes + ChartTextCache.labels.bytes
            + WaveformLayer.Bars.masks.bytes
    }
    public static var vectorBytes: Int { LoomVectorRender.cache.bytes + LoomIconRaster.shared.statistics.bytes }

    public static func purge() {
        TextRasterizer.shared.purge()
        LoomSharedTextBoxes.shared.removeAll()
        LoomGlyphInk.shared.purge()
        ImageLayer.cache.removeAll()
        LoomDrawnBox.cache.removeAll()
        FlatImageKey.cache.removeAll()
        LoomImagePipeline.purge()
        LoomVectorRender.cache.removeAll()
        LoomIconRaster.shared.removeAll()
        RadialRaster.cache.removeAll()
        BarLayer.knobs.removeAll()
        LoomStoryRingImage.cache.removeAll()
        ChartTextCache.clear()
        WaveformLayer.Bars.masks.removeAll()
        SpinnerLayer.purgeFrames()
        LoomWallpaperGradient.purgeImages()
        FireTimerPainter.masks.removeAll()
        LoomShaderSurfacePool.shared.removeAll()
        LoomDocumentCache.purge()
        LoomUserPrelude.purgeRetained()
    }

    private static let relief = LoomAllocatorRelief(
        schedule: { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) },
        release: { DispatchQueue.global(qos: .utility).async { _ = malloc_zone_pressure_relief(nil, 0) } }
    )

    public static func relieveAllocatorSoon(after delay: Double = 2) {
        relief.request(after: delay)
    }

    static func watchMemoryPressure() {
        guard pressure == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { purge() }
        source.resume()
        pressure = source
    }
}
