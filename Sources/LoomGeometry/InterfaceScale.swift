import Foundation

public struct LoomInterfaceScale: Equatable {
    public let factor: CGFloat
    public let backing: CGFloat
    public var density: CGFloat { backing * factor }
    public var pixel: CGFloat { 1 / density }

    public init(percent: Int, backing: CGFloat, display: CGSize = .zero) {
        let automatic = min(display.width / 1440, display.height / 900)
        let choice = percent == 0 ? ([2, 1.75, 1.5, 1.25, 1.1].first { automatic >= $0 } ?? 1) : CGFloat(percent) / 100
        factor = min(2, max(0.5, choice))
        self.backing = backing.isFinite && backing > 0 ? backing : 1
    }

    package init(factor: CGFloat, density: CGFloat) {
        self.factor = factor
        backing = density / factor
    }

    package func stroke(_ width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        if width <= 1 / backing { return pixel }
        return factor == 1 ? width : (width * density).rounded() / density
    }

    package func divider(_ frame: CGRect, slot: CGSize, vertical: Bool) -> CGRect {
        var ink = frame
        if vertical {
            if slot.width > 0 && slot.width <= 1 / backing { ink.size.width = pixel }
        } else if slot.height > 0 && slot.height <= 1 / backing {
            ink.size.height = pixel
        }
        return ink
    }

    public func viewport(_ size: CGSize) -> CGSize {
        CGSize(width: size.width / factor, height: size.height / factor)
    }

    public func points(_ length: CGFloat) -> CGFloat {
        (length * density).rounded() / backing
    }
}

public func floorToScreenPixels(_ scaleFactor: CGFloat, _ value: CGFloat) -> CGFloat {
    floor(value * scaleFactor) / scaleFactor
}
