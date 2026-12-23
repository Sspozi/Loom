import AppKit
import LoomCore
import LoomCompiler
@_spi(LoomTools) import LoomUI
@_spi(LoomTools) import LoomCore
import LoomBenchSupport

public struct LoomEditorConfiguration {
    public var title: String
    public var source: String
    public var context: LoomUIContext
    public var prelude: String?
    public var completion: LoomCompletionData
    public var initialState: [String: Value]
    public var themes: [(name: String, theme: LoomTheme)]
    public var widths: [CGFloat]
    public var validate: ((Document) -> String?)?
    public var save: ((String) throws -> Void)?
    public var revertSource: (() -> String?)?
    public var trust: LoomTrust = .user
    public var isolatedCompiler: ((String) throws -> Document)?
    public var moduleResolver: LoomModuleResolver?
    public var sourceID: String?
    public var media: LoomNativeControlFactory?
    public var images: LoomImageSource?
    public var scenarioFile: LoomScenarioFile?
    public var demoTools: LoomDemoTools?
    public var documentScope: LoomDocumentScope?
    public var compilesSource = true
    public var validatesBeforePreview = false
    public var highlightsSyntax = true
    public var plainStatus: ((String) -> String?)?
    public var attach: ((LoomEditorView) -> Void)?
    public var layoutStore: LoomEditorLayoutStore = .shared
    public var consentKey: String?
    public var trustedSource: String?

    public init(title: String, source: String, context: LoomUIContext, prelude: String? = nil, completion: LoomCompletionData = LoomCompletionData(), initialState: [String: Value] = [:], themes: [(name: String, theme: LoomTheme)] = [], widths: [CGFloat] = [380, 480, 640], validate: ((Document) -> String?)? = nil, save: ((String) throws -> Void)? = nil, revertSource: (() -> String?)? = nil) {
        self.title = title
        self.source = source
        self.context = context
        self.prelude = prelude
        self.completion = completion
        self.initialState = initialState
        self.themes = themes
        self.widths = widths
        self.validate = validate
        self.save = save
        self.revertSource = revertSource
    }
}

public struct LoomEditorTestResult: Equatable {
    public let name: String
    public let passed: Bool
    public let location: String
    public let error: String

    public init(name: String, passed: Bool, location: String = "", error: String = "") {
        self.name = name
        self.passed = passed
        self.location = location
        self.error = error
    }
}

extension EditorChromeDocuments {
    private static var cache: [String: Document] = [:]

    static func document(_ source: String) -> Document {
        if let cached = cache[source] { return cached }
        let doc = try! LoomCompiler.compile(source, trust: .app)
        cache[source] = doc
        return doc
    }
}

final class LoomChromeHostView: NSView {
    let loomView: LoomView
    var onEmit: ((String, [Value]) -> Void)?
    var dragsWindowOnEmptyClick = false

    init(source: String, frame: NSRect = .zero) {
        let doc = EditorChromeDocuments.document(source)
        loomView = LoomView(document: doc, context: LoomUIContext(theme: EditorDesign.chromeTheme(dark: false), localize: { $0 }), initialState: [:], frame: frame, trust: .app)
        super.init(frame: frame)
        loomView.autoresizingMask = [.width, .height]
        loomView.onEmit = { [weak self] name, args in self?.onEmit?(name, args) }
        addSubview(loomView)
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    private var isDark: Bool { effectiveAppearance.loomIsDark }

    func updateAppearance() {
        loomView.update(context: LoomUIContext(theme: EditorDesign.chromeTheme(dark: isDark), localize: { $0 }))
    }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        if dragsWindowOnEmptyClick, let window {
            let local = loomView.convert(event.locationInWindow, from: nil)
            let hit = loomView.deepestRenderedElement(at: local) { _ in true }
            var interactive = false
            var cursor = hit
            while let el = cursor {
                if el.kind == .button || el.kind == .textField || el.style.cursor == "pointingHand" {
                    interactive = true
                    break
                }
                cursor = el.parent
            }
            if !interactive {
                window.performDrag(with: event)
                return
            }
        }
        super.mouseDown(with: event)
    }

    func set(_ name: String, _ value: Value) {
        loomView.runtime.set(name, value)
    }

    func flush() {
        loomView.updateNow()
    }
}

public final class LoomEditorView: NSView, NSTextViewDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTabViewDelegate, NSSplitViewDelegate {
    public static var openDemo: (() -> Void)?
    public static var openAssistant: ((LoomEditorView) -> Void)?
    public static var openAssistantWithContext: ((LoomEditorView, AssistantDropTarget) -> Void)?
    public static var decodeExternalImage: ((URL, @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest)?
    public private(set) var preview: LoomView? {
        didSet { caretElements = nil }
    }
    public var source: String { codeView.string }
    public var title: String { config.title }
    public var onEvent: ((String, [Value]) -> Void)?
    public var toolbarActions: LoomEditorToolbarActions? { didSet { syncChromeBars() } }
    public var onToggleSidebar: (() -> Void)?
    public var onOpenQuickOpen: (() -> Void)?
    public var onCloseTab: (() -> Void)?
    public var onFocusModeChange: ((Bool) -> Void)?
    public var onInvokeAssistant: ((LoomEditorView, AssistantDropTarget) -> Void)? { didSet { syncChromeBars() } }
    public var onCaptureDayNight: (() -> Void)? { didSet { refreshTestsView() } }
    public var onFixTestFailure: ((LoomEditorTestResult?) -> Void)?
    public var isAssistantBubbleActive: Bool = false { didSet { syncChromeBars() } }
    public var layoutStore: LoomEditorLayoutStore

    var config: LoomEditorConfiguration
    private let completionSession = LoomCompletionSession()
    var context: LoomUIContext
    let codeView: LoomCodeTextView
    private let codeScroll = NSScrollView()
    let codeZone = NSView()
    private let minimap = CodeMinimapView()
    private var minimapWidthConstraint: NSLayoutConstraint?
    let codeUndoManager = UndoManager()
    private var ruler: LineNumberRuler!
    let canvas = PreviewCanvas()
    let overlay = InspectOverlay()

    private let toolbarHost = LoomChromeHostView(source: EditorChromeDocuments.toolbar)
    private let previewBarHost = LoomChromeHostView(source: EditorChromeDocuments.previewBar)
    private let statusBarHost = LoomChromeHostView(source: EditorChromeDocuments.statusBar)
    private let bottomHeaderHost = LoomChromeHostView(source: EditorChromeDocuments.bottomHeader)
    private let diagnosticsHost = LoomChromeHostView(source: EditorChromeDocuments.diagnosticsList)
    let testsHost = LoomChromeHostView(source: EditorChromeDocuments.testsList)
    private let topSeparator = HairlineSeparatorView()
    private let previewBarSeparator = HairlineSeparatorView()
    private let bottomHeaderSeparator = HairlineSeparatorView()
    private let bottomSeparator = HairlineSeparatorView()

    private let stateTable = NSTableView()
    private let stateEmpty = EmptyHintView(icon: "slider.horizontal.3", title: "No state slots", subtitle: "Declare state count = 0 to inspect and edit live values here.")
    private lazy var eventClock: DateFormatter = {
        let clock = DateFormatter()
        clock.locale = .autoupdatingCurrent
        clock.timeZone = .autoupdatingCurrent
        clock.dateFormat = "HH:mm:ss.SSS"
        return clock
    }()
    let eventsView = NSTextView()
    private let eventsEmpty = EmptyHintView(icon: "bolt", title: "No events emitted", subtitle: "Interact with the preview or call emit(\"name\") inside an action.")
    let journalView = NSTextView()
    private let journalEmpty = EmptyHintView(icon: "text.alignleft", title: "No runtime trace yet", subtitle: "State changes, actions, and journal.print() entries appear here.")
    let profileView = NSTextView()
    private var liveProfiler: LoomProfiler?
    private var lastProfileJSON: Data?
    private lazy var recordButton = makeSmallButton("Record live", #selector(recordProfileAction))
    private let bytecodeView = NSTextView()
    let pluginBottomContainer = NSView()
    private let breakpointPopup = NSPopUpButton()
    private let debugger = LoomActionDebugger()
    private let debuggerStatus = NSTextField(labelWithString: "")
    private let debugBar = NSStackView()
    private var canvasTopToPreviewSep: NSLayoutConstraint?
    private var canvasTopToDebugBar: NSLayoutConstraint?
    private weak var previewColumnView: NSView?
    var editedScenario: LoomScenario?
    var selectedScenarioName = "Live state"
    private var mockPreview: LoomDeveloperSession?
    lazy var journal = LoomJournal { [weak self] in
        if Thread.isMainThread { self?.refreshJournal() }
        else { DispatchQueue.main.async { [weak self] in self?.refreshJournal() } }
    }
    private var journalRefreshPending = false
    private weak var formattedJournal: LoomJournal?
    private var firstJournalSequence = 0
    private var journalLineSpans: [Int] = []
    private var journalPrintText = ""
    let tree = EditorTree()
    private let inspectorTabs = NSTabView()
    private let bottomPanel = NSView()
    let libraryBrowser = LibraryBrowserView()
    var libraryBrowserVisible = false
    var inspecting = false
    private var liveReloadEnabled = false
    var selectedThemeIndex = 0
    private var eventCount = 0

    var statusLineText = ""
    var lastCompileFailed = false
    private var lastSignatureText = ""
    private var lastCompileMs = ""
    private var lastRenderMs = ""
    private var lastNodeCount = 0
    private var lastLayerCount = 0
    private var lastByteSize = ""
    private var builtInToolbarState = LoomEditorToolbarState()
    public private(set) var testResults: [LoomEditorTestResult] = []
    private var testSummaryText = ""
    private var testsRunning = false
    private var testDayCapturePath = ""
    private var testNightCapturePath = ""

    private static let compileQueue = DispatchQueue(label: "LoomTools.EditorCompile", qos: .userInitiated)
    private let backgroundCompilation: Bool
    var pendingCompile: DispatchWorkItem?
    private var pendingHighlight: DispatchWorkItem?
    private var pendingSignature: DispatchWorkItem?
    private var compileRevision = 0
    private var highlightRevision = 0
    var compilation: EditorCompilation? {
        didSet { cachedDisassembly = nil }
    }
    private var cachedDisassembly: String?
    var blockedCompilation: EditorCompilation?
    static let liveEditors = NSHashTable<LoomEditorView>.weakObjects()
    private lazy var consentGate: LoomChromeHostView = {
        let host = LoomChromeHostView(source: EditorChromeDocuments.consentGate, frame: canvas.bounds)
        host.autoresizingMask = [.width, .height]
        host.onEmit = { [weak self] name, _ in
            if name == "review" { self?.reviewConsent() }
        }
        return host
    }()
    var onCompilation: ((LoomEditorView) -> Void)?
    var onSourceChange: ((String) -> Void)?
    var onSave: ((String) -> Void)?
    private var focusedAppearance: Bool?
    private var highlightedSource = ""
    private var multilineHighlightRanges: [NSRange]?
    private var canReuseMultilineStyle = false
    var browserActive = true
    private var pendingLive: DispatchWorkItem?
    var slots: [StateSlot] = []
    private var stateEdits: [String: (UUID, DispatchWorkItem)] = [:]
    var sourceMap: [Int32: Range<Int>] = [:]
    var caretNodes: Set<Int32> = []
    private weak var cacheableOutlineRuntime: LoomRuntime?
    private var caretElements: (flush: Int, matches: [Element])?
    var hoverNode: Element?
    var lastError: NSRange?
    private var lastSlotValues: [Value]?
    private var canReuseStateCells = false
    private var dirty = false
    var mainSplit: NSSplitView?
    private var workspaceSplit: NSSplitView?
    var editorObservers: [UUID: (LoomEditorView, LoomEditorChange) -> Void] = [:]
    lazy var assistantOverlay = EditorAssistantOverlay()
    private var didPlaceDividers = false
    private var placingDividers = false
    private var renderMs: Double = 0

    private var sidebarAvailable = false
    private var sidebarVisible = true
    public private(set) var isBottomPanelVisible = true
    public private(set) var selectedBottomTab = "state"
    public private(set) var isFocusMode = false
    public private(set) var isMinimapVisible = false
    private var focusSnapshot: (bottom: Bool, library: Bool)?
    private let commandPalette = EditorPalettePanel()

    lazy var toolPane = DemoToolPane()
    lazy var replay = DemoReplay()
    var tool: LoomDemoTool?
    var toolTimer: Timer?
    var diagnostics: [LoomCompilation.Failure] = [] {
        didSet { diagnosticQuickFixes = nil }
    }
    var diagnosticSource: String? {
        didSet { diagnosticQuickFixes = nil }
    }
    private var diagnosticQuickFixes: [Bool]?
    var boundsOverlay = false
    private var showingOutlines = false
    var performanceOverlay = false
    var localizationOverlay = false
    var rtl = false
    var rasterScale: CGFloat?
    var localeIndex = 0
    let locales = [nil, "en", "de", "ar"]
    private let localeShortLabels = ["Sys", "EN", "DE", "AR"]
    var sampledInstructions: UInt64?
    var stopPerformanceClock: (() -> Void)?
    var displayFrameMs: Double?
    var lastPerformanceRefresh: CFTimeInterval = 0
    let performanceLabel = NSTextField(labelWithString: "")
    var snapshot: CGImage?
    var golden: CGImage?
    var goldenLoad: LoomImageRequest?
    var snapshotStatus = ""
    var diagnosticIndex = 0
    private var editedRange: NSRange?
    private var pendingReplacementText: String?

    public convenience init(_ config: LoomEditorConfiguration, frame: NSRect = NSRect(x: 0, y: 0, width: 1240, height: 800)) {
        self.init(config, frame: frame, backgroundCompilation: false)
        compile(immediately: true)
    }

    init(_ config: LoomEditorConfiguration, frame: NSRect, backgroundCompilation: Bool, startsCompilation: Bool = false, unsaved: Bool = false) {
        self.backgroundCompilation = backgroundCompilation
        self.dirty = unsaved
        self.layoutStore = config.layoutStore
        self.config = config
        self.config.completion.enableDocumentSymbolCaching()
        if config.context.libraries.libraries["finder"] == nil, config.source.contains("\nimport finder\n") {
            self.config.context.libraries = LoomGallery.messageFinderLibraries(config.context.libraries)
        }
        var mergedLibraries: [String: LoomLibrary] = [:]
        for lib in config.completion.libraries { mergedLibraries[lib.name] = lib }
        for lib in self.config.context.libraries.libraries.values { mergedLibraries[lib.name] = lib }
        self.config.completion.libraries = mergedLibraries.values.sorted { $0.name < $1.name }
        self.config.completion.trust = config.trust
        if self.config.completion.prelude == nil { self.config.completion.prelude = config.prelude }
        if self.config.completion.colorTokens.isEmpty { self.config.completion.colorTokens = config.context.theme.colors.keys.sorted() }
        if self.config.completion.fontStyles.isEmpty { self.config.completion.fontStyles = config.context.theme.fontSizes.keys.sorted() }
        self.config.completion.moduleResolver = config.moduleResolver
        self.config.completion.sourceID = config.sourceID
        self.context = self.config.context
        if #available(macOS 13.0, *) {
            codeView = LoomCodeTextView(usingTextLayoutManager: false)
        } else {
            codeView = LoomCodeTextView(frame: .zero)
        }
        super.init(frame: frame)
        LoomEditorView.liveEditors.add(self)
        isBottomPanelVisible = !layoutStore.bottomPanelCollapsed
        isMinimapVisible = layoutStore.minimapVisible
        selectedBottomTab = layoutStore.selectedBottomTab
        canvas.preset = layoutStore.previewPreset
        canvas.zoom = layoutStore.previewZoom
        canvas.deviceTitle = config.title

        journal.diagnostics.actionDebugger = debugger
        debugger.onPause = { [weak self] action in
            self?.debuggerStatus.stringValue = action.map { "Paused before action \($0)" } ?? ""
            self?.updateDebugBarVisibility()
        }
        if startsCompilation { compile(immediately: true, text: config.source) }
        build()
        codeView.string = config.source
        codeView.setSelectedRange(NSRange(location: 0, length: 0))
        codeView.rebuildLineIndex()
        codeView.updateBracketMatch()
        if backgroundCompilation { scheduleInitialHighlight() } else { highlight() }
        if let tools = config.demoTools { showTool(tools.initialTool) }
        else { selectBottomTab(selectedBottomTab, revealPanel: false) }
        config.attach?(self)
        syncChromeBars()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func makeSmallButton(_ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        b.controlSize = .small
        b.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        return b
    }

    private func build() {
        wantsLayer = true
        let font = LoomCodeTextView.codeFont()
        let para = LoomCodeTextView.codeParagraphStyle()
        codeView.configure()
        codeView.font = font
        codeView.defaultParagraphStyle = para
        codeView.typingAttributes = [.font: font, .foregroundColor: EditorDesign.text(dark: isDark), .paragraphStyle: para]
        codeView.isAutomaticQuoteSubstitutionEnabled = false
        codeView.isAutomaticDashSubstitutionEnabled = false
        codeView.isAutomaticTextReplacementEnabled = false
        codeView.isAutomaticSpellingCorrectionEnabled = false
        codeView.isContinuousSpellCheckingEnabled = false
        codeView.isGrammarCheckingEnabled = false
        codeView.isRichText = false
        codeView.allowsUndo = true
        codeView.usesFindBar = true
        codeView.isIncrementalSearchingEnabled = true
        codeView.textContainerInset = NSSize(width: 8, height: 10)
        codeView.isVerticallyResizable = true
        codeView.isHorizontallyResizable = false
        codeView.autoresizingMask = [.width]
        codeView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        codeView.textContainer?.widthTracksTextView = true
        codeView.delegate = self
        codeView.themeProvider = { [weak self] in self?.context.theme ?? .light }
        codeView.completionData = { [weak self] in self?.config.completion }
        codeView.completionProvider = { [weak self] text, cursor in
            guard let self, self.config.compilesSource else { return (NSRange(location: cursor, length: 0), []) }
            let r = LoomCompletion.complete(text, cursor: cursor, data: self.config.completion)
            return (r.range, r.items)
        }
        codeView.signatureProvider = { [weak self] text, cursor in
            guard let self, self.config.compilesSource else { return nil }
            return LoomCompletion.signatureHelp(text, cursor: cursor, data: self.config.completion)
        }
        codeView.docProvider = { [weak self] text, offset in
            guard let self, self.config.compilesSource else { return nil }
            return LoomCompletion.documentation(text, at: offset, data: self.config.completion)
        }
        codeView.onSave = { [weak self] in self?.save() }
        codeView.onFormat = { [weak self] in self?.format() }
        codeView.onToggleLibrary = { [weak self] in self?.toggleLibraryBrowser() }
        codeView.onJumpToRange = { [weak self] range in self?.jumpToCodeRange(range) }
        codeView.onJumpToDoc = { [weak self] doc in self?.revealInLibraryBrowser(doc) }
        codeView.onKeyCommand = { [weak self] event in self?.handleShortcut(event) ?? false }

        codeScroll.documentView = codeView
        codeScroll.hasVerticalScroller = true
        codeScroll.autohidesScrollers = true
        codeScroll.borderType = .noBorder
        ruler = LineNumberRuler(textView: codeView, scrollView: codeScroll)
        ruler.onClickDiagnosticLine = { [weak self] line in self?.selectDiagnostic(onLine: line) }
        codeScroll.verticalRulerView = ruler
        codeScroll.hasVerticalRuler = true
        codeScroll.rulersVisible = true
        codeScroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(codeScrolled), name: NSView.boundsDidChangeNotification, object: codeScroll.contentView)

        minimap.textView = codeView
        minimap.scrollView = codeScroll
        minimap.isHidden = !isMinimapVisible
        for v in [codeScroll, minimap] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            codeZone.addSubview(v)
        }
        let minimapW = minimap.widthAnchor.constraint(equalToConstant: isMinimapVisible ? CodeMinimapView.defaultWidth : 0)
        minimapWidthConstraint = minimapW
        NSLayoutConstraint.activate([
            codeScroll.topAnchor.constraint(equalTo: codeZone.topAnchor),
            codeScroll.leadingAnchor.constraint(equalTo: codeZone.leadingAnchor),
            codeScroll.bottomAnchor.constraint(equalTo: codeZone.bottomAnchor),
            codeScroll.trailingAnchor.constraint(equalTo: minimap.leadingAnchor),
            minimap.topAnchor.constraint(equalTo: codeZone.topAnchor),
            minimap.trailingAnchor.constraint(equalTo: codeZone.trailingAnchor),
            minimap.bottomAnchor.constraint(equalTo: codeZone.bottomAnchor),
            minimapW,
        ])

        libraryBrowser.onInsert = { [weak self] doc, missingImport in self?.insertFromBrowser(doc, missingImport: missingImport) }
        libraryBrowser.onClose = { [weak self] in self?.setLibraryBrowserVisible(false) }

        toolbarHost.dragsWindowOnEmptyClick = true
        toolbarHost.onEmit = { [weak self] name, args in
            guard let self, name == "action", case let .string(action)? = args.first else { return }
            self.handleToolbarAction(action)
        }
        previewBarHost.onEmit = { [weak self] name, args in
            guard let self else { return }
            if name == "theme", let first = args.first {
                if case let .int(idx) = first { self.selectTheme(idx) }
                else if case let .double(idx) = first { self.selectTheme(Int(idx)) }
            } else if name == "preview", case let .string(action)? = args.first {
                self.handlePreviewBarAction(action)
            }
        }
        statusBarHost.onEmit = { [weak self] name, args in
            guard let self, name == "status", case let .string(action)? = args.first else { return }
            if action == "diagnostics" {
                self.setBottomPanelVisible(true)
                self.selectBottomTab("diagnostics")
                self.jumpToError()
            }
        }
        bottomHeaderHost.onEmit = { [weak self] name, args in
            guard let self else { return }
            switch name {
            case "tab":
                if case let .string(id)? = args.first { self.selectBottomTab(id) }
            case "more":
                self.showMoreToolsMenu()
            case "collapse":
                self.setBottomPanelVisible(false)
            default:
                break
            }
        }
        diagnosticsHost.onEmit = { [weak self] name, args in
            guard let self, let first = args.first else { return }
            let idx: Int?
            if case let .int(v) = first { idx = v } else if case let .double(v) = first { idx = Int(v) } else { idx = nil }
            guard let idx else { return }
            self.diagnosticIndex = idx
            if name == "jump" { self.jumpToDiagnostic() }
            else if name == "quickfix" { _ = self.applyDemoQuickFix() }
        }
        testsHost.onEmit = { [weak self] name, args in
            guard let self else { return }
            switch name {
            case "run":
                self.runTests()
            case "capture":
                self.onCaptureDayNight?()
            case "fix":
                let failing = self.testResults.first { !$0.passed }
                if let handler = self.onFixTestFailure {
                    handler(failing)
                } else if let failing, self.window != nil {
                    let index = self.testResults.firstIndex(of: failing) ?? 0
                    let target = self.makeTestTarget(index: index, test: failing, highlightRect: self.testsHost.convert(self.testsHost.bounds, to: nil))
                    self.invokeAssistant(target: target)
                } else {
                    self.toggleOrOpenAssistant()
                }
            case "fixRow":
                let idx: Int?
                if case let .int(v)? = args.first { idx = v } else if case let .double(v)? = args.first { idx = Int(v) } else { idx = nil }
                if let idx, self.testResults.indices.contains(idx) {
                    let test = self.testResults[idx]
                    if let handler = self.onFixTestFailure {
                        handler(test)
                    } else if self.window != nil {
                        let target = self.makeTestTarget(index: idx, test: test, highlightRect: self.testsHost.convert(self.testsHost.bounds, to: nil))
                        self.invokeAssistant(target: target)
                    }
                }
            default:
                break
            }
        }

        if config.demoTools != nil {
            performanceLabel.font = LoomFont.loomMonospaced(ofSize: 10, weight: .medium) as NSFont
            performanceLabel.textColor = .white
            performanceLabel.backgroundColor = NSColor(srgbRed: 0.1, green: 0.12, blue: 0.16, alpha: 0.88)
            performanceLabel.drawsBackground = true
            performanceLabel.alignment = .center
            performanceLabel.isHidden = true
            canvas.performanceLabel = performanceLabel
        }

        breakpointPopup.controlSize = .small
        breakpointPopup.target = self
        breakpointPopup.action = #selector(breakpointChanged)
        for v in [breakpointPopup, makeSmallButton("Step", #selector(debugStep)), makeSmallButton("Continue", #selector(debugContinue)), debuggerStatus, NSView()] as [NSView] {
            debugBar.addArrangedSubview(v)
        }
        debugBar.orientation = .horizontal
        debugBar.alignment = .centerY
        debugBar.spacing = 6
        debugBar.edgeInsets = NSEdgeInsets(top: 3, left: 10, bottom: 3, right: 10)
        debugBar.isHidden = true

        canvas.overlay = overlay
        overlay.onHover = { [weak self] p in self?.hover(p) }
        overlay.onPick = { [weak self] p in self?.pick(p) }

        let previewColumn = NSView(frame: NSRect(x: 0, y: 0, width: max(360, bounds.width / 2), height: max(320, bounds.height - 260)))
        previewColumnView = previewColumn
        debugBar.translatesAutoresizingMaskIntoConstraints = false
        for v in [previewBarHost, previewBarSeparator, canvas] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            previewColumn.addSubview(v)
        }
        let topToSep = canvas.topAnchor.constraint(equalTo: previewBarSeparator.bottomAnchor)
        canvasTopToPreviewSep = topToSep
        NSLayoutConstraint.activate([
            previewBarHost.topAnchor.constraint(equalTo: previewColumn.topAnchor),
            previewBarHost.leadingAnchor.constraint(equalTo: previewColumn.leadingAnchor),
            previewBarHost.trailingAnchor.constraint(equalTo: previewColumn.trailingAnchor),
            previewBarHost.heightAnchor.constraint(equalToConstant: 34),
            previewBarSeparator.topAnchor.constraint(equalTo: previewBarHost.bottomAnchor),
            previewBarSeparator.leadingAnchor.constraint(equalTo: previewColumn.leadingAnchor),
            previewBarSeparator.trailingAnchor.constraint(equalTo: previewColumn.trailingAnchor),
            previewBarSeparator.heightAnchor.constraint(equalToConstant: 1),
            topToSep,
            canvas.leadingAnchor.constraint(equalTo: previewColumn.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: previewColumn.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: previewColumn.bottomAnchor),
        ])

        buildBottomPanel()

        let split = NSSplitView(frame: bounds)
        split.isVertical = true
        split.dividerStyle = .thin
        split.delegate = self
        split.addArrangedSubview(codeZone)
        split.addArrangedSubview(previewColumn)
        split.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        split.setHoldingPriority(.defaultLow + 1, forSubviewAt: 1)

        let workspace = NSSplitView(frame: bounds)
        workspace.isVertical = false
        workspace.dividerStyle = .thin
        workspace.delegate = self
        workspace.addArrangedSubview(split)
        workspace.addArrangedSubview(bottomPanel)
        workspace.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        workspace.setHoldingPriority(.defaultLow + 2, forSubviewAt: 1)

        for v in [toolbarHost, topSeparator, workspace, bottomSeparator, statusBarHost] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }

