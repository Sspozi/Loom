struct LoomThemeRequest<Theme> {
    let theme: Theme
    let force: Bool
    let rebuilds: Bool

    init(_ theme: Theme, force: Bool = false, rebuilds: Bool = false) {
        self.theme = theme
        self.force = force
        self.rebuilds = rebuilds
    }

    func replaced(by next: LoomThemeRequest) -> LoomThemeRequest {
        LoomThemeRequest(next.theme, force: force || next.force, rebuilds: rebuilds || next.rebuilds)
    }
}

enum LoomThemeMoment: Equatable {
    case now
    case afterAppearance
    case nextTurn

    init(force: Bool, defersHidden: Bool, replacingAppearance: @autoclosure () -> Bool, offScreen: @autoclosure () -> Bool) {
        if !force, replacingAppearance() {
            self = .afterAppearance
        } else if !force || defersHidden, offScreen() {
            self = .nextTurn
        } else {
            self = .now
        }
    }
}

struct LoomThemeSchedule<Theme> {
    enum Step {
        case none
        case apply(LoomThemeRequest<Theme>)
        case waitForAppearance
        case waitForTurn
    }

    private(set) var waiting: LoomThemeRequest<Theme>?
    private var awaitsTurn = false

    mutating func add(_ request: LoomThemeRequest<Theme>, at moment: LoomThemeMoment) -> Step {
        let next = waiting?.replaced(by: request) ?? request
        switch moment {
        case .now:
            waiting = nil
            return .apply(next)
        case .afterAppearance:
            let awaitsAppearance = waiting != nil && !awaitsTurn
            waiting = next
            return awaitsAppearance ? .none : .waitForAppearance
        case .nextTurn:
            waiting = next
            guard !awaitsTurn else { return .none }
            awaitsTurn = true
            return .waitForTurn
        }
    }

    mutating func beginTurn() {
        awaitsTurn = false
    }

    mutating func take() -> LoomThemeRequest<Theme>? {
        defer { waiting = nil }
        return waiting
    }
}

struct LoomPresentationUpdate<Theme> {
    private(set) var request: LoomThemeRequest<Theme>?
    private(set) var renders = false
    private(set) var force = false

    mutating func add(_ theme: Theme, rebuilds: Bool) {
        let next = LoomThemeRequest(theme, force: true, rebuilds: rebuilds)
        request = request?.replaced(by: next) ?? next
    }

    mutating func render(force: Bool) {
        renders = true
        if force { self.force = true }
    }

    func needsRender(waiting: LoomThemeRequest<Theme>?, themeRendered: Bool) -> Bool {
        renders && waiting?.force != true && !themeRendered
    }
}
