import Foundation
import LoomCore
import LoomCoreAnimationCA

extension TextBox {
    func selectedSpans(_ range: NSRange) -> LoomRichText? {
        if let hostSpans { return hostSpans.rich.slice(range) }
        guard key.host == nil, !key.spans.isNull else { return nil }
        let rich = TextSystem.spanText(key.spans, markdown: key.markdown, boldInk: key.boldInk, linkWeight: key.linkWeight)
        guard rich.string.utf16.elementsEqual((string as String).utf16) else { return nil }
        return rich.slice(range)
    }

    private var geometry: TextLineGeometry<LoomShapedLine> {
        TextLineGeometry(lines: lines, origins: origins, lineHeight: lineHeight, string: string, skipsTokens: truncationSource != nil)
    }

    private func constrainsLeadingEdge(_ line: Int) -> Bool {
        selectionGeometry?.constrainsLeadingEdge(line) ?? (key.align != .center)
    }

    func lineFrame(_ i: Int) -> CGRect { geometry.frame(ofLine: i) }
    func lineRange(_ i: Int) -> NSRange { lines[i].characterRange }
    func findIndex(_ location: CGPoint) -> Int { geometry.line(near: location) }

    func isOutsideText(_ point: CGPoint, line i: Int, nativeParagraph: Bool = false) -> Bool {
        geometry.isOutsideText(point, line: i, constrainsLeadingEdge: nativeParagraph ? constrainsLeadingEdge : nil)
    }

    func findCharacterIndex(_ point: CGPoint, nativeParagraph: Bool = false, underPoint: Bool = false, allowsEnd: Bool = false) -> Int {
        geometry.character(at: point, constrainsLeadingEdge: nativeParagraph ? constrainsLeadingEdge : nil, underPoint: underPoint, allowsEnd: allowsEnd)
    }

    func selectedRange(start: CGPoint, current: CGPoint, byWord: Bool) -> NSRange {
        geometry.selectedRange(start: start, current: current, dragX: selectionGeometry?.dragX,
                               word: byWord ? { LoomCoreTextBackend.wordRange(self.string as String, at: $0) } : nil)
    }

    func wordRange(at point: CGPoint, nativeParagraph: Bool = false) -> NSRange? {
        let index = findCharacterIndex(point, nativeParagraph: nativeParagraph, underPoint: true)
        guard index != -1, index < string.length else { return nil }
        return links.first(where: { NSLocationInRange(index, $0.range) })?.range ?? TextUnits.word(in: string, at: index).map(string.rangeOfComposedCharacterSequences)
    }

    func paragraphRange(at point: CGPoint, nativeParagraph: Bool = false) -> NSRange? {
        let index = findCharacterIndex(point, nativeParagraph: nativeParagraph, underPoint: true)
        guard index != -1, string.length > 0 else { return nil }
        return TextUnits.paragraph(in: string, at: index)
    }

    func visualSpans(_ range: NSRange, in line: LoomShapedLine) -> [ClosedRange<CGFloat>] {
        line.leftToRightSpan(of: range, in: string).map { [$0] } ?? line.visualSpans(range, skipsTokens: truncationSource != nil)
    }

    func highlightSpans(_ range: NSRange, in line: LoomShapedLine) -> [ClosedRange<CGFloat>] {
        if !inkRanges.isEmpty, line.mixesDirections {
            let spans = line.runSpans(range, skipsTokens: truncationSource != nil, in: line.directionRuns(splitAt: inkBorders))
            if !spans.isEmpty { return spans }
        }
        guard let start = runEdge(at: range.location, in: line), let end = runEdge(at: NSMaxRange(range), in: line),
              !line.mixesDirections else { return visualSpans(range, in: line) }
        return [min(start, end)...max(start, end)]
    }

    func runEdge(at index: Int, in line: LoomShapedLine) -> CGFloat? {
        guard index >= 0, index < string.length, let edge = (inkBorders.contains(index) ? line.edge(insideRunAt: index) : nil) ?? line.runEdge(at: index),
              string.rangeOfComposedCharacterSequence(at: index).location == index else { return nil }
        return edge
    }

