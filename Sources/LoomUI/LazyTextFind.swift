import Foundation
import LoomCore

public struct LoomTextFindLocation: Hashable {
    fileprivate let list: ObjectIdentifier
    fileprivate let key: Value
    fileprivate let path: [Int]
    fileprivate let range: NSRange
    fileprivate let text: String
}

public struct LoomLazyTextMatch: Hashable {
    fileprivate let search: UUID
    fileprivate let index: Int
}

public final class LoomLazyTextSearch {
    public typealias Status = LoomLazyTextFindStatus

    public var status: Status { buffer.status }
    public private(set) var matches: [LoomLazyTextMatch] = []
    public var processedRows: Int { buffer.processedRows }
    public var isCurrent: Bool {
        precondition(Thread.isMainThread)
        return validate()
    }
    public var totalRows: Int { buffer.totalRows }

    private let id = UUID()
    private weak var view: LoomView?
    private weak var list: Element?
    private weak var runtime: LoomRuntime?
    private let scope: LoomTextFindScope
    private let themeIdentity: Int
    private let visibilityGeneration: UInt64
    private let viewSize: CGSize
    private let query: String
    private let projection: LoomTextFindProjection
    private var buffer: LoomLazyTextFindBuffer
    private var retainsSelection = true

    fileprivate init(view: LoomView, list: Element, query: String, projection: LoomTextFindProjection) {
        self.view = view
        self.list = list
        self.runtime = view.runtime
        self.scope = LoomTextFindScope(of: list, in: view.runtime)
        self.themeIdentity = view.theme.identity
        self.visibilityGeneration = view.textVisibilityGeneration
        self.viewSize = view.bounds.size
        self.query = query
        self.projection = projection
        self.buffer = LoomLazyTextFindBuffer(totalRows: list.rowCount, emptyQuery: query.isEmpty)
        view.activeTextSearches += 1
    }

    public func location(of match: LoomLazyTextMatch) -> LoomTextFindLocation? {
        precondition(Thread.isMainThread)
        guard LoomLazyTextFindPlan.matchesSearch(searchID: match.search, requestedID: id), let result = buffer.record(at: match.index), let list else { return nil }
        return LoomTextFindLocation(list: ObjectIdentifier(list), key: result.key, path: result.path, range: NSRange(location: result.location, length: result.length), text: result.text)
    }

    public func match(at location: LoomTextFindLocation) -> LoomLazyTextMatch? {
        precondition(Thread.isMainThread)
        guard validate(), let list, ObjectIdentifier(list) == location.list,
              let index = buffer.matchIndex(key: location.key, path: location.path, location: location.range.location, length: location.range.length, text: location.text) else { return nil }
        return matches[index]
    }

    public func cancel() {
        precondition(Thread.isMainThread)
        buffer.cancel()
        releaseSelection()
        matches.removeAll()
    }

    public func advance(maximumRows: Int = LoomLazyTextFindPlan.defaultBatchRows) {
        precondition(Thread.isMainThread)
        guard status == .searching, validate(), let view, let list, let runtime else { return }
        let end = buffer.batchEnd(maximumRows: maximumRows)
        let first = processedRows
        let deadline = LoomHostClock.now + LoomLazyTextFindPlan.rowBudgetSeconds
        let batch = LoomRuntime.TextProjectionBatch(runtime)
        while processedRows < end {
            if LoomLazyTextFindPlan.shouldStopForDeadline(processed: processedRows, first: first, now: LoomHostClock.now, deadline: deadline) { return }
            let index = buffer.advanceRow()
            guard buffer.canScanNextRow else { buffer.markOmittedAndIncomplete(); return }
            let environment = LoomFindProjectionEnvironment(functions: runtime.document.functions, projection: projection, live: runtime.environment)
            guard let projected = runtime.projectLazyRow(list, index: index, environment: environment, maximumElements: LoomLazyTextFindPlan.maxProjectedElements, batch: batch), !environment.unsupported else {
                buffer.markOmitted()
                continue
            }
            let root = projected.runtime.root!
            guard LoomLazyTextFindSupport.supports(root, hasImage: { projection.image?($0) != nil }, isHostText: { LoomHostText.id($0) != nil }) else { buffer.markOmitted(); continue }
            var projectionTheme = view.theme
            projectionTheme.images = projection.image
            projectionTheme.prefetchImages = nil
            projectionTheme.wallpaperProvider = nil
            projectionTheme.hostTextContentFilter = nil
            let textSystem = TextSystem(theme: projectionTheme)
            textSystem.sharedBoxes = nil
            textSystem.scale = view.renderer.scale
            let layout = LayoutEngine(measurer: textSystem)
            let size = layout.size(root, CGSize(width: scope.width, height: .infinity))
            guard size.width.isFinite, size.height.isFinite, size.height > 0, size.height <= 32_768 else { buffer.markOmitted(); continue }
            layout.place(root, CGRect(x: 0, y: 0, width: scope.width, height: size.height))
            let renderer = Renderer(theme: projectionTheme, offscreen: CGSize(width: scope.width, height: size.height))
            renderer.scale = view.renderer.scale
            renderer.textSystem = textSystem
            renderer.flattenRows = false
            renderer.flattenDrawnBoxes = false
            renderer.createMargin = 32_768
            renderer.keepMargin = 32_768
            renderer.render(root, removed: [], animation: 0)
            if let live = list.lazyRows?[index] {
                copyReveals(from: live, to: projected.row)
            }
            let snapshotState = LoomRenderedTextState()
            let snapshot = LoomView.collectRenderedText(root, rootLayer: renderer.root, state: snapshotState, budget: &buffer.remainingGlyphs, hidden: false, theme: view.theme)
            if !snapshot.isComplete { buffer.markOmitted() }
            for match in snapshot.matches(query) {
                guard buffer.records.count < LoomLazyTextFindBuffer.maximumResults else { buffer.markOmitted(); break }
                let entry = snapshotState.entries[match.segmentID.index]
                guard let element = entry.element, let path = LoomTextFindPath.path(of: element, within: projected.row) else { buffer.markOmitted(); continue }
                let range = NSRange(location: entry.sourceRange.location + match.range.location, length: match.range.length)
                guard let box = entry.box else { continue }
                guard let matchIndex = buffer.append(key: projected.row.key, row: index, path: path, location: range.location, length: range.length, text: box.string.substring(with: range)) else { break }
                matches.append(LoomLazyTextMatch(search: id, index: matchIndex))
            }
            renderer.detach(root)
            if !validate() { return }
        }
        buffer.finishBatchIfComplete()
    }

