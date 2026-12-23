import Foundation
import PlatformServices

final class HostMemoryPressure: PlatformMemoryPressure {
    private final class Listener: PlatformObservation {
        private let lock = NSLock()
        private var handler: ((PlatformMemoryPressureLevel) -> Void)?
        private var source: PlatformObservation?

        init(_ handler: @escaping (PlatformMemoryPressureLevel) -> Void) { self.handler = handler }

        func follow(_ source: PlatformObservation) { lock.withLock { self.source = source } }

        func receive(_ level: PlatformMemoryPressureLevel) { lock.withLock { handler }?(level) }

        func cancel() {
            let source = lock.withLock {
                defer { (self.source, handler) = (nil, nil) }
                return self.source
            }
            source?.cancel()
        }
    }

    private static let mainQueue = DispatchSpecificKey<Bool>()

    private let source: PlatformMemoryPressure
    private let queue = DispatchQueue(label: "loom.memory-pressure", qos: .utility)

    init(_ source: PlatformMemoryPressure) {
        self.source = source
        DispatchQueue.main.setSpecific(key: Self.mainQueue, value: true)
    }

    func observe(on queue: DispatchQueue, _ handler: @escaping (PlatformMemoryPressureLevel) -> Void) -> PlatformObservation {
        guard queue.getSpecific(key: Self.mainQueue) == true else { return source.observe(on: queue, handler) }
        let listener = Listener(handler)
        listener.follow(source.observe(on: self.queue) { [weak listener] level in
            HostMainQueue.async { listener?.receive(level) }
        })
        return listener
    }
}