        let libraryMinW = libraryBrowser.widthAnchor.constraint(greaterThanOrEqualToConstant: 260)
        libraryMinW.priority = .defaultHigh
        let codeMinW = codeZone.widthAnchor.constraint(greaterThanOrEqualToConstant: 260)
        codeMinW.priority = .defaultHigh
        let previewMinW = previewColumn.widthAnchor.constraint(greaterThanOrEqualToConstant: 260)
        previewMinW.priority = .defaultHigh
        let splitMinH = split.heightAnchor.constraint(greaterThanOrEqualToConstant: 220)
        splitMinH.priority = .defaultHigh

        NSLayoutConstraint.activate([
            toolbarHost.topAnchor.constraint(equalTo: topAnchor),
            toolbarHost.leadingAnchor.constraint(equalTo: leadingAnchor),
            toolbarHost.trailingAnchor.constraint(equalTo: trailingAnchor),
            toolbarHost.heightAnchor.constraint(equalToConstant: LoomEditorWindowStyle.headerHeight),
            topSeparator.topAnchor.constraint(equalTo: toolbarHost.bottomAnchor),
            topSeparator.leadingAnchor.constraint(equalTo: leadingAnchor),
            topSeparator.trailingAnchor.constraint(equalTo: trailingAnchor),
            topSeparator.heightAnchor.constraint(equalToConstant: 1),
            workspace.topAnchor.constraint(equalTo: topSeparator.bottomAnchor),
            workspace.leadingAnchor.constraint(equalTo: leadingAnchor),
            workspace.trailingAnchor.constraint(equalTo: trailingAnchor),
            workspace.bottomAnchor.constraint(equalTo: bottomSeparator.topAnchor),
            bottomSeparator.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomSeparator.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomSeparator.heightAnchor.constraint(equalToConstant: 1),
            bottomSeparator.bottomAnchor.constraint(equalTo: statusBarHost.topAnchor),
            statusBarHost.leadingAnchor.constraint(equalTo: leadingAnchor),
            statusBarHost.trailingAnchor.constraint(equalTo: trailingAnchor),
            statusBarHost.bottomAnchor.constraint(equalTo: bottomAnchor),
            statusBarHost.heightAnchor.constraint(equalToConstant: 26),
            libraryMinW,
            codeMinW,
            previewMinW,
            splitMinH,
        ])
        mainSplit = split
        workspaceSplit = workspace
        applySurfaceColors()
    }

    private func buildBottomPanel() {
        bottomPanel.wantsLayer = true
        let nameColumn = NSTableColumn(identifier: .init("name"))
        nameColumn.title = "State"
        nameColumn.width = 160
        let valueColumn = NSTableColumn(identifier: .init("value"))
        valueColumn.title = "Value"
        valueColumn.width = 400
        stateTable.addTableColumn(nameColumn)
        stateTable.addTableColumn(valueColumn)
        stateTable.dataSource = self
        stateTable.delegate = self
        stateTable.rowHeight = 24
        stateTable.usesAlternatingRowBackgroundColors = false
        if #available(macOS 11.0, *) { stateTable.style = .plain }
        stateTable.setAccessibilityLabel("State slots")
        stateTable.setAccessibilityIdentifier("editor.state")
        let stateScroll = NSScrollView()
        stateScroll.documentView = stateTable
        stateScroll.hasVerticalScroller = true
        stateScroll.autohidesScrollers = true
        stateScroll.borderType = .noBorder
        let stateHost = overlayEmptyHost(content: stateScroll, empty: stateEmpty)

        eventsView.isEditable = false
        eventsView.font = (LoomFont.loomMonospaced(ofSize: 11.5, weight: .regular) as NSFont)
        eventsView.textContainerInset = NSSize(width: 10, height: 8)
        eventsView.isVerticallyResizable = true
        eventsView.autoresizingMask = [.width]
        eventsView.textContainer?.widthTracksTextView = true
        let eventsScroll = NSScrollView()
        eventsScroll.documentView = eventsView
        eventsScroll.hasVerticalScroller = true
        eventsScroll.autohidesScrollers = true
        eventsScroll.borderType = .noBorder
        let eventsHost = overlayEmptyHost(content: eventsScroll, empty: eventsEmpty)

        let journalScroll = diagnosticScroll(journalView)
        let journalHost = overlayEmptyHost(content: journalScroll, empty: journalEmpty)

        let profileBar = NSStackView(views: [makeSmallButton("Measure preview", #selector(profileAction)), recordButton,
                                             makeSmallButton("Export JSON…", #selector(exportProfileAction)), NSView()])
        profileBar.orientation = .horizontal
        profileBar.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        let profilePanel = NSStackView(views: [profileBar, diagnosticScroll(profileView)])
        profilePanel.orientation = .vertical
        profilePanel.alignment = .width
        profilePanel.spacing = 0

        let bytecodeBar = NSStackView(views: [makeSmallButton("Export .loomb…", #selector(exportBytecodeAction)), NSView()])
        bytecodeBar.orientation = .horizontal
        bytecodeBar.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        let bytecodePanel = NSStackView(views: [bytecodeBar, diagnosticScroll(bytecodeView)])
        bytecodePanel.orientation = .vertical
        bytecodePanel.alignment = .width
        bytecodePanel.spacing = 0

        tree.onSelect = { [weak self] e in self?.treeSelected(e) }

        inspectorTabs.tabViewType = .noTabsNoBorder
        inspectorTabs.delegate = self

        let items: [(String, NSView)] = [
            ("state", stateHost),
            ("events", eventsHost),
            ("tree", tree.scroll),
            ("journal", journalHost),
            ("profile", profilePanel),
            ("bytecode", bytecodePanel),
            ("tests", testsHost),
            ("diagnostics", diagnosticsHost),
            ("plugin", pluginBottomContainer),
            ("tools", toolPane),
        ]
        for (id, view) in items {
            let tab = NSTabViewItem(identifier: id)
            tab.label = id
            tab.view = view
            inspectorTabs.addTabViewItem(tab)
        }

        for v in [bottomHeaderHost, bottomHeaderSeparator, inspectorTabs] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            bottomPanel.addSubview(v)
        }
        let headerH = bottomHeaderHost.heightAnchor.constraint(equalToConstant: 32)
        headerH.priority = .defaultHigh
        let sepH = bottomHeaderSeparator.heightAnchor.constraint(equalToConstant: 1)
        sepH.priority = .defaultHigh
        NSLayoutConstraint.activate([
            bottomHeaderHost.topAnchor.constraint(equalTo: bottomPanel.topAnchor),
            bottomHeaderHost.leadingAnchor.constraint(equalTo: bottomPanel.leadingAnchor),
            bottomHeaderHost.trailingAnchor.constraint(equalTo: bottomPanel.trailingAnchor),
            headerH,
            bottomHeaderSeparator.topAnchor.constraint(equalTo: bottomHeaderHost.bottomAnchor),
            bottomHeaderSeparator.leadingAnchor.constraint(equalTo: bottomPanel.leadingAnchor),
            bottomHeaderSeparator.trailingAnchor.constraint(equalTo: bottomPanel.trailingAnchor),
            sepH,
            inspectorTabs.topAnchor.constraint(equalTo: bottomHeaderSeparator.bottomAnchor),
            inspectorTabs.leadingAnchor.constraint(equalTo: bottomPanel.leadingAnchor),
            inspectorTabs.trailingAnchor.constraint(equalTo: bottomPanel.trailingAnchor),
            inspectorTabs.bottomAnchor.constraint(equalTo: bottomPanel.bottomAnchor),
        ])
    }

    private func overlayEmptyHost(content: NSView, empty: NSView) -> NSView {
        let host = NSView()
        for v in [content, empty] {
            v.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(v)
        }
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: host.topAnchor),
            content.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            empty.topAnchor.constraint(equalTo: host.topAnchor),
            empty.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            empty.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            empty.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
        return host
    }

    private func applySurfaceColors() {
        let dark = isDark
        let editorBg = EditorDesign.editorBackground(dark: dark)
        stateTable.backgroundColor = editorBg
        eventsView.backgroundColor = editorBg
        journalView.backgroundColor = editorBg
        profileView.backgroundColor = editorBg
        bytecodeView.backgroundColor = editorBg
        tree.outline.backgroundColor = editorBg
        bottomPanel.layer?.backgroundColor = editorBg.cgColor
        codeView.applyEditorAppearance()
    }

    private func updateDebugBarVisibility() {
        let active = LoomDiagnostics.isAvailable && (!debugger.breakpoints.isEmpty || !debuggerStatus.stringValue.isEmpty)
        debugBar.isHidden = !active
        guard let previewColumn = previewColumnView else { return }
        if active {
            if debugBar.superview == nil {
                previewColumn.addSubview(debugBar)
                canvasTopToPreviewSep?.isActive = false
                let topToDebug = canvas.topAnchor.constraint(equalTo: debugBar.bottomAnchor)
                canvasTopToDebugBar = topToDebug
                NSLayoutConstraint.activate([
                    debugBar.topAnchor.constraint(equalTo: previewBarSeparator.bottomAnchor),
                    debugBar.leadingAnchor.constraint(equalTo: previewColumn.leadingAnchor),
                    debugBar.trailingAnchor.constraint(equalTo: previewColumn.trailingAnchor),
                    topToDebug,
                ])
            }
        } else if debugBar.superview != nil {
            canvasTopToDebugBar?.isActive = false
            canvasTopToDebugBar = nil
            debugBar.removeFromSuperview()
            canvasTopToPreviewSep?.isActive = true
        }
    }

    private func placeDividers() {
        guard !didPlaceDividers, let split = mainSplit, let workspace = workspaceSplit else { return }
        layoutSubtreeIfNeeded()
        guard split.bounds.width > 0, workspace.bounds.height > 0 else { return }
        didPlaceDividers = true
        placingDividers = true
        defer { placingDividers = false }
        applyMainSplitPositions()
        if isBottomPanelVisible {
            bottomPanel.isHidden = false
            let height = min(workspace.bounds.height * 0.55, max(120, layoutStore.bottomPanelHeight))
            workspace.setPosition((workspace.bounds.height - height).rounded(), ofDividerAt: 0)
        } else {
            bottomPanel.isHidden = true
            workspace.setPosition(workspace.bounds.height, ofDividerAt: 0)
        }
    }

    func applyMainSplitPositions() {
        guard let split = mainSplit, split.bounds.width > 0 else { return }
        let wasPlacing = placingDividers
        placingDividers = true
        defer { placingDividers = wasPlacing }
        let editorFraction = layoutStore.editorFraction
        if libraryBrowserVisible {
            let browserWidth = min(340, max(260, (split.bounds.width * 0.27).rounded()))
            split.setPosition(browserWidth, ofDividerAt: 0)
            split.setPosition((browserWidth + (split.bounds.width - browserWidth) * editorFraction).rounded(), ofDividerAt: 1)
        } else if split.arrangedSubviews.count >= 2 {
            split.setPosition((split.bounds.width * editorFraction).rounded(), ofDividerAt: 0)
        }
    }

    public func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool {
        subview === bottomPanel
    }

    public func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === workspaceSplit { return max(proposedMinimumPosition, 180) }
        return max(proposedMinimumPosition, 240)
    }

    public func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === workspaceSplit { return min(proposedMaximumPosition, max(180, splitView.bounds.height - 110)) }
        return min(proposedMaximumPosition, max(240, splitView.bounds.width - 240))
    }

    public func splitViewDidResizeSubviews(_ notification: Notification) {
        guard didPlaceDividers, !placingDividers, !isFocusMode, browserActive,
              let split = notification.object as? NSSplitView else { return }
        if split === workspaceSplit, !bottomPanel.isHidden, bottomPanel.frame.height >= 110 {
            layoutStore.bottomPanelHeight = bottomPanel.frame.height
        } else if split === mainSplit, split.bounds.width > 520 {
            let codeIdx = libraryBrowserVisible ? 1 : 0
            let previewIdx = codeIdx + 1
            if split.arrangedSubviews.indices.contains(previewIdx) {
                let pairW = split.arrangedSubviews[codeIdx].frame.width + split.arrangedSubviews[previewIdx].frame.width
                if pairW > 200 {
                    layoutStore.editorFraction = split.arrangedSubviews[codeIdx].frame.width / pairW
                }
            }
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window = window else { toolTimer?.invalidate(); toolTimer = nil; return }
        placeDividers()
        scheduleToolRefresh()
        if tool == .accessibility { DispatchQueue.main.async { [weak self] in self?.refreshDemoTool() } }
        if browserActive { window.makeFirstResponder(codeView) }
        applySurfaceColors()
        if let focusedAppearance, focusedAppearance != isDark { highlight(error: lastError) }
        syncChromeBars()
    }

    @available(macOS 10.14, *)
    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applySurfaceColors()
        if let focusedAppearance, focusedAppearance != isDark { highlight(error: lastError) }
        syncChromeBars()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard rasterScale != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let scale = self.rasterScale else { return }
            self.preview?.setDeveloperRasterScale(scale)
        }
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleShortcut(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    @discardableResult
    public func handleShortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = (event.charactersIgnoringModifiers ?? "").lowercased()
        if flags == .command && key == "p" {
            if let onOpenQuickOpen { onOpenQuickOpen() } else { openCommandPalette() }
            return true
        }
        if flags == [.command, .shift] && key == "p" {
            openCommandPalette()
            return true
        }
        if flags == .command && key == "b" {
            onToggleSidebar?()
            return onToggleSidebar != nil
        }
        if flags == .command && key == "j" {
            toggleBottomPanel()
            return true
        }
        if flags == .command && key == "r" {
            runTests()
            return true
        }
        if flags == .command && key == "k" {
            toggleOrOpenAssistant()
            return true
        }
        if flags == [.command, .shift] && key == "f" {
            toggleFocusMode()
            return true
        }
        if flags == [.command, .shift] && key == "l" {
            toggleLibraryBrowser()
            return true
        }
        if flags == .command && key == "/" {
            codeView.toggleComment()
            return true
        }
        if flags == .command && key == "s" {
            save()
            return true
        }
        if flags == .control && key == "i" {
            format()
            return true
        }
        if flags == .command && (key == "=" || key == "+") {
            setPreviewZoom(canvas.zoom + 0.25)
            return true
        }
        if flags == .command && key == "-" {
            setPreviewZoom(canvas.zoom - 0.25)
            return true
        }
        if flags == .command && key == "0" {
            setPreviewZoom(1.0)
            return true
        }
        if flags == .command && key == "w", let onCloseTab {
            onCloseTab()
            return true
        }
        return false
    }

    public func setSidebarState(visible: Bool, available: Bool) {
        sidebarVisible = visible
        sidebarAvailable = available
        syncChromeBars()
    }

    public func setBottomPanelVisible(_ visible: Bool, animated: Bool = false) {
        setBottomPanelVisible(visible, animated: animated, savePreference: !isFocusMode)
    }

    private func setBottomPanelVisible(_ visible: Bool, animated: Bool, savePreference: Bool) {
        guard isBottomPanelVisible != visible || bottomPanel.isHidden == visible else { return }
        isBottomPanelVisible = visible
        if savePreference { layoutStore.bottomPanelCollapsed = !visible }
        guard let workspace = workspaceSplit else {
            bottomPanel.isHidden = !visible
            syncChromeBars()
            return
        }
        let target: CGFloat
        if visible {
            bottomPanel.isHidden = false
            let h = min(max(120, layoutStore.bottomPanelHeight), max(120, workspace.bounds.height * 0.55))
            target = (workspace.bounds.height - h).rounded()
        } else {
            target = workspace.bounds.height
        }
        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && (window?.isVisible == true) && (window?.canBecomeKey == true)
        placingDividers = true
        if shouldAnimate {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.16
                workspace.setPosition(target, ofDividerAt: 0)
            }, completionHandler: { [weak self] in
                guard let self else { return }
                self.bottomPanel.isHidden = !self.isBottomPanelVisible
                self.placingDividers = false
            })
        } else {
            workspace.setPosition(target, ofDividerAt: 0)
            bottomPanel.isHidden = !visible
            placingDividers = false
        }
        syncChromeBars()
    }

    public func toggleBottomPanel() {
        setBottomPanelVisible(!isBottomPanelVisible, animated: true)
    }

    public func selectBottomTab(_ id: String, revealPanel: Bool = true) {
        selectedBottomTab = id
        if id != "tools" && id != "plugin" {
            layoutStore.selectedBottomTab = id
        }
        if id == "state", inspectorTabs.selectedTabViewItem?.identifier as? String == id {
            reloadStateIfChanged(force: true)
        } else {
            inspectorTabs.selectTabViewItem(withIdentifier: id)
        }
        tree.setVisible(id == "tree")
        switch id {
        case "state":
            stateEmpty.isHidden = !slots.isEmpty
        case "events":
            eventsEmpty.isHidden = !eventsView.string.isEmpty
        case "journal":
            renderJournal()
        case "bytecode":
            refreshBytecodeView()
        case "diagnostics":
            refreshDiagnosticsView()
        case "tests":
            refreshTestsView()
        case "plugin":
            break
        default:
            break
        }
        if revealPanel && !isBottomPanelVisible {
            setBottomPanelVisible(true, animated: false)
        }
        syncChromeBars()
    }

    public func setMinimapVisible(_ on: Bool) {
        guard isMinimapVisible != on else { return }
        isMinimapVisible = on
        layoutStore.minimapVisible = on
        minimap.isHidden = !on
        minimapWidthConstraint?.constant = on ? CodeMinimapView.defaultWidth : 0
        if on { minimap.scheduleRender(immediate: true) }
        syncChromeBars()
    }

    public func setFocusMode(_ on: Bool) {
        guard isFocusMode != on else { return }
        isFocusMode = on
        if on {
            focusSnapshot = (bottom: isBottomPanelVisible, library: libraryBrowserVisible)
            setBottomPanelVisible(false, animated: false)
            if libraryBrowserVisible { setLibraryBrowserVisible(false) }
        } else if let snap = focusSnapshot {
            focusSnapshot = nil
            setBottomPanelVisible(snap.bottom, animated: false, savePreference: false)
            if snap.library { setLibraryBrowserVisible(true) }
        }
        onFocusModeChange?(on)
        syncChromeBars()
    }

    public func toggleFocusMode() {
        setFocusMode(!isFocusMode)
    }

    public func invokeAssistant(target: AssistantDropTarget? = nil) {
        let resolved = target ?? assistantDefaultContextTarget()
        if let resolved, let onInvokeAssistant {
            onInvokeAssistant(self, resolved)
            return
        }
        if let resolved, let openWithContext = LoomEditorView.openAssistantWithContext {
            openWithContext(self, resolved)
            return
        }
        LoomEditorView.openAssistant?(self)
    }

    public func toggleOrOpenAssistant() {
        invokeAssistant(target: nil)
    }

    public var previewPreset: LoomPreviewDevicePreset { canvas.preset }
    public var previewZoom: CGFloat { canvas.zoom }

    public func selectPreviewPreset(_ preset: LoomPreviewDevicePreset) {
        canvas.preset = preset
        if case .fit = preset { canvas.previewWidth = nil }
        else if preset.frameStyle == .sheet, let w = preset.size?.width { canvas.previewWidth = w }
        layoutStore.previewPreset = preset
        syncChromeBars()
    }

    public func setPreviewZoom(_ zoom: CGFloat) {
        let clamped = (min(2.0, max(0.5, zoom)) * 20).rounded() / 20
        canvas.zoom = clamped
        layoutStore.previewZoom = clamped
        syncChromeBars()
    }

    public func refreshToolbar() {
        syncChromeBars()
    }

    public var isCommandPaletteVisible: Bool { commandPalette.isVisible }

    public var commandPaletteEntries: [EditorPaletteEntry] {
        var entries: [EditorPaletteEntry] = [
            EditorPaletteEntry(id: "toggle.sidebar", title: "Toggle Sidebar", subtitle: "Show or hide the pages & projects sidebar", icon: "sidebar.left", shortcut: "⌘B", keywords: "explorer navigation"),
            EditorPaletteEntry(id: "toggle.panel", title: "Toggle Bottom Panel", subtitle: "Show or hide tools, diagnostics, and tests", icon: "rectangle.bottomthird.inset.filled", shortcut: "⌘J", keywords: "tools drawer console"),
            EditorPaletteEntry(id: "toggle.focus", title: isFocusMode ? "Exit Focus Mode" : "Enter Focus Mode", subtitle: "Hide surrounding chrome for distraction-free editing", icon: "arrow.up.left.and.arrow.down.right", shortcut: "⌘⇧F", keywords: "zen fullscreen"),
            EditorPaletteEntry(id: "toggle.minimap", title: isMinimapVisible ? "Hide Minimap" : "Show Minimap", subtitle: "Toggle code overview strip on the right edge", icon: "map", shortcut: "", keywords: "overview map"),
            EditorPaletteEntry(id: "toggle.library", title: "Toggle Library Browser", subtitle: "Search libraries, prelude components, views and modifiers", icon: "books.vertical", shortcut: "⌘⇧L", keywords: "docs api reference"),
            EditorPaletteEntry(id: "toggle.assistant", title: "Ask AI Assistant", subtitle: "Open the floating AI assistant with this document's Loom context", icon: "sparkles", shortcut: "⌘K", keywords: "ai chat bubble copilot"),
            EditorPaletteEntry(id: "toggle.inspect", title: inspecting ? "Disable Element Inspector" : "Pick Element in Preview", subtitle: "Hover to outline elements and click to jump to code", icon: "viewfinder", shortcut: "⌥-click", keywords: "inspector outline"),
            EditorPaletteEntry(id: "action.run", title: "Run Preview / Extension Point", subtitle: "Run the active preview or plugin stage", icon: "play.fill", shortcut: "", keywords: "launch stage"),
            EditorPaletteEntry(id: "action.test", title: "Run Tests", subtitle: "Execute tests and assertions for this document", icon: "checkmark.diamond", shortcut: "⌘R", keywords: "verify check"),
            EditorPaletteEntry(id: "action.build", title: "Build & Validate", subtitle: "Compile and run contract/manifest validation", icon: "hammer", shortcut: "", keywords: "compile package"),
            EditorPaletteEntry(id: "action.export", title: "Export", subtitle: "Export .loomplugin archive or compiled .loomb bytecode", icon: "square.and.arrow.up", shortcut: "", keywords: "archive save"),
            EditorPaletteEntry(id: "action.format", title: "Format Document", subtitle: "Re-indent Loom source code", icon: "text.alignleft", shortcut: "⌃I", keywords: "indent prettier"),
            EditorPaletteEntry(id: "action.comment", title: "Toggle Line Comment", subtitle: "Comment or uncomment selected lines", icon: "text.quote", shortcut: "⌘/", keywords: "comment"),
            EditorPaletteEntry(id: "preview.reset", title: "Reset Preview State", subtitle: "Restore initial state slots", icon: "arrow.counterclockwise", shortcut: "", keywords: "state defaults"),
            EditorPaletteEntry(id: "preview.rtl", title: rtl ? "Switch Preview to LTR" : "Switch Preview to RTL", subtitle: "Toggle right-to-left layout direction", icon: "text.alignright", shortcut: "", keywords: "direction arabic"),
            EditorPaletteEntry(id: "preview.zoom.in", title: "Preview: Zoom In", subtitle: "Increase preview zoom scale", icon: "plus.magnifyingglass", shortcut: "⌘+", keywords: "magnify"),
            EditorPaletteEntry(id: "preview.zoom.out", title: "Preview: Zoom Out", subtitle: "Decrease preview zoom scale", icon: "minus.magnifyingglass", shortcut: "⌘-", keywords: "shrink"),
            EditorPaletteEntry(id: "preview.zoom.reset", title: "Preview: Actual Size (100%)", subtitle: "Reset preview zoom to 100%", icon: "1.magnifyingglass", shortcut: "⌘0", keywords: "fit zoom"),
        ]
        if assistantOverlay.pluginPanel != nil {
            entries.append(EditorPaletteEntry(id: "tab.plugin", title: "Show Panel: Plugin", subtitle: "Open Plugin manifest, permissions, files and packaging controls", icon: "puzzlepiece.extension", shortcut: "", keywords: "manifest permissions export"))
        }
        for preset in LoomPreviewDevicePreset.allCases {
            entries.append(EditorPaletteEntry(id: "preset.\(preset.rawValue)", title: "Viewport: \(preset.title)", subtitle: "Switch preview device frame or width preset", icon: preset.symbolName, shortcut: "", keywords: "device frame size"))
        }
        for (idx, t) in config.themes.enumerated() {
            entries.append(EditorPaletteEntry(id: "theme.\(idx)", title: "Preview Theme: \(t.name)", subtitle: "Switch preview appearance palette", icon: t.name.lowercased().contains("night") || t.name.lowercased().contains("dark") ? "moon" : "sun.max", shortcut: "", keywords: "appearance color"))
        }
        for (id, label, icon) in [("state", "State", "slider.horizontal.3"), ("events", "Events", "bolt"), ("tree", "Element Tree", "list.bullet.indent"), ("journal", "Journal", "text.alignleft"), ("profile", "Profile", "gauge.medium"), ("bytecode", "Bytecode", "cpu"), ("tests", "Tests", "checkmark.diamond"), ("diagnostics", "Diagnostics", "exclamationmark.triangle")] {
            entries.append(EditorPaletteEntry(id: "tab.\(id)", title: "Show Panel: \(label)", subtitle: "Open the \(label) tool pane", icon: icon, shortcut: "", keywords: "tool pane"))
        }
        return entries
    }

    public func openCommandPalette() {
        guard let window else { return }
        commandPalette.show(placeholder: "Type a command…", emptyTitle: "No matching commands", entries: commandPaletteEntries, parent: window) { [weak self] entry in
            _ = self?.runCommand(entry.id)
        }
    }

    public func filterCommandPalette(_ query: String) {
        commandPalette.setQuery(query)
    }

    @discardableResult
    public func confirmCommandPalette() -> String? {
        commandPalette.confirmSelection()?.id
    }

    @discardableResult
    public func runCommand(_ id: String) -> Bool {
        switch id {
        case "toggle.sidebar": onToggleSidebar?(); return true
        case "toggle.panel": toggleBottomPanel(); return true
        case "toggle.focus": toggleFocusMode(); return true
        case "toggle.minimap": setMinimapVisible(!isMinimapVisible); return true
        case "toggle.library": toggleLibraryBrowser(); return true
        case "toggle.assistant": toggleOrOpenAssistant(); return true
        case "toggle.inspect": setInspecting(!inspecting); return true
        case "action.run": handleToolbarAction("run"); return true
        case "action.test": runTests(); return true
        case "action.build": handleToolbarAction("build"); return true
        case "action.export": handleToolbarAction("export"); return true
        case "action.format": format(); return true
        case "action.comment": codeView.toggleComment(); return true
        case "preview.reset": resetState(); return true
        case "preview.rtl": toggleDemoDirection(); return true
        case "preview.zoom.in": setPreviewZoom(canvas.zoom + 0.25); return true
        case "preview.zoom.out": setPreviewZoom(canvas.zoom - 0.25); return true
        case "preview.zoom.reset": setPreviewZoom(1.0); return true
        default:
            if id.hasPrefix("preset."), let preset = LoomPreviewDevicePreset(rawValue: String(id.dropFirst(7))) {
                selectPreviewPreset(preset)
                return true
            }
            if id.hasPrefix("theme."), let idx = Int(id.dropFirst(6)), config.themes.indices.contains(idx) {
                selectTheme(idx)
                return true
            }
            if id.hasPrefix("tab.") {
                selectBottomTab(String(id.dropFirst(4)))
                return true
            }
            return false
        }
    }

    private func handleToolbarAction(_ action: String) {
        switch action {
        case "sidebar": onToggleSidebar?()
        case "run":
            if let run = toolbarActions?.run { run() }
            else {
                resetState()
                builtInToolbarState.run = .passed
                syncChromeBars()
            }
        case "test": runTests()
        case "build":
            if let build = toolbarActions?.build {
                cancelToolbarChecks(except: .test)
                build()
            } else {
                builtInToolbarState.build = .running
                syncChromeBars()
                compile(immediately: true, check: .build)
            }
        case "export":
            if let exportAction = toolbarActions?.export { exportAction() }
            else if let bytes = compilation?.bytes { export(bytes, name: "preview.loomb") }
        case "install":
            if let install = toolbarActions?.install { install() }
            else if config.save != nil { save() }
        case "plugin":
            togglePluginPanel()
        case "live":
            liveReloadEnabled.toggle()
            if liveReloadEnabled { save() }
            syncChromeBars()
        case "revert": revertAction()
        case "format": format()
        case "minimap": setMinimapVisible(!isMinimapVisible)
        case "library": toggleLibraryBrowser()
        case "assistant": toggleOrOpenAssistant()
        case "panel": toggleBottomPanel()
        case "focus": toggleFocusMode()
        case "palette": openCommandPalette()
        default: break
        }
    }

    private func handlePreviewBarAction(_ action: String) {
        switch action {
        case "inspect": setInspecting(!inspecting)
        case "presetMenu": showPresetMenu()
        case "zoomOut": setPreviewZoom(canvas.zoom - 0.25)
        case "zoomReset": setPreviewZoom(1.0)
        case "zoomIn": setPreviewZoom(canvas.zoom + 0.25)
        case "scenarioMenu": showScenarioMenu()
        case "rtl": toggleDemoDirection()
        case "scale":
            let next: CGFloat?
            switch rasterScale {
            case nil: next = 1
            case 1: next = 2
            case 2: next = 3
            default: next = nil
            }
            setDemoRasterScale(next)
        case "locale":
            setDemoLocale((localeIndex + 1) % locales.count)
        case "optionsMenu":
            showPreviewOptionsMenu()
        case "reset":
            resetState()
        default:
            break
        }
    }

    private func showPresetMenu() {
        let menu = NSMenu()
        for preset in LoomPreviewDevicePreset.allCases {
            let suffix: String
            if let s = preset.size {
                suffix = s.height > 0 ? "  (\(Int(s.width))×\(Int(s.height)))" : "  (\(Int(s.width)) pt)"
            } else {
                suffix = ""
            }
            let item = NSMenuItem(title: preset.title + suffix, action: #selector(pickPresetItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.rawValue
            item.state = canvas.preset == preset ? .on : .off
            menu.addItem(item)
            if preset == .wide640 { menu.addItem(.separator()) }
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func pickPresetItem(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let preset = LoomPreviewDevicePreset(rawValue: raw) else { return }
        selectPreviewPreset(preset)
    }

    private func showScenarioMenu() {
        let menu = NSMenu()
        let live = NSMenuItem(title: "Live state", action: #selector(pickScenarioItem(_:)), keyEquivalent: "")
        live.target = self
        live.state = selectedScenarioName == "Live state" ? .on : .off
        menu.addItem(live)
        for name in config.scenarioFile?.names ?? [] {
            let item = NSMenuItem(title: name, action: #selector(pickScenarioItem(_:)), keyEquivalent: "")
            item.target = self
            item.state = selectedScenarioName == name ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func pickScenarioItem(_ sender: NSMenuItem) {
        selectScenario(sender.title)
    }

    private func showPreviewOptionsMenu() {
        let menu = NSMenu()
        let boundsItem = NSMenuItem(title: "Show Bounds Overlay", action: #selector(toggleBoundsMenu), keyEquivalent: "")
        boundsItem.target = self
        boundsItem.state = boundsOverlay ? .on : .off
        menu.addItem(boundsItem)

        let perfItem = NSMenuItem(title: "Show Performance HUD", action: #selector(togglePerfMenu), keyEquivalent: "")
        perfItem.target = self
        perfItem.state = performanceOverlay ? .on : .off
        menu.addItem(perfItem)

        let keysItem = NSMenuItem(title: "Show Localization Keys", action: #selector(toggleKeysMenu), keyEquivalent: "")
        keysItem.target = self
        keysItem.state = localizationOverlay ? .on : .off
        menu.addItem(keysItem)

        if LoomDiagnostics.isAvailable, let handlers = preview?.runtime.document.handlers, !handlers.isEmpty {
            menu.addItem(.separator())
            let none = NSMenuItem(title: "No Breakpoint", action: #selector(pickBreakpointItem(_:)), keyEquivalent: "")
            none.target = self
            none.state = debugger.breakpoints.isEmpty ? .on : .off
            menu.addItem(none)
            for handler in handlers {
                let bp = NSMenuItem(title: "Break on \(handler.name)", action: #selector(pickBreakpointItem(_:)), keyEquivalent: "")
                bp.target = self
                bp.representedObject = handler.name
                bp.state = debugger.breakpoints.contains(handler.action) ? .on : .off
                menu.addItem(bp)
            }
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func toggleBoundsMenu() { setDemoBoundsOverlay(!boundsOverlay) }
    @objc private func togglePerfMenu() { setDemoPerformanceOverlay(!performanceOverlay) }
    @objc private func toggleKeysMenu() { setDemoLocalizationKeys(!localizationOverlay) }

    @objc private func pickBreakpointItem(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String,
           let handler = preview?.runtime.document.handlers.first(where: { $0.name == name }) {
            debugger.breakpoints = [handler.action]
            breakpointPopup.selectItem(withTitle: "Break on \(name)")
        } else {
            debugger.breakpoints = []
            breakpointPopup.selectItem(at: 0)
        }
        updateDebugBarVisibility()
        syncChromeBars()
    }

    private func showMoreToolsMenu() {
        let menu = NSMenu()
        let extras: [LoomDemoTool] = [.properties, .presentation, .accessibility, .store, .sources, .tasks, .snapshots, .replay, .agent]
        for t in extras {
            let item = NSMenuItem(title: t.title, action: #selector(pickExtraTool(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = t.rawValue
            item.state = (tool == t && selectedBottomTab == "tools") ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func pickExtraTool(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let selected = LoomDemoTool(rawValue: raw) else { return }
        showTool(selected)
    }

    public func runTests() {
        if let customTest = toolbarActions?.test {
            cancelToolbarChecks(except: .build)
            customTest()
            return
        }
        setBottomPanelVisible(true)
        selectBottomTab("tests")
        builtInToolbarState.test = .running
        builtInToolbarState.testSummary = ""
        updateTestResults([], summary: "", running: true)

        var results: [LoomEditorTestResult] = []
        if config.compilesSource, let sourceID = config.sourceID {
            let url = URL(fileURLWithPath: sourceID)
            let sibling = url.deletingPathExtension().appendingPathExtension("test.loom")
            if FileManager.default.fileExists(atPath: sibling.path) {
                do {
                    let report = try LoomDeveloperTools(trust: config.trust).test(sibling, screenSource: source)
                    for item in report.tests {
                        let loc = item.line > 0 ? "\(sibling.lastPathComponent):\(item.line)" : sibling.lastPathComponent
                        results.append(LoomEditorTestResult(name: item.name, passed: item.passed, location: loc, error: item.error ?? ""))
                    }
                } catch {
                    results.append(LoomEditorTestResult(name: sibling.lastPathComponent, passed: false, location: sibling.lastPathComponent, error: "\(error)"))
                }
            }
        }
        if results.isEmpty {
            compile(immediately: true, check: .test)
        } else {
            finishTests(results)
        }
    }

    enum ToolbarCheck { case test, build }

    private func finishCheck(_ check: ToolbarCheck, contractError: String? = nil) {
        if check == .build {
            guard builtInToolbarState.build == .running else { return }
            builtInToolbarState.build = lastCompileFailed ? .failed : .passed
            syncChromeBars()
            return
        }
        guard builtInToolbarState.test == .running else { return }
        let compiles = config.compilesSource && !lastCompileFailed && compilation != nil
        let unavailable = config.compilesSource ? statusLineText : "Preview compilation is disabled for this file"
        let failure = lastCompileFailed ? diagnostics.first?.message ?? statusLineText : unavailable
        var results = [LoomEditorTestResult(name: "Compiles cleanly", passed: compiles, location: fileDisplayName, error: compiles ? "" : failure)]
        if compiles {
            results.append(LoomEditorTestResult(name: "Passes contract validation", passed: contractError == nil, location: fileDisplayName, error: contractError ?? ""))
            let rendered = (preview?.metrics.elements ?? 0) > 0
            results.append(LoomEditorTestResult(name: "Renders element tree", passed: rendered, location: fileDisplayName, error: rendered ? "" : "Preview rendered zero elements"))
        }
        finishTests(results)
    }

    private func finishTests(_ results: [LoomEditorTestResult]) {
        let passed = results.filter(\.passed).count
        builtInToolbarState.test = passed == results.count ? .passed : .failed
        builtInToolbarState.testSummary = "\(passed)/\(results.count)"
        updateTestResults(results, summary: "\(passed)/\(results.count) passed")
    }

    public func updateTestResults(_ results: [LoomEditorTestResult], summary: String, running: Bool = false) {
        testResults = results
        testSummaryText = summary
        testsRunning = running
        refreshTestsView()
        syncChromeBars()
    }

    public func setTestCaptures(day: String?, night: String?, images: LoomImageSource? = nil) {
        if let images {
            testsHost.loomView.images = images
        }
        testDayCapturePath = day ?? ""
        testNightCapturePath = night ?? ""
        refreshTestsView()
    }

    private func refreshTestsView() {
        testsHost.set("running", .bool(testsRunning))
        testsHost.set("summary", .string(testSummaryText))
        testsHost.set("hasFailures", .bool(testResults.contains { !$0.passed }))
        testsHost.set("showCapture", .bool(onCaptureDayNight != nil))
        testsHost.set("dayCapture", .string(testDayCapturePath))
        testsHost.set("nightCapture", .string(testNightCapturePath))
        let rows: [Value] = testResults.enumerated().map { index, item in
            .record(LoomRecord([
                "index": .int(index),
                "name": .string(item.name),
                "passed": .bool(item.passed),
                "location": .string(item.location),
                "error": .string(item.error),
            ]))
        }
        testsHost.set("items", .list(rows))
        testsHost.flush()
    }

    private var currentDiagnosticQuickFixes: [Bool]? {
        guard let diagnosticQuickFixes, !diagnosticQuickFixes.isEmpty, let diagnosticSource,
              diagnosticSource.utf8.elementsEqual(source.utf8) else { return nil }
        return diagnosticQuickFixes
    }

    func refreshDiagnosticsView(quickFixAvailability: [Bool]? = nil) {
        if let quickFixAvailability { diagnosticQuickFixes = quickFixAvailability }
        let fixes = quickFixAvailability ?? currentDiagnosticQuickFixes
        let isError = lastCompileFailed
        let rows: [Value] = diagnostics.enumerated().map { index, failure in
            let loc = failure.line > 0 ? "\(failure.line):\(failure.column)" : ""
            return .record(LoomRecord([
                "index": .int(index),
                "location": .string(loc),
                "message": .string(failure.message),
                "isError": .bool(isError),
                "hasQuickFix": .bool(fixes?[index] ?? (!failure.transient && quickFix(for: failure) != nil)),
            ]))
        }
        diagnosticsHost.set("items", .list(rows))
        diagnosticsHost.flush()
    }

    func disassemblyText() -> String? {
        guard let compilation else { return nil }
        if let cachedDisassembly { return cachedDisassembly }
        let text = DemoArtifacts.disassembly(compilation.document, bytes: compilation.bytes)
        cachedDisassembly = text
        return text
    }

    func refreshBytecodeView() {
        let text = disassemblyText() ?? "Compile a Loom document to inspect its bytecode."
        if bytecodeView.string.utf8.elementsEqual(text.utf8) {
            bytecodeView.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
        } else {
            bytecodeView.string = text
        }
    }

    var fileDisplayName: String {
        if let id = config.sourceID, !id.isEmpty {
            return URL(fileURLWithPath: id).lastPathComponent
        }
        return config.title
    }

    func syncChromeBars() {
        let state: LoomEditorToolbarState
        if let provided = toolbarActions?.state?() {
            state = provided
        } else {
            var s = builtInToolbarState
            if config.save != nil {
                s.install = dirty ? .idle : .passed
                s.installTitle = "Apply"
            } else if toolbarActions?.install == nil {
                s.install = .disabled
            }
            state = s
        }

        let unifiedWindow = window?.styleMask.contains(.fullSizeContentView) ?? false
        let needsTrafficLightInset = unifiedWindow && (!sidebarAvailable || !sidebarVisible || isFocusMode)
        toolbarHost.set("leadingInset", .int(needsTrafficLightInset ? Int(LoomEditorWindowStyle.trafficLightInset) : 12))
        toolbarHost.set("showSidebarToggle", .bool(sidebarAvailable && (!sidebarVisible || isFocusMode)))
        toolbarHost.set("sidebarOpen", .bool(sidebarVisible && !isFocusMode))
        toolbarHost.set("title", .string(config.title))
        toolbarHost.set("dirty", .bool(dirty))
        toolbarHost.set("trust", .string(config.trust.name))
        state.apply(to: toolbarHost.set)
        let hasPlugin = assistantOverlay.pluginPanel != nil
        toolbarHost.set("hasPluginPanel", .bool(hasPlugin))
        toolbarHost.set("pluginPanelActive", .bool(hasPlugin && isBottomPanelVisible && selectedBottomTab == "plugin"))
        toolbarHost.set("showRevert", .bool(config.revertSource != nil))
        toolbarHost.set("showLive", .bool(config.save != nil))
        toolbarHost.set("liveOn", .bool(liveReloadEnabled))
        toolbarHost.set("minimapOn", .bool(isMinimapVisible))
        toolbarHost.set("libraryOn", .bool(libraryBrowserVisible))
        toolbarHost.set("showAssistant", .bool(onInvokeAssistant != nil || LoomEditorView.openAssistantWithContext != nil || LoomEditorView.openAssistant != nil))
        toolbarHost.set("assistantTip", .string(LoomHostProfile.current.tooling.assistantTooltip))
        toolbarHost.set("assistantOn", .bool(isAssistantBubbleActive))
        toolbarHost.set("panelOpen", .bool(isBottomPanelVisible))
        toolbarHost.set("focusOn", .bool(isFocusMode))
        toolbarHost.flush()

        previewBarHost.set("inspecting", .bool(inspecting))
        previewBarHost.set("presetTitle", .string(canvas.preset.shortTitle))
        previewBarHost.set("presetIcon", .string(canvas.preset.symbolName))
        previewBarHost.set("zoomLabel", .string("\(Int(round(canvas.zoom * 100)))%"))
        previewBarHost.set("themes", .list(config.themes.map { .string($0.name) }))
        previewBarHost.set("selectedTheme", .int(selectedThemeIndex))
        previewBarHost.set("rtl", .bool(rtl))
        previewBarHost.set("scaleLabel", .string(rasterScale.map { "\(Int($0))×" } ?? "Auto"))
        previewBarHost.set("localeLabel", .string(localeShortLabels.indices.contains(localeIndex) ? localeShortLabels[localeIndex] : "Sys"))
        previewBarHost.set("boundsOn", .bool(boundsOverlay))
        previewBarHost.set("perfOn", .bool(performanceOverlay))
        previewBarHost.set("keysOn", .bool(localizationOverlay))
        previewBarHost.set("hasScenarios", .bool(config.scenarioFile != nil))
        previewBarHost.set("scenarioTitle", .string(selectedScenarioName))
        previewBarHost.set("hasBreakpoints", .bool(LoomDiagnostics.isAvailable))
        previewBarHost.set("breakpointLabel", .string(debugger.breakpoints.isEmpty ? "" : "BP"))
        previewBarHost.flush()

        let errorCount = lastCompileFailed ? max(1, diagnostics.count) : 0
        let warningCount = lastCompileFailed ? 0 : diagnostics.count
        let (ln, col) = codeView.lineIndex.lineAndColumn(forOffset: codeView.selectedRange().location)
        statusBarHost.set("errorCount", .int(errorCount))
        statusBarHost.set("warningCount", .int(warningCount))
        statusBarHost.set("statusSummary", .string(config.compilesSource ? (dirty && config.save != nil ? "Edited · ⌘S applies" : "Ready") : statusLineText))
        statusBarHost.set("compileMs", .string(lastCompileMs))
        statusBarHost.set("renderMs", .string(lastRenderMs))
        statusBarHost.set("nodeCount", .int(lastNodeCount))
        statusBarHost.set("layerCount", .int(lastLayerCount))
        statusBarHost.set("byteSize", .string(lastByteSize))
        statusBarHost.set("signature", .string(lastSignatureText))
        statusBarHost.set("cursorPos", .string("Ln \(ln), Col \(col)"))
        statusBarHost.set("fileName", .string(fileDisplayName))
        statusBarHost.set("trust", .string(config.trust.name))
        statusBarHost.set("isPlain", .bool(!config.compilesSource))
        statusBarHost.flush()

        let extraTitle: String
        if selectedBottomTab == "tools", let t = tool {
            extraTitle = t.title
        } else {
            extraTitle = ""
        }
        let testBadge: String
        if !testResults.isEmpty {
            testBadge = testResults.allSatisfy(\.passed) ? "PASS" : "FAIL"
        } else {
            testBadge = ""
        }
        bottomHeaderHost.set("selected", .string(selectedBottomTab))
        bottomHeaderHost.set("errorCount", .int(errorCount))
        bottomHeaderHost.set("warningCount", .int(warningCount))
        bottomHeaderHost.set("eventCount", .int(eventCount))
        bottomHeaderHost.set("testStatus", .string(testBadge))
        bottomHeaderHost.set("hasPluginPanel", .bool(hasPlugin))
        bottomHeaderHost.set("extraToolTitle", .string(extraTitle))
        bottomHeaderHost.set("showMoreTools", .bool(config.demoTools != nil))
        bottomHeaderHost.flush()
    }

    public func textDidChange(_ notification: Notification) {
        pendingLive?.cancel()
        dirty = true
        onSourceChange?(codeView.string)
        highlightEdit()
        ruler.needsDisplay = true
        codeView.updateBracketMatch()
        if isMinimapVisible { minimap.scheduleRender() }
        compile(immediately: false)
        notifyEditorObservers(.source)
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        ruler.needsDisplay = true
        codeView.updateBracketMatch()
        let caret = codeView.selectedRange().location
        let (ln, col) = codeView.lineIndex.lineAndColumn(forOffset: caret)
        statusBarHost.set("cursorPos", .string("Ln \(ln), Col \(col)"))
        let selection = nodes(at: caret)
        let sameNodes = selection == caretNodes
        caretNodes = selection
        refreshOutlines(reusingCaretElements: sameNodes)
        codeView.hideCompletionIfCaretLeft()
        let isLargeFile = (codeView.string as NSString).length > 16_000
        pendingSignature?.cancel()
        if isLargeFile {
            statusBarHost.flush()
            let work = DispatchWorkItem { [weak self] in self?.refreshSelectionSignature(at: caret) }
            pendingSignature = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: work)
        } else {
            refreshSelectionSignature(at: caret)
        }
    }

    private func refreshSelectionSignature(at caret: Int) {
        pendingSignature = nil
        let source = codeView.string
        let help = LoomCompletion.signatureHelp(source, cursor: caret, data: config.completion)
        lastSignatureText = help?.signature ?? LoomCompletion.signature(source, cursor: caret, data: config.completion) ?? ""
        statusBarHost.set("signature", .string(lastSignatureText))
        statusBarHost.flush()
        if !codeView.popup.isVisible {
            let popupHelp = config.compilesSource ? help : nil
            codeView.refreshSignatureHelp { _, _ in popupHelp }
        }
    }

    @objc private func codeScrolled() {
        codeView.hidePopovers()
        ruler.needsDisplay = true
        minimap.syncViewport()
    }

    private var isDark: Bool { effectiveAppearance.loomIsDark }

    private func scheduleInitialHighlight() {
        let text = source
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let tokens = LoomSyntax.tokens(text)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.focusedAppearance == nil, self.source == text else { return }
                self.highlight(error: self.lastError, tokens: tokens)
            }
        }
    }

    func highlight(error: NSRange? = nil, tokens: [LoomToken]? = nil) {
        pendingHighlight?.cancel()
        highlightRevision += 1
        let revision = highlightRevision
        let text = codeView.string
        let ns = text as NSString
        focusedAppearance = isDark
        highlightedSource = text
        multilineHighlightRanges = nil
        codeView.rebuildLineIndex()
        if tokens == nil && ns.length > 16_000 {
            let visible = visibleHighlightRange(in: ns)
            applyHighlight(ns.substring(with: visible), range: visible)
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.highlightRevision == revision, self.codeView.string == text else { return }
                self.applyFullHighlight(text)
            }
            pendingHighlight = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: work)
        } else {
            applyFullHighlight(text, tokens: tokens)
        }
        if isMinimapVisible { minimap.scheduleRender() }
    }

    private func applyFullHighlight(_ text: String, tokens: [LoomToken]? = nil) {
        let source = text as NSString
        let tokens = config.highlightsSyntax ? (tokens ?? LoomSyntax.tokens(text)) : []
        canReuseMultilineStyle = true
        multilineHighlightRanges = tokens.compactMap { token in
            guard token.kind == .comment || token.kind == .string || token.kind == .interpolation else { return nil }
            let firstLine = source.lineRange(for: NSRange(location: token.range.location, length: 0))
            return NSMaxRange(token.range) > NSMaxRange(firstLine) ? token.range : nil
        }
        applyHighlight(text, range: NSRange(location: 0, length: source.length), tokens: tokens)
        codeView.updateBracketMatch()
    }

    private func visibleHighlightRange(in ns: NSString) -> NSRange {
        guard let lm = codeView.layoutManager, let tc = codeView.textContainer, ns.length > 0 else {
            return NSRange(location: 0, length: min(ns.length, 10_000))
        }
        let glyphs = lm.glyphRange(forBoundingRect: codeView.visibleRect, in: tc)
        let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let start = max(0, chars.location - 4000)
        let end = min(ns.length, NSMaxRange(chars) + 6000)
        return ns.lineRange(for: NSRange(location: start, length: max(0, end - start)))
    }

    public func undoManager(for view: NSTextView) -> UndoManager? { codeUndoManager }

    public func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        editedRange = affectedCharRange
        pendingReplacementText = replacementString
        return true
    }

    private func highlightEdit() {
        let old = highlightedSource as NSString
        let text = codeView.string as NSString
        let edit = editedRange
        let replacement = pendingReplacementText ?? ""
        editedRange = nil
        pendingReplacementText = nil
        lastError = nil
        codeView.diagnosticMarks = []
        ruler.errorLine = nil
        ruler.diagnosticLines = [:]

        guard let edit, let multilineHighlightRanges, NSMaxRange(edit) <= old.length, edit.location <= text.length,
              edit.length + text.length >= old.length else {
            highlight()
            return
        }

        let oldLine = old.lineRange(for: edit)
        let newLine = text.lineRange(for: NSRange(location: edit.location, length: edit.length + text.length - old.length))
        let before = old.substring(with: oldLine)
        let after = text.substring(with: newLine)

        let touchesBlockDelimiter = before.contains("/*") || before.contains("*/") || before.contains("\"\"\"")
            || after.contains("/*") || after.contains("*/") || after.contains("\"\"\"")
        if touchesBlockDelimiter {
            highlight()
            return
        }

        let delta = text.length - old.length
        let block = multilineHighlightRanges.first { NSIntersectionRange($0, oldLine).length > 0 }
        var uniformKind: LoomToken.Kind?
        if let block {
            guard canReuseMultilineStyle, oldLine.location > block.location, NSMaxRange(oldLine) < NSMaxRange(block),
                  newLine.location == oldLine.location, newLine.length == oldLine.length + delta,
                  completeLine(before), completeLine(after),
                  let kind = interiorKind(of: block, in: old, after: after),
                  matchesEdit(edit, replacement: replacement) else {
                highlight()
                return
            }
            uniformKind = kind
        } else {
            canReuseMultilineStyle = false
        }

        if delta != 0, !multilineHighlightRanges.isEmpty {
            self.multilineHighlightRanges = multilineHighlightRanges.map { range in
                if range == block { return NSRange(location: range.location, length: range.length + delta) }
                guard range.location >= NSMaxRange(oldLine) else { return range }
                return NSRange(location: range.location + delta, length: range.length)
            }
        }
        if !codeView.lineIndex.applyEdit(range: edit, replacement: replacement, newLength: text.length) {
            codeView.rebuildLineIndex()
        }
        highlightedSource = codeView.string
        applyHighlight(after, range: newLine, uniformKind: uniformKind)
    }

    private func completeLine(_ line: String) -> Bool {
        line.utf8.last == 10 && !line.utf8.dropLast().contains(10)
    }

    private func matchesEdit(_ edit: NSRange, replacement: String) -> Bool {
        let original = highlightedSource.utf16
        let current = codeView.string.utf16
        let inserted = replacement.utf16
        guard original.count - edit.length + inserted.count == current.count else { return false }
        let tail = current.dropFirst(edit.location)
        return original.prefix(edit.location).elementsEqual(current.prefix(edit.location))
            && inserted.elementsEqual(tail.prefix(inserted.count))
            && original.dropFirst(NSMaxRange(edit)).elementsEqual(tail.dropFirst(inserted.count))
    }

    private func interiorKind(of block: NSRange, in source: NSString, after: String) -> LoomToken.Kind? {
        guard block.length >= 3, NSMaxRange(block) <= source.length else { return nil }
        let opening = source.substring(with: NSRange(location: block.location, length: 3))
        if opening == "\"\"\"", !after.utf8.contains(UInt8(ascii: "\"")) { return .string }
        if opening.hasPrefix("/*"), !after.utf8.contains(UInt8(ascii: "/")) { return .comment }
        return nil
    }

    private func applyHighlight(_ text: String, range: NSRange, tokens: [LoomToken]? = nil, uniformKind: LoomToken.Kind? = nil) {
        guard let storage = codeView.textStorage, range.length > 0, NSMaxRange(range) <= storage.length else { return }
        let palette = EditorPalette.current(dark: isDark)
        let font = LoomCodeTextView.codeFont()
        let para = LoomCodeTextView.codeParagraphStyle()
        if let uniformKind {
            storage.addAttributes([.foregroundColor: palette.color(uniformKind), .font: font, .paragraphStyle: para,
                                   LoomCodeTextView.ignoredBracket: true], range: range)
            return
        }
        storage.beginEditing()
        storage.removeAttribute(LoomCodeTextView.ignoredBracket, range: range)
        storage.addAttributes([.foregroundColor: palette.text, .font: font, .paragraphStyle: para], range: range)
        for token in config.highlightsSyntax ? (tokens ?? LoomSyntax.tokens(text)) : [] where token.kind != .identifier && NSMaxRange(token.range) <= range.length {
            let span = NSRange(location: range.location + token.range.location, length: token.range.length)
            storage.addAttribute(.foregroundColor, value: palette.color(token.kind), range: span)
            if token.kind == .string || token.kind == .comment || token.kind == .interpolation {
                storage.addAttribute(LoomCodeTextView.ignoredBracket, value: true, range: span)
            }
        }
        storage.endEditing()
    }

#if DEBUG
    func reloadCompilationInputs(_ refreshed: LoomEditorConfiguration, source text: String) {
        let changed = config.prelude != refreshed.prelude || source != text
        config.prelude = refreshed.prelude
        config.completion.prelude = refreshed.completion.prelude ?? refreshed.prelude
        config.revertSource = refreshed.revertSource
        if source != text {
            codeView.hidePopovers()
            codeView.string = text
            codeView.rebuildLineIndex()
            codeUndoManager.removeAllActions()
            lastError = nil
            highlight()
            ruler.needsDisplay = true
        }
        if changed || compilation == nil {
            compilation = nil
            compile(immediately: true)
        }
    }
#endif

    private func cancelToolbarChecks(except check: ToolbarCheck? = nil) {
        if check != .test, builtInToolbarState.test == .running {
            builtInToolbarState.test = .idle
            updateTestResults([], summary: "")
        }
        if check != .build, builtInToolbarState.build == .running {
            builtInToolbarState.build = .idle
            syncChromeBars()
        }
    }

    func compile(immediately: Bool, text initialText: String? = nil, check: ToolbarCheck? = nil) {
        pendingCompile?.cancel()
        compileRevision += 1
        let revision = compileRevision
        cancelToolbarChecks(except: check)
        let text = initialText ?? source
        guard config.compilesSource else {
            applyPlainStatus(text)
            if let check, compileRevision == revision { finishCheck(check) }
            onCompilation?(self)
            notifyEditorObservers(.compiled)
            return
        }
        if libraryBrowserVisible { libraryBrowser.update(source: text, data: config.completion, deferred: !immediately) }
        let prelude = config.prelude
        let libraries = context.libraries
        let trust = config.trust
        let modules = config.moduleResolver
        let sourceID = config.sourceID
        let isolatedCompiler = config.isolatedCompiler
        let compile = {
            Result {
                if let isolatedCompiler { return try EditorCompilation(text, compile: isolatedCompiler) }
                return try EditorCompilation(text, prelude: prelude, libraries: libraries, trust: trust, modules: modules, sourceID: sourceID)
            }
        }
        let finish: (Result<EditorCompilation, Error>) -> Void = { [weak self] result in
            guard let self, self.compileRevision == revision else { return }
            self.pendingCompile = nil
            self.applyCompilation(result, check: check)
        }
        if isolatedCompiler == nil && !backgroundCompilation && immediately {
            finish(compile())
            return
        }
        let work = DispatchWorkItem {
            let done = DispatchSemaphore(value: 0)
            let thread = Thread {
                defer { done.signal() }
                let result = autoreleasepool(invoking: compile)
                DispatchQueue.main.async { finish(result) }
            }
            thread.stackSize = 64 * 1024 * 1024
            thread.qualityOfService = .userInitiated
            thread.start()
            done.wait()
        }
        pendingCompile = work
        if immediately {
            Self.compileQueue.async(execute: work)
        } else {
            Self.compileQueue.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }

    func applyCompilation(_ result: Result<EditorCompilation, Error>, check: ToolbarCheck? = nil) {
        let revision = compileRevision
        var contractError: String?
        defer {
            if let check, compileRevision == revision { finishCheck(check, contractError: contractError) }
            onCompilation?(self)
            notifyEditorObservers(.compiled)
        }
        do {
            let compiled = try result.get()
            let doc = compiled.document
            let warnings = compiled.warnings
            if config.validatesBeforePreview, let problem = config.validate?(doc) {
                throw LoomCompilation.Failure(message: problem)
            }
            if case let .blocked(title, detail) = consentState(doc, source: compiled.source) {
                blockForConsent(compiled, title: title, detail: detail)
                return
            }
            unblockConsent()
            let r0 = CACurrentMediaTime()
            if config.demoTools != nil { replay.stop() }
            try show(doc)
            compilation = compiled
            slots = doc.state
            sourceMap = compiled.sourceMap
            let dynamicLayout = doc.nodes.contains { $0.kind == .fits || $0.kind == .list || $0.kind == .hlist }
            cacheableOutlineRuntime = dynamicLayout ? nil : preview?.runtime
            caretElements = nil
            renderMs = (CACurrentMediaTime() - r0) * 1000
            lastError = nil
            lastCompileFailed = false
            let liveLayers = preview?.metrics.liveLayers ?? 0
            lastCompileMs = String(format: "%.1f ms", compiled.ms)
            lastRenderMs = String(format: "%.1f ms", renderMs)
            lastNodeCount = doc.nodes.count
            lastLayerCount = liveLayers
            lastByteSize = ByteCountFormatter.string(fromByteCount: Int64(compiled.bytes.count), countStyle: .memory)
            var line = String(format: "✓ compile %.1f ms · render %.1f ms · %d nodes · %@ · %d layers", compiled.ms, renderMs, doc.nodes.count, lastByteSize, liveLayers)
            contractError = config.validatesBeforePreview ? nil : config.validate?(doc)
            if let problem = contractError {
                line += " · ⚠︎ \(problem)"
            } else if let w = warnings.first {
                line += " · ⚠︎ \(w.line):\(w.column) \(w.message)" + (warnings.count > 1 ? " (+\(warnings.count - 1))" : "")
            } else if config.save != nil {
                line += dirty ? " · edited, ⌘S applies" : " · applied"
                if dirty && liveReloadEnabled { scheduleLive() }
            }
            statusLineText = line
            caretNodes = nodes(at: codeView.selectedRange().location)
            refreshOutlines()
            reloadStateIfChanged(force: true)
            stateEmpty.isHidden = !slots.isEmpty
            tree.reload()
            if let problem = contractError {
                updateDiagnostics([.init(message: problem)] + warnings, isError: false)
            } else {
                updateDiagnostics(warnings, isError: false)
            }
            if selectedBottomTab == "bytecode" { refreshBytecodeView() }
            refreshDemoTool()
            syncChromeBars()
        } catch {
            if config.validatesBeforePreview { clearPreview() }
            let failure = error as? LoomCompilation.Failure
            let location = failure.flatMap { $0.line > 0 ? LoomSyntax.range(source, line: $0.line, column: $0.column) : nil }
            journal.diagnostics.record("error", String(describing: error))
            lastError = location
            lastCompileFailed = true
            statusLineText = "✗ \(error)"
            updateDiagnostics([failure ?? .init(message: String(describing: error))], isError: true)
            syncChromeBars()
        }
    }

    func syncDiagnosticMarks(in currentText: String, isError: Bool) -> [Bool] {
        let text = currentText as NSString
        let located = diagnostics.enumerated().filter { $0.element.line > 0 }
        let ranges = LoomSyntax.diagnosticRanges(currentText, locations: located.map { ($0.element.line, $0.element.column) })
        var marks: [CodeDiagnosticMark] = []
        var lines: [Int: Bool] = [:]
        var quickFixAvailability = Array(repeating: false, count: diagnostics.count)
        for ((index, failure), range) in zip(located, ranges) {
            let hasQuickFix = !failure.transient && quickFix(for: failure, in: text, location: range.location) != nil
            marks.append(CodeDiagnosticMark(line: failure.line, column: failure.column, range: range, message: failure.message, isError: isError, hasQuickFix: hasQuickFix))
            lines[failure.line] = (lines[failure.line] ?? false) || isError
            quickFixAvailability[index] = hasQuickFix
        }
        codeView.diagnosticMarks = marks
        ruler.errorLine = isError ? marks.first?.line : nil
        ruler.diagnosticLines = lines
        minimap.diagnostics = marks
        return quickFixAvailability
    }

    private func selectDiagnostic(onLine line: Int) {
        guard let idx = diagnostics.firstIndex(where: { $0.line == line }) else { return }
        diagnosticIndex = idx
        setBottomPanelVisible(true)
        selectBottomTab("diagnostics")
        jumpToDiagnostic()
    }

    public func releasePreviewRuntime() {
        cancelToolbarChecks()
        disposePreviewRuntime()
    }

    private func disposePreviewRuntime() {
        compileRevision += 1
        pendingCompile?.cancel()
        pendingCompile = nil
        pendingLive?.cancel()
        pendingLive = nil
        pendingHighlight?.cancel()
        pendingHighlight = nil
        pendingSignature?.cancel()
        pendingSignature = nil
        toolTimer?.invalidate()
        toolTimer = nil
        stopPerformanceClock?()
        stopPerformanceClock = nil
        if config.demoTools != nil { replay.stop() }
        codeView.hidePopovers()
        commandPalette.hide()
        if let preview {
            config.documentScope?.detach(preview.runtime)
            preview.runtime.stopSources()
            preview.runtime.cancelScheduledActions()
            preview.cancelPendingAwaits()
            preview.onEmit = nil
            preview.onUpdate = nil
        }
        canvas.preview = nil
        tree.preview = nil
        preview = nil
        mockPreview = nil
        compilation = nil
        sourceMap.removeAll()
        hoverNode = nil
        caretNodes.removeAll()
    }

    deinit {
        for (_, work) in stateEdits.values { work.cancel() }
        NotificationCenter.default.removeObserver(self)
        disposePreviewRuntime()
    }

    func setBrowserActive(_ active: Bool, focusCode: Bool = false) {
        guard browserActive != active else { return }
        browserActive = active
        isHidden = !active
        if active {
            placeDividers()
            if preview?.runtime.document.sources.isEmpty == false { preview?.startSources() }
            if let rasterScale { preview?.setDeveloperRasterScale(rasterScale) }
            refreshDemoTool()
            syncChromeBars()
            if focusCode { window?.makeFirstResponder(codeView) }
        } else {
            if config.demoTools != nil { replay.stop() }
            codeView.hidePopovers()
            commandPalette.hide()
            preview?.runtime.stopSources()
            preview?.runtime.cancelScheduledActions()
            preview?.cancelPendingAwaits()
        }
        scheduleToolRefresh()
        if performanceOverlay { watchPerformanceFrames() }
    }

    func rebuildScenario() {
        if let compilation, compilation.source == source { applyCompilation(.success(compilation)) }
        else { compile(immediately: true) }
    }

    private func diagnosticScroll(_ text: NSTextView) -> NSScrollView {
        text.font = (LoomFont.loomMonospaced(ofSize: 11.5, weight: .regular) as NSFont)
        text.textContainerInset = NSSize(width: 10, height: 8)
        text.isEditable = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = text
        return scroll
    }

    private func blockForConsent(_ compiled: EditorCompilation, title: String, detail: String) {
        blockedCompilation = compiled
        if config.demoTools != nil { replay.stop() }
        clearPreview()
        consentGate.frame = canvas.bounds
        consentGate.set("title", .string(title))
        consentGate.set("detail", .string(detail))
        consentGate.flush()
        if consentGate.superview !== canvas { canvas.addSubview(consentGate) }
        lastError = nil
        lastCompileFailed = false
        statusLineText = title
        updateDiagnostics(compiled.warnings, isError: false)
        syncChromeBars()
    }

    private func unblockConsent() {
        blockedCompilation = nil
        if consentGate.superview != nil { consentGate.removeFromSuperview() }
    }

    func clearPreview() {
        if let preview {
            config.documentScope?.detach(preview.runtime)
            preview.runtime.stopSources()
        }
        mockPreview = nil
        compilation = nil
        preview = nil
        canvas.preview = nil
        tree.preview = nil
        slots = []
        sourceMap = [:]
        reloadStateIfChanged(force: true)
        refreshOutlines()
    }

    private func resetDebugger(for handlers: [Handler]) {
        let selected = breakpointPopup.selectedItem?.representedObject as? String
        debugger.reset()
        let itemCount = breakpointPopup.numberOfItems
        var kept = 0
        while kept < handlers.count, kept + 1 < itemCount,
              let name = breakpointPopup.item(at: kept + 1)?.representedObject as? String,
              name.utf8.elementsEqual(handlers[kept].name.utf8) {
            kept += 1
        }
        let firstChangedItem = kept + 1
        if itemCount == 0 || itemCount - firstChangedItem > 1 {
            breakpointPopup.removeAllItems()
            breakpointPopup.addItem(withTitle: "No breakpoint")
            kept = 0
        } else if firstChangedItem < itemCount {
            if breakpointPopup.indexOfSelectedItem == firstChangedItem { breakpointPopup.selectItem(at: 0) }
            breakpointPopup.removeItem(at: firstChangedItem)
        }
        for handler in handlers.dropFirst(kept) {
            breakpointPopup.addItem(withTitle: "Break on \(handler.name)")
            breakpointPopup.lastItem?.representedObject = handler.name
            if selected == handler.name { breakpointPopup.select(breakpointPopup.lastItem) }
        }
    }

    private func show(_ doc: Document) throws {
        resetDebugger(for: doc.handlers)
        if let preview { config.documentScope?.detach(preview.runtime) }
        if let view = preview, editedScenario == nil, mockPreview == nil {
            journal.diagnostics.withRecording { view.update(context: context, document: doc) }
            if !browserActive { view.runtime.stopSources() }
            _ = config.documentScope?.attach(view.runtime)
            breakpointChanged()
            return
        }
        let view: LoomView
        if let scenario = editedScenario {
            var previewContext = context
            if let theme = scenario.theme {
                let dark = theme == "dark"
                let names = dark ? ["dark", "night"] : ["light", "day"]
                previewContext.theme = config.themes.first { names.contains($0.name.lowercased()) }?.theme ?? (dark ? .dark : .light)
            }
            let size = canvas.bounds.size
            let frame = CGRect(x: 0, y: 0, width: scenario.width ?? max(1, size.width), height: scenario.height ?? max(1, size.height))
            let session = try LoomDeveloperSession(doc, context: previewContext, registry: LoomHostProfile.current.libraries(),
                                                   scenario: scenario, diagnostics: journal.diagnostics, recordCalls: false,
                                                   trust: config.trust, frame: frame)
            mockPreview = session
            view = session.view
        } else {
            mockPreview = nil
            view = journal.diagnostics.withRecording {
                LoomView(document: doc, context: context, initialState: config.initialState, frame: canvas.bounds,
                         images: config.images, media: config.media, trust: config.trust, startsSources: browserActive, rendersInitially: false)
            }
        }
        view.routesKeys = true
        let onEvent: (String, [Value]) -> Void = { [weak self] name, args in self?.logEvent(name, args) }
        if let mockPreview { mockPreview.onEvent = onEvent } else { view.onEmit = onEvent }
        view.onUpdate = { [weak self] _ in
            self?.refreshOutlines()
            self?.reloadStateIfChanged(force: false)
            self?.tree.setNeedsReload()
            self?.refreshPerformanceOverlay()
        }
        canvas.preview = view
        preview = view
        if rtl {
            view.userInterfaceLayoutDirection = .rightToLeft
            view.runtime.set("loomDemoRTL", .bool(true))
        }
        if let rasterScale { view.setDeveloperRasterScale(rasterScale) }
        _ = config.documentScope?.attach(view.runtime)
        breakpointChanged()
        tree.preview = view
        canvas.layoutSubtreeIfNeeded()
        view.updateNow()
        try mockPreview?.playScenario()
        mockPreview?.startLiveDelivery()
        if !browserActive { view.runtime.stopSources() }
        if performanceOverlay { watchPerformanceFrames() }
    }

    @objc private func breakpointChanged() {
        let name = breakpointPopup.selectedItem?.representedObject as? String
        let handler = preview?.runtime.document.handlers.first { $0.name == name }
        debugger.breakpoints = handler.map { [$0.action] } ?? []
        updateDebugBarVisibility()
    }

    @objc private func debugStep() {
        debugger.step()
        preview?.updateNow()
    }

    @objc private func debugContinue() {
        debugger.continueExecution()
        preview?.updateNow()
    }

    public func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        tree.tabView(tabView, didSelect: tabViewItem)
        if tabViewItem?.identifier as? String == "state" { reloadStateIfChanged(force: true) }
        if tabViewItem?.identifier as? String == "journal" { renderJournal() }
    }

    private func refreshJournal() {
        guard inspectorTabs.selectedTabViewItem?.identifier as? String == "journal", !journalRefreshPending else { return }
        journalRefreshPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.journalRefreshPending = false
            self.renderJournal()
        }
    }

    private func renderJournal() {
        let snapshot = journal.tail(500)
        let previousCount = journalLineSpans.count
        let discarded = formattedJournal === journal
            ? min(snapshot.firstSequence - firstJournalSequence, previousCount)
            : previousCount
        let discardedLength = journalLineSpans.prefix(discarded).reduce(0, +)
        if discarded > 0 { journalLineSpans.removeFirst(discarded) }
        let retained = journalLineSpans.count
        let retainedLength = max(0, journalLineSpans.reduce(0, +) - 1)
        formattedJournal = journal
        firstJournalSequence = snapshot.firstSequence

        var appended: [String] = []
        for entry in snapshot.entries.dropFirst(retained) {
            let args = entry.arguments.map { "(" + $0.map(\.literal).joined(separator: ", ") + ")" } ?? ""
            let value = entry.value.map { " → " + $0.literal } ?? ""
            let duration = entry.durationMs.map { String(format: " (%.3f ms)", $0) } ?? ""
            let line = "\(entry.kind)  \(entry.name)\(args)\(value)\(duration)"
            appended.append(line)
            journalLineSpans.append(line.utf16.count + 1)
        }
        let prints = config.documentScope?.journalEntries.map { "print  " + $0 }.joined(separator: "\n") ?? ""
        if let storage = journalView.textStorage, discarded > 0 || !appended.isEmpty || !prints.utf8.elementsEqual(journalPrintText.utf8) {
            if !prints.isEmpty { appended.append(prints) }
            let tail = appended.joined(separator: "\n")
            let suffix = retained > 0 && !tail.isEmpty ? "\n" + tail : tail
            if retained == 0 {
                journalView.string = suffix
            } else {
                storage.beginEditing()
                if discardedLength > 0 {
                    storage.deleteCharacters(in: NSRange(location: 0, length: discardedLength))
                }
                storage.replaceCharacters(in: NSRange(location: retainedLength, length: storage.length - retainedLength), with: suffix)
                storage.endEditing()
            }
            journalPrintText = prints
        }
        let empty = (journalView.textStorage?.length ?? 0) == 0
        journalEmpty.isHidden = !empty
        if !empty { journalView.scrollToEndOfDocument(nil) }
    }

    @objc private func profileAction() {
        guard let view = preview else { return }
        var scenario = editedScenario ?? LoomScenario()
        let redactor = view.runtime.redactor()
        if editedScenario == nil {
            scenario.state = Dictionary(uniqueKeysWithValues: view.runtime.document.state.compactMap { slot in
                guard !redactor.slots.contains(slot.name), let value = view.runtime.value(of: slot.name) else { return nil }
                return (slot.name, value)
            })
        }
        scenario.width = max(1, view.bounds.width)
        scenario.height = max(1, view.bounds.height)
        var profileContext = context
        profileContext.theme = view.theme
        do {
            let report = try LoomDeveloperTools.profile(view.runtime.document, context: profileContext, scenario: scenario,
                                                        name: selectedScenarioName, libraries: LoomHostProfile.current.libraries())
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let json = try encoder.encode(report)
            lastProfileJSON = json
            profileView.string = report.summary(top: 40) + "\n\n" + String(decoding: json, as: UTF8.self)
        } catch {
            profileView.string = String(describing: error)
        }
    }

    @objc private func recordProfileAction() {
        guard let view = preview else { return }
        if let profiler = liveProfiler {
            liveProfiler = nil
            view.runtime.profiler = nil
            recordButton.title = "Record live"
            let report = profiler.report(view.runtime.document, label: "live")
            let faults = profiler.faults.map(\.description)
            lastProfileJSON = try? JSONEncoder().encode(LoomLiveProfile(report: report, faults: profiler.faults))
            profileView.string = ([report.text(top: 40)] + (faults.isEmpty ? [] : ["", "runtime errors:"] + faults)).joined(separator: "\n")
            return
        }
        let profiler = LoomProfiler()
        profiler.onFault = { [weak self] fault in
            self?.journal.diagnostics.record("error", fault.message, value: .string(fault.description))
        }
        liveProfiler = profiler
        view.runtime.profiler = profiler
        recordButton.title = "Stop recording"
        profileView.string = "Recording evaluation of the live preview. Interact with it, then press Stop recording. Runtime errors go to the journal with their Loom stack."
    }

    @objc private func exportProfileAction() {
        guard let json = lastProfileJSON else { return }
        export(json, name: "profile.json")
    }

    @objc private func exportBytecodeAction() {
        guard let bytes = compilation?.bytes else { return }
        export(bytes, name: "preview.loomb")
    }

    public func selectScenario(_ name: String) {
        selectedScenarioName = name
        do {
            editedScenario = name == "Live state" ? nil : try config.scenarioFile?.resolve(name)
            if let width = editedScenario?.width { canvas.previewWidth = width }
            else { canvas.previewWidth = nil }
            rebuildScenario()
        } catch {
            journal.diagnostics.record("error", String(describing: error))
        }
        syncChromeBars()
    }

    public func showProfile() {
        if config.demoTools != nil { showTool(.profile) } else { selectBottomTab("profile") }
        profileAction()
    }

    public func showJournal() {
        if config.demoTools != nil { showTool(.journal) } else { selectBottomTab("journal") }
        renderJournal()
    }

    public var journalText: String { journalView.string }
    public var profileText: String { profileView.string }

    private func logEvent(_ name: String, _ args: [Value]) {
        onEvent?(name, args)
        eventCount += 1
        let redactor = preview?.runtime.redactor()
        let line = "\(eventClock.string(from: Date()))  \(name)(\(args.map { (redactor?.value($0) ?? $0).literal }.joined(separator: ", ")))\n"
        let storage = eventsView.textStorage!
        storage.append(NSAttributedString(string: line, attributes: [.font: (LoomFont.loomMonospaced(ofSize: 11.5, weight: .regular) as NSFont), .foregroundColor: EditorDesign.text(dark: isDark)]))
        if storage.length > 40_000 { storage.deleteCharacters(in: NSRange(location: 0, length: storage.length - 30_000)) }
        eventsEmpty.isHidden = true
        eventsView.scrollToEndOfDocument(nil)
        lastSignatureText = "event \(name)"
        syncChromeBars()
    }

    func nodes(at caret: Int) -> Set<Int32> {
        var best: Range<Int>?
        for r in sourceMap.values where r.lowerBound <= caret && caret <= r.upperBound {
            if best == nil || r.count < best!.count { best = r }
        }
        guard let b = best else { return [] }
        return Set(sourceMap.filter { $0.value == b }.map { $0.key })
    }

    private func elementsAtCaret(in preview: LoomView) -> [Element] {
        let runtime = preview.runtime
        let reusable = runtime === cacheableOutlineRuntime && !runtime.hasPendingChanges
        let flush = runtime.stats.flushes
        if reusable, let cached = caretElements, cached.flush == flush {
            return cached.matches
        }
        let matches = preview.elements { self.caretNodes.contains($0.node) }
        caretElements = reusable ? (flush, matches) : nil
        return matches
    }

    func refreshOutlines(reusingCaretElements: Bool = false) {
        if !reusingCaretElements { caretElements = nil }
        guard let preview = preview else { return }
        let accent = EditorDesign.accent(dark: isDark)
        var groups: [(elements: [Element], border: CGColor, fill: CGColor?)] = []
        if !caretNodes.isEmpty && (inspecting || hoverNode != nil || codeView.selectedRange().location > 0) {
            let elements = elementsAtCaret(in: preview)
            groups.append((elements, accent.withAlphaComponent(0.9).cgColor, accent.withAlphaComponent(0.08).cgColor))
        }
        if boundsOverlay {
            let visible = preview.elements(where: { $0.rendered && !$0.kind.isTransparent }, limit: 1500)
            groups.append((visible, NSColor.systemTeal.withAlphaComponent(0.65).cgColor, nil))
        }
        if let h = hoverNode {
            groups.append(([h], NSColor.systemOrange.cgColor, NSColor.systemOrange.withAlphaComponent(0.12).cgColor))
        }
        if let t = tree.selected, t.parent != nil || t === preview.runtime.root {
            groups.append(([t], NSColor.systemPurple.cgColor, NSColor.systemPurple.withAlphaComponent(0.12).cgColor))
        }
        guard showingOutlines || !groups.isEmpty else { return }
        showingOutlines = !groups.isEmpty
        preview.outline(groups)
    }

    func element(atPreviewPoint point: CGPoint) -> Element? {
        guard let preview = preview else { return nil }
        return preview.deepestRenderedElement(at: point) { self.sourceMap[$0.node] != nil }
    }

    func element(at windowPoint: CGPoint) -> Element? {
        guard let p = canvas.previewPoint(fromWindowPoint: windowPoint) else { return nil }
        return element(atPreviewPoint: p)
    }

    func hover(_ windowPoint: CGPoint?) {
        let e = windowPoint.flatMap { element(at: $0) }
        guard e !== hoverNode else { return }
        hoverNode = e
        refreshOutlines()
        if let e = e, let preview {
            let frame = preview.renderedFrame(e)
            let hud = String(format: "%@ · %.0f × %.0f", tree.label(e), frame.width, frame.height)
            canvas.showInspectorHUD(hud, targetRectInPreview: frame)
            if let r = sourceMap[e.node] {
                let ns = codeView.string as NSString
                if r.upperBound <= ns.length {
                    let first = ns.substring(with: NSRange(location: r.lowerBound, length: r.count)).components(separatedBy: "\n").first ?? ""
                    lastSignatureText = first.trimmingCharacters(in: .whitespaces)
                    statusBarHost.set("signature", .string(lastSignatureText))
                    statusBarHost.flush()
                }
            }
        } else {
            canvas.showInspectorHUD(nil, targetRectInPreview: nil)
        }
    }

    func pick(_ windowPoint: CGPoint) {
        guard let e = element(at: windowPoint) else { return }
        pickElement(e)
    }

    func pickElement(_ e: Element) {
        tree.reveal(e)
        if let preview {
            let frame = preview.renderedFrame(e)
            canvas.showInspectorHUD(String(format: "%@ · %.0f × %.0f", tree.label(e), frame.width, frame.height), targetRectInPreview: frame)
        }
        if config.demoTools != nil { showTool(.properties) }
        jump(to: e, focus: true)
    }

    private func jump(to e: Element, focus: Bool) {
        guard let r = sourceMap[e.node] else { return }
        let ns = codeView.string as NSString
        guard r.upperBound <= ns.length else { return }
        var nameEnd = r.lowerBound
        while nameEnd < r.upperBound, let s = Unicode.Scalar(ns.character(at: nameEnd)), CharacterSet.alphanumerics.contains(s) || s == "_" { nameEnd += 1 }
        let range = NSRange(location: r.lowerBound, length: max(1, nameEnd - r.lowerBound))
        if focus { window?.makeFirstResponder(codeView) }
        codeView.setSelectedRange(range)
        codeView.scrollRangeToVisible(range)
        codeView.showFindIndicator(for: range)
    }

    func treeSelected(_ e: Element?) {
        if let e = e {
            var p: Element? = e
            while let x = p, sourceMap[x.node] == nil { p = x.parent }
            if let target = p { jump(to: target, focus: false) }
        }
        refreshOutlines()
        if tool == .properties { refreshDemoTool() }
    }

    private static func canReuseStateLiteral(_ lhs: Value, _ rhs: Value) -> Bool {
        switch (lhs, rhs) {
        case let (.double(a), .double(b)): return a.bitPattern == b.bitPattern
        case let (.string(a), .string(b)): return a.utf8.elementsEqual(b.utf8)
        case let (.list(a), .list(b)): return a.count == b.count && a.elementsEqual(b, by: canReuseStateLiteral)
        case let (.record(a), .record(b)): return a.sameStorage(as: b)
        case let (.spans(a), .spans(b)): return a === b
        default: return lhs == rhs
        }
    }

    private func reloadStateIfChanged(force: Bool) {
        guard let preview = preview else { return }
        if !force, inspectorTabs.selectedTabViewItem?.identifier as? String != "state" {
            lastSlotValues = nil
            return
        }
        let values = slots.map { preview.runtime.value(of: $0.name) ?? .null }
        guard force || values != lastSlotValues else { return }
        let previous = lastSlotValues
        lastSlotValues = values
        stateEmpty.isHidden = !slots.isEmpty
        if let editor = window?.firstResponder as? NSText, editor.isDescendant(of: stateTable) {
            lastSlotValues = nil
            return
        }
        let column = stateTable.column(withIdentifier: .init("value"))
        if !force, canReuseStateCells, column >= 0, let previous, previous.count == values.count, values.count > 1 {
            let visible = stateTable.rows(in: stateTable.visibleRect)
            let changed = IndexSet(values.indices.filter {
                !visible.contains($0) || !Self.canReuseStateLiteral(previous[$0], values[$0])
            })
            if changed.count < values.count, preview.runtime.secretSlotNames.isEmpty {
                stateTable.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integer: column))
                return
            }
        }
        canReuseStateCells = true
        stateTable.reloadData()
    }

    private func scheduleLive() {
        pendingLive?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        pendingLive = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func save() {
        guard let save = config.save else { return }
        guard config.compilesSource else {
            guard config.plainStatus?(source) == nil else { return }
            do {
                try save(source)
                onSave?(source)
            } catch { showSaveFailure("\(error)") }
            return
        }
        let problem: String?
        do {
            if let compilation, compilation.source == source, config.moduleResolver == nil {
                problem = config.validate?(compilation.document)
            } else {
                let doc = try config.isolatedCompiler?(source)
                    ?? LoomCompilation.document(source, prelude: config.prelude, libraries: context.libraries, trust: config.trust, modules: config.moduleResolver, sourceID: config.sourceID)
                problem = config.validate?(doc)
            }
        } catch {
            problem = "\(error)"
        }
        if let problem = problem {
            showSaveFailure(problem)
            return
        }
        do {
            try save(codeView.string)
        } catch {
            showSaveFailure("\(error)")
            return
        }
        onSave?(codeView.string)
        dirty = false
        statusLineText = "✓ applied to the running screen"
        builtInToolbarState.install = .passed
        syncChromeBars()
    }

    private func showSaveFailure(_ reason: String) {
        statusLineText = "not applied: \(reason)"
        builtInToolbarState.install = .failed
        syncChromeBars()
        NSSound.beep()
    }

    func format() {
        guard config.compilesSource else { return }
        let currentLine = codeView.lineIndex.line(forOffset: codeView.selectedRange().location)
        let (formatted, line) = LoomFormatter.format(codeView.string, trackingLine: currentLine)
        guard formatted != codeView.string else { return }
        codeView.insertText(formatted, replacementRange: NSRange(location: 0, length: (codeView.string as NSString).length))
        let text = codeView.string as NSString
        var location = codeView.lineIndex.offset(forLine: line)
        if line > codeView.lineIndex.lineCount {
            location = text.length
        } else {
            while location < text.length && text.character(at: location) == 32 { location += 1 }
        }
        codeView.setSelectedRange(NSRange(location: location, length: 0))
    }

    private func toggleLibraryBrowser() {
        setLibraryBrowserVisible(!libraryBrowserVisible)
    }

    public func setLibraryBrowserVisible(_ visible: Bool) {
        guard visible != libraryBrowserVisible else {
            if visible { libraryBrowser.update(source: codeView.string, data: config.completion) }
            return
        }
        libraryBrowserVisible = visible
        guard let split = mainSplit else { syncChromeBars(); return }
        placingDividers = true
        if visible {
            libraryBrowser.update(source: codeView.string, data: config.completion)
            split.insertArrangedSubview(libraryBrowser, at: 0)
            split.setHoldingPriority(.defaultLow + 2, forSubviewAt: 0)
            split.setHoldingPriority(.defaultLow, forSubviewAt: 1)
            split.setHoldingPriority(.defaultLow + 1, forSubviewAt: 2)
            layoutSubtreeIfNeeded()
            applyMainSplitPositions()
        } else {
            libraryBrowser.cancelSourceReload()
            split.removeArrangedSubview(libraryBrowser)
            libraryBrowser.removeFromSuperview()
            split.setHoldingPriority(.defaultLow, forSubviewAt: 0)
            split.setHoldingPriority(.defaultLow + 1, forSubviewAt: 1)
            layoutSubtreeIfNeeded()
            applyMainSplitPositions()
        }
        placingDividers = false
        syncChromeBars()
    }

    private func jumpToCodeRange(_ range: NSRange) {
        let ns = codeView.string as NSString
        guard range.location >= 0, range.location <= ns.length else { return }
        let clamped = NSRange(location: range.location, length: min(range.length, max(0, ns.length - range.location)))
        window?.makeFirstResponder(codeView)
        codeView.setSelectedRange(clamped)
        codeView.scrollRangeToVisible(clamped)
        codeView.showFindIndicator(for: clamped)
    }

    private func revealInLibraryBrowser(_ doc: LoomDocEntry) {
        setLibraryBrowserVisible(true)
        _ = libraryBrowser.selectEntry(named: doc.qualifiedName, kind: doc.kind)
    }

    private func insertFromBrowser(_ doc: LoomDocEntry, missingImport: String?) {
        var caret = codeView.selectedRange()
        if let lib = missingImport, !lib.isEmpty {
            caret = codeView.insertLibraryImport(lib, preserving: caret)
        }
        window?.makeFirstResponder(codeView)
        codeView.insertSnippet(LibraryBrowserState.snippet(for: doc, in: codeView.string, at: caret.location), replacementRange: caret)
        highlight(error: nil)
        compile(immediately: false)
        if libraryBrowserVisible {
            libraryBrowser.update(source: codeView.string, data: config.completion)
        }
    }

    @objc private func revertAction() {
        guard let source = config.revertSource?() else { return }
        codeView.insertText(source, replacementRange: NSRange(location: 0, length: (codeView.string as NSString).length))
    }

    @objc private func jumpToError() {
        if let r = lastError {
            window?.makeFirstResponder(codeView)
            codeView.setSelectedRange(r)
            codeView.scrollRangeToVisible(r)
            codeView.showFindIndicator(for: r)
        } else if !diagnostics.isEmpty {
            diagnosticIndex = 0
            jumpToDiagnostic()
        }
    }

    @objc private func resetState() {
        guard let preview = preview else { return }
        if editedScenario != nil { rebuildScenario(); return }
        for slot in slots { preview.runtime.set(slot.name, config.initialState[slot.name] ?? slot.initial) }
        preview.updateNow()
        reloadStateIfChanged(force: true)
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { slots.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let slot = slots[row]
        let value = preview?.runtime.value(of: slot.name) ?? slot.initial
        guard tableColumn?.identifier.rawValue == "value" else {
            let name = NSTextField(labelWithString: slot.name)
            name.font = (LoomFont.loomMonospaced(ofSize: 11.5, weight: .medium) as NSFont)
            return name
        }
        if let preview = preview, preview.runtime.secretSlotNames.contains(slot.name) {
            canReuseStateCells = false
            let masked = NSTextField(labelWithString: preview.runtime.redactor().slot(slot.name, value).literal)
            masked.font = (LoomFont.loomMonospaced(ofSize: 11.5, weight: .regular) as NSFont)
            masked.textColor = .secondaryLabelColor
            return masked
        }
        if case let .bool(on) = value {
            let box = NSButton(checkboxWithTitle: on ? "true" : "false", target: self, action: #selector(toggleState(_:)))
            box.state = on ? .on : .off
            box.tag = row
            box.font = (LoomFont.loomMonospaced(ofSize: 11.5, weight: .regular) as NSFont)
            return box
        }
        let field = NSTextField(string: value.literal)
        field.isBordered = false
        field.drawsBackground = false
        field.font = (LoomFont.loomMonospaced(ofSize: 11.5, weight: .regular) as NSFont)
        field.isEditable = true
        field.lineBreakMode = .byTruncatingTail
        field.tag = row
        field.target = self
        field.action = #selector(editState(_:))
        return field
    }

    @objc private func toggleState(_ sender: NSButton) {
        guard sender.tag < slots.count else { return }
        preview?.runtime.set(slots[sender.tag].name, .bool(sender.state == .on))
        preview?.updateNow()
        reloadStateIfChanged(force: true)
    }

    @objc private func editState(_ sender: NSTextField) {
        canReuseStateCells = false
        let text = sender.stringValue
        guard slots.indices.contains(sender.tag), let preview, text.utf8.count <= 64 * 1024 else {
            NSSound.beep()
            return
        }
        let name = slots[sender.tag].name
        let trust: LoomTrust = config.trust == .app ? .user : config.trust
        let edit = UUID()
        let revision = compileRevision
        stateEdits[name]?.1.cancel()
        let work = DispatchWorkItem { [weak self, weak preview] in
            let value = try? EditorCompilation.stateValue(text, trust: trust)
            DispatchQueue.main.async { [weak self, weak preview] in
                guard let self, self.stateEdits[name]?.0 == edit else { return }
                self.stateEdits[name] = nil
                guard let preview, self.preview === preview, self.compileRevision == revision else { return }
                guard let value else {
                    NSSound.beep()
                    return
                }
                preview.runtime.set(name, value)
                preview.updateNow()
                self.reloadStateIfChanged(force: true)
            }
        }
        stateEdits[name] = (edit, work)
        Self.compileQueue.async(execute: work)
    }
}

final class EditorPalettePanel: NSObject, NSTextFieldDelegate {
    private let panel: NSPanel
    private let effect = NSVisualEffectView()
    private let searchIcon = NSImageView()
    private let searchField = NSTextField()
    private let hintBadge = NSTextField(labelWithString: "ESC")
    private let divider = NSView()
    private let listHost: LoomChromeHostView
    private var palette = EditorPaletteState()
    var filtered: [EditorPaletteEntry] { palette.filtered }
    var selectedIndex: Int { palette.selectedIndex }
    private var onPick: ((EditorPaletteEntry) -> Void)?
    private var clickMonitor: Any?

    var isVisible: Bool { panel.isVisible }
    var query: String { searchField.stringValue }

    override init() {
        panel = PaletteWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 390), styleMask: [.borderless], backing: .buffered, defer: true)
        listHost = LoomChromeHostView(source: EditorChromeDocuments.paletteList, frame: NSRect(x: 0, y: 0, width: 540, height: 340))
        super.init()
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = true

        if #available(macOS 10.14, *) {
            effect.material = .hudWindow
        } else {
            effect.material = .dark
        }
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.loomSeparator.withAlphaComponent(0.75).cgColor

        if let sym = EditorDesign.symbolImage("magnifyingglass", pointSize: 14, weight: .medium) {
            searchIcon.image = sym
            if #available(macOS 10.14, *) { searchIcon.contentTintColor = .secondaryLabelColor }
        }
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = NSFont.systemFont(ofSize: 14, weight: .regular)
        searchField.textColor = .labelColor
        searchField.delegate = self
        searchField.setAccessibilityIdentifier("palette.search")

        hintBadge.font = (LoomFont.loomMonospaced(ofSize: 9.5, weight: .semibold) as NSFont)
        hintBadge.textColor = .tertiaryLabelColor

        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.loomSeparator.cgColor

        listHost.onEmit = { [weak self] name, args in
            guard let self, name == "pick", let first = args.first else { return }
            let idx: Int?
            if case let .int(v) = first { idx = v }
            else if case let .double(v) = first { idx = Int(v) }
            else { idx = nil }
            if let idx, self.palette.select(idx) {
                self.confirmSelection()
            }
        }

        for v in [searchIcon, searchField, hintBadge, divider, listHost] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(v)
        }
        NSLayoutConstraint.activate([
            searchIcon.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 14),
            searchIcon.topAnchor.constraint(equalTo: effect.topAnchor, constant: 14),
            searchIcon.widthAnchor.constraint(equalToConstant: 16),
            searchIcon.heightAnchor.constraint(equalToConstant: 16),
            searchField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 8),
            searchField.centerYAnchor.constraint(equalTo: searchIcon.centerYAnchor),
            hintBadge.leadingAnchor.constraint(equalTo: searchField.trailingAnchor, constant: 8),
            hintBadge.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -14),
            hintBadge.centerYAnchor.constraint(equalTo: searchIcon.centerYAnchor),
            divider.topAnchor.constraint(equalTo: effect.topAnchor, constant: 44),
            divider.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),
            listHost.topAnchor.constraint(equalTo: divider.bottomAnchor),
            listHost.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            listHost.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            listHost.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        panel.contentView = effect
    }

    deinit {
        hide()
    }

    func show(placeholder: String, emptyTitle: String, entries: [EditorPaletteEntry], parent: NSWindow, onPick: @escaping (EditorPaletteEntry) -> Void) {
        palette.setEntries(entries)
        self.onPick = onPick
        searchField.placeholderString = placeholder
        searchField.stringValue = ""
        listHost.set("emptyTitle", .string(emptyTitle))
        listHost.set("emptyHint", .string("Type to filter by name, section, or shortcut."))
        panel.appearance = parent.effectiveAppearance
        listHost.appearance = parent.effectiveAppearance
        listHost.updateAppearance()
        applyFilter("")

        panel.hidesOnDeactivate = parent.canBecomeKey
        panel.setFrame(EditorPaletteState.frame(in: parent.frame), display: true)
        if panel.parent == nil { parent.addChildWindow(panel, ordered: .above) }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && parent.canBecomeKey {
            panel.alphaValue = 0
            panel.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.orderFront(nil)
        }
        if parent.canBecomeKey { panel.makeFirstResponder(searchField) }
        installDismissMonitor()
    }

    func hide() {
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
        guard panel.isVisible || panel.parent != nil else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    func setQuery(_ text: String) {
        searchField.stringValue = text
        applyFilter(text)
    }

    func move(_ delta: Int) {
        guard palette.move(delta) else { return }
        syncSelection()
        listHost.loomView.revealMinimalWhenReady(id: "pal.\(selectedIndex)", edge: delta < 0 ? "top" : "bottom")
    }

    @discardableResult
    func confirmSelection() -> EditorPaletteEntry? {
        guard let entry = palette.selection else { return nil }
        let callback = onPick
        hide()
        callback?(entry)
        return entry
    }

    func controlTextDidChange(_ obj: Notification) {
        applyFilter(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)):
            move(-1)
            return true
        case #selector(NSResponder.moveDown(_:)):
            move(1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            _ = confirmSelection()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            hide()
            return true
        default:
            return false
        }
    }

    private func applyFilter(_ raw: String) {
        palette.applyFilter(raw)
        syncList()
    }

    private func syncList() {
        listHost.set("items", .list(palette.items))
        syncSelection()
    }

    private func syncSelection() {
        listHost.set("selectedIndex", .int(selectedIndex))
        listHost.flush()
    }

    private func installDismissMonitor() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            if event.window !== self.panel {
                self.hide()
            }
            return event
        }
    }
}

private final class PaletteWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class EditorAssistantOverlay {
    let caret = NSView()
    let tag = NSTextField(labelWithString: "")
    var inserted: NSRange?
    var removed: NSRange?
    var pluginPanel: NSView?

    init() {
        caret.wantsLayer = true
        caret.layer?.backgroundColor = NSColor.systemPurple.cgColor
        caret.layer?.cornerRadius = 1
        caret.isHidden = true
        tag.font = .systemFont(ofSize: 9, weight: .semibold)
        tag.textColor = .white
        tag.drawsBackground = true
        tag.backgroundColor = .systemPurple
        tag.isBezeled = false
        tag.isHidden = true
        tag.setAccessibilityIdentifier("assistant.caret")
    }
}

extension LoomEditorView {
    public func markAssistantEdit(inserted: NSRange?, removed: NSRange? = nil, caret: Int?) {
        clearAssistantMarks(keepCaret: true)
        guard let lm = codeView.layoutManager else { return }
        let length = (codeView.string as NSString).length
        if let inserted, inserted.length > 0, NSMaxRange(inserted) <= length {
            lm.addTemporaryAttribute(.backgroundColor, value: NSColor.systemGreen.withAlphaComponent(0.18), forCharacterRange: inserted)
            assistantOverlay.inserted = inserted
        }
        if let removed, removed.length > 0, NSMaxRange(removed) <= length {
            lm.addTemporaryAttribute(.backgroundColor, value: NSColor.systemRed.withAlphaComponent(0.22), forCharacterRange: removed)
            lm.addTemporaryAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, forCharacterRange: removed)
            assistantOverlay.removed = removed
        }
        let overlay = assistantOverlay
        guard let caret else {
            overlay.caret.isHidden = true
            overlay.tag.isHidden = true
            return
        }
        if overlay.caret.superview !== codeView {
            codeView.addSubview(overlay.caret)
            codeView.addSubview(overlay.tag)
        }
        let rect = caretRect(caret)
        overlay.caret.frame = NSRect(x: rect.minX, y: rect.minY, width: 2, height: max(12, rect.height))
        overlay.tag.stringValue = " AI "
        overlay.tag.sizeToFit()
        overlay.tag.frame.origin = NSPoint(x: rect.minX, y: max(0, rect.minY - overlay.tag.frame.height))
        overlay.caret.isHidden = false
        overlay.tag.isHidden = false
        codeView.scrollRangeToVisible(NSRange(location: min(caret, length), length: 0))
    }

    public func clearAssistantMarks() {
        clearAssistantMarks(keepCaret: false)
    }

    public var assistantMarks: (inserted: NSRange?, removed: NSRange?, caretVisible: Bool) {
        (assistantOverlay.inserted, assistantOverlay.removed, !assistantOverlay.caret.isHidden)
    }

    private func clearAssistantMarks(keepCaret: Bool) {
        let overlay = assistantOverlay
        if let lm = codeView.layoutManager {
            let all = NSRange(location: 0, length: (codeView.string as NSString).length)
            lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: all)
            lm.removeTemporaryAttribute(.strikethroughStyle, forCharacterRange: all)
        }
        overlay.inserted = nil
        overlay.removed = nil
        if !keepCaret {
            overlay.caret.isHidden = true
            overlay.tag.isHidden = true
        }
    }

    private func caretRect(_ location: Int) -> NSRect {
        guard let lm = codeView.layoutManager, let container = codeView.textContainer else { return .zero }
        let text = codeView.string as NSString
        let length = text.length
        let index = min(max(0, location), length)
        lm.ensureLayout(for: container)
        var rect: NSRect
        if index < length {
            let glyph = lm.glyphIndexForCharacter(at: index)
            rect = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        } else if length == 0 || text.character(at: length - 1) == 10 {
            rect = lm.extraLineFragmentRect
            if rect.isEmpty, length > 0 {
                let glyph = lm.glyphIndexForCharacter(at: length - 1)
                let line = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                rect = NSRect(x: 0, y: line.maxY, width: 2, height: line.height)
            }
        } else {
            let glyph = lm.glyphIndexForCharacter(at: length - 1)
            let last = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
            rect = NSRect(x: last.maxX, y: last.minY, width: 2, height: last.height)
        }
        rect.origin.x += codeView.textContainerOrigin.x
        rect.origin.y += codeView.textContainerOrigin.y
        return rect
    }

    public var pluginPanel: NSView? { assistantOverlay.pluginPanel }

    public func setPluginPanel(_ view: NSView?) {
        if let old = assistantOverlay.pluginPanel {
            old.removeFromSuperview()
        }
        assistantOverlay.pluginPanel = view
        if let view {
            view.translatesAutoresizingMaskIntoConstraints = false
            pluginBottomContainer.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: pluginBottomContainer.topAnchor),
                view.leadingAnchor.constraint(equalTo: pluginBottomContainer.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: pluginBottomContainer.trailingAnchor),
                view.bottomAnchor.constraint(equalTo: pluginBottomContainer.bottomAnchor),
            ])
        } else if selectedBottomTab == "plugin" {
            selectBottomTab("state", revealPanel: false)
        }
        syncChromeBars()
    }
}

