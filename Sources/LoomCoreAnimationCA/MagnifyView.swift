import AppKit
import LoomCore

public final class LoomMagnifyView: NSView {
    private let interaction: LoomMagnifyInteraction
    public private(set) var contentView: NSView
    public var onLayout: (() -> Void)?
    public var onRelease: ((NSEvent) -> Void)?
    public var onMagnify: ((CGFloat) -> Void)? {
        get { interaction.onMagnify }
        set { interaction.onMagnify = newValue }
    }
    public var onSmartSize: ((NSSize) -> Void)? {
        get { interaction.onSmartSize }
        set { interaction.onSmartSize = newValue }
    }

    public var magnify: CGFloat { interaction.model.magnify }

    public var maxMagnify: CGFloat {
        get { interaction.model.maximum }
        set { interaction.model.maximum = newValue }
    }

    public var minMagnify: CGFloat {
        get { interaction.model.minimum }
        set { interaction.model.minimum = newValue }
    }

    public var contentSize: NSSize {
        get { interaction.model.contentSize }
        set { if interaction.model.resize(to: newValue) { contentView.frame = interaction.model.centered(in: canvas) } }
    }

    public init(_ contentView: NSView, contentSize: NSSize) {
        self.contentView = contentView
        interaction = LoomMagnifyInteraction(contentSize: contentSize)
        contentView.setFrameSize(contentSize)
        contentView.wantsLayer = true
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = .clear
        contentView.layer?.backgroundColor = .clear
        addSubview(contentView)
    }

    required init?(coder: NSCoder) { fatalError() }

    public var contentFrame: NSRect { interaction.model.unmagnified(contentView.frame) }

    public var mouseInContent: Bool {
        guard let window = window else { return false }
        return contentView.frame.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    private var canvas: LoomMagnifyModel.Canvas {
        LoomMagnifyModel.Canvas(size: frame.size, scale: window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
    }

    public func swapView(_ newView: NSView) {
        contentView.removeFromSuperview()
        newView.removeFromSuperview()
        contentView = newView
        addSubview(newView)
        resetMagnify()
    }

    public func resetMagnify() {
        contentView.frame = interaction.reset(in: canvas)
    }

    public func zoomIn() { zoomAroundCenter(by: LoomMagnifyModel.step) }

    public func zoomOut() { zoomAroundCenter(by: -LoomMagnifyModel.step) }

    private func zoomAroundCenter(by delta: CGFloat) {
        interaction.zoomAroundCenter(by: delta, from: contentView.frame, in: canvas, place: place)
    }

    public override func layout() {
        super.layout()
        updateLayout(size: frame.size, animated: false)
        onLayout?()
    }

    public func updateLayout(size: NSSize, animated: Bool) {
        if let target = interaction.model.layout(size, content: contentView.frame.size) { place(target, animated: animated) }
    }

    private func place(_ target: NSRect, animated: Bool) {
        if animated { contentView.animator().frame = target } else { contentView.frame = target }
    }

    public override func magnify(with event: NSEvent) {
        add(magnify: event.magnification, for: convert(event.locationInWindow, from: nil))
        interaction.pinch(event.eventPhase, scale: canvas.scale)
    }

    public override func smartMagnify(with event: NSEvent) {
        addSmart(for: convert(event.locationInWindow, from: nil))
        interaction.smartMagnify(scale: canvas.scale)
    }

    public func addSmart(for location: NSPoint) {
        add(magnify: interaction.model.smartStep(in: canvas), for: location, animated: true)
    }

    public func add(magnify delta: CGFloat, for location: NSPoint, animated: Bool = false) {
        if let target = interaction.model.zoom(by: delta, at: location, from: contentView.frame, in: canvas) { place(target, animated: animated) }
    }

    public override func mouseDown(with event: NSEvent) {
        interaction.model.press(at: convert(event.locationInWindow, from: nil), content: contentView.frame.origin)
    }

    public override func mouseUp(with event: NSEvent) {
        interaction.model.release()
        if let onRelease { onRelease(event) } else { super.mouseUp(with: event) }
    }

    public override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        move(to: interaction.model.dragged(contentView.frame.origin, to: convert(event.locationInWindow, from: nil), in: canvas))
    }

    public override func scrollWheel(with event: NSEvent) {
        switch interaction.model.wheel(event) {
        case .ignore:
            break
        case let .zoom(delta):
            add(magnify: delta, for: convert(event.locationInWindow, from: nil))
            interaction.reportMagnify()
        case let .scroll(forwards, pans):
            if forwards { super.scrollWheel(with: event) }
            if pans { move(to: interaction.model.scrolled(contentView.frame.origin, by: event, in: canvas)) }
        }
    }

    private func move(to origin: NSPoint) {
        if origin != contentView.frame.origin { contentView.setFrameOrigin(origin) }
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { interaction.detach() }
    }
}
