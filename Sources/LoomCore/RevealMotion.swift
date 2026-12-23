public enum LoomRevealMotion {
    public static let key = "reveal"
    public static let duration: Double = LoomSlideMotion.stripDuration
    public static let far = LoomTiming.bezier(0.5, 1.0 + 0.4 / 3.0, 1.0, 1.0)
    public static let flashName = "loom.reveal.flash"
    public static let flashOpacity: Double = 0.5
}
