import Foundation

public enum NodeKind: UInt8, CaseIterable {
    case vstack = 0
    case hstack = 1
    case zstack = 2
    case text = 3
    case image = 4
    case spacer = 5
    case divider = 6
    case button = 7
    case toggle = 8
    case textField = 9
    case slider = 10
    case progress = 11
    case scroll = 12
    case list = 13
    case grid = 14
    case conditional = 15
    case forEach = 16
    case rect = 17
    case circle = 18
    case group = 19
    case wrap = 20
    case spinner = 21
    case stepSlider = 22
    case media = 23
    case scene3D = 24
    case particles = 25
    case segments = 26
    case fits = 27
    case bind = 28
    case svg = 29
    case hscroll = 30
    case radialProgress = 31
    case infiniteProgress = 32
    case hlist = 33
    case voiceBlob = 34
    case pieChart = 35
    case searchField = 36
    case tokenField = 37
    case fireTimer = 38
    case timePicker = 39
    case colorPicker = 41
    case codeField = 42
    case chart = 43
    case chartPreview = 44
    case chartLegend = 45
    case storyRing = 46
    case keyEntry = 47
    case glassWave = 48

    public static func named(_ name: String) -> NodeKind? {
        switch name {
        case "VStack": return .vstack
        case "HStack": return .hstack
        case "ZStack", "Physics": return .zstack
        case "Text": return .text
        case "Image": return .image
        case "Spacer": return .spacer
        case "Divider": return .divider
        case "Button": return .button
        case "Toggle": return .toggle
        case "TextField": return .textField
        case "Slider": return .slider
        case "Progress", "ProgressBar": return .progress
        case "ScrollView", "Scroll": return .scroll
        case "Pager": return .hscroll
        case "List", "LazyVStack", "LazyGrid", "LazyVGrid": return .list
        case "HList", "LazyHStack": return .hlist
        case "Grid": return .grid
        case "Rect", "Rectangle", "Path", "MetalView", "Tilemap", "Sprite": return .rect
        case "Circle": return .circle
        case "Group": return .group
        case "Wrap", "Flow": return .wrap
        case "Spinner": return .spinner
        case "StepSlider": return .stepSlider
        case "Media": return .media
        case "Scene3D": return .scene3D
        case "Particles": return .particles
        case "Segments", "SegmentedControl": return .segments
        case "ViewThatFits": return .fits
        case "Svg", "SVG": return .svg
        case "RadialProgress": return .radialProgress
        case "InfiniteProgress", "ArcProgress": return .infiniteProgress
        case "VoiceBlob": return .voiceBlob
        case "PieChart": return .pieChart
        case "SearchField": return .searchField
        case "TokenField": return .tokenField
        case "FireTimer": return .fireTimer
        case "TimePicker": return .timePicker
        case "ColorPicker": return .colorPicker
        case "CodeField": return .codeField
        case "Chart": return .chart
        case "ChartPreview": return .chartPreview
        case "ChartLegend": return .chartLegend
        case "StoryRing": return .storyRing
        case "GlassWave": return .glassWave
        case "KeyEntry": return .keyEntry
        default: return nil
        }
    }

    public var isFieldInput: Bool { self == .searchField || self == .tokenField || self == .timePicker || self == .codeField || self == .keyEntry }

    public var isTransparent: Bool { self == .conditional || self == .forEach || self == .group || self == .bind }

    public var isScroll: Bool { self == .scroll || self == .hscroll }
}

