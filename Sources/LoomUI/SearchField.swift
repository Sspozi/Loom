import Foundation
import LoomCore

final class LoomSearchFieldControl: LoomFocusProvider, LoomHostProvider, LoomHostFramedControl {
    private typealias Key = LoomSearchStyleKey<CGColor>

    let search: LoomSearchField
    let nativeHost: LoomHost
    private let changed: (Value) -> Void
    private var binding = LoomSearchFieldBinding()
    private var key: Key?
    var onSubmit: ((String) -> Void)?
    var onCommand: ((Selector) -> Bool)?
    var onFocus: ((_ focused: Bool, _ responder: Bool, _ animated: Bool) -> Void)?
    private var border: (width: CGFloat, color: CGColor?) = (0, nil)
    private var submits = false

    var focusTarget: LoomFocusTarget? { search.makeInput() }

    init(_ element: Element, theme: LoomTheme, changed: @escaping (Value) -> Void) {
        self.changed = changed
        let key = LoomSearchFieldControl.key(element, theme)
        search = LoomSearchField(frame: .zero, style: LoomSearchFieldControl.style(key, theme))
        search.bareInsets = LoomSearchFieldControl.bareInsets(element)
        _ = search.makeInput()
        guard let scroll = search.scroll else { preconditionFailure("search field has no text view") }
        nativeHost = scroll
        self.key = key
        search.onText = { [weak self] text in self?.report(text) }
        search.onState = { [weak self] state, _, animated in
            guard let self else { return }
            if LoomSearchFieldControlPlan.shouldClearQueryOnStateChange(isNone: state == .none) { self.report("") }
            self.onFocus?(LoomSearchFieldControlPlan.shouldReportFocus(isFocusState: state == .focus), self.search.isResponder, animated)
        }
        search.onResponder = { [weak self] responder in
            guard let self else { return }
            self.onFocus?(LoomSearchFieldControlPlan.shouldReportFocus(isFocusState: self.search.state == .focus), responder, true)
        }
        search.onCommand = { [weak self] selector in
            if self?.onCommand?(selector) == true { return true }
            guard let self, LoomSearchFieldControlPlan.shouldSubmit(submits: self.submits, isSubmitCommand: LoomFieldCommand(selector) == .submit, hasHandler: self.onSubmit != nil), let onSubmit = self.onSubmit else { return false }
            onSubmit(self.search.query)
            return true
        }
        submits = element.style.onTap != nil
    }

    private func report(_ text: String) {
        if binding.edited(text) { changed(.string(text)) }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        submits = element.style.onTap != nil
        search.label = element.style.accessibilityLabel
        let key = LoomSearchFieldControl.key(element, theme)
        if key != self.key {
            self.key = key
            search.style = LoomSearchFieldControl.style(key, theme)
        }
        let bare = LoomSearchFieldControl.bareInsets(element)
        if bare != search.bareInsets { search.bareInsets = bare }
        let width = LoomSearchFieldGeometry.borderWidth(isBare: bare != nil, width: element.style.borderWidth)
        let color = width > 0 ? theme.colorOrNil(element.style.borderColor) : nil
        if width != border.width || color != border.color {
            border = (width, color)
            search.layer.borderWidth = LoomSearchFieldControlPlan.displayedBorderWidth(width: width, hasColor: color != nil)
            search.layer.borderColor = color
        }
        let text = element.style.text
        if text != binding.text {
            let received = binding.received(text, fieldText: search.query, state: search.state, isResponder: search.isResponder)
            if received.replaces { search.setString(text) }
            if received.closes { search.change(state: .none, animated: animated) }
        }
        search.isEnabled = !element.style.disabled
        if search.isLoading != element.style.loading { search.isLoading = element.style.loading }
    }

    func slotChanged(_ frame: CGRect) {
        search.frame = frame
    }

    func shake() {}

    static func bareInsets(_ e: Element) -> LoomSearchFieldLayout.BareInsets? {
        let padding = e.style.padding
        return LoomSearchFieldControlPlan.bareInsets(stripWheel: e.style.stripWheel, leading: padding.leading, trailing: padding.trailing)
    }

    private static func key(_ e: Element, _ theme: LoomTheme) -> Key {
        Key(background: theme.color(e.style.background, default: "surface"), text: theme.color(e.style.foreground, default: "text"),
            placeholder: theme.color(nil, default: "secondary"), icon: theme.colors["grayIcon"], tint: theme.colorOrNil(e.style.tint), isDark: theme.isDark, title: e.style.placeholder)
    }

    private static func style(_ key: Key, _ theme: LoomTheme) -> LoomSearchField.Style {
        let imageScale = theme.resolvedImageScale(fallback: LoomSearchFieldControlPlan.defaultImageScale)
        let icons = LoomSearchFieldIcons(tint: key.tint, gray: key.icon, placeholder: key.placeholder, themeImage: { theme.images?($0) },
                                         recolor: recolor, glyph: { glyph($0, color: $1, scale: imageScale) })
        return LoomSearchField.Style(background: key.background, searchImage: icons.search, clearImage: icons.clear, placeholder: key.title,
                                    textColor: key.text, placeholderColor: key.tint ?? key.placeholder, imageScale: imageScale)
    }

    private static func recolor(_ image: CGImage, _ color: CGColor) -> CGImage? {
        guard let ctx = LoomRasterSpace.context(width: image.width, height: image.height) else { return nil }
        ctx.recolor(image, color)
        return ctx.makeImage()
    }

    private static func glyph(_ icon: LoomSearchFieldIcon, color: CGColor, scale: CGFloat) -> CGImage {
        let metrics = LoomSearchFieldGeometry.glyphMetrics(icon, scale: scale)
        guard let ctx = LoomRasterSpace.context(width: metrics.pixelSide, height: metrics.pixelSide) else {
            preconditionFailure("failed to allocate bitmap context for search glyph")
        }
        ctx.drawSearchGlyph(icon.flipped, color: color, factor: metrics.factor)
        guard let rendered = ctx.makeImage() else {
            preconditionFailure("failed to render search glyph")
        }
        return rendered
    }
}
