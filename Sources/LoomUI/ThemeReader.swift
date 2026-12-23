import LoomCore

extension LoomView: LoomThemeReader {
    public var loomThemeKey: Value { .int(theme.identity) }

    public var loomBackingScale: Value { .double(Double(renderer.scale)) }

    public func loomColorComponents(_ color: Value) -> Value {
        LoomThemeComponents.value(of: color) { ref in theme.colorOrNil(ref).flatMap { LoomTheme.srgbComponents($0) } }
    }

    public func loomObserveTheme(_ changed: @escaping () -> Void) -> () -> Void {
        themeListeners.add(changed)
    }

    package func notifyThemeListeners() {
        themeListeners.notify()
    }
}