public enum PropKey: UInt16, CaseIterable {
    case text = 0
    case spacing = 1
    case align = 2
    case padding = 3
    case paddingH = 4
    case paddingV = 5
    case paddingTop = 6
    case paddingBottom = 7
    case paddingLeading = 8
    case paddingTrailing = 9
    case width = 10
    case height = 11
    case minWidth = 12
    case maxWidth = 13
    case minHeight = 14
    case maxHeight = 15
    case grow = 16
    case background = 17
    case foreground = 18
    case cornerRadius = 19
    case borderColor = 20
    case borderWidth = 21
    case opacity = 22
    case shadow = 23
    case font = 24
    case fontSize = 25
    case fontWeight = 26
    case lineLimit = 27
    case textAlign = 28
    case image = 29
    case value = 30
    case minValue = 31
    case maxValue = 32
    case placeholder = 33
    case columns = 34
    case onTap = 35
    case onChange = 36
    case binding = 37
    case condition = 38
    case items = 39
    case key = 40
    case hidden = 41
    case clip = 42
    case animation = 43
    case offsetX = 44
    case offsetY = 45
    case scale = 46
    case rotation = 47
    case id = 48
    case accessibilityLabel = 49
    case tint = 50
    case transition = 51
    case aspect = 52
    case monospaced = 53
    case strikethrough = 54
    case underline = 55
    case selectable = 56
    case priority = 57
    case disabled = 58
    case pressColor = 59
    case justify = 60
    case onMenu = 61
    case tapOnPress = 62
    case secure = 63
    case limit = 64
    case steps = 65
    case markers = 66
    case markdown = 67
    case onLink = 68
    case accessibilityRole = 69
    case accessibilityValue = 70
    case accessibilityHelp = 71
    case keyframes = 72
    case matchedGeometry = 73
    case onDrag = 74
    case gradient = 75
    case shadowStyle = 76
    case blur = 77
    case rotation3D = 78
    case mask = 79
    case pathData = 80
    case pressScale = 81
    case particles = 82
    case replicate = 83
    case transform = 84
    case anchor = 85
    case blend = 86
    case backdrop = 87
    case stroke = 88
    case dash = 89
    case lineCap = 90
    case lineJoin = 91
    case fillRule = 92
    case speed = 93
    case timeOffset = 94
    case beginTime = 95
    case scrub = 96
    case maskContent = 97
    case compact = 98
    case pixelCenter = 99
    case margin = 100
    case marginH = 101
    case marginV = 102
    case marginTop = 103
    case marginBottom = 104
    case marginLeading = 105
    case marginTrailing = 106
    case lineHeight = 107
    case lineHeightPoints = 108
    case corners = 109
    case borderSides = 110
    case alignSelf = 111
    case svg = 112
    case rasterize = 113
    case onMove = 114
    case hoverColor = 115
    case pressOpacity = 116
    case onLongPress = 117
    case progress = 118
    case lineWidth = 119
    case twist = 120
    case clockwise = 121
    case cancelIcon = 122
    case iconOffset = 123
    case inset = 124
    case spans = 125
    case contentMode = 126
    case crossfade = 127
    case step = 128
    case accessibilityAction = 129
    case onAccessibilityAction = 130
    case counter = 131
    case counterCount = 132
    case counterKerned = 133
    case counterReversed = 134
    case shader = 135
    case sticky = 136
    case reveal = 137
    case onReveal = 138
    case truncation = 139
    case checkmark = 140
    case cutout = 141
    case badge = 142
    case animated = 143
    case force = 144
    case smoothFonts = 145
    case scaleX = 146
    case scaleY = 147
    case colorAnimation = 148
    case contentTransition = 149
    case hardEdges = 150
    case placeholderLines = 151
    case physics = 152
    case body = 153
    case offTint = 154
    case disabledTint = 155
    case rich = 156
    case onSwipe = 157
    case blobs = 158
    case joint = 159
    case onHover = 160
    case allow = 161
    case scene3d = 162
    case node3d = 163
    case preventsCapture = 164
    case panel3d = 165
    case prefix = 166
    case onRemove = 167
    case hold = 168
    case linear = 169
    case playback = 170
    case onScrub = 171
    case fontDesign = 172
    case roll = 173
    case zIndex = 174
    case suffix = 175
    case moveDisabled = 176
    case hoverImage = 177
    case pressImage = 178
    case hoverTint = 179
    case pressTint = 180
    case cursor = 181
    case backface = 182
    case cube = 183
    case onDrop = 184
    case onDropHover = 185
    case dropKinds = 186
    case ceilShares = 187
    case vertical = 188
    case tooltip = 189
    case pager = 192
    case position = 193
    case onPage = 194
    case rowSpacing = 195
    case minCellWidth = 196
    case cellHeight = 197
    case section = 198
    case glassGroup = 199
    case onDoubleTap = 200
    case aboveNatives = 201
    case knob = 202
    case origin = 203
    case onFocus = 204
    case loading = 205
    case chartType = 206
    case series = 207
    case axisX = 208
    case chartRange = 209
    case chartVisible = 210
    case chartOptions = 211
    case onZoom = 212
    case onZoomOut = 213
    case storyRing = 214
    case strikeStyle = 215
    case firstLineIndent = 216
    case loadMore = 217
    case accessibilitySelected = 218
    case game = 219
    case sound = 220
    case audio = 221
    case accessibilityUnclippedFrame = 222
    case onAccessibilityPress = 223
    case overlapping = 224
    case elastic = 225
    case hitThrough = 226
    case stripWheel = 227
    case scrollBinding = 228
    case geometryBinding = 229
    case menuPoint = 230
    case tapPoint = 231
    case onMagnify = 232
    case onRotate = 233
    case onPress = 234
    case onScroll = 235
    case scrollIndicators = 236
    case belowNatives = 237
    case yieldsToControls = 238
    case takesFocus = 239
    case controlled = 240
    case secretField = 241
    case blocksPaging = 242
    case swallowsScroll = 243
    case secretText = 244
    case contentInsets = 245
    case scrollerInsets = 246
    case onLook = 247
    case bendsBottom = 248

