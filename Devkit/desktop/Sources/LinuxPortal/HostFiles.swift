import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices

final class HostFiles {
    static let shared = HostFiles()
    private static let lock = NSLock()
    private static var themeName: String?

    private lazy var types = HostFileTypes(databases: Self.dataFolders())
    private lazy var theme = HostIconTheme(name: Self.currentTheme(), folders: Self.iconFolders())
    private let lock = NSLock()

    static func dataFolders(_ environment: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()) -> [String] {
        let user = environment["XDG_DATA_HOME"] ?? ""
        let shared = (environment["XDG_DATA_DIRS"] ?? "").split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
        return [user.hasPrefix("/") ? user : home + "/.local/share"] + (shared.isEmpty ? ["/usr/local/share", "/usr/share"] : shared)
    }

    static func iconFolders(_ environment: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()) -> [String] {
        [home + "/.icons"] + dataFolders(environment, home: home).map { $0 + "/icons" } + ["/usr/share/pixmaps"]
    }

    func mimeType(forFileName name: String) -> String? {
        lock.withLock { types }.type(forFileName: name)
    }

    func icons(named name: String) -> [LinuxThemeIcon] {
        lock.withLock { theme }.icons(named: name)
    }

    static func picture(at path: String, pixels: Int) -> LinuxThumbnailPicture? {
        let picture = loom_file_picture(path, UInt32(clamping: pixels))
        let count = Int(picture.width) * Int(picture.height) * 4
        var bytes = [UInt8](repeating: 0, count: count + Int(picture.uri) + Int(picture.modified))
        guard count > 0, loom_file_picture_copy(&bytes, bytes.count) else { return nil }
        let text = { (range: Range<Int>) in range.isEmpty ? nil : String(decoding: bytes[range], as: UTF8.self) }
        let uri = count..<(count + Int(picture.uri))
        return PlatformImage(width: Int(picture.width), height: Int(picture.height), pixels: PlatformPixels(premultipliedRGBA: Data(bytes[..<count]))).map {
            LinuxThumbnailPicture(image: $0, uri: text(uri), modificationTime: text(uri.upperBound..<bytes.count))
        }
    }

    private static func currentTheme() -> String? {
        loom_file_icon_theme { name in
            let name = String(cString: name)
            HostFiles.lock.withLock { HostFiles.themeName = name }
        }
        return lock.withLock { themeName }
    }
}

final class HostThumbnails {
    private static let lock = NSLock()
    private static var isConnected = false
    private static var lastID: UInt32 = 0
    private static var waiting: [UInt32: () -> Void] = [:]

    static func create(_ request: LinuxThumbnailRequest, finished: @escaping () -> Void) -> PlatformObservation {
        let id = lock.withLock { () -> UInt32? in
            if !isConnected { isConnected = loom_thumbnails_connect { HostThumbnails.finish($0) } }
            guard isConnected else { return nil }
            lastID &+= 1
            waiting[lastID] = finished
            return lastID
        }
        guard let id else {
            finished()
            return PlatformBlockObservation {}
        }
        if !loom_thumbnails_queue(id, request.uri, request.mimeType, request.flavor.rawValue) { finish(id) }
        return PlatformBlockObservation {
            if lock.withLock({ waiting.removeValue(forKey: id) }) != nil { loom_thumbnails_cancel(id) }
        }
    }

    private static func finish(_ id: UInt32) {
        lock.withLock { waiting.removeValue(forKey: id) }?()
    }
}

extension HostPortalBus: LinuxFileIconBus, LinuxThumbnailBus {
    public func mimeType(forFileName name: String) -> String? { HostFiles.shared.mimeType(forFileName: name) }
    public func icons(named name: String) -> [LinuxThemeIcon] { HostFiles.shared.icons(named: name) }
    public func loadIcon(_ icon: LinuxThemeIcon, pixels: Int) -> PlatformImage? { HostFiles.picture(at: icon.identifier, pixels: icon.identifier.hasSuffix(".svg") ? pixels : 1024)?.image }
    public func decodeThumbnail(at path: String, maximumPixels: Int) -> LinuxThumbnailPicture? { HostFiles.picture(at: path, pixels: maximumPixels) }
    public func createThumbnail(_ request: LinuxThumbnailRequest, finished: @escaping () -> Void) -> PlatformObservation { HostThumbnails.create(request, finished: finished) }
}