#if DEBUG
extension DevInspectorTree {
    public static func windowRect(_ rect: CGRect, in view: NSView) -> CGRect {
        let converted = view.convert(rect, to: nil)
        let height = view.window?.contentView?.bounds.height ?? converted.maxY
        return CGRect(x: converted.minX, y: height - converted.maxY, width: converted.width, height: converted.height)
    }

    public static func loom(_ view: LoomView, screen: String?, depth: Int, limit: Int, element: String? = nil, question: String? = nil, tokens: Int = 8000) -> [String: Any] {
        var flags: [String: Element] = [:]
        for element in view.elements(where: { !$0.style.id.isEmpty }, limit: max(limit, 1) * 4) where flags[element.style.id] == nil {
            flags[element.style.id] = element
        }
        let active = view.activeElement
        let items = view.agentTree(limit: limit, details: true, element: element, question: question, tokens: tokens)
        return tree(title: view.runtime.document.title, bounds: view.bounds, screen: screen, depth: depth, items: items, convert: { windowRect($0, in: view) }) { id in
            guard let element = flags[id] else { return nil }
            return (element.style.disabled, element === active, !view.automationVisible(element))
        }
    }

    public static func element(_ id: String, in view: LoomView) -> CGRect? {
        guard let element = view.elements(where: { $0.style.id == id }, limit: 1).first else { return nil }
        return view.absoluteFrame(element)
    }

