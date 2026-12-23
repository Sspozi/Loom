import Foundation
import LoomCompiler
import LoomCore
@testable import LoomTools
import XCTest

final class PortableCommandLineTests: XCTestCase {
    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loomc-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func sampleProfile() -> LoomHostProfile {
        let library = LoomLibrary(name: "shop", summary: "Sample shop helpers.", functions: [
            LoomFunction("price", ["item", "currency"], parameterTypes: ["string", "string?"], optional: 1, returnType: "string", example: "shop.price(\"tea\")", summary: "Formats a price."),
            LoomFunction("buy", ["item"], kind: .action, access: .user, permission: "shop.buy", summary: "Buys an item."),
            LoomFunction("stock", kind: .source, access: .app, summary: "Current stock."),
            LoomFunction("search", ["query"], kind: .async, summary: "Searches catalog."),
        ])
        return LoomHostProfile(
            name: "Shop",
            prelude: { "component PriceBadge(item) { Text(shop.price(item)) }\n" },
            preludeDocs: { "# Shop prelude\n\nUse `PriceBadge(item)` for prices.\n" },
            docs: ["shopguide": { "# Shop guide\n\n## Checkout\n\nAlways show the currency.\n" }],
            libraries: { LoomLibraries.standard.merged(with: LoomLibraries([library])) }
        )
    }

    func testHelpAndMissingArguments() {
        for flag in ["help", "--help", "-h"] {
            let result = LoomPortableCommandLine.run(["loomc", flag])
            XCTAssertEqual(result.exitCode, 0)
            XCTAssertTrue(result.stdout.contains("export-profile"))
            XCTAssertTrue(result.stdout.contains("docs"))
            XCTAssertTrue(result.stderr.isEmpty)
        }
        let missing = LoomPortableCommandLine.run(["loomc"])
        XCTAssertEqual(missing.exitCode, 2)
        XCTAssertTrue(missing.stderr.contains("usage:"))
        XCTAssertTrue(missing.stdout.isEmpty)
    }

    func testNewScaffoldCreatesCompilableScreenAndRejectsBadUsage() throws {
        let folder = try makeDirectory()
        let badUsage = LoomPortableCommandLine.run(["loomc", "new"], currentDirectory: folder)
        XCTAssertEqual(badUsage.exitCode, 2)
        XCTAssertTrue(badUsage.stderr.contains("Usage:"))

        let created = LoomPortableCommandLine.run(["loomc", "new", "screen", "screens/demo.card"], currentDirectory: folder)
        XCTAssertEqual(created.exitCode, 0, created.stderr)
        XCTAssertTrue(created.stdout.contains("Created"))
        let loomFile = folder.appendingPathComponent("screens/demo.card.loom")
        XCTAssertTrue(FileManager.default.fileExists(atPath: loomFile.path))

        let duplicate = LoomPortableCommandLine.run(["loomc", "new", "screen", "screens/demo.card"], currentDirectory: folder)
        XCTAssertEqual(duplicate.exitCode, 1)
        XCTAssertTrue(duplicate.stderr.contains("already exists"))
    }

