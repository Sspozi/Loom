import CLoomHost
import Foundation
import LoomCompiler
import LoomCore

struct HostPicture {
    let id: UInt32
    var next: Double?
}

final class Images {
    enum Art {
        case vector(LoomVector, Icon)
        case bitmap(UInt32, scale: Double)
    }

    struct Plate {
        let shape: String
        let color: ColorRef
        let inset: Double
        let side: Double

        init?(_ text: String) {
            let parts = text.split(separator: ":").map(String.init)
            guard parts.count == 4, let color = ColorRef(string: parts[1]), let inset = Double(parts[2]), let side = Double(parts[3]), side > 0 else { return nil }
            (shape, self.color, self.inset, self.side) = (parts[0], color, inset, side)
        }
    }

    struct Icon: Decodable {
        var file: String
        var tint: String?
        var plate: String?
        var flip: Bool?
        var mirror: Bool?
        var zoom: Double?

        var base: Plate? { plate.flatMap(Plate.init) }
    }

    private let folder: URL?
    private let icons: [String: Icon]
    private let mediaFolder: URL?
    private let media: [String: String]
    private var arts: [String: Art?] = [:]
    private(set) var handles: [String: UInt32] = [:]
    private var paths: [String: LoomVector?] = [:]
    private var registeredImages: [String: (revision: Int, image: LoomLottieImage)] = [:]
    private var registryObserver: NSObjectProtocol?
    private let iconSet: LoomIconCatalog?
    private let grays = GrayImages()
    let samples = SampledImages()
    let bitmapScale = 2.0
    var probe: (UInt32) -> (state: UInt32, size: CGSize) = { (loom_image_state($0), CGSize(width: Double(loom_image_width($0)), height: Double(loom_image_height($0)))) }

    init(icons: URL?, media: URL?) throws {
        let isSet = icons?.pathExtension.lowercased() == "lvt"
        iconSet = isSet ? try icons.map(LoomIconCatalog.init(file:)) : nil
        let folder = isSet ? nil : icons
        self.folder = folder
        let index = folder?.appendingPathComponent("icons.json")
        if let index, FileManager.default.fileExists(atPath: index.path) {
            self.icons = try JSONDecoder().decode([String: Icon].self, from: Data(contentsOf: index))
        } else {
            self.icons = [:]
        }
        mediaFolder = media?.deletingLastPathComponent()
        self.media = try media.map { try JSONDecoder().decode([String: String].self, from: Data(contentsOf: $0)) } ?? [:]
        registryObserver = NotificationCenter.default.addObserver(forName: LoomMediaData.didChange, object: nil, queue: nil) { [weak self] notification in
            guard let self, let id = notification.userInfo?[LoomMediaData.changedIDKey] as? String else { return }
            self.closeRegisteredImage(id)
            loom_host_redraw()
        }
    }

    deinit {
        if let registryObserver { NotificationCenter.default.removeObserver(registryObserver) }
        for item in registeredImages.values { loom_image_close_lottie(item.image) }
    }

    private func closeRegisteredImage(_ id: String) {
        if let item = registeredImages.removeValue(forKey: id) {
            samples.discard(item.image.id)
            loom_image_close_lottie(item.image)
        }
    }

    func registeredPicture(_ source: LoomMediaSource) -> (image: LoomLottieImage, revision: Int)? {
        guard source.kind == "lottie", let id = source.dataID, let payload = source.payload else { return nil }
        if let known = registeredImages[id], known.revision == payload.revision, loom_image_lottie_exists(known.image) {
            return known
        }
        closeRegisteredImage(id)
        guard !payload.data.isEmpty, payload.data.count <= loom_image_lottie_limit() else { return nil }
        let bytes = [UInt8](payload.data)
        let image = loom_image_load_lottie(bytes, bytes.count)
        guard image.id != 0 else { return nil }
        registeredImages[id] = (payload.revision, image)
        return (image, payload.revision)
    }

    private func open(_ url: URL) -> UInt32 {
        if let known = handles[url.path] { return known }
        let id = loom_image_open(url.path)
        handles[url.path] = id
        return id
    }

    func art(_ name: String) -> Art? {
        if let known = arts[name] { return known }
        let made = packed(name).map { .vector($0, Icon(file: name)) } ?? load(name)
        if made == nil { Log.missing("image", name) }
        arts[name] = .some(made)
        return made
    }

    func holds(_ name: String) -> Bool {
        if let known = arts[name] { return known != nil }
        return lookup(name) != nil || packed(name) != nil || icon(name) != nil
    }

