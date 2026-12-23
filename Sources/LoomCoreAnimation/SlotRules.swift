import Foundation
import LoomGeometry

package enum LoomSlotReceiver: Equatable {
    case field
    case slot
    case next
    case nobody
}

package struct LoomSlotPointer {
    let field: Bool
    let fieldScrolls: Bool
    let presses: Bool
    let releases: Bool
    let blocksScroll: Bool

    package init(field: Bool, fieldScrolls: Bool, presses: Bool, releases: Bool, blocksScroll: Bool) {
        self.field = field
        self.fieldScrolls = fieldScrolls
        self.presses = presses
        self.releases = releases
        self.blocksScroll = blocksScroll
    }

    package var press: LoomSlotReceiver { field ? .field : presses ? .slot : .next }
    package var release: LoomSlotReceiver { field ? .field : releases ? .slot : .next }
    package var scroll: LoomSlotReceiver { blocksScroll ? .nobody : fieldScrolls ? .field : .next }
}

package struct LoomSlotHit<View: AnyObject> {
    let ignored: Bool
    let takesHits: Bool
    let passesBackground: Bool
    let accepts: ((CGPoint) -> Bool)?
    let route: ((View, CGPoint) -> View?)?

    package init(ignored: Bool, takesHits: Bool, passesBackground: Bool, accepts: ((CGPoint) -> Bool)?, route: ((View, CGPoint) -> View?)?) {
        self.ignored = ignored
        self.takesHits = takesHits
        self.passesBackground = passesBackground
        self.accepts = accepts
        self.route = route
    }

    package func target(in slot: View, at point: CGPoint, below: (CGPoint) -> View?) -> View? {
        if ignored { return nil }
        if let accepts { return accepts(point) ? slot : nil }
        guard takesHits, let target = below(point) else { return nil }
        if let route { return route(target, point) }
        return passesBackground && target === slot ? nil : target
    }
}

package enum LoomSlotMount {
    package static func kept<Surface: AnyObject>(inParent attached: Bool, _ surface: Surface?, retained: Bool) -> Surface? {
        attached && retained ? surface : nil
    }

    package static func kept<Surface: AnyObject>(_ kept: Surface?, inWindow shown: Bool, _ surface: Surface?, retained: Bool) -> Surface? {
        guard shown else { return nil }
        return retained ? surface : kept
    }
}

package struct LoomSlotMirror: Equatable {
    package static let none = LoomSlotMirror(x: 1, y: 1)

    let x: CGFloat
    let y: CGFloat

    package init(x: CGFloat, y: CGFloat) {
        self.x = x
        self.y = y
    }

    package func transform(size: CGSize, anchor: CGPoint) -> LoomTransform3D {
        guard self != .none else { return .identity }
        let centerX = size.width * (0.5 - anchor.x), centerY = size.height * (0.5 - anchor.y)
        var transform = LoomTransform3D.identity
        transform.m11 = x
        transform.m22 = y
        transform.m41 = centerX - centerX * x
        transform.m42 = centerY - centerY * y
        return transform
    }
}
