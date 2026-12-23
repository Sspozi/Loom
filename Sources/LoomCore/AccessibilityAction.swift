package struct LoomAccessibilityAction {
    package let name: String
    package let handler: () -> Bool

    package init(name: String, handler: @escaping () -> Bool) {
        self.name = name
        self.handler = handler
    }
}