    func selectionRects(_ selection: NSRange, maxY: CGFloat? = nil, overTiles: Bool = false) -> [CGRect] {
        geometry.selectionRects(selection, maxY: maxY, overTiles: overTiles, stopsAfterSelection: key.host == nil, paintX: selectionGeometry?.paintX)
    }
}

final class LoomTextSelection {
    weak var element: Element?
    var range = LoomTextSelectionRules.none
    var string: NSString = ""
    weak var anchorElement: Element?
    var anchor: CGPoint?
    var downLocation: CGPoint?
    weak var observedWindow: LoomHostWindow?

    var hasSelection: Bool { element != nil && range.location != NSNotFound }
}

extension LoomView {
    func textBox(_ e: Element) -> TextBox? {
        guard e.kind == .text, !e.style.hidden else { return nil }
        return e.textLayout as? TextBox
    }

    func textPoint(_ e: Element, _ box: TextBox, root p: CGPoint) -> CGPoint {
        let local = drawnPoint(p, in: e) ?? CGPoint(x: -CGFloat.greatestFiniteMagnitude, y: -CGFloat.greatestFiniteMagnitude)
        let inset = e.style.padding
        let content = CGRect(x: inset.leading, y: inset.top, width: e.frame.width - inset.horizontal, height: e.frame.height - inset.vertical)
        let origin = LoomTextSelectionRules.origin(of: box.size, in: content, align: e.style.textAlign)
        return CGPoint(x: local.x - origin.x, y: local.y - origin.y)
    }

    func selectableText(at p: CGPoint) -> (Element, TextBox, CGPoint)? {
        guard let (e, _) = hitTextInteraction(at: p, matching: { $0.kind == .text && $0.style.selectable }), let box = textBox(e) else { return nil }
        let local = textPoint(e, box, root: p)
        guard local.x >= 0, local.y >= 0, local.x <= box.size.width, local.y <= box.size.height else { return nil }
        return (e, box, local)
    }

    public var selectedTextRange: NSRange? {
        guard textSelectionPermitted, textSelection.hasSelection, textSelection.range.length > 0 else { return nil }
        return textSelection.range
    }

    public var selectedText: String? {
        guard let range = selectedTextRange, let element = textSelection.element, let box = textBox(element),
              range.upperBound <= box.string.length else { return nil }
        return box.string.substring(with: range)
    }

    public var selectedSpans: LoomRichText? {
        guard let range = selectedTextRange, let element = textSelection.element, let box = textBox(element) else { return nil }
        return box.selectedSpans(range)
    }

    func selectionColor(for element: Element) -> CGColor {
        if window?.isKeyWindow == false { return LoomSelectionColors.inactive }
        return textSelectionColor?(element) ?? theme.colorOrNil(.token("selection")) ?? theme.color(.token("accent"), default: "accent").copy(alpha: 0.3) ?? LoomSelectionColors.system
    }

    public func setTextSelection(_ e: Element?, _ range: NSRange) {
        guard e == nil || textSelectionPermitted else { return }
        if let e, range.location != NSNotFound {
            guard let box = textBox(e), LoomTextSelectionRules.holds(range, length: box.string.length) else { return }
        }
        let previous = textSelection.element
        textSelection.element = range.location == NSNotFound ? nil : e
        textSelection.range = textSelection.element == nil ? LoomTextSelectionRules.none : range
        textSelection.string = textSelection.element.flatMap { textBox($0)?.string } ?? ""
        renderer.selectionHolder = textSelection.element
        LoomLayerTransaction.begin(animated: false)
        defer { LoomLayerTransaction.commit() }
        if let previous = previous, previous !== textSelection.element {
            (previous.renderObject as? TextLayer)?.selection = nil
        }
        if let e = textSelection.element {
            (e.renderObject as? TextLayer)?.selection = (textSelection.range, selectionColor(for: e))
        }
    }

    func dropStaleTextSelection() {
        guard let box = textSelection.element?.textLayout as? TextBox, !box.string.isEqual(textSelection.string) else { return }
        setTextSelection(nil, LoomTextSelectionRules.none)
    }