    case alphaMorphology = 249

    case pointerTransform = 250

    case sampling = 251
    case pixelSnap = 252
    case dragThreshold = 253
    case focusable = 254
    case onAccessibilityAdjust = 255

    case fontFeatures = 256

    case layoutDirection = 257
    case flipsForRightToLeft = 258

    case busy = 259

    case fit = 260

    case glassSize = 261

    case alignsOverflow = 262

    case onTextAction = 263

    case snapshotSource = 264
    case alongPath = 265
    case longPressDelay = 266

    case onAppear = 267
    case onDisappear = 268

    case embedState = 269

    case symbol = 270
    case kerning = 271
    case glyphRange = 272

    case flightSource = 273
    case flightTarget = 274
    case onFlight = 275

    case changeOf = 276
    case onChangeOf = 277

    case hitShape = 278
    case glassWave = 279
    case holdsFirst = 280
    case grayscale = 281
    case renderingMode = 282
    case greyTint = 283
    case windowPointerPress = 284
    case caretColor = 285
    case secretFormat = 286
    case morphRadius = 287
    case ripple = 288

    case hoverPoint = 289
    case rowHeight = 290
    case contentType = 291
    case rowPin = 292

    static let byName: [String: PropKey] = {
        var r: [String: PropKey] = [:]
        for k in PropKey.allCases where !k.isSlotTarget && k != .menuPoint && k != .tapPoint && k != .hoverPoint && k != .rowHeight && k != .changeOf && k != .onChangeOf && k != .greyTint && k != .secretFormat { r[String(describing: k)] = k }
        r["alignment"] = .align
        r["color"] = .foreground
        r["fill"] = .background
        r["radius"] = .cornerRadius
        r["corner"] = .cornerRadius
        r["action"] = .onTap
        r["isOn"] = .binding
        r["lines"] = .lineLimit
        r["lineBreak"] = .truncation
        r["weight"] = .fontWeight
        r["size"] = .fontSize
        r["design"] = .fontDesign
        r["features"] = .fontFeatures
        r["direction"] = .layoutDirection
        r["label"] = .accessibilityLabel
        r["matched"] = .matchedGeometry
        r["min"] = .minValue
        r["max"] = .maxValue
        r["titles"] = .steps
        r["selected"] = .value
        r["level"] = .value
        r["frameWidth"] = .width
        r["frameHeight"] = .height
        r["help"] = .tooltip
        return r
    }()

    public static func named(_ name: String) -> PropKey? { byName[name] }

    static let valueTagBits: UInt8 = 2
    static let valueTagMask: UInt8 = (1 << valueTagBits) - 1
    static let encodableCount = 1 << (16 - Int(valueTagBits))

    public static var aliases: [String: PropKey] { byName.filter { $0.key != String(describing: $0.value) } }

