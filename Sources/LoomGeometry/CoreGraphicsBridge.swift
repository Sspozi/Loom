import Foundation

public extension LoomPoint {
    @inlinable init(_ value: CGPoint) { self.init(x: value.x, y: value.y) }
    @inlinable var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

public extension LoomSize {
    @inlinable init(_ value: CGSize) { self.init(width: value.width, height: value.height) }
    @inlinable var cgSize: CGSize { CGSize(width: width, height: height) }
}

public extension LoomRect {
    @inlinable init(_ value: CGRect) { self.init(origin: LoomPoint(value.origin), size: LoomSize(value.size)) }
    @inlinable var cgRect: CGRect { CGRect(origin: origin.cgPoint, size: size.cgSize) }
}

#if !canImport(CoreGraphics)
public typealias CGAffineTransform = LoomTransform

public extension CGPoint {
    @inlinable func applying(_ t: LoomTransform) -> CGPoint {
        LoomPoint(self).applying(t).cgPoint
    }
}

public extension CGSize {
    @inlinable func applying(_ t: LoomTransform) -> CGSize {
        LoomSize(self).applying(t).cgSize
    }
}

public extension CGRect {
    @inlinable func applying(_ t: LoomTransform) -> CGRect {
        if t.isIdentity || isNull { return self }
        return LoomRect(self).applying(t).cgRect
    }
}
#endif