    func preservesSelection(on target: Element) -> Bool {
        guard let preserve = preservesTextSelectionOnPress, let element = textSelection.element,
              hasTextSelection(in: element) else { return false }
        return preserve(element, target)
    }

    public func hasTextSelection(in element: Element) -> Bool {
        textSelectionPermitted && textSelection.element === element && textSelection.hasSelection && textSelection.range.length > 0
    }

    public func clearTextSelection(in element: Element) {
        guard textSelection.element === element || textSelection.anchorElement === element else { return }
        clearTextSelection()
    }

    public func clearTextSelection() {
        textSelection.anchor = nil
        textSelection.anchorElement = nil
        guard textSelection.element != nil else { return }
        setTextSelection(nil, LoomTextSelectionRules.none)
    }

    func refreshSelectionColor() {
        guard textSelectionPermitted else { clearTextSelection(); return }
        guard let e = textSelection.element else { return }
        (e.renderObject as? TextLayer)?.selection = (textSelection.range, selectionColor(for: e))
    }

    func observeKeyWindow(_ window: LoomHostWindow?) {
        LoomWindowActivity.follow(window, insteadOf: textSelection.observedWindow, for: self)
        textSelection.observedWindow = window
        guard window != nil else { return }
        refreshSpoilerPlayback()
        syncInactivePause()
        syncWindowMaterials()
    }

    func windowKeyChanged() {
        refreshSelectionColor()
        refreshSpoilerPlayback()
        syncInactivePause()
        syncWindowMaterials()
    }

    func selectionMouseDown(_ event: LoomInputEvent, _ p: CGPoint) -> Bool {
        guard textSelectionPermitted else {
            clearTextSelection()
            return false
        }
        let shift = event.eventModifiers.contains(.shift)
        if !shift { clearTextSelection() }
        guard let (e, box, local) = selectableText(at: p),
              !usesNativeParagraphTextInteraction || !e.style.disabled else { return false }
        let line = box.findIndex(local)
        guard line != -1, !box.isOutsideText(local, line: line, nativeParagraph: usesNativeParagraphTextInteraction) else { return false }
        if !usesNativeParagraphTextInteraction || !shift { window?.makeFirstResponder(self) }
        if shift { return true }
        textSelection.anchorElement = e
        textSelection.anchor = local
        textSelection.downLocation = event.locationInWindow
        return true
    }

    func selectionMouseDragged(_ event: LoomInputEvent) -> Bool {
        guard textSelectionPermitted else {
            clearTextSelection()
            return false
        }
        guard let e = textSelection.anchorElement, let anchor = textSelection.anchor, let box = textBox(e) else { return false }
        if let down = textSelection.downLocation {
            if LoomTextSelectionRules.isStillPressed(from: down, to: event.locationInWindow) { return true }
            textSelection.downLocation = nil
        }
        let current = textPoint(e, box, root: convert(event.locationInWindow, from: nil))
        if event.clickCount == 2, e.style.selectWhole {
            setTextSelection(e, NSRange(location: 0, length: box.string.length))
            return true
        }
        setTextSelection(e, box.selectedRange(start: anchor, current: current, byWord: event.clickCount == 2))
        return true
    }