    public static func loomViews(in root: NSView) -> [LoomView] {
        var out: [LoomView] = []
        func visit(_ view: NSView) {
            if view.isHidden { return }
            if let loom = view as? LoomView {
                out.append(loom)
            }
            view.subviews.forEach(visit)
        }
        visit(root)
        return out
    }

    public static func legacy(_ root: NSView, depth: Int, limit: Int) -> [[String: Any]] {
        var out: [[String: Any]] = []
        func visit(_ view: NSView, _ level: Int) {
            guard out.count < limit, level <= depth, !view.isHidden, view.alphaValue > 0 else { return }
            let text = view is NSSecureTextField ? nil : (view as? NSTextField)?.stringValue
            let loom = view is LoomView
            out.append(legacyItem(name: NSStringFromClass(type(of: view)), depth: level, frame: windowRect(view.bounds, in: view), identifier: view.accessibilityIdentifier(), text: text, loom: loom))
            if loom { return }
            for child in view.subviews { visit(child, level + 1) }
        }
        visit(root, 0)
        return out
    }

    public static func view(axid: String, in root: NSView) -> NSView? {
        if root.accessibilityIdentifier() == axid { return root }
        for child in root.subviews where !child.isHidden {
            if let found = view(axid: axid, in: child) { return found }
        }
        return nil
    }
}
#endif

