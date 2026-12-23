import Foundation

package final class LoomMagnifyInteraction {
    package var model: LoomMagnifyModel
    package var onMagnify: ((CGFloat) -> Void)?
    package var onSmartSize: ((CGSize) -> Void)?

    private let schedule: (Double, DispatchWorkItem) -> Void
    private var pendingMagnify: DispatchWorkItem?
    private var pendingSmart: DispatchWorkItem?

    package init(contentSize: CGSize, schedule: @escaping (Double, DispatchWorkItem) -> Void = {
        DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
    }) {
        model = LoomMagnifyModel(contentSize: contentSize)
        self.schedule = schedule
    }

    package func reset(in canvas: LoomMagnifyModel.Canvas) -> CGRect {
        cancelSmart()
        model.reset()
        return model.centered(in: canvas)
    }

    package func zoomAroundCenter(by delta: CGFloat, from frame: CGRect, in canvas: LoomMagnifyModel.Canvas, place: (CGRect, Bool) -> Void) {
        let center = CGPoint(x: canvas.size.width / 2, y: canvas.size.height / 2)
        if let target = model.zoom(by: delta, at: center, from: frame, in: canvas) { place(target, true) }
        reportMagnify()
    }

    package func pinch(_ phase: LoomEventPhase, scale: @autoclosure () -> CGFloat) {
        switch LoomMagnifyModel.pinchReport(phase) {
        case .schedule:
            reportSmart(after: LoomMagnifyModel.pinchSizeDelay, scale: scale())
            reportMagnify()
        case .cancelSize:
            cancelSmart()
        case .none:
            break
        }
    }

    package func smartMagnify(scale: CGFloat) {
        reportSmart(after: LoomMagnifyModel.reportDelay, scale: scale)
        reportMagnify()
    }

    package func reportMagnify() {
        pendingMagnify?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingMagnify = nil
            if let magnify = self.model.takeMagnify() { self.onMagnify?(magnify) }
        }
        pendingMagnify = item
        schedule(LoomMagnifyModel.reportDelay, item)
    }

    private func reportSmart(after delay: Double, scale: CGFloat) {
        cancelSmart()
        let size = model.magnifiedSize(scale: scale)
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingSmart = nil
            if let size = self.model.takeSize(size) { self.onSmartSize?(size) }
        }
        pendingSmart = item
        schedule(delay, item)
    }

    private func cancelSmart() {
        pendingSmart?.cancel()
        pendingSmart = nil
    }

    package func detach() {
        pendingMagnify?.cancel()
        pendingMagnify = nil
        cancelSmart()
    }
}