    func selectionMouseUp(_ event: LoomInputEvent) -> Bool {
        guard textSelectionPermitted else {
            clearTextSelection()
            return false
        }
        let p = convert(event.locationInWindow, from: nil)
        let anchored = textSelection.anchorElement
        let pressed = textSelection.anchor
        textSelection.anchor = nil
        textSelection.anchorElement = nil
        textSelection.downLocation = nil
        if event.clickCount >= 2,
           let e = anchored ?? (usesNativeParagraphTextInteraction ? selectableText(at: p)?.0 : nil),
           let box = textBox(e) {
            let local = textPoint(e, box, root: p)
            if event.clickCount == 2, let pressed, textSelection.element === e, textSelection.range.length > 0,
               box.wordRange(at: pressed, nativeParagraph: usesNativeParagraphTextInteraction) != box.wordRange(at: local, nativeParagraph: usesNativeParagraphTextInteraction) {
                return true
            }
            let range = event.clickCount == 3 ? box.paragraphRange(at: local, nativeParagraph: usesNativeParagraphTextInteraction) :
                (e.style.selectWhole ? NSRange(location: 0, length: box.string.length) : box.wordRange(at: local, nativeParagraph: usesNativeParagraphTextInteraction))
            if let range = range { setTextSelection(e, range) }
            return true
        }
        if event.clickCount == 1, event.eventModifiers.contains(.shift), textSelection.hasSelection, let e = textSelection.element, let box = textBox(e) {
            if anchored == nil, isTextInteractionOccluded(at: p, matching: { $0 === e }) {
                return false
            }
            let index = box.findCharacterIndex(textPoint(e, box, root: p), nativeParagraph: usesNativeParagraphTextInteraction, allowsEnd: true)
            setTextSelection(e, LoomTextSelectionRules.extended(textSelection.range, to: index))
            return true
        }
        return textSelection.hasSelection || anchored != nil
    }

    var freezesWindowParticles: Bool {
        guard let window else { return true }
        let foreground = window.isKeyWindow || !window.canBecomeKey
        let shown = (LoomFrameClock.assumeVisible || window.occlusionState.contains(.visible)) && !window.isMiniaturized
        return !(foreground && shown)
    }

    func refreshSpoilerPlayback() {
        renderer.dustFrozen = freezesWindowParticles
        refreshInlinePlayback()
    }

    var showsHostedLayers: Bool {
        guard let window, !isHiddenOrHasHiddenAncestor else { return false }
        return LoomFrameClock.assumeVisible || window.occlusionState.contains(.visible)
    }