extension LoomEditorView {
    static func accessibilityTree(_ preview: LoomView) -> String {
        DemoAccessibilityRow.outline(preview.accessibilityChildren() ?? [], redactor: preview.runtime.redactor()) { ($0 as? DemoAccessibilityNode)?.row }
    }

    var demoSnapshotPNG: Data? {
        snapshot.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    public func captureDemoSnapshot() {
        if let view = preview {
            let scale = rasterScale ?? window?.backingScaleFactor ?? 2
            snapshot = view.snapshotImage(scale: scale, drawsNativeControls: true)
        }
        snapshotStatus = snapshot.map { "Captured \($0.width)×\($0.height) pixels" } ?? "Snapshot failed"
        refreshDemoTool()
    }

    public func setDemoGolden() {
        guard let snapshot else { return }
        goldenLoad?.cancel()
        goldenLoad = nil
        golden = snapshot
        snapshotStatus = "Current capture is the golden"
        refreshDemoTool()
    }

    public func compareDemoSnapshot() {
        if let snapshot, let golden {
            do { snapshotStatus = try DemoArtifacts.compare(snapshot, golden: golden).text }
            catch { snapshotStatus = String(describing: error) }
        } else {
            snapshotStatus = "Capture a preview and choose a golden first"
        }
        refreshDemoTool()
    }

    func export(_ data: Data, name: String) {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do { try data.write(to: url, options: .atomic) }
            catch { self?.toolPane.text = String(describing: error) }
        }
    }

