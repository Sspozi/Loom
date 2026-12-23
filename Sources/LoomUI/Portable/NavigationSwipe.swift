import Foundation
import LoomNavigation

protocol NavigationSwipeStage {
    var pageIsMoving: Bool { get }
    var isCovered: Bool { get }
    var pointerIsClaimed: Bool { get }
    var canGoBack: Bool { get }
    var hasOpenSwipe: Bool { get }
    func announce(_ swipe: LoomSwipeTracker)
    func begin()
    func track(_ distance: CGFloat) -> CGFloat
    func unlock()
    func goBack()
    func abort()
    func settle(animated: Bool)
}

extension LoomSwipeTracker {
    mutating func navigate(_ stage: NavigationSwipeStage, animated: Bool) -> Bool {
        guard direction == .back else { return false }
        if phase == .began, stage.pageIsMoving || stage.isCovered || stage.pointerIsClaimed { return false }
        stage.announce(self)
        switch phase {
        case .began:
            guard stage.canGoBack else { return false }
            stage.begin()
            return true
        case .changed:
            settle(at: stage.track(distance))
        case .committed:
            stage.unlock()
            if !stage.isCovered { stage.goBack() }
            if stage.hasOpenSwipe { stage.abort() }
        case .cancelled:
            stage.settle(animated: animated)
        }
        return false
    }
}
