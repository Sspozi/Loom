import Foundation
import LoomBenchSupport
import LoomCompiler
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI

extension LoomEditorView {
    public func showTool(_ selected: LoomDemoTool) {
        guard config.demoTools != nil else { return }
        if tool != selected {
            tool = selected
            switch selected {
            case .state, .events, .tree, .journal, .profile, .bytecode, .diagnostics:
                selectBottomTab(selected.rawValue, revealPanel: false)
            default:
                selectBottomTab("tools", revealPanel: false)
                installToolControls(selected)
            }
        }
        refreshDemoTool()
        scheduleToolRefresh()
        syncChromeBars()
    }

    public var demoToolText: String {
        switch tool {
        case .state: return slots.map { $0.name }.joined(separator: "\n")
        case .events: return eventsView.string
        case .tree: return tree.rows.joined(separator: "\n")
        case .journal: return journalView.string
        case .profile: return profileView.string
        case .bytecode: return disassemblyText() ?? ""
        case .diagnostics:
            return DemoToolReport.diagnostics(diagnostics.map { (String(describing: $0), quickFix(for: $0) != nil) })
        case nil: return ""
        default: return toolPane.text
        }
    }

    func scheduleToolRefresh() {
        toolTimer?.invalidate()
        toolTimer = nil
        guard browserActive, window != nil,
              tool == .store || tool == .sources || tool == .tasks || tool == .accessibility else { return }
        let timer = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in self?.refreshDemoTool() }
        RunLoop.main.add(timer, forMode: .common)
        toolTimer = timer
    }

    private func installToolControls(_ selected: LoomDemoTool) {
        let pane = toolPane
        pane.prepare(selected)
        switch selected {
        case .properties:
            pane.addButton("Pick", checked: inspecting) { [weak self] in
                guard let self else { return }
                self.setInspecting(!self.inspecting)
            }
        case .presentation:
            pane.addMenu(["Display", "1×", "2×", "3×"], selected: rasterScale.map { Int($0) } ?? 0, description: "Raster scale") { [weak self] in
                self?.setDemoRasterScale($0 > 0 ? CGFloat($0) : nil)
            }
            pane.addMenu(["System locale", "English", "Deutsch", "العربية"], selected: localeIndex, description: "Locale") { [weak self] in
                self?.setDemoLocale($0)
            }
            pane.addButton("RTL", checked: rtl) { [weak self] in self?.toggleDemoDirection() }
            pane.addButton("Keys", checked: localizationOverlay) { [weak self] in
                guard let self else { return }
                self.localizationOverlay.toggle()
                self.updatePresentation()
            }
            pane.addButton("Bounds", checked: boundsOverlay) { [weak self] in
                guard let self else { return }
                self.setDemoBoundsOverlay(!self.boundsOverlay)
            }
            pane.addButton("Perf", checked: performanceOverlay) { [weak self] in
                guard let self else { return }
                self.setDemoPerformanceOverlay(!self.performanceOverlay)
            }
        case .store:
            let key = pane.addField("Key")
            let value = pane.addField("JSON value")
            pane.addButton("Set") { [weak self, weak key, weak value] in
                guard let self, let key = key?.stringValue, let value = value?.stringValue else { return }
                do { try self.writeDemoStore(key, json: value) }
                catch { self.toolPane.text = String(describing: error) }
            }
            pane.addButton("Delete") { [weak self, weak key] in
                guard let self, let key = key?.stringValue else { return }
                do { try self.writeDemoStore(key, json: nil) }
                catch { self.toolPane.text = String(describing: error) }
            }
        case .tasks:
            pane.addButton("Cancel timers") { [weak self] in self?.preview?.runtime.cancelScheduledActions(); self?.refreshDemoTool() }
            pane.addButton("Cancel awaits") { [weak self] in self?.preview?.cancelPendingAwaits(); self?.refreshDemoTool() }
        case .snapshots:
            pane.addButton("Capture") { [weak self] in self?.captureDemoSnapshot() }
            pane.addButton("Use as golden") { [weak self] in self?.setDemoGolden() }
            pane.addButton("Load golden…") { [weak self] in self?.openGolden() }
            pane.addButton("Compare") { [weak self] in self?.compareDemoSnapshot() }
            pane.addButton("Save PNG…") { [weak self] in
                guard let self, let png = self.demoSnapshotPNG else { return }
                self.export(png, name: "preview.png")
            }
        case .replay:
            pane.addButton("Record") { [weak self] in self?.startDemoRecording() }
            pane.addButton("Stop") { [weak self] in self?.stopDemoRecording() }
            pane.addButton("Replay") { [weak self] in self?.playDemoRecording() }
            pane.addButton("Export test…") { [weak self] in
                guard let self, let test = self.demoRecordedTest else { return }
                self.export(Data(test.utf8), name: "preview.test.loom")
            }
        case .agent:
            let menu = pane.addMenu(LoomAgentTools.specs.map(\.name), description: "Agent tool") { [weak self] index in
                guard let self, LoomAgentTools.specs.indices.contains(index) else { return }
                self.toolPane.text = LoomAgentTools.specs[index].consoleHelp
            }
            let arguments = pane.addField("JSON arguments", value: "{}")
            pane.addButton("Use source") { [weak self, weak arguments] in
                guard let self, let data = try? JSONSerialization.data(withJSONObject: ["source": self.source]) else { return }
                arguments?.stringValue = String(decoding: data, as: UTF8.self)
            }
            pane.addButton("Run") { [weak self, weak menu, weak arguments] in
                guard let self, let name = menu?.titleOfSelectedItem, let arguments = arguments?.stringValue else { return }
                self.runDemoAgent(name, arguments: arguments)
            }
            pane.text = LoomAgentTools.specs[0].consoleHelp
        default:
            break
        }
    }

    func refreshDemoTool() {
        guard let tool else { return }
        if tool == .bytecode {
            refreshBytecodeView()
            return
        }
        if tool == .diagnostics {
            refreshDiagnosticsView()
            return
        }
        let view = preview
        let content: String
        switch tool {
        case .properties:
            if let view, let selected = tree.selected, selected.parent != nil || selected === view.runtime.root {
                content = DemoToolReport.properties(selected, frame: view.absoluteFrame(selected), layers: EditorTree.layerCount(selected), redactor: view.runtime.redactor())
            } else {
                content = "No element selected — toggle Inspect or ⌥-click any element in the preview."
            }
        case .presentation:
            content = DemoToolReport.presentation(locale: context.locale?.identifier, isRTL: rtl, scale: rasterScale,
                                                  keys: localizationOverlay, bounds: boundsOverlay, performance: performanceOverlay)
        case .accessibility:
            content = view.map(Self.accessibilityTree) ?? "Preview is compiling"
        case .store:
            content = config.demoTools?.store.map { DemoToolReport.store($0.read()) } ?? "This host has no Demo store"
        case .sources:
            guard let view else { return }
            content = DemoToolReport.sources(view.runtime.developerSources(), signature: { config.context.libraries.function($0)?.signature },
                                             limit: { config.demoTools?.sourceLimits?($0) })
        case .tasks:
            guard let runtime = view?.runtime else { return }
            content = DemoToolReport.tasks(timers: runtime.developerTimers, awaits: runtime.developerAwaits)
        case .snapshots:
            content = snapshotStatus.isEmpty ? "No snapshot captured" : snapshotStatus
        case .replay:
            content = DemoToolReport.replay(replay.steps, recording: replay.recording)
        default:
            return
        }
        toolPane.text = content
    }

    public func setDemoRasterScale(_ scale: CGFloat?) {
        rasterScale = DemoToolReport.rasterScale(scale)
        preview?.setDeveloperRasterScale(rasterScale)
        refreshDemoTool()
        syncChromeBars()
    }

    public func setDemoLocale(_ index: Int) {
        guard locales.indices.contains(index) else { return }
        localeIndex = index
        updatePresentation()
        syncChromeBars()
    }

    public func toggleDemoDirection() {
        rtl.toggle()
        preview?.userInterfaceLayoutDirection = rtl ? .rightToLeft : .leftToRight
        preview?.runtime.set("loomDemoRTL", .bool(rtl))
        updatePresentation()
        syncChromeBars()
    }

    public func setDemoLocalizationKeys(_ enabled: Bool) {
        localizationOverlay = enabled
        updatePresentation()
        syncChromeBars()
    }

    private func updatePresentation() {
        let locale = locales[localeIndex].map(Locale.init(identifier:)) ?? config.context.locale
        let localized = config.demoTools?.localized
        let fallback = config.context.localize
        context.locale = locale
        context.localize = { [localizationOverlay] key in
            if localizationOverlay { return "⟦" + key + "⟧" }
            if let locale, let value = localized?(key, locale) { return value }
            return fallback(key)
        }
        context.format = !localizationOverlay && localeIndex == 0 ? config.context.format : nil
        if editedScenario != nil { rebuildScenario() }
        else { preview?.update(context: context) }
        refreshDemoTool()
    }

    public func setDemoBoundsOverlay(_ enabled: Bool) {
        boundsOverlay = enabled
        refreshOutlines()
        refreshDemoTool()
        syncChromeBars()
    }

    public func setDemoPerformanceOverlay(_ enabled: Bool) {
        performanceOverlay = enabled
        watchPerformanceFrames()
        if enabled { measureFrame() }
        refreshPerformanceOverlay()
        refreshDemoTool()
        syncChromeBars()
    }

    func watchPerformanceFrames() {
        stopPerformanceClock?()
        stopPerformanceClock = nil
        displayFrameMs = nil
        lastPerformanceRefresh = 0
        guard performanceOverlay, browserActive, let preview else { return }
        stopPerformanceClock = preview.loomFrames(maxFps: 0) { [weak self] elapsed in
            guard let self, elapsed > 0 else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - self.lastPerformanceRefresh >= 0.25 else { return }
            self.lastPerformanceRefresh = now
            self.displayFrameMs = elapsed * 1000
            self.refreshPerformanceOverlay()
        }
    }

    private func measureFrame() {
        let start = LoomBenchCounters.counters()?.instructions
        preview?.renderDeveloperFrame()
        let end = LoomBenchCounters.counters()?.instructions
        sampledInstructions = start.flatMap { first in end.map { $0 - first } }
    }

    func refreshPerformanceOverlay() {
        performanceLabel.isHidden = !performanceOverlay
        guard performanceOverlay, let metrics = preview?.metrics else { return }
        performanceLabel.stringValue = DemoToolReport.performance(frameMs: displayFrameMs, updateMs: metrics.lastFlush + metrics.lastLayout + metrics.lastRender,
                                                                  instructions: sampledInstructions, layers: metrics.liveLayers)
        canvas.needsLayout = true
    }

    public func writeDemoStore(_ key: String, json: String?) throws {
        guard !key.isEmpty, let store = config.demoTools?.store else { throw LoomToolError("A key and a connected Demo store are required") }
        try store.write(key, json.map(DemoArtifacts.value))
        refreshDemoTool()
    }

    func updateDiagnostics(_ values: [LoomCompilation.Failure], isError: Bool = false) {
        diagnostics = values
        let currentText = source
        diagnosticSource = currentText
        diagnosticIndex = 0
        let quickFixAvailability = syncDiagnosticMarks(in: currentText, isError: isError)
        refreshDiagnosticsView(quickFixAvailability: quickFixAvailability)
    }

    func jumpToDiagnostic() {
        guard diagnosticSource == source, diagnostics.indices.contains(diagnosticIndex) else { return }
        let diagnostic = diagnostics[diagnosticIndex]
        guard diagnostic.line > 0 else { return }
        let range = LoomSyntax.range(source, line: diagnostic.line, column: diagnostic.column)
        window?.makeFirstResponder(codeView)
        codeView.setSelectedRange(range)
        codeView.scrollRangeToVisible(range)
        codeView.showFindIndicator(for: range)
    }

    @discardableResult
    public func applyDemoQuickFix() -> Bool {
        guard diagnostics.indices.contains(diagnosticIndex), let (range, text) = quickFix(for: diagnostics[diagnosticIndex]) else {
            toolPane.text += "\n\nNo quick fix for the selected diagnostic."
            return false
        }
        codeView.insertText(text, replacementRange: range)
        return true
    }

    func quickFix(for failure: LoomCompilation.Failure) -> (NSRange, String)? {
        guard failure.line > 0 else { return nil }
        let currentText = source
        guard diagnosticSource == currentText else { return nil }
        return quickFix(for: failure, in: currentText as NSString,
                        location: LoomSyntax.range(currentText, line: failure.line, column: failure.column).location)
    }

    func quickFix(for failure: LoomCompilation.Failure, in text: NSString, location findLocation: @autoclosure () -> Int) -> (NSRange, String)? {
        DemoQuickFix.replacement(for: failure.message, in: text, location: findLocation)
    }

    public func startDemoRecording() {
        guard let preview else { return }
        replay.onChange = { [weak self] in self?.refreshDemoTool() }
        replay.start(preview)
    }

    public func stopDemoRecording() { replay.stop() }

    public func playDemoRecording() {
        guard let preview else { return }
        do {
            try replay.play(preview)
            refreshDemoTool()
            toolPane.text = "Replay finished\n" + toolPane.text
        } catch {
            toolPane.text = String(describing: error)
        }
    }

    public var demoRecordedTest: String? { replay.test }

    public func tapDemoElement(_ id: String) {
        if let preview, let element = preview.element(id: id), preview.automationTap(element) {
            replay.append(.tap(id))
            preview.updateNow()
        }
    }

    public func runDemoAgent(_ name: String, arguments: String) {
        guard let agent = config.demoTools?.agent?() else {
            toolPane.text = "This host has no agent tool connection"
            return
        }
        guard let args = LoomJSON.decodeUTF8(Data(arguments.utf8), maxBytes: 1 << 20, maxNodes: 32_768)?.json as? [String: Any] else {
            toolPane.text = "Arguments must be a JSON object"
            return
        }
        let result = agent.call(name, args)
        let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        toolPane.text = data.map { String(decoding: $0, as: UTF8.self) } ?? "No response"
    }
}

extension DemoReplayLog.Step {
    func apply(_ view: LoomView, runtime: LoomRuntime) -> Bool {
        switch self {
        case let .tap(id):
            return view.element(id: id).map { view.automationTap($0) } ?? false
        case let .key(key):
            return view.automationKey(key)
        case let .scroll(id, delta):
            guard let element = view.element(id: id), element.kind.isScroll else { return false }
            if element.kind == .hscroll { view.scroll(element, byX: delta) } else { view.scroll(element, by: delta) }
        case let .set(slot, value):
            runtime.set(slot, value)
        }
        return true
    }
}

extension LoomToolSpec {
    fileprivate var consoleHelp: String { DemoToolReport.agentTool(description, parameters: parameters, required: required) }
}