    func openGolden() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        if #available(macOS 11.0, *) {
            panel.allowedContentTypes = [.png]
        } else {
            panel.allowedFileTypes = ["png"]
        }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.goldenLoad?.cancel()
            self.goldenLoad = nil
            let finish: (CGImage?, Bool) -> Void = { [weak self] image, pending in
                guard let self, !pending else { return }
                if let image { self.golden = image }
                self.snapshotStatus = image == nil ? "Unable to decode PNG" : "Loaded golden"
                self.refreshDemoTool()
            }
            if let decode = Self.decodeExternalImage {
                self.snapshotStatus = "Loading golden"
                self.refreshDemoTool()
                self.goldenLoad = decode(url, finish)
            } else {
                let data = try? LoomToolJSON.readBytes(url, limit: 64 << 20)
                let image = data.flatMap { NSBitmapImageRep(data: $0)?.cgImage }
                finish(image, false)
            }
        }
    }
}

private protocol DemoAccessibilityNode: AnyObject {
    func accessibilityRole() -> NSAccessibility.Role?
    func accessibilityLabel() -> String?
    func accessibilityValue() -> Any?
    func accessibilityHelp() -> String?
    func accessibilityFrame() -> NSRect
    func accessibilityChildren() -> [Any]?
}

extension DemoAccessibilityNode {
    fileprivate var row: DemoAccessibilityRow {
        DemoAccessibilityRow(id: ObjectIdentifier(self), role: accessibilityRole()?.rawValue, label: accessibilityLabel(), value: accessibilityValue(),
                             help: accessibilityHelp(), frame: accessibilityFrame()) { self.accessibilityChildren() ?? [] }
    }
}

