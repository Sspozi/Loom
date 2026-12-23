import Foundation
import LoomGeometry

public enum LoomGlassWaveRuntimePlan {
    public static let sourceName = "loom.glassWave.displacement"
    public static let colorDuration = 0.3

    static func step(_ seconds: Double) -> Double {
        seconds > 0 ? min(0.05, seconds) : 1 / 60
    }

    public static func shouldFadePalette(hadPalette: Bool, visible: Bool, reducesMotion: @autoclosure () -> Bool, hasDriver: Bool, hadShown: Bool) -> Bool {
        hadPalette && visible && !reducesMotion() && hasDriver && hadShown
    }

    public static func shouldAnimateWave(isFlat: Bool, reducesMotion: @autoclosure () -> Bool, discSettled: Bool?, specAnimated: Bool, appActive: @autoclosure () -> Bool) -> Bool {
        guard !isFlat, !reducesMotion() else { return false }
        return discSettled.map { !$0 } ?? (specAnimated && appActive())
    }
}
