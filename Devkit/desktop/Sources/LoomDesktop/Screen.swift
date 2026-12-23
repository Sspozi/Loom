import CLoomHost
import Foundation
import LoomCompiler
import LoomCore
import LoomCoreAnimation
#if os(Linux) || os(Windows)
import LoomAudio
#endif

final class Screen: LoomRuntimeDelegate, LoomFrameDriver {
    private lazy var session = open()
    private let scrollActions = ScrollActions()
    let overlayEffects = OverlayEffects()
    private lazy var focusedFieldSlot = document.slot(named: "$focusedField")
    let document: Document
    private let state: [String: Value]
    private let libraries: LoomLibraries
    let rightToLeft: Bool
    let clock: Clock
    private let mock: Mock
    private let environment: Environment
    let type: Typesetter
    let images: Images
    let painter: Painter
    private var laidOutGlass: GlassBackend?
    var pressingGlass: Element?
    var segmenting: Element?
    var stepping: Element?
    weak var hoveredSegments: Element?
    private var theme: Palette
    private var chosenTheme: (() throws -> Palette)?
    private var tokenState: Value?
    private let shade: String?
    private(set) var background = Ink.clear
    private var updates: [String: Value]
    private(set) var size: CGSize
    private var pointer: CGPoint?
    private let hoverHandler = LoomHoverHandler(keepsElement: true)
    private var cursorChecks = CursorChecks()
    private weak var pressedSpoiler: Element?
    private var pressedLink: (Element, String)?
    private let drops = LoomDropSession(LoomDropContents(kinds: DropKinds.files))
    private var dropTargets: [Element] { drops.elements }
    var files: [String] {
        get { drops.contents.files }
        set { drops.contents = LoomDropContents(kinds: DropKinds.files, files: newValue) }
    }
    private var pressStart = CGPoint.zero
    private(set) var travel: LoomPressTravel?
    private var buttonPressCancelled = false
    private weak var pinched: Element?
    private var pinchedChild: Screen?
    private var pinchPoint = CGPoint.zero
    private(set) var pressedAt = CGPoint.zero
    private(set) var menuPoint = CGPoint.zero
    static var isWindowActive: () -> Bool = loom_host_active
    var wasActive = false
    private var pressedPoint = CGPoint.zero
    private var drag: Element?
    private var adjusted: TimeEntry?
    private var scrubbed: (element: Element, action: Int32)?
    private var knobGrab: CGPoint?
    private var scrubHover: (element: Element, value: Double)?
    private var gesture: DragGesture?
    private var pressing: HeldView?
    private var pressedToken: (hit: TokenList.Hit, keepsFocus: Bool)?
    private var passed = false
    private var selecting = false { didSet { if !selecting { cancelDragScroll() } } }
    private var cancelDragScroll: () -> Void = {}
    private var pressedWord: Range<Int>?
    private var pressClicks = 1
    private var hoveredRows = 0
    private var composed: (text: String, session: UInt64)?
    private var selectingText = false
    private var selectionGrew = false
    private var clearing = false
    private var legendPress: ChartLegendPress?
    private var traced = ""
    private var longPress: (() -> Void)?
    let tooltips: Tooltips
    private static var sessions: UInt32 = 0
    var scrollRouter = ScrollRouter()
    var glideOwner: GlideOwner?
    var scrollRoute = LoomScrollRoute()
    var titleWheel = TitleWheel()
    var scrollPoint = CGPoint.zero
    var cancelScrollEnd: () -> Void = {}
    var pageSwipes: [ObjectIdentifier: PageSwipe] = [:]
    var slides: [ObjectIdentifier: Slide] = [:]
    var elasticEdge: ElasticEdge?
    var landed = false
    weak var documentLiveScroll: Element?
    var documentLiveScrollOffset: CGFloat = 0
    var cancelLiveEnd: () -> Void = {}
    private var swipePress = false
    private var shown = false
    private var drawing = false
    private weak var frameRoot: Screen?
    private var frameNumber: UInt64 = 0
    private(set) var scale = 1.0
    let themeListeners = LoomThemeListeners()
    struct Described: Hashable { let id: UInt64, part: UInt32 }
    var described: [Described: Access.Node] = [:]
    private let loadMore = LoomLoadMoreTracker()
    private var unrevealed: Element?
    private(set) weak var focused: Element?
    private var wantedFocus: (id: String, selectAll: Bool)?
    private weak var leaving: Field?
    var nested: [String: Screen] = [:]
    private(set) weak var parent: Screen?
    private weak var hostElement: Element?
    private var layoutOriginAtPaint = CGPoint.zero
    private var hoveredChild: Screen?
    private var childPointer = CGPoint.zero
    private weak var pressedChild: Screen?
    private weak var secondaryChild: Screen?
    private weak var draggedChild: Screen?
    private(set) var placement = Affine()
    var embedded: ((String) -> Screen?)?
    var emitted: ((String, [Value]) -> Bool)?
    var onFieldSync: ((Field?, Bool) -> Void)?
    var typed: ((String, String, Int) -> Void)?
    var pressed: ((String, String, Range<Int>) -> Bool)?
    var submitted: ((String, String) -> Void)?
    var opened: ((String) -> Void)?
    #if os(Linux) || os(Windows)
    private(set) lazy var sound = LoomAudioPlugin.applies(to: document) ? LoomAudioPlugin(view: self) : nil
    #endif
    var resized: ((CGSize) -> Void)?
    let title: String
    let initialSize: CGSize
    private(set) var fixtureSteps: [Options.Step] = []

    var runtime: LoomRuntime { session.runtime }

    init(_ options: Options, state extra: [String: Value] = [:], host: ScreenLibraries? = nil) throws {
        guard let screenURL = options.screen else { throw Failure(Options.usage) }
        let prelude = try Prelude.cached(options.prelude)
        let scenario = try Scenario(options.mock, name: options.scenario)
        chosenTheme = { try Self.palette(options, mockTheme: scenario.theme) }
        theme = try Self.palette(options, mockTheme: scenario.theme)
        images = try Images(icons: options.icons, media: options.media)
        environment = try Environment(options.strings)
        for (key, value) in scenario.strings { environment.strings[key] = value.text }
        let source = try String(contentsOf: screenURL, encoding: .utf8)
        let file = screenURL.standardizedFileURL.resolvingSymlinksInPath()
        let folder = file.deletingLastPathComponent()
        do {
            document = try LoomCompiler.compile(source, prelude: prelude.text.isEmpty ? nil : prelude.text, libraries: prelude.libraries,
                                                resources: LoomSVG.fileResolver(base: folder), modules: LoomScreenBuild.moduleFiles(root: LoomScreenBuild.moduleRoot(from: folder)), sourceID: file.path)
        } catch let error as CompileError {
            throw Failure("\(error.file ?? file.path):\(error.line):\(error.column): \(error.message)")
        }
        clock = Clock()
        tooltips = Tooltips(clock)
        mock = Mock(scenario.libraries, clock: clock)
        type = Typesetter(palette: theme, images: images)
        painter = Painter(type: type, images: images, clock: clock, document: document)
        environment.type = type
        let images = images
        environment.sizes = { images.size($0) }
        environment.symbols = { images.drawsSymbol($0) }
        images.prepare(document.constantImageNames)
        state = scenario.state.merging(extra) { $1 }
        libraries = (host ?? mock).libraries(prelude.libraries, for: document)
        rightToLeft = scenario.rightToLeft
        updates = options.isFixture ? [:] : scenario.update
        shade = options.background ?? document.meta["background"]?.asString
        title = options.title ?? (document.title.isEmpty ? screenURL.deletingPathExtension().lastPathComponent : document.title)
        initialSize = options.size ?? Self.size(scenario, document, isFixture: options.isFixture)
        size = initialSize
        painter.nativeControls = prelude.nativeControls
        painter.isFixture = options.isFixture
        fixtureSteps = options.isFixture ? try scenario.steps() : []
        painter.changingNodes = document.contentTransitionNodes
        dress(nil)
    }

    init(document: Document, title: String, size: CGSize, state: [String: Value], rightToLeft: Bool = false) throws {
        theme = try Palette(file: nil, name: "Day")
        images = try Images(icons: nil, media: nil)
        environment = try Environment(nil)
        clock = Clock()
        tooltips = Tooltips(clock)
        mock = Mock([:], clock: clock)
        type = Typesetter(palette: theme, images: images)
        painter = Painter(type: type, images: images, clock: clock, document: document)
        environment.type = type
        shade = document.meta["background"]?.asString
        (self.document, self.title, self.state, libraries, self.rightToLeft, updates) = (document, title, state, .standard, rightToLeft, [:])
        (self.size, initialSize) = (size, size)
        painter.changingNodes = document.contentTransitionNodes
        dress(nil)
    }

    private static func size(_ scenario: Scenario, _ document: Document, isFixture: Bool) -> CGSize {
        func side(_ name: String, _ chosen: Double?, _ usual: Double) -> Double {
            chosen ?? (isFixture ? document.meta[name]?.asDouble.flatMap { (1...2048).contains($0) ? $0 : nil } : nil) ?? usual
        }
        return CGSize(width: side("width", scenario.width, isFixture ? 400 : 420), height: side("height", scenario.height, 700))
    }

    func change(_ animation: Double, _ body: (LoomRuntime) -> Void) {
        if animation > 0 { runtime.animateNextFlush(animation) }
        body(runtime)
    }

    func setSecretText(_ text: String?, for name: String) {
        guard !name.isEmpty, type.setSecret(text, for: name) else { return }
        func relayout(_ e: Element) {
            if e.kind == .text, e.style.secretText == name { e.invalidateLayout() }
        }
        relayout(runtime.root)
        runtime.root.forEachDescendant(relayout)
        loom_host_redraw()
    }

    func count(_ slot: String) -> Int { runtime.value(of: slot)?.asList?.count ?? 0 }

    private static func palette(_ options: Options, mockTheme: String?) throws -> Palette {
        if SystemTheme.isDark, let dark = try? Palette(file: options.theme, name: options.resolvedTheme(mockTheme: mockTheme, systemIsDark: true)) { return dark }
        return try Palette(file: options.theme, name: options.resolvedTheme(mockTheme: mockTheme))
    }

    func followSystemTheme() {
        guard let palette = try? chosenTheme?(), palette.isDark != theme.isDark else { return }
        theme = palette
        dress(tokenState)
        loom_host_redraw()
    }

    func repaint(dark: Bool) {
        guard let palette = try? Palette(file: nil, name: dark ? "Night" : "Day") else { return }
        theme = palette
        dress(tokenState)
    }

    private func dress(_ state: Value?) {
        tokenState = state
        var palette = theme
        palette.apply(tokens: [document.meta["tokens"], state])
        type.palette = palette
        background = shade == "clear" ? palette.ink(.token("background"), "background") : palette.ink(shade.flatMap { ColorRef(string: $0) }, "background")
        themeListeners.notify()
    }