extension NSView: DemoAccessibilityNode {}
extension NSAccessibilityElement: DemoAccessibilityNode {}

extension DemoArtifacts {
    static func compare(_ current: CGImage, golden: CGImage) throws -> PixelDifference {
        func rgba(_ image: CGImage) -> Data? {
            let width = image.width, height = image.height
            guard (1...8192).contains(width), (1...8192).contains(height), width * height <= 16_777_216,
                  let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let bytes = context.makeImage()?.dataProvider?.data, CFDataGetLength(bytes) == width * height * 4 else { return nil }
            return bytes as Data
        }
        guard current.width == golden.width, current.height == golden.height else {
            throw LoomToolError("Different pixel dimensions (\(current.width)×\(current.height) vs \(golden.width)×\(golden.height))")
        }
        guard let actual = rgba(current), let expected = rgba(golden) else { throw LoomToolError("Unable to read snapshot pixels") }
        return try comparePixels(actual, golden: expected)
    }
}

final class DemoReplay {
    typealias Step = DemoReplayLog.Step

    private var monitor: Any?
    private var generation = 0
    private var pressedID: String?
    private weak var view: LoomView?
    private weak var runtime: LoomRuntime?
    private var document: Document?
    private var log = DemoReplayLog()
    var steps: [Step] { log.steps }
    var onChange: (() -> Void)?
    var recording: Bool { log.recording }

    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

