#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformServices
import PlatformWindows

final class HostSounds: WindowsSoundHost {
    private static let names = ["Glass": "Windows Notify System Generic"]
    private let media: URL

    init(media: URL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows").appendingPathComponent("Media")) {
        self.media = media
    }

    func isAudible(_ output: PlatformSoundOutput) -> Bool { loom_sound_audible() }

    func beep() { loom_sound_beep() }

    func playSystemSound(fileURL: URL) -> Bool { makeSound(fileURL: fileURL, byReference: true)?.play() ?? false }

    func makeSound(named name: String) -> WindowsSoundPlayback? {
        guard name.rangeOfCharacter(from: CharacterSet(charactersIn: "\\/:")) == nil else { return nil }
        return makeSound(fileURL: media.appendingPathComponent((Self.names[name] ?? name) + ".wav"), byReference: true)
    }

    func makeSound(fileURL: URL, byReference: Bool) -> WindowsSoundPlayback? {
        guard let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= WindowsFeedback.defaultMaxSoundDataBytes else { return nil }
        return (try? Data(contentsOf: fileURL)).flatMap(makeSound(data:))
    }

    func makeSound(data: Data) -> WindowsSoundPlayback? { data.isEmpty ? nil : HostSound([UInt8](data)) }
}

extension HostSounds: WindowsCursorHost {
    func applyCursor(_ resource: WindowsCursorResource) {}
    func setCursorVisible(_ visible: Bool) { loom_cursor_visible(visible) }
}

private final class HostSound: WindowsSoundPlayback {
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
#endif
