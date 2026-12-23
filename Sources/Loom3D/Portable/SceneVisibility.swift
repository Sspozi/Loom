import LoomCore

final class SceneWindowWatch {
    private weak var window: LoomHostWindow?
    private var stop: (() -> Void)?

    deinit { stop?() }

    func follow(_ next: LoomHostWindow?, observe: (LoomHostWindow) -> () -> Void) {
        guard next !== window || (next == nil && stop != nil) else { return }
        stop?()
        stop = nil
        window = next
        if let next { stop = observe(next) }
    }
}