    public var isInternal: Bool { self == .changeOf || self == .onChangeOf || self == .binding || self == .condition || self == .items || self == .key || isSlotTarget || self == .menuPoint || self == .tapPoint || self == .hoverPoint }

    public var isSlotTarget: Bool { self == .scrollBinding || self == .geometryBinding }

    var overlapping: [PropKey] {
        switch self {
        case .padding, .paddingH, .paddingV, .paddingTop, .paddingBottom, .paddingLeading, .paddingTrailing:
            return [.padding, .paddingH, .paddingV, .paddingTop, .paddingBottom, .paddingLeading, .paddingTrailing]
        case .margin, .marginH, .marginV, .marginTop, .marginBottom, .marginLeading, .marginTrailing:
            return [.margin, .marginH, .marginV, .marginTop, .marginBottom, .marginLeading, .marginTrailing]
        default:
            return []
        }
    }

    public var affectsLayout: Bool {
        switch self {
        case .sampling, .alphaMorphology, .elastic, .hitThrough, .stripWheel, .secretField, .blocksPaging, .swallowsScroll, .controlled, .scrollBinding, .geometryBinding, .menuPoint, .tapPoint, .accessibilityUnclippedFrame, .accessibilitySelected, .reveal, .onReveal, .sticky, .contentMode, .crossfade, .step, .accessibilityAction, .onAccessibilityAction, .corners, .borderSides, .particles, .replicate, .transform, .anchor, .blend, .backdrop, .stroke, .dash, .lineCap, .lineJoin, .fillRule, .speed, .timeOffset, .beginTime, .scrub, .shader, .disabled, .gradient, .shadowStyle, .blur, .rotation3D, .mask, .pathData, .rasterize, .pressColor, .pressScale, .hoverColor, .ripple, .pressOpacity, .onLongPress, .onMenu, .tapOnPress, .onLink, .onTextAction, .limit, .hold, .background, .foreground, .borderColor, .borderWidth, .opacity, .shadow, .cornerRadius, .onTap, .onChange, .binding, .clip, .animation, .offsetX, .offsetY, .scale, .rotation, .id, .accessibilityLabel, .accessibilityRole, .accessibilityValue, .accessibilityHelp, .keyframes, .matchedGeometry, .onDrag, .onMove, .tint, .transition, .strikethrough, .underline, .selectable, .value, .minValue, .maxValue, .scaleX, .scaleY, .colorAnimation, .contentTransition, .physics, .body, .onSwipe, .blobs, .joint, .onHover, .allow, .scene3d, .node3d, .preventsCapture, .panel3d, .onRemove, .linear, .playback, .onScrub, .roll, .zIndex, .moveDisabled, .hoverImage, .pressImage, .hoverTint, .pressTint, .cursor, .backface, .cube, .onDrop, .onDropHover, .dropKinds, .tooltip, .position, .onPage, .section, .glassGroup, .onDoubleTap, .onMagnify, .onRotate, .onPress, .onScroll, .onLook, .scrollIndicators, .belowNatives, .yieldsToControls, .takesFocus, .dragThreshold, .focusable, .onAccessibilityAdjust, .aboveNatives, .knob, .origin, .onFocus, .loading, .chartType, .axisX, .chartRange, .chartVisible, .onZoom, .onZoomOut, .loadMore, .game, .sound, .audio, .flipsForRightToLeft, .busy, .snapshotSource, .hoverPoint:
            return false
        case .longPressDelay:
            return false
        case .onAppear, .onDisappear:
            return false
        case .flightSource, .flightTarget, .onFlight, .rowPin:
            return false
        case .symbol:
            return false
        case .changeOf, .onChangeOf:
            return false
        case .hitShape, .holdsFirst, .grayscale, .renderingMode, .greyTint, .windowPointerPress, .caretColor, .morphRadius:
            return false
        case .secretFormat:
            return true
        default:
            return true
        }
    }
}

public enum PropValue: Hashable {
    case constant(Value)
    case expr(Int32)
    case binding(Int32)
    case action(Int32)
}

public struct Prop: Hashable {
    public var value: PropValue
    public var key: PropKey
    public init(_ key: PropKey, _ value: PropValue) { self.key = key; self.value = value }
}

