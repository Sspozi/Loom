import AppKit
@testable import LoomCore
import LoomCompiler
@testable import LoomTools
import LoomUI
import XCTest

final class LoomDeveloperToolsTests: XCTestCase {
    private func workspace() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-tools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func write(_ name: String, _ source: String, to folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try source.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testStringSearchRanksEveryWordBeforeApplyingTheLimit() throws {
        let folder = try workspace()
        var strings = ["Chat.Pin": "A", "Chat.PinRow": "B", "Pin.Chat": "C", "Chat": "Pin", "Room": "Chat Pin", "Chat.Title": "Other"]
        let host = LoomDirectoryHost(bundled: { [:] }, overrides: folder, renderDirectory: folder, prelude: nil,
                                     context: { LoomUIContext(theme: .light, localize: { $0 }) }, strings: { strings })
        func keys(_ query: String, _ limit: Int) -> [String] {
            host.strings(matching: query, limit: limit).map(\.key)
        }
        XCTAssertEqual(keys("CHAT.Pin", 9), ["Chat.Pin", "Chat.PinRow", "Pin.Chat", "Chat", "Room"])
        XCTAssertEqual(keys("chat pin", 2), ["Chat.Pin", "Pin.Chat"])
        XCTAssertTrue(keys(" . ", 9).isEmpty)
        XCTAssertTrue(keys("chat", 0).isEmpty)
        XCTAssertTrue(keys("chat", -1).isEmpty)
        strings = ["Café": "Écran", "Écran": "Cafe\u{301}"]
        XCTAssertEqual(keys("cafe\u{301}", 2), ["Café", "Écran"])
    }

    func testFlowDrivesTheRenderedScreenAndRejectsFalseExpectations() throws {
        let folder = try workspace()
        _ = try write("send.loom", """
        state message = ""
        VStack {
            TextField(text: $message).id("input")
            Button("Send") { emit("send", message) }.disabled(message == "").id("send")
        }
        """, to: folder)
        let fixture = try write("send.test.loom", """
        test "disabled send" {
            set(message: ""); expect(element("send").disabled)
            tap("send"); expectEvent("send", count: 0)
            type("input", "hello"); expect(state("message") == "hello")
            expect(element("send").visible && element("send").frame.width > 0)
            tap("send"); expectEvent("send", args: ["hello"], count: 1)
            focus("send"); key("return"); expectEvent("send", count: 2)
            set(message: ""); expect(element("send").disabled)
            key("return"); key("enter"); key("space"); expectEvent("send", count: 2)
            set(message: "again"); key("space"); expectEvent("send", count: 3)
        }
        test "failure" { expect(element("missing").exists) }
        """, to: folder)
        let report = try LoomDeveloperTools().test(fixture)
        XCTAssertEqual(report.passed, 1)
        XCTAssertEqual(report.failed, 1)
        XCTAssertEqual(try LoomDeveloperTools().test(fixture, filter: "disabled").failed, 0)
    }

    func testFailedExpectationsShowTheirValuesAndTimersRunUnderAdvance() throws {
        let folder = try workspace()
        _ = try write("timed.loom", """
        state toast = false
        state query = ""
        state result = ""
        state ticks = 0
        VStack {
            Button("Show") { toast = true; after(1.5) { toast = false } }.id("show")
            TextField("Query", text: $query).onChange { debounce("query", 0.5) { result = query } }.accessibilityLabel("Query").id("query")
            Button("Tick") { every(0.1) { ticks += 1 } }.id("tick")
            if toast { Text("Copied").id("toast") }
            Text("one").id("twice")
            Text("two").frame(width: 0, height: 0).id("twice")
            Spacer()
        }
        """, to: folder)
        let fixture = try write("timed.test.loom", """
        test "after" { tap("show"); advance(1400); expect(element("toast").exists); advance(200); expect(!element("toast").exists) }
        test "debounce" { type("query", "a"); advance(300); type("query", "b"); advance(300); expect(result == ""); advance(300); expect(result == "ab") }
        test "every" { tap("tick"); advance(1000); expect(ticks == 10) }
        test "sized match" { expect(element("twice").text == "one" && element("twice").frame.width > 0) }
        test "compare" { expect(element("twice").text == "two") }
        test "conjunct" { expect(ticks == 0 && !element("twice").exists) }
        test "missing" { expect(element("zzz").frame.width == 1) }
        """, to: folder)
        let report = try LoomDeveloperTools().test(fixture)
        let errors = Dictionary(uniqueKeysWithValues: report.tests.map { ($0.name, $0.error ?? "") })
        XCTAssertEqual(errors["after"], "")
        XCTAssertEqual(errors["debounce"], "")
        XCTAssertEqual(errors["every"], "")
        XCTAssertEqual(errors["sized match"], "")
        XCTAssertEqual(errors["compare"], "expectation failed: element(\"twice\").text == \"two\": element(\"twice\").text is \"one\", expected \"two\"")
        XCTAssertEqual(errors["conjunct"], "expectation failed: !element(\"twice\").exists: element(\"twice\").exists is true")
        XCTAssertEqual(errors["missing"]?.hasPrefix("no element has id zzz, so element(\"zzz\").frame has no value"), true)
    }

    func testVirtualDeliveriesKeepDeadlineAndInsertionOrderWhenTimersRepeatOrCancel() throws {
        let session = LoomMockSession()
        var delivered: [String] = []
        _ = session.scheduleTimer(.after, seconds: 0.020) {
            delivered.append("first")
            _ = session.scheduleTimer(.after, seconds: 0) { delivered.append("nested") }
        }
        let cancelRepeating = try XCTUnwrap(session.scheduleTimer(.every, seconds: 0.010) {
            delivered.append("repeat")
        })
        _ = session.scheduleTimer(.after, seconds: 0.020) { delivered.append("second") }
        let cancelPending = try XCTUnwrap(session.scheduleTimer(.after, seconds: 0.015) {
            delivered.append("cancelled")
        })
        _ = session.scheduleTimer(.after, seconds: 0.005) { delivered.append("early") }
        cancelPending()

        try session.advance(19, settle: {})
        XCTAssertEqual(delivered, ["early", "repeat"])
        try session.advance(1, settle: {})
        XCTAssertEqual(delivered, ["early", "repeat", "first", "second", "repeat", "nested"])
        cancelRepeating()
        try session.advance(100, settle: {})
        XCTAssertEqual(delivered, ["early", "repeat", "first", "second", "repeat", "nested"])
    }

    func testPinnedStickyHeadersAreWhereTheyAreDrawn() throws {
        let folder = try workspace()
        _ = try write("pinned.loom", """
        state rows = map(range(60), i => ["id": i + 1, "header": i % 10 == 0])
        ScrollView {
            List(spacing: 0) {
                for r in rows key r.id {
                    if r.header { Text("Header \\(r.id)").padding(8).fillWidth().background(.accent).sticky().id("h-\\(r.id)") }
                    else { Text("Row \\(r.id)").padding(12).fillWidth().background(.card).id("r-\\(r.id)") }
                }
            }
        }.id("list")
        """, to: folder)
        let fixture = try write("pinned.test.loom", """
        test "pinned" { scroll(600, id: "list"); expect(element("h-11").visible && element("h-11").frame.y == 0) }
        """, to: folder)
        let report = try LoomDeveloperTools().test(fixture)
        XCTAssertEqual(report.failed, 0, report.tests.compactMap(\.error).joined(separator: "\n"))
    }

    func testProfileReportsPhasesAndElementEvaluations() throws {
        let folder = try workspace()
        let screen = try write("profile.loom", """
        state titleText = "First"
        ScrollView { VStack { Text(titleText).id("heading"); Rect().frame(height: 1500) } }
        """, to: folder)
        let report = try LoomDeveloperTools().profile(screen)
        XCTAssertEqual(Set(report.phases.map(\.name)), ["open", "update", "scroll"])
        XCTAssertGreaterThan(report.phases[0].elementEvaluations["heading"] ?? 0, 0)
        XCTAssertGreaterThan(report.phases[0].layers, 0)
        XCTAssertGreaterThan(report.phases[2].scrollDistance, 0)
        XCTAssertGreaterThan(report.phases[2].renderCauses["scroll viewport"] ?? 0, 0)
    }

    func testProfileSkipsProtectedBindingsAndRespectsExplicitUpdates() throws {
        let folder = try workspace()
        let screen = try write("fields.loom", """
        state rows = []
        state codeText = ""
        state page = 0
        state enabled = true
        VStack {
            TextField("Code", text: $codeText).secure()
            Text(str(page))
        }
        """, to: folder)
        _ = try write("fields.mock.json", """
        {"scenarios":{"manual":{"update":{"enabled":false}}}}
        """, to: folder)
        let tools = LoomDeveloperTools()
        XCTAssertEqual(try tools.profile(screen).updateSlots, ["page"])
        XCTAssertEqual(try tools.profile(screen, scenario: "manual").updateSlots, ["enabled"])
    }

    func testHorizontalScrollWorksInFixturesAndProfiles() throws {
        let folder = try workspace()
        let screen = try write("strip.loom", """
        ScrollView(.horizontal) {
            Rect().frame(width: 1500, height: 60)
        }.id("strip")
        """, to: folder)
        let fixture = try write("strip.test.loom", """
        test "scroll the strip" {
            scroll(60); expect(element("strip").scrollOffset == 60)
        }
        """, to: folder)
        let tools = LoomDeveloperTools()
        XCTAssertEqual(try tools.test(fixture).passed, 1)
        XCTAssertGreaterThan(try tools.profile(screen).phases[2].scrollDistance, 0)
    }

    func testJournalCapturesCallsResultsStateAndEventsInOrder() throws {
        let folder = try workspace()
        let screen = try write("journal.loom", """
        import text
        state digits = ""
        Button("Go") {
            digits = text.digits("a42")
            emit("done", digits)
        }.id("go")
        """, to: folder)
        _ = try write("journal.mock.json", """
        {"actions":[{"tap":"go"}]}
        """, to: folder)
        let entries = try LoomDeveloperTools().run(screen).entries
        XCTAssertEqual(entries.map(\.kind), ["call", "state", "event"])
        XCTAssertEqual(entries.first?.value, .string("42"))
        XCTAssertEqual(entries.last?.arguments, [.string("42")])
    }

    func testJournalRecordsOnlyChangedRecordPatchesWithTheirPreviousValue() throws {
        let folder = try workspace()
        let screen = try write("record.loom", """
        state data = ["count": 1]
        Text(data.count)
        """, to: folder)
        let tools = LoomDeveloperTools()
        let journal = LoomJournal()
        let session = try tools.makeSession(tools.compile(screen), scenario: LoomScenario(), diagnostics: journal.diagnostics)
        let runtime = session.view.runtime
        let slot = try XCTUnwrap(runtime.document.slot(named: "data"))
        XCTAssertFalse(runtime.applyRecordFields(slot: slot, patches: [("count", .int(1))]))
        XCTAssertTrue(runtime.applyRecordFields(slot: slot, patches: [("count", .int(2))]))
        XCTAssertEqual(journal.entries.map(\.kind), ["state"])
        XCTAssertEqual(journal.entries.first?.previous, .record(["count": .int(1)]))
        XCTAssertEqual(journal.entries.first?.value, .record(["count": .int(2)]))
    }

    func testEditorUsesScenarioProfileAndJournal() throws {
        LoomCompilation.useInProcessCompiler()
        let folder = try workspace()
        let source = """
        state label = "Live"
        Button(label) { emit("pressed") }.id("button")
        """
        let screen = try write("editor.loom", source, to: folder)
        _ = try write("editor.mock.json", """
        {"scenarios":{"dark":{"theme":"dark","state":{"label":"Fixture"},"actions":[{"tap":"button"},{"expectEvent":"pressed"}]}}}
        """, to: folder)
        var config = LoomEditorConfiguration(title: "Editor", source: source, context: LoomUIContext(theme: .light, localize: { $0 }))
        config.scenarioFile = try LoomScenarioFile.loadIfPresent(beside: screen)
        let editor = LoomEditorView(config)
        editor.selectScenario("dark")
        XCTAssertNil(editor.errorText)
        XCTAssertEqual(editor.preview?.runtime.value(of: "label"), .string("Fixture"))
        editor.preview?.runtime.set("label", .string("Changed"))
        editor.showJournal()
        XCTAssertTrue(editor.journalText.contains("Changed"))
        editor.showProfile()
        XCTAssertTrue(editor.profileText.contains("elementEvaluations"))
        editor.selectScenario("Live state")
        XCTAssertEqual(editor.preview?.runtime.value(of: "label"), .string("Live"))
    }

    func testEditorSnapshotIncludesTextFieldEdits() throws {
        _ = NSApplication.shared
        LoomCompilation.useInProcessCompiler()
        let source = """
        state caption = "Before"
        VStack {
            Text("A constant label")
            TextField(text: $caption).frame(width: 180).id("caption")
        }
        """
        let frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        let suite = "EditorSnapshotsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var config = LoomEditorConfiguration(title: "Snapshots", source: source, context: LoomUIContext(theme: .light, localize: { $0 }))
        config.layoutStore = LoomEditorLayoutStore(defaults: defaults)
        config.demoTools = LoomDemoTools(initialTool: .snapshots)
        let editor = LoomEditorView(config, frame: frame)
        window.contentView = editor
        defer { window.orderOut(nil) }
        editor.rasterScale = 1
        editor.layoutSubtreeIfNeeded()
        func button(_ title: String, in view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.title == title { return button }
            return view.subviews.lazy.compactMap { button(title, in: $0) }.first
        }
        let capture = try XCTUnwrap(button("Capture", in: editor.toolPane))
        let setGolden = try XCTUnwrap(button("Use as golden", in: editor.toolPane))
        let compare = try XCTUnwrap(button("Compare", in: editor.toolPane))
        let preview = try XCTUnwrap(editor.preview)
        preview.updateNow()
        capture.performClick(nil)
        setGolden.performClick(nil)
        let first = try XCTUnwrap(editor.snapshot)

        preview.runtime.set("caption", .string("Edited title"))
        preview.updateNow()
        capture.performClick(nil)
        compare.performClick(nil)
        let second = try XCTUnwrap(editor.snapshot)
        let difference = try DemoArtifacts.compare(second, golden: first)
        XCTAssertGreaterThan(difference.count, 0, editor.demoToolText)
        XCTAssertEqual(editor.demoToolText, difference.text)

        setGolden.performClick(nil)
        capture.performClick(nil)
        compare.performClick(nil)
        XCTAssertEqual(editor.demoToolText, "0 / \(second.width * second.height) pixels differ · max channel delta 0/255")
    }

    func testShotKeepsContentAroundGlassSegments() throws {
        let folder = try workspace()
        let screen = try write("segments.loom", """
        VStack {
            Text("Above the tabs")
            Segments(titles: ["One", "Two"], selected: 0).fillWidth()
            Text("Below the tabs")
        }
        """, to: folder)
        let png = folder.appendingPathComponent("segments.png")
        _ = try LoomDeveloperTools().shot(screen, to: png)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: png)))
        let background = try XCTUnwrap(bitmap.colorAt(x: 1, y: 1))
        XCTAssertEqual(background.alphaComponent, 1, accuracy: 0.001)
    }

    func testBenchSnapshotsShowADarkScenarioInBothThemes() throws {
        let folder = try workspace()
        let tools = LoomDeveloperTools()
        let document = try tools.compile(try write("card.loom", "Rect().fill(.background).frame(width: 40, height: 40)", to: folder))
        var scenario = LoomScenario()
        scenario.theme = "dark"
        try tools.benchSnapshots(document, scenario: scenario, id: "card", into: folder)
        func brightness(_ name: String) throws -> CGFloat {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: folder.appendingPathComponent(name))))
            return try XCTUnwrap(bitmap.colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB)).brightnessComponent
        }
        XCTAssertGreaterThan(try brightness("card-day.png"), 0.6)
        XCTAssertLessThan(try brightness("card-night.png"), 0.4)
    }

    func testRecordingReleasesTheSessionRuntimeAndJournal() throws {
        let folder = try workspace()
        let file = try write("release.loom", """
        import text
        Text(text.digits("a1")).id("value")
        """, to: folder)
        weak var view: LoomView?
        weak var runtime: LoomRuntime?
        weak var journal: LoomJournal?
        try autoreleasepool {
            let tools = LoomDeveloperTools()
            let recorder = LoomJournal()
            let session = try tools.makeSession(tools.compile(file), scenario: LoomScenario(), diagnostics: recorder.diagnostics)
            view = session.view
            runtime = session.view.runtime
            journal = recorder
            XCTAssertFalse(recorder.entries.isEmpty)
        }
        XCTAssertNil(view)
        XCTAssertNil(runtime)
        XCTAssertNil(journal)
    }

    func testCommandDispatchScaffoldsChecksRendersAndReportsErrors() throws {
        let folder = try workspace()
        let cli = LoomDeveloperCommand(currentDirectory: folder)
        XCTAssertTrue(cli.run(["new", "component", "sample", "--json"]).ok)
        XCTAssertTrue(cli.run(["check", "sample.loom", "--json"]).ok)
        XCTAssertTrue(cli.run(["test", "sample.test.loom", "--json"]).ok)
        XCTAssertTrue(cli.run(["shot", "sample.loom", "--scenario", "default", "sample.png", "--json"]).ok)
        let png = try Data(contentsOf: folder.appendingPathComponent("sample.png"))
        XCTAssertEqual(Array(png.prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])
        XCTAssertFalse(cli.run(["new", "component", "sample", "--json"]).ok)
        XCTAssertFalse(cli.run(["shot", "missing", "missing.png", "--json"]).ok)
        XCTAssertNotNil(cli.run(["docs", "language", "--json"]).payload["text"])

        let loom = folder.appendingPathComponent("packages/Lookup/Sources/Lookup/Loom")
        let strings = folder.appendingPathComponent("Host/en.lproj")
        let hooks = folder.appendingPathComponent("Host/hooks")
        for directory in [loom, strings, hooks] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        _ = try write("Localizable.strings", #""Lookup.Label" = "Visible title";"#, to: strings)
        _ = try write("lookup.loom", #"Text(l10n("Lookup.Label"))"#, to: loom)
        _ = try write("LookupController.swift", #"let screen = "lookup""#, to: loom.deletingLastPathComponent())
        _ = try write("LookupInstall.swift", #"let installed = "lookup""#, to: hooks)
        XCTAssertFalse(cli.run(["find", "Visible title", "--repo", folder.path, "--json"]).message.contains("LookupController.swift"))
        let previous = LoomHostProfile.current
        defer { LoomHostProfile.current = previous }
        LoomHostProfile.current = previous.with(tooling: LoomHostTooling(localizationDirectory: "Host", stringsPath: "Host/en.lproj/Localizable.strings", hostSourceDirectories: ["Host/hooks"]))
        let found = cli.run(["find", "Visible title", "--repo", folder.path, "--json"])
        XCTAssertTrue(found.ok)
        XCTAssertTrue(found.message.contains("LookupController.swift"))
        XCTAssertTrue(found.message.contains("Host/hooks/LookupInstall.swift"))
    }

    func testLibraryDocsFollowTheNextPartInTheDeveloperCommand() throws {
        let folder = try workspace()
        let previousRoot = LoomDocs.repositoryRoot
        defer { LoomDocs.repositoryRoot = previousRoot }
        let command = LoomDeveloperCommand(currentDirectory: folder)
        let first = command.run(["docs", "libraries", "--json"])
        XCTAssertTrue(first.ok)
        XCTAssertTrue(first.message.contains("loom docs libraries 2"))
        let second = command.run(["docs", "libraries", "2", "--json"])
        XCTAssertTrue(second.ok)
        let expected = LoomDocs.bounded("libraries", try XCTUnwrap(LoomDocs.text("libraries")), part: 2)
        XCTAssertEqual(second.payload["text"] as? String, expected)
        XCTAssertEqual(LoomDocs.lookup("libraries 2"), expected)
    }

    func testNumberedReferenceKeepsTheRequestingHostsComponents() throws {
        let folder = try workspace()
        let source = (0..<200).map { "component Card\($0) { Text(\"Card \($0)\") }" }.joined(separator: "\n")
        let host = LoomDirectoryHost(bundled: { [:] }, overrides: folder, renderDirectory: folder, prelude: source,
                                     context: { LoomUIContext(theme: .light, localize: { $0 }) })
        let tools = LoomAgentTools(host: host)
        let first = try XCTUnwrap(tools.call("loom_docs", ["topic": "reference"])["text"] as? String)
        XCTAssertTrue(first.contains("loom docs reference 2"))
        let second = try XCTUnwrap(tools.call("loom_docs", ["topic": "reference 2"])["text"] as? String)
        let whole = try XCTUnwrap(LoomAgentTools.docsText("reference", host: host))
        XCTAssertEqual(second, LoomDocs.bounded("reference", whole, part: 2))
        XCTAssertTrue(second.contains("Card199"))
    }

    func testDocsCliResolvesAppAndEngineRepoLayouts() throws {
        let appRepo = try workspace()
        let appDocs = appRepo.appendingPathComponent("docs/loom/tools")
        try FileManager.default.createDirectory(at: appDocs, withIntermediateDirectories: true)
        _ = try write("cli.md", "# App CLI Docs\n", to: appDocs)

        let engineRepo = try workspace()
        let engineDocs = engineRepo.appendingPathComponent("docs/tools")
        try FileManager.default.createDirectory(at: engineDocs, withIntermediateDirectories: true)
        _ = try write("cli.md", "# Engine CLI Docs\n", to: engineDocs)

        let emptyRepo = try workspace()
        let cli = LoomDeveloperCommand(currentDirectory: emptyRepo)

        XCTAssertFalse(cli.run(["docs", "cli", "--repo", appRepo.path, "--json"]).ok)
        let previous = LoomHostProfile.current
        LoomHostProfile.current = previous.with(tooling: LoomHostTooling(cliGuidePaths: ["docs/loom/tools/cli.md", "docs/tools/cli.md"]))
        let appResult = cli.run(["docs", "cli", "--repo", appRepo.path, "--json"])
        let appTopics = cli.run(["docs", "--repo", appRepo.path, "--json"]).payload["topics"] as? [String] ?? []
        let hostEngineResult = cli.run(["docs", "cli", "--repo", engineRepo.path, "--json"])
        LoomHostProfile.current = previous
        XCTAssertTrue(appResult.ok)
        XCTAssertEqual(appResult.payload["text"] as? String, "# App CLI Docs\n")
        XCTAssertTrue(appTopics.contains("cli"))
        XCTAssertEqual(hostEngineResult.payload["text"] as? String, "# Engine CLI Docs\n")

        let engineResult = cli.run(["docs", "cli", "--repo", engineRepo.path, "--json"])
        XCTAssertTrue(engineResult.ok)
        XCTAssertEqual(engineResult.payload["text"] as? String, "# Engine CLI Docs\n")
        let engineTopics = cli.run(["docs", "--repo", engineRepo.path, "--json"]).payload["topics"] as? [String] ?? []
        XCTAssertTrue(engineTopics.contains("cli"))

        let missingResult = cli.run(["docs", "cli", "--repo", emptyRepo.path, "--json"])
        XCTAssertFalse(missingResult.ok)
        let emptyTopics = cli.run(["docs", "--repo", emptyRepo.path, "--json"]).payload["topics"] as? [String] ?? []
        XCTAssertFalse(emptyTopics.contains("cli"))
    }

    func testDocsAndScaffoldingSkipTheRuntimeLibraryRegistry() throws {
        let root = try workspace()
        let previous = LoomHostProfile.current
        let previousRoot = LoomDocs.repositoryRoot
        defer {
            LoomHostProfile.current = previous
            LoomDocs.repositoryRoot = previousRoot
        }
        var registryBuilds = 0
        LoomHostProfile.current = LoomHostProfile(name: "Example", prelude: { nil }, libraries: {
            registryBuilds += 1
            return previous.libraries()
        })
        let command = LoomDeveloperCommand(currentDirectory: root)
        XCTAssertTrue(command.run(["docs", "--repo", root.path, "--json"]).ok)
        XCTAssertTrue(command.run(["new", "screen", "example", "--repo", root.path]).ok)
        XCTAssertEqual(registryBuilds, 0)
        XCTAssertTrue(command.run(["check", "example.loom", "--repo", root.path]).ok)
        XCTAssertEqual(registryBuilds, 1)
    }

    func testExpectCallCountsImplementedStandardActionsSuchAsHaptics() throws {
        let folder = try workspace()
        let cli = LoomDeveloperCommand(currentDirectory: folder)
        _ = try write("buzz.loom", "import haptic\nstate level = 0\nButton(\"Up\") { level += 1; haptic.tap(\"levelChange\") }.id(\"up\")\nButton(\"Quiet\") { level = 0 }.id(\"quiet\")\n", to: folder)
        _ = try write("buzz.test.loom", """
        test "taps once per step" {
            tap("up")
            expectCall("haptic.tap", args: ["levelChange"], count: 1)
            tap("quiet")
            expectCall("haptic.tap", count: 1)
            tap("up")
            expectCall("haptic.tap", args: ["levelChange"], count: 2)
        }
        """, to: folder)
        let result = cli.run(["test", "buzz.test.loom", "--json"])
        XCTAssertTrue(result.ok, result.message)
        _ = try write("silent.test.loom", "test \"no tap\" { tap(\"quiet\"); expectCall(\"haptic.tap\", count: 1) }\n", to: folder)
        _ = try write("silent.loom", "import haptic\nstate level = 0\nButton(\"Up\") { level += 1; haptic.tap(\"levelChange\") }.id(\"up\")\nButton(\"Quiet\") { level = 0 }.id(\"quiet\")\n", to: folder)
        XCTAssertFalse(cli.run(["test", "silent.test.loom", "--json"]).ok)
    }

    func testCheckAndTestUseTheRequestedTrustAndHostProfile() throws {
        let folder = try workspace()
        let cli = LoomDeveloperCommand(currentDirectory: folder)
        _ = try write("host.json", """
        {"name": "host", "summary": "Host actions", "functions": [
          {"name": "host.ping", "parameters": [], "optional": 0, "kind": "action", "access": "public", "summary": "Any document"},
          {"name": "host.secret", "parameters": [], "optional": 0, "kind": "action", "access": "app", "summary": "App screens only"}
        ]}
        """, to: folder)
        _ = try write("open.loom", "import host\nButton(\"Ping\") { host.ping() }.id(\"ping\")\n", to: folder)
        _ = try write("open.test.loom", "test \"pings\" { tap(\"ping\"); expectCall(\"host.ping\") }\n", to: folder)
        _ = try write("closed.loom", "import host\nButton(\"Secret\") { host.secret() }\n", to: folder)
        for trust in ["untrusted", "user", "app"] {
            XCTAssertTrue(cli.run(["check", "open.loom", "--library", "host.json", "--trust", trust, "--json"]).ok, trust)
            XCTAssertTrue(cli.run(["test", "open.test.loom", "--library", "host.json", "--trust", trust, "--json"]).ok, trust)
        }
        XCTAssertTrue(cli.run(["check", "closed.loom", "--library", "host.json", "--json"]).ok)
        XCTAssertTrue(cli.run(["check", "closed.loom", "--library", "host.json", "--trust", "app", "--json"]).ok)
        XCTAssertFalse(cli.run(["check", "closed.loom", "--library", "host.json", "--trust", "user", "--json"]).ok)
        XCTAssertFalse(cli.run(["check", "closed.loom", "--library", "host.json", "--trust", "untrusted", "--json"]).ok)
        XCTAssertFalse(cli.run(["check", "closed.loom", "--trust", "root", "--json"]).ok)

        let profile = folder.appendingPathComponent("profile")
        try LoomHostProfileFile.write(LoomHostProfile(name: "Sample", prelude: { "component Badge(label) { Text(label).id(\"badge\") }\n" }, libraries: {
            let libraries = LoomLibraries.standard.merged(with: LoomLibraries())
            libraries.declare(try! LoomLibraryManifest.load(folder.appendingPathComponent("host.json")))
            return libraries
        }), to: profile)
        _ = try write("badge.loom", "import host\nVStack { Badge(label: \"New\"); Button(\"Ping\") { host.ping() } }\n", to: folder)
        XCTAssertFalse(cli.run(["check", "badge.loom", "--json"]).ok)
        XCTAssertTrue(cli.run(["check", "badge.loom", "--profile", profile.path, "--trust", "user", "--json"]).ok)
        XCTAssertTrue(cli.run(["shot", "badge.loom", "badge.png", "--profile", profile.path, "--trust", "user", "--json"]).ok)
        XCTAssertTrue(cli.run(["profile", "badge.loom", "--profile", profile.path, "--trust", "user", "--json"]).ok)
        XCTAssertTrue(cli.run(["run", "badge.loom", "--journal", "badge.json", "--profile", profile.path, "--trust", "user", "--json"]).ok)
        XCTAssertFalse(cli.run(["shot", "closed.loom", "closed.png", "--profile", profile.path, "--trust", "user", "--json"]).ok)
        XCTAssertFalse(cli.run(["profile", "closed.loom", "--profile", profile.path, "--trust", "user", "--json"]).ok)
        XCTAssertFalse(cli.run(["run", "closed.loom", "--journal", "closed.json", "--profile", profile.path, "--trust", "user", "--json"]).ok)
    }

    func testFindKeepsPackageReferencesScopedAndAppendsHostReferencesInOrder() throws {
        let root = try workspace().resolvingSymlinksInPath()
        let previous = LoomHostProfile.current
        defer { LoomHostProfile.current = previous }
        LoomHostProfile.current = previous.with(tooling: LoomHostTooling(stringsPath: "en.strings", hostSourceDirectories: ["Host"]))
        _ = try write("en.strings", #""Demo.Title" = "Shelf";"#, to: root)
        func folder(_ path: String) throws -> URL {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        let first = try folder("packages/A/Sources/A/Loom")
        let second = try folder("packages/B/Sources/B/Loom")
        for (dir, id, module) in [(first, "alpha", "text"), (first, "gamma", "shape"), (second, "beta", "text")] {
            _ = try write(id + ".loom", "import \(module)\nText(l10n(\"Demo.Title\"))", to: dir)
        }
        let host = try folder("Host")
        _ = try write("Both.swift", #"let ids = ["alpha", "beta", "gamma"]"#, to: first.deletingLastPathComponent())
        _ = try write("HelpersLoomLibrary.swift", #"let name = "text.label""#, to: first.deletingLastPathComponent())
        _ = try write("Definitions.swift", #"registry.implement("shape.name")"#, to: host)
        _ = try write("Strings.swift", #"let name = "shape.name""#, to: host)
        _ = try write("Views.swift", #"let ids = ["beta", "gamma"]"#, to: host)
        let result = LoomDeveloperCommand().run(["find", "Shelf", "--repo", root.path, "--json"])
        XCTAssertTrue(result.ok, result.message)
        let matches = try XCTUnwrap(result.payload["matches"] as? [[String: Any]])
        let screens = try XCTUnwrap(matches.first?["screens"] as? [[String: Any]])
        XCTAssertEqual(screens.compactMap { $0["id"] as? String }, ["alpha", "beta", "gamma"])
        func filenames(_ field: String) throws -> [[String]] {
            try screens.map { screen in
                try XCTUnwrap(screen[field] as? [String]).map { ($0 as NSString).lastPathComponent }
            }
        }
        XCTAssertEqual(try filenames("hosts"), [["Both.swift"], ["Views.swift"], ["Both.swift", "Views.swift"]])
        XCTAssertEqual(try filenames("libraries"), [["HelpersLoomLibrary.swift"], [], ["Definitions.swift"]])
    }

    func testFindMatchesSharedImportsAndExactQuotedNamesAcrossManyScreens() throws {
        let root = try workspace().resolvingSymlinksInPath()
        let previous = LoomHostProfile.current
        defer { LoomHostProfile.current = previous }
        LoomHostProfile.current = previous.with(tooling: LoomHostTooling(stringsPath: "en.strings", hostSourceDirectories: ["Host"]))
        _ = try write("en.strings", #""Demo.Save" = "Save";"#, to: root)
        let package = root.appendingPathComponent("packages/A/Sources/A")
        let folder = package.appendingPathComponent("Loom")
        let host = root.appendingPathComponent("Host")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: host, withIntermediateDirectories: true)
        for (id, module) in [("card", "icons"), ("card.detail", "icons"), ("item-2", "item"), ("panel", "icon"), ("sheet", "badge")] {
            _ = try write(id + ".loom", "import \(module)\nText(l10n(\"Demo.Save\"))", to: folder)
        }
        _ = try write("Routes.swift", #"["card.detail", "card.detail", "item-20", "icons.other"]"#, to: package)
        _ = try write("UILoomLibrary.swift", #"["icons.first", "icons.second", "iconic.title"]"#, to: package)
        _ = try write("Buttons.swift", #"registry.implement("item.action"); show("card")"#, to: host)
        _ = try write("Escapes.swift", #""unused"panel" \"card.detail""#, to: host)
        _ = try write("Labels.swift", #"["café", "item-2", "panel"]"#, to: host)
        _ = try write("PartialLoomLibrary.swift", #""badge."#, to: host)

        let result = LoomDeveloperCommand().run(["find", "Save", "--repo", root.path, "--json"])
        XCTAssertTrue(result.ok, result.message)
        let matches = try XCTUnwrap(result.payload["matches"] as? [[String: Any]])
        let screens = try XCTUnwrap(matches.first?["screens"] as? [[String: Any]])
        XCTAssertEqual(screens.compactMap { $0["id"] as? String }, ["card", "card.detail", "item-2", "panel", "sheet"])
        func filenames(_ field: String) throws -> [[String]] {
            try screens.map { screen in
                try XCTUnwrap(screen[field] as? [String]).map { ($0 as NSString).lastPathComponent }
            }
        }
        XCTAssertEqual(try filenames("hosts"), [["Buttons.swift"], ["Routes.swift", "Escapes.swift"], ["Labels.swift"], ["Escapes.swift", "Labels.swift"], []])
        XCTAssertEqual(try filenames("libraries"), [["UILoomLibrary.swift"], ["UILoomLibrary.swift"], ["Buttons.swift"], [], ["PartialLoomLibrary.swift"]])
    }

    func testCommandCheckShotAllFindPayloadsAndThemeExportRoundTrip() throws {
        let folder = try workspace()
        let cli = LoomDeveloperCommand(currentDirectory: folder)

        _ = try write("broken.loom", "VStack { UnknownView( }\n", to: folder)
        _ = try write("broken.mock.json", #"{"state":{"x":1}}"#, to: folder)
        let brokenCheck = cli.run(["check", "broken.loom", "--json"])
        XCTAssertFalse(brokenCheck.ok)
        XCTAssertTrue(brokenCheck.message.hasPrefix("Checked 0/2 files (1 screens, 1 sidecars), 1 errors, 0 warnings, 1 skipped\n"))
        let brokenIssues = try XCTUnwrap(brokenCheck.payload["issues"] as? [[String: Any]])
        XCTAssertEqual(brokenIssues.count, 2)
        XCTAssertEqual(brokenIssues[0]["severity"] as? String, "error")
        XCTAssertNotNil(brokenIssues[0]["line"] as? Int)
        XCTAssertEqual(brokenIssues[1]["severity"] as? String, "skipped")
        XCTAssertEqual(brokenIssues[1]["message"] as? String, "skipped: broken.loom does not compile")

        let demoScreen = try write("demo.loom", """
        state title = "Hello"
        state count = 0
        VStack { Text(title).id("t") }
        """, to: folder)
        _ = try write("demo.mock.json", """
        {
          "state": {"title": "Base", "count": 1},
          "libraries": {"text.digits": {"reply": {"handler": "done"}}},
          "scenarios": {
            "darkOnly": {"theme": "dark", "state": {"title": "Night"}},
            "second": {"state": {"count": 2}}
          }
        }
        """, to: folder)
        let scenarios = try LoomScenarioFile.load(beside: demoScreen)
        XCTAssertEqual(scenarios.names, ["default", "darkOnly", "second"])
        let darkScenario = try scenarios.resolve("darkOnly")
        XCTAssertEqual(darkScenario.state["title"], .string("Night"))
        XCTAssertEqual(darkScenario.state["count"], .int(1))
        XCTAssertEqual(darkScenario.theme, "dark")
        let secondScenario = try scenarios.resolve("second")
        XCTAssertEqual(secondScenario.state["title"], .string("Base"))
        XCTAssertEqual(secondScenario.state["count"], .int(2))
        let demoDoc = try LoomDeveloperTools().compile(demoScreen)
        XCTAssertNoThrow(try darkScenario.validate(document: demoDoc, registry: LoomLibraries.standard))

        let shotSingle = cli.run(["shot", "demo.loom", "single.png", "--json"])
        XCTAssertTrue(shotSingle.ok)
        XCTAssertEqual(shotSingle.payload["scenario"] as? String, "default")
        XCTAssertEqual(shotSingle.payload["theme"] as? String, "light")
        let singleWidth = try XCTUnwrap(shotSingle.payload["width"] as? Int)
        let singleHeight = try XCTUnwrap(shotSingle.payload["height"] as? Int)
        XCTAssertTrue(shotSingle.message.contains("(\(singleWidth)×\(singleHeight), scenario default, theme light)"))

        let shotAll = cli.run(["shot", "demo.loom", "--all", "shots", "--json"])
        XCTAssertTrue(shotAll.ok)
        let pngs = try XCTUnwrap(shotAll.payload["png"] as? [String])
        XCTAssertEqual(pngs.map { ($0 as NSString).lastPathComponent }, [
            "demo-default.png",
            "demo-default-dark.png",
            "demo-darkOnly.png",
            "demo-second.png",
            "demo-second-dark.png"
        ])

        let repo = try workspace().resolvingSymlinksInPath()
        let loomDir = repo.appendingPathComponent("packages/Demo/Sources/Demo/Loom")
        let stringsDir = repo.appendingPathComponent("Host/en.lproj")
        try FileManager.default.createDirectory(at: loomDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stringsDir, withIntermediateDirectories: true)
        _ = try write("Localizable.strings", #""Demo.Title" = "Catalog Heading";"#, to: stringsDir)
        let l10nScreen = try write("catalog.loom", "import text\nVStack { Text(l10n(\"Demo.Title\")); Text(l10n(\"Demo.Missing\")) }\n", to: loomDir)
        _ = try write("CatalogHost.swift", #"let screen = "catalog""#, to: loomDir.deletingLastPathComponent())
        _ = try write("CatalogLoomLibrary.swift", #"let fn = "text.digits""#, to: loomDir.deletingLastPathComponent())

        let previousProfile = LoomHostProfile.current
        defer { LoomHostProfile.current = previousProfile }
        LoomHostProfile.current = previousProfile.with(tooling: LoomHostTooling(localizationDirectory: "Host", stringsPath: "Host/en.lproj/Localizable.strings", hostSourceDirectories: []))

        let l10nCheck = cli.run(["check", l10nScreen.path, "--repo", repo.path, "--json"])
        XCTAssertFalse(l10nCheck.ok)
        let l10nIssues = try XCTUnwrap(l10nCheck.payload["issues"] as? [[String: Any]])
        XCTAssertEqual(l10nIssues.count, 1)
        XCTAssertEqual(l10nIssues[0]["message"] as? String, "unknown localization key Demo.Missing")
        XCTAssertEqual(l10nIssues[0]["line"] as? Int, 2)

        let findResult = cli.run(["find", "Catalog Heading", "--repo", repo.path, "--json"])
        XCTAssertTrue(findResult.ok)
        XCTAssertTrue(findResult.message.contains("Demo.Title — Catalog Heading"))
        XCTAssertTrue(findResult.message.contains("packages/Demo/Sources/Demo/Loom/catalog.loom"))
        let matches = try XCTUnwrap(findResult.payload["matches"] as? [[String: Any]])
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches[0]["key"] as? String, "Demo.Title")
        let matchedScreens = try XCTUnwrap(matches[0]["screens"] as? [[String: Any]])
        XCTAssertEqual(matchedScreens.count, 1)
        XCTAssertEqual(matchedScreens[0]["id"] as? String, "catalog")
        XCTAssertEqual(matchedScreens[0]["imports"] as? [String], ["text"])
        let matchedHosts = try XCTUnwrap(matchedScreens[0]["hosts"] as? [String])
        XCTAssertEqual(matchedHosts.count, 1)
        XCTAssertTrue(matchedHosts[0].hasSuffix("packages/Demo/Sources/Demo/CatalogHost.swift"))
        let matchedLibraries = try XCTUnwrap(matchedScreens[0]["libraries"] as? [String])
        XCTAssertEqual(matchedLibraries.count, 1)
        XCTAssertTrue(matchedLibraries[0].hasSuffix("packages/Demo/Sources/Demo/CatalogLoomLibrary.swift"))

        let graySpace = CGColorSpaceCreateDeviceGray()
        let grayColor = try XCTUnwrap(CGColor(colorSpace: graySpace, components: [0.5, 0.75]))
        let theme = LoomTheme(
            colors: ["accent": LoomTheme.rgb(0x112233, 1), "gray": grayColor],
            fontSizes: ["body": (14, "regular")],
            isDark: true
        )
        let exported = theme.exported
        XCTAssertEqual(exported["isDark"] as? Bool, true)
        let exportedColors = try XCTUnwrap(exported["colors"] as? [String: String])
        XCTAssertEqual(exportedColors["accent"], "#112233ff")
        XCTAssertNotNil(exportedColors["gray"])
        let reimported = try XCTUnwrap(LoomTheme(exported: exported))
        XCTAssertTrue(reimported.isDark)
        XCTAssertEqual(reimported.fontSizes["body"]?.0, 14)
        XCTAssertEqual(reimported.fontSizes["body"]?.1, "regular")
        XCTAssertNotNil(reimported.colors["accent"])
        XCTAssertNotNil(reimported.colors["gray"])
    }


    func testConstantsAreReadFromSourcesWithCRLFLineEndings() {
        let constants = LoomAgentTools.constants(in: "let inset = 20\r\nlet gap = 8\r\ncomponent Row() { Text(\"a\") }\r\n")
        XCTAssertEqual(constants.map(\.name), ["inset", "gap"])
        XCTAssertEqual(constants.map(\.value), ["20", "8"])
    }
}
