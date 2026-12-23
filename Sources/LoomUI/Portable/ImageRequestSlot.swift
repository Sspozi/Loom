import Foundation

final class LoomImageRequestSlot<Image> {
    private var request: LoomImageRequest?
    private var generation = 0

    func cancel() {
        generation &+= 1
        let previous = request
        request = nil
        previous?.cancel()
    }

    func load(_ start: (@escaping (Image, Bool) -> Void) -> LoomImageRequest?, deliver: @escaping (Image, Bool) -> Void) {
        let next = generation &+ 1
        cancel()
        guard generation == next else { return }
        let pending = start { [weak self] image, animated in
            guard let self, self.generation == next else { return }
            deliver(image, animated)
        }
        if generation == next { request = pending } else { pending?.cancel() }
    }
}