public struct NodeChildren: RandomAccessCollection, MutableCollection, RangeReplaceableCollection, Hashable, ExpressibleByArrayLiteral, CustomStringConvertible {
    private var list: [Int32]
    private var base: Int32
    private var run: UInt16

    public init() {
        list = []
        base = 0
        run = 0
    }

    public init(_ array: [Int32]) {
        list = []
        base = 0
        run = 0
        guard let first = array.first else { return }
        if array.count <= Int(UInt16.max), Int(first) + array.count - 1 <= Int(Int32.max), NodeChildren.isRun(array, from: first) {
            base = first
            run = UInt16(array.count)
        } else {
            list = array
        }
    }

    init(run first: Int32, count: Int) {
        list = []
        base = first
        run = UInt16(count)
    }

    public init<S: Sequence>(_ elements: S) where S.Element == Int32 {
        self.init(Array(elements))
    }

    public init(arrayLiteral elements: Int32...) {
        self.init(elements)
    }

    private static func isRun(_ array: [Int32], from first: Int32) -> Bool {
        var next = first
        for c in array {
            if c != next { return false }
            next &+= 1
        }
        return true
    }

    public typealias Index = Int
    public typealias Indices = Range<Int>

    @inline(__always)
    public var startIndex: Int { 0 }

    @inline(__always)
    public var endIndex: Int { list.isEmpty ? Int(run) : list.count }

    @inline(__always)
    public var count: Int { list.isEmpty ? Int(run) : list.count }

    @inline(__always)
    public var isEmpty: Bool { list.isEmpty && run == 0 }

    @inline(__always)
    public func index(after i: Int) -> Int { i + 1 }

    @inline(__always)
    public func index(before i: Int) -> Int { i - 1 }

    public subscript(position: Int) -> Int32 {
        @inline(__always) get {
            if list.isEmpty {
                precondition(position >= 0 && position < Int(run), "Index out of range")
                return base + Int32(position)
            }
            return list[position]
        }
        set {
            materialize()
            list[position] = newValue
        }
    }

    public var array: [Int32] {
        list.isEmpty ? (0..<Int(run)).map { base + Int32($0) } : list
    }

    private mutating func materialize() {
        guard list.isEmpty, run > 0 else { return }
        list = array
        base = 0
        run = 0
    }

    public mutating func append(_ newElement: Int32) {
        if list.isEmpty {
            if run == 0 {
                base = newElement
                run = 1
                return
            }
            if run < UInt16.max, base &+ Int32(run) == newElement, base < Int32.max - Int32(run) {
                run += 1
                return
            }
            materialize()
        }
        list.append(newElement)
    }

    public mutating func replaceSubrange<C: Collection>(_ subrange: Range<Int>, with newElements: C) where C.Element == Int32 {
        var a = array
        a.replaceSubrange(subrange, with: newElements)
        self = NodeChildren(a)
    }

    public mutating func reserveCapacity(_ n: Int) {}

    public static func == (a: NodeChildren, b: NodeChildren) -> Bool {
        if a.list.isEmpty && b.list.isEmpty { return a.run == b.run && (a.run == 0 || a.base == b.base) }
        return a.elementsEqual(b)
    }

    public func hash(into h: inout Hasher) {
        h.combine(count)
        for c in self { h.combine(c) }
    }

    public var description: String { array.description }
}

public struct Node: Hashable {
    public var props: [Prop]
    public var children: NodeChildren
    public var kind: NodeKind
    public var locals: UInt8
    public init(kind: NodeKind, props: [Prop] = [], children: [Int32] = [], locals: UInt8 = 0) {
        self.kind = kind
        self.props = props
        self.children = NodeChildren(children)
        self.locals = locals
    }

    public init(kind: NodeKind, props: [Prop] = [], children: NodeChildren, locals: UInt8 = 0) {
        self.kind = kind
        self.props = props
        self.children = children
        self.locals = locals
    }

    public func prop(_ key: PropKey) -> PropValue? {
        for p in props where p.key == key { return p.value }
        return nil
    }
}

