struct LoomThemeChange: Equatable {
    enum Step: Equatable {
        case recolor
        case redraw
        case rebuild(keepsLayout: Bool)
    }

    let sameFonts: Bool
    let sameFontFamily: Bool
    let sameImageScale: Bool
    let sameSegments: Bool
    let sameFilter: Bool

    static func skips(force: Bool, resizesImages: Bool, sameWallpaper: @autoclosure () -> Bool, readsThemeWallpaper: Bool, providesWallpaper: @autoclosure () -> Bool,
                      sameLook: @autoclosure () -> Bool, hasScreenWallpaper: @autoclosure () -> Bool) -> Bool {
        guard !force, !resizesImages, sameWallpaper() else { return false }
        if readsThemeWallpaper, providesWallpaper() { return false }
        return sameLook() && !hasScreenWallpaper()
    }

    func step(sameIdentity: Bool, force: Bool = false, rebuilds: Bool = false) -> Step {
        if sameFonts, sameImageScale, sameSegments, sameFilter {
            if !force { return .recolor }
            if !rebuilds, !sameIdentity { return .redraw }
        }
        return .rebuild(keepsLayout: sameFontFamily && sameSegments)
    }
}