    private func packed(_ name: String) -> LoomVector? {
        lookup(name) == nil ? iconSet?.vector(named: name) : nil
    }

    func takesInk(_ name: String) -> Bool { iconSet != nil && packed(name) != nil }

    func gray(_ name: String) -> Art? {
        switch art(name) {
        case let .vector(vector, icon)?: return .vector(grays.vector(name, vector), icon)
        case let .bitmap(id, scale)?: return grays.picture(id).map { .bitmap($0, scale: scale) }
        case nil: return nil
        }
    }

    static func isSymbol(_ name: String) -> Bool { !name.isEmpty && name.utf8.allSatisfy { 97...122 ~= $0 || 48...57 ~= $0 || $0 == 46 } }

    func prepare(_ names: [String]) {
        for name in names where arts[name] == nil {
            if let file = lookup(name) {
                _ = open(file)
            } else if let (file, _) = icon(name), !Self.isDrawing(file) {
                _ = open(file)
            }
        }
    }

    private static func isDrawing(_ file: URL) -> Bool { file.pathExtension.lowercased() == "svg" }

    private func icon(_ name: String) -> (file: URL, entry: Icon)? {
        guard let folder else { return nil }
        let entry = icons[name] ?? Self.named(name)
        let file = folder.appendingPathComponent(entry.file).standardizedFileURL
        guard file.path.hasPrefix(folder.standardizedFileURL.path + "/"), FileManager.default.fileExists(atPath: file.path) else { return nil }
        return (file, entry)
    }

    private func load(_ name: String) -> Art? {
        if let file = lookup(name) { return .bitmap(open(file), scale: 1) }
        guard let (file, entry) = icon(name) else { return nil }
        guard Self.isDrawing(file) else { return .bitmap(open(file), scale: bitmapScale) }
        do {
            return .vector(try LoomSVG.compile(String(contentsOf: file, encoding: .utf8)).vector, entry)
        } catch {
            Log.warn("\(file.lastPathComponent): \(error)")
            return nil
        }
    }

    private static func named(_ name: String) -> Icon {
        let parts = name.split(separator: ":").map(String.init)
        if parts.count > 1, parts[0] == "theme" {
            return Icon(file: parts[1] + ".svg", tint: parts.count > 2 ? parts[2] + (parts.count > 3 ? "@" + parts[3] : "") : nil)
        }
        if parts.count > 3, parts[0] == "symbol" { return Icon(file: "symbol." + parts[1] + ".svg", tint: parts[3] == "gray" ? "secondary" : parts[3]) }
        return Icon(file: (name.hasPrefix("icon.") ? String(name.dropFirst(5)) : name) + ".svg")
    }

    private func lookup(_ name: String) -> URL? {
        guard let mediaFolder, !name.isEmpty else { return nil }
        let file = media[name] ?? media.filter { $0.key.hasSuffix("*") && name.hasPrefix($0.key.dropLast()) }.max { $0.key.count < $1.key.count }?.value
        return file.map { mediaFolder.appendingPathComponent($0) }
    }

    var host: ((String, CGSize) -> HostPicture?)?

    func picture(_ name: String) -> UInt32? { lookup(name).map(open) }

    func kind(_ name: String) -> LoomContentTransition.Picture {
        name.isEmpty ? .none : lookup(name) != nil || art(name) == nil ? .hosted : .plain
    }

    func size(_ name: String) -> CGSize? {
        switch art(name) {
        case let .vector(vector, icon)?:
            if let base = icon.base { return CGSize(width: base.side, height: base.side) }
            let zoom = CGFloat(icon.zoom ?? 1)
            return CGSize(width: vector.size.width * zoom, height: vector.size.height * zoom)
        case let .bitmap(id, scale)?:
            let bitmap = probe(id)
            guard bitmap.state == 1 else { return nil }
            return CGSize(width: bitmap.size.width / scale, height: bitmap.size.height / scale)
        case nil: return nil
        }
    }

    func loading(_ name: String) -> Bool {
        guard case let .bitmap(id, _)? = art(name) else { return false }
        return probe(id).state == 0
    }

    static func compilePath(_ data: String) -> LoomVector? {
        let clean = data.filter { $0 != "\"" && $0 != "<" && $0 != "&" }
        return try? LoomSVG.compile("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100\" height=\"100\" viewBox=\"0 0 100 100\"><path d=\"\(clean)\"/></svg>").vector
    }

    func path(_ data: String) -> LoomVector? {
        if let known = paths[data] { return known }
        let made = Self.compilePath(data)
        if paths.count > 512 { paths.removeAll() }
        paths[data] = .some(made)
        return made
    }
}
