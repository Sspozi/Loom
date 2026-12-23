import Foundation
import LoomGeometry
import LoomCore

extension LoomView {
    public var tooltipRegions: [(rect: CGRect, text: String)] {
        zip(tooltipRects, tooltipTags).map { ($0, tooltipOwners[$1]?.description ?? "") }
    }

    func refreshTooltipDocument() {
        tooltipNodes = runtime.document.tooltipNodes
        if !tooltipTags.isEmpty { setTooltips([]) }
    }

    func deferTooltipSync() {
        tooltipSyncDue = ProcessInfo.processInfo.systemUptime + LoomTooltipSyncPlan.debounceInterval
        guard !tooltipSyncScheduled else { return }
        tooltipSyncScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + LoomTooltipSyncPlan.debounceInterval) { [weak self] in self?.fireDeferredTooltipSync() }
    }

    private func fireDeferredTooltipSync() {
        let wait = tooltipSyncDue - ProcessInfo.processInfo.systemUptime
        if LoomTooltipSyncPlan.shouldReschedule(wait: wait) {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.fireDeferredTooltipSync() }
            return
        }
        tooltipSyncScheduled = false
        if hasTooltips { syncTooltips() }
    }

    func syncTooltips(includingProjection: Bool = false) {
        guard LoomTooltipSyncPlan.shouldSync(includingProjection: includingProjection, hasRenderLayerHost: renderLayerHost != nil, syncScheduled: tooltipSyncScheduled) else { return }
        guard runtime.realizedTooltipCount > 0 else {
            if LoomTooltipSyncPlan.shouldClearTags(realizedTooltipCount: runtime.realizedTooltipCount, hasExistingTags: !tooltipTags.isEmpty) { setTooltips([]) }
            return
        }
        var found = Self.tooltipRegions(under: runtime.root, clip: projectedRect(fromView: bounds), nodes: tooltipNodes ?? [])
        if renderLayerHost != nil {
            for i in found.indices { found[i].rect = viewRect(fromProjection: found[i].rect) }
        }
        setTooltips(found)
    }

    private func setTooltips(_ found: [LoomTooltipRegion]) {
        let prefix = LoomTooltipRegion.unchanged(found, since: tooltipRects)
        for i in 0..<prefix {
            if let owner = tooltipOwners[tooltipTags[i]], !owner.isEqual(to: found[i].text) { owner.setString(found[i].text) }
        }
        guard LoomTooltipSyncPlan.hasChanges(prefix: prefix, foundCount: found.count, existingCount: tooltipRects.count) else { return }
        for tag in tooltipTags[prefix...] {
            removeToolTip(tag)
            tooltipOwners.removeValue(forKey: tag)
        }
        tooltipTags.removeSubrange(prefix...)
        tooltipRects.removeSubrange(prefix...)
        for region in found[prefix...] {
            tooltipRects.append(region.rect)
            let owner = NSMutableString(string: region.text)
            let tag = addToolTip(region.rect, owner: owner, userData: nil)
            tooltipTags.append(tag)
            tooltipOwners[tag] = owner
        }
    }
}