    func testCompileDumpOutputAndSkipModules() throws {
        let folder = try makeDirectory()
        let screen = folder.appendingPathComponent("hello.loom")
        let binary = folder.appendingPathComponent("hello.loomb")
        try Data("state count = 1\nVStack { Text(\"Hi\") }.id(\"root\")\n".utf8).write(to: screen)

        let compiled = LoomPortableCommandLine.run(["loomc", "hello.loom", "-o", "hello.loomb", "--dump"], currentDirectory: folder)
        XCTAssertEqual(compiled.exitCode, 0, compiled.stderr)
        XCTAssertTrue(compiled.stdout.contains("state[0] count = 1"))
        XCTAssertTrue(compiled.stdout.contains("hello.loom:"))
        let bytes = try Data(contentsOf: binary)
        let decoded = try Document(data: bytes, limits: .bundled)
        XCTAssertEqual(decoded.state.map(\.name), ["count"])

        let badOutput = LoomPortableCommandLine.run(["loomc", "hello.loom", "-o", "-bad"], currentDirectory: folder)
        XCTAssertEqual(badOutput.exitCode, 2)
        XCTAssertTrue(badOutput.stderr.contains("-o requires exactly one output path"))

        let duplicateOutput = LoomPortableCommandLine.run(["loomc", "hello.loom", "-o", "a.loomb", "-o", "b.loomb"], currentDirectory: folder)
        XCTAssertEqual(duplicateOutput.exitCode, 2)

        let moduleFile = folder.appendingPathComponent("helpers.loom")
        try Data("component Badge(label) { Text(label) }\n".utf8).write(to: moduleFile)
        let withoutSkip = LoomPortableCommandLine.run(["loomc", "helpers.loom"], currentDirectory: folder)
        XCTAssertEqual(withoutSkip.exitCode, 1)
        let withSkip = LoomPortableCommandLine.run(["loomc", "helpers.loom", "--skip-modules"], currentDirectory: folder)
        XCTAssertEqual(withSkip.exitCode, 0, withSkip.stderr)
        XCTAssertEqual(withSkip.stdout, "helpers.loom: module\n")

        let broken = folder.appendingPathComponent("broken.loom")
        try Data("VStack { Text( }\n".utf8).write(to: broken)
        let failure = LoomPortableCommandLine.run(["loomc", "broken.loom"], currentDirectory: folder)
        XCTAssertEqual(failure.exitCode, 1)
        XCTAssertTrue(failure.stderr.contains("broken.loom:"))
    }

