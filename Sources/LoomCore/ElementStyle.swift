import LoomGeometry

public struct ElementStyle {
    public let element: Element

    @inlinable init(_ element: Element) {
        self.element = element
    }

    public var snapshot: Style { element.storedStyle }
    public var tint: ColorRef? { element.storedStyle.tint }
    public var borderColor: ColorRef? { element.storedStyle.borderColor }
    public var borderWidth: CGFloat { element.storedStyle.borderWidth }
    public var shadow: CGFloat { element.storedStyle.shadow }
    public var minValue: Double { element.storedStyle.minValue }
    public var maxValue: Double { element.storedStyle.maxValue }
    public var placeholder: String { element.storedStyle.placeholder }
    public var columns: Int { element.storedStyle.columns }
    public var onChange: Int32? { element.storedStyle.onChange }
    public var onMenu: Int32? { element.storedStyle.onMenu }
    public var onLink: Int32? { element.storedStyle.onLink }
    public var markdown: String { element.storedStyle.markdown }
    public var spans: Value { element.storedStyle.spans }
    public var rich: Value { element.storedStyle.rich }
    public var contentMode: String { element.storedStyle.contentMode }
    public var crossfade: Double { element.storedStyle.crossfade }
    public var crossfadesHosted: Bool { element.storedStyle.crossfadesHosted }
    public var counter: String { element.storedStyle.counter }
    public var counterCount: String? { element.storedStyle.counterCount }
    public var counterKerned: Bool { element.storedStyle.counterKerned }
    public var counterReversed: Bool { element.storedStyle.counterReversed }
    public var roll: Value { element.storedStyle.roll }
    public var alongPath: Value { element.storedStyle.alongPath }
    public var markdownInk: ColorRef? { element.storedStyle.markdownInk }
    public var markdownLink: String { element.storedStyle.markdownLink }
    public var markdownLinkInk: ColorRef? { element.storedStyle.markdownLinkInk }
    public var animation: Double { element.storedStyle.animation }
    public var offsetX: CGFloat {
        let x = element.storedStyle.offsetX
        return element.storedDirection & Element.directionMirrored == 0 ? x : -x
    }
    public var flipsForRightToLeft: Bool { element.storedDirection & Element.directionRTL != 0 && (element.storedStyle.flipsForRightToLeft || element.kind == .toggle || element.kind == .stepSlider || (element.kind == .slider && !element.storedStyle.vertical)) }
    public var offsetY: CGFloat { element.storedStyle.offsetY }
    public var scale: CGFloat { element.storedStyle.scale }
    public var scaleX: CGFloat { element.storedStyle.scaleX }
    public var scaleY: CGFloat { element.storedStyle.scaleY }
    public var colorCurve: LoomCurve? { element.storedStyle.colorCurve }
    public var contentTransition: String { element.storedStyle.contentTransition }
    public var pushesContent: Bool { element.storedStyle.pushesContent }
    public var drawsInFrame: Bool { element.storedStyle.drawsInFrame }
    public var placeholderLines: Int { element.storedStyle.placeholderLines }
    public var rotation: CGFloat { element.storedStyle.rotation }
    public var id: String { element.storedStyle.id }
    public var accessibilityLabel: String { element.storedStyle.accessibilityLabel }
    public var accessibilityRole: String { element.storedStyle.accessibilityRole }
    public var accessibilityValue: Value { element.storedStyle.accessibilityValue }
    public var accessibilityHelp: String { element.storedStyle.accessibilityHelp }
    public var accessibilityUnclippedFrame: Bool { element.storedStyle.accessibilityUnclippedFrame }
    public var accessibilitySelected: Bool? { element.storedStyle.accessibilitySelected }
    public var animationCurve: LoomCurve? { element.storedStyle.animationCurve }
    public var animationAppear: String { element.storedStyle.animationAppear }
    public var keyframes: LoomKeyframes? { element.storedStyle.keyframes }
    public var matchedGeometry: String { element.storedStyle.matchedGeometry }
    public var onDrag: Int32? { element.storedStyle.onDrag }
    public var firstLineIndent: CGFloat { element.storedStyle.firstLineIndent }
    public var kerning: CGFloat { element.storedStyle.kerning }
    public var glyphRange: Value { element.storedStyle.glyphRange }
    public var truncation: UInt8 { element.storedStyle.truncation }
    public var checkmark: String { element.storedStyle.checkmark }
    public var hardEdges: Bool { element.storedStyle.hardEdges }
    public var hold: Bool { element.storedStyle.hold }
    public var smoothFonts: Bool { element.storedStyle.smoothFonts }
    public var gridMode: Bool { element.storedStyle.gridMode }
    public var rowSpacing: CGFloat? { element.storedStyle.rowSpacing }
    public var minCellWidth: CGFloat { element.storedStyle.minCellWidth }
    public var cellHeight: CGFloat { element.storedStyle.cellHeight }
    public var storyRing: Value { element.storedStyle.storyRing }
    public var glassWave: Value { element.storedStyle.glassWave }
    public var glassGroup: CGFloat { element.storedStyle.glassGroup }
    public var blobs: Value { element.storedStyle.blobs }
    public var linear: Value { element.storedStyle.linear }
    public var playback: Value { element.storedStyle.playback }
    public var offTint: ColorRef? { element.storedStyle.offTint }
    public var disabledTint: ColorRef? { element.storedStyle.disabledTint }
    public var reveal: Value { element.storedStyle.reveal }
    public var loadMore: Value { element.storedStyle.loadMore }
    public var scrollBinding: Int32? { element.storedStyle.scrollBinding }
    public var geometryBinding: Int32? { element.storedStyle.geometryBinding }
    public var menuPoint: Bool { element.storedStyle.menuPoint }
    public var tapPoint: Bool { element.storedStyle.tapPoint }
    public var hoverPoint: Bool { element.storedStyle.hoverPoint }
    public var onReveal: Int32? { element.storedStyle.onReveal }
    public var onMove: Int32? { element.storedStyle.onMove }
    public var transition: String { element.storedStyle.transition }
    public var zIndex: Double { element.storedStyle.zIndex }
    public var aspect: CGFloat? { element.storedStyle.aspect }
    public var strikethrough: Bool { element.storedStyle.strikethrough }
    public var underline: Bool { element.storedStyle.underline }
    public var legacyStrike: Bool { element.storedStyle.legacyStrike }
    public var selectable: Bool { element.storedStyle.selectable }
    public var selectWhole: Bool { element.storedStyle.selectWhole }
    public var priority: CGFloat { element.storedStyle.priority }
    public var pressColor: ColorRef? { element.storedStyle.pressColor }
    public var tapOnPress: Bool { element.storedStyle.tapOnPress }
    public var moveDisabled: Bool { element.storedStyle.moveDisabled }
    public var pressScale: CGFloat { element.storedStyle.pressScale }
    public var hoverColor: ColorRef? { element.storedStyle.hoverColor }
    public var ripple: ColorRef? { element.storedStyle.ripple }
    public var pressOpacity: CGFloat { element.storedStyle.pressOpacity }
    public var onLongPress: Int32? { element.storedStyle.onLongPress }
    public var onSwipe: Int32? { element.storedStyle.onSwipe }
    public var onHover: Int32? { element.storedStyle.onHover }
    public var onRemove: Int32? { element.storedStyle.onRemove }
    public var onScrub: Int32? { element.storedStyle.onScrub }
    public var onPage: Int32? { element.storedStyle.onPage }
    public var hoverImage: String { element.storedStyle.hoverImage }
    public var pressImage: String { element.storedStyle.pressImage }
    public var hoverTint: ColorRef? { element.storedStyle.hoverTint }
    public var pressTint: ColorRef? { element.storedStyle.pressTint }
    public var cursor: String { element.storedStyle.cursor }
    public var tooltip: String { element.storedStyle.tooltip }
    public var hasStateContent: Bool { element.storedStyle.hasStateContent }
    public var onDrop: Int32? { element.storedStyle.onDrop }
    public var onDropHover: Int32? { element.storedStyle.onDropHover }
    public var onDoubleTap: Int32? { element.storedStyle.onDoubleTap }
    public var onTextAction: Int32? { element.storedStyle.onTextAction }
    public var onMagnify: Int32? { element.storedStyle.onMagnify }
    public var onRotate: Int32? { element.storedStyle.onRotate }
    public var onPress: Int32? { element.storedStyle.onPress }
    public var onScroll: Int32? { element.storedStyle.onScroll }
    public var onLook: Int32? { element.storedStyle.onLook }
    public var onFocus: Int32? { element.storedStyle.onFocus }
    public var dropKinds: UInt8 { element.storedStyle.dropKinds }
    public var justify: String { element.storedStyle.justify }
    public var minWidth: CGFloat? { element.storedStyle.minWidth }
    public var minHeight: CGFloat? { element.storedStyle.minHeight }
    public var steps: Value { element.storedStyle.steps }
    public var markers: Value { element.storedStyle.markers }
    public var gradient: Value { element.storedStyle.gradient }
    public var shadowStyle: Value { element.storedStyle.shadowStyle }
    public var blur: CGFloat { element.storedStyle.blur }
    public var alphaMorphology: Value { element.storedStyle.alphaMorphology }
    public var pointerTransform: Value { element.storedStyle.pointerTransform }
    public var rotation3D: Value { element.storedStyle.rotation3D }
    public var mask: Value { element.storedStyle.mask }
    public var pathData: String { element.storedStyle.pathData }
    public var shader: Value { element.storedStyle.shader }
    public var physics: Value { element.storedStyle.physics }
    public var body: Value { element.storedStyle.body }
    public var joint: Value { element.storedStyle.joint }
    public var scene3d: Value { element.storedStyle.scene3d }
    public var node3d: Value { element.storedStyle.node3d }
    public var panel3d: Value { element.storedStyle.panel3d }
    public var game: Value { element.storedStyle.game }
    public var sound: Value { element.storedStyle.sound }
    public var audio: Value { element.storedStyle.audio }
    public var snapshotSource: Value { element.storedStyle.snapshotSource }
    public var particles: Value { element.storedStyle.particles }
    public var replicate: Value { element.storedStyle.replicate }
    public var transform: Value { element.storedStyle.transform }
    public var anchor: Value { element.storedStyle.anchor }
    public var transformAnchor: CGPoint {
        if element.kind.isScroll { return CGPoint(x: 0.5, y: 0.5) }
        switch anchor {
        case let .record(r):
            return CGPoint(x: r["x"]?.asCoordinate ?? 0.5, y: r["y"]?.asCoordinate ?? 0.5)
        case let .string(s):
            let leading: CGFloat = element.rightToLeft ? 1 : 0
            let trailing = 1 - leading
            switch s {
            case "leading": return CGPoint(x: leading, y: 0.5)
            case "trailing": return CGPoint(x: trailing, y: 0.5)
            case "top": return CGPoint(x: 0.5, y: 0)
            case "bottom": return CGPoint(x: 0.5, y: 1)
            case "topLeading": return CGPoint(x: leading, y: 0)
            case "topTrailing": return CGPoint(x: trailing, y: 0)
            case "bottomLeading": return CGPoint(x: leading, y: 1)
            case "bottomTrailing": return CGPoint(x: trailing, y: 1)
            default: return CGPoint(x: 0.5, y: 0.5)
            }
        default:
            return CGPoint(x: 0.5, y: 0.5)
        }
    }
    public var blend: String { element.storedStyle.blend }
    public var sampling: String { element.storedStyle.sampling }
    public var backdrop: Value { element.storedStyle.backdrop }
    public var stroke: Value { element.storedStyle.stroke }
    public var dash: Value { element.storedStyle.dash }
    public var lineCap: String { element.storedStyle.lineCap }
    public var lineJoin: String { element.storedStyle.lineJoin }
    public var fillRule: String { element.storedStyle.fillRule }
    public var speed: CGFloat { element.storedStyle.speed }
    public var timeOffset: CGFloat { element.storedStyle.timeOffset }
    public var beginTime: CGFloat { element.storedStyle.beginTime }
    public var scrub: CGFloat? { element.storedStyle.scrub }
    public var vector: LoomVector? { element.storedStyle.vector }
    public var rasterize: Value { element.storedStyle.rasterize }
    public var pixelCenter: Bool { element.storedStyle.pixelCenter }
    public var fractionalFrame: Bool { element.storedStyle.fractionalFrame }
    public var roundCenter: Bool { element.storedStyle.roundCenter }
    public var ceilShares: Bool { element.storedStyle.ceilShares }
    public var aboveNatives: Bool { element.storedStyle.aboveNatives }
    public var aboveNativesInScroll: Bool { element.storedStyle.aboveNativesInScroll }
    public var belowNatives: Bool { element.storedStyle.belowNatives }
    public var scrollIndicators: Bool { element.storedStyle.scrollIndicators }
    public var bendsBottom: Bool { element.storedStyle.bendsBottom }
    public var rowPin: Value { element.storedStyle.rowPin }
    public var yieldsToControls: Bool { element.storedStyle.yieldsToControls }
    public var declinesFocus: Bool { element.storedStyle.declinesFocus }
    public var dragThreshold: CGFloat? { element.storedStyle.dragThreshold }
    public var longPressDelay: Double? { element.storedStyle.longPressDelay }
    public var onAppear: Int32? { element.storedStyle.onAppear }
    public var onDisappear: Int32? { element.storedStyle.onDisappear }
    public var flightSource: String { element.storedStyle.flightSource }
    public var flightTarget: Value { element.storedStyle.flightTarget }
    public var flightTargetId: String? { element.storedStyle.flightTargetId }
    public var onFlight: Int32? { element.storedStyle.onFlight }
    public var embedState: Value { element.storedStyle.embedState }
    public var symbol: Value { element.storedStyle.symbol }
    public var skipsTab: Bool { element.storedStyle.skipsTab }
    public var busy: Bool { element.storedStyle.busy }
    public var hitThrough: Bool { element.storedStyle.hitThrough }
    public var roundHit: Bool { element.storedStyle.roundHit }
    public var holdsFirst: Bool { element.storedStyle.holdsFirst }
    public var linearGray: Bool { element.storedStyle.linearGray }
    public var originalColors: Bool { element.storedStyle.originalColors }
    public var greyTint: Bool { element.storedStyle.greyTint }
    public var windowPointerPress: Bool { element.storedStyle.windowPointerPress }
    public var caretColor: ColorRef? { element.storedStyle.caretColor }
    public var morphRadius: Value { element.storedStyle.morphRadius }
    public var stripWheel: Bool { element.storedStyle.stripWheel }
    public var blocksPaging: Bool { element.storedStyle.blocksPaging }
    public var swallowsScroll: Bool { element.storedStyle.swallowsScroll }
    public var controlled: Bool { element.storedStyle.controlled }
    public var overlapping: Bool { element.storedStyle.overlapping }
    public var fit: Bool { element.storedStyle.fit }
    public var glassSize: String { element.storedStyle.glassSize }
    public var compact: Bool { element.storedStyle.compact }
    public var margin: Insets? { element.storedStyle.margin }
    public var widthPercent: CGFloat? { element.storedStyle.widthPercent }
    public var heightPercent: CGFloat? { element.storedStyle.heightPercent }
    public var corners: Value {
        let corners = element.storedStyle.corners
        guard element.storedDirection & Element.directionRTL != 0, !flipsForRightToLeft, case var .record(r) = corners else { return corners }
        (r["topLeading"], r["topTrailing"]) = (r["topTrailing"], r["topLeading"])
        (r["bottomLeading"], r["bottomTrailing"]) = (r["bottomTrailing"], r["bottomLeading"])
        return .record(r)
    }
    public var borderSides: Value {
        let sides = element.storedStyle.borderSides
        guard element.storedDirection & Element.directionRTL != 0, !flipsForRightToLeft, case var .record(r) = sides else { return sides }
        (r["leading"], r["trailing"]) = (r["trailing"], r["leading"])
        return .record(r)
    }
    public var contentInsets: Value { element.storedStyle.contentInsets }
    public var scrollerInsets: Value { element.storedStyle.scrollerInsets }
    public var alignSelf: Value { element.storedStyle.alignSelf }
    public var layoutBox: (margin: Insets?, width: CGFloat?, height: CGFloat?)? { element.storedStyle.layoutBox }
    public var alignSelfValue: Value? { element.storedStyle.alignSelfValue }
    public var hasBoxShape: Bool { element.storedStyle.hasBoxShape }
    public var progress: Double? { element.storedStyle.progress }
    public var pager: Bool { element.storedStyle.pager }
    public var elastic: LoomElastic { element.storedStyle.elastic }
    public var position: Double? { element.storedStyle.position }
    public var lineWidth: CGFloat? { element.storedStyle.lineWidth }
    public var knob: CGFloat? { element.storedStyle.knob }
    public var origin: Double? { element.storedStyle.origin }
    public var step: Double? { element.storedStyle.step }
    public var accessibilityAction: String { element.storedStyle.accessibilityAction }
    public var accessibilityActions: [String] { element.storedStyle.accessibilityActions }
    public var onAccessibilityAction: Int32? { element.storedStyle.onAccessibilityAction }
    public var onAccessibilityPress: Int32? { element.storedStyle.onAccessibilityPress }
    public var onAccessibilityAdjust: Int32? { element.storedStyle.onAccessibilityAdjust }
    public var twist: Bool { element.storedStyle.twist }
    public var clockwise: Bool { element.storedStyle.clockwise }
    public var vertical: Bool { element.storedStyle.vertical }
    public var cancelIcon: String { element.storedStyle.cancelIcon }
    public var iconOffset: CGPoint { element.storedStyle.iconOffset }
    public var inset: CGFloat { element.storedStyle.inset }
    public var cutout: Bool { element.storedStyle.cutout }
    public var badge: CGRect? { element.storedStyle.badge }
    public var animated: Bool { element.storedStyle.animated }
    public var force: Bool { element.storedStyle.force }
    public var progressUpdateID: Int? { element.storedStyle.progressUpdateID }
    public var finishRingFadeOnUpdate: Bool { element.storedStyle.finishRingFadeOnUpdate }
    public var loading: Bool { element.storedStyle.loading }
    public var chartType: String { element.storedStyle.chartType }
    public var series: Value { element.storedStyle.series }
    public var axisX: Value { element.storedStyle.axisX }
    public var chartRange: Value { element.storedStyle.chartRange }
    public var chartVisible: Value { element.storedStyle.chartVisible }
    public var chartOptions: Value { element.storedStyle.chartOptions }
    public var chartRangeBinding: Int32? { element.storedStyle.chartRangeBinding }
    public var chartVisibleBinding: Int32? { element.storedStyle.chartVisibleBinding }
    public var onZoom: Int32? { element.storedStyle.onZoom }
    public var onZoomOut: Int32? { element.storedStyle.onZoomOut }
    public var maskContent: Bool { element.storedStyle.maskContent }
    public var preventsCapture: Bool { element.storedStyle.preventsCapture }
    public var hidesBackface: Bool { element.storedStyle.hidesBackface }
    public var cube: Value { element.storedStyle.cube }
    public var hasEffects: Bool { element.storedStyle.hasEffects }
    public var hasNonShapeEffects: Bool { element.storedStyle.hasNonShapeEffects }
    public var hasSurface: Bool { element.storedStyle.hasSurface }
    public var needsLayer: Bool { element.storedStyle.needsLayer }
    public var stepCount: Int { element.storedStyle.stepCount }
    public var stepsTitled: Bool { element.storedStyle.stepsTitled }
    public var secure: Bool { element.storedStyle.secure }
    public var limit: Int { element.storedStyle.limit }
    public var secretField: String { element.storedStyle.secretField }
    public var secretText: String { element.storedStyle.secretText }
    public var secretFormat: String { element.storedStyle.secretFormat }
    public var allow: String { element.storedStyle.allow }
    public var prefix: String { element.storedStyle.prefix }
    public var suffix: String { element.storedStyle.suffix }
    public var contentType: String { element.storedStyle.contentType }
    public var rawText: String { element.storedStyle.rawText }
    public var text: String {
        let raw = element.storedStyle.rawText
        if !raw.isEmpty { return raw }
        let s = element.storedStyle.spans
        return s.isNull ? "" : LoomSpans.plainText(s)
    }
    public var spacing: CGFloat? { element.storedStyle.spacing }
    public var align: Value { element.storedStyle.align }
    public var padding: Insets {
        let p = element.storedStyle.padding
        guard element.storedDirection & Element.directionRTL != 0, p.leading != p.trailing else { return p }
        return Insets(top: p.top, leading: p.trailing, bottom: p.bottom, trailing: p.leading)
    }
    public var logicalPadding: Insets { element.storedStyle.padding }
    public var width: CGFloat? { element.storedStyle.width }
    public var height: CGFloat? { element.storedStyle.height }
    public var maxWidth: CGFloat? { element.storedStyle.maxWidth }
    public var maxHeight: CGFloat? { element.storedStyle.maxHeight }
    public var grow: CGFloat { element.storedStyle.grow }
    public var background: ColorRef? { element.storedStyle.background }
    public var foreground: ColorRef? { element.storedStyle.foreground }
    public var cornerRadius: CGFloat { element.storedStyle.cornerRadius }
    public var opacity: CGFloat { element.storedStyle.opacity }
    public var font: FontSpec { element.storedStyle.font }
    public var fontSet: Bool { element.storedStyle.fontSet }
    public var lineLimit: Int { element.storedStyle.lineLimit }
    public var textAlign: Align {
        let a = element.storedStyle.textAlign
        guard element.storedDirection & Element.directionRTL != 0, !element.storedStyle.naturalTextAlignment else { return a }
        return a == .start ? .end : (a == .end ? .start : a)
    }
    public var naturalTextAlignment: Bool { element.storedStyle.naturalTextAlignment }
    public var image: String { element.storedStyle.image }
    public var value: Double { element.storedStyle.value }
    public var onTap: Int32? { element.storedStyle.onTap }
    public var binding: Int32? { element.storedStyle.binding }
    public var hidden: Bool { element.storedStyle.hidden }
    public var clip: Bool { element.storedStyle.clip }
    public var disabled: Bool { element.storedStyle.disabled }
    package var hasMarkup: Bool { !markdown.isEmpty || !spans.isNull }
}

package struct PointerCensus: OptionSet {
    package let rawValue: UInt8
    package init(rawValue: UInt8) { self.rawValue = rawValue }
    package static let hoverColor = PointerCensus(rawValue: 1)
    package static let cursor = PointerCensus(rawValue: 2)
    package static let markupText = PointerCensus(rawValue: 4)
    package static let selectableText = PointerCensus(rawValue: 8)
    package static let textActions = PointerCensus(rawValue: 16)

    init(of e: LoomCore.Element) {
        let style = e.style
        self = []
        if style.hoverColor != nil { insert(.hoverColor) }
        if !style.cursor.isEmpty || e.kind == .stepSlider { insert(.cursor) }
        if style.onTextAction != nil { insert(.textActions) }
        if e.kind == .text {
            if style.hasMarkup { insert(.markupText) }
            if style.selectable { insert(.selectableText) }
        }
    }
}