    private func open() -> LoomLayoutSession {
        let images = images, clock = clock
        let state = rightToLeft ? state.merging(["env.rtl": .bool(true)]) { $1 } : state
        let installed = overlayEffects.install(in: scrollActions.install(in: libraries, for: document), for: document)
        let made = LoomLayoutSession(document: document, state: SystemDisplay.settings.seeded(state, for: document), measurer: type, environment: environment, libraries: installed, trust: .app, visibleRowsOnly: true,
                                     imageSizes: { images.size($0) })
        made.engine.rightToLeft = rightToLeft
        made.runtime.actionTimerClock = { kind, seconds, fire in clock.timer(kind, seconds, fire) }
        made.runtime.delegate = self
        SystemDisplay.adopt(made.runtime, given: state)
        painter.swipes.perform = { [weak runtime = made.runtime] in runtime?.perform(action: $0, on: $1, arguments: $2) }
        painter.swipes.reducesMotion = { [weak self] in self?.reducesMotion ?? false }
        made.runtime.activateSources()
        return made
    }

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        if let emitted, emitted(name, args) { return }
        Log.note("event \(name)(\(args.map(\.text).joined(separator: ", ")))")
    }

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) { loom_host_redraw() }

    func loomFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void {
        loom_host_redraw()
        let id = clock.frames.add(maxFps: maxFps, initialTimestamp: drawing ? clock.advanced : nil, tick: tick)
        return { [weak clock] in clock?.frames.remove(id) }
    }

    func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}

    func frame(_ size: CGSize, scale: Double, time: Double, on canvas: Canvas = Canvas()) {
        frame(size, scale: scale, time: time, on: canvas, rootScreen: self, number: frameNumber &+ 1)
    }

    private func frame(_ size: CGSize, scale: Double, time: Double, on canvas: Canvas, rootScreen: Screen, number: UInt64) {
        let resumingFrames = frameRoot !== rootScreen || number &- frameNumber > 1
        frameRoot = rootScreen
        frameNumber = number
        if size != self.size || !shown { resized?(size) }
        if size != self.size {
            painter.hostMenu?.fit(in: size)
            if let menu = painter.menu, menu.frame.maxX > size.width || menu.frame.maxY > size.height { painter.menu = nil }
        }
        var canvas = canvas
        canvas.scale = scale
        self.size = size
        shown = true
        drawing = true
        defer { drawing = false }
        if scale != self.scale {
            self.scale = scale
            themeListeners.notify()
        }
        painter.embed = embedded.map { find in { [weak self, weak rootScreen] name, element, canvas, rect, radii in
            guard let self, let rootScreen, let child = find(name) else { return false }
            self.nested[name] = child
            child.parent = self
            child.hostElement = element
            child.layoutOriginAtPaint = self.window(element).apply(.zero)
            let shift = Affine.translation(Double(rect.minX), Double(rect.minY))
            child.placement = shift.then(canvas.place)
            canvas.clipping(rect, radii) { inner in
                var inner = inner
                inner.t = shift.then(canvas.t)
                child.frame(rect.size, scale: scale, time: time, on: inner, rootScreen: rootScreen, number: number)
            }
            return true
        } }
        clock.advance(to: time, resumingFrames: resumingFrames)
        type.spoilers.time = time
        type.sweep()
        session.engine.scale = CGFloat(scale)
        painter.dustLimit = runtime.trust == .untrusted ? 300 : nil
        painter.trusted = runtime.trust == .app
        painter.silhouetteLimit = AlphaMorphologyPlan.limit(blur: 64, trust: runtime.trust)
        painter.scale = CGFloat(scale)
        for (name, value) in updates { runtime.set(name, value) }
        updates = [:]
        keepElements()
        let backend = GlassSetting.active
        if backend != laidOutGlass {
            if laidOutGlass != nil { runtime.invalidateAllLayout() }
            laidOutGlass = backend
        }
        if parent == nil { GlassSetting.report() }
        stepSlides(at: time)
        stepEdge()
        var root = session.layout(in: size)
        let scrolling = scrollActions.update(self, session: session, size: size, time: time)
        if followBar() { root = session.layout(in: size) }
        if let e = unrevealed {
            unrevealed = nil
            if e === painter.field?.element || e === painter.timeEntry?.element || e === focused {
                reveal(e, pages: false)
                root = session.layout(in: size)
            }
        }
        for _ in 0..<4 {
            let appeared = session.runAppearanceHandlers(), cleared = clearQueries(), measured = runtime.publishGeometry(feedback: .heldUntilSettled)
            guard appeared || cleared || measured else { break }
            root = session.layout(in: size)
        }
        if let field = leaving {
            leaving = nil
            if painter.field === field {
                focus(nil)
                root = session.layout(in: size)
            }
        }
        if let wanted = wantedFocus {
            wantedFocus = nil
            if focusField(wanted.id, selectAll: wanted.selectAll) { root = session.layout(in: size) }
        }
        if startSlides(at: time) { root = session.layout(in: size) }
        checkReorder()
        if let e = focused, !LoomFocusTraversal.isVisible(e, in: runtime, forTab: false) { focused = nil }
        if let e = drag, (e.parent == nil && e !== root) || e.style.disabled || isBusy(e),
           e.kind == .colorPicker || e.kind == .stepSlider || SeekBar.hasKnob(e) { drag = nil }
        if let choice = painter.stepChoice, choice.element !== drag, !choice.holds(at: clock.now) { painter.stepChoice = nil }
        if let pressed = painter.pressed, pressed.kind == .button, pressed.style.disabled {
            cancelLongPress()
            painter.pressed = nil
            buttonPressCancelled = true
        }
        if let e = painter.presses.target ?? painter.ripples.target, e.style.disabled || isBusy(e) { endPress() }
        if let selection = painter.selection {
            let e = selection.element
            if !fieldIsVisible(e) || e?.style.selectable != true || e.map({ type.placed($0).text }) != selection.text { painter.selection = nil }
        }
        if let field = painter.field {
            if field.element.map(Field.opens) == false || !fieldIsVisible(field.element) {
                focus(nil)
            } else {
                let changed = field.sync()
                reveal(field, always: changed)
                if changed { onFieldSync?(field, false) }
            }
        }
        adjusted = nil
        if let entry = painter.timeEntry {
            if let e = entry.element, isShown(e), !e.style.disabled { entry.sync(e) } else { focus(nil) }
        }
        let tokens = document.meta["tokensState"]?.asString.flatMap { runtime.value(of: $0) }
        if tokens != tokenState {
            dress(tokens)
            if !themeListeners.isEmpty { root = session.layout(in: size) }
        }
        let swiping = painter.swipes.update(root: root)
        if parent == nil {
            GlassHost.size = size
            GlassHost.scale = scale
            GlassClock.frame(time)
        }
        painter.time = time
        painter.media = clock.media
        painter.reducesMotion = reducesMotion
        painter.tilts.pointer = pointer
        painter.tilts.scale = scale
        painter.focusRing = focused == nil ? nil : { [weak self] in self?.focusRing }
        overlayEffects.start(limit: OverlayEffectPlan.limit(for: runtime.trust), rightToLeft: self.rightToLeft, still: reducesMotion) { [unowned self] in elementFrame($0) }
        painter.overlays = overlayEffects.count == 0 ? nil : { [unowned self] canvas in overlayEffects.draw(at: time) { painter.overlay($0, canvas, $1, $2) } }
        nested = [:]
        painter.settleToggles()
        let wake = painter.paint(root, size: size, background: background, on: canvas)
        if parent == nil { closeStaleMenu() }
        if parent == nil, painter.hostMenu == nil, let tip = tooltip { painter.paint(tooltip: tip.text, at: tip.at, in: size, on: canvas) }
        let rowsChanged = hoveredRows != session.rowGeneration || landed
        hoveredRows = session.rowGeneration
        landed = false
        if let child = hoveredChild, !nested.values.contains(where: { $0 === child }) {
            exitChild(at: nil)
            hoverAfterScroll(childPointer)
        } else if let pointer {
            if rowsChanged || hoverHandler.element.map(hoverUnavailable) == true { hoverAfterScroll(pointer) }
        }
        if let child = pinchedChild, !nested.values.contains(where: { $0 === child }) { cancelPinch() }
        if let child = pressedChild, !nested.values.contains(where: { $0 === child }) {
            child.cancelReorder()
            child.releaseBar()
        }
        if hoveredChild == nil, let pointer {
            let drawsAgainSoon = swiping || scrolling || !slides.isEmpty || [wake, painter.paced].contains { $0.map { $0 <= 1.0 / 30 } == true }
            if cursorChecks.isDue(at: pointer, time: time, drawsAgainSoon: drawsAgainSoon) { cursor() }
        }
        publish()
        if parent == nil {
            loom_host_shield(showsGuarded)
            describe()
        }
        #if os(Linux) || os(Windows)
        sound?.didRender()
        #endif
        for e in painter.fireTimers { for event in FireTimer.of(e).events(e, at: painter.wall()) { if let action = e.style.onChange { runtime.perform(action: action, on: e, arguments: [.string(event.rawValue)]) } } }
        for (e, event) in painter.mediaPlayers.takeEvents() { if let action = e.style.onChange { runtime.perform(action: action, on: e, arguments: [event]) } }
        for then in overlayEffects.takeFinished() { then() }
        loadMore.check(runtime) { _ = runtime.handle("loadMore", [.string($0)]) }
        let due = clock.next.map { max(0, $0 - time) }
        if let next = [wake, due, swiping || scrolling || !slides.isEmpty || elasticEdge?.isHeld == false ? 1.0 / 60 : nil].compactMap({ $0 }).min() { loom_host_wake(next) }
        if let paced = painter.paced { loom_host_pace(paced) }
    }

    var showsGuarded: Bool { painter.showsGuarded || nested.values.contains(where: \.showsGuarded) }

    private func keepElements() {
        gesture?.follow(in: runtime)
        pressing?.follow(in: runtime)
        session.keptElements = keptElements
    }

    private var keptElements: [Element] {
        [painter.field?.element, focused, painter.selection?.element, painter.timeEntry?.element, painter.stepChoice?.element, pinched, painter.pressed, pressing?.element, drag, gesture?.element, painter.reorder?.row, painter.bar.held, hoverHandler.element, scrubbed?.element, scrubHover?.element].compactMap { $0 } + dropTargets + painter.swipes.elements + scrollActions.keptTargets
    }

    func isBusy(_ e: Element) -> Bool { runtime.hasBusy && e.isInBusySubtree }

    func hit(_ p: CGPoint, _ match: (Element) -> Bool) -> (element: Element, local: CGPoint)? {
        guard let found = hit(runtime.root, p, { e, _ in match(e) }), !isBusy(found.element) else { return nil }
        return found
    }

    func barHits(at p: CGPoint) -> ScrollBar.Hits {
        var hits = ScrollBar.Hits()
        _ = hit(runtime.root, p) { hits.found($0, $1) }
        return hits
    }

    private func hitChildren(_ e: Element, _ p: CGPoint, _ match: (Element, CGPoint) -> Bool) -> (element: Element, local: CGPoint)? {
        if painter.showsPlainly(e) {
            for child in e.children.reversed() {
                let look = painter.look(child)
                if !look.skipped, let found = hit(child, look, p, match) { return found }
            }
            return nil
        }
        for pin in painter.pins(in: e).reversed() {
            let under = pin.content(p)
            if let found = hit(pin.row, under, match) { return found }
            if hit(pin.row, under, { painter.paints($0, at: $1, in: pin.row) }) != nil { return nil }
        }
        for (child, look) in painter.shownChildren(e, backwards: true) {
            if let found = hit(child, look, p, match) { return found }
        }
        return nil
    }

    private func hit(_ e: Element, _ p: CGPoint, _ match: (Element, CGPoint) -> Bool) -> (element: Element, local: CGPoint)? {
        let look = painter.look(e)
        return look.hidden ? nil : hit(e, look, p, match)
    }

    private func hit(_ e: Element, _ look: Look, _ p: CGPoint, _ match: (Element, CGPoint) -> Bool) -> (element: Element, local: CGPoint)? {
        let leaf = !e.hasChildren
        if e.kind.isTransparent { return leaf || !painter.childrenReach(p, in: e, look) ? nil : hitChildren(e, p, match) }
        if look.oneSided, Turn(e).facesAway { return nil }
        let frame = e.frame, side = painter.cubes.rest(e), local: CGPoint
        if let side, !side.shows(side.pose(frame)) { return nil }
        if side != nil || painter.swipes.swipe(e) != nil || look.moves(e) {
            guard let back = painter.pose(e).inverse else { return nil }
            local = back.apply(p)
        } else {
            local = CGPoint(x: p.x.native - frame.origin.x.native, y: p.y.native - frame.origin.y.native)
        }
        let x = local.x.native, y = local.y.native
        let inside = x >= 0 && y >= 0 && x < frame.size.width.native && y < frame.size.height.native
        if !inside && (leaf || look.bounded) { return nil }
        if !leaf {
            let within = e.kind.isScroll ? CGPoint(x: x + e.scrollOffset.x.native, y: y + e.scrollOffset.y.native) : local
            if painter.childrenReach(within, in: e, look), let found = hitChildren(e, within, match) { return found }
        }
        guard inside else { return nil }
        if e.style.roundHit {
            let radius = min(e.frame.width, e.frame.height) / 2
            guard hypot(local.x - e.frame.width / 2, local.y - e.frame.height / 2) <= radius else { return nil }
        }
        return match(e, local) ? (e, local) : nil
    }

    static func interactive(_ e: Element) -> Bool {
        if Field.takes(e) { return Field.opens(e) }
        return e.kind == .colorPicker || e.kind == .timePicker || e.isInteractive
    }

    static func opensMenu(_ e: Element) -> Bool { e.style.onMenu != nil && !e.style.disabled }

    private static func keepsDoubleClick(_ e: Element) -> Bool {
        Field.takes(e) || [.segments, .stepSlider, .chart, .chartPreview, .chartLegend].contains(e.kind)
    }

    static func modifiers(_ mask: UInt32) -> Value {
        let names: [(bit: UInt32, name: String)] = [(1, "shift"), (8, "cmd"), (4, "option"), (2, "ctrl")]
        return .list(names.filter { mask & $0.bit != 0 }.map { .string($0.name) })
    }

    private static func flags(_ mask: UInt32) -> LoomModifierFlags {
        var flags: LoomModifierFlags = []
        if mask & 1 != 0 { flags.insert(.shift) }
        if mask & 4 != 0 { flags.insert(.option) }
        if mask & 16 != 0 { flags.insert(.command) }
        if mask & 2 != 0, mask & 24 != 16 { flags.insert(.control) }
        return flags
    }

    private static func draggable(_ e: Element) -> Bool { e.style.onDrag != nil && !e.style.disabled }

    private static func enabledText(_ e: Element) -> Bool { e.kind == .text && !e.style.disabled }

    private func takesText(_ e: Element) -> Bool {
        Self.enabledText(e) || !e.style.id.isEmpty && e.style.id == document.meta["textInteractionOccluder"]?.asString
    }

    private func link(_ e: Element, at local: CGPoint) -> String? {
        guard e.kind == .text else { return nil }
        return type.marks(e, at: local, slop: 1).lazy.filter { $0.shown > 0 }.compactMap(\.link).first
    }

    private func link(at p: CGPoint) -> (Element, String)? {
        guard let (e, local) = hit(p, takesText), let target = link(e, at: local) else { return nil }
        return (e, target)
    }

    private func spoiler(at p: CGPoint) -> Element? {
        guard let (e, local) = hit(p, { takesText($0) || Self.interactive($0) }), e.kind == .text,
              type.marks(e, at: local).contains(where: { $0.spoiler && $0.shown == 0 }) else { return nil }
        return e
    }

    private func uncover(_ e: Element) {
        type.spoilers.reveal(e)
        var p: Element? = e
        while let x = p {
            if let action = x.style.onTextAction {
                return runtime.perform(action: action, on: x, arguments: [.string("reveal"), .string("spoiler"), .null, .double(0), .double(0),
                                                                          .double(Double(e.frame.width)), .double(Double(e.frame.height))])
            }
            p = x.parent
        }
    }

    private func open(_ e: Element, _ link: String) {
        var p: Element? = e
        while let x = p {
            if let action = x.style.onLink { return runtime.perform(action: action, on: x, arguments: [.string(link)], directInput: true) }
            p = x.parent
        }
        if runtime.handle("link", [.string(link)]) { return }
        if let opened { opened(link) } else { loom_host_open_url(link) }
    }

    private func cursor() {
        guard let p = pointer else { return }
        if painter.menu != nil || painter.bar.shown != nil || top.painter.hostMenu != nil { return loom_cursor(0) }
        var firstText: (Element, CGPoint)?
        var firstTextOrInteractive: (Element, CGPoint)?
        var name = ""
        let field = hit(runtime.root, p) { e, local in
            if Field.takes(e), Field.opens(e) { return true }
            if firstText == nil, takesText(e) { firstText = (e, local) }
            if firstTextOrInteractive == nil, takesText(e) || Self.interactive(e) { firstTextOrInteractive = (e, local) }
            if name.isEmpty { name = e.style.cursor }
            if name.isEmpty, e.kind == .chartPreview, !e.style.disabled { name = ChartState.of(e).cursor(at: local, in: e.frame.size) }
            return false
        }
        if let (e, local) = field, clears(e, at: local) || token(e, at: local) != nil { return loom_cursor(0) }
        if field != nil { return loom_cursor(2) }
        if let (e, local) = firstTextOrInteractive, !isBusy(e), e.kind == .text,
           type.marks(e, at: local).contains(where: { $0.spoiler && $0.shown == 0 }) { return loom_cursor(1) }
        if let (e, local) = firstText, link(e, at: local) != nil { return loom_cursor(1) }
        if let (e, local) = firstText, name.isEmpty, e.style.selectable, type.placed(e).covers(local) { return loom_cursor(2) }
        loom_cursor(CursorName.kind(name))
    }

    private func hoverUnavailable(_ target: Element) -> Bool {
        if target.style.disabled { return true }
        var element = target
        while !element.style.hidden {
            if element === runtime.root { return false }
            guard let parent = element.parent else { break }
            element = parent
        }
        return true
    }

    private func hover(_ point: CGPoint?, leavingAt: CGPoint? = nil, cause: LoomHoverHandler.Cause = .content) {
        pointer = point
        var barHits = ScrollBar.Hits()
        let seeksBar = painter.bar.canShow
        var tooltipHit: (element: Element, local: CGPoint)?
        var topHit: (element: Element, local: CGPoint)?
        var hoverHit: (element: Element, local: CGPoint)?
        let showsTooltip = painter.pressed == nil && gesture?.active != true && painter.reorder?.drag.isActive != true
        if let point, !painter.bar.isPressed {
            _ = hit(runtime.root, point) { e, local in
                let hasBar = !seeksBar || barHits.found(e, local)
                if showsTooltip, tooltipHit == nil, !e.style.tooltip.isEmpty { tooltipHit = (e, local) }
                if topHit == nil, !e.kind.isTransparent { topHit = (e, local) }
                if runtime.hoverHandlers, hoverHit == nil, e.style.onHover != nil && !e.style.disabled { hoverHit = (e, local) }
                return hasBar && topHit != nil && (!showsTooltip || tooltipHit != nil) && (!runtime.hoverHandlers || hoverHit != nil)
            }
        }
        let p = showBar(barHits) ? nil : point
        if p == nil { (tooltipHit, topHit, hoverHit) = (nil, nil, nil) }
        let top = topHit.flatMap { !isBusy($0.element) ? $0 : nil }
        hoverSegments(p, top: top?.element)
        hoverScrub(p)
        tooltips.aim(at: tooltipHit.flatMap { !isBusy($0.element) ? $0.element : nil }, p)
        painter.hovered = top?.element
        if let top, [.chart, .pieChart].contains(top.element.kind) { painter.chartPointer = top.local }
        let found = hoverHit.flatMap { !isBusy($0.element) ? $0 : nil }
        hoverLooks(at: p)
        hoverHandler.update(found, cause: cause, leavingAt: { old in
            guard let point = p ?? leavingAt, LoomLazyAnchor.isAttached(old, in: runtime) else { return nil }
            return window(old).inverse?.apply(point)
        }, perform: { runtime.perform(action: $0, on: $1, arguments: $2) }, searchAgain: { if point != nil { hover(point) } })
        loom_host_redraw()
    }

    func child(_ p: CGPoint, stoppingAt blocks: (Element) -> Bool = { Screen.interactive($0) || Screen.draggable($0) }) -> Screen? {
        guard !nested.isEmpty, !files.isEmpty || painter.bar.target(at: p, in: self) == nil else { return nil }
        return hit(p) { blocks($0) || ($0.kind == .media && self.nested[Painter.source($0)] != nil) }.flatMap { nested[Painter.source($0.element)] }
    }

    func local(_ p: CGPoint) -> CGPoint {
        var point = p
        if let parent, let hostElement {
            let origin = parent.window(hostElement).apply(.zero)
            point.x += layoutOriginAtPaint.x - origin.x
            point.y += layoutOriginAtPaint.y - origin.y
        }
        return placement.inverse?.apply(parent?.placement.apply(point) ?? point) ?? p
    }

    private func preparePress(at p: CGPoint, button: UInt32) -> Bool {
        let target = child(p)
        if button == 0 { pressedChild = target } else { secondaryChild = target }
        if button == 0, painter.bar.target(at: p, in: self) != nil { return true }
        let childKeepsFocus = target.map { child in
            child.painter.menu == nil && child.preparePress(at: child.local(p), button: button)
        } ?? false
        guard button == 0, runtime.declinesFocus, let (e, _) = hit(p, { e in
            e.style.declinesFocus || e.isPointerControl(isInteractive: Self.interactive)
                || (e.kind == .media && self.nested[Painter.source(e)] != nil)
        }) else { return childKeepsFocus }
        return e.style.declinesFocus || (e.kind == .media && childKeepsFocus && nested[Painter.source(e)] === target)
    }

    private func blur(keepingFocus: Bool = false) {
        painter.selection = nil
        painter.menu = nil
        if !keepingFocus { focus(nil) }
        for child in nested.values { child.blur(keepingFocus: keepingFocus) }
    }

    private func closeSwipes(except child: Screen? = nil) -> Bool {
        nested.values.filter { $0 !== child }.reduce(painter.swipes.close()) { $1.closeSwipes() || $0 }
    }

    private func pressSwipe(_ p: CGPoint) -> Bool {
        guard let e = painter.swipes.open?.element, let local = swipePoint(e, p) else { return painter.swipes.press(p, inside: false) }
        let row = CGRect(origin: .zero, size: e.frame.size)
        return painter.swipes.press(local, inside: row.contains(local) || row.offsetBy(dx: painter.swipes.offset(e), dy: 0).contains(local))
    }

    private func swipePoint(_ e: Element, _ p: CGPoint) -> CGPoint? {
        window(e).inverse?.apply(p).applying(.init(translationX: painter.swipes.offset(e), y: 0))
    }

    static var reportsLift: Bool = {
        #if os(Windows)
        return false
        #else
        return true
        #endif
    }()

    private func swipe(_ p: CGPoint, dx: Double, dy: Double, precise: Bool) -> Bool {
        let swipes = painter.swipes, now = clock.now
        if precise, swipes.tracks || scrollRouter.isClaimed(at: now) {
            scrollRouter.claim(at: now)
            swipes.move(by: CGFloat(dx))
            return true
        }
        if dy != 0, abs(dy) >= abs(dx) { swipes.close() }
        guard precise, Self.reportsLift, abs(dx) > abs(dy), painter.reorder?.drag.isActive != true, !scrollRouter.isLocked(at: now) else { return false }
        let held = swipes.open?.element.flatMap { e in swipePoint(e, p).map { CGRect(origin: .zero, size: e.frame.size).contains($0) && RowSwipes.claims(e, at: $0.x) } == true ? e : nil }
        let strip = hit(p) { $0.kind == .hscroll && !$0.isPager && $0.contentSize.width > $0.frame.width + 1 || painter.scrollsTitles($0) }?.element
        let row = held ?? hit(runtime.root, p) { e, local in
            RowSwipes.claims(e, at: local.x) && (strip == nil || SwipeOption.fields(e).map(SwipeOption.drags) == false)
        }?.element
        if let row, !isBusy(row), swipes.begin(row, by: CGFloat(dx)) {
            tooltips.dismiss()
        } else if let view = hit(p, { $0.style.onSwipe != nil })?.element {
            swipes.beginView(view, by: CGFloat(dx))
        } else {
            let edged = swipes.open?.element.flatMap { e in SwipeOption.fields(e)?["edge"] == nil ? nil : e }
            guard strip == nil, let owner = row ?? edged, sequence(first: owner, next: \.parent).contains(where: \.isPager) else { return false }
        }
        cancelGlass()
        scrollRouter.claim(at: now)
        return true
    }

    func lift() -> Bool {
        endScrollGesture(.ended)
        let edged = releaseEdge()
        guard painter.swipes.tracks else { return liftScroll() || edged }
        titleWheel = TitleWheel()
        painter.swipes.lift()
        scrollRouter.reset()
        return true
    }

    func move(_ p: CGPoint, held: Bool, modifiers: UInt32 = 0) {
        if scrollRoute.isResolved, scrollPoint != p { endScrollGesture(.ended) }
        releaseEdge(movedTo: p)
        if !held {
            cancelReorder()
            releaseBar()
        }
        if let menu = painter.hostMenu {
            menu.move(p)
            loom_cursor(0)
            return loom_host_redraw()
        }
        painter.bar.isFrozen = held
        if painter.bar.isPressed {
            painter.bar.pointer = p
            _ = followBar()
            return
        }
        if let menu = painter.menu {
            pointer = p
            painter.menu?.selected = menu.command(at: p)
            return loom_host_redraw()
        }
        if let child = held ? pressedChild : child(p) {
            enterChild(child, at: p)
            return child.move(child.local(p), held: held, modifiers: modifiers)
        }
        exitChild(at: p)
        if held, swipePress {
            if let e = painter.swipes.open?.element, let local = swipePoint(e, p) { painter.swipes.aim(local) }
            return
        }
        if held { pressedPoint = p }
        if held { legendPress?.move(to: p) }
        if !held { cancelGlass() }
        if held, dragGlass(p) { return loom_host_redraw() }
        if held, let e = painter.pressed, e.kind == .segments, let local = window(e).inverse?.apply(p) { painter.dragTitles(e, to: local) }
        if held, let e = drag {
            if e.kind == .chartPreview { slideChart(e, p) } else if e.kind == .slider, e.style.vertical { dragKnob(e, to: p) } else { slide(e, p) }
        }
        if held, selecting, let field = painter.field, let e = field.element {
            if KeyEntry.holds(e) {
                if let local = window(e).inverse?.apply(p) { point("drag", e, at: local, modifiers: modifiers, wasFocused: true) }
            } else {
                select(in: field, e, to: p)
            }
        }
        if held, selectingText, var selection = painter.selection, let e = selection.element, let local = window(e).inverse?.apply(p),
           hypot(p.x - pressStart.x, p.y - pressStart.y) > 2 {
            selection.extend(to: type.placed(e).offset(local, under: selection.unit != .character))
            painter.selection = selection
            if !selection.range.isEmpty {
                painter.pressed = nil
                pressedLink = nil
                release(at: p)
            }
        }
        if held {
            travel?.move(to: p, threshold: gesture?.element?.style.dragThreshold ?? LoomPressTravel.dragThreshold)
            pull(to: p, modifiers: modifiers)
            dragRow(to: p)
        }
        if let e = painter.presses.target ?? painter.ripples.target {
            let inside = held && hit(p, { $0 === e }) != nil
            if held { painter.presses.track(inside: inside, at: clock.now) } else { painter.presses.end(at: clock.now) }
            if !inside { painter.ripples.end(at: clock.now) }
        }
        if !held {
            painter.pressed = nil
            travel = nil
        } else if let e = painter.pressed {
            painter.leftPress = hit(p) { $0 === e } == nil ? e : nil
        }
        hover(p, cause: .move)
    }

    var highlighted: Element? { painter.hoverColored }

    private func hoverLooks(at p: CGPoint?) {
        var colored: Element?, content: Element?
        if let p, painter.hoverColors || painter.stateContent {
            _ = hit(runtime.root, p) { e, _ in
                guard !e.style.disabled else { return false }
                if colored == nil, painter.hoverColors, e.style.hoverColor != nil { colored = e }
                if content == nil, painter.stateContent, painter.changesContent(e) { content = e }
                return (colored != nil || !painter.hoverColors) && (content != nil || !painter.stateContent)
            }
        }
        painter.hoverColored = colored.flatMap { isBusy($0) ? nil : $0 }
        painter.hoverContent = content.flatMap { isBusy($0) ? nil : $0 }
    }

    var reorder: Reorder? { painter.reorder }

    private func pressRow(at p: CGPoint) {
        guard let (loop, row) = hit(p, { _ in true })?.element.reorderableRow else { return }
        if let control = hit(p, Self.interactive)?.element, Field.takes(control) || [.toggle, .slider, .stepSlider, .segments, .colorPicker].contains(control.kind) { return }
        guard let reorder = Reorder(loop, row, session: session, at: p) else { return }
        painter.reorder = reorder
        guard reorder.drag.hold else { return }
        reorder.cancelHold = clock.schedule(Reorder.holdDelay) { [weak self, weak reorder] in
            guard let self, let reorder, self.painter.reorder === reorder, !reorder.drag.isActive else { return }
            if reorder.drag.finishHold() { self.liftRow(reorder) } else { self.painter.reorder = nil }
        }
    }

    @discardableResult
    private func liftRow(_ reorder: Reorder) -> Bool {
        guard reorder.lift() else {
            painter.reorder = nil
            return false
        }
        cancelLongPress()
        cancelGlass()
        gesture = nil
        painter.pressed = nil
        endPress()
        release(at: pressedPoint)
        loom_host_redraw()
        return true
    }

    private func dragRow(to p: CGPoint) {
        guard let reorder = painter.reorder, gesture?.active != true else { return }
        if !reorder.drag.isActive { guard reorder.startsLift(at: p), liftRow(reorder) else { return } }
        guard reorder.drag.phase == .dragging else { return }
        autoscroll(reorder, p)
        reorder.follow(p, at: clock.now)
        reorder.moveHole(under: p, in: size, at: clock.now)
    }

    private func autoscroll(_ reorder: Reorder, _ p: CGPoint) {
        guard let e = reorder.scroll else { return }
        let horizontal = reorder.drag.horizontal, past = Double(reorder.drag.autoscroll(at: p, in: window(e).bounds(CGRect(origin: .zero, size: e.frame.size))))
        let target = ScrollTarget(id: "reorder", axis: horizontal ? .horizontal : .vertical, offset: Double(horizontal ? e.scrollOffset.x : e.scrollOffset.y),
                                  maxOffset: Double(horizontal ? e.contentSize.width - e.frame.width : e.maxScrollOffset))
        var router = ScrollRouter()
        for step in router.route(chain: [target], dx: horizontal ? -past : 0, dy: horizontal ? 0 : -past, precise: false, time: clock.now).steps { apply(step, to: e) }
    }

    private func dropRow() -> Bool {
        guard let reorder = painter.reorder else { return false }
        guard reorder.drag.phase == .dragging else {
            cancelReorder()
            return false
        }
        let duration = reorder.drop(at: clock.now)
        guard duration > 0 else {
            landRow()
            return true
        }
        clock.schedule(duration) { [weak self, weak reorder] in
            if let self, let reorder, self.painter.reorder === reorder { self.landRow() }
        }
        return true
    }

    private func landRow() {
        guard let reorder = painter.reorder else { return }
        painter.reorder = nil
        if reorder.drag.hasMoved { runtime.performMove(reorder.loop, from: reorder.drag.from, to: reorder.drag.hole) }
        loom_host_redraw()
    }

    @discardableResult
    func cancelReorder() -> Bool {
        var cancelled = false
        for child in nested.values where child.cancelReorder() { cancelled = true }
        guard let reorder = painter.reorder, !reorder.drag.isLanding else { return cancelled }
        painter.reorder = nil
        reorder.cancelHold?()
        guard reorder.drag.isActive else { return cancelled }
        reorder.revert(in: size)
        loom_host_redraw()
        return true
    }

    private func finishReorder() {
        guard painter.reorder?.drag.isLanding == true else { return _ = cancelReorder() }
        landRow()
        _ = session.layout(in: size)
    }

    private func checkReorder() {
        guard let reorder = painter.reorder else { return }
        if !reorder.drag.isLanding, isBusy(reorder.row) {
            cancelReorder()
        } else if reorder.drag.isActive, !reorder.isCurrent {
            painter.reorder = nil
        }
    }

    private func grab(at p: CGPoint) {
        guard let (e, local) = hit(p, Self.draggable), !yields(e, at: p) else { return }
        gesture = DragGesture(HeldView(e, in: runtime), at: p, grab: local, time: clock.now)
    }

    private func pull(to p: CGPoint, modifiers: UInt32) {
        guard var g = gesture, let e = g.follow(in: runtime), let action = e.style.onDrag else { return }
        g.sample(p, at: clock.now)
        g.active = g.active || g.moved(to: p, by: e.style.dragThreshold ?? LoomPressTravel.dragThreshold)
        let values = g.active ? g.arguments(e, to: p, ended: false, time: clock.now, modifiers: Self.modifiers(modifiers)) : nil
        gesture = g
        guard let values else { return }
        cancelLongPress()
        if let reorder = painter.reorder, !reorder.drag.isActive {
            reorder.cancelHold?()
            painter.reorder = nil
        }
        painter.pressed = nil
        endPress()
        painter.followsPointer = true
        runtime.perform(action: action, on: e, arguments: values)
    }

    @discardableResult
    private func drop(at p: CGPoint, modifiers: UInt32) -> Bool {
        let held = gesture
        gesture = nil
        guard var g = held, let e = g.follow(in: runtime), let action = e.style.onDrag, g.active || (e.style.dragThreshold == 0 && g.moved(to: p, by: 0)) else { return false }
        if g.last != p { g.sample(p, at: clock.now) }
        painter.followsPointer = false
        runtime.perform(action: action, on: e, arguments: g.arguments(e, to: p, ended: true, time: clock.now, modifiers: Self.modifiers(modifiers)))
        return true
    }

    private func yields(_ e: Element, at p: CGPoint, scrollOnly: Bool = false) -> Bool {
        e.style.yieldsToControls && e.isBelowControl(scrollOnly: scrollOnly, isInteractive: Self.interactive) { hit(p, $0)?.element }
    }

    var tooltip: (text: String, at: CGPoint)? {
        if let tip = tooltips.current(in: runtime.root) { return (tip.text, placement.apply(tip.at)) }
        return nested.values.lazy.compactMap(\.tooltip).first
    }

    func hideTooltips() {
        tooltips.dismiss()
        for child in nested.values { child.hideTooltips() }
    }

    private func enterChild(_ child: Screen, at p: CGPoint) {
        if hoveredChild !== child {
            exitChild(at: p)
            hover(nil, leavingAt: p)
            hoveredChild = child
        }
        childPointer = p
    }

    private func exitChild(at point: CGPoint?) {
        guard let child = hoveredChild else { return }
        hoveredChild = nil
        if let point, let host = child.hostElement, LoomLazyAnchor.isAttached(host, in: runtime) {
            child.exit(at: child.local(point))
        } else {
            child.exit()
        }
    }

    func exit(at point: CGPoint? = nil) {
        exitChild(at: point)
        endScrollGesture(.cancelled)
        scrollRouter.reset()
        titleWheel = TitleWheel()
        painter.presses.track(inside: false, at: clock.now)
        painter.leftPress = painter.pressed
        painter.ripples.end(at: clock.now)
        painter.swipes.lift(cancelled: true)
        hover(nil, leavingAt: point)
        if let menu = hostMenu {
            menu.leave()
            loom_host_redraw()
        }
    }

    func settlePress() {
        cancelLongPress()
        cancelGlass()
        painter.pressed = nil
        endPress()
        endGlide()
        releaseBar()
        release(at: pressedPoint)
        if let held = gesture?.last { drop(at: held, modifiers: 0) }
        (drag, pressedSpoiler) = (nil, nil)
        (selecting, selectingText, clearing) = (false, false, false)
        cancelReorder()
        let scrubbing = scrubbed?.element
        (scrubbed, painter.scrub, painter.leftPress) = (nil, nil, nil)
        if let scrubbing { scrub(scrubbing, "end", nil) }
        let child = pressedChild
        pressedChild = nil
        child?.settlePress()
    }

    func endPress() {
        painter.presses.end(at: clock.now)
        painter.ripples.end(at: clock.now)
    }

    private func cancelLongPress() {
        longPress?()
        longPress = nil
    }

    func down(_ p: CGPoint, button: UInt32, clicks: Int, modifiers: UInt32, keepingFocus: Bool? = nil) {
        if let input = DocumentWindowInput(button: button, modifiers: modifiers) { announce(input, at: p) }
        if button == 0 { pressedLink = nil }
        tooltips.dismiss()
        if let menu = painter.hostMenu {
            loom_host_redraw()
            buttonPressCancelled = true
            if menu.press(p) || button != 1 { return }
        }
        if let menu = painter.menu {
            pressStart = p
            if menu.frame.contains(p) { painter.menu?.pressedInside = true }
            else {
                painter.menu = nil
                buttonPressCancelled = true
            }
            return loom_host_redraw()
        }
        guard parent != nil || CGRect(origin: .zero, size: size).contains(p) else { return }
        if button != 0, painter.reorder?.drag.phase == .dragging || painter.bar.isPressed { return }
        finishReorder()
        cancelGlass()
        pressedAt = p
        menuPoint = p
        if button == 0, pressBar(at: p, jumps: modifiers & 4 != 0) { return }
        swipePress = button == 0 && pressSwipe(p)
        if swipePress { return }
        let keep = keepingFocus ?? preparePress(at: p, button: button)
        func resign() { if !keep { focus(nil) } }
        func startPress() {
            resign()
            press(at: p)
        }
        if button == 0 { _ = closeSwipes(except: pressedChild) }
        let target = button == 0 ? pressedChild : secondaryChild
        for other in nested.values where other !== target { other.blur(keepingFocus: keep) }
        if let target {
            resign()
            painter.selection = nil
            enterChild(target, at: p)
            return target.down(target.local(p), button: button, clicks: clicks, modifiers: modifiers, keepingFocus: keep)
        }
        exitChild(at: p)
        hover(p)
        if button == 1 { return menu(p) }
        if button == 2 { return pasteSelection(at: p) }
        guard button == 0 else { return }
        #if os(macOS)
        if modifiers & 2 != 0 { return menu(p) }
        #endif
        cancelLongPress()
        travel = nil
        buttonPressCancelled = false
        selectingText = false
        (painter.pressed, painter.leftPress) = (nil, nil)
        legendPress = nil
        endPress()
        release(at: pressedPoint)
        pressedPoint = p
        pressStart = p
        if let held = gesture?.last { drop(at: held, modifiers: modifiers) }
        pressedSpoiler = spoiler(at: p)
        if pressedSpoiler != nil {
            painter.selection = nil
            return startPress()
        }
        pressedLink = link(at: p)
        if select(p, clicks: clicks, extending: modifiers & 1 != 0) { return startPress() }
        if !selectingText, link(at: p) == nil {
            grab(at: p)
            pressRow(at: p)
        }
        guard let (e, local) = hit(p, Self.interactive) else {
            if !keep, !selectingText, pressedLink == nil, let field = inputNear(p) {
                if painter.field?.element !== field { focus(field) }
                return press(at: p)
            }
            startPress()
            return
        }
        if e.kind == .colorPicker {
            gesture = nil
            guard !e.style.disabled else { return }
            drag = e
            return change(e, .string(ColorPicker.of(e).press(local, in: e.frame.size)))
        }
        if e.kind == .segments, !e.style.disabled, let control = painter.glassControl(e), let at = window(e).inverse?.apply(p) {
            focus(nil)
            gesture = nil
            painter.reorder?.cancelHold?()
            painter.reorder = nil
            segmenting = e
            control.press(at)
            return loom_host_redraw()
        }
        if e.kind == .timePicker {
            gesture = nil
            guard !keep || painter.timeEntry?.element === e else { return }
            return pick(e, local)
        }
        #if os(Android)
        painter.pressed = e
        #else
        painter.pressed = selectingText && painter.selection?.element !== e ? nil : e
        #endif
        let lifted = liftToggle(e, p)
        if lifted, e.kind != .toggle {
            painter.reorder?.cancelHold?()
            painter.reorder = nil
        }
        if lifted || Field.takes(e) || [.slider, .stepSlider, .segments, .toggle, .chartPreview].contains(e.kind) { gesture = nil }
        clearing = clears(e, at: local)
        if clearing { return }
        if KeyEntry.holds(e) {
            let wasFocused = painter.field?.element === e
            guard !keep || wasFocused else { return }
            focus(e)
            selecting = true
            pressClicks = clicks
            return point("click", e, at: local, modifiers: modifiers, wasFocused: wasFocused)
        }
        if Field.takes(e) {
            pressedToken = token(e, at: local).map { ($0, keep && painter.field?.element !== e) }
            if pressedToken != nil { return }
            guard !keep || painter.field?.element === e else { return }
            focus(e, notify: false)
            if let field = painter.field, field.element === e {
                settle(field)
                pressClicks = clicks
                pressedWord = clicks > 1 ? field.unit(clicks, at: character(e, field, under: p)) : nil
                selecting = e.kind != .codeField
                if e.kind == .codeField {
                    field.place(spot(e, field, p))
                } else if let pressedWord {
                    field.edit.select(pressedWord)
                } else {
                    field.place(spot(e, field, p), extending: modifiers & 1 != 0)
                    field.since = clock.now
                }
                if e.kind == .tokenField { reveal(field) }
                publish()
                onFieldSync?(field, true)
            }
            return
        }
        startPress()
        if e.kind == .slider || e.kind == .stepSlider {
            if e.kind == .stepSlider, !painter.track(e).pressArea.contains(local) { return }
            if clicks == 2, !e.style.disabled, SeekBar.hasKnob(e) {
                change(e, .double(e.style.origin ?? e.style.minValue))
                return
            }
            drag = e
            scrubbed = nil
            if let slider = VerticalSlider(e) {
                knobGrab = nil
                #if !os(Android)
                if slider.length > 0, slider.knob(at: SliderBar.fraction(e), scale: painter.scale).contains(local) { knobGrab = p }
                #endif
                return
            }
            if SeekBar.takes(e) {
                startScrub(e)
                if !SeekBar.isLive(e) {
                    painter.scrub = (e, fraction(e, at: local))
                    scrub(e, "move", nil)
                }
                return
            }
            if SeekBar.hasKnob(e) { startScrub(e) }
            slide(e, p)
            liftStep(e)
            return
        }
        if e.kind == .chartPreview {
            drag = e
            if let range = ChartState.of(e).press(at: local, in: e.frame.size, clicks: clicks) { choose(range, in: e) }
            return
        }
        travel = LoomPressTravel(from: p)
        if e.kind == .chartLegend, let press = pressLegend(e, local, at: p) {
            legendPress = press
            return press.waitForSolo { clock.schedule($0, $1) }
        }
        if e.kind == .segments, !e.style.disabled { painter.holdTitles(e, at: local) }
        if !selectingText, pressedLink == nil {
            painter.presses.begin(e, at: clock.now, reducesMotion: reducesMotion)
            painter.ripples.begin(e, at: local, time: clock.now)
            if painter.pressed === e { pressGlass(e, p) }
        }
        if let action = e.style.onLongPress, !e.style.disabled, pressedLink == nil {
            longPress = clock.schedule(e.style.longPressDelay ?? 0.35) { [weak self, weak e] in
                guard let self, let e, self.painter.pressed === e, !e.style.disabled, self.travel?.allowsLongPress(at: self.pressedPoint) == true else { return }
                self.painter.pressed = nil
                if e.style.longPressDelay != nil, self.painter.below(self.gesture?.element, e) { self.gesture?.active = true }
                self.runtime.perform(action: action, on: e, directInput: true)
            }
        }
        if e.style.tapOnPress, painter.pressed === e { activate(e, local, p, modifiers) }
    }

    var reducesMotion: Bool { runtime.value(of: "env.reduceMotion")?.isTruthy == true || LoomStandardLibrary.reduceMotion }

    func up(_ p: CGPoint, button: UInt32, clicks: Int, modifiers: UInt32) {
        let linkOnPress = pressedLink, dragged = travel?.isDrag == true
        if button == 0 { (pressedLink, travel) = (nil, nil) }
        if painter.bar.isPressed {
            guard button == 0 else { return }
            releaseBar()
            return hover(p)
        }
        painter.bar.isFrozen = false
        if button == 0, painter.presses.target != nil || painter.ripples.target != nil {
            endPress()
            loom_host_redraw()
        }
        if let menu = painter.hostMenu {
            menu.release(p)
            return loom_host_redraw()
        }
        if let menu = painter.menu {
            if menu.pressedInside || hypot(p.x - pressStart.x, p.y - pressStart.y) > 4, let command = menu.command(at: p) { choose(command) }
            return
        }
        if swipePress {
            swipePress = false
            if let e = painter.swipes.open?.element, let local = swipePoint(e, p) { painter.swipes.release(local) }
            return
        }
        if let child = button == 0 ? pressedChild : secondaryChild {
            if button == 0 { pressedChild = nil } else { secondaryChild = nil }
            child.up(child.local(p), button: button, clicks: clicks, modifiers: modifiers)
            if self.child(p) !== child { hoverAfterScroll(p) }
            return
        }
        cancelLongPress()
        if button == 0 { release(at: p) }
        let toggle = painter.toggleDrag?.element
        if button == 0, releaseGlass(p, modifiers: modifiers) { return loom_host_redraw() }
        guard button == 0 else { return loom_host_redraw() }
        if let e = drag, e.kind == .colorPicker {
            drag = nil
            return change(e, .string(ColorPicker.of(e).hex))
        }
        if let e = drag, e.kind == .stepSlider { settle(e) }
        offerSelection()
        selecting = false
        selectingText = false
        finishScrub(at: p)
        drag = nil
        loom_host_redraw()
        if let e = pressedSpoiler {
            pressedSpoiler = nil
            if spoiler(at: p) === e { uncover(e) }
            return
        }
        if let press = legendPress {
            legendPress = nil
            if buttonPressCancelled { press.cancel() } else { press.release(at: p) }
            painter.pressed = nil
        }
        let pressed = painter.pressed
        painter.pressed = nil
        if dropRow() { return }
        if drop(at: p, modifiers: modifiers) || buttonPressCancelled { return }
        if clearing {
            clearing = false
            if let (e, local) = hit(p, Self.interactive), e === pressed, clears(e, at: local) { cancelSearch(e) }
            return
        }
        if let (e, target) = linkOnPress {
            if clicks == 1, hypot(p.x - pressStart.x, p.y - pressStart.y) < 4, spoiler(at: p) == nil,
               let (now, current) = link(at: p), now === e, target.utf8.elementsEqual(current.utf8) { open(e, target) }
            return
        }
        if clicks == 2, !dragged, pressed.map(Self.keepsDoubleClick) != true, let (double, doubleLocal) = hit(p, { $0.style.onDoubleTap != nil && !$0.style.disabled }), let action = double.style.onDoubleTap {
            runtime.perform(action: action, on: double, arguments: [.double(Double(doubleLocal.x)), .double(Double(doubleLocal.y))], directInput: true)
        }
        if let e = pressed, e.kind == .tokenField {
            guard let (hit, keepsFocus) = pressedToken, let (_, local) = self.hit(p, { $0 === e }), let over = token(e, at: local), over.token.part == hit.token.part else { return }
            if hit.clears, over.clears { return remove(hit.token, from: e) }
            return keepsFocus ? () : choose(hit.token.part, of: e)
        }
        guard let e = pressed, !Field.takes(e), e.kind != .slider, e.kind != .stepSlider, e.kind != .chartPreview else { return }
        if e.kind == .segments {
            let picked = painter.releaseTitles(e, at: window(e).inverse?.apply(p))
            guard fieldIsVisible(e), !e.style.disabled, !e.style.tapOnPress, !isBusy(e), let picked else { return }
            return pick(e, picked)
        }
        if dragged, e.kind != .toggle, e.kind != .chartLegend { return }
        guard !e.style.tapOnPress, let (now, local) = hit(p, { $0 === e }), now === e else { return }
        activate(e, local, p, modifiers, flipping: toggle.flatMap { painter.below(e, $0) ? $0 : nil })
    }

    private func offerSelection() {
        defer { selectionGrew = false }
        guard let offer = Self.offerSelection else { return }
        if selectingText || selectionGrew {
            if let selection = painter.selection, !selection.range.isEmpty { offer(selection.selected) }
        } else if !clearing, let field = painter.field, let e = field.element, e === painter.pressed, !Field.secret(e), !KeyEntry.holds(e), !field.edit.selection.isEmpty {
            offer(field.edit.selected)
        }
    }

    private func pasteSelection(at p: CGPoint) {
        guard let paste = Self.pasteSelection, let (e, local) = hit(p, Self.interactive), Field.takes(e), !e.style.disabled, !clears(e, at: local),
              !e.style.declinesFocus || painter.field?.element === e else { return }
        painter.selection = nil
        let wasFocused = painter.field?.element === e
        focus(e, notify: false)
        guard let field = painter.field, field.element === e else { return }
        if KeyEntry.holds(e) {
            pressClicks = 1
            point("click", e, at: local, modifiers: 0, wasFocused: wasFocused)
        } else {
            settle(field)
            field.place(spot(e, field, p))
            field.since = clock.now
        }
        publish()
        onFieldSync?(field, true)
        paste()
    }

    private func select(in field: Field, _ e: Element, to p: CGPoint) {
        cancelDragScroll()
        guard let local = window(e).inverse?.apply(p) else { return }
        let layout = FieldLayout(e, type, field: field, texts: painter.texts), area = layout.area, scroll = field.scroll, shift = field.shift
        let shown = CGPoint(x: min(max(local.x, area.minX), area.maxX), y: min(max(local.y, area.minY), area.maxY))
        func moved(_ offset: Double, by distance: CGFloat, limit: Double) -> Double { max(0, min(limit, offset + Double(min(max(distance, -24), 24)))) }
        if Field.multiline(e) {
            field.scroll = moved(field.scroll, by: local.y - shown.y, limit: layout.overflow)
        } else {
            field.shift = moved(field.shift, by: local.x - shown.x, limit: max(0, layout.textWidth + 2 - Double(area.width)))
        }
        let scrolls = (field.scroll, field.shift) != (scroll, shift)
        let reached = window(e).apply(CGPoint(x: field.shift == shift ? local.x : shown.x, y: shown.y))
        if let word = pressedWord {
            let unit = field.unit(pressClicks, at: character(e, field, under: reached))
            field.edit.select(min(word.lowerBound, unit.lowerBound)..<max(word.upperBound, unit.upperBound), reversed: unit.lowerBound < word.lowerBound)
        } else {
            field.place(spot(e, field, reached), extending: true)
        }
        guard scrolls else {
            if area.contains(local) { reveal(field) }
            return
        }
        cancelDragScroll = clock.schedule(0.05) { [weak self, weak field] in
            guard let self, let field, self.painter.field === field, let e = field.element else { return }
            self.select(in: field, e, to: p)
        }
    }

    private func select(_ p: CGPoint, clicks: Int, extending: Bool) -> Bool {
        let found = hit(p) { takesText($0) || Self.interactive($0) }.flatMap { $0.element.style.selectable && Self.enabledText($0.element) ? $0 : nil }
        guard let (e, local) = found else {
            painter.selection = nil
            return false
        }
        let placed = type.placed(e)
        if extending, painter.selection?.element === e {
            pressedLink = nil
            painter.selection?.grow(to: placed.offset(local))
            selectionGrew = true
            return true
        }
        painter.selection = nil
        guard placed.covers(local) else { return false }
        let unit: TextSelection.Unit = clicks < 2 ? .character : clicks == 2 ? e.style.selectWhole ? .whole : .word : .paragraph
        let link = unit == .word ? type.marks(e, at: local, slop: 1).first { $0.link != nil } : nil
        painter.selection = link.map { TextSelection(e, placed.text, placed.span(of: $0), by: .word) }
            ?? TextSelection(e, placed.text, at: placed.offset(local, under: clicks > 1), by: unit)
        selectingText = true
        if clicks > 1 { pressedLink = nil }
        return clicks > 1
    }

    var selectedText: String? {
        if let selection = painter.selection, !selection.range.isEmpty { return selection.selected }
        return nested.values.lazy.compactMap(\.selectedText).first
    }

    private func inputNear(_ p: CGPoint) -> Element? {
        guard let e = hit(p, { _ in true })?.element, e !== runtime.root else { return nil }
        return LoomInputLookup.near(e) { Field.takes($0) && !$0.style.disabled && !isBusy($0) ? $0 : nil }
    }

    private func press(at p: CGPoint) {
        guard let e = hit(p, { $0.style.onPress != nil && !$0.style.disabled })?.element, !yields(e, at: p) else { return }
        pressing = HeldView(e, in: runtime)
        press(e, true, at: p)
    }

    private func release(at p: CGPoint) {
        guard var held = pressing else { return }
        pressing = nil
        if let e = held.follow(in: runtime) { press(e, false, at: p) }
    }

    private func press(_ e: Element, _ pressed: Bool, at p: CGPoint) {
        guard let action = e.style.onPress else { return }
        let local = window(e).inverse?.apply(p) ?? .zero
        runtime.perform(action: action, on: e, arguments: [.bool(pressed), .double(Double(local.x)), .double(Double(local.y))], directInput: true)
    }

    func currentValue(_ style: ElementStyle) -> Double {
        guard let slot = style.binding, runtime.slots.indices.contains(Int(slot)) else { return style.value }
        return runtime.slots[Int(slot)].asDouble ?? 0
    }

    private func pick(_ e: Element, _ index: Int) {
        if Double(index) != currentValue(e.style).rounded(.towardZero) { change(e, .int(index)) }
        if let action = e.style.onTap { runtime.perform(action: action, on: e, arguments: [.int(index)], directInput: true) }
    }

    func activate(_ e: Element, _ local: CGPoint, _ p: CGPoint, _ modifiers: UInt32, turning side: Bool? = nil) {
        menuPoint = p
        let s = e.style
        if e.kind == .segments {
            if let index = painter.segment(of: e, at: local) { pick(e, index) }
            return
        }
        if e.kind == .chartLegend, !s.disabled {
            if let ids = legendTarget(e).hitChip(at: local).flatMap(legendTarget(e).toggle) { showSeries(ids, in: e) }
            return
        }
        if e.kind == .chart, !s.disabled, zoomChart(e, local) { return }
        if e.kind == .pieChart, !s.disabled {
            if let id = PieChart.of(e).click(at: local), let action = s.onChange { runtime.perform(action: action, on: e, arguments: [.string(id)], directInput: true) }
            return loom_host_redraw()
        }
        if e.kind == .toggle, !s.disabled, !setToggle(e, side ?? (currentValue(s) == 0)) { return }
        guard let action = s.onTap else { return }
        let arguments: [Value] = s.tapPoint ? [.double(Double(local.x)), .double(Double(local.y)), .double(Double(p.x)), .double(Double(p.y)), Self.modifiers(modifiers)] : []
        runtime.perform(action: action, on: e, arguments: arguments, directInput: true)
    }

    @discardableResult
    func setToggle(_ e: Element, _ on: Bool) -> Bool {
        let s = e.style, value = Value.bool(on)
        if s.binding != nil {
            runtime.writeBinding(e, value)
        } else if let action = s.onChange {
            runtime.perform(action: action, on: e, arguments: [value], directInput: true)
            return false
        }
        return true
    }

    private func legendTarget(_ e: Element) -> ChartLegendTarget {
        let legend = ChartLegend.of(e)
        return ChartLegendTarget(legend: legend, frames: legend.frames(type, width: e.frame.width))
    }

    private func pressLegend(_ e: Element, _ local: CGPoint, at p: CGPoint) -> ChartLegendPress? {
        ChartLegendPress(on: legendTarget(e), at: local, windowPoint: p, find: { [weak self, weak e] p in
            guard let self, let e, painter.pressed === e, fieldIsVisible(e), !e.style.disabled, !isBusy(e), let local = window(e).inverse?.apply(p) else { return nil }
            return (legendTarget(e), local)
        }, choose: { [weak self, weak e] ids in
            if let self, let e { showSeries(ids, in: e) }
        })
    }

    private func showSeries(_ ids: [String], in e: Element) {
        let choice = ChartChoice.series(in: e)
        if choice.movesSiblings {
            let near = ChartState.neighbours(e)
            for other in [near.chart, near.preview] { other.map(ChartState.of)?.select(ids) }
        }
        if choice.isReported { runtime.writeChartVisible(e, ids) }
    }

    private func slideChart(_ e: Element, _ p: CGPoint) {
        guard !e.style.disabled, let local = window(e).inverse?.apply(p), let range = ChartState.of(e).drag(to: local, in: e.frame.size) else { return }
        choose(range, in: e, dragging: true)
    }

    private func choose(_ range: ClosedRange<Double>, in e: Element, dragging: Bool = false) {
        let state = ChartState.of(e), chart = ChartState.neighbours(e).chart
        let choice = ChartChoice.range(in: e, chart: chart, showsPie: state.zoom != nil)
        state.select(range)
        if choice.movesSiblings { chart.map(ChartState.of)?.select(range, dragging: dragging) }
        if choice.isReported { runtime.writeChartRange(e, range) }
        loom_host_redraw()
    }

    private func zoomChart(_ e: Element, _ p: CGPoint) -> Bool {
        let state = ChartState.of(e), preview = ChartState.neighbours(e).preview.map(ChartState.of)
        switch state.click(at: p, in: e.frame.size) {
        case .none:
            return false
        case .closePie:
            state.leave()
            state.show(nil)
            preview?.show(nil)
        case .zoomOut:
            runtime.performChartZoomOut(e)
        case let .openPie(zoom):
            state.leave()
            state.show(zoom)
            preview?.show(zoom)
        case let .zoom(x, index):
            runtime.performChartZoom(e, x: x, index: index)
        }
        return true
    }

    func change(_ e: Element, _ value: Value) {
        if let slot = e.style.binding { runtime.set(slot: Int(slot), value) }
        if let action = e.style.onChange { runtime.perform(action: action, on: e, arguments: [value], directInput: true) }
        loom_host_redraw()
    }

    func dragFiles(to p: CGPoint?) {
        let under = p.flatMap { point in child(point) { Self.interactive($0) || drops.accepts($0) } }
        if draggedChild !== under { draggedChild?.dragFiles(to: nil) }
        draggedChild = under
        if let under, let p {
            under.files = files
            under.dragFiles(to: under.local(p))
        }
        drops.move(over: p.flatMap { hit($0, drops.accepts)?.element }, in: runtime)
        if p == nil { files = [] }
        loom_host_redraw()
    }

    @discardableResult
    func dropFiles(at p: CGPoint) -> Bool {
        dragFiles(to: p)
        var dropped = draggedChild.map { $0.dropFiles(at: $0.local(p)) } ?? false
        if !dropped { dropped = drops.drop(on: hit(p, drops.lands)?.element, in: runtime) }
        dragFiles(to: nil)
        return dropped
    }

    private func slide(_ e: Element, _ p: CGPoint) {
        guard !e.style.disabled else { return }
        guard let local = window(e).inverse?.apply(p) else { return }
        if e.kind == .colorPicker {
            if let color = ColorPicker.of(e).drag(to: local, in: e.frame.size) { change(e, .string(color)) }
            return
        }
        if e.kind == .stepSlider {
            painter.stepChoice = StepChoice(element: e, position: painter.track(e).position(atX: local.x), reported: reportedStep(e), host: hostStep(e))
            return loom_host_redraw()
        }
        let s = e.style, f = fraction(e, at: local), value = s.minValue + f * (s.maxValue - s.minValue)
        if SeekBar.takes(e) {
            let preview = scrubValue(e, at: local, trackFraction: f)
            if let hovered = scrubHover, hovered.element === e, hovered.value != preview {
                scrubHover = (e, preview)
                scrub(e, "hover", preview)
            }
            if SeekBar.isLive(e) { return change(e, .double(value)) }
            painter.scrub = (e, f)
            scrub(e, "move", preview)
            loom_host_redraw()
        } else if SeekBar.hasKnob(e) {
            change(e, .double(value))
        } else {
            step(e, to: value)
        }
    }

    private func local(_ p: CGPoint, in e: Element) -> CGPoint? { window(e).inverse?.apply(p) }

    private func fraction(_ e: Element, at local: CGPoint) -> Double {
        let s = e.style, fraction: CGFloat
        if SeekBar.isLinear(e) {
            fraction = SeekBar.geometry(e).fraction(atX: local.x, bounds: CGRect(origin: .zero, size: e.frame.size), scale: 1)
        } else if e.kind == .slider, s.vertical {
            fraction = SliderBar.fraction(e, atY: local.y, scale: max(1, painter.scale))
        } else {
            fraction = LoomSliderLayout.fraction(atX: local.x - s.padding.leading, width: e.frame.width - s.padding.horizontal, knob: s.lineWidth == nil ? s.knob : nil)
        }
        return max(0, min(1, Double(fraction)))
    }

    private func scrubValue(_ e: Element, at local: CGPoint, trackFraction: Double) -> Double {
        let fraction: Double
        if SeekBar.usesControlWidth(e) {
            let width = e.frame.width
            fraction = width > 0 ? Double(max(0, min(1, local.x / width))) : 0
        } else {
            fraction = trackFraction
        }
        let s = e.style
        return s.minValue + fraction * (s.maxValue - s.minValue)
    }

    private func scrub(_ e: Element, _ phase: String, _ value: Double?) {
        guard let action = e.style.onScrub, !e.style.disabled else { return }
        runtime.perform(action: action, on: e, arguments: [.string(phase), value.map { .double($0) } ?? .null])
    }

    private func startScrub(_ e: Element) {
        guard let action = e.style.onScrub, !e.style.disabled else { return }
        scrubbed = (e, action)
        scrub(e, "start", nil)
    }

    private func finishScrub(at p: CGPoint) {
        let started = scrubbed
        scrubbed = nil
        painter.scrub = nil
        if let (e, action) = started, e.style.disabled || isBusy(e) {
            guard e.style.onScrub == action, LoomLazyAnchor.isAttached(e, in: runtime) else { return }
            return runtime.perform(action: action, on: e, arguments: [.string("end"), .null])
        }
        guard let e = drag, !e.style.disabled, !isBusy(e), LoomLazyAnchor.isAttached(e, in: runtime), let local = local(p, in: e) else { return }
        if SeekBar.hasKnob(e) {
            slide(e, p)
            scrub(e, "end", nil)
        } else if SeekBar.takes(e) {
            let s = e.style
            scrub(e, "end", nil)
            change(e, .double(s.minValue + fraction(e, at: local) * (s.maxValue - s.minValue)))
            if SeekBar.isLinear(e) { scrub(e, "move", nil) }
        } else if let slider = VerticalSlider(e), knobGrab == nil, CGRect(origin: .zero, size: e.frame.size).contains(local) {
            let s = e.style, span = s.maxValue - s.minValue
            guard let f = slider.clicked(at: local.y, step: s.step, span: span) else { return step(e, to: s.minValue + fraction(e, at: local) * span) }
            change(e, .double(s.minValue + f * span))
        }
    }

    private func dragKnob(_ e: Element, to p: CGPoint) {
        guard let last = knobGrab, let from = local(last, in: e), let to = local(p, in: e) else { return }
        knobGrab = p
        nudge(e, by: from.y - to.y)
    }

    private func nudge(_ e: Element, by points: CGFloat) {
        guard accepts(e), let slider = VerticalSlider(e) else { return }
        let s = e.style, span = s.maxValue - s.minValue, value = currentValue(s)
        guard span > 0, let f = slider.nudged((value - s.minValue) / span, by: points) else { return }
        let next = s.minValue + f * span
        if next != value { change(e, .double(next)) }
    }

    private func hoverScrub(_ p: CGPoint?) {
        guard runtime.scrubHandlers || scrubHover != nil else { return }
        if let e = drag, SeekBar.takes(e) || SeekBar.hasKnob(e) { return }
        let found = p.flatMap { hit($0) { $0.kind == .slider && $0.style.onScrub != nil && !$0.style.disabled } }
        if let old = scrubHover, old.element !== found?.element {
            scrubHover = nil
            scrub(old.element, "hover", nil)
        }
        guard let (e, local) = found else { return }
        let value = scrubValue(e, at: local, trackFraction: fraction(e, at: local))
        guard scrubHover?.value != value else { return }
        scrubHover = (e, value)
        scrub(e, "hover", value)
    }

    func holdDelay(_ p: CGPoint) -> Double? {
        if painter.menu != nil || painter.hostMenu != nil { return nil }
        if let child = child(p) { return child.holdDelay(child.local(p)) }
        if !onLink(p), let e = hit(p, Self.interactive)?.element, e.style.onLongPress != nil, !e.style.disabled { return e.style.longPressDelay ?? 0.35 }
        guard let e = hit(p, { Self.opensMenu($0) || Field.takes($0) && !KeyEntry.holds($0) && !$0.style.disabled })?.element, Self.opensMenu(e), !yields(e, at: p) else { return nil }
        return 0.5
    }

    func hold(_ p: CGPoint) {
        if let child = child(p) { return child.hold(child.local(p)) }
        menuPoint = p
        guard !onLink(p), let e = hit(p, Self.interactive)?.element, let action = e.style.onLongPress, !e.style.disabled else { return menu(p) }
        runtime.perform(action: action, on: e, directInput: true)
        loom_host_redraw()
    }

    private func onLink(_ p: CGPoint) -> Bool {
        guard let (e, local) = hit(p, Self.enabledText) else { return false }
        return type.marks(e, at: local, slop: 1).contains { $0.link != nil }
    }

    private func menu(_ p: CGPoint) {
        let occluder = document.meta["textInteractionOccluder"]?.asString ?? ""
        var covered = false
        let found = hit(p) { e in
            covered = covered || !e.style.id.isEmpty && e.style.id == occluder
            return Self.opensMenu(e) || Field.takes(e) && !KeyEntry.holds(e) && !e.style.disabled || !covered && offersCopy(e)
        }
        guard var (e, local) = found, !yields(e, at: p) else { return }
        if e.kind == .text, !Self.opensMenu(e) {
            if openCopyMenu(e, local, p) { return }
            guard let owner = Self.chain(e).first(where: Self.opensMenu) else { return }
            (e, local) = (owner, window(owner).inverse?.apply(p) ?? .zero)
        }
        guard let action = e.style.onMenu else { return editMenu(e, p) }
        showMenu(e, action, local, p)
    }

    func openFocusedMenu() {
        hideTooltips()
        guard painter.menu == nil, painter.hostMenu == nil else { return }
        if let child = keyboardChild { return child.openFocusedMenu() }
        guard let e = painter.field?.element ?? painter.timeEntry?.element ?? focused, !isBusy(e) else { return }
        if let field = painter.field, !KeyEntry.holds(e), !Self.opensMenu(e) {
            guard let caret = caret(field.session, field.edit.caret..<field.edit.caret), let p = placement.inverse?.apply(CGPoint(x: caret.minX, y: caret.maxY)) else { return }
            return editMenu(e, p, placing: false)
        }
        let p = window(e).apply(CGPoint(x: e.frame.width / 2, y: e.frame.height / 2))
        guard let owner = Self.chain(e).first(where: Self.opensMenu), let action = owner.style.onMenu, !isBusy(owner), !yields(owner, at: p),
              let local = window(owner).inverse?.apply(p) else { return }
        showMenu(owner, action, local, p)
    }

    private func showMenu(_ e: Element, _ action: Int32, _ local: CGPoint, _ p: CGPoint) {
        menuPoint = p
        var arguments: [Value] = []
        if e.style.menuPoint {
            let segment = e.kind == .segments ? painter.segmentFrames(of: e).firstIndex { local.x >= $0.minX && local.x < $0.maxX } : nil
            arguments = [.double(Double(local.x)), .double(Double(local.y)), .double(Double(p.x)), .double(Double(p.y)), .int(segment ?? -1)]
        }
        runtime.perform(action: action, on: e, arguments: arguments, directInput: true)
        loom_host_redraw()
    }

    private func copiesAnywhere(_ e: Element) -> Bool {
        if e.style.onLink != nil { return true }
        return type.content(e).hasLinks && Self.chain(e).contains { $0.style.onLink != nil }
    }

    private func offersCopy(_ e: Element) -> Bool { e.kind == .text && e.style.secretText.isEmpty && (e.style.selectable || copiesAnywhere(e)) }

    private func openCopyMenu(_ e: Element, _ local: CGPoint, _ p: CGPoint) -> Bool {
        let placed = type.placed(e), marks = type.marks(e, at: local, slop: 1)
        guard local.x >= placed.origin.x, Double(local.x - placed.origin.x) <= placed.width, local.y >= placed.origin.y, local.y <= placed.origin.y + placed.block.size.height,
              !marks.contains(where: { $0.spoiler && $0.shown == 0 }) else { return false }
        let link = marks.first { $0.link != nil }
        var range: Range<Int>?
        if let selection = painter.selection, selection.element === e, !selection.range.isEmpty, selection.text == placed.text {
            range = selection.range
        } else if let link {
            range = placed.span(of: link)
        } else if copiesAnywhere(e) {
            let word = TextSelection.span(placed.text, placed.offset(local, under: true), .word)
            range = placed.covers(local) && !TextSelection.part(placed.text, word).allSatisfy(\.isWhitespace) ? word : nil
        } else {
            return false
        }
        hideTooltips()
        if e.style.selectable, let range, !range.isEmpty { painter.selection = TextSelection(e, placed.text, range) }
        pressStart = p
        painter.menu = EditMenu(at: p, copying: link?.link ?? range.map { TextSelection.part(placed.text, $0) } ?? placed.text, link: link != nil, in: size)
        loom_host_redraw()
        return true
    }

    private func editMenu(_ e: Element, _ p: CGPoint, placing: Bool = true) {
        hideTooltips()
        painter.selection = nil
        focus(e, notify: false)
        guard let field = painter.field, field.element === e else { return }
        settle(field)
        if placing, !field.edit.selection.contains(character(e, field, under: p)) { field.place(spot(e, field, p)) }
        onFieldSync?(field, true)
        let edit = field.edit
        var enabled: Set<EditMenu.Command> = [.paste]
        if edit.revertible { enabled.insert(.undo) }
        if edit.canRedo { enabled.insert(.redo) }
        if !edit.selection.isEmpty { enabled.formUnion(Field.secret(e) ? [.delete] : [.cut, .copy, .delete]) }
        if edit.selection.count < edit.length { enabled.insert(.selectAll) }
        pressStart = p
        painter.menu = EditMenu(at: p, enabled: enabled, in: size)
        publish()
        loom_host_redraw()
    }

    private func choose(_ command: EditMenu.Command) {
        let copied = painter.menu?.copied
        painter.menu = nil
        loom_host_redraw()
        if let copied { return _ = Self.copyVisible(copied) }
        switch command {
        case .undo: key("z", modifiers: 0)
        case .redo: key("z", modifiers: 1)
        case .cut: key("x", modifiers: 0)
        case .copy, .copyLink: key("c", modifiers: 0)
        case .paste: loom_host_paste()
        case .delete: key("delete", modifiers: 0)
        case .selectAll: key("a", modifiers: 0)
        }
    }

    @discardableResult
    func scroll(_ p: CGPoint, dx: Double, dy: Double, precise: Bool, isHeldBack: Bool = false) -> Bool {
        if !isHeldBack { announce(.wheel(dx: dx, dy: dy, precise: precise, momentum: false), at: p) }
        tooltips.dismiss()
        endGlide()
        if let menu = painter.hostMenu {
            menu.scroll(p, dy: dy)
            loom_host_redraw()
            return true
        }
        if painter.menu != nil { return true }
        var dy = dy
        if precise, let rest = pullEdge(p, dx: dx, dy: dy) {
            guard rest != 0 else { return false }
            dy = rest
        }
        if painter.swipes.tracks, swipe(p, dx: dx, dy: dy, precise: precise) { return true }
        var topHit: (element: Element, local: CGPoint)?
        var actionHit: (element: Element, local: CGPoint)?
        var container: Element?
        var input: Element?
        var inputIsCovered = false
        func collectTargets(_ e: Element, _: CGPoint) -> Bool {
            if container == nil, e.kind == .scroll || e.kind == .hscroll { container = e }
            if input == nil, Field.takes(e) { input = e }
            return container != nil && input != nil
        }
        let needsTop = runtime.hasSwallowsScroll || runtime.hasBlocksPaging
        _ = hit(runtime.root, p) { e, local in
            if needsTop, topHit == nil { topHit = (e, local) }
            if input == nil, Field.takes(e) { inputIsCovered = container != nil || actionHit.map { !isBusy($0.element) } == true }
            if actionHit == nil, e.style.onScroll != nil && !e.style.disabled { actionHit = (e, local) }
            let found = collectTargets(e, local)
            return (!needsTop || topHit != nil) && actionHit != nil && found
        }
        let handler = actionHit.flatMap { isBusy($0.element) ? nil : $0 }
        let top = topHit.flatMap { isBusy($0.element) ? nil : $0.element }
        let swallower = top.flatMap { LoomWheelGuard.guards($0, by: { $0.style.swallowsScroll }) ? $0 : nil }
        let blocker = swallower.flatMap { Self.chain($0).first { $0.style.swallowsScroll } }
        let tokens = input.flatMap { e -> Element? in
            guard e.kind == .tokenField, !inputIsCovered, !e.style.disabled, !isBusy(e), e.maxScrollOffset > 0, dy != 0, abs(dy) >= abs(dx) else { return nil }
            return blocker == nil || Self.chain(e).contains { $0 === blocker } ? e : nil
        }
        let under = child(p)
        let pointerChanged = hoveredChild !== under || (under == nil ? pointer != p : childPointer != p)
        if let child = under { enterChild(child, at: p) }
        if let child = child(p, stoppingAt: { Self.interactive($0) || Self.draggable($0) || $0 === handler?.element || $0 === swallower }),
           child.scroll(child.local(p), dx: dx, dy: dy, precise: precise) {
            glideOwner = GlideOwner(screen: child)
            return true
        }
        if tokens == nil, swallower != nil {
            if pointerChanged { hoverAfterScroll(p) }
            return true
        }
        let receiver = tokens == nil ? handler.flatMap { yields($0.element, at: p, scrollOnly: true) ? nil : $0.element } : nil
        if let e = scrollView(receiver, at: p, dx: dx, dy: dy, precise: precise) {
            glideOwner = GlideOwner(e, .action)
            hoverAfterScroll(p)
            return true
        }
        if let e = tokens {
            let offset = GlideOwner.step(Double(e.scrollOffset.y), Double(e.maxScrollOffset), by: dy).offset
            apply(ScrollStep(targetID: "", axis: .vertical, newOffset: offset, consumed: 0), to: e)
            glideOwner = GlideOwner(e, .scroll)
            hoverAfterScroll(p)
            return true
        }
        let row = painter.swipes.open?.element
        let offset = row.map(painter.swipes.offset)
        if swipe(p, dx: dx, dy: dy, precise: precise) { return true }
        #if !os(Android)
        if let e = hit(p, { $0.kind == .slider && $0.style.vertical && Self.interactive($0) })?.element {
            nudge(e, by: CGFloat(precise ? dy : dy / Self.wheelLineHeight))
            if pointerChanged { hoverAfterScroll(p) }
            return true
        }
        #endif
        if let row, offset != painter.swipes.offset(row) {
            container = nil
            input = nil
            _ = hit(runtime.root, p, collectTargets)
        }
        let blocksPaging = topHit.map { Self.chain($0.element).contains { $0.style.blocksPaging } } ?? false
        var targets: [ScrollTarget] = []
        var elements: [String: Element] = [:]
        let turnsPages = !LoomWheelGuard.holdsPages(under: top)
        var node = container
        while let e = node {
            if e.kind == .scroll {
                let id = String(describing: ObjectIdentifier(e))
                targets.append(ScrollTarget(id: id, axis: .vertical, offset: Double(e.scrollOffset.y), maxOffset: Double(max(0, e.maxScrollOffset))))
                elements[id] = e
            } else if e.kind == .hscroll, !e.isPager || (turnsPages || pageSwipes[ObjectIdentifier(e)] != nil) && !e.style.disabled {
                let id = String(describing: ObjectIdentifier(e))
                if e.isPager, blocksPaging, !scrollRouter.isOwned(by: id, at: clock.now) {
                    node = e.parent
                    continue
                }
                var target = ScrollTarget(id: id, axis: .horizontal, offset: Double(e.scrollOffset.x), maxOffset: Double(max(0, e.contentSize.width - e.frame.width)))
                target.mapsVerticalWheel = !e.isPager && !e.style.stripWheel
                targets.append(target)
                elements[id] = e
            }
            node = e.parent
        }
        let continues = elements.contains { id, e in pageSwipes[ObjectIdentifier(e)] != nil || scrollRouter.ownerID == id && scrollRouter.isLocked(at: clock.now) }
        let titles = !continues && (abs(dx) > abs(dy) || precise) ? hit(p, painter.scrollsTitles)?.element : nil
        var dx = dx, turnsTitles = false
        if precise, Self.reportsLift, !isHeldBack, let titles {
            guard let move = titleWheel.move(titles, dx: dx, dy: dy, at: p, time: clock.now, timeout: scrollRouter.gestureTimeout) else {
                if pointerChanged { hoverAfterScroll(p) }
                return true
            }
            turnsTitles = move.axis == .horizontal
            (dx, dy) = turnsTitles ? (Double(move.distance), 0) : (0, Double(move.distance))
        }
        if let titles {
            let id = String(describing: ObjectIdentifier(titles)), limit = Double(painter.segmentsLayout(titles).limit), offset = Double(painter.strip(titles).offset)
            targets.removeAll { $0.axis == .horizontal }
            targets.insert(ScrollTarget(id: id, axis: .horizontal, offset: titles.rightToLeft ? limit - offset : offset, maxOffset: limit), at: 0)
            elements[id] = titles
        }
        let firstField = input.flatMap { !isBusy($0) ? $0 : nil }
        let editor = painter.field.flatMap { field in
            field.element.flatMap { e -> (field: Field, id: String, overflow: Double)? in
                guard Field.multiline(e), firstField === e else { return nil }
                return (field, String(describing: ObjectIdentifier(e)), FieldLayout(e, type, field: field, texts: painter.texts).overflow)
            }
        }
        if let editor, editor.overflow > 0 {
            targets.insert(ScrollTarget(id: editor.id, axis: .vertical, offset: min(editor.field.scroll, editor.overflow), maxOffset: editor.overflow), at: 0)
        }
        let result = scrollRouter.route(chain: targets, dx: dx, dy: dy, precise: precise, time: clock.now)
        for step in result.steps {
            if let editor, step.targetID == editor.id {
                editor.field.scroll = step.newOffset
                continue
            }
            guard let e = elements[step.targetID] else { continue }
            if e === titles {
                let offset = CGFloat(step.newOffset)
                painter.scrollTitles(e, to: e.rightToLeft ? painter.segmentsLayout(e).limit - offset : offset)
                continue
            }
            scrollLive(step, on: e, precise: precise)
        }
        let moved = result.steps.last?.targetID ?? scrollRouter.ownerID
        glideOwner = GlideOwner(of: moved, in: elements, field: editor?.id == moved ? editor?.field : nil)
        if precise, parent == nil, result.lockedAxis == .vertical, abs(result.unconsumed) > ElasticEdge.smallestPull { stretchEdge(p, by: -result.unconsumed) }
        if !result.steps.isEmpty || (parent == nil && pointerChanged) { hoverAfterScroll(p) }
        return turnsTitles || !result.steps.isEmpty
    }

    func hoverAfterScroll(_ p: CGPoint) {
        if let child = child(p) {
            enterChild(child, at: p)
            child.hoverAfterScroll(child.local(p))
        } else {
            exitChild(at: p)
            hover(p)
        }
    }

    func apply(_ step: ScrollStep, to e: Element, fromAction: Bool = false) {
        if !fromAction { scrollActions.cancel(e) }
        slides[ObjectIdentifier(e)] = nil
        _ = e.takeRevealAnimation()
        if step.axis == .vertical {
            e.scrollOffset.y = CGFloat(step.newOffset)
            e.sticksToBottom = e.scrollOffset.y >= e.maxScrollOffset - 0.5
            painter.scrolled = (e, clock.now)
        } else if e.isPager {
            swipe(e, to: CGFloat(step.newOffset))
        } else {
            e.scrollOffset.x = CGFloat(step.newOffset)
        }
    }

    var bar: ScrollBar { painter.bar }

    func indicator(_ e: Element) -> Double { painter.indicator(e) }

    private func showBar(_ hits: ScrollBar.Hits) -> Bool {
        if painter.bar.isPressed { return true }
        let found = painter.bar.target(hits, in: self)?.track.element
        if let old = painter.bar.show(found) { painter.scrolled = (old, clock.now) }
        return found != nil
    }

    private func pressBar(at p: CGPoint, jumps: Bool) -> Bool {
        guard let (e, offset) = painter.bar.press(at: p, jumps: jumps, in: self) else { return false }
        scrollActions.cancel(e)
        _ = closeSwipes()
        cancelLongPress()
        (pressedChild, painter.pressed, drag, swipePress, selecting, selectingText) = (nil, nil, nil, false, false, false)
        exitChild(at: p)
        _ = painter.bar.show(e)
        hover(p)
        if offset != e.scrollOffset.y { moveBar(e, to: offset) }
        return true
    }

    private func moveBar(_ e: Element, to offset: CGFloat) {
        apply(ScrollStep(targetID: "bar", axis: .vertical, newOffset: Double(offset), consumed: Double(offset - e.scrollOffset.y)), to: e)
        loom_host_redraw()
    }

    private func followBar() -> Bool {
        guard let e = painter.bar.held else { return false }
        guard fieldIsVisible(e), !isBusy(e), ScrollBar.Track(e) != nil, let at = window(e).inverse?.apply(painter.bar.pointer) else {
            painter.bar.letGo()
            return false
        }
        guard let offset = painter.bar.offset(at: at.y) else { return false }
        moveBar(e, to: offset)
        return true
    }

    private func releaseBar() {
        for child in nested.values { child.releaseBar() }
        if painter.bar.isPressed { painter.bar.release() }
    }

    enum Pinch: UInt32 { case began, changed, ended, cancelled }

    func cancelPinch() {
        if let child = pinchedChild {
            pinchedChild = nil
            child.cancelPinch()
        } else if pinched != nil {
            pinch(pinchPoint, by: 0, .cancelled)
        }
    }

    func pinch(_ p: CGPoint, by magnification: Double, _ phase: Pinch) {
        if phase == .began {
            if let target = pointerMagnifier {
                pinchedChild = pressedChild
                pinched = pinchedChild == nil ? target : nil
            } else {
                pinchedChild = child(p)
                pinched = pinchedChild == nil && runtime.pinchHandlers ? magnified(at: p) : nil
            }
        }
        let over = phase == .ended || phase == .cancelled
        let target = pinched, child = pinchedChild
        if over { (pinched, pinchedChild) = (nil, nil) }
        if let child { return child.pinch(child.local(p), by: magnification, phase) }
        guard let e = target, let action = e.style.onMagnify, let local = window(e).inverse?.apply(p) else { return }
        pinchPoint = p
        painter.followsPointer = true
        runtime.perform(action: action, on: e, arguments: [.double(magnification), .bool(over), .double(logicalX(local.x, in: e)), .double(Double(local.y)), .bool(phase == .cancelled)])
        loom_host_redraw()
    }

    private var pointerMagnifier: Element? {
        if let pressedChild {
            guard nested.values.contains(where: { $0 === pressedChild }) else { return nil }
            return pressedChild.pointerMagnifier
        }
        for var held in [gesture?.view, pressing].compactMap({ $0 }) {
            if let e = held.follow(in: runtime), !e.style.disabled, !isBusy(e), e.style.onMagnify != nil { return e }
        }
        return nil
    }

    private func magnified(at p: CGPoint) -> Element? {
        guard let e = hit(p, { $0.style.onMagnify != nil && !$0.style.disabled })?.element, !yields(e, at: p) else { return nil }
        return e
    }

    func relayout() { _ = session.layout(in: size) }

    func firePage(_ pager: Element, position: CGFloat, animated: Bool) {
        guard let action = pager.style.onPage else { return }
        runtime.perform(action: action, on: pager, arguments: [.double(Double(position)), .bool(animated)])
    }

    private static func chain(_ e: Element) -> UnfoldFirstSequence<Element> { sequence(first: e) { $0.parent } }

    func window(_ e: Element) -> Affine {
        var pose = painter.pose(e), child = e
        while let x = child.parent {
            pose = pose.pinned(child, in: x)
            if x.kind.isScroll { pose = pose.then(.translation(-Double(x.scrollOffset.x), -Double(x.scrollOffset.y))) }
            if !x.kind.isTransparent { pose = pose.then(painter.pose(x)) }
            child = x
        }
        return pose
    }

    func logicalX(_ x: CGFloat, in e: Element) -> Double {
        Double(e.rightToLeft && !window(e).isMirrored ? e.frame.width - x : x)
    }

    private func pick(_ e: Element, _ local: CGPoint) {
        if !e.style.disabled, let index = TimeLayout(e, type).field(at: local) { focus(e, field: index) }
    }

    private func focus(_ e: Element, field index: Int) {
        if let entry = painter.timeEntry, entry.element === e { return entry.select(index) }
        focus(nil)
        painter.timeEntry = TimeEntry(e, index: index, session: Self.nextSession())
        nameFocusedField(e)
        publish()
    }

    private func nameFocusedField(_ e: Element?) {
        guard let slot = focusedFieldSlot else { return }
        runtime.set(slot: slot, .string(e.flatMap(LoomFocusTraversal.fieldId) ?? ""))
    }

    private func isShown(_ e: Element) -> Bool {
        let path = Array(sequence(first: e) { $0.parent })
        return path.last === runtime.root && !path.contains { $0.style.hidden } && !e.isInactiveAlternative
    }

    private static func nextSession() -> UInt32 {
        sessions = sessions == .max ? 1 : sessions + 1
        return sessions
    }

    private func focus(_ e: Element?, notify: Bool = true) {
        if focused != nil {
            focused = nil
            loom_host_redraw()
        }
        if painter.timeEntry != nil {
            painter.timeEntry = nil
            nameFocusedField(nil)
            publish()
            loom_host_redraw()
        }
        guard e == nil ? painter.field != nil : painter.field?.element !== e else { return }
        composed = nil
        painter.menu = nil
        if let old = painter.field {
            painter.field = nil
            if old.editor.endSession().committed { save(old) }
            nameFocusedField(nil)
            if let element = old.element, KeyEntry.holds(element) { report(element, KeyEntry.focus(false), directInput: false) }
            if let element = old.element, let action = element.style.onFocus {
                runtime.perform(action: action, on: element, arguments: [.bool(false), .bool(false), .bool(true)])
            }
            if painter.field != nil || painter.timeEntry != nil { return }
        }
        painter.field = e.map { Field($0, texts: painter.texts, session: Self.nextSession(), since: clock.now) }
        if let e { nameFocusedField(e) }
        if let e, KeyEntry.holds(e) { report(e, KeyEntry.focus(true), directInput: false) }
        if let e, let action = e.style.onFocus { runtime.perform(action: action, on: e, arguments: [.bool(true), .bool(true), .bool(true)]) }
        publish()
        if notify { onFieldSync?(painter.field, true) }
        loom_host_redraw()
    }

    private func report(_ e: Element, _ record: Value, directInput: Bool = true) {
        if let action = e.style.onChange { runtime.perform(action: action, on: e, arguments: [record], directInput: directInput) }
    }

    private func settleEntry(_ e: Element) -> Bool {
        if runtime.hasPendingChanges {
            keepElements()
            _ = session.layout(in: size)
        }
        return fieldIsVisible(e)
    }

    private func accepts(_ e: Element) -> Bool { settleEntry(e) && !e.style.disabled && !isBusy(e) }

    private func enter(_ e: Element, _ record: Value) {
        if accepts(e) { report(e, record) }
        loom_host_redraw()
    }

    private func point(_ kind: String, _ e: Element, at local: CGPoint, modifiers: UInt32, wasFocused: Bool) {
        enter(e, KeyEntry.pointer(kind, at: local, clicks: pressClicks, modifiers: modifiers, wasFocused: wasFocused))
    }

    private func entryKey(_ name: String, _ e: Element, modifiers: UInt32) {
        switch name {
        case "escape": focus(nil)
        case "enter": if accepts(e) { submit(e, e.style.text) }
        case "c", "x":
            guard name == "c" ? settleEntry(e) : accepts(e) else { return }
            let selected = KeyEntry(e).selected
            guard !selected.isEmpty, Self.copy(selected) else { return }
            if name == "x" { enter(e, KeyEntry.command("cut")) }
        default: if let command = KeyEntry.command(name, modifiers: modifiers) { enter(e, command) }
        }
    }

    private func imeEntry(_ session: UInt64) -> Element? {
        guard let field = painter.field, field.editor.sessionID == session else { return nil }
        return field.element.flatMap { KeyEntry.holds($0) ? $0 : nil }
    }

    private func imeEnter(_ e: Element, _ records: [Value]) -> Bool {
        composed = nil
        for record in records { enter(e, record) }
        onFieldSync?(painter.field, false)
        return true
    }

    private func imeAct(_ action: UInt32, _ e: Element) -> Bool {
        let keys: [UInt32: String] = [101: "backspace", 102: "delete", 103: "left", 104: "right", 105: "home", 106: "end"]
        switch action {
        case 2, 3, 4, 6, 100:
            entryKey("enter", e, modifiers: 0)
            if action == 6 { focus(nil) }
        case 5, 107: tab(back: false, fieldsOnly: true)
        case 7, 108: tab(back: true, fieldsOnly: true)
        case 109: focus(nil)
        default:
            guard let key = keys[action] else { return false }
            entryKey(key, e, modifiers: 0)
        }
        onFieldSync?(painter.field, false)
        return true
    }

    func fieldIsVisible(_ e: Element?, forTab: Bool = false) -> Bool {
        guard let e else { return false }
        return LoomFocusTraversal.isVisible(e, in: runtime, forTab: forTab)
    }

    private func forEachVisibleField(forTab: Bool = false, pickers: Bool = false, _ body: (Element) -> Void) {
        func visit(_ e: Element) {
            if Field.takes(e) || (forTab || pickers) && e.kind == .timePicker, fieldIsVisible(e, forTab: forTab) { body(e) }
        }
        visit(runtime.root)
        runtime.root.forEachDescendant(visit)
    }

    private static let tabKinds = Field.kinds.union([.timePicker])

    private var fieldCount: Int {
        var count = 0
        forEachVisibleField(forTab: true) { if !$0.style.disabled { count += 1 } }
        return count
    }

    var hasMultipleFields: Bool {
        if fieldCount > 1 { return true }
        session.realizeAllRows(containing: Self.tabKinds)
        return fieldCount > 1
    }

    private func spot(_ e: Element, _ field: Field, _ p: CGPoint) -> FieldSpot {
        window(e).inverse.map { FieldLayout(e, type, field: field, texts: painter.texts).spot($0.apply(p)) } ?? FieldSpot(offset: 0, line: 0)
    }

    private func character(_ e: Element, _ field: Field, under p: CGPoint) -> Int {
        window(e).inverse.map { FieldLayout(e, type, field: field, texts: painter.texts).character(under: $0.apply(p)) } ?? 0
    }

    private func clears(_ e: Element, at local: CGPoint) -> Bool {
        let field = painter.field.flatMap { $0.element === e ? $0 : nil }
        return e.kind == .searchField && FieldLayout(e, type, field: field, texts: painter.texts).search?.cancels(at: local, scale: painter.scale) == true
    }

    private func cancelSearch(_ e: Element) {
        guard let field = painter.field, field.element === e else {
            let field = Field(e, texts: painter.texts, session: 0, since: clock.now)
            field.edit = LoomTextEdit()
            return save(field)
        }
        if field.edit.text.isEmpty { focus(nil) } else { clear(field) }
    }

    private func clear(_ field: Field) { edited(field) { $0.replace(0..<$0.length, with: "") } }

    private func escape(_ field: Field) {
        if field.element?.kind == .searchField { clear(field) }
        focus(nil)
    }

    private func refuses(_ text: String, in field: Field) -> Bool {
        let edit = field.edit, selection = NSRange(location: edit.selection.lowerBound, length: edit.selection.count)
        return field.element?.kind == .searchField && !LoomSearchFieldReplacement(text, range: selection, fieldIsEmpty: edit.text.isEmpty).isAccepted
    }

    private func edited(_ field: Field, _ change: (inout LoomTextEdit) -> Void) {
        field.token = nil
        change(&field.edit)
        if field.element?.kind == .codeField {
            let digits = Self.accepted(field.edit.text, to: field)
            if digits != field.edit.text { _ = field.editor.reset(text: digits) }
        }
        save(field)
        refresh(field)
        tellHost(field)
    }

    private func tellHost(_ field: Field) {
        if painter.field === field { onFieldSync?(field, false) }
    }

    private func refresh(_ field: Field) {
        field.since = clock.now
        reveal(field)
        publish()
        loom_host_redraw()
    }

    private func save(_ field: Field) {
        let before = field.synced.count
        guard let e = field.element, let text = field.unsaved() else { return }
        if e.kind == .codeField || !e.style.secretField.isEmpty {
            keep(e, text, kind: text.count < before ? "delete" : "type")
            if e.kind == .codeField, text.count >= before { submit(e, text) }
            return
        }
        if let key = FieldTexts.key(e) {
            painter.texts[key] = text
            typed?(key, text, field.edit.caret)
            return
        }
        if let slot = e.style.binding {
            runtime.set(slot: Int(slot), .string(text))
            (e.textLayout as? TokenList)?.typed = text
        }
        if let action = e.style.onChange {
            runtime.perform(action: action, on: e, arguments: [.string(text)], directInput: true)
            takeBoundText(field)
        }
    }

    private func takeBoundText(_ field: Field) {
        guard let e = field.element, FieldTexts.key(e) == nil, let slot = e.style.binding, field.edit.marked == nil, field.editor.batchDepth == 0 else { return }
        _ = field.sync(text: runtime.slots[Int(slot)].text)
    }

    private func keep(_ e: Element, _ text: String, kind: String) {
        if let key = FieldTexts.key(e) { painter.texts[key] = text }
        if let slot = e.style.binding { runtime.set(slot: Int(slot), .string(text)) }
        if let action = e.style.onChange {
            let change: Value = e.style.secretField.isEmpty ? .record(["code": .string(text), "kind": .string(kind)]) : LoomSecretEdit.report(text, kind: .string(kind))
            runtime.perform(action: action, on: e, arguments: [change])
        }
    }

    private func submit(_ e: Element, _ text: String) {
        guard !e.style.disabled, !isBusy(e), e.kind != .codeField || text.count >= Field.limit(e) else { return }
        if !e.style.secretField.isEmpty { submitted?(e.style.secretField, text) }
        if let action = e.style.onTap { runtime.perform(action: action, on: e, arguments: e.style.secretField.isEmpty ? [.string(text)] : [], directInput: true) }
    }

    private func removes(_ e: Element, before edit: LoomTextEdit) -> Bool {
        guard let action = e.style.onRemove, edit.selection == 0..<0,
              e.kind == .textField ? edit.length == 0 : e.kind == .tokenField && e.style.stepCount == 0 else { return false }
        runtime.perform(action: action, on: e, arguments: [.null])
        return true
    }

    private func input(_ key: String) -> Element? {
        var found: Element?
        forEachVisibleField { if found == nil, $0.style.id == key || $0.style.secretField == key { found = $0 } }
        return found
    }

    func holds(_ key: String) -> Bool { input(key) != nil }

    func text(_ key: String) -> String { painter.texts[key] }

    func setText(_ key: String, _ text: String, caret: Int? = nil) {
        painter.texts[key] = text
        loom_host_redraw()
        guard let field = painter.field, let e = field.element, FieldTexts.key(e) == key else { return }
        _ = field.sync()
        if let caret { field.edit.place(min(max(0, caret), field.edit.length)) }
        refresh(field)
    }

    func submit(_ key: String) {
        if let e = input(key) { submit(e, painter.texts.text(e)) }
    }

    @discardableResult
    func focus(on key: String, selectAll: Bool = false) -> Bool {
        guard let e = input(key), !e.style.disabled else { return false }
        return focus(e, selectAll: selectAll)
    }

    private func blurAll() {
        var top = self
        while let next = top.parent { top = next }
        top.blur()
    }

    private func focus(_ e: Element, selectAll: Bool) -> Bool {
        if painter.field?.element !== e {
            blurAll()
            focus(e)
        }
        if selectAll, let field = painter.field, field.element === e, !KeyEntry.holds(e) { edited(field) { $0.select(0..<$0.length) } }
        return true
    }

    func draw(_ art: @escaping (String, Canvas, CGRect) -> Bool) { painter.art = { art($0, $1.unturned, $2) } }

    private func settle(_ field: Field) {
        if field.edit.marked != nil { edited(field) { $0.unmark() } }
    }

    private static func accepted(_ text: String, to field: Field) -> String {
        field.element?.kind == .codeField ? text.filter { $0.isASCII && $0.isNumber } : text
    }

    private func token(_ e: Element, at local: CGPoint) -> TokenList.Hit? {
        e.kind == .tokenField && !e.style.disabled ? type.tokens(e).hit(local, in: e) : nil
    }

    private func token(_ node: Access.Node) -> UInt32? {
        node.element.kind == .tokenField ? type.tokens(node.element).tokens.first { $0.part == node.part && $0.title == node.label }?.part : nil
    }

    private func choose(_ token: UInt32, of e: Element) {
        focus(e)
        guard let field = painter.field, field.element === e else { return }
        settle(field)
        select(token, in: field)
    }

    private func select(_ token: UInt32?, in field: Field) {
        field.edit.place(token == nil ? field.edit.length : 0)
        field.token = token
        refresh(field)
        tellHost(field)
    }

    private func remove(_ token: TokenList.Token, from e: Element) {
        type.tokens(e).removed.insert(token.part)
        if let action = e.style.onRemove { runtime.perform(action: action, on: e, arguments: [.int(token.id)], directInput: true) }
    }

    private func stepTokens(_ field: Field, _ e: Element, _ key: String) -> Bool {
        guard e.kind == .tokenField, !isBusy(e), field.edit.marked == nil, field.edit.selection.isEmpty, field.edit.caret == 0,
              let step = type.tokens(e).step(key, from: field.token, typed: !field.edit.text.isEmpty) else { return false }
        switch step {
        case let .select(token): select(token, in: field)
        case let .remove(token, next: next):
            select(next, in: field)
            remove(token, from: e)
        }
        return true
    }

    private func clearQueries() -> Bool {
        let grown = type.grown
        guard !grown.isEmpty else { return false }
        type.grown = []
        var changed = false
        for (e, untouched, end) in grown where fieldIsVisible(e) {
            e.scrollOffset.y = end
            let active = painter.field.flatMap { $0.element === e ? $0 : nil }
            let field = active ?? Field(e, texts: painter.texts, session: 0, since: clock.now)
            _ = active?.sync()
            let newer = e.style.binding.map { runtime.slots[Int($0)].text != e.style.text } ?? false
            if untouched, !newer, !field.edit.text.isEmpty {
                _ = field.editor.reset(text: "")
                save(field)
                changed = true
            }
            guard let active else { continue }
            active.token = nil
            refresh(active)
            tellHost(active)
        }
        return changed
    }

    private func finishImeEdit(_ field: Field, _ result: LoomFieldEditResult) -> Bool {
        guard !result.rejected else { return false }
        if result.committed { save(field) }
        refresh(field)
        if field.editor.batchDepth == 0 { tellHost(field) }
        return true
    }

    func imeBatch(begin: Bool, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.editor.sessionID == session else { return false }
        if begin {
            return field.editor.beginBatchEdit(session: session)
        }
        return finishImeEdit(field, field.editor.endBatchEdit(session: session))
    }

    func imeSetComposingText(_ text: String, cursor: Int, session: UInt64) -> Bool {
        if imeEntry(session) != nil {
            composed = (text, session)
            onFieldSync?(painter.field, false)
            return true
        }
        guard let field = painter.field, field.element != nil, field.editor.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.setComposingText(Self.accepted(text, to: field), newCursorPosition: cursor, session: session))
    }

    func imeCommitText(_ text: String, cursor: Int, session: UInt64) -> Bool {
        if let e = imeEntry(session) { return imeEnter(e, text.isEmpty ? [] : [KeyEntry.text("insert", text)]) }
        guard let field = painter.field, field.element != nil, field.editor.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.commitText(Self.accepted(text, to: field), newCursorPosition: cursor, session: session))
    }

    func imeSetComposingRegion(start: Int, end: Int, session: UInt64) -> Bool {
        guard imeEntry(session) == nil else { return false }
        guard let field = painter.field, field.element != nil, field.editor.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.setComposingRegion(utf16Start: start, utf16End: end, session: session))
    }

    func imeFinishComposingText(session: UInt64) -> Bool {
        if let e = imeEntry(session) {
            let text = composed?.session == session ? composed?.text ?? "" : ""
            return imeEnter(e, text.isEmpty ? [] : [KeyEntry.text("insert", text)])
        }
        guard let field = painter.field, field.element != nil, field.editor.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.finishComposingText(session: session))
    }

    func imeSetSelection(start: Int, end: Int, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.editor.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.setSelection(utf16Start: start, utf16End: end, session: session))
    }

    func imeReplaceText(start: Int, end: Int, text: String, cursor: Int, session: UInt64) -> Bool {
        if let e = imeEntry(session) { return imeEnter(e, text.isEmpty ? [] : [KeyEntry.text("insert", text)]) }
        guard let field = painter.field, field.element != nil, field.editor.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.replaceText(utf16Start: start, utf16End: end, text: Self.accepted(text, to: field), newCursorPosition: cursor, session: session))
    }

    func imeDeleteSurrounding(before: Int, after: Int, codePoints: Bool, session: UInt64) -> Bool {
        if let e = imeEntry(session) { return imeEnter(e, (before > 0 ? [KeyEntry.command("deleteBackward")] : []) + (after > 0 ? [KeyEntry.command("deleteForward")] : [])) }
        guard let field = painter.field, let e = field.element, field.editor.sessionID == session else { return false }
        if before == 1, after == 0, stepTokens(field, e, "backspace") { return true }
        let result = codePoints
            ? field.editor.deleteSurroundingTextInCodePoints(beforeCodePoints: before, afterCodePoints: after, session: session)
            : field.editor.deleteSurroundingText(beforeUTF16: before, afterUTF16: after, session: session)
        return finishImeEdit(field, result)
    }

    func imePerformAction(_ action: UInt32, session: UInt64) -> Bool {
        if let e = imeEntry(session) { return imeAct(action, e) }
        guard let field = painter.field, let e = field.element, field.editor.sessionID == session else { return false }
        let edit = field.edit, selection = edit.selection
        func move(_ offset: Int) -> Bool {
            field.token = nil
            field.edit.place(offset)
            return finishImeEdit(field, LoomFieldEditResult(selectionChanged: true))
        }
        func erase(_ before: Int, _ after: Int) -> Bool {
            finishImeEdit(field, selection.isEmpty ? field.editor.deleteSurroundingText(beforeUTF16: before, afterUTF16: after, keepingComposition: false, session: session)
                : field.editor.commitText("", newCursorPosition: 1, session: session))
        }
        switch action {
        case 2, 3, 4, 6, 100:
            let committed = field.editor.finishComposingText(session: session).committed
            let entered = committed && e.kind == .codeField && field.edit.text != field.synced
            if committed { save(field) }
            if e.kind == .codeField || !e.style.secretField.isEmpty {
                if !entered { submit(e, field.edit.text) }
            } else if let tap = e.style.onTap {
                if !isBusy(e) { runtime.perform(action: tap, on: e, arguments: [.string(field.edit.text)], directInput: true) }
                takeBoundText(field)
            } else if action == 100, Field.multiline(e) {
                return finishImeEdit(field, field.editor.commitText("\n", newCursorPosition: 1, session: session))
            }
            if action == 6 { focus(nil) } else { return finishImeEdit(field, LoomFieldEditResult()) }
        case 5, 107: tab(back: false, fieldsOnly: true)
        case 7, 108: tab(back: true, fieldsOnly: true)
        case 101:
            guard stepTokens(field, e, "backspace") || removes(e, before: edit) else { return erase(1, 0) }
            takeBoundText(field)
            return finishImeEdit(field, LoomFieldEditResult())
        case 102: return erase(0, 1)
        case 103: return stepTokens(field, e, "left") || move(selection.isEmpty ? edit.before(edit.caret) : selection.lowerBound)
        case 104: return stepTokens(field, e, "right") || move(selection.isEmpty ? edit.after(edit.caret) : selection.upperBound)
        case 105: return move(0)
        case 106: return move(edit.length)
        case 109: escape(field)
        default: return false
        }
        return true
    }

    func imeDismissed(session: UInt64) {
        guard let field = painter.field, field.editor.sessionID == session else { return }
        focus(nil)
    }

    private func reveal(_ field: Field, always: Bool = true) {
        guard let e = field.element, e.kind != .codeField else { return }
        if always, e.kind == .tokenField { type.tokens(e).reveal(field.token, in: e) }
        let layout = FieldLayout(e, type, field: field, texts: painter.texts)
        guard always || layout.sizes != field.revealed else { return }
        field.revealed = layout.sizes
        if Field.multiline(e) {
            let caret = layout.caret(field.edit.caret), kept = min(field.scroll, layout.overflow)
            let above = Double(caret.minY) - Field.margin, below = Double(caret.maxY - layout.area.height) + Field.margin
            field.scroll = max(0, min(layout.overflow, kept + (above < 0 ? above : max(0, below))))
            return
        }
        let width = Double(layout.area.width), x = Double(layout.caret(field.edit.caret).minX) - layout.left
        field.shift = max(0, min(max(0, layout.textWidth + 2 - width), x < field.shift ? x : max(field.shift, x + 2 - width)))
    }

    private func publish() {
        if let entry = painter.timeEntry { return loom_host_field(entry.session, "", true, 0, 0, .max, .max, 0, 0, 0, 0) }
        if painter.field == nil, parent != nil || nested.values.contains(where: \.editing) { return }
        let e = painter.field?.element, edit = painter.field?.edit, secure = e.map { Field.secret($0) || KeyEntry.holds($0) } ?? false
        let marked = edit?.marked, none = UInt32.max
        let caret = painter.field.flatMap { self.caret($0.session, $0.edit.selection) } ?? CGRect.zero
        loom_host_field(painter.field?.session ?? 0, secure ? "" : edit?.text ?? "", secure, UInt32(edit?.anchor ?? 0), UInt32(edit?.caret ?? 0),
                        marked.map { UInt32($0.lowerBound) } ?? none, marked.map { UInt32($0.upperBound) } ?? none,
                        Float(caret.minX), Float(caret.minY), Float(caret.width), Float(caret.height))
        guard let field = painter.field, let edit else { return }
        guard Log.verbose else { return }
        let line = "field \(field.session) \(secure ? "secure" : edit.text.debugDescription) selection \(edit.anchor)..\(edit.caret) marked \(marked.map { "\($0.lowerBound)..\($0.upperBound)" } ?? "none") undo \(edit.undoDepth) caret \(caret.minX) \(caret.minY) \(caret.width) \(caret.height)"
        if line != traced { Log.warn(line) }
        traced = line
    }

    private func owner(_ session: UInt32) -> Screen? {
        painter.field?.session == session || painter.timeEntry?.session == session ? self : nested.values.lazy.compactMap { $0.owner(session) }.first
    }

    func edit(_ kind: UInt32, session: UInt32, range: Range<Int>?, text: String, selected: Range<Int>?) {
        if painter.hostMenu != nil, [0, 1, 4].contains(kind), (owner(session) ?? self).painter.field?.edit.marked == nil {
            if kind == 0, !text.isEmpty {
                painter.hostMenu?.type(text)
                loom_host_redraw()
            }
            return
        }
        if let owner = owner(session), owner !== self { return owner.edit(kind, session: session, range: range, text: text, selected: selected) }
        if kind == 0, painter.timeEntry?.session == session { return type(text) }
        guard let field = painter.field, field.session == session, let e = field.element else { return }
        guard !Field.secret(e) || kind == 0 || kind == 4 else { return }
        tooltips.dismiss()
        if kind == 0, painter.menu != nil {
            painter.menu?.type(text, at: clock.now)
            return loom_host_redraw()
        }
        painter.menu = nil
        if kind == 4, let taken = documentTakes(text, pastedInto: e) { guard !taken, settleField(), painter.field === field else { return } }
        if KeyEntry.holds(e) {
            if kind == 4 || kind == 0 && !text.isEmpty { enter(e, KeyEntry.text(kind == 4 ? "paste" : "insert", text)) }
            return
        }
        if kind == 4, e.kind == .codeField { return pasteCode(text, into: field, element: e) }
        takeBoundText(field)
        if kind == 0, e.kind == .codeField, range == nil, field.edit.marked == nil, !text.isEmpty { return typeCode(text, into: field, element: e) }
        edited(field) { edit in
            switch kind {
            case 0, 4:
                if text.isEmpty, range == nil { edit.cancel() } else if !refuses(text, in: field) { edit.replace(range, with: kind == 4 ? edit.pasted(text) : text, as: kind == 0 ? .typing : .other) }
            case 1: edit.mark(range, with: text, selected: selected)
            case 2: edit.unmark()
            default: if let range { edit.select(range) }
            }
        }
    }

    func caret(_ session: UInt32, _ range: Range<Int>) -> CGRect? {
        if let owner = owner(session), owner !== self { return owner.caret(session, range) }
        guard let field = painter.field, field.session == session, let e = field.element else { return nil }
        if KeyEntry.holds(e) { return window(e).then(placement).bounds(CGRect(origin: .zero, size: e.frame.size)) }
        let layout = FieldLayout(e, type, field: field, texts: painter.texts), area = layout.area
        var rect = layout.caret(range.lowerBound)
        guard e.kind != .codeField else { return window(e).then(placement).bounds(rect) }
        if !range.isEmpty, let first = layout.rects(range).first { rect = first }
        let left = min(max(rect.minX, area.minX), area.maxX), top = min(max(rect.minY, area.minY), area.maxY)
        return window(e).then(placement).bounds(CGRect(x: left, y: top, width: max(0, min(rect.maxX, area.maxX) - left), height: max(0, min(rect.maxY, area.maxY) - top)))
    }

    func index(_ session: UInt32, _ p: CGPoint) -> Int? {
        if let owner = owner(session), owner !== self { return owner.index(session, owner.placement.inverse?.apply(p) ?? p) }
        guard let field = painter.field, field.session == session, let e = field.element, !KeyEntry.holds(e) else { return nil }
        return spot(e, field, p).offset
    }

    func paste(_ text: String) {
        if painter.hostMenu != nil { return }
        if painter.field == nil, let child = nested.values.first(where: \.editing) { return child.paste(text) }
        if let e = painter.field?.element, let taken = documentTakes(text, pastedInto: e) { guard !taken, settleField() else { return } }
        type(text)
    }

    func type(_ text: String) {
        if painter.hostMenu != nil { return }
        hideTooltips()
        if let entry = painter.timeEntry, let e = entry.element {
            if !isBusy(e), let time = entry.type(text) { change(e, time) }
            return
        }
        if painter.field == nil, let child = nested.values.first(where: \.editing) { return child.type(text) }
        guard let field = painter.field else { return }
        takeBoundText(field)
        guard !refuses(text, in: field) else { return }
        if let e = field.element, KeyEntry.holds(e) { return enter(e, KeyEntry.text("paste", text)) }
        if let e = field.element, e.kind == .codeField { return pasteCode(text, into: field, element: e) }
        edited(field) { $0.replace(with: $0.pasted(text)) }
    }

    private func pasteCode(_ text: String, into field: Field, element e: Element) {
        guard !e.style.disabled, !isBusy(e) else { return }
        let count = Field.limit(e)
        var code = ""
        for character in text {
            guard let digit = character.wholeNumberValue else { continue }
            guard (0...9).contains(digit), code.utf8.count < count else { return }
            code += String(digit)
        }
        guard code.utf8.count == count else { return }
        field.edit.replace(0..<field.edit.length, with: code)
        _ = field.unsaved()
        keep(e, code, kind: "paste")
        submit(e, code)
        refresh(field)
        tellHost(field)
    }

    private func typeCode(_ text: String, into field: Field, element e: Element) {
        guard !e.style.disabled, !isBusy(e) else { return }
        for digit in text.compactMap(\.wholeNumberValue) where (0...9).contains(digit) {
            let filled = field.edit.selection, cell = min(filled.lowerBound, Field.limit(e) - 1)
            field.edit.replace(cell..<max(filled.upperBound, min(cell + 1, field.edit.length)), with: String(digit))
            _ = field.unsaved()
            keep(e, field.edit.text, kind: "type")
            if cell == Field.limit(e) - 1 { submit(e, field.edit.text) }
        }
        refresh(field)
        onFieldSync?(field, false)
    }

    private func moveInCode(_ name: String, _ field: Field, _ e: Element) -> Bool {
        let edit = field.edit, cell = min(edit.caret, Field.limit(e) - 1)
        switch name {
        case "left": edited(field) { $0.place(edit.before(cell)) }
        case "right": edited(field) { $0.place(edit.after(cell)) }
        case "backspace" where edit.selection.isEmpty && cell < edit.length:
            edited(field) {
                $0.replace(cell..<cell + 1, with: "")
                if cell < $0.length { $0.place($0.before(cell)) }
            }
        default: return false
        }
        return true
    }

    static var copy: (String) -> Bool = { text in
        loom_host_copy(text)
        return true
    }

    #if os(Linux)
    static var offerSelection: ((String) -> Void)? = { loom_host_select($0) }
    static var pasteSelection: (() -> Void)? = { loom_host_paste_selection() }
    #else
    static var offerSelection: ((String) -> Void)?
    static var pasteSelection: (() -> Void)?
    #endif

    private static func copyVisible(_ text: String) -> Bool {
        Log.note("copied \(text.debugDescription)")
        return copy(text)
    }

    static let editKeys = ["enter", "backspace", "delete", "left", "right", "up", "down", "home", "end", "tab", "escape", "pageup", "pagedown", "a", "c", "x", "z", "space"]
    static let keys = editKeys + "bdefghijklmnopqrstuwy0123456789".map(String.init) + ["menu"]
    private static let documented = ["enter": "return", "backspace": "delete", "delete": "forwardDelete", "left": "left", "right": "right", "up": "up", "down": "down",
                                     "home": "home", "end": "end", "escape": "escape", "pageup": "pageUp", "pagedown": "pageDown", "space": "space"]

    var openMenu: EditMenu? { painter.menu }
    var closingMenu: EditMenu? { painter.closingMenu }
    var enclosing: Screen? { parent }
    var viewport: CGSize { size }
    var nestedScreens: [Screen] { Array(nested.values) }
    var holdsKeyboard: Bool { painter.field?.element != nil || painter.timeEntry?.element != nil || focused != nil || nested.values.contains(where: \.holdsKeyboard) }

    func unfocus() {
        wantedFocus = nil
        focus(nil)
    }

    var editing: Bool { painter.field?.element != nil || painter.timeEntry?.element != nil || nested.values.contains(where: \.editing) }

    func show(_ values: [String: Value]) {
        updates.merge(values) { $1 }
        loom_host_redraw()
    }

    @discardableResult
    func send(_ name: String, _ arguments: [Value] = []) -> Bool { runtime.handle(name, arguments) }

    func text(_ spans: [Span], width: Double = .infinity) -> TextBlock { type.block(Typesetter.Key(spans: spans, width: width)) }

    func ink(_ name: String) -> Ink { type.palette.ink(.token(name), "text") }

    func face(_ spec: FontSpec) -> Face { type.palette.face(spec) }

    func passEvent() { passed = true }

    private func handles(_ name: String) -> Bool { document.handlers.contains { $0.name == name } }

    private func offers(_ name: String, _ arguments: [Value]) -> Bool {
        let outer = passed
        defer { passed = outer }
        passed = false
        return runtime.handle(name, arguments) && !passed
    }

    private func documentID(_ e: Element, _ handler: String) -> String? {
        handles(handler) && [.textField, .searchField].contains(e.kind) ? LoomFocusTraversal.fieldId(e) : nil
    }

    private func offersKey(_ name: String, in field: Element?, send: Bool = false, modifiers: UInt32) -> Bool {
        if let id = field.flatMap({ documentID($0, "fieldKey") }),
           offers("fieldKey", [.string(name), .string(id), .bool(send), Self.modifiers(modifiers)]) { return true }
        return handles("key") && offers("key", [.string(name), Self.modifiers(modifiers), .bool(modifiers & 32 != 0)])
    }

    private func documentTakes(_ name: String, typedInto e: Element, modifiers: UInt32) -> Bool? {
        guard name != "space", let key = name == "tab" ? name : Self.documented[name], documentID(e, "fieldKey") != nil else { return nil }
        return offersKey(key, in: e, send: name == "enter" && modifiers & 5 == 0, modifiers: modifiers)
    }

    private var keyboardChild: Screen? {
        painter.field == nil && painter.timeEntry == nil && focused == nil ? nested.values.first(where: \.holdsKeyboard) ?? hoveredChild : nil
    }

    private var keepsShortcuts: Bool {
        painter.menu != nil || painter.hostMenu != nil || painter.field?.edit.marked != nil || nested.values.contains(where: \.keepsShortcuts)
    }

    func takesShortcut(_ name: String, modifiers: UInt32) -> Bool {
        if let menu = painter.hostMenu, name.count == 1 {
            if modifiers & 16 != 0, modifiers & 5 == 0 { menu.press(LoomMenuKeyPress(command: name)) }
            loom_host_redraw()
            return true
        }
        guard modifiers & 30 == 18, LoomKeyNames.shortcut(0, characters: name, modifiers: .control) != nil, !keepsShortcuts else { return false }
        if editing ? ["a", "c", "x", "z"].contains(name) : name == "c" && selectedText != nil { return false }
        if let child = keyboardChild, child.takesShortcut(name, modifiers: modifiers) { return true }
        var names = [name]
        if modifiers & 1 == 0 {
            if name == "f" { names = ["search", name] }
            if "rt0123456789".contains(name) { names = ["cmd" + name.uppercased(), name] }
        }
        guard names.contains(where: { offersKey($0, in: painter.field?.element, modifiers: modifiers) }) else { return false }
        hideTooltips()
        loom_host_redraw()
        return true
    }

    private func documentTakes(_ text: String, pastedInto e: Element) -> Bool? {
        documentID(e, "paste").map { offers("paste", [.string($0), .string(e.style.secretField.isEmpty ? text : "")]) }
    }

    private func settleField() -> Bool {
        let changed = runtime.hasPendingChanges
        if changed {
            keepElements()
            _ = session.layout(in: size)
        }
        guard let field = painter.field, field.element.map(Field.opens) == true, fieldIsVisible(field.element) else { return false }
        if changed, field.sync() {
            refresh(field)
            tellHost(field)
        }
        return true
    }

    func wantFocus(_ id: String, selectAll: Bool) {
        leaving = nil
        if runtime.hasPendingChanges || !focusField(id, selectAll: selectAll) { wantedFocus = (id, selectAll) }
        loom_host_redraw()
    }

    func endEditing() {
        wantedFocus = nil
        leaving = painter.field
        loom_host_redraw()
    }

    private func focusField(_ id: String, selectAll: Bool) -> Bool {
        var found: Element?
        forEachVisibleField(pickers: true) { e in
            if found == nil, !e.style.disabled, Self.chain(e).contains(where: { $0.style.id == id }) { found = e }
        }
        guard let found else { return false }
        unrevealed = found
        if found.kind == .timePicker {
            if painter.timeEntry?.element !== found { blurAll() }
            focus(found, field: 0)
            return true
        }
        if selectAll, painter.field?.element === found { _ = painter.field?.sync() }
        return focus(found, selectAll: selectAll)
    }

    func takes(_ name: String, modifiers: UInt32) -> Bool {
        if painter.hostMenu != nil {
            key(name, modifiers: modifiers)
            return true
        }
        if name == "escape", cancelReorder() || cancelToggle() { return true }
        if name == "escape", painter.menu == nil, closeSwipes() { return true }
        if painter.menu != nil {
            key(name, modifiers: modifiers)
            return true
        }
        if operate(name) { return true }
        if let child = keyboardChild, child.takes(name, modifiers: modifiers) { return true }
        guard let name = name == "tab" && document.functions.contains("ui.pass") ? name : Self.documented[name] else { return false }
        hideTooltips()
        loom_host_redraw()
        passed = false
        return runtime.handle("key", [.string(name), Self.modifiers(modifiers), .bool(modifiers & 32 != 0)]) && !passed
    }

    func key(_ name: String, modifiers: UInt32) {
        hideTooltips()
        if let menu = painter.hostMenu {
            if name == "space" { menu.type(" ") } else { menu.press(LoomMenuKeyPress(key: Self.documented[name], modifiers: Self.flags(modifiers), isRepeat: modifiers & 32 != 0)) }
            return loom_host_redraw()
        }
        if name == "escape", cancelReorder() || cancelToggle() { return }
        let extending = modifiers & 1 != 0, command = modifiers & 16 != 0, word = modifiers & 4 != 0 || (modifiers & 2 != 0 && modifiers & 16 != 0)
        loom_host_redraw()
        if let action = painter.menu?.press(Self.documented[name]) {
            switch action {
            case let .activate(row): if let chosen = painter.menu?.rows[row].command { choose(chosen) }
            case .close: painter.menu = nil
            default: break
            }
            return
        }
        if name == "c", !editing, let text = selectedText { return _ = Self.copyVisible(text) }
        if name == "escape", painter.field?.edit.marked == nil, closeSwipes() { return }
        if let entry = painter.timeEntry {
            if name == "escape" { focus(nil) } else if name == "tab" || entry.element.map(isBusy) != true { entry.key(name, back: extending) }
            return
        }
        if let child = keyboardChild { return child.key(name, modifiers: modifiers) }
        func addsLine(_ e: Element?) -> Bool { name == "enter" && modifiers & 5 != 0 && e.map { Field.multiline($0) && !$0.style.secure } == true }
        if !addsLine(painter.field?.element), let field = painter.field, let e = field.element, field.edit.marked == nil, let key = FieldTexts.key(e), pressed?(key, name, field.edit.selection) == true { return }
        if let field = painter.field, let e = field.element, field.edit.marked == nil, let taken = documentTakes(name, typedInto: e, modifiers: modifiers) {
            guard !taken, settleField() else { return }
        }
        if name == "tab" { return tab(back: extending) }
        if operate(name) { return }
        guard let field = painter.field, let e = field.element else { return page(name, back: extending) }
        if KeyEntry.holds(e) { return entryKey(name, e, modifiers: modifiers) }
        takeBoundText(field)
        let far = command && modifiers & 8 != 0
        if field.edit.marked != nil, name != "z" {
            edited(field) { if ["backspace", "escape"].contains(name) { $0.cancel() } else { $0.unmark() } }
            if ["backspace", "escape"].contains(name) { return }
        }
        if e.kind == .codeField, moveInCode(name, field, e) { return }
        if !word, !command, !extending || name == "backspace", stepTokens(field, e, name) { return }
        let edit = field.edit, selection = edit.selection
        let layout = FieldLayout(e, type, field: field, texts: painter.texts)
        func left() -> Int { far ? layout.edge(edit.caret, end: false).offset : word ? field.word(from: edit.caret, forward: false) : edit.before(edit.caret) }
        func right() -> Int { far ? layout.edge(edit.caret, end: true).offset : word ? field.word(from: edit.caret, forward: true) : edit.after(edit.caret) }
        func move(_ offset: Int) { edited(field) { $0.place(offset, extending: extending) } }
        func move(to spot: FieldSpot) {
            field.place(spot, extending: extending)
            refresh(field)
            tellHost(field)
        }
        func step(_ lines: Int) {
            move(to: layout.step(extending ? edit.caret : lines < 0 ? selection.lowerBound : selection.upperBound, lines: lines))
        }
        let steps = selection.isEmpty || extending || word || far
        var name = name
        if name == "left" || name == "right", !far, layout.isRightToLeft(at: edit.caret) { name = name == "left" ? "right" : "left" }
        switch name {
        case "enter" where addsLine(e): edited(field) { $0.replace(with: "\n", as: .typing) }
        case "enter":
            if e.kind == .codeField || !e.style.secretField.isEmpty { return submit(e, edit.text) }
            if let action = e.style.onTap {
                if !isBusy(e) { runtime.perform(action: action, on: e, arguments: [.string(edit.text)], directInput: true) }
                return
            }
            if Field.multiline(e) { edited(field) { $0.replace(with: "\n", as: .typing) } }
        case "backspace":
            if removes(e, before: edit) { return }
            edited(field) { $0.replace(selection.isEmpty ? left()..<edit.caret : selection, with: "", as: .deleting) }
        case "delete": edited(field) { $0.replace(selection.isEmpty ? edit.caret..<right() : selection, with: "", as: .deleting) }
        case "left": move(steps ? left() : selection.lowerBound)
        case "right": move(steps ? right() : selection.upperBound)
        case "home", "up", "end", "down":
            let back = name == "home" || name == "up"
            #if os(Windows)
            if command, edit.multiline, name == "up" || name == "down" {
                let text = edit.text
                let at = String.Index(utf16Offset: edit.caret, in: text)
                let newline = back
                    ? text[..<at].dropLast().lastIndex(where: \.isNewline)
                    : text[at...].firstIndex(where: \.isNewline)
                if let newline { return move(text.index(after: newline).utf16Offset(in: text)) }
            }
            #endif
            guard !command else { return move(back ? 0 : edit.length) }
            if name == "up" || name == "down" { return step(back ? -1 : 1) }
            move(to: layout.edge(extending ? edit.caret : back ? selection.lowerBound : selection.upperBound, end: !back))
        case "pageup": step(-layout.page)
        case "pagedown": step(layout.page)
        case "escape": escape(field)
        case "a": edited(field) { $0.select(0..<edit.length) }
        case "c", "x":
            guard !Field.secret(e), !selection.isEmpty, Self.copyVisible(edit.selected) else { return }
            if name == "x" { edited(field) { $0.replace(selection, with: "") } }
        case "z": edited(field) { edit in
            if extending { edit.redo() } else { edit.revert() }
        }
        default: break
        }
    }

    private func tab(back: Bool, fieldsOnly: Bool = false) {
        session.realizeAllRows(containing: Self.tabKinds)
        let current = painter.field?.element ?? painter.timeEntry?.element ?? focused
        var stops: [Element] = []
        if fieldsOnly {
            forEachVisibleField(forTab: true) { if !$0.style.disabled || $0 === current { stops.append($0) } }
        } else {
            stops = tabStops(keeping: current)
        }
        guard let next = LoomFocusTraversal.next(in: stops, after: current, forward: !back) else { return }
        if next.kind == .timePicker {
            focus(next, field: 0)
        } else if Field.takes(next) {
            focus(next)
        } else {
            focus(nil)
            focused = next
            loom_host_redraw()
        }
        unrevealed = next
        if !fieldsOnly, let field = painter.field, let e = field.element, !KeyEntry.holds(e) { edited(field) { $0.select(0..<$0.length) } }
    }

    func accessNodes() -> [Access.Node] {
        var nodes = Access(screen: self, type: type, field: painter.field, timeEntry: painter.timeEntry, texts: painter.texts, strings: environment.strings, place: { self.window($0).then(self.placement) },
                           embedded: { $0.kind == .media ? self.nested[Painter.source($0)] : nil }).nodes(runtime.root)
        if let focused {
            let own = nodes.indices.filter { nodes[$0].element === focused && nodes[$0].link == nil }
            if let index = own.first(where: { nodes[$0].on == true }) ?? own.first { nodes[index].focused = true }
        }
        return nodes
    }

    func release(except screen: Screen) {
        if screen !== self { focus(nil) }
        for child in nested.values { child.release(except: screen) }
    }

    func perform(_ node: Access.Node, _ action: Access.Action, value: Double, text: String) {
        let e = node.element, s = e.style
        guard LoomFocusTraversal.isVisible(e, in: runtime, forTab: false), !isBusy(e) else { return }
        loom_host_redraw()
        if action == .reveal {
            if e.kind == .tokenField {
                let token = token(node)
                guard token != nil || node.part == 0 else { return }
                type.tokens(e).reveal(token, in: e)
            }
            let links = node.role == .link && node.part > 0 ? type.links(e).map(\.frame) : [], index = Int(node.part) - 1
            return reveal(e, links.indices.contains(index) ? links[index] : nil)
        }
        if let link = node.link, action == .press {
            guard node.enabled, !s.disabled else { return }
            return open(e, link)
        }
        guard !s.disabled || (action == .press && s.onTap != nil) else { return }
        if e.kind == .timePicker { return adjust(e, Int(node.part) - 1, action, to: value) }
        switch action {
        case .press:
            if let press = s.onAccessibilityPress { return runtime.perform(action: press, on: e, directInput: true) }
            guard Self.interactive(e) else { return }
            if e.kind == .tokenField, node.part > 0 { return token(node).map { choose($0, of: e) } ?? () }
            let center = CGPoint(x: node.frame.midX, y: node.frame.midY), middle = placement.inverse?.apply(center) ?? center
            activate(e, window(e).inverse?.apply(middle) ?? .zero, middle, 0, flipping: e.kind == .toggle ? e : nil)
        case .menu:
            guard let menu = s.onMenu,
                  let area = e.kind == .segments ? segmentFrames(of: e).dropFirst(Int(node.part)).first : CGRect(origin: .zero, size: e.frame.size) else { return }
            let local = CGPoint(x: area.midX, y: area.midY)
            showMenu(e, menu, local, window(e).apply(local))
        case .increment, .decrement:
            let up = action == .increment
            if let adjust = s.onAccessibilityAdjust { return runtime.perform(action: adjust, on: e, arguments: [.bool(up)], directInput: true) }
            if e.kind == .stepSlider { return step(e, to: Double(shownStep(e) + (up ? 1 : -1))) }
            step(e, to: currentValue(s) + (up ? 1 : -1) * (s.step.flatMap { $0 > 0 ? $0 : nil } ?? (s.maxValue - s.minValue) / 20))
        case .focus:
            if Field.takes(e) { focus(e) }
            if e.kind == .tokenField, let field = painter.field, field.element === e {
                field.token = nil
                reveal(field)
            }
        case .edit:
            if KeyEntry.holds(e) { return enter(e, KeyEntry.text("set", value.isFinite ? String(value) : text)) }
            if !Field.takes(e) { return value.isFinite ? step(e, to: value) : () }
            focus(e)
            if let field = painter.field { edited(field) { $0.select(0..<$0.length); $0.replace(with: value.isFinite ? String(value) : text) } }
        case .named:
            let moves = rowMoves(e), names = Access.names(e), swipes = Access.swipes(e), charts = chartSteps(e)
            guard let position = Int(exactly: value), node.names.indices.contains(position), moves.map(\.name) + names.map(\.name) + swipes.map(\.title) + charts.map(\.name) == node.names else { return }
            if moves.indices.contains(position) { return moveRow(of: e, by: moves[position].offset) }
            let index = position - moves.count
            if names.indices.contains(index) {
                guard let named = s.onAccessibilityAction else { return }
                runtime.perform(action: named, on: e, arguments: [.int(names[index].index)], directInput: true)
            } else if swipes.indices.contains(index - names.count) {
                guard let row = Access.swipeRow(e), let action = row.style.onReveal else { return }
                runtime.perform(action: action, on: row, arguments: [.string(swipes[index - names.count].id)], directInput: true)
            } else {
                let step = charts[index - names.count - swipes.count].step
                if case let .series(series) = step { return legendTarget(e).toggle(index: series).map { showSeries($0, in: e) } ?? () }
                if let range = ChartState.of(e).range(after: step) { choose(range, in: e) }
            }
        case .reveal: break
        }
    }

    private func adjust(_ e: Element, _ index: Int, _ action: Access.Action, to value: Double) {
        guard LoomTimeValue(e.style.markers).fields.indices.contains(index) else { return }
        if action == .focus { return focus(e, field: index) }
        let entry = [painter.timeEntry, adjusted].compactMap { $0 }.first { $0.element === e } ?? TimeEntry(e, index: index, session: 0)
        adjusted = entry
        if let time = entry.adjust(index, action, to: value) { change(e, time) }
    }

    func step(_ e: Element, to value: Double) {
        let s = e.style
        if e.kind == .stepSlider {
            choose(value, in: e, until: nil)
        } else if e.kind == .slider {
            var next = max(s.minValue, min(s.maxValue, value))
            if let step = s.step, step > 0 { next = min(s.maxValue, s.minValue + ((next - s.minValue) / step).rounded() * step) }
            if next != currentValue(s) { change(e, .double(next)) }
        }
    }

    private func reportedStep(_ e: Element) -> Int {
        let host = hostStep(e)
        guard let choice = painter.stepChoice, choice.element === e, choice.host == host else { return host }
        return choice.reported
    }

    private func hostStep(_ e: Element) -> Int { LoomStepSliderGeometry.index(of: currentValue(e.style), count: e.style.stepCount) }

    func shownStep(_ e: Element) -> Int {
        guard let choice = painter.stepChoice, choice.element === e else { return hostStep(e) }
        return LoomStepSliderGeometry.index(of: Double(choice.position), count: e.style.stepCount)
    }

    private func settle(_ e: Element) {
        guard let choice = painter.stepChoice, choice.element === e, !e.style.disabled, !isBusy(e) else { return painter.stepChoice = nil }
        choose(Double(choice.position), in: e, until: clock.now + StepChoice.hold)
    }

    private func choose(_ step: Double, in e: Element, until: Double?) {
        guard e.style.stepCount > 0 else { return }
        let index = LoomStepSliderGeometry.index(of: step, count: e.style.stepCount), old = reportedStep(e)
        painter.stepChoice = StepChoice(element: e, position: CGFloat(index), reported: index, host: hostStep(e), until: until)
        if index != old { change(e, .int(index)) }
    }

    private func reveal(_ e: Element, _ part: CGRect? = nil, pages: Bool = true) {
        var parent = e.parent
        while let scroll = parent {
            defer { parent = scroll.parent }
            guard scroll.kind.isScroll, pages || !scroll.isPager else { continue }
            land(scroll)
            guard let back = window(scroll).inverse else { continue }
            let frame = window(e).then(back).bounds(part ?? CGRect(origin: .zero, size: e.frame.size)), size = scroll.frame.size
            let top = max(0, scroll.contentInsetTop), bottom = size.height - max(0, scroll.contentInsetBottom)
            let room = top < bottom ? (top: top, bottom: bottom) : (top: 0, bottom: size.height)
            func step(_ low: CGFloat, _ high: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat { low < from ? low - from : high > to ? min(high - to, low - from) : 0 }
            if scroll.kind == .hscroll {
                scroll.scrollOffset.x = max(0, min(scroll.contentSize.width - size.width, scroll.scrollOffset.x + step(frame.minX, frame.maxX, 0, size.width)))
            } else {
                scroll.scrollOffset.y = max(0, min(scroll.maxScrollOffset, scroll.scrollOffset.y + step(frame.minY, frame.maxY, room.top, room.bottom)))
                scroll.sticksToBottom = scroll.scrollOffset.y >= scroll.maxScrollOffset - 0.5
            }
        }
    }

    private func scrollForKeys() -> Element? {
        func scrolls(_ e: Element) -> Bool { e.kind == .scroll && e.maxScrollOffset > 0 }
        if let (e, _) = hit(runtime.root, pointer ?? CGPoint(x: size.width / 2, y: size.height / 2), { e, _ in scrolls(e) }) { return e }
        func first(in e: Element) -> Element? {
            if scrolls(e) { return e }
            if e.isPager {
                let pages = e.layoutChildren
                return pages.indices.contains(e.selectedPage) ? first(in: pages[e.selectedPage]) : nil
            }
            for (child, look) in painter.shownChildren(e) where !look.hidden { if let found = first(in: child) { return found } }
            return nil
        }
        return painter.look(runtime.root).hidden ? nil : first(in: runtime.root)
    }

    private func page(_ name: String, back: Bool) {
        guard let e = scrollForKeys() else { return }
        let page = e.pageDistance
        let steps: [String: CGFloat] = ["up": -40, "down": 40, "pageup": -page, "pagedown": page, "space": back ? -page : page, "home": -.greatestFiniteMagnitude, "end": .greatestFiniteMagnitude]
        guard let step = steps[name] else { return }
        scrollActions.cancel(e)
        e.scrollOffset.y = min(max(0, e.scrollOffset.y + step), e.maxScrollOffset)
        e.sticksToBottom = e.scrollOffset.y >= e.maxScrollOffset - 0.5
        painter.scrolled = (e, clock.now)
    }
}
