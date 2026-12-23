import Foundation
import LoomCore

struct LoomSegmentsArrangement {
    let scrolls: Bool
    let viewportRadius: CGFloat
    let pill: CGRect?
    private let layout: LoomSegmentsLayout
    private let slots: [CGRect]
    private let scale: CGFloat

    init(_ state: inout LoomSegmentsState, bounds: CGRect, scale: CGFloat) {
        state.layout.bounds = bounds
        scrolls = state.fitViewport() > 0
        viewportRadius = scrolls ? bounds.height / 2 : 0
        layout = state.layout
        slots = state.slots
        self.scale = scale
        if let position = state.position, !slots.isEmpty {
            pill = layout.pillFrame(at: position, slots: slots)
        } else {
            pill = nil
        }
    }

    func size(at index: Int, drawn: CGSize) -> CGSize {
        index < layout.labelSizes.count ? layout.labelSizes[index] : drawn
    }

    func label(at index: Int, size: CGSize) -> CGRect? {
        slots.indices.contains(index) ? layout.labelFrame(size: size, slot: slots[index], scale: scale) : nil
    }

    func text(_ size: CGSize, in label: CGSize) -> CGRect {
        layout.textFrame(size: size, label: label, scale: scale)
    }

    func icon(at index: Int, after textWidth: CGFloat, in label: CGSize) -> CGRect {
        layout.iconFrame(at: index, textWidth: textWidth, label: label, scale: scale)
    }

    static func transition(_ requested: LoomSegmentsTransition, appears: Bool) -> LoomSegmentsTransition {
        appears ? .immediate : requested
    }
}
