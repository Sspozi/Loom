import Dispatch
import Foundation
import LoomCore

public final class LoomThemeImages {
    private static let queue = DispatchQueue(label: "loom.themeImages", qos: .userInitiated)

    private let provider: (String) -> LoomPixelImage?
    private let providerLock = NSLock()
    private let stateLock = NSLock()
    private var landed: [String: LoomPixelImage?] = [:]
    private var inFlight: [String: Bool] = [:]
    private var requested: Set<String> = []
    private let visibleGate = NSCondition()
    private var visibleWaiters = 0

    public init(_ provider: @escaping (String) -> LoomPixelImage?) {
        self.provider = provider
    }

    public func image(_ name: String) -> LoomPixelImage? {
        stateLock.lock()
        if let hit = landed[name] {
            stateLock.unlock()
            return hit
        }
        let started = inFlight[name]
        if started == false {
            inFlight[name] = nil
        }
        stateLock.unlock()
        switch started {
        case false?:
            lockProviderForVisible()
            return generateLocked(name, lands: true)
        case true?:
            lockProviderForVisible()
            stateLock.lock()
            let hit = landed[name]
            stateLock.unlock()
            if let hit {
                providerLock.unlock()
                return hit
            }
            return generateLocked(name, lands: true)
        case nil:
            lockProviderForVisible()
            return generateLocked(name, lands: false)
        }
    }

    public func prefetch(_ names: [String]) {
        guard !names.isEmpty else { return }
        var claimed: [String] = []
        stateLock.lock()
        for name in names where requested.insert(name).inserted {
            if claimed.isEmpty { landed.removeAll() }
            inFlight[name] = false
            claimed.append(name)
        }
        stateLock.unlock()
        for name in claimed {
            LoomThemeImages.queue.async { [weak self] in self?.land(name) }
        }
    }

    var landedCount: Int {
        stateLock.lock()
        defer { stateLock.unlock() }
        return landed.count
    }

    private func land(_ name: String) {
        visibleGate.lock()
        while visibleWaiters > 0 { visibleGate.wait() }
        visibleGate.unlock()
        stateLock.lock()
        guard inFlight[name] == false else {
            stateLock.unlock()
            return
        }
        inFlight[name] = true
        stateLock.unlock()
        providerLock.lock()
        stateLock.lock()
        let done = landed[name] != nil
        stateLock.unlock()
        if done {
            providerLock.unlock()
            return
        }
        _ = generateLocked(name, lands: true)
    }

    func waitForVisibleWaiter(timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        visibleGate.lock()
        defer { visibleGate.unlock() }
        while visibleWaiters == 0 {
            if !visibleGate.wait(until: deadline) { return false }
        }
        return true
    }

    private func lockProviderForVisible() {
        visibleGate.lock()
        visibleWaiters += 1
        visibleGate.broadcast()
        visibleGate.unlock()
        providerLock.lock()
        visibleGate.lock()
        visibleWaiters -= 1
        if visibleWaiters == 0 { visibleGate.broadcast() }
        visibleGate.unlock()
    }

    private func generateLocked(_ name: String, lands: Bool) -> LoomPixelImage? {
        let image = provider(name)
        if lands {
            stateLock.lock()
            inFlight[name] = nil
            landed[name] = .some(image)
            stateLock.unlock()
        }
        providerLock.unlock()
        return image
    }

    public static func names(in document: Document) -> [String] { document.constantImageNames }
}
