import XCTest
import LoomCore
@testable import LoomCompiler

final class CompilerDocAndSyntaxTests: XCTestCase {
    func testTilemapRowsPreserveBlankLinesAndMarkersWithCRLF() throws {
        let source = #"""
        tilemap level(tileset: "tiles.png", tile: [8, 8], columns: 1, legend: ["#": 0], markers: ["P": "player"], data: """
        #.

        .P
        """)
        Tilemap("level")
        """#
        for ending in ["\n", "\r\n"] {
            let document = try LoomCompiler.compile(source.replacingOccurrences(of: "\n", with: ending))
            let prop = try XCTUnwrap(document.nodes.flatMap(\.props).first { $0.key == .game })
            guard case let .constant(.record(game)) = prop.value else { return XCTFail("expected tilemap") }
            let map = try XCTUnwrap(LoomGameValues.tilemap(game["map"])).map
            XCTAssertEqual(map.width, 2)
            XCTAssertEqual(map.height, 3)
            XCTAssertEqual(map.layers.first?.gids, [1, 0, 0, 0, 0, 0])
            XCTAssertEqual(map.objects.first?.x, 8)
            XCTAssertEqual(map.objects.first?.y, 16)
        }
    }

    func testTilemapLayersKeepTheirBlankEdgeRows() throws {
        let document = try LoomCompiler.compile(#"""
        tilemap level(tileset: "tiles.png", tile: [8, 8], columns: 1, legend: ["#": 0], markers: ["P": "player"], layers: ["back": """
        ##
        ##
        ##
        """, "front": """

        P#

        """])
        Tilemap("level")
        """#)
        let prop = try XCTUnwrap(document.nodes.flatMap(\.props).first { $0.key == .game })
        guard case let .constant(.record(game)) = prop.value else { return XCTFail("expected tilemap") }
        let map = try XCTUnwrap(LoomGameValues.tilemap(game["map"])).map
        XCTAssertEqual(map.width, 2)
        XCTAssertEqual(map.height, 3)
        let front = try XCTUnwrap(map.layers.first { $0.name == "front" })
        XCTAssertEqual(front.gids, [0, 0, 0, 1, 0, 0])
        XCTAssertEqual(map.objects.count, 1)
        XCTAssertEqual(map.objects[0].x, 0)
        XCTAssertEqual(map.objects[0].y, 8)
    }

    func testTilemapDropsTheIndentedLineOfTheClosingQuotes() throws {
        for (last, height) in [("", 3), ("  ", 3), ("\n  ", 4)] {
            let document = try LoomCompiler.compile("tilemap level(tileset: \"tiles.png\", tile: 8, columns: 1, legend: [\"#\": 0], data: \"\"\"\n  \n##\n  \n\(last)\"\"\")\nTilemap(\"level\")")
            let prop = try XCTUnwrap(document.nodes.flatMap(\.props).first { $0.key == .game })
            guard case let .constant(.record(game)) = prop.value else { return XCTFail("expected tilemap") }
            let map = try XCTUnwrap(LoomGameValues.tilemap(game["map"])).map
            XCTAssertEqual(map.height, height, "closing line \(last.debugDescription)")
            XCTAssertEqual(Array(try XCTUnwrap(map.layers.first).gids.prefix(4)), [0, 0, 1, 1])
        }
    }

    func testIntegerValuesAndLocationsAcrossLexerStorageModes() throws {
        let input = "0, 007, 999999999999999, 1000000000000000, 9007199254740993, 1_024, 12.5, 05%, 7%3"
        let values: [Value] = [
            .int(0), .int(7), .int(999999999999999), .int(1000000000000000),
            .int(9007199254740993), .int(1024), .double(12.5), .string("05%"), .int(1)
        ]
        for prefix in ["", "/*🦆*/" + String(repeating: " ", count: 600), "/*" + String(repeating: "🦆", count: 130) + "*/"] {
            let source = prefix + "state numbers = [" + input + "]\nText(42)"
            let document = try LoomCompiler.compile(source)
            let runtime = LoomRuntime(document: document)
            XCTAssertEqual(runtime.value(of: "numbers"), .list(values))
            let tokens = LoomSyntax.tokens(source)
            let ranges = tokens.filter { $0.kind == .number }.map(\.range)
            XCTAssertEqual(ranges.map { (source as NSString).substring(with: $0) }, [
                "0", "007", "999999999999999", "1000000000000000", "9007199254740993",
                "1_024", "12.5", "7", "3", "42"
            ])
            let bad = prefix + "Text(123٤)"
            XCTAssertThrowsError(try LoomCompiler.compile(bad)) { error in
                XCTAssertEqual((error as? CompileError)?.message, "bad number 123٤")
                XCTAssertEqual((error as? CompileError)?.column, prefix.count + 6)
            }
        }
        XCTAssertEqual(LoomSyntax.tokens("123").last?.range, NSRange(location: 0, length: 3))
    }

    func testDocCatalogCategoriesForViewsModifiersAndStdlib() {
        let views = Dictionary(uniqueKeysWithValues: LoomDocCatalog.viewEntries.map { ($0.name, $0) })
        XCTAssertEqual(views["VStack"]?.category, "Views · Layout")
        XCTAssertEqual(views["Text"]?.category, "Views · Text")
        XCTAssertTrue(LoomDocCatalog.viewEntries.allSatisfy {
            $0.category == "Views" || $0.category.hasPrefix("Views · ")
        })

        let modifiers = Dictionary(uniqueKeysWithValues: LoomDocCatalog.modifierEntries.map { ($0.name, $0) })
        XCTAssertEqual(modifiers["padding"]?.category, "Modifiers · Layout")
        XCTAssertEqual(modifiers["font"]?.category, "Modifiers · Text")
        XCTAssertTrue(LoomDocCatalog.modifierEntries.allSatisfy {
            $0.category == "Modifiers" || $0.category.hasPrefix("Modifiers · ")
        })

        let stdlib = Dictionary(uniqueKeysWithValues: LoomDocCatalog.stdlibEntries.map { ($0.name, $0) })
        XCTAssertEqual(stdlib["count"]?.category, "Standard Library · Collections")
        XCTAssertEqual(stdlib["str"]?.category, "Standard Library · Strings")
        XCTAssertTrue(LoomDocCatalog.stdlibEntries.allSatisfy {
            $0.category == "Standard Library" || $0.category.hasPrefix("Standard Library · ")
        })
    }

    func testFixtureExpressionDescribeAndFailureFormatting() throws {
        XCTAssertEqual(LoomFixtureExpression.describe(.null), "nil")
        XCTAssertEqual(LoomFixtureExpression.describe(.string("hi")), "\"hi\"")
        XCTAssertEqual(LoomFixtureExpression.describe(.int(42)), "42")
        XCTAssertEqual(LoomFixtureExpression.describe(.bool(true)), "true")
        XCTAssertEqual(try LoomFixtureExpression.parse("[...meta]").source, "mergeRecord(meta)")

        let longList = Value.list((0..<10).map { .int($0) })
        XCTAssertEqual(LoomFixtureExpression.describe(longList), "[0, 1, 2, 3, 4, 5, 6, 7, … 10 items]")

        let record = Value.record([
            "z": .int(26),
            "b": .string("beta"),
            "a": .int(1),
            "c": .null,
            "d": .bool(false),
            "e": .int(5),
            "f": .int(6),
            "g": .int(7),
            "h": .int(8),
        ])
        XCTAssertEqual(
            LoomFixtureExpression.describe(record),
            "[a: 1, b: \"beta\", c: nil, d: false, e: 5, f: 6, g: 7, h: 8, … 9 fields]"
        )

        let blocks = try LoomFixtureBlock.parse("""
        test "check" {
            expect(meta == ["a": 1])
        }
        """, keyword: "test")
        XCTAssertEqual(blocks.count, 1)
        let expr = blocks[0].steps[0].arguments[0].expression
        let message = try expr.failure { name, args in
            XCTAssertEqual(name, "state")
            XCTAssertEqual(args, [.string("meta")])
            return .record(["b": .int(2), "a": .int(1)])
        }
        XCTAssertEqual(message, "meta == [\"a\": 1]: meta is [a: 1, b: 2] and [\"a\": 1] is [a: 1]")
        let empty = try LoomFixtureExpression.parse("filters == [:]")
        XCTAssertEqual(try empty.failure { _, _ in .list([]) }, "filters == [:]: filters is [] and [:] is [:]")
    }

    func testFixtureLogicalOperatorsReturnTheirOperandsLikeADocument() throws {
        let slots: [String: Value] = ["nick": "", "name": "Ada", "retries": 0]
        for (source, expected) in [
            ("nick || name", Value.string("Ada")), ("name || nick", "Ada"), ("nick || retries", 0),
            ("nick && name", ""), ("retries && name", 0), ("name && nick", ""), ("name && retries || 3", 3)
        ] {
            let value = try LoomFixtureExpression.parse(source).evaluate { _, arguments in
                arguments.first.flatMap { slots[$0.text] } ?? .null
            }
            XCTAssertEqual(value, expected, source)
            let document = try LoomCompiler.compile("""
            state nick = ""
            state name = "Ada"
            state retries = 0
            state result = nil
            on evaluate() { result = \(source) }
            Text("")
            """)
            let runtime = LoomRuntime(document: document)
            XCTAssertTrue(runtime.handle("evaluate"))
            XCTAssertEqual(runtime.value(of: "result"), expected, source)
        }
    }

    func testShaderValueDiagnosticsAndValidCompilation() throws {
        let validSource = """
        shader tint \"\"\"
        LOOM_COLOR_EFFECT(tint) {
            return half4(loom_color(u.args[0]));
        }
        \"\"\"
        VStack {
            Text("hi").colorEffect("tint", "#ff0000")
        }
        """
        _ = try LoomCompiler.compile(validSource, trust: .app)

        let unknownArgSource = """
        shader tint \"\"\"
        LOOM_COLOR_EFFECT(tint) {
            return half4(1, 0, 0, 1);
        }
        \"\"\"
        VStack {
            Text("hi").colorEffect("tint", bogus: 1)
        }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(unknownArgSource, trust: .app)) { error in
            XCTAssertTrue("\(error)".contains("unknown shader argument bogus"), "\(error)")
        }

