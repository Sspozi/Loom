final class SceneOffscreenRelease<Resources: AnyObject> {
    private final class Pending {
        weak var resources: Resources?
        var cancel: (() -> Void)?

        init(_ resources: Resources) { self.resources = resources }
    }

    private var pending: Pending?

    deinit { cancel() }

    func cancel() {
        let old = pending
        pending = nil
        old?.cancel?()
    }

    func update(visible: Bool, resources: Resources?, schedule: (@escaping () -> Void) -> () -> Void, release: @escaping (Resources) -> Void) {
        guard !visible, let resources else { cancel(); return }
        guard pending?.resources !== resources else { return }
        cancel()
        let ticket = Pending(resources)
        pending = ticket
        ticket.cancel = schedule { [weak self, weak ticket] in
            guard let self, let ticket, self.pending === ticket else { return }
            self.pending = nil
            if let resources = ticket.resources { release(resources) }
        }
    }
}
