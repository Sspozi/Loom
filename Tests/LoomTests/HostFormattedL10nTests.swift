import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class HostFormattedL10nTests: XCTestCase {
    private final class PluralEnvironment: LoomEnvironment {
        var calls: [(String, [Value])] = []
        func localized(_ key: String) -> String { key == "Files_other" ? "%d files" : key }
        func formatted(_ key: String, _ args: [Value]) -> String? {
            calls.append((key, args))
            guard key == "Files_other", let n = args.first?.asInt else { return nil }
            return n == 1 ? "1 file" : "\(n) files"
        }
    }

    private func texts(_ e: Element) -> [String] {
        var out: [String] = []
        if e.kind == .text { out.append(e.style.text) }
        for c in e.children { out += texts(c) }
        return out
    }

    func testHostFormatterPicksThePluralForm() throws {
        let env = PluralEnvironment()
        let rt = LoomRuntime(document: try LoomCompiler.compile("state n = 1\nText(l10n(\"Files_other\", n))"), environment: env)
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["1 file"])
        rt.set("n", .int(3))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["3 files"])
        XCTAssertEqual(env.calls.last?.0, "Files_other")
        XCTAssertEqual(env.calls.last?.1, [.int(3)])
    }

    func testPluralsStillReachTheHostWhenTheScreenUsesLibraryFunctions() throws {
        let env = PluralEnvironment()
        let source = "import format\nstate n = 1\nVStack { Text(format.bytes(1536)); Text(l10n(\"Files_other\", n)) }"
        let rt = LoomRuntime(document: try LoomCompiler.compile(source, libraries: .standard), environment: env, libraries: .standard)
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["1.5 KB", "1 file"], "the library wrapper forwards formatted() to the host")
        rt.set("n", .int(0))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root).last, "0 files")
        XCTAssertEqual(env.calls.last?.1, [.int(0)])
    }

    func testKeysWithoutArgumentsNeverReachTheFormatter() throws {
        let env = PluralEnvironment()
        let rt = LoomRuntime(document: try LoomCompiler.compile("Text(l10n(\"Title\"))"), environment: env)
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["Title"])
        XCTAssertTrue(env.calls.isEmpty)
    }

    func testEngineFormattingRunsWhenTheHostDeclines() throws {
        let env = PluralEnvironment()
        let rt = LoomRuntime(document: try LoomCompiler.compile("Text(l10n(\"%2$@ and %1$@\", \"a\", \"b\"))"), environment: env)
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["b and a"])
    }

    func testEngineFormattingWithoutAHostFormatter() throws {
        let rt = LoomRuntime(document: try LoomCompiler.compile("Text(l10n(\"K\", 2))"), environment: DefaultEnvironment(strings: ["K": "%d items"]))
        _ = rt.flush()
        XCTAssertEqual(texts(rt.root), ["2 items"])
    }

    func testPluralAndCatalogLookupPickTheSameFormForSignedCounts() throws {
        let source = #"""
        state change = 1
        VStack {
            Text(plural(change, "# point", "# points"))
            Text(l10nPlural("Points", change))
        }
        """#
        let strings = ["Points_one": "%d point", "Points_other": "%d points"]
        let rt = LoomRuntime(document: try LoomCompiler.compile(source), environment: DefaultEnvironment(strings: strings))
        for (change, expected) in [(1, "1 point"), (-1, "-1 point"), (0, "0 points"), (-2, "-2 points"), (21, "21 points")] {
            rt.set("change", .int(change))
            _ = rt.flush()
            XCTAssertEqual(texts(rt.root), [expected, expected])
        }
    }

    func testStaticLocalizationReferencesUseTheRuntimePluralKey() throws {
        let source = #"""
        state count = 3
        state key = "Dynamic"
        VStack {
            Text(l10n("Title"))
            Text(l10nPlural("Files", count))
            Text(l10nPlural("Files_other", count))
            Text(l10nPlural(key, count))
            Text(tr("Done"))
        }
        """#
        let prelude = try LoomCompiler.PreparedPrelude("")
        var references: [(key: String, line: Int)] = []
        let document = try LoomCompiler.compile(source, prelude: prelude, libraries: .standard, trust: .app, resources: nil, modules: nil, theme: nil, warnings: nil, localizationReferences: { references = $0 })
        XCTAssertEqual(references.map(\.key), ["Title", "Files_other", "Files_other", "Done"])
        XCTAssertEqual(references.map(\.line), [4, 5, 6, 8])
        XCTAssertEqual(try LoomSourceIndex.scan(source).strings.map(\.key), references.map(\.key))
        let environment = PluralEnvironment()
        let runtime = LoomRuntime(document: document, environment: environment)
        XCTAssertEqual(texts(runtime.root)[1], "3 files")
        XCTAssertEqual(environment.calls.first?.0, "Files_other")
    }

    func testStaticLocalizationReferencesInsideInterpolationsAreListed() throws {
        let source = #"""
        state count = 3
        VStack {
            Text("\(l10n("Title")): \(count)")
            Text("\(tr("Done")) \("(\(l10nPlural("Files", count)))")")
        }
        """#
        let references = try LoomSourceIndex.scan(source).strings
        XCTAssertEqual(references.map(\.key), ["Title", "Done", "Files_other"])
        XCTAssertEqual(references.map(\.line), [3, 4, 4])
    }

    func testTheEngineFillsLongIntegersAndKeepsPlainPercentSigns() {
        XCTAssertEqual(VM.fill("%ld of %lld", ["1", "2"]), "1 of 2")
        XCTAssertEqual(VM.fill("%2$lld after %1$ld", ["1", "2"]), "2 after 1")
        XCTAssertEqual(VM.fill("%llld %l@ %l", ["1"]), "%llld %l@ %l")
        XCTAssertEqual(VM.fill("100% of %@, {0}%", ["a"]), "100% of a, a%")
    }
}
