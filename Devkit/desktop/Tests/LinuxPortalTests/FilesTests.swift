import Foundation
import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class FilesTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")
    private let red = #"<svg xmlns="http://www.w3.org/2000/svg" width="4" height="2"><rect width="4" height="2" fill="red"/></svg>"#

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("files-" + UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ text: String, to path: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func theme(_ name: String?) -> HostIconTheme {
        HostIconTheme(name: name, folders: [root.path + "/home", root.path + "/system"])
    }

    private func found(_ name: String, in theme: HostIconTheme) -> [String] {
        theme.icons(named: name).map { "\($0.identifier.dropFirst(root.path.count + 1)) \($0.pixels.lowerBound)-\($0.pixels.upperBound)" }
    }

    func testFoldersFollowTheBaseDirectoryRules() {
        XCTAssertEqual(HostFiles.dataFolders([:], home: "/home/me"), ["/home/me/.local/share", "/usr/local/share", "/usr/share"])
        XCTAssertEqual(HostFiles.dataFolders(["XDG_DATA_HOME": "data", "XDG_DATA_DIRS": "/a:b:/c"], home: "/home/me"), ["/home/me/.local/share", "/a", "/c"])
        XCTAssertEqual(HostFiles.iconFolders(["XDG_DATA_HOME": "/data", "XDG_DATA_DIRS": "/a"], home: "/home/me"),
                       ["/home/me/.icons", "/data/icons", "/a/icons", "/usr/share/pixmaps"])
    }

    func testDataHomeIsASinglePathEvenWhenItContainsAColon() {
        let environment = ["XDG_DATA_HOME": "/data/chat:work", "XDG_DATA_DIRS": "/a:/b"]
        XCTAssertEqual(HostFiles.dataFolders(environment), ["/data/chat:work", "/a", "/b"])
        XCTAssertEqual(HostFiles.dataFolders(["XDG_DATA_HOME": "relative:/other"], home: "/home/me").first, "/home/me/.local/share")
    }

    func testFileTypesPreferWeightThenTheLongerPattern() throws {
        try write("""
        # comment
        50:application/gzip:*.gz
        50:application/x-compressed-tar:*.tar.gz
        50:text/x-csrc:*.c
        50:text/x-c++src:*.C:cs
        50:text/x-makefile:makefile
        10:text/x-readme:README*
        50:application/pdf:*.pdf
        60:image/x-special:*.[ab]x
        broken
        50:text/none:
        """, to: "user/mime/globs2")
        try write("50:application/other:*.pdf\n50:text/plain:*.txt\n", to: "system/mime/globs2")
        let types = HostFileTypes(databases: [root.path + "/user", root.path + "/missing", root.path + "/system"])
        let expected = ["a.tar.gz": "application/x-compressed-tar", "b.GZ": "application/gzip", "x.c": "text/x-csrc", "x.C": "text/x-c++src",
                        "Makefile": "text/x-makefile", "README.txt": "text/plain", "README": "text/x-readme", "Отчёт.PDF": "application/pdf",
                        "q.bx": "image/x-special"]
        for (name, type) in expected { XCTAssertEqual(types.type(forFileName: name), type, name) }
        for name in ["file", "file.unknown", "pdf", ""] { XCTAssertNil(types.type(forFileName: name), name) }
    }

    func testFileTypesIgnoreLowerPriorityGlobsOnlyForTheOverriddenType() throws {
        try write("50:text/x-diff:*.local", to: "user/mime/globs2")
        try write("""
        0:text/x-diff:__NOGLOBS__
        50:text/x-diff:*.diff
        0:text/x-old:__NOGLOBS__
        """, to: "site/mime/globs2")
        try write("""
        50:text/x-diff:*.patch
        50:text/x-diff:PATCH:cs
        50:text/x-diff:patch-*
        50:text/x-old:*.old
        40:text/plain:*.old
        """, to: "system/mime/globs2")
        let types = HostFileTypes(databases: ["user", "site", "system"].map { root.path + "/" + $0 })
        XCTAssertEqual(types.type(forFileName: "change.local"), "text/x-diff")
        XCTAssertEqual(types.type(forFileName: "change.diff"), "text/x-diff")
        XCTAssertNil(types.type(forFileName: "change.patch"))
        XCTAssertNil(types.type(forFileName: "PATCH"))
        XCTAssertNil(types.type(forFileName: "patch-1"))
        XCTAssertEqual(types.type(forFileName: "notes.old"), "text/plain")
    }

    func testFileTypesRankCaseSensitiveAndInsensitiveMatchesTogether() throws {
        try write("""
        55:text/plain:*.txt
        50:text/x-cmake:cmakelists.txt
        50:application/gzip:*.gz
        50:application/x-compressed-tar:*.tar.gz
        50:text/x-csrc:*.c
        50:text/x-c++src:*.C:cs
        60:text/x-readme:README-*
        80:application/x-trace:*.TRACE
        90:application/x-special:*.TRACE:cs
        50:application/x-core:core:cs
        50:application/x-core:core
        """, to: "data/mime/globs2")
        try write("50:text/x-system-cmake:cmakelists.txt:cs\n", to: "system/mime/globs2")
        let types = HostFileTypes(databases: [root.path + "/data", root.path + "/system"])
        XCTAssertEqual(types.type(forFileName: "CMakeLists.txt"), "text/x-cmake")
        XCTAssertEqual(types.type(forFileName: "cmakelists.txt"), "text/x-cmake")
        XCTAssertEqual(types.type(forFileName: "backup.TAR.gz"), "application/x-compressed-tar")
        XCTAssertEqual(types.type(forFileName: "main.C"), "text/x-c++src")
        XCTAssertEqual(types.type(forFileName: "main.c"), "text/x-csrc")
        XCTAssertEqual(types.type(forFileName: "readme-guide.txt"), "text/x-readme")
        XCTAssertEqual(types.type(forFileName: "boot.TRACE"), "application/x-special")
        XCTAssertEqual(types.type(forFileName: "boot.Trace"), "application/x-trace")
        XCTAssertEqual(types.type(forFileName: "core"), "application/x-core")
        XCTAssertNil(types.type(forFileName: "CORE"))
    }

    func testIconsComeFromTheThemeThenItsParentsThenTheFallback() throws {
        try write("""
        [Icon Theme]
        Name=Mine
        Inherits=Parent,hicolor
        Directories=48/mimetypes,scalable/mimetypes,symbolic/mimetypes,broken,../out
        ScaledDirectories=16@2/mimetypes

        [48/mimetypes]
        Size=48
        Type=Fixed
        [scalable/mimetypes]
        Size=64
        MinSize=8
        MaxSize=512
        Type=Scalable
        [symbolic/mimetypes]
        Size=16
        [16@2/mimetypes]
        Size=16
        Scale=2
        [broken]
        Size=-4
        """, to: "system/Mine/index.theme")
        try write("[Icon Theme]\nInherits=Mine\nDirectories=32\n[32]\nSize=32\n", to: "system/Parent/index.theme")
        try write("[Icon Theme]\nDirectories=24\n[24]\nSize=24\nThreshold=1\n", to: "system/hicolor/index.theme")
        for path in ["system/Mine/48/mimetypes/text-plain.png", "home/Mine/scalable/mimetypes/text-plain.svg", "system/Mine/16@2/mimetypes/text-plain.png",
                     "system/Mine/symbolic/mimetypes/text-plain.svg", "system/Mine/broken/text-plain.png", "system/Parent/32/text-plain.png",
                     "system/Parent/32/image-png.png", "system/hicolor/24/image-png.png", "system/hicolor/24/unknown.png"] {
            try write("", to: path)
        }
        let mine = theme("Mine")
        XCTAssertEqual(found("text-plain", in: mine), ["system/Mine/48/mimetypes/text-plain.png 48-48", "home/Mine/scalable/mimetypes/text-plain.svg 8-512",
                                                       "system/Mine/16@2/mimetypes/text-plain.png 28-36"])
        XCTAssertEqual(found("image-png", in: mine), ["system/Parent/32/image-png.png 30-34"])
        XCTAssertEqual(found("unknown", in: mine), ["system/hicolor/24/unknown.png 23-25"])
        XCTAssertEqual(found("unknown", in: theme(nil)), found("unknown", in: theme("Missing")))
        XCTAssertEqual(found("../48/mimetypes/text-plain", in: mine), [])
    }

    func testUnthemedIconsFollowBaseDirectoryOrderAfterHicolor() throws {
        try write("[Icon Theme]\nDirectories=32\n[32]\nSize=32\nType=Fixed\n", to: "system/hicolor/index.theme")
        try write("", to: "system/hicolor/32/image-png.png")
        try write("", to: "home/image-png.svg")
        try write("", to: "home/application-x-example.svg")
        try write("", to: "system/application-x-example.png")
        let icons = theme(nil)
        XCTAssertEqual(found("image-png", in: icons), ["system/hicolor/32/image-png.png 32-32"])
        XCTAssertEqual(found("application-x-example", in: icons), ["home/application-x-example.svg 1-1024", "system/application-x-example.png 1-1024"])
        XCTAssertTrue(icons.icons(named: "missing").isEmpty)
    }

    func testAnIconIsDrawnAtTheRequestedSize() throws {
        try write(red, to: "icon.svg")
        let picture = try XCTUnwrap(HostFiles.picture(at: root.path + "/icon.svg", pixels: 32))
        XCTAssertEqual([picture.image.width, picture.image.height], [32, 16])
        XCTAssertEqual(picture.image.pixels?.premultipliedRGBA.prefix(4), Data([255, 0, 0, 255]))
        XCTAssertNil(picture.uri)
        XCTAssertNil(picture.modificationTime)
        try write("not a picture", to: "icon.png")
        for (path, pixels) in [("/icon.png", 32), ("/missing.svg", 32), ("", 32), ("/icon.svg", 0), ("/icon.svg", 5000)] {
            XCTAssertNil(HostFiles.picture(at: root.path + path, pixels: pixels), path)
        }
    }

    func testTheSessionShowsAnIconAndAThumbnail() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOOM_FILES_SMOKE"] == "1")
        XCTAssertTrue(LinuxPlatform.install())
        try write("report", to: "Отчёт #1.pdf")
        let file = root.appendingPathComponent("Отчёт #1.pdf")
        let workspace = Platform.current.workspace
        let icon = try XCTUnwrap(workspace.iconImage(forFile: file.path, pixelSize: CGSize(width: 32, height: 32)))
        XCTAssertEqual([icon.width, icon.height], [32, 32])
        let wake = HostMainQueue.wake
        defer { HostMainQueue.wake = wake }
        var wakes = 0
        HostMainQueue.wake = { wakes += 1 }
        for count in 1...2 {
            let answered = expectation(description: "thumbnail")
            workspace.thumbnail(for: file, size: CGSize(width: 64, height: 64), scale: 2) { image in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(image.map { [$0.width, $0.height] }, [128, 90])
                XCTAssertEqual(image?.pixels?.premultipliedRGBA.prefix(4), Data([10, 20, 30, 255]))
                answered.fulfill()
            }
            wait(for: [answered], timeout: 5)
            XCTAssertEqual(wakes, count)
        }
        let previews = try XCTUnwrap(Platform.current.filePreviews)
        let closed = ["first", "second"].map { expectation(description: $0) }
        for closed in closed {
            previews.show { PlatformFilePreview(file: file, title: "Report", closed: { closed.fulfill() }) }
        }
        wait(for: closed, timeout: 5, enforceOrder: true)
    }
}
