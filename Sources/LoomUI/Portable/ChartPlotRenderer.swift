import Foundation
import LoomCore

final class ChartPlotRenderer<Builder: ChartPathBuilder> {
    typealias Paths = [ChartSeriesPath<Builder.Path>]

    private let queue: DispatchQueue
    private let presentLate: (Paths, ChartPlotRequest) -> Void
    private var geometry = ChartPlotLayout<Builder>()
    private var state = ChartPlotState()
    private var key: ChartPlotKey?

    init(queue: DispatchQueue, presentLate: @escaping (Paths, ChartPlotRequest) -> Void) {
        self.queue = queue
        self.presentLate = presentLate
    }

    var presentedViewport: ChartPlotViewport? { state.presentedViewport }
    var isRenderingCurrentEpoch: Bool { state.isRenderingCurrentEpoch }

    func forget() {
        key = nil
        state.invalidatePlot()
    }

    func reset() {
        forget()
        geometry = ChartPlotLayout()
    }

    func step(data: ChartData, type: ChartType, options: ChartOptions, plotRect: CGRect, scale: CGFloat, viewport: ChartPlotViewport,
              motion: ChartMotion, hoveredIndex: Int?, themeIdentity: Int) -> ChartPlotStep {
        let step = ChartPlotStep(replacing: &key, data: data, type: type, options: options, plotRect: plotRect, scale: scale,
                                 viewport: viewport, motion: motion, hoveredIndex: hoveredIndex, themeIdentity: themeIdentity)
        switch step {
        case .clear, .pie: state.invalidatePlot()
        case .keep, .series: break
        }
        return step
    }

    func draw(_ request: ChartPlotRequest, offMain: Bool) -> Paths? {
        guard !offMain else {
            state.queue(request)
            drawPending()
            return nil
        }
        state.invalidatePlot()
        state.markPresented(request.viewport)
        return (state.isRendering ? ChartPlotLayout() : geometry).makePaths(request.drawing)
    }

    private func drawPending() {
        guard let job = state.beginRender() else { return }
        let geometry = geometry
        queue.async { [weak self] in
            let paths = geometry.makePaths(job.request.drawing)
            DispatchQueue.main.async { [weak self] in self?.finish(job, paths) }
        }
    }

    private func finish(_ job: ChartPlotRenderJob, _ paths: Paths) {
        if state.finishRender(epoch: job.epoch) {
            state.markPresented(job.request.viewport)
            presentLate(paths, job.request)
        }
        drawPending()
    }
}