    func testExportProfileAndCompileWithProfilePreludeAndLibraryManifest() throws {
        let folder = try makeDirectory()
        let profile = sampleProfile()
        let exported = LoomPortableCommandLine.run(["loomc", "export-profile", "host-profile"], host: profile, currentDirectory: folder)
        XCTAssertEqual(exported.exitCode, 0, exported.stderr)
        XCTAssertEqual(exported.stdout, "host-profile: Shop profile\n")

        let profileDir = folder.appendingPathComponent("host-profile")
        let loaded = try LoomHostProfileFile.load(profileDir)
        XCTAssertEqual(loaded.name, "Shop")
        XCTAssertEqual(loaded.prelude, profile.prelude)
        XCTAssertEqual(loaded.preludeDocs, profile.preludeDocs)
        XCTAssertEqual(loaded.doc("shopguide"), profile.doc("shopguide"))
        XCTAssertEqual(loaded.libraries().libraries["shop"], profile.libraries().libraries["shop"])

        let screen = folder.appendingPathComponent("cart.loom")
        try Data("import shop\nVStack { PriceBadge(item: \"tea\")\nButton(\"Buy\") { shop.buy(\"tea\") } }\n".utf8).write(to: screen)

        let withProfile = LoomPortableCommandLine.run(["loomc", "cart.loom", "--profile", "host-profile", "-o", "cart.loomb"], currentDirectory: folder)
        XCTAssertEqual(withProfile.exitCode, 0, withProfile.stderr)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("cart.loomb").path))

        let withExplicitFlags = LoomPortableCommandLine.run(
            ["loomc", "cart.loom", "--prelude", "host-profile/prelude.loom", "--library", "host-profile/libraries/shop.json"],
            currentDirectory: folder
        )
        XCTAssertEqual(withExplicitFlags.exitCode, 0, withExplicitFlags.stderr)
    }

    func testProfileValidationRejectsEscapesInvalidUTF8AndDuplicateKeys() throws {
        let folder = try makeDirectory()
        let profileFile = folder.appendingPathComponent(LoomHostProfileFile.fileName)

        for escaped in ["../outside.json", "/etc/passwd", "\\outside.json", "C:\\outside.json"] {
            let escapedJSON = escaped.replacingOccurrences(of: "\\", with: "\\\\")
            try Data("{\"name\":\"Escape\",\"libraries\":[\"\(escapedJSON)\"]}".utf8).write(to: profileFile)
            XCTAssertThrowsError(try LoomHostProfileFile.load(folder), escaped)
        }

        var invalidUTF8 = Data(#"{"name":"Shop","libraries":[]}"#.utf8)
        invalidUTF8[10] = 0xff
        try invalidUTF8.write(to: profileFile)
        XCTAssertThrowsError(try LoomHostProfileFile.load(folder))

        try Data(#"{"name":"A","name":"B","libraries":[]}"#.utf8).write(to: profileFile)
        XCTAssertThrowsError(try LoomHostProfileFile.load(folder))
    }

    func testDocsListsTopicsSearchesAndReadsProfileDocs() throws {
        let folder = try makeDirectory()
        let list = LoomPortableCommandLine.run(["loomc", "docs"], currentDirectory: folder)
        XCTAssertEqual(list.exitCode, 0, list.stderr)
        XCTAssertTrue(list.stdout.hasPrefix("topics: "))
        XCTAssertTrue(list.stdout.contains("start"))

        let start = LoomPortableCommandLine.run(["loomc", "docs", "start"], currentDirectory: folder)
        XCTAssertEqual(start.exitCode, 0, start.stderr)
        XCTAssertFalse(start.stdout.isEmpty)

        let noPrelude = LoomPortableCommandLine.run(["loomc", "docs", "prelude"], host: .engine, currentDirectory: folder)
        XCTAssertEqual(noPrelude.exitCode, 0, noPrelude.stderr)
        XCTAssertTrue(noPrelude.stdout.contains("No host profile is loaded"))

        let symbol = LoomPortableCommandLine.run(["loomc", "docs", "Toggle"], currentDirectory: folder)
        XCTAssertEqual(symbol.exitCode, 0, symbol.stderr)
        XCTAssertTrue(symbol.stdout.contains("Toggle"))

        let search = LoomPortableCommandLine.run(["loomc", "docs", "search", "sticky"], currentDirectory: folder)
        XCTAssertEqual(search.exitCode, 0, search.stderr)
        XCTAssertFalse(search.stdout.isEmpty)

        let missing = LoomPortableCommandLine.run(["loomc", "docs", "definitely_not_a_real_loom_topic_xyz"], currentDirectory: folder)
        XCTAssertEqual(missing.exitCode, 1)
        XCTAssertTrue(missing.stderr.contains("nothing named"))

        _ = LoomPortableCommandLine.run(["loomc", "export-profile", "shop"], host: sampleProfile(), currentDirectory: folder)
        let customPrelude = LoomPortableCommandLine.run(["loomc", "docs", "prelude", "--profile", "shop"], currentDirectory: folder)
        XCTAssertEqual(customPrelude.exitCode, 0, customPrelude.stderr)
        XCTAssertTrue(customPrelude.stdout.contains("PriceBadge"))

        let customLibraries = LoomPortableCommandLine.run(["loomc", "docs", "libraries", "--profile", "shop"], currentDirectory: folder)
        XCTAssertEqual(customLibraries.exitCode, 0, customLibraries.stderr)
        XCTAssertTrue(customLibraries.stdout.contains("shop"))

        var librariesPages = customLibraries.stdout
        for part in 2...8 where !librariesPages.contains("shop.price") {
            let page = LoomPortableCommandLine.run(["loomc", "docs", "libraries", "\(part)", "--profile", "shop"], currentDirectory: folder)
            if page.exitCode == 0 { librariesPages += page.stdout }
        }
        XCTAssertTrue(librariesPages.contains("shop.price"))

        let customReference = LoomPortableCommandLine.run(["loomc", "docs", "reference", "--profile", "shop"], currentDirectory: folder)
        XCTAssertEqual(customReference.exitCode, 0, customReference.stderr)
        XCTAssertTrue(customReference.stdout.contains("Loom reference"))

        let customGuide = LoomPortableCommandLine.run(["loomc", "docs", "shopguide", "checkout", "--profile", "shop"], currentDirectory: folder)
        XCTAssertEqual(customGuide.exitCode, 0, customGuide.stderr)
        XCTAssertTrue(customGuide.stdout.contains("Always show the currency."))
    }
}
