import Foundation
import LoomCompiler
import LoomCore
@testable import LoomTools
import XCTest

final class PortableCheckTests: XCTestCase {
    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loomc-check-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func write(_ name: String, _ content: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url)
        return url
    }

    private func parseJSON(_ text: String) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: Data(text.utf8))
        return try XCTUnwrap(object as? [String: Any])
    }

    func testCheckScaffoldedScreenAndJSONOutput() throws {
        let folder = try makeDirectory()
        let created = LoomPortableCommandLine.run(["loomc", "new", "screen", "demo.card"], currentDirectory: folder)
        XCTAssertEqual(created.exitCode, 0, created.stderr)

        let plain = LoomPortableCommandLine.run(["loomc", "check", "demo.card.loom"], currentDirectory: folder)
        XCTAssertEqual(plain.exitCode, 0, plain.stdout + plain.stderr)
        XCTAssertTrue(plain.stdout.hasPrefix("Checked 3/3 files (1 screens, 2 sidecars), 0 errors, 0 warnings"), plain.stdout)
        XCTAssertTrue(plain.stderr.isEmpty)

        let jsonResult = LoomPortableCommandLine.run(["loomc", "check", "demo.card.loom", "--json"], currentDirectory: folder)
        XCTAssertEqual(jsonResult.exitCode, 0, jsonResult.stdout + jsonResult.stderr)
        let payload = try parseJSON(jsonResult.stdout)
        XCTAssertEqual(payload["ok"] as? Bool, true)
        XCTAssertEqual(payload["files"] as? Int, 3)
        XCTAssertEqual(payload["checked"] as? Int, 3)
        XCTAssertGreaterThan(payload["nodes"] as? Int ?? 0, 0)
        XCTAssertEqual((payload["issues"] as? [[String: Any]])?.count, 0)
    }

    func testCheckBrokenScreenSkipsMockSidecarAndIncludesExcerpt() throws {
        let folder = try makeDirectory()
        _ = try write("broken.loom", "VStack { Text( }\n", in: folder)
        _ = try write("broken.mock.json", #"{"state":{"x":1}}"#, in: folder)

        let plain = LoomPortableCommandLine.run(["loomc", "check", "broken.loom"], currentDirectory: folder)
        XCTAssertEqual(plain.exitCode, 1)
        XCTAssertTrue(plain.stdout.hasPrefix("Checked 0/2 files (1 screens, 1 sidecars), 1 errors, 0 warnings, 1 skipped\n"), plain.stdout)
        XCTAssertTrue(plain.stdout.contains("^"), plain.stdout)

        let jsonResult = LoomPortableCommandLine.run(["loomc", "check", "broken.loom", "--json"], currentDirectory: folder)
        XCTAssertEqual(jsonResult.exitCode, 1)
        let payload = try parseJSON(jsonResult.stdout)
        XCTAssertEqual(payload["ok"] as? Bool, false)
        let issues = try XCTUnwrap(payload["issues"] as? [[String: Any]])
        XCTAssertEqual(issues.count, 2)
        XCTAssertEqual(issues[0]["severity"] as? String, "error")
        XCTAssertNotNil(issues[0]["line"] as? Int)
        XCTAssertEqual(issues[1]["severity"] as? String, "skipped")
        XCTAssertEqual(issues[1]["message"] as? String, "skipped: broken.loom does not compile")
    }

    func testCheckValidatesTestCommandsAndMockScenarios() throws {
        let folder = try makeDirectory()
        _ = try write("card.loom", "state title = \"Hi\"\nVStack { Text(title).id(\"t\") }\n", in: folder)
        _ = try write("card.test.loom", """
        test "bad order and command" {
            tap("t")
            scenario("dark")
            inventedStep("t")
        }
        """, in: folder)
        _ = try write("card.mock.json", #"{"state":{"missingSlot":1}}"#, in: folder)

        let result = LoomPortableCommandLine.run(["loomc", "check", "card.loom", "--json"], currentDirectory: folder)
        XCTAssertEqual(result.exitCode, 1)
        let payload = try parseJSON(result.stdout)
        let issues = try XCTUnwrap(payload["issues"] as? [[String: Any]])
        XCTAssertTrue(issues.contains { ($0["message"] as? String)?.contains("scenario must be the first step") == true && ($0["line"] as? Int) == 3 })
        XCTAssertTrue(issues.contains { ($0["message"] as? String)?.contains("unknown test command inventedStep") == true && ($0["line"] as? Int) == 4 })
        XCTAssertTrue(issues.contains { ($0["message"] as? String)?.contains("unknown scenario state slot missingSlot") == true })

        _ = try write("valid.loom", "state title = \"Hi\"\nVStack { Text(title).id(\"t\") }\n", in: folder)
        _ = try write("valid.mock.loom", """
        scenario "dark" {
            theme("dark")
            state(title: "Night")
        }
        """, in: folder)
        let validMockLoom = LoomPortableCommandLine.run(["loomc", "check", "valid.loom"], currentDirectory: folder)
        XCTAssertEqual(validMockLoom.exitCode, 0, validMockLoom.stdout + validMockLoom.stderr)
    }

    func testCheckSupportsTrustProfilePreludeRepeatableLibrariesAndCompanionIsolation() throws {
        let folder = try makeDirectory()
        _ = try write("host.json", """
        {"name": "host", "summary": "Host actions", "functions": [
          {"name": "host.ping", "parameters": [], "optional": 0, "kind": "action", "access": "public", "summary": "Any document"},
          {"name": "host.secret", "parameters": [], "optional": 0, "kind": "action", "access": "app", "summary": "App only"}
        ]}
        """, in: folder)
        _ = try write("extra.json", """
        {"name": "extra", "summary": "Extra pure helpers", "functions": [
          {"name": "extra.label", "parameters": [], "optional": 0, "kind": "pure", "access": "public", "summary": "Label"}
        ]}
        """, in: folder)
        _ = try write("open.loom", "import host\nimport extra\nVStack { Text(extra.label()); Button(\"Ping\") { host.ping() } }\n", in: folder)
        _ = try write("closed.loom", "import host\nButton(\"Secret\") { host.secret() }\n", in: folder)

        for trust in ["untrusted", "user", "app"] {
            let res = LoomPortableCommandLine.run(
                ["loomc", "check", "open.loom", "--library", "host.json", "--library", "extra.json", "--trust", trust, "--json"],
                currentDirectory: folder
            )
            XCTAssertEqual(res.exitCode, 0, "\(trust): \(res.stdout) \(res.stderr)")
        }

        XCTAssertEqual(LoomPortableCommandLine.run(["loomc", "check", "closed.loom", "--library", "host.json", "--trust", "app"], currentDirectory: folder).exitCode, 0)
        XCTAssertEqual(LoomPortableCommandLine.run(["loomc", "check", "closed.loom", "--library", "host.json", "--trust", "user"], currentDirectory: folder).exitCode, 1)
        XCTAssertEqual(LoomPortableCommandLine.run(["loomc", "check", "closed.loom", "--library", "host.json", "--trust", "untrusted"], currentDirectory: folder).exitCode, 1)

        let badTrust = LoomPortableCommandLine.run(["loomc", "check", "closed.loom", "--trust", "root"], currentDirectory: folder)
        XCTAssertEqual(badTrust.exitCode, 1)
        XCTAssertTrue(badTrust.stderr.contains("--trust takes untrusted, user or app"))

        let profileDir = folder.appendingPathComponent("profile")
        let hostLibrary = try LoomLibraryManifest.load(folder.appendingPathComponent("host.json"))
        try LoomHostProfileFile.write(
            LoomHostProfile(name: "Sample", prelude: { "component Badge(label) { Text(label) }\n" }, libraries: {
                LoomLibraries.standard.merged(with: LoomLibraries([hostLibrary]))
            }),
            to: profileDir
        )
        _ = try write("badge.loom", "import host\nVStack { Badge(label: \"New\"); Button(\"Ping\") { host.ping() } }\n", in: folder)
        XCTAssertEqual(LoomPortableCommandLine.run(["loomc", "check", "badge.loom"], currentDirectory: folder).exitCode, 1)
        XCTAssertEqual(
            LoomPortableCommandLine.run(["loomc", "check", "badge.loom", "--profile", "profile", "--trust", "user"], currentDirectory: folder).exitCode,
            0
        )

        let isolated = try makeDirectory()
        _ = try write("first.libraries.json", """
        {"name": "fixture", "summary": "Fixture", "functions": [
          {"name": "fixture.one", "parameters": [], "optional": 0, "kind": "pure", "access": "public", "summary": "One"}
        ]}
        """, in: isolated)
        _ = try write("first.loom", "import fixture\nText(fixture.one())\n", in: isolated)
        _ = try write("second.libraries.json", """
        {"name": "fixture", "summary": "Fixture", "functions": [
          {"name": "fixture.two", "parameters": [], "optional": 0, "kind": "pure", "access": "public", "summary": "Two"}
        ]}
        """, in: isolated)
        _ = try write("second.loom", "import fixture\nText(fixture.two())\n", in: isolated)
        let batch = LoomPortableCommandLine.run(["loomc", "check", ".", "--json"], currentDirectory: isolated)
        XCTAssertEqual(batch.exitCode, 0, batch.stdout + batch.stderr)
        let batchPayload = try parseJSON(batch.stdout)
        XCTAssertEqual(batchPayload["checked"] as? Int, 2)
    }

    func testCheckViewlessModuleRepoScreenIDAndPortableStringsParsing() throws {
        let parsed = LoomPortableCheck.parseStrings("""
        /* header comment */
        "Demo.Title" = "Catalog \\"Heading\\"\\nLine 2";
        SimpleKey = "Plain \\u0041";
        """)
        XCTAssertEqual(parsed["Demo.Title"], "Catalog \"Heading\"\nLine 2")
        XCTAssertEqual(parsed["SimpleKey"], "Plain A")

        let repo = try makeDirectory()
        _ = try write("packages/Demo/Sources/Demo/Loom/helpers.loom", "component Chip(label) { Text(label) }\n", in: repo)
        let moduleCheck = LoomPortableCommandLine.run(["loomc", "check", "packages/Demo/Sources/Demo/Loom/helpers.loom", "--json"], currentDirectory: repo)
        XCTAssertEqual(moduleCheck.exitCode, 0, moduleCheck.stdout + moduleCheck.stderr)
        let modulePayload = try parseJSON(moduleCheck.stdout)
        XCTAssertEqual(modulePayload["checked"] as? Int, 1)
        XCTAssertEqual(modulePayload["nodes"] as? Int, 0)

        _ = try write("Host/en.lproj/Localizable.strings", #""Demo.Title" = "Catalog Heading";"#, in: repo)
        _ = try write("packages/Demo/Sources/Demo/Loom/catalog.loom", "VStack { Text(l10n(\"Demo.Title\")); Text(l10n(\"Demo.Missing\")) }\n", in: repo)
        let host = LoomHostProfile.engine.with(tooling: LoomHostTooling(localizationDirectory: "Host", stringsPath: "Host/en.lproj/Localizable.strings", hostSourceDirectories: []))
        let l10nCheck = LoomPortableCommandLine.run(["loomc", "check", "catalog", "--repo", repo.path, "--json"], host: host, currentDirectory: repo)
        XCTAssertEqual(l10nCheck.exitCode, 1)
        let payload = try parseJSON(l10nCheck.stdout)
        let issues = try XCTUnwrap(payload["issues"] as? [[String: Any]])
        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues[0]["message"] as? String, "unknown localization key Demo.Missing")
        XCTAssertEqual(issues[0]["line"] as? Int, 1)
    }

    func testCheckRejectsBadArgumentsAndUnknownOptions() throws {
        let folder = try makeDirectory()
        let unknown = LoomPortableCommandLine.run(["loomc", "check", "--bogus"], currentDirectory: folder)
        XCTAssertEqual(unknown.exitCode, 1)
        XCTAssertTrue(unknown.stderr.contains("unknown option --bogus"))

        let tooMany = LoomPortableCommandLine.run(["loomc", "check", "a.loom", "b.loom", "--json"], currentDirectory: folder)
        XCTAssertEqual(tooMany.exitCode, 1)
        let payload = try parseJSON(tooMany.stdout)
        XCTAssertEqual(payload["ok"] as? Bool, false)
        XCTAssertTrue((payload["error"] as? String)?.contains("wrong number of arguments") == true)

        let missing = LoomPortableCommandLine.run(["loomc", "check", "nope.loom"], currentDirectory: folder)
        XCTAssertEqual(missing.exitCode, 1)
        XCTAssertTrue(missing.stderr.contains("screen or path not found"))
    }
}
