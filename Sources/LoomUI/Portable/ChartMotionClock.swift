import LoomCore

final class ChartMotionClock {
    private var stop: (() -> Void)?
    private var last = 0.0

    deinit { stop?() }

    var isRunning: Bool { stop != nil }

    func start(on driver: LoomFrameDriver?, now: @escaping () -> Double, step: @escaping (Double) -> Void) -> Bool {
        guard stop == nil else { return true }
        guard let driver else { return false }
        last = now()
        stop = driver.loomFrames(maxFps: 0) { _ in step(now()) }
        return true
    }

    func elapsed(at now: Double) -> Double {
        defer { last = now }
        return now - last
    }

    func halt() {
        stop?()
        stop = nil
    }
}
