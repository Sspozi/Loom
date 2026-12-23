import Foundation
import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class SoundTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-sounds-\(UUID().uuidString)")

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func theme(_ name: String, _ files: [String]) throws -> URL {
        let theme = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: theme, withIntermediateDirectories: true)
        for file in files { try silence.write(to: theme.appendingPathComponent(file)) }
        return theme
    }

    func testThePlatformPlaysAndStopsASound() throws {
        let idle = LinuxIdleTime(isWaylandSession: false, mutter: { nil }, screenSaver: { nil })
        let sounds = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle, sounds: HostSounds(folders: [])).sounds
        let file = folder.appendingPathComponent("Звук.wav")
        try silence.write(to: file)
        let sound = try XCTUnwrap(sounds.sound(contentsOf: file, byReference: false))
        try FileManager.default.removeItem(at: file)
        sound.volume = 0
        XCTAssertFalse(sound.stop())
        XCTAssertTrue(sound.play())
        XCTAssertTrue(sound.play())
        XCTAssertTrue(sound.stop())
        XCTAssertFalse(sound.stop())
    }

    func testNamesComeFromTheThemeOfTheUserFirst() throws {
        let user = try theme("user", ["complete.oga", "camera.disabled"])
        let system = try theme("system", ["complete.oga", "bell.wav", "message-new.ogg", "camera.oga"])
        let sounds = HostSounds(folders: [user, system])
        XCTAssertEqual(sounds.file(named: "complete")?.path, user.appendingPathComponent("complete.oga").path)
        XCTAssertEqual(sounds.file(named: "bell")?.path, system.appendingPathComponent("bell.wav").path)
        XCTAssertEqual(sounds.file(named: "message-new-instant")?.path, system.appendingPathComponent("message-new.ogg").path)
        XCTAssertNotNil(sounds.makeSound(named: "Glass"))
        for name in ["", "missing", "camera", "../system/bell", ".hidden"] { XCTAssertNil(sounds.file(named: name), name) }
    }

    func testTheThemeFoldersFollowTheEnvironment() {
        func folders(_ environment: [String: String]) -> [String] { HostSounds.themeFolders(environment: environment, home: "/home/me").map(\.path) }
        let end = "/sounds/freedesktop/stereo"
        XCTAssertEqual(folders([:]), ["/home/me/.local/share", "/usr/local/share", "/usr/share"].map { $0 + end })
        XCTAssertEqual(folders(["XDG_DATA_HOME": "/data", "XDG_DATA_DIRS": "relative:/app/share"]), ["/data", "/app/share"].map { $0 + end })
        XCTAssertEqual(folders(["XDG_DATA_HOME": "relative", "XDG_DATA_DIRS": "/app/share"]), ["/home/me/.local/share", "/app/share"].map { $0 + end })
        XCTAssertEqual(folders(["XDG_DATA_HOME": "/data", "XDG_DATA_DIRS": "relative:other"]), ["/data", "/usr/local/share", "/usr/share"].map { $0 + end })
    }

    func testMissingEmptyAndOversizedFilesMakeNoSound() throws {
        let sounds = HostSounds(folders: [])
        let file = folder.appendingPathComponent("file.wav")
        XCTAssertNil(sounds.makeSound(fileURL: file, byReference: true))
        XCTAssertNil(sounds.makeSound(fileURL: folder, byReference: true))
        try Data().write(to: file)
        XCTAssertNil(sounds.makeSound(fileURL: file, byReference: true))
        try Data(count: LinuxFeedback.defaultMaxSoundDataBytes + 1).write(to: file)
        XCTAssertNil(sounds.makeSound(fileURL: file, byReference: true))
    }

    func testTheThemeSoundsOnTheDevice() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOOM_SOUND_SMOKE"] == "1")
        LinuxPlatform.install()
        let sounds = Platform.current.sounds
        XCTAssertTrue(sounds.isAudible(.system))
        sounds.beep()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(try XCTUnwrap(sounds.sound(named: "Glass")).play())
        Thread.sleep(forTimeInterval: 2.5)
    }

    private var silence: Data {
        var wave = Data("RIFF".utf8) + [68, 1, 0, 0] + Data("WAVEfmt ".utf8) + [16, 0, 0, 0, 1, 0, 1, 0, 0xC0, 0x5D, 0, 0, 0x80, 0xBB, 0, 0, 2, 0, 16, 0]
        wave += Data("data".utf8) + [32, 1, 0, 0] + Data(count: 288)
        return wave
    }
}
