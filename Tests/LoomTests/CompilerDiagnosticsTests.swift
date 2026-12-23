import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class CompilerDiagnosticsTests: XCTestCase {
    func compileError(_ source: String) -> CompileError? {
        do {
            _ = try LoomCompiler.compile(source)
            return nil
        } catch {
            return error as? CompileError
        }
    }

    func testDuplicateAssetAndShaderDeclarationsAreReportedAtTheDeclaration() {
        for declaration in ["voxels a(1)", "pixels a(1)", "shader a \"\"\"\nx\n\"\"\""] {
            let second = declaration.components(separatedBy: "\n").count + 1
            let error = compileError(declaration + "\n" + declaration + "\nText(\"x\")")
            XCTAssertEqual(error?.line, second, "\(declaration): \(error?.message ?? "")")
            XCTAssertEqual(error?.column, 8, declaration)
        }
    }

    func testSyntaxErrorInActionFuncBodyIsReportedWhereItIs() {
        let error = compileError("""
        state n = 0
        state items = [["id": 1, "n": 1]]
        func bump() {
            n += 1
            if n > 3 { n = 0 }
            items[0].n == 1
        }
        Button("x") { bump() }
        """)
        XCTAssertEqual(error?.line, 6)
        XCTAssertEqual(error?.column, 16)
    }

    func testSyntaxErrorDeepInsideNestedActionFuncIsReportedAtItsLine() {
        let error = compileError("""
        state n = 0
        func bump(k) {
            if k > 0 {
                for i in range(k) {
                    n = n + (i *
                }
            }
        }
        Button("x") { bump(2) }
        """)
        XCTAssertEqual(error?.line, 6)
    }

    func testPureAndExpressionFunctionErrorsStillPointInsideTheBody() {
        XCTAssertEqual(compileError("func f(x) {\n    let a = x + 1\n    return a +\n}\nText(\"\\(f(1))\")")?.line, 4)
        XCTAssertEqual(compileError("func f(x) { x + }\nText(\"\\(f(1))\")")?.column, 17)
        XCTAssertEqual(compileError("state n = 0\nfunc f() {\n    let a = 1\n    n = a\n    n = (\n}\nButton(\"x\") { f() }")?.line, 6)
        XCTAssertNil(compileError("func f(x) { x + 1 }\nfunc g(x) {\n    let y = x * 2\n    return y\n}\nText(\"\\(f(1)) \\(g(2))\")"))
    }

    func testDuplicateHandlersAndFunctionsKeepTheirNamespacesAndLocations() throws {
        let pure = "func calculate(value) { value + 1 }"
        let action = "func calculate() { count = count + 1 }"
        let asynchronous = "async func calculate() { emit done() }"
        let regularHandler = "on select() { count = count + 1 }"
        let exclusiveHandler = "exclusive on select() { count = count + 3 }"
        let cases = [
            (pure, pure, "duplicate func calculate", 23),
            (action, pure, "duplicate func calculate", 23),
            (pure, asynchronous, "duplicate func calculate", 24),
            (regularHandler, exclusiveHandler, "duplicate handler select", 23)
        ]
        for (first, duplicate, message, column) in cases {
            let error = try XCTUnwrap(compileError("state count = 0\n\(first)\n\(duplicate)\nText(\"OK\")"))
            XCTAssertEqual(error.message, message)
            XCTAssertEqual(error.line, 3)
            XCTAssertEqual(error.column, column)
        }
        let document = try LoomCompiler.compile("""
        state count = 0
        func calculate(value) { value + 3 }
        on calculate(value) { count = calculate(value) }
        Text("OK")
        """)
        let runtime = LoomRuntime(document: document)
        XCTAssertTrue(runtime.handle("calculate", [.int(5)]))
        XCTAssertEqual(runtime.value(of: "count"), .int(8))
    }

    func testDuplicateCasesAndFieldsAreReportedWhereTheNameIs() {
        let repeatedCase = compileError("enum Tab {\n    all,\n    all\n}\nText(\"\")")
        XCTAssertEqual(repeatedCase?.message, "duplicate case all")
        XCTAssertEqual(repeatedCase?.line, 3)
        XCTAssertEqual(repeatedCase?.column, 5)
        let repeatedField = compileError("type Row {\n    id: int,\n    id: int\n}\nText(\"\")")
        XCTAssertEqual(repeatedField?.message, "duplicate field id")
        XCTAssertEqual(repeatedField?.line, 3)
        XCTAssertEqual(repeatedField?.column, 5)
    }

    func testEventNamesAndTitlesWithInterpolationsAreErrors() throws {
        for word in ["emit", "send"] {
            let error = compileError("state id = 1\nButton(\"Open\") { \(word)(\"open-\\(id)\", id) }")
            XCTAssertEqual(error?.line, 2, word)
            XCTAssertEqual(error?.column, 23, word)
            XCTAssertTrue(error?.message.contains("needs an event name as a string literal") == true, "\(String(describing: error))")
        }
        let title = compileError("state unread = 3\ntitle \"Chats \\(unread)\"\nText(\"\")")
        XCTAssertEqual(title?.line, 2)
        XCTAssertEqual(title?.message, "title is plain text and cannot hold \\(…)")
        XCTAssertNil(compileError("title \"Chats\"\nButton(\"Open\") { emit(\"open\", \"id-\\(1)\") }"))
    }

    func testTypedRecordPresenceKeepsDeterministicDiagnostics() throws {
        let declaration = "type Reading { zeta: int, b: int?, alpha: int, kept: int }\n"
        func source(_ fields: String) -> String {
            declaration + "state reading: Reading = [\(fields)]\nText(\"sample\")"
        }
        XCTAssertNoThrow(try LoomCompiler.compile(source(#""kept": 1, "alpha": 2, "zeta": 3, "b": 4"#)))
        XCTAssertNoThrow(try LoomCompiler.compile(source(#""kept": 1, "alpha": 2, "zeta": 3"#)))
        let missing = try XCTUnwrap(compileError(source(#""kept": 1"#)))
        XCTAssertEqual(missing.message, "missing field alpha on Reading")
        XCTAssertEqual(missing.line, 2)
        XCTAssertEqual(compileError(source(#""kept": 1, "alpha": 2"#))?.message, "missing field zeta on Reading")
        XCTAssertEqual(compileError(source(#""kept": 1, "typo": 4"#))?.message, "unknown field typo on Reading")
        XCTAssertEqual(compileError(source(#""kept": 1, "kept": 4"#))?.message, "duplicate field kept on Reading")
        XCTAssertEqual(compileError(source(#""kept": "four""#))?.message, "expected int, got string")
    }

    func testTypedRecordSpreadChecksMissingRequiredFieldsForLiteralSegments() throws {
        let missing = try XCTUnwrap(compileError("""
        type User { name: string, age: int }
        state u: User = [...["name": "Ada"], "name": "Grace"]
        Text("\\(u.age)")
        """))
        XCTAssertEqual(missing.message, "missing field age on User")
        XCTAssertNoThrow(try LoomCompiler.compile("""
        type User { name: string, age: int }
        state u: User = [...["name": "Ada"], "age": 36]
        Text("\\(u.age)")
        """))
    }

    func testTypedDictionarySpreadChecksEntriesAndAcceptsALeadingLiteral() {
        func source(_ value: String) -> String {
            "state scores: [string: int] = [\"ann\": 1]\non add() { scores = \(value) }\nText(\"\")"
        }
        XCTAssertNil(compileError(source(#"["bob": 2, ...scores]"#)))
        XCTAssertNil(compileError(source(#"[...scores, "bob": 2]"#)))
        XCTAssertEqual(compileError(source(#"[...scores, "bob": "two"]"#))?.message, "expected int, got string")
        let record = "type Pair { ann: int, bob: int }\nstate pair: Pair = [\"ann\": 1, \"bob\": 2]\n"
        XCTAssertNil(compileError(record + source(#"[...pair, "cat": 3]"#)))
    }

    func testForwardingChainsResolvePureFunctionsWithoutPromotingActions() throws {
        let source = #"""
        import probe
        state n = 1
        func begin(value) { second(value) }
        func second(value) { leaf(value) }
        func sibling(value) { leaf(value) }
        func leaf(value) = value * 2
        func host(value) { probe.identity(value) }
        func viaHost(value) { host(value) }
        func update(value) { n = value }
        func viaAction(value) { update(value) }
        on select(value) { viaAction(value) }
        Text("\(begin(n)) \(sibling(n)) \(viaHost(n))")
        """#
        let library = LoomLibrary(name: "probe", summary: "Test functions", functions: [
            LoomFunction("identity", ["value"], kind: .pure, access: .public, summary: "Return the value")
        ])
        let libraries = LoomLibraries([library])
        libraries.implement("probe.identity") { $0.first ?? .null }
        let document = try LoomCompiler.compile(source, libraries: libraries)
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        XCTAssertEqual(runtime.root.style.text, "2 2 1")
        XCTAssertTrue(runtime.handle("select", [.int(4)]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.root.style.text, "8 8 4")
    }

    func testUnresolvedForwardingCyclesRemainActions() throws {
        let source = #"""
        state n = 1
        func a(value) { b(value) }
        func b(value) { a(value) }
        Text("\(a(n))")
        """#
        let error = try XCTUnwrap(compileError(source))
        XCTAssertEqual(error.message, "a is an action function; call it inside an action")
        XCTAssertEqual(error.line, 4)
    }

    func testStateInitialiserOverTheFoldBudgetIsAnError() {
        let error = compileError("""
        state small = map(range(3), i => ["id": i])
        state contacts = map(range(20000), i => ["id": i + 1])
        Text("\\(count(contacts))")
        """)
        XCTAssertEqual(error?.line, 2)
        XCTAssertEqual(error?.message.hasPrefix("state contacts: computing its value when compiling takes more than 100000 evaluation steps"), true)
    }

    func testRecordsOverTheFoldBudgetAreAnErrorAtEveryTrust() {
        let source = "state contacts = map(range(5000), i => [\"id\": i + 1, \"name\": \"N\" + str(i), \"status\": [\"a\", \"b\", \"c\"][i % 3], \"letter\": \"A\"])\nText(\"x\")"
        for trust in [LoomTrust.app, .user, .untrusted] {
            XCTAssertThrowsError(try LoomCompiler.compile(source, trust: trust)) { error in
                XCTAssertEqual((error as? CompileError)?.message.hasPrefix("state contacts: computing its value"), true)
            }
        }
    }

    func testMetaOverTheFoldBudgetIsAnError() {
        let error = compileError("meta rows = map(range(40000), i => [\"id\": i])\nText(\"x\")")
        XCTAssertEqual(error?.message.hasPrefix("meta rows: computing its value"), true)
    }

    func testFoldsUnderTheBudgetAndNullInitialisersStillCompile() throws {
        let document = try LoomCompiler.compile("""
        state rows = map(range(1000), i => ["id": i, "name": "N" + str(i)])
        state missing = first([])
        state plain = 3
        Text("\\(count(rows))")
        """)
        XCTAssertEqual(document.state[0].initial.asList?.count, 1000)
        XCTAssertEqual(document.state[1].initial, .null)
        XCTAssertEqual(document.state[2].initial, .int(3))
    }

    func testUnknownActionModifiersAreErrors() {
        let scroll = compileError("state y = 0\nScrollView { Text(\"a\") }.onScrollGeometryChange { y = 1 }")
        XCTAssertEqual(scroll?.line, 2)
        XCTAssertEqual(scroll?.message.hasPrefix("unknown action modifier .onScrollGeometryChange: bind the offset with ScrollView(offset: $y)"), true)
        XCTAssertEqual(scroll?.message.hasSuffix("(`loomc docs onScrollGeometryChange`)"), true)
        XCTAssertEqual(compileError("state y = 0\nText(\"x\").task { y = 5 }")?.message.hasPrefix("unknown action modifier .task: a document has no appear"), true)
        XCTAssertEqual(compileError("state y = 0\nText(\"x\").onTapp { y = 5 }")?.message.hasPrefix("unknown action modifier .onTapp (did you mean .onTap?)"), true)
        XCTAssertEqual(compileError("state y = 0\nText(\"x\").banana { y = 5 }")?.message.hasPrefix("unknown action modifier .banana; a block goes on .onTap"), true)
        XCTAssertEqual(compileError("state y = 0\nButton(\"x\", onScrollGeometryChange: { y = 2 })")?.message.hasPrefix("unknown action argument onScrollGeometryChange: bind the offset"), true)
        XCTAssertNil(compileError("state y = 0\nVStack { Button(\"x\", action: { y = 2 }); Text(\"t\").onTap { y = 1 }.onMenu { y = 2 }.onLongPress { y = 3 } }"))
    }

    func testANonConstantInitialiserKeepsItsMessage() {
        XCTAssertEqual(compileError("state a = 1\nstate b = a + 1\nText(\"x\")")?.message, "state b needs a constant initial value")
    }

    func testAViewLetOverTheFoldBudgetIsEvaluatedAtRunTime() throws {
        let document = try LoomCompiler.compile("""
        VStack {
            let total = count(map(range(20000), i => ["id": i]))
            Text("\\(total)").id("total")
        }
        """)
        let runtime = LoomRuntime(document: document, initialState: [:], trust: .app)
        _ = runtime.flush()
        var texts: [String] = []
        runtime.root?.forEachDescendant { if $0.style.id == "total" { texts.append($0.style.text) } }
        XCTAssertEqual(texts, ["20000"])
    }

    let theme = LoomThemeVocabulary(colors: ["accent", "background", "card", "secondary", "text", "clear"], fonts: ["body", "title", "largeTitle"])

    func warnings(_ source: String, theme: LoomThemeVocabulary?) throws -> [CompileError] {
        var found: [CompileError] = []
        _ = try LoomCompiler.compile(source, theme: theme, warnings: { found.append($0) })
        return found
    }

    func testUnknownColourTokensAndFontStylesAreStrictWarnings() throws {
        let found = try warnings("""
        state on = false
        VStack {
            Text("a").color(.nonexistentToken).background(on ? .card : .bacground)
            Text("b").font(.hugeTitle)
            Text("c", color: .secondry)
        }
        """, theme: theme)
        XCTAssertEqual(found.map(\.line), [3, 3, 4, 5])
        XCTAssertTrue(found.allSatisfy(\.strict))
        XCTAssertEqual(found[0].message.hasPrefix("unknown colour token .nonexistentToken; the theme's colour tokens: accent, background"), true)
        XCTAssertEqual(found[1].message, "unknown colour token .bacground (did you mean .background?)")
        XCTAssertEqual(found[2].message.hasPrefix("unknown font style .hugeTitle (did you mean .largeTitle?)"), true)
        XCTAssertEqual(found[3].message, "unknown colour token .secondry (did you mean .secondary?)")
    }

    func testColorArgumentsRejectActionBlocksAtTheModifier() throws {
        for (name, arguments) in [
            ("background", ".accent, opacity: {}"),
            ("color", ".text, alpha: {}"),
            ("tint", "light: {}, dark: .accent"),
            ("border", "light: .text, dark: {}, width: 1")
        ] {
            let error = try XCTUnwrap(compileError("VStack {\n    Rect().\(name)(\(arguments))\n}"))
            XCTAssertEqual(error.line, 2)
            XCTAssertEqual(error.column, 12)
            XCTAssertTrue(error.message.hasPrefix("unknown action modifier .\(name)"), error.message)
        }
    }

    func testCommonModifierArgumentsKeepTheirOrderAndMeaning() throws {
        let doc = try LoomCompiler.compile("""
        state label = "ready"
        Text(label).frame(80).frame(width: 120, height: 40)
            .padding(h: 8, bottom: 2).margin(left: 4).offset(x: 1, y: -1)
            .font(size: 14, weight: .medium).lineLimit(1).fillWidth().pixelCenter()
            .accessibility(label: label, value: "one", role: .button, help: "tap", selected: true, unclippedFrame: true)
            .onTap(exclusive: true) { label = "done" }.id("button")
        """)
        let node = try XCTUnwrap(doc.nodes.first(where: { $0.kind == .text }))
        XCTAssertEqual(node.props.map(\.key), [
            .text, .width, .height, .paddingH, .paddingBottom, .marginLeading, .offsetX, .offsetY,
            .fontSize, .fontWeight, .lineLimit, .maxWidth, .pixelCenter, .accessibilityLabel,
            .accessibilityValue, .accessibilityRole, .accessibilityHelp, .accessibilitySelected,
            .accessibilityUnclippedFrame, .onTap, .id
        ])
        XCTAssertEqual(node.prop(.width), .constant(120))
        XCTAssertEqual(node.prop(.maxWidth), .constant("infinity"))
        XCTAssertEqual(node.prop(.accessibilityLabel), node.prop(.text))
        XCTAssertEqual(node.prop(.accessibilityHelp), .constant("tap"))
        guard case let .action(index)? = node.prop(.onTap) else { return XCTFail() }
        XCTAssertTrue(doc.actions[Int(index)].exclusive)
        XCTAssertNotNil(compileError("Rect().frame(10, 20)"))
        XCTAssertNotNil(compileError("Rect().accessibility(hint: true)"))
        XCTAssertNotNil(compileError("Rect().padding(width: 1)"))
    }

    func testComponentLabelsReserveTheirParametersBeforePositionalArguments() throws {
        let definition = """
        component Pair(left, right, suffix = left + right) {
            Text(left + "/" + right + "/" + suffix)
        }
        """
        let doc = try LoomCompiler.compile(definition + """

        VStack {
            Pair("R", left: "L")
            Pair(right: "B", "A", "C")
            Pair("X", suffix: "!", "Y")
        }
        """)
        XCTAssertEqual(LoomRuntime(document: doc).root.children.map(\.style.text), ["L/R/LR", "A/B/C", "X/Y/!"])
        for (call, message) in [
            ("Pair(left: 1, left: 2)", "duplicate argument left"),
            ("Pair(bad: 1, bad: 2)", "unknown parameter bad for Pair"),
            ("Pair(left: {})", "parameter left needs a value"),
            ("Pair({}, right: 2)", "missing argument left for Pair"),
            ("Pair(1, 2, 3, 4)", "too many arguments for Pair")
        ] {
            XCTAssertEqual(compileError(definition + "\n" + call)?.message, message)
        }
    }

    func testSingleViewCanExpandToSeveralChildrenOrNone() throws {
        let doc = try LoomCompiler.compile("""
        component Pair(label) {
            Text(label).frame(width: 22, height: 16).padding(h: 2, v: 3)
            Text("suffix")
        }
        VStack {
            HStack { Pair("first") }
            HStack {
                Text("before")
                Pair("middle")
                Text("after")
            }
            HStack { if false { Pair("unused") } }
            Button("tap") {}
        }
        """)
        let root = try XCTUnwrap(LoomRuntime(document: doc).root)
        XCTAssertEqual(root.children.map { $0.children.map(\.style.text) }, [
            ["first", "suffix"], ["before", "middle", "suffix", "after"], [], ["tap"]
        ])
        XCTAssertEqual(root.children.first?.children.first?.style.width, 22)
        XCTAssertNotNil(compileError("VStack { let unused = undeclared }"))
    }

    func testKnownTokensShadesHexAndOpacityPass() throws {
        let found = try warnings("""
        VStack {
            Text("a").color(.accent, opacity: 0.5).background("#fff|#000").tint(.accent.darker).font(.title)
            Rect().fill(.clear).border(.card, width: 1).background("#11223344").tint("text|none")
        }
        """, theme: theme)
        XCTAssertEqual(found.map(\.message), [])
    }

    func testThemeWarningsKeepDistinctTokensAndSourceLocations() throws {
        let found = try warnings("""
        component Label(token) {
            Text("status").color(token)
        }
        VStack {
            Label(token: .secondry)
            Label(token: .accent)
            Label(token: .bacground)
            Label(token: .secondry)
            Text("separate site").color(.secondry)
        }
        """, theme: theme)
        XCTAssertEqual(found.map(\.line), [2, 2, 9])
        XCTAssertEqual(found.map(\.message), [
            "unknown colour token .secondry (did you mean .secondary?)",
            "unknown colour token .bacground (did you mean .background?)",
            "unknown colour token .secondry (did you mean .secondary?)",
        ])
        XCTAssertTrue(found.allSatisfy(\.strict))
    }

    func testErrorsNameImportedTypesAsTheyAreDeclared() {
        let module = """
        type Item { label: string }
        enum Tab { all, open(int) }
        func show(item: Item) -> string = item.label
        func draft() -> Item = ["label": "a"]
        component Row(item: Item) { Text(item.label) }
        component Broken(item: Item) { Text(item.title) }
        """
        for (view, message) in [
            ("Text(show([\"title\": \"a\"]))", "unknown field title on Item"),
            ("Text(show(1))", "expected Item, got int"),
            ("VStack { Row(item: [:]) }", "missing field label on Item"),
            ("VStack { Broken(item: [\"label\": \"a\"]) }", "unknown field title on Item"),
            ("Text(Tab.closed)", "unknown case closed on Tab"),
            ("Text(Tab.open)", "Tab.open requires a payload"),
            ("Text(Tab.from(1, 2))", "Tab.from takes one string argument"),
            ("Text(other.show(draft()))", "expected Item, got a different Item"),
        ] {
            let imports = "import \"./kit.loom\"\nimport other from \"./other.loom\"\n"
            XCTAssertThrowsError(try LoomCompiler.compile(imports + view, modules: { path, _ in
                LoomModuleSource(id: path, text: module)
            }), view) { error in
                XCTAssertEqual((error as? CompileError)?.message, message)
            }
        }
    }

    func testThemeWarningsKeepDistinctModuleSites() throws {
        let source = #"""
        import left from "./left.loom"
        import right from "./right.loom"
        VStack { left.Badge(); left.Badge(); right.Badge() }
        """#
        var found: [CompileError] = []
        _ = try LoomCompiler.compile(source, modules: { path, _ in
            LoomModuleSource(id: path, text: #"export component Badge() { Text("Open").font(.hugeTitle) }"#)
        }, theme: theme, warnings: { found.append($0) })
        XCTAssertEqual(found.map(\.file), ["./left.loom", "./right.loom"])
        XCTAssertEqual(found.map(\.line), [1, 1])
        XCTAssertTrue(found.allSatisfy { $0.strict && $0.message.hasPrefix("unknown font style .hugeTitle") })
    }

    func testMalformedHexIsReportedWithoutAVocabulary() throws {
        let found = try warnings("VStack {\n    Rect().fill(\"#12345\")\n    Text(\"x\").color(.anything).font(.anything)\n}", theme: nil)
        XCTAssertEqual(found.map(\.line), [2])
        XCTAssertEqual(found.first?.message.hasPrefix("malformed colour \"#12345\""), true)
        XCTAssertEqual(found.first?.strict, true)
    }

    func testThemeLintDoesNotChangeTheBytecode() throws {
        let source = "VStack { Text(\"a\").color(.nonexistentToken).font(.hugeTitle) }"
        let plain = try LoomCompiler.compile(source).encoded()
        let linted = try LoomCompiler.compile(source, theme: theme, warnings: { _ in }).encoded()
        XCTAssertEqual(plain, linted)
    }

    func testAnErrorInsideInterpolationReportsItsOwnLineAndColumn() {
        let error = compileError("state a = 1\n\nVStack {\n    Text(\"x \\(a) and \\(nosuch)\")\n}")
        XCTAssertEqual(error?.message, "unknown name nosuch")
        XCTAssertEqual(error?.line, 4)
        XCTAssertEqual(error?.column, 24)
    }

    func testAnErrorInAMultilineInterpolationCountsLines() {
        let error = compileError("VStack {\n    Text(\"\\(1 +\n        missing)\")\n}")
        XCTAssertEqual(error?.line, 3)
        XCTAssertEqual(error?.column, 9)
    }

    func testAMalformedInterpolationPointsInsideTheString() {
        let error = compileError("VStack {\n    Text(\"\\(1 2)\")\n}")
        XCTAssertEqual(error?.line, 2)
        XCTAssertEqual(error?.column, 15)
    }

    func testAMethodCallErrorPointsAtTheMethodName() {
        let error = compileError("state items = [1, 2]\nVStack {\n    let rest = items.removeAt()\n    Text(\"x\")\n}")
        XCTAssertEqual(error?.message, "removeAt takes a list and an index")
        XCTAssertEqual(error?.line, 3)
        XCTAssertEqual(error?.column, 22)
    }

    func testBuiltinsRejectAWrongNumberOfArguments() {
        let cases = [
            ("round(1.234, 2)", "round takes one argument"),
            ("sha256()", "sha256 takes one argument"),
            ("formatCurrency(5, \"USD\", \"ru\")", "formatCurrency takes an amount and a currency code"),
            ("split(\"a,b\")", "split takes two arguments"),
            ("clamp(5, 10)", "clamp takes three arguments"),
            ("formatNumber(1.5, 2, \"ru\")", "formatNumber takes one or two arguments"),
            ("substring(\"abc\")", "substring takes two or three arguments"),
            ("hsl(120, 100)", "hsl takes a hue, a saturation, a lightness and an optional alpha"),
            ("len([1], 2)", "len takes one argument"),
        ]
        for (call, message) in cases {
            XCTAssertEqual(compileError("state out = nil\non run { out = \(call) }\nText(\"\")")?.message, message, call)
        }
        let method = compileError("state price = 1.234\nVStack {\n    Text(str(price.round(2)))\n}")
        XCTAssertEqual(method?.message, "round takes one argument")
        XCTAssertEqual(method?.line, 3)
    }

    func testBuiltinsKeepOptionalArgumentsAndDocumentFunctionsWithTheSameName() {
        for call in ["join([1, 2])", "join([1, 2], \"-\")", "sort([2, 1])", "sort([[\"n\": 1]], \"n\")", "sum([1, 2])", "sum([[\"n\": 1]], \"n\")",
                     "range(3)", "range(1, 3)", "random(1)", "random(1, 5)", "fixed(1.5)", "fixed(1.5, 2)", "formatNumber(1.5)", "formatDuration(5, \"full\")",
                     "slice([1, 2], 1)", "slice([1, 2], 0, 1)", "substring(\"abc\", 1)", "padStart(\"7\", 2)", "padEnd(\"7\", 2, \"0\")",
                     "hsl(1, 2, 3)", "hsla(1, 2, 3, 0.5)", "count([1, 2], x => x > 1)", "first([1, 2], x => x > 1)", "min(1, 2, 3)", "max([1, 2])"] {
            XCTAssertNil(compileError("state out = nil\non run { out = \(call) }\nText(\"\")"), call)
        }
        XCTAssertNil(compileError("state x = 5\nfunc clamp(v) = min(10, max(0, v))\nText(str(clamp(x)))"))
    }

    func testCastsTopLevelLetsAndTwoBlockButtonsGetHints() {
        XCTAssertEqual(compileError("state s = 1\nProgress(Double(s) / 3.0)")?.message.hasPrefix("unknown function Double. Numbers need no casts: / is real division"), true)
        XCTAssertEqual(compileError("Text(String(3))")?.message, "unknown function String. Use str(x) or \"\\(x)\"")
        XCTAssertEqual(compileError("Text(nosuch(3))")?.message, "unknown function nosuch")
        XCTAssertEqual(compileError("state a = 1\nlet valid = a > 0\nText(\"x\")")?.message,
                       "state valid needs a constant initial value. A top-level let is a state slot; to compute a value from state, move the let inside the root view, where it is a local")
        let button = compileError("state on = false\nVStack {\n    Button { on.toggle() } { Text(\"x\") }\n}")
        XCTAssertEqual(button?.message, "Button takes (\"title\") { actions } or { label views }.onTap { actions }, not two blocks")
        XCTAssertEqual(button?.line, 3)
        XCTAssertEqual(compileError("VStack { Text(\"a\") } { Text(\"b\") }")?.message, "VStack takes one { … } block")
    }

    func testAQuotedStringWithAnUnknownEscapeIsAWarning() throws {
        var found: [CompileError] = []
        let source = """
        Text("a\\rb")
        Text("tab\\t line\\n")
        Text("quote \\" slash \\\\ dot \\.")
        Text("interpolated \\(1 + 1)")
        Text("nested \\(replace("a", "\\r", "b"))")
        """
        let plain = try LoomCompiler.compile(source).encoded()
        let linted = try LoomCompiler.compile(source, warnings: { found.append($0) }).encoded()
        XCTAssertEqual(plain, linted)
        XCTAssertEqual(found.map(\.line), [1, 5])
        XCTAssertEqual(found.first?.message, "\\r is not a string escape: the backslash is dropped and the text keeps \"r\". For a regular expression write \\\\r; for a character by its code use fromCodepoints([114])")
        XCTAssertEqual(found.last?.message, found.first?.message)
        XCTAssertEqual(found.last?.column, 30)
        XCTAssertFalse(found.contains(where: \.strict))
    }

    func testAnUnknownEscapeInAModuleIsAWarning() {
        var found: [CompileError] = []
        let source = """
        let digits = "\\d+"
        func isPrice(text) = regexMatches(text, "^\\(digits) \\u{20AC}$")
        """
        XCTAssertThrowsError(try LoomCompiler.compile(source, warnings: { found.append($0) })) { error in
            XCTAssertEqual((error as? CompileError)?.message, "no views")
        }
        XCTAssertEqual(found.map(\.line), [1, 2])
        XCTAssertEqual(found.map { $0.message.prefix(2) }, ["\\d", "\\u"])
    }

    func testAnUnknownEscapeInAFunctionBodyIsReportedOnce() throws {
        var found: [CompileError] = []
        let source = """
        state status = ""
        func save(text) {
            let order = "Order \\(regexExtract(text, "\\d+"))"
            status = order
        }
        func update(text) {
            if status != "Order \\(regexExtract(text, "\\w+"))" { save(text) }
        }
        func suffix(text) { trim("\\(regexExtract(text, "\\s.+"))") }
        func unit(text) { return "\\(regexExtract(text, "\\D+"))" }
        Button(suffix(unit(status))) { update("No. 42") }
        """
        _ = try LoomCompiler.compile(source, warnings: { found.append($0) })
        XCTAssertEqual(found.map(\.line), [3, 7, 9, 10])
        XCTAssertEqual(found.map { $0.message.prefix(2) }, ["\\d", "\\w", "\\s", "\\D"])
    }

    func testATextTransitionOutsideATextIsAWarning() throws {
        var found: [CompileError] = []
        let source = """
        state on = false
        VStack {
            Button(on ? "Following" : "Follow") { on.toggle() }.contentTransition("textMorph")
            Button { Text(on ? "On" : "Off").contentTransition("textMorph") }.onTap { on.toggle() }
            HStack { Text(on ? "a" : "b") }.contentTransition("pushUp")
            VStack { if on { Text("x") } }.contentTransition("fade")
        }
        """
        let plain = try LoomCompiler.compile(source).encoded()
        let linted = try LoomCompiler.compile(source, warnings: { found.append($0) }).encoded()
        XCTAssertEqual(plain, linted)
        XCTAssertEqual(found.map(\.line), [3, 5])
        XCTAssertEqual(found.first?.message.hasPrefix(".contentTransition(\"textMorph\") on Button(\"title\") does nothing"), true)
        XCTAssertEqual(found.last?.message.hasPrefix(".contentTransition(\"pushUp\") animates the string of a Text; on HStack"), true)
        XCTAssertFalse(found.contains(where: \.strict))
    }

    func testATitledButtonWhoseTitleMatchesItsFillIsAWarning() throws {
        var found: [CompileError] = []
        let source = """
        state on = false
        VStack {
            Button("Save") { on.toggle() }
            Button("Update") { on.toggle() }.font(size: 11).color(.accent).padding(10)
            Button("Plain") { on.toggle() }.color(.accent).background(.clear)
            Button("Tab") { on.toggle() }.color(on ? .accentText : .secondary).background(on ? .accent : "")
            Button("Same") { on.toggle() }.color(.red).background(.red)
            Button("Cleared") { on.toggle() }.background("").color(.accent)
            Button { Text("Label").color(.accent) }.onTap { on.toggle() }
        }
        """
        let plain = try LoomCompiler.compile(source).encoded()
        let linted = try LoomCompiler.compile(source, warnings: { found.append($0) }).encoded()
        XCTAssertEqual(plain, linted)
        XCTAssertEqual(found.map(\.line), [4, 7])
        XCTAssertEqual(found.first?.message, "Button(\"title\") draws its title in .accent on a .accent fill, so the title is invisible. A title-form Button is filled with .accent by default; a plain text button is .background(.clear).color(.accent).")
        XCTAssertEqual(found.last?.message, "Button(\"title\") draws its title in .red on a .red fill, so the title is invisible.")
        XCTAssertFalse(found.contains(where: \.strict))
    }

    func testTitledButtonInkUsesTheLastForegroundAndBackgroundAliases() throws {
        let source = """
        VStack {
            Button("Hidden title") {}.foreground(.accent)
            Button("Hidden fill") {}.fill(.accentText)
            Button("Visible title") {}.color(.accent).foreground(.accentText)
            Button("Visible fill") {}.foreground(.accent).background(.accent).fill(.clear)
            Button("Hidden again") {}.foreground(.accentText).color(.accent)
        }
        """
        var found: [CompileError] = []
        let document = try LoomCompiler.compile(source, warnings: { found.append($0) })
        XCTAssertEqual(found.map(\.line), [2, 3, 6])
        XCTAssertEqual(document.encoded(), try LoomCompiler.compile(source).encoded())
    }

    func testATintedOrThemedButtonFillIsNoInvisibleTitleWarning() throws {
        let source = """
        VStack {
            Button("Tinted") {}.color(.accent).background(.accent, opacity: 0.12)
            Button("Themed") {}.color(.white).background(light: .white, dark: .accent)
            Button("Hidden") {}.color(.accent)
        }
        """
        var found: [CompileError] = []
        _ = try LoomCompiler.compile(source, warnings: { found.append($0) })
        XCTAssertEqual(found.map(\.line), [4])
    }

    func testModifierWarningOrderAndOutputWithAndWithoutSourceMaps() throws {
        let source = """
        state on = true
        component Badge(on) { if on { Text("A") } }
        VStack {
            Button("Save") { on.toggle() }.color(.accent)
                .frame(width: 90).padding(4)
                .contentTransition("textMorph")
            Badge(on: on)
                .frame(width: 20).padding(4)
                .color("#12345")
        }
        """
        var warnings: [CompileError] = []
        var mappedWarnings: [CompileError] = []
        let plain = try LoomCompiler.compile(source).encoded()
        let linted = try LoomCompiler.compile(source, warnings: { warnings.append($0) })
        let mapped = try LoomCompiler.compileWithSourceMap(source)
        let mappedLinted = try LoomCompiler.compileWithSourceMap(source, warnings: { mappedWarnings.append($0) })

        XCTAssertEqual(warnings.map(\.line), [5, 4, 6, 8, 9, 7])
        XCTAssertEqual(warnings.filter(\.strict).map(\.line), [9])
        XCTAssertEqual(mappedWarnings.map(\.description), warnings.map(\.description))
        XCTAssertEqual(mappedWarnings.map(\.strict), warnings.map(\.strict))
        XCTAssertEqual(linted.encoded(), plain)
        XCTAssertEqual(mapped.document.encoded(), plain)
        XCTAssertEqual(mappedLinted.document.encoded(), plain)
        XCTAssertFalse(mapped.sourceMap.isEmpty)
        XCTAssertEqual(mappedLinted.sourceMap, mapped.sourceMap)
    }

    func testInterpolationMarkersPreserveLiteralAndDynamicText() throws {
        let cases = [
            (#"Text("🌙 é \\(name)")"#, "🌙 é \\(name)", "🌙 é \\(name)"),
            (#"Text("🌙 \(name)·\(name)")"#, "🌙 A·A", "🌙 B·B"),
            ("Text(\"x\u{2}y\")", "x\u{2}y", "x\u{2}y"),
            ("Text(\"x\u{1}name\u{2}y\")", "xAy", "xBy"),
            ("Text(\"\"\"x\u{1}name\u{2}y\"\"\")", "x name y", "x name y")
        ]
        for (view, initial, updated) in cases {
            let document = try LoomCompiler.compile("state name = \"A\"\n" + view)
            let runtime = LoomRuntime(document: try Document(data: document.encoded()))
            XCTAssertEqual(runtime.root.style.text, initial, view)
            runtime.set("name", "B")
            runtime.flush()
            XCTAssertEqual(runtime.root.style.text, updated, view)
        }
    }

    func testInterpolationParsesParenthesesInStringsAndComments() throws {
        let control = #"Text("Control \(1 + (2 * 3))")"#
        XCTAssertEqual(LoomRuntime(document: try LoomCompiler.compile(control)).root.style.text, "Control 7")
        let cases = [
            (#"Text("Status: \(str(")")) / \(str("("))")"#, "Status: ) / ("),
            (#"Text("Status: \(str("say \"(ready\""))")"#, "Status: say \"(ready\""),
            (#"Text("Count: \(1 /* ) */ + 2)")"#, "Count: 3"),
            (#"Text("Outer \("inner \(str(")"))")")"#, "Outer inner )"),
            ("Text(\"Count: \\(1 // )\r\n + 2)\")", "Count: 3"),
        ]
        for (source, expected) in cases {
            do {
                let document = try LoomCompiler.compile(source)
                XCTAssertEqual(LoomRuntime(document: document).root.style.text, expected, source)
            } catch {
                XCTFail("\(source) failed with \(error)")
            }
        }
    }

    func testPathStrokeTakesOnlyTrimBounds() throws {
        for source in [
            #"Path("M0 0 L10 10").stroke(color(.secondary), width: 2, cap: "round")"#,
            #"Path("M0 0 L10 10").stroke(.secondary)"#,
            ##"Path("M0 0 L10 10").stroke("#ff0000")"##,
            #"Path("M0 0 L10 10").stroke(start: 0, width: 2)"#,
        ] {
            XCTAssertTrue(compileError(source)?.message.contains(".border(color, width)") == true, source)
        }
        for source in [
            #"Path("M0 0 L10 10").border(.secondary, 2).stroke(start: 0, end: 0.5).lineCap("round")"#,
            #"Path("M0 0 L10 10").border(.secondary, 2).stroke(0.5)"#,
        ] {
            XCTAssertNoThrow(try LoomCompiler.compile(source), source)
        }
    }

    func testNullParametersAndLocalsSatisfyOptionalTypes() throws {
        let caption = "func caption(note: string?) -> string = note ?? \"none\"\n"
        for source in [
            "component Row(note = null) { Text(caption(note)) }\nVStack { Row() }",
            "component Row(note = null) {\n    let n: string? = note\n    Text(caption(n))\n}\nVStack { Row() }",
            "VStack {\n    let n = null\n    Text(caption(n))\n}",
        ] {
            let document = try LoomCompiler.compile(caption + source)
            XCTAssertEqual(LoomRuntime(document: document).root.children.map(\.style.text), ["none"], source)
        }
    }

    func testAVarThatStartsAsNilCanHoldATypedValueLater() throws {
        for loop in ["if found { name = \"Ada\" }", "for item in [\"Bo\", \"Ada\"] { name = item }"] {
            let runtime = LoomRuntime(document: try LoomCompiler.compile("""
            state title: string = ""
            state found = true
            on go() {
                var name = nil
                \(loop)
                title = name
            }
            Text(title)
            """))
            XCTAssertTrue(runtime.handle("go"))
            XCTAssertEqual(runtime.value(of: "title"), .string("Ada"), loop)
        }
        XCTAssertEqual(compileError("state title: string = \"\"\nButton(\"Go\") {\n    let name = nil\n    title = name\n}")?.message, "expected string, got nil")
    }

    func testNullDefaultIsRejectedForNonOptionalType() {
        let error = compileError("""
        func caption(note: string) -> string = note
        component Row(note = null) { Text(caption(note)) }
        VStack { Row() }
        """)
        XCTAssertEqual(error?.message, "expected string, got nil")
    }

    func testUnknownComponentParameterTypeIsReportedAtTheComponent() {
        let error = compileError("""
        state n = 0
        component Row(item: Itme) { Text("x") }
        VStack { Row(item: "a") }
        """)
        XCTAssertEqual(error?.message, "unknown type Itme")
        XCTAssertEqual(error?.line, 2)
        XCTAssertEqual(error?.column, 11)
    }

    func testErrorsInImportedDeclarationsNameTheModuleFile() {
        func location(_ module: String, _ screen: String) -> String {
            var found = ""
            XCTAssertThrowsError(try LoomCompiler.compile("import \"./n.loom\"\n" + screen, modules: { _, _ in
                LoomModuleSource(id: "/modules/n.loom", text: module)
            })) { error in
                let failure = error as? CompileError
                found = "\(failure?.file ?? "screen"):\(failure?.line ?? 0)"
            }
            return found
        }
        XCTAssertEqual(location("component Head {\n  Text(missingName)\n}", "VStack { Head() }"), "/modules/n.loom:2")
        XCTAssertEqual(location("component Head {\n  let n: number = \"a\"\n  Text(n)\n}", "VStack { Head() }"), "/modules/n.loom:2")
        XCTAssertEqual(location("component Head(n: number = \"a\") {\n  Text(n)\n}", "VStack { Head() }"), "screen:2")
        XCTAssertEqual(location("func label(x) =\n  x + missingName", "Text(label(1))"), "/modules/n.loom:2")
        XCTAssertEqual(location("let title =\n  missingName", "Text(title)"), "/modules/n.loom:2")
        XCTAssertEqual(location("component Head(title) { Text(title) }", "Head(title: missingName)"), "screen:2")
        XCTAssertEqual(location("component Card { VStack { content } }", "Card {\n  Text(missingName)\n}"), "screen:3")
        XCTAssertEqual(location("func label(x) =\n  max(missingName, x)", "func local(x) = label(x)\nText(str(local(1)))"), "/modules/n.loom:2")
        XCTAssertEqual(location("let title =\n  missingName", "func local(x) = [x, title]\nText(str(local(1)))"), "/modules/n.loom:2")
        XCTAssertEqual(location("func call(f: fn, x: number) =\n  f(x) + missingName", "Text(str(call(y => y, 1)))"), "/modules/n.loom:2")
        XCTAssertEqual(location("component Head(item) { Text(item.name) }", "Head(item: [\"name\": missingName])"), "screen:2")
        XCTAssertEqual(location("component Head(items) { Text(items[0]) }", "Head(items: [missingName])"), "screen:2")
        XCTAssertEqual(location("\ncomponent Head(item: Itme) { Text(\"x\") }", "VStack { Head(item: 1) }"), "/modules/n.loom:2")
        XCTAssertEqual(location("\nfunc label(x: Itme) = x", "Text(label(1))"), "/modules/n.loom:2")
        XCTAssertEqual(location("\ntype Row { item: Itme }", "Text(\"x\")"), "/modules/n.loom:2")
        XCTAssertEqual(location("\nenum Pick { one(Itme) }", "Text(\"x\")"), "/modules/n.loom:2")
    }

    func testLongChainsOfPureReturnsAreRefused() {
        let chain = (0..<20_000).map { "  if x == \($0) { return \($0) }\n" }.joined()
        XCTAssertThrowsError(try LoomCompiler.compile("func f(x) {\n" + chain + "  return 0\n}\nText(str(f(1)))")) { error in
            XCTAssertEqual((error as? CompileError)?.message, "more than 1024 chained returns in one function")
        }
        let short = (0..<200).map { "  if x == \($0) { return \($0) }\n" }.joined()
        XCTAssertNoThrow(try LoomCompiler.compile("func f(x) {\n" + short + "  return 0\n}\nText(str(f(1)))"))
    }

    func testNavGridShapesMustBeAListOfShapes() {
        let error = compileError("Scene3D { NavGrid(size: [10, 10], blocked: [1, 2, 0.5]) }")
        XCTAssertTrue(error?.message.contains("list of shapes") == true, "\(String(describing: error))")
        XCTAssertNil(compileError("Scene3D { NavGrid(size: [10, 10], blocked: [[1, 2, 0.5]]) }"))
    }

    func testNavGridRefusesASingleValueInPlaceOfAList() {
        for (argument, message) in [("size: 10", "NavGrid(size:)"), ("size: [10, 10], origin: 3", "NavGrid(origin:)"),
                                    ("size: [10, 10], blocked: 5", "NavGrid(blocked:)"), ("size: [10, 10], open: [\"x\": 1, \"z\": 2, \"r\": 1]", "NavGrid(open:)")] {
            let error = compileError("Scene3D { NavGrid(\(argument)) }")
            XCTAssertTrue(error?.message.contains(message) == true, "\(argument): \(String(describing: error))")
        }
        XCTAssertNil(compileError("Scene3D { NavGrid(size: [10, 10], origin: nil, blocked: nil) }"))
        XCTAssertNil(compileError("state walls = [[1, 2, 0.5]]\nScene3D { NavGrid(size: [10, 10], blocked: walls) }"))
    }
}