public struct StateSlot: Hashable {
    public var name: String
    public var initial: Value
    public init(name: String, initial: Value) { self.name = name; self.initial = initial }
}

public struct LoomAwaitBranch: Hashable {
    public let function: Int32
    public let args: [Int32]

    public init(function: Int32, args: [Int32]) {
        self.function = function
        self.args = args
    }
}

public enum ActionOp: Hashable {
    case set(slot: Int32, expr: Int32)
    case append(slot: Int32, expr: Int32)
    case remove(slot: Int32, index: Int32)
    case toggle(slot: Int32)
    case emit(name: String, args: [Int32])
    case setField(slot: Int32, index: Int32, field: String, expr: Int32)
    case animate(duration: Int32, ops: [ActionOp])
    case timer(kind: LoomTimerKind, key: Int32?, delay: Int32, target: LoomTimerTarget, ops: [ActionOp])
    case cancelTimer(expr: Int32)
    case ifElse(cond: Int32, then: [ActionOp], otherwise: [ActionOp])
    case host(function: Int32, args: [Int32])
    case bind(expr: Int32)
    case setLocal(index: Int32, expr: Int32)
    case setIndex(slot: Int32, index: Int32, expr: Int32)
    indirect case awaitHost(function: Int32, args: [Int32], timeout: Int32, resultLocal: Int32, resume: Int32, catchLocal: Int32, onError: Int32)
    case awaitGroup(race: Bool, branches: [LoomAwaitBranch], timeout: Int32, resultLocal: Int32, resume: Int32, catchLocal: Int32, onError: Int32)
    case jump(action: Int32)
}

public struct Handler: Hashable {
    public var name: String
    public var parameters: Int
    public var action: Int32
    public init(name: String, parameters: Int, action: Int32) {
        self.name = name
        self.parameters = parameters
        self.action = action
    }
}

public struct Source: Hashable {
    public var slot: Int32
    public var function: Int32
    public var args: [Int32]
    public init(slot: Int32, function: Int32, args: [Int32]) {
        self.slot = slot
        self.function = function
        self.args = args
    }
}

public struct Action: Hashable {
    public var ops: [ActionOp] { didSet { isAsync = exclusive || Action.containsV7(ops) } }
    public var exclusive: Bool { didSet { isAsync = exclusive || Action.containsV7(ops) } }
    public private(set) var isAsync: Bool
    public var usesV7: Bool { isAsync }

    public init(ops: [ActionOp], exclusive: Bool = false) {
        self.ops = ops
        self.exclusive = exclusive
        self.isAsync = exclusive || Action.containsV7(ops)
    }

    init(ops: [ActionOp], exclusive: Bool, usesV7: Bool) {
        self.ops = ops
        self.exclusive = exclusive
        self.isAsync = usesV7
    }

    private static func containsV7(_ ops: [ActionOp]) -> Bool {
        for op in ops {
            switch op {
            case .awaitHost, .awaitGroup, .jump: return true
            case let .animate(_, inner): if containsV7(inner) { return true }
            case let .ifElse(_, t, o): if containsV7(t) || containsV7(o) { return true }
            case let .timer(_, _, _, _, inner): if containsV7(inner) { return true }
            default: break
            }
        }
        return false
    }
}

struct LoomSlotIndex: Hashable {
    static let linearLimit = 12
    let names: [String: Int]?

    init(_ state: [StateSlot]) {
        guard state.count > LoomSlotIndex.linearLimit else {
            names = nil
            return
        }
        var d: [String: Int] = [:]
        d.reserveCapacity(state.count)
        for (i, s) in state.enumerated() where d[s.name] == nil { d[s.name] = i }
        names = d
    }

    static func == (a: LoomSlotIndex, b: LoomSlotIndex) -> Bool { true }
    func hash(into h: inout Hasher) {}
}

final class LoomDocumentFacts {
    private let lock = NSLock()
    private var tooltips: Set<Int32>?
    private var tooltipsKnown = false
    private var scans = 0

    func tooltipNodes(_ find: () -> Set<Int32>?) -> Set<Int32>? {
        lock.lock()
        defer { lock.unlock() }
        if tooltipsKnown { return tooltips }
        scans += 1
        tooltips = find()
        tooltipsKnown = true
        return tooltips
    }

