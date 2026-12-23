#if LOOM_PORTABLE
import LoomCore
import LoomCoreAnimation

typealias LoomLayerTransaction = LoomLayerTransactions<LoomImmediateTransaction>

enum LoomPlatformScreens {
    static var current: LoomFrameScreen?

    static func observe(_ changed: @escaping () -> Void) -> () -> Void { {} }
}
#endif
