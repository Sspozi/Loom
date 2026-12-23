import Foundation
import LoomCore

protocol LoomPendingRevealHost: AnyObject {
    var runtime: LoomRuntime { get }
    var pendingReveal: LoomPendingReveal? { get set }
    var pendingRevealScheduled: Bool { get set }
    var isPlacingMinimalReveal: Bool { get set }
    func element(id: String) -> Element?
    func updateForMinimalReveal()
    func reveal(id: String, animated: Bool, flash: Bool) -> Bool
    func revealMinimally(id: String, edge: LoomRevealEdge, previous: String?)
}

extension LoomPendingRevealHost {
    func cancelPendingMinimalReveal() {
        if pendingReveal?.isMinimal == true { pendingReveal = nil }
    }

    func recheckPendingMinimalReveal() {
        guard let pending = pendingReveal else { return }
        if !pending.recheck(canPlace: element(id: pending.id) != nil || runtime.realizeRow(withId: pending.id) != nil) { pendingReveal = nil }
    }

    func schedulePendingReveal() {
        guard !pendingRevealScheduled, let pending = pendingReveal, pending.isDue(isPresent: element(id: pending.id) != nil) else { return }
        pendingRevealScheduled = true
        DispatchQueue.main.async { [weak self] in self?.runPendingReveal(pending) }
    }

    private func runPendingReveal(_ pending: LoomPendingReveal) {
        let wasPlacing = isPlacingMinimalReveal
        defer { isPlacingMinimalReveal = wasPlacing }
        if pendingReveal === pending, pending.isMinimal {
            isPlacingMinimalReveal = true
            updateForMinimalReveal()
        }
        pendingRevealScheduled = false
        let current = pendingReveal
        switch pending.step(replacedBy: current, isPresent: element(id: pending.id) != nil, realizes: runtime.realizeRow(withId: pending.id) != nil) {
        case .reschedule:
            schedulePendingReveal()
        case .wait:
            break
        case let .center(flash):
            pendingReveal = nil
            if !reveal(id: pending.id, animated: true, flash: flash), pendingReveal == nil { pendingReveal = current }
        case let .place(edge, previous):
            let placementCompletion = pending.takePlacementCompletion()
            pendingReveal = nil
            revealMinimally(id: pending.id, edge: edge, previous: previous)
            placementCompletion?()
        }
    }
}