    var tooltipScans: Int {
        lock.lock()
        defer { lock.unlock() }
        return scans
    }

    private var appearances: Bool?
    private var appearanceScanCount = 0

    var appearanceScans: Int {
        lock.lock()
        defer { lock.unlock() }
        return appearanceScanCount
    }

    private var targets: Bool?
    private var pins: Bool?

    func rowPins(_ find: () -> Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let pins { return pins }
        let found = find()
        pins = found
        return found
    }

    func flightTargets(_ find: () -> Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let targets { return targets }
        let found = find()
        targets = found
        return found
    }

    private var memos: [String: Any] = [:]

    func memo<T>(_ key: String, _ make: () -> T) -> T {
        lock.lock()
        if let known = memos[key] as? T {
            lock.unlock()
            return known
        }
        lock.unlock()
        let made = make()
        lock.lock()
        memos[key] = made
        lock.unlock()
        return made
    }

    func appearanceHandlers(_ find: () -> Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let appearances { return appearances }
        appearanceScanCount += 1
        let found = find()
        appearances = found
        return found
    }
}

struct LoomDocumentFactsBox: Hashable {
    let facts = LoomDocumentFacts()

    static func == (a: LoomDocumentFactsBox, b: LoomDocumentFactsBox) -> Bool { true }
    func hash(into h: inout Hasher) {}
}

public struct Document: Hashable {
    public static let magic: [UInt8] = Array("LOOM".utf8)
    public static let formatVersion: UInt16 = 10

    public var title: String
    public var state: [StateSlot] { didSet { slotIndex = LoomSlotIndex(state) } }
    private var slotIndex: LoomSlotIndex
    public var exprs: [Expr] { didSet { facts = LoomDocumentFactsBox() } }
    public var actions: [Action] { didSet { hasAsyncActions = actions.contains(where: \.isAsync) } }
    private(set) var hasAsyncActions: Bool
    public var nodes: [Node] { didSet { facts = LoomDocumentFactsBox() } }
    public var root: Int32 { didSet { facts = LoomDocumentFactsBox() } }
    private var facts = LoomDocumentFactsBox()
    public var functions: [String]
    public var handlers: [Handler]
    public var sources: [Source]
    public var meta: LoomRecord
    public var vectors: [LoomVector]
    private var symbolSlot = LoomDebugSymbolSlot()
    public var symbols: LoomDebugSymbols? {
        get { symbolSlot.symbols }
        set { symbolSlot.symbols = newValue }
    }

    public init(title: String = "", state: [StateSlot] = [], exprs: [Expr] = [], actions: [Action] = [], nodes: [Node] = [], root: Int32 = 0, functions: [String] = [], handlers: [Handler] = [], sources: [Source] = [], meta: LoomRecord = LoomRecord(), vectors: [LoomVector] = []) {
        self.vectors = vectors
        self.sources = sources
        self.meta = meta
        self.functions = functions
        self.handlers = handlers
        self.title = title
        self.state = state
        self.slotIndex = LoomSlotIndex(state)
        self.exprs = exprs
        Expr.link(&self.exprs)
        self.actions = actions
        self.hasAsyncActions = actions.contains(where: \.isAsync)
        self.nodes = nodes
        self.root = root
    }

    var cacheIdentity: LoomDocumentFacts { facts.facts }

    package var identityToken: AnyObject { facts.facts }

    package func memoized<T>(_ key: String, _ make: () -> T) -> T {
        facts.facts.memo(key, make)
    }

    package var tooltipNodes: Set<Int32>? {
        facts.facts.tooltipNodes { findTooltipNodes() }
    }

    package var tooltipNodeScans: Int { facts.facts.tooltipScans }

    package var hasAppearanceHandlers: Bool {
        facts.facts.appearanceHandlers { nodes.contains { node in node.props.contains { $0.key == .onAppear || $0.key == .onDisappear } } }
    }

    package var appearanceHandlerScans: Int { facts.facts.appearanceScans }

    package var hasRowPins: Bool {
        facts.facts.rowPins { nodes.contains { node in node.props.contains { $0.key == .rowPin } } }
    }

