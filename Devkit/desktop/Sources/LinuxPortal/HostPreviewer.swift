import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices

final class HostPreviewer: LinuxPreviewerBus {
    private static let lock = NSLock()
    private static var connected: HostPreviewer?

    private let calls = DispatchQueue(label: "loom.previewer")
    private let lock = NSLock()
    private var handlers: [UInt64: (Bool) -> Void] = [:]
    private var lastID: UInt64 = 0

    static func connect() -> HostPreviewer? {
        lock.withLock {
            if let connected { return connected }
            guard loom_previewer_connect({ isVisible in HostPreviewer.lock.withLock { HostPreviewer.connected }?.changed(isVisible) }) else { return nil }
            connected = HostPreviewer()
            return connected
        }
    }

    func showPreview(uri: String, reply: @escaping (Bool) -> Void) {
        calls.async { reply(loom_previewer_show(uri)) }
    }

    func observePreviewer(_ isVisible: @escaping (Bool) -> Void) -> PlatformObservation {
        let id = lock.withLock {
            lastID += 1
            handlers[lastID] = isVisible
            return lastID
        }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.handlers[id] = nil } }
    }

    private func changed(_ isVisible: Bool) {
        lock.withLock { Array(handlers.values) }.forEach { $0(isVisible) }
    }
}
