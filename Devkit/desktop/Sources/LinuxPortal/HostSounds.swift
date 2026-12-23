import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices

final class HostSounds: LinuxSoundHost {
    private static let names = ["Glass": "complete"]
    private let folders: [URL]

    init(folders: [URL] = HostSounds.themeFolders()) {
        self.folders = folders
    }

    static func themeFolders(environment: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()) -> [URL] {
        HostFiles.dataFolders(environment, home: home).map {
            URL(fileURLWithPath: $0).appendingPathComponent("sounds/freedesktop/stereo")
        }
    }

    func isAudible(_ output: PlatformSoundOutput) -> Bool { loom_sound_audible() }

    func bell() { makeSound(named: "bell")?.play() }

    func playSystemSound(fileURL: URL) -> Bool { makeSound(fileURL: fileURL, byReference: true)?.play() ?? false }

    func makeSound(named name: String) -> LinuxSoundPlayback? {
        file(named: Self.names[name] ?? name).flatMap { makeSound(fileURL: $0, byReference: true) }
    }

    func makeSound(fileURL: URL, byReference: Bool) -> LinuxSoundPlayback? {
        guard let values = try? fileURL.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
              let size = values.fileSize, size <= LinuxFeedback.defaultMaxSoundDataBytes else { return nil }
        return (try? Data(contentsOf: fileURL)).flatMap(makeSound(data:))
    }

    func makeSound(data: Data) -> LinuxSoundPlayback? { data.isEmpty ? nil : HostSound([UInt8](data)) }

    func file(named name: String) -> URL? {
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/") else { return nil }
        var parts = name.split(separator: "-", omittingEmptySubsequences: false)
        while !parts.isEmpty {
            let name = parts.joined(separator: "-")
            for folder in folders {
                for type in ["disabled", "oga", "ogg", "wav"] {
                    let file = folder.appendingPathComponent(name + "." + type)
                    guard FileManager.default.fileExists(atPath: file.path) else { continue }
                    return type == "disabled" ? nil : file
                }
            }
            parts.removeLast()
        }
        return nil
    }
}

extension HostSounds: LinuxCursorHost {
    func applyCursor(_ cursor: LinuxCursorName) {}
    func setCursorVisible(_ visible: Bool) {}
}

private final class HostSound: LinuxSoundPlayback {
    private let bytes: [UInt8]
    private var id: UInt32 = 0
    var volume: Float = 1 {
        didSet { loom_sound_volume(id, volume) }
    }

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    func play() -> Bool {
        stop()
        id = loom_play_bytes(bytes, bytes.count, volume)
        return id != 0
    }

    @discardableResult
    func stop() -> Bool {
        defer { id = 0 }
        loom_sound_stop(id)
        return id != 0
    }
}