    func start(_ view: LoomView) {
        stop()
        self.view = view
        runtime = view.runtime
        document = view.runtime.document
        log.start(state: DemoReplayLog.state(view.runtime), scrollStarts: Dictionary(view.elements(where: { $0.kind.isScroll && !$0.style.id.isEmpty }).map { ($0.style.id, $0.scrollOffset) }, uniquingKeysWith: { first, _ in first }))
        view.onFieldSubmit = { [weak self] element in
            guard !element.style.id.isEmpty, !element.style.secure else { return }
            self?.append(.tap(element.style.id))
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .scrollWheel, .keyDown]) { [weak self] event in
            self?.record(event)
            return event
        }
        onChange?()
    }

    func stop() {
        generation += 1
        guard recording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        view?.onFieldSubmit = nil
        pressedID = nil
        let runtime = runtime
        log.stop { runtime.map(DemoReplayLog.state) }
        onChange?()
    }

    func append(_ step: Step) {
        if log.append(step) { onChange?() }
    }

    func record(_ event: NSEvent) {
        guard let view, let runtime, view.runtime === runtime, event.window === view.window, !view.isHiddenOrHasHiddenAncestor else { return }
        let point = view.convert(event.locationInWindow, from: nil)
        switch event.type {
        case .leftMouseDown:
            pressedID = view.bounds.contains(point) ? view.developerTapTarget(at: point)?.style.id : nil
        case .leftMouseDragged:
            pressedID = nil
        case .leftMouseUp:
            let previous = pressedID
            pressedID = nil
            guard view.bounds.contains(point), let id = previous, view.developerTapTarget(at: point)?.style.id == id else { return }
            append(.tap(id))
        case .scrollWheel:
            guard view.bounds.contains(point),
                  let element = view.deepestRenderedElement(at: point, where: DemoReplayLog.recordsScrolling) else { return }
            let distance = LoomLayerScrolling.wheelDistance(event, strip: element.kind == .hscroll ? element : nil)
            if distance != 0 { append(.scroll(element.style.id, distance)) }
        case .keyDown:
            if let id = view.focusedFieldId, let element = view.element(id: id), !element.style.secure, element.style.secretField.isEmpty,
               let binding = element.style.binding, runtime.document.state.indices.contains(Int(binding)) {
                let slot = runtime.document.state[Int(binding)].name
                guard !runtime.secretSlotNames.contains(slot) else { return }
                let before = runtime.value(of: slot)
                let revision = generation
                let recorded = steps.count
                let isReturn = event.keyCode == 36 || event.keyCode == 76
                DispatchQueue.main.async { [weak self, weak runtime] in
                    guard let self, self.generation == revision, let value = runtime?.value(of: slot), value != before, !(isReturn && self.steps.count != recorded) else { return }
                    self.append(.set(slot, value))
                }
            } else if view.window?.firstResponder === view {
                let flags = event.modifierFlags
                guard let step = Step.pressed(event.keyCode, shift: flags.contains(.shift), command: flags.contains(.command), control: flags.contains(.control), option: flags.contains(.option)) else { return }
                append(step)
            }
        default:
            break
        }
    }

    func play(_ view: LoomView) throws {
        stop()
        guard !steps.isEmpty else { throw LoomToolError("Record at least one interaction first") }
        let runtime = view.runtime
        guard runtime.document == document else { throw LoomToolError("The preview source changed since recording") }
        runtime.cancelScheduledActions()
        runtime.cancelPendingAwaits()
        view.focus(nil)
        for (key, value) in log.startingState { runtime.set(key, value) }
        view.updateNow()
        for (id, offset) in log.scrollStarts {
            guard let element = view.element(id: id) else { continue }
            if element.kind == .hscroll { view.scroll(element, byX: offset.x - element.scrollOffset.x) }
            else { view.scroll(element, by: offset.y - element.scrollOffset.y) }
        }
        for (index, step) in steps.enumerated() {
            guard step.apply(view, runtime: runtime) else { throw LoomToolError("Step \(index + 1) could not run: \(step.code)") }
            view.updateNow()
        }
    }

    var test: String? { log.test }
}
