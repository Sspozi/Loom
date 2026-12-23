import Foundation
import PlatformLinux

final class HostIconTheme {
    private struct Folder {
        let path: String
        let pixels: ClosedRange<Int>
    }

    private struct Theme {
        var folders: [Folder] = []
        var parents: [String] = []
    }

    static let fallbacks = ["Adwaita", "breeze", "hicolor"]

    private let themes: [[Folder]]
    private let lock = NSLock()
    private var known: [String: [LinuxThemeIcon]] = [:]

    init(name: String?, folders: [String]) {
        var themes: [[Folder]] = []
        var seen = Set<String>()
        func add(_ name: String) {
            guard seen.count < 32, seen.insert(name).inserted, let theme = Self.theme(name, in: folders) else { return }
            themes.append(theme.folders)
            theme.parents.filter { $0 != "hicolor" }.forEach(add)
        }
        ([name].compactMap { $0 } + Self.fallbacks).forEach(add)
        themes.append(folders.map { Folder(path: $0, pixels: 1...1024) })
        self.themes = themes
    }

    func icons(named name: String) -> [LinuxThemeIcon] {
        lock.withLock {
            if let icons = known[name] { return icons }
            let icons = name.contains("/") ? [] : find(name)
            known[name] = icons
            return icons
        }
    }

    private func find(_ name: String) -> [LinuxThemeIcon] {
        for folders in themes {
            let icons = folders.flatMap { folder in
                [".png", ".svg"].compactMap { suffix -> LinuxThemeIcon? in
                    let path = "\(folder.path)/\(name)\(suffix)"
                    return FileManager.default.fileExists(atPath: path) ? LinuxThemeIcon(identifier: path, pixels: folder.pixels) : nil
                }
            }
            if !icons.isEmpty { return icons }
        }
        return []
    }

    private static func theme(_ name: String, in folders: [String]) -> Theme? {
        let places = folders.map { "\($0)/\(name)" }.filter { FileManager.default.fileExists(atPath: $0) }
        guard let index = places.lazy.compactMap({ try? String(contentsOfFile: $0 + "/index.theme", encoding: .utf8) }).first else { return nil }
        let sections = sections(index)
        let list = { (key: String) in
            (sections["Icon Theme"]?[key] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.contains("..") }
        }
        let names = (list("Directories") + list("ScaledDirectories")).filter { !$0.hasPrefix("symbolic") }
        return Theme(folders: names.flatMap { name -> [Folder] in
            guard let pixels = sections[name].flatMap(pixels) else { return [] }
            return places.map { "\($0)/\(name)" }.filter { FileManager.default.fileExists(atPath: $0) }.map { Folder(path: $0, pixels: pixels) }
        }, parents: list("Inherits").filter { !$0.contains("/") })
    }

    private static func sections(_ text: String) -> [String: [String: String]] {
        var sections: [String: [String: String]] = [:]
        var section = ""
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.hasPrefix("#") {
            if line.hasPrefix("["), line.hasSuffix("]") {
                section = String(line.dropFirst().dropLast())
            } else if let equals = line.firstIndex(of: "=") {
                let key = line[..<equals].trimmingCharacters(in: .whitespaces)
                sections[section, default: [:]][key] = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return sections
    }

    private static func pixels(_ section: [String: String]) -> ClosedRange<Int>? {
        let number = { (key: String) in section[key].flatMap(Int.init) }
        guard let size = number("Size"), 1...4096 ~= size else { return nil }
        let scale = number("Scale") ?? 1
        let (low, high): (Int, Int)
        switch section["Type"] {
        case "Fixed": (low, high) = (size, size)
        case "Scalable": (low, high) = (number("MinSize") ?? size, number("MaxSize") ?? size)
        default:
            let threshold = number("Threshold") ?? 2
            guard 0...4096 ~= threshold else { return nil }
            (low, high) = (max(1, size - threshold), size + threshold)
        }
        guard 1...16 ~= scale, low > 0, low <= high, high <= 8192 else { return nil }
        return low * scale...high * scale
    }
}