        let wrongKindSource = """
        shader fillOnly \"\"\"
        LOOM_FILL(fillOnly) {
            return half4(1, 0, 0, 1);
        }
        \"\"\"
        VStack {
            Text("hi").shader("fillOnly")
        }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(wrongKindSource, trust: .app)) { error in
            XCTAssertTrue("\(error)".contains("is a LOOM_FILL shader"), "\(error)")
        }
    }

    func testShaderPassRejectsInstanceAndMaterialShaders() {
        for kind in ["INSTANCE", "MATERIAL"] {
            let source = """
            shader wash \"\"\"
            LOOM_COLOR_EFFECT(wash) { return color; }
            \"\"\"
            shader other \"\"\"
            LOOM_\(kind)(other) { return half4(1); }
            \"\"\"
            Text("hi").colorEffect("wash", passes: [["shader": "other"]])
            """
            XCTAssertThrowsError(try LoomCompiler.compile(source), kind) { error in
                XCTAssertTrue("\(error)".contains("other is a LOOM_\(kind) shader"), "\(error)")
            }
        }
    }

    func testRepeatedShaderCallsKeepTheirOwnDiagnosticsAndTrustChecks() throws {
        let block = """
        shader wash \"\"\"
        LOOM_COLOR_EFFECT(wash) { return color * half(loom_arg(u, 0, 0.5)); }
        \"\"\"
        VStack {
            Text("First").colorEffect("wash", 0.4)
        """
        for (call, expected) in [
            (#"Text("Second").colorEffect("wash", "blue")"#, "got a colour"),
            (#"Text("Second").colorEffect("wash", 0.3, 0.1)"#, "reads 1 argument but gets 2"),
            (#"Text("Second").layerEffect("wash")"#, "needs a layer shader"),
        ] {
            XCTAssertThrowsError(try LoomCompiler.compile(block + "\n    " + call + "\n}")) { error in
                XCTAssertEqual((error as? CompileError)?.line, 6)
                XCTAssertTrue("\(error)".contains(expected), "\(error)")
            }
        }
        let source = block + "\n    Text(\"Second\").colorEffect(\"wash\", 0.6)\n}"
        let doc = try LoomCompiler.compile(source)
        let shaders = LoomShaderCode.shaders(in: doc.meta)
        XCTAssertEqual(shaders.map(\.line), [2])
        XCTAssertEqual(shaders.map(\.argCount), [1])
        for trust in [LoomTrust.user, .untrusted] {
            XCTAssertThrowsError(try LoomCompiler.compile(source, trust: trust)) { error in
                XCTAssertTrue("\(error)".contains("custom Metal needs app trust"), "\(error)")
            }
        }
    }

    func testShaderMaterialChecksArgumentCountAndTypes() {
        let block = """
        shader gem \"\"\"
        LOOM_MATERIAL(gem) { return loom_color(u.args[0]); }
        \"\"\"

        """
        for (args, expected) in [
            (##"["#ff0000", 1]"##, "reads 1 argument but gets 2"),
            ("[0.5]", "is a colour"),
        ] {
            let source = block + "Scene3D { Mesh(.box).material(.shader(\"gem\", args: \(args))) }"
            XCTAssertThrowsError(try LoomCompiler.compile(source), args) { error in
                XCTAssertTrue("\(error)".contains(expected), "\(error)")
            }
        }
    }

    func testShaderDeclarationStillRequiresItsExactMetalSpellingAfterACall() {
        let source = """
        shader \u{212A} \"\"\"
        LOOM_COLOR_EFFECT(K) { return color; }
        \"\"\"
        Text("Label").colorEffect("K")
        """
        XCTAssertThrowsError(try LoomCompiler.compile(source)) { error in
            XCTAssertEqual((error as? CompileError)?.line, 2)
            XCTAssertTrue("\(error)".contains("must define LOOM_COLOR_EFFECT"), "\(error)")
        }
    }

    func testGameCodegenAtlasSpanAndUnknownArgumentDiagnostics() throws {
        let validSource = """
        pixels heroArt(
            palette: ["x": "#ff0000"],
            size: [14, 10],
            data: \"\"\"
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            \"\"\"
        )
        spritesheet hero(
            image: "heroArt",
            frame: [4, 4],
            margin: 1,
            spacing: 2,
            clips: ["idle": ["frames": [0], "fps": 8]]
        )
        tilemap level(
            tileset: "heroArt",
            tile: [4, 2],
            margin: 1,
            spacing: 2,
            legend: ["#": 0],
            data: \"\"\"
            ##
            \"\"\"
        )
        VStack {
            Sprite("hero", clip: "idle")
            Tilemap("level")
        }
        """
        let doc = try LoomCompiler.compile(validSource)
        let gameProps = doc.nodes.flatMap(\.props).filter { $0.key == .game }
        XCTAssertEqual(gameProps.count, 2)
        if case let .constant(.record(sprite)) = gameProps[0].value,
           case let .record(sheet)? = sprite["sheet"] {
            XCTAssertEqual(sheet["cols"]?.asInt, 2)
        } else {
            XCTFail("expected constant sprite game prop")
        }
        if case let .constant(.record(tilemap)) = gameProps[1].value,
           case let .record(map)? = tilemap["map"],
           let tilesets = map["tilesets"]?.asList,
           case let .record(ts)? = tilesets.first {
            XCTAssertEqual(ts["cols"]?.asInt, 2)
            XCTAssertEqual(ts["count"]?.asInt, 4)
        } else {
            XCTFail("expected constant tilemap game prop")
        }

        let badCamera = """
        Physics(camera: .follow("hero", bogus: 1)) {
            Text("a")
        }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(badCamera)) { error in
            XCTAssertTrue("\(error)".contains("unknown camera argument bogus"), "\(error)")
        }

