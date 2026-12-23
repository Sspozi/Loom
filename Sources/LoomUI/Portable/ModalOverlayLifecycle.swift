enum ModalOverlayLifecycle<Observation> {
    enum Event {
        case resize, move, close
    }

    case hosted(removeCloseObserver: () -> Void)
    case owned([Observation])

    static func startOwned<Window>(
        main: Window,
        source: Window,
        updateFrame: @escaping @Sendable () -> Void,
        attach: () -> Void,
        dismiss: @escaping @Sendable () -> Void,
        observe: (Event, Window, @escaping @Sendable () -> Void) -> Observation
    ) -> Self {
        updateFrame()
        attach()
        return .owned([
            observe(.resize, main, updateFrame),
            observe(.move, main, updateFrame),
            observe(.close, main, dismiss),
            observe(.close, source, dismiss)
        ])
    }

    func finish<Window>(
        isKey: () -> Bool,
        detach: () -> Void,
        hide: () -> Void,
        removeObserver: (Observation) -> Void,
        source: () -> Window?,
        isVisible: (Window) -> Bool,
        makeKey: (Window) -> Void
    ) {
        switch self {
        case let .hosted(removeCloseObserver):
            removeCloseObserver()
        case let .owned(observers):
            let wasKey = isKey()
            detach()
            hide()
            observers.forEach(removeObserver)
            if wasKey, let source = source(), isVisible(source) { makeKey(source) }
        }
    }
}
