import LoomCore

public struct LoomQuoteColors: Equatable, Hashable {
    public let main: LoomColor
    public let secondary: LoomColor?
    public let tertiary: LoomColor?

    public init(main: LoomColor, secondary: LoomColor? = nil, tertiary: LoomColor? = nil) {
        self.main = main
        self.secondary = secondary
        self.tertiary = tertiary
    }
}
