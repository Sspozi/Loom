import AppKit
import LoomCore

extension LoomCoreTextBackend.Label.SpanText {
    public init(markdownLinks text: String, body: (font: LoomFont, color: CGColor), link: (font: LoomFont, color: CGColor),
                alignment: NSTextAlignment? = nil, substitute: (String) -> String = { $0 }, linkValue: (String) -> Any? = { _ in nil }) {
        self.init(markdownLinks: text, substitute: substitute, linkValue: linkValue) { run, isLink in
            let style = isLink ? link : body
            var span = LoomCoreTextBackend.Label.Span(run, font: style.font, color: style.color)
            span.alignment = alignment
            return span
        }
    }
}

public final class LoomAttributedText: NSView {
    private let registry: LoomHostText
    private let loom: LoomView
    private let alignment: TextSystem.AttributedTextAlignment
    private let usesNativeFontSmoothing: Bool
    private var source: (text: LoomCoreTextBackend.Label, width: CGFloat, lineLimit: Int, alignment: TextSystem.AttributedTextAlignment)?
    private var linkValues: [Any] = []

    public var displayedText: String? {
        source?.text.string
    }

    public var onLink: ((Any) -> Void)? {
        didSet { refreshAccessibility() }
    }

    public override convenience init(frame frameRect: NSRect) {
        self.init(frame: frameRect, alignment: .natural, usesNativeFontSmoothing: false)
    }

    public init(frame frameRect: NSRect, alignment: TextSystem.AttributedTextAlignment, usesNativeFontSmoothing: Bool) {
        self.alignment = alignment
        self.usesNativeFontSmoothing = usesNativeFontSmoothing
        let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
        self.registry = registry
        loom = LoomView(document: LoomAttributedTextDocument.document, frame: .zero, trust: .app, rendersInitially: false, hostTextRegistry: registry)
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            clipsToBounds = false
        }
        loom.acceptsFocus = false
        loom.backgroundToken = "clear"
        addSubview(loom)
        loom.onEmit = { [weak self] name, arguments in
            guard let self, let index = LoomAttributedTextDocument.link(event: name, arguments: arguments, count: self.linkValues.count) else { return }
            self.onLink?(self.linkValues[index])
        }
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setContentFilter(_ filter: LoomHostTextContentFilter?) {
        guard loom.theme.hostTextContentFilter?.id != filter?.id else { return }
        loom.theme.hostTextContentFilter = filter
    }

    public func update(_ text: LoomCoreTextBackend.Label, width: CGFloat, lineLimit: Int) {
        update(text, width: width, lineLimit: lineLimit, alignment: alignment)
    }

    public func update(_ text: LoomCoreTextBackend.Label, width: CGFloat, lineLimit: Int, alignment: TextSystem.AttributedTextAlignment) {
        if let source, source.text == text, source.width == width, source.lineLimit == lineLimit, source.alignment == alignment { return }
        source = (text, width, lineLimit, alignment)
        let linked = text.extractingLinks()
        linkValues = linked.values
        let layout = linked.label.layout(width: max(width, CGFloat.leastNonzeroMagnitude), lineLimit: lineLimit, alignment: alignment)
        let content: Value
        if let layout {
            let generation = registry.register("text", layout.withLinks(linked.links, paletteIdentity: loom.theme.identity))
            content = LoomHostText.spans(id: "text", generation: generation, text: text.string)
        } else {
            registry.unregister("text")
            content = .list([])
        }
        loom.performPresentationUpdate {
            setFrameSize(layout?.size ?? .zero)
            loom.frame = layout == nil ? .zero : LoomAttributedTextDocument.frame(in: bounds)
            loom.runtime.set(LoomAttributedTextDocument.Slot.content, content)
            loom.runtime.set(LoomAttributedTextDocument.Slot.role, accessibilityRoleValue)
            loom.updateNow()
        }
    }

    public func resize(_ width: CGFloat) {
        guard let source else { return }
        update(source.text, width: width, lineLimit: source.lineLimit, alignment: source.alignment)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshFontSmoothing()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshFontSmoothing()
    }

    private func refreshFontSmoothing() {
        guard usesNativeFontSmoothing else { return }
        let scale = window?.loomRasterScale ?? NSScreen.main?.backingScaleFactor ?? 1
        let smoothing = LoomAttributedTextDocument.smoothing(scale: scale)
        guard loom.runtime.value(of: LoomAttributedTextDocument.Slot.smooth) != smoothing else { return }
        loom.runtime.set(LoomAttributedTextDocument.Slot.smooth, smoothing)
        if source != nil { loom.updateNow() }
    }

    private var hasLinks: Bool { LoomAttributedTextDocument.hasLinks(isHandled: onLink != nil, count: linkValues.count) }

    private var accessibilityRoleValue: Value {
        LoomAttributedTextDocument.role(hasLinks: hasLinks)
    }

    private func refreshAccessibility() {
        guard loom.runtime.value(of: LoomAttributedTextDocument.Slot.role) != accessibilityRoleValue else { return }
        loom.runtime.set(LoomAttributedTextDocument.Slot.role, accessibilityRoleValue)
        if source != nil { loom.updateNow() }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard hasLinks, let superview, !isHidden else { return nil }
        return loom.link(at: loom.convert(point, from: superview)) == nil ? nil : loom
    }

    public override func isAccessibilityElement() -> Bool {
        false
    }
}

public final class TextViewFormattedDateData: NSObject {
    public let fullDate: String
    public let menuPick: ((String) -> Void)?

    public init(text _: String, date _: Int32, isRelative _: Bool = false, fullDate: String = "", menuPick: ((String) -> Void)? = nil) {
        self.fullDate = fullDate
        self.menuPick = menuPick
        super.init()
    }
}
