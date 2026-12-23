import Foundation
import LoomCore

extension UpdateResult {
    var isEmpty: Bool { !needsLayout && changed.isEmpty && removed.isEmpty && lazyRowMoves.isEmpty }
    var repaintsText: Bool { needsLayout && removed.isEmpty && changed.contains { $0.textPaint && $0.dirty.contains(.paint) } }

    mutating func merge(_ later: UpdateResult) {
        changed += later.changed
        removed += later.removed
        lazyRowMoves += later.lazyRowMoves
        needsLayout = needsLayout || later.needsLayout
        animation = max(animation, later.animation)
        animationCurve = later.animationCurve ?? animationCurve
    }
}

struct LoomUpdateScope {
    let isForced: Bool
    let isResized: Bool
    let insetsChanged: Bool

    var onlyResizes: Bool { isResized && !insetsChanged }

    func laysOut(_ result: UpdateResult) -> Bool {
        result.needsLayout || isForced || insetsChanged || isResized
    }
}

struct LoomUpdateChange: Equatable {
    let isStructural: Bool
    let grows: Bool
    let duration: Double

    init(_ result: UpdateResult, isForced: Bool, rowsChanged: Bool, fieldsChanged: Bool, holdsStill: Bool, requested: Double?, structuralDuration: Double) {
        isStructural = !isForced && (!result.removed.isEmpty || rowsChanged || result.changed.contains { $0.dirty.contains(.children) })
        grows = fieldsChanged && !isForced
        duration = holdsStill ? 0 : requested ?? (result.animation > 0 ? result.animation : isStructural || grows ? structuralDuration : 0)
    }
}

struct LoomUpdateDrawing {
    enum Reason: String, CaseIterable {
        case forced = "initial or forced"
        case viewport
        case layout = "layout invalidation"
        case structure
        case animation
        case elements = "element changes"
    }

    let scope: LoomUpdateScope
    let change: LoomUpdateChange
    let needsLayout: Bool
    let removesRows: Bool
    let hasCurve: Bool

    func walksTree(textsPlaced: Bool) -> Bool {
        scope.isForced || scope.isResized || scope.insetsChanged || (needsLayout && !textsPlaced)
            || removesRows || change.isStructural || change.grows || change.duration > 0 || hasCurve
    }

    func reasons(changesElements: Bool) -> [Reason] {
        Reason.allCases.filter { reason in
            switch reason {
            case .forced: return scope.isForced
            case .viewport: return scope.isResized || scope.insetsChanged
            case .layout: return needsLayout
            case .structure: return change.isStructural || removesRows || change.grows
            case .animation: return change.duration > 0 || hasCurve
            case .elements: return changesElements
            }
        }
    }
}
