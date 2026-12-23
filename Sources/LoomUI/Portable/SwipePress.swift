import Foundation

protocol LoomSwipePressHost: AnyObject {
    var isRevealActive: Bool { get }
    var isTrackingReveal: Bool { get }
    var revealPressed: Int? { get set }
    var revealButtonCount: Int { get }
    var revealOptionCount: Int { get }
    func revealButton(at point: CGPoint) -> Int?
    func revealRowContains(_ point: CGPoint) -> Bool
    func highlightReveal(_ button: Int, _ on: Bool)
    func deliverReveal(_ option: Int)
    func closeReveal(animated: Bool)
}

extension LoomSwipePressHost {
    func revealMouseDown(_ p: CGPoint) -> Bool {
        guard isRevealActive, !isTrackingReveal else { return false }
        if let i = revealButton(at: p) {
            revealPressed = i
            highlightReveal(i, true)
            return true
        }
        let inside = revealRowContains(p)
        closeReveal(animated: true)
        return inside
    }

    func revealMouseDragged(_ p: CGPoint) -> Bool {
        guard let i = revealPressed, i < revealButtonCount else { return false }
        highlightReveal(i, revealButton(at: p) == i)
        return true
    }

    func revealMouseUp(_ p: CGPoint) -> Bool {
        guard let i = revealPressed else { return false }
        revealPressed = nil
        for b in 0..<revealButtonCount { highlightReveal(b, false) }
        if revealButton(at: p) == i, i < revealOptionCount { deliverReveal(i) }
        return true
    }
}
