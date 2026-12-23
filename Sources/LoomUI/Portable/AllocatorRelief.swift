final class LoomAllocatorRelief {
    private var requests = 0
    private let schedule: (Double, @escaping () -> Void) -> Void
    private let release: () -> Void

    init(schedule: @escaping (Double, @escaping () -> Void) -> Void, release: @escaping () -> Void) {
        self.schedule = schedule
        self.release = release
    }

    func request(after delay: Double) {
        requests += 1
        let ticket = requests
        schedule(delay) { [weak self] in
            guard let self, ticket == self.requests else { return }
            self.release()
        }
    }
}
