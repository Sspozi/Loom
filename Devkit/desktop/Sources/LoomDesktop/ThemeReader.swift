import LoomCore

extension Screen: LoomThemeReader {
    var loomThemeKey: Value { .int(type.palette.identity) }

    var loomBackingScale: Value { .double(scale) }

    func loomColorComponents(_ color: Value) -> Value {
        LoomThemeComponents.value(of: color) { ref in type.palette.ink(ref).map { [$0.r, $0.g, $0.b, $0.a] } }
    }

    func loomObserveTheme(_ changed: @escaping () -> Void) -> () -> Void { themeListeners.add(changed) }
}
