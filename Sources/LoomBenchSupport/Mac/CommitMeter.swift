#if (DEBUG || LOOM_BENCH) && os(macOS)
import AppKit

public final class CommitMeter {
    public static let shared = CommitMeter()
    public fileprivate(set) var commits = 0
    public fileprivate(set) var seconds = 0.0
    fileprivate var depth = 0
    private var observer: CFRunLoopObserver?
    private var installed = false
    public var probes = false

    public func install() {
        guard !installed else { return }
        installed = true
        exchange(#selector(CATransaction.begin), #selector(CATransaction.meteredBegin))
        exchange(#selector(CATransaction.commit), #selector(CATransaction.meteredCommit))
        let activities = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue
        observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, 1_999_999) { [weak self] _, _ in self?.countImplicit() }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private func exchange(_ original: Selector, _ metered: Selector) {
        guard let a = class_getClassMethod(CATransaction.self, original), let b = class_getClassMethod(CATransaction.self, metered) else { return }
        method_exchangeImplementations(a, b)
    }

    public func countImplicit() {
        guard probes, depth == 0 else { return }
        CATransaction.meteredBegin()
        let probe = CommitProbe()
        CATransaction.meteredCommit()
        if !probe.committed { commits += 1 }
    }
}

struct CommitProbe {
    private let layer = CALayer()

    init() {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.duration = 1
        layer.add(animation, forKey: "probe")
    }

    var committed: Bool { (layer.animation(forKey: "probe")?.beginTime ?? 1) != 0 }
}

extension CATransaction {
    @objc dynamic class func meteredBegin() {
        if Thread.isMainThread { CommitMeter.shared.depth += 1 }
        meteredBegin()
    }

    @objc dynamic class func meteredCommit() {
        guard Thread.isMainThread else { return meteredCommit() }
        let meter = CommitMeter.shared
        guard meter.depth == 1 else {
            meteredCommit()
            meter.depth = max(0, meter.depth - 1)
            return
        }
        let probe = meter.probes ? CommitProbe() : nil
        let start = CACurrentMediaTime()
        meteredCommit()
        let elapsed = CACurrentMediaTime() - start
        meter.depth = 0
        meter.seconds += elapsed
        if let probe, probe.committed { meter.commits += 1 }
    }
}
#endif