    func refreshInlinePlayback() {
        inlinePlaybackRuns &+= 1
        if renderer.tracksHostedGlass { refreshHostedGlass() }
        renderer.updateHostedVisibility()
        guard renderer.hasPlayableMedia else { return }
        guard let window, !isHiddenOrHasHiddenAncestor, let layer else {
            stopInlinePlayback()
            return
        }
        let windowVisible = LoomFrameClock.assumeVisible || window.occlusionState.contains(.visible)
        let foregroundWindow = LoomView.nativeEmojiPlayback
            ? (window.isKeyWindow || !window.canBecomeKey) && windowVisible
            : window.isKeyWindow
        let background = !foregroundWindow && renderer.playsInBackgroundWindow && windowVisible
        let playbackWindow = foregroundWindow || background
        renderer.backgroundPlayback = background
        guard playbackWindow || renderer.viewportPlaybackHosts.count > 0 else {
            stopInlinePlayback()
            return
        }
        let visible = visibleRect
        let attachedViewport = visible.isEmpty ? nil : layer.convert(visible, to: content)
        let scrolling = pacesHostedStartsWhileScrolling && renderer.hostedStartClock() - lastHostedScrollAt < LoomView.hostedStartHold
        let outrunsStarts = scrolling && hostedScrollSpeed * (LoomView.hostedStartDwell + LoomView.hostedStartLead) > max(visible.width, visible.height)
        renderer.hostedStartDwell = scrolling ? LoomView.hostedStartDwell : 0
        renderer.hostedScrollVelocity = scrolling ? hostedScrollVelocity : .zero
        renderer.hostedStartBudget = outrunsStarts ? 0 : scrolling ? LoomView.hostedStartsPerScrollPass : Int.max
        renderer.heldHostedStarts = false
        if !renderer.nativePlayback.isEmpty { updateNativePlayback(visible: playbackWindow ? visible : nil) }
        renderer.updateInlinePlayback(visible: playbackWindow ? attachedViewport : nil, attachedViewport: attachedViewport)
        if renderer.heldHostedStarts, !hostedStartRetryScheduled {
            hostedStartRetryScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + LoomView.hostedStartDwell + 0.02) { [weak self] in
                guard let self else { return }
                self.hostedStartRetryScheduled = false
                self.refreshInlinePlayback()
            }
        }
    }

    private func stopInlinePlayback() {
        renderer.backgroundPlayback = false
        if !renderer.nativePlayback.isEmpty { updateNativePlayback(visible: nil) }
        renderer.updateInlinePlayback(visible: nil)
    }

    func updateNativePlayback(visible: CGRect?) {
        let dwell = visible == nil ? 0 : renderer.hostedStartDwell
        let now = dwell > 0 ? renderer.hostedStartClock() : 0
        var budget = renderer.hostedStartBudget
        for (id, slot) in renderer.nativePlayback {
            guard let control = slot.control else {
                renderer.nativePlayback[id] = nil
                continue
            }
            var playable = false
            var leaves = false
            if let visible, !renderer.backgroundPlayback || control.playsInBackgroundWindow {
                let view = control.view
                if view.window != nil, !view.isHidden, view.superview != nil {
                    let rect = view.convert(view.bounds, to: self)
                    let area = slot.playing && dwell == 0 ? visible.insetBy(dx: -visible.width * 0.5, dy: -max(200, visible.height * 0.5)) : visible
                    playable = rect.intersects(area)
                    if playable, control.clipsToScrollViewport, let e = slot.element, let viewport = horizontalViewport(of: e) { playable = rect.intersects(viewport) }
                    if playable, dwell > 0, !slot.playing { leaves = renderer.leavesBeforeFirstFrame(rect, visible: visible) }
                }
            }
            if !playable { slot.visibleSince = 0 }
            guard playable != slot.playing else { continue }
            if playable && budget < Int.max {
                if slot.visibleSince == 0 { slot.visibleSince = now }
                guard now - slot.visibleSince >= dwell, budget > 0, !leaves else {
                    renderer.heldHostedStarts = true
                    continue
                }
                budget -= 1
            }
            slot.playing = playable
            control.setPlayable(playable)
        }
        renderer.hostedStartBudget = budget
    }

    private func horizontalViewport(of e: Element) -> CGRect? {
        var viewport: CGRect?
        var ancestor = e.parent
        while let x = ancestor {
            ancestor = x.parent
            guard x.kind == .hscroll, !x.style.pager, let rect = renderer.layerFrameInRoot(x) else { continue }
            viewport = viewport.map { $0.intersection(rect) } ?? rect
        }
        return viewport
    }

    func noteHostedScroll(_ offset: CGPoint) {
        guard offset != hostedScrollOffset else { return }
        let now = renderer.hostedStartClock()
        let elapsed = now - lastHostedScrollAt
        if let previous = hostedScrollOffset, elapsed < LoomView.hostedStartHold {
            let interval = max(CGFloat(elapsed), 0.004)
            let velocity = CGPoint(x: (offset.x - previous.x) / interval, y: (offset.y - previous.y) / interval)
            hostedScrollVelocity = CGPoint(x: (hostedScrollVelocity.x + velocity.x) / 2, y: (hostedScrollVelocity.y + velocity.y) / 2)
            hostedScrollSpeed = hypot(hostedScrollVelocity.x, hostedScrollVelocity.y)
        } else {
            hostedScrollVelocity = .zero
            hostedScrollSpeed = 0
        }
        hostedScrollOffset = offset
        lastHostedScrollAt = now
    }

    static let hostedStartHold: CFTimeInterval = 0.15
    static let hostedStartLead: CFTimeInterval = 0.2
    static let hostedStartDwell: CFTimeInterval = 0.08
    static let hostedStartsPerScrollPass = 4

    public static var nativeEmojiPlayback = ProcessInfo.processInfo.environment["TG_LOOM_NATIVE_EMOJI"] != "0"

    func refreshHostedGlass() {
        guard window != nil, !isHiddenOrHasHiddenAncestor, let layer else { return }
        let visible = visibleRect
        guard !visible.isEmpty else { return }
        renderer.updateHostedGlass(visible: layer.convert(visible, to: content))
    }

    func scheduleInlinePlayback() {
        inlinePlaybackScheduledRuns = inlinePlaybackRuns
        guard !inlinePlaybackScheduled else { return }
        inlinePlaybackScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.inlinePlaybackScheduled = false
            guard self.inlinePlaybackRuns == self.inlinePlaybackScheduledRuns else { return }
            self.refreshInlinePlayback()
        }
    }

    func spoiler(at p: CGPoint) -> TextLayer? {
        spoilerHit(at: p)?.layer
    }

    func spoilerHit(at p: CGPoint) -> (element: Element, layer: TextLayer)? {
        guard pointerCensus.contains(.markupText), let (e, local) = hitTextInteraction(at: p, matching: { $0.kind == .text && !$0.style.disabled && TextSystem.hasMarkup($0) }), let box = e.textLayout as? TextBox, !box.spoilers.isEmpty, let layer = e.renderObject as? TextLayer, !layer.revealed else { return nil }
        let o = TextLayer.origin(box, bounds: CGRect(origin: .zero, size: e.frame.size), inset: e.style.padding, align: e.style.textAlign)
        return box.spoiler(at: CGPoint(x: local.x - o.x, y: local.y - o.y)) ? (e, layer) : nil
    }

    func revealSpoiler(_ hit: (element: Element, layer: TextLayer)) {
        hit.layer.reveal()
        guard let (owner, action) = textActionHandler(hit.element) else { return }
        let size = hit.element.frame.size
        runtime.perform(action: action, on: owner, arguments: [
            .string("reveal"), .string("spoiler"), .null, .double(0), .double(0), .double(Double(size.width)), .double(Double(size.height))
        ])
    }

    public func concealsSpoiler(at point: CGPoint) -> Bool {
        spoiler(at: point) != nil
    }

    func textCursorName(at p: CGPoint) -> String? {
        if spoiler(at: p) != nil { return "pointingHand" }
        if let cursor = textActionCursorName(at: p) { return cursor }
        if link(at: p) != nil { return "pointingHand" }
        if lazyField(at: p) != nil { return "iBeam" }
        guard pointerCensus.contains(.selectableText), let (e, _) = hitTextInteraction(at: p, matching: { $0.kind == .text && $0.style.selectable }), let box = textBox(e) else { return nil }
        let local = textPoint(e, box, root: p)
        guard local.x >= 0, local.y >= 0, local.x <= box.size.width, local.y <= box.size.height else { return nil }
        return "iBeam"
    }

    func textActionCursorName(at p: CGPoint) -> String? {
        guard let name = textActionHit(at: p)?.action.cursor else { return nil }
        return LoomHostCursor.named(name) == nil ? "pointingHand" : name
    }

    func elementCursorName(at p: CGPoint) -> String? {
        guard Self.buttonPointer || pointerCensus.contains(.cursor), let (e, local) = hit(runtime.root, p, {
            !$0.style.cursor.isEmpty || ($0.kind == .stepSlider && isInteractive($0)) ||
                (Self.buttonPointer && !$0.style.disabled && ($0.kind == .button || $0.style.onTap != nil) && $0.style.accessibilityRole != "none")
        }) else { return nil }
        if !e.style.cursor.isEmpty { return e.style.cursor }
        if e.kind != .stepSlider { return "pointingHand" }
        return (e.renderObject as? StepSliderLayer)?.stepRects.contains { $0.contains(local) } == true ? "pointingHand" : nil
    }

    public var selectedAttributedText: NSAttributedString? {
        guard textSelectionPermitted, textSelection.hasSelection, let e = textSelection.element, let box = textBox(e) else { return nil }
        let r = textSelection.range
        guard r.location + r.length <= box.string.length, r.length > 0 else { return nil }
        return attributedText(in: r, element: e, box: box)
    }

    @objc func copy(_ sender: Any?) {
        if documentTextInput?.performCommand(#selector(copy(_:)), sender: sender) == true { return }
        guard textSelectionPermitted else { return }
        if let hostedTextSelection {
            hostedTextSelection.copy()
            return
        }
        guard let text = selectedText else { return }
        if let copier = copyAttributedText, let attributed = selectedAttributedText, copier(attributed) { return }
        if copyText?(text) == true { return }
        LoomHostPasteboard.copy(text)
    }
}