    package var hasFlightTargets: Bool {
        facts.facts.flightTargets { nodes.contains { node in node.props.contains { $0.key == .flightTarget } } }
    }

    private func findTooltipNodes() -> Set<Int32>? {
        guard nodes.contains(where: { $0.prop(.tooltip) != nil }) else { return nil }
        var visited = Set<Int32>()
        var found = Set<Int32>()
        func visit(_ index: Int32) {
            guard index >= 0, Int(index) < nodes.count, visited.insert(index).inserted else { return }
            let node = nodes[Int(index)]
            for child in node.children { visit(child) }
            if node.prop(.tooltip) != nil || node.children.contains(where: { found.contains($0) }) {
                found.insert(index)
            }
        }
        visit(root)
        return found.isEmpty ? nil : found
    }

    public func slot(named name: String) -> Int? {
        if let names = slotIndex.names { return names[name] }
        return state.firstIndex { $0.name == name }
    }

    public var secretSlots: Set<Int> {
        var out = Set<Int>()
        for n in nodes where n.kind == .textField {
            var slot: Int32?
            var secure = false
            for p in n.props {
                switch (p.key, p.value) {
                case let (.binding, .binding(s)): slot = s
                case let (.secure, .constant(v)): secure = secure || v.isTruthy
                case (.secure, _): secure = true
                default: break
                }
            }
            if secure, let s = slot, s >= 0, Int(s) < state.count { out.insert(Int(s)) }
        }
        return out
    }
}

extension Document {
    public var hasKeyFields: Bool { nodes.contains { $0.kind == .timePicker || $0.kind == .codeField || $0.kind == .keyEntry } }

    public var keyedListSlots: [LoomKeyedListSlot] {
        guard !nodes.isEmpty, root >= 0, Int(root) < nodes.count else { return [] }
        struct Candidate {
            var extractor: ListKeyExtractor
            var hasLazy: Bool
            var conflicted: Bool
        }
        var candidates: [ListTarget: Candidate] = [:]
        var order: [ListTarget] = []

        func parseTarget(_ node: Node) -> ListTarget? {
            guard case let .expr(x)? = node.prop(.items), x >= 0, Int(x) < exprs.count else { return nil }
            return ListTarget.from(expr: exprs[Int(x)], slotLimit: state.count)
        }

        func visit(_ id: Int32, inLazy: Bool, depth: Int) {
            guard depth < 128, id >= 0, Int(id) < nodes.count else { return }
            let node = nodes[Int(id)]
            if node.kind == .forEach {
                if let target = parseTarget(node) {
                    if let extractor = ListKeyExtractor.pure(node: node, exprs: exprs) {
                        if var existing = candidates[target] {
                            if existing.extractor != extractor {
                                existing.conflicted = true
                            }
                            if inLazy { existing.hasLazy = true }
                            candidates[target] = existing
                        } else {
                            order.append(target)
                            candidates[target] = Candidate(extractor: extractor, hasLazy: inLazy, conflicted: false)
                        }
                    } else {
                        if var existing = candidates[target] {
                            existing.conflicted = true
                            candidates[target] = existing
                        } else {
                            order.append(target)
                            candidates[target] = Candidate(extractor: .identity, hasLazy: false, conflicted: true)
                        }
                    }
                }
                for c in node.children { visit(c, inLazy: false, depth: depth + 1) }
                return
            }
            let childLazy: Bool
            if node.kind == .list || node.kind == .hlist {
                childLazy = true
            } else if node.kind.isTransparent {
                childLazy = inLazy
            } else {
                childLazy = false
            }
            for c in node.children { visit(c, inLazy: childLazy, depth: depth + 1) }
        }

        visit(root, inLazy: false, depth: 0)
        var out: [LoomKeyedListSlot] = []
        for target in order {
            guard let c = candidates[target], !c.conflicted, c.hasLazy else { continue }
            out.append(LoomKeyedListSlot(slot: target.slot, slotName: state[target.slot].name, field: target.field, keyPath: c.extractor.keyPath, isLazy: true, extractor: c.extractor))
        }
        return out
    }
}