        let badClip = """
        spritesheet hero(
            image: "atlas.png",
            frame: 8,
            columns: 2,
            clips: ["idle": ["frames": [0], "bogus": 1]]
        )
        VStack { Sprite("hero") }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(badClip)) { error in
            XCTAssertTrue("\(error)".contains("unknown clip argument bogus"), "\(error)")
        }

        let badTilemap = """
        tilemap level(
            tileset: "atlas.png",
            columns: 2,
            legend: ["#": 0],
            bogus: 1,
            data: "#"
        )
        VStack { Tilemap("level") }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(badTilemap)) { error in
            XCTAssertTrue("\(error)".contains("unknown tilemap argument bogus"), "\(error)")
        }
    }

    func testTiledMapsOutsideTheRuntimeLimitsDoNotCompile() throws {
        func source(grid: (Int, Int) = (1024, 1024), image: String = "tiles.png", tile: (Int, Int) = (1024, 1024), margin: Int = 1024, spacing: Int = 1024, columns: Int = 4096, type: String = "", shapes: Int = 8) -> String {
            let boxes = Array(repeating: #"{"width":8,"height":8}"#, count: shapes).joined(separator: ",")
            return #"""
            tilemap m(tiled: """
            {"width":1,"height":1,"tilewidth":\#(grid.0),"tileheight":\#(grid.1),"layers":[{"type":"tilelayer","data":[5]}],
             "tilesets":[{"firstgid":5,"image":"\#(image)","tilewidth":\#(tile.0),"tileheight":\#(tile.1),"margin":\#(margin),"spacing":\#(spacing),"columns":\#(columns),
               "tiles":[{"id":0,"type":"\#(type)","objectgroup":{"objects":[\#(boxes)]}}]}]}
            """)
            Tilemap("m")
            """#
        }
        let prop = try XCTUnwrap(LoomCompiler.compile(source()).nodes.flatMap(\.props).first { $0.key == .game })
        guard case let .constant(.record(game)) = prop.value else { return XCTFail("expected tilemap") }
        let map = try XCTUnwrap(LoomGameValues.tilemap(game["map"])).map
        let tileset = try XCTUnwrap(map.tilesets.first)
        XCTAssertEqual([map.tileWidth, map.tileHeight, tileset.tileWidth, tileset.tileHeight], [1024, 1024, 1024, 1024])
        XCTAssertEqual([tileset.margin, tileset.spacing, tileset.columns], [1024, 1024, 4096])
        XCTAssertEqual(map.colliders().polygons.count, 8)

        for (oversized, message) in [
            (source(grid: (1025, 16)), "tilewidth is 1025, limit 1024"),
            (source(grid: (16, 1025)), "tileheight is 1025, limit 1024"),
            (source(tile: (1025, 16)), "tileset at firstgid 5: tilewidth is 1025, limit 1024"),
            (source(tile: (16, 1025)), "tileset at firstgid 5: tileheight is 1025, limit 1024"),
            (source(image: "", tile: (1025, 16)), "tileset at firstgid 5: tilewidth is 1025, limit 1024"),
            (source(image: "", tile: (16, 1025), type: "slopeLeft"), "tileset at firstgid 5: tileheight is 1025, limit 1024"),
            (source(margin: 1025), "tileset at firstgid 5: margin is 1025, limit 1024"),
            (source(spacing: 1025), "tileset at firstgid 5: spacing is 1025, limit 1024"),
            (source(columns: 4097), "tileset at firstgid 5: columns is 4097, limit 4096"),
            (source(shapes: 9), "tileset at firstgid 5: tile 0 has 9 collision shapes, limit 8"),
        ] {
            XCTAssertThrowsError(try LoomCompiler.compile(oversized), message) { XCTAssertTrue("\($0)".contains("tilemap m: \(message)"), "\($0)") }
        }
        XCTAssertNoThrow(try LoomCompiler.compile(source(image: "", tile: (4096, 4096), margin: 4096, spacing: 4096, columns: 65536, type: "solid")))
        XCTAssertNoThrow(try LoomCompiler.compile(source(type: "solid", shapes: 9)))
    }

    func testBuiltInModuleMembersInEditorToolsWithoutFileResolver() throws {
        let source = #"""
        import vectors from "loom:vec2"
        Text(vectors.dot([1, 2], [3, 4]))
        """#
        let document = try LoomCompiler.compile(source)
        XCTAssertEqual(LoomRuntime(document: document).root.style.text, "11")
        let text = source as NSString
        let member = text.range(of: "dot")
        let data = LoomCompletionData()
        let list = LoomCompletion.complete(source, cursor: member.location + 2, data: data)
        XCTAssertTrue(list.items.contains { $0.label == "dot" && $0.doc?.qualifiedName == "vectors.dot" })
        let argument = text.range(of: "[3, 4]").location
        XCTAssertEqual(LoomCompletion.signatureHelp(source, cursor: argument, data: data)?.signature, "vectors.dot(a, b)")
        XCTAssertEqual(LoomCompletion.documentation(source, at: member.location + 1, data: data)?.doc.qualifiedName, "vectors.dot")
        let browser = LoomCompletion.browserSections(source: source, data: data)
        XCTAssertTrue(browser.first { $0.title == "Imported Modules" }?.items.contains { $0.qualifiedName == "vectors.dot" } == true)
        let unaliased = #"import "loom:vec2"; Text(madd([1, 2], [3, 4], 2))"#
        let unaliasedCursor = (unaliased as NSString).range(of: "madd").location + 3
        XCTAssertTrue(LoomCompletion.complete(unaliased, cursor: unaliasedCursor, data: data).items.contains { $0.doc?.signature == "madd(a, b, k)" })
        let unknown = #"import vectors from "loom:unknown"; Text(vectors.dot([1, 2], [3, 4]))"#
        let unknownCursor = (unknown as NSString).range(of: "dot").location + 2
        XCTAssertFalse(LoomCompletion.complete(unknown, cursor: unknownCursor, data: data).items.contains { $0.doc?.qualifiedName == "vectors.dot" })
    }

    func testTestExpressionsRefuseCountAndFirstWithAFieldName() throws {
        let items = Value.list([.record(["id": .int(1), "done": .bool(false)]), .record(["id": .int(2), "done": .bool(true)]), .record(["id": .int(3), "done": .bool(true)])])
        func evaluate(_ expression: String) throws -> Value {
            let step = try LoomFixtureBlock.parse("test \"t\" { expect(\(expression)) }", keyword: "test")[0].steps[0]
            return try step.arguments[0].expression.evaluate { _, _ in items }
        }
        for expression in ["count(items, \"done\")", "first(items, \"done\").id", "count(items, \"done\") == 2"] {
            XCTAssertThrowsError(try evaluate(expression), expression) { error in
                XCTAssertTrue("\(error)".contains("takes a lambda"), "\(error)")
            }
        }
        XCTAssertEqual(try evaluate("count(items)"), .int(3))
        XCTAssertEqual(try evaluate("first(items).id"), .int(1))
        XCTAssertEqual(try evaluate("count(where(items, \"done\", true))"), .int(2))
    }
}