    @discardableResult
    public func reveal(_ match: LoomLazyTextMatch) -> LoomRenderedTextMatch? {
        precondition(Thread.isMainThread)
        guard validate(), match.search == id, let result = buffer.record(at: match.index), let view, let list, let runtime else { return nil }
        let resultRange = NSRange(location: result.location, length: result.length)
        guard let index = runtime.lazyIndex(of: result.key, in: list, hint: result.row),
              let row = runtime.realize(list, row: index) else { return nil }
        view.updateNow()
        guard validate(), let top = row.layoutChildren.first,
              let target = LoomTextFindPath.scroll(to: top, of: list, frame: { view.frameInRoot($0) }) else { return nil }
        view.scroll(target.scroll, toOffset: target.offset, animated: false)
        view.updateNow()
        let build = { (list: Element, index: Int) -> Void in
            runtime.realize(list, row: index)
            view.updateNow()
        }
        guard let element = LoomTextFindPath.element(at: result.path, within: row, build: build), let box = element.textLayout as? TextBox,
              resultRange.upperBound <= box.string.length, box.string.substring(with: resultRange) == result.text else { return nil }
        LoomTextFindPath.center(element, frame: { view.frameInRoot($0) }) { strip, distance in
            view.scroll(strip, byX: distance)
            view.updateNow()
        }
        let snapshot = view.renderedTextSnapshot()
        guard let rendered = renderedMatch(match, in: snapshot), view.reveal(rendered) else { return nil }
        return renderedMatch(match, in: view.renderedTextSnapshot())
    }

    public func renderedMatch(_ match: LoomLazyTextMatch, in snapshot: LoomRenderedTextSnapshot) -> LoomRenderedTextMatch? {
        precondition(Thread.isMainThread)
        guard validate(), match.search == id, let result = buffer.record(at: match.index), let view, let list,
              view.isCurrent(snapshot), let state = view.renderedTextState else { return nil }
        let resultRange = NSRange(location: result.location, length: result.length)
        guard let row = list.lazyRows?[result.row], row.key == result.key,
              let element = LoomTextFindPath.element(at: result.path, within: row) else { return nil }
        for (index, entry) in state.entries.enumerated() where entry.element === element {
            if NSIntersectionRange(entry.sourceRange, resultRange) == resultRange,
               entry.box?.string.substring(with: resultRange) == result.text {
                return LoomRenderedTextMatch(segmentID: LoomRenderedTextID(generation: snapshot.generation, index: index), range: NSRange(location: resultRange.location - entry.sourceRange.location, length: resultRange.length))
            }
        }
        return nil
    }

    private func releaseSelection() {
        guard retainsSelection else { return }
        retainsSelection = false
        view?.activeTextSearches -= 1
    }

    deinit {
        if retainsSelection {
            if Thread.isMainThread { view?.activeTextSearches -= 1 }
            else { DispatchQueue.main.async { [weak view] in view?.activeTextSearches -= 1 } }
        }
    }

    private func validate() -> Bool {
        guard status != .cancelled, status != .invalidated else { return false }
        guard let view, let list, let runtime, view.runtime === runtime, !view.hasPendingUpdate,
              !view.isHiddenOrHasHiddenAncestor, view.interactionHidden.isEmpty,
              view.theme.identity == themeIdentity,
              view.textVisibilityGeneration == visibilityGeneration, view.bounds.size == viewSize,
              scope.holds(for: list, in: runtime) else {
            buffer.invalidate()
            releaseSelection()
            matches.removeAll()
            return false
        }
        return true
    }

    private func copyReveals(from live: Element, to projected: Element) {
        if let source = live.renderObject as? TextLayer, let target = projected.renderObject as? TextLayer,
           source.revealed, source.keepsReveal(target.box) {
            target.revealForTextProjection()
        }
        guard live.children.count == projected.children.count else { return }
        for (source, target) in zip(live.children, projected.children) where source.node == target.node { copyReveals(from: source, to: target) }
    }
}

extension LoomView {
    public func makeTextSearch(in list: Element, query: String, projection: LoomTextFindProjection = LoomTextFindProjection()) -> LoomLazyTextSearch? {
        precondition(Thread.isMainThread)
        guard trust == .app, !hasPendingUpdate, !isHiddenOrHasHiddenAncestor, interactionHidden.isEmpty,
              LoomTextFindScope.canSearch(list, in: runtime) else { return nil }
        return LoomLazyTextSearch(view: self, list: list, query: query, projection: projection)
    }
}
