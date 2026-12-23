import Foundation
import LoomCore

struct Failure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) { self.description = description }
}

struct Options {
    struct HelpRequested: Error {}

    enum Step {
        case click(Double, Double), tap(String), select(CGPoint, CGPoint, clicks: UInt32), menu(Double, Double), hover(Double, Double), scroll(Double, Double, Double, Double), swipe(Double, Double, Double), pinch(Double, Double, Double), type(String), key(String), preedit(String, UInt32, UInt32), commit(String), files(Double, Double, [String], released: Bool), mouse(UInt32, Double, Double), wait(Double), handle(String, [Value]), fill(String, String), scrollFirst(Double)
    }

    static let usage = """
    usage: LoomDesktop [screen.loom] [--mock file.json] [--prelude prelude.loom] [--scenario name] [--theme file.json[:name]]
                       [--icons folder|set.lvt] [--strings file.strings] [--media file.json] [--size WxH] [--scale n] [--verbose] [--fixture]
                       [--shot out.png] [--element id] [--tree out.json] [--click x,y] [--tap id] [--menu x,y] [--hover x,y] [--scroll x,y,dx,dy] [--type text] [--key name]
                       [--preedit text[@start,end]] [--commit text] [--drag x,y,path[,path]] [--drop x,y,path[,path]]
                       [--select x,y,x,y,clicks] [--swipe x,y,dx] [--pinch x,y,scale] [--wait seconds] [--glass gpui|flat]
                       [--mouse-down x,y] [--mouse-drag x,y] [--mouse-up x,y]
                       [--bench scenario --json out.json] [--frames 240]
    """

    let screen: URL?
    var mock: URL?
    var prelude: URL?
    var scenario: String?
    var theme: URL?
    private var screenThemeName: String?
    private var explicitThemeName: String?
    var icons: URL?
    var strings: URL?
    var media: URL?
    var size: CGSize?
    var scale = 2.0
    var shot: String?
    var element: String?
    var tree: URL?
    var steps: [Step] = []
    var verbose = false
    var isFixture = false
    var bench: String?
    var glass: GlassBackend?
    var report: URL?
    var frames = 240
    var background: String?
    var title: String?
    let home: Bool

    private static func start() -> URL? {
        guard var base = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent() else { return nil }
        while base.pathComponents.count > 1 {
            let page = base.appendingPathComponent("demo/home.loom")
            if FileManager.default.fileExists(atPath: page.path) { return page }
            base.deleteLastPathComponent()
        }
        return nil
    }

    static func defaults(_ file: URL) throws -> [String: Defaults] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [:] }
        return try JSONDecoder().decode([String: Defaults].self, from: Data(contentsOf: file))
    }

    func resolvedTheme(mockTheme: String?, systemIsDark: Bool = false) -> String {
        explicitThemeName ?? (mockTheme == "dark" ? "Night" : screenThemeName ?? (mockTheme == nil && systemIsDark ? "Night" : "Day"))
    }

    var followsSystem: Bool { shot == nil && bench == nil }

    struct Defaults: Decodable {
        let title: String?
        let mock: String?
        let scenario: String?
        let theme: String?
        let background: String?
        let width: Double?
        let height: Double?
    }

    init(_ arguments: [String]) throws {
        var screen: String?
        var rest = arguments[...]
        func numbers(_ text: String, _ count: Int, _ name: String) throws -> [Double] {
            let parts = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "," || $0 == "x" })
            let invalid = Failure("\(name) needs \(count) numbers")
            guard parts.count == count else { throw invalid }
            return try parts.map {
                guard let value = Double($0), value.isFinite else { throw invalid }
                return value
            }
        }
        while let argument = rest.popFirst() {
            guard argument.hasPrefix("--") else {
                guard screen == nil else { throw Failure("one screen only\n" + Self.usage) }
                screen = argument
                continue
            }
            if argument == "--help" { throw HelpRequested() }
            if argument == "--verbose" {
                verbose = true
                continue
            }
            if argument == "--fixture" {
                isFixture = true
                continue
            }
            guard let value = rest.popFirst() else { throw Failure("\(argument) needs a value\n" + Self.usage) }
            switch argument {
            case "--mock": mock = URL(fileURLWithPath: value)
            case "--prelude": prelude = URL(fileURLWithPath: value)
            case "--scenario": scenario = value
            case "--theme":
                if let mark = value.range(of: ".json:", options: .caseInsensitive) {
                    theme = URL(fileURLWithPath: String(value[..<mark.upperBound].dropLast()))
                    explicitThemeName = String(value[mark.upperBound...])
                } else if value.lowercased().hasSuffix(".json") {
                    theme = URL(fileURLWithPath: value)
                } else {
                    explicitThemeName = value
                }
            case "--icons": icons = URL(fileURLWithPath: value)
            case "--strings": strings = URL(fileURLWithPath: value)
            case "--media": media = URL(fileURLWithPath: value)
            case "--size":
                let v = try numbers(value, 2, argument)
                size = CGSize(width: v[0], height: v[1])
            case "--scale": scale = try numbers(value, 1, argument)[0]
            case "--shot": shot = value
            case "--element": element = value
            case "--tree": tree = URL(fileURLWithPath: value)
            case "--click": let v = try numbers(value, 2, argument); steps.append(.click(v[0], v[1]))
            case "--tap": steps.append(.tap(value))
            case "--select": let v = try numbers(value, 5, argument); steps.append(.select(CGPoint(x: v[0], y: v[1]), CGPoint(x: v[2], y: v[3]), clicks: UInt32(max(1, min(3, v[4])))))
            case "--menu": let v = try numbers(value, 2, argument); steps.append(.menu(v[0], v[1]))
            case "--hover": let v = try numbers(value, 2, argument); steps.append(.hover(v[0], v[1]))
            case "--scroll": let v = try numbers(value, 4, argument); steps.append(.scroll(v[0], v[1], v[2], v[3]))
            case "--swipe": let v = try numbers(value, 3, argument); steps.append(.swipe(v[0], v[1], v[2]))
            case "--pinch": let v = try numbers(value, 3, argument); steps.append(.pinch(v[0], v[1], v[2]))
            case "--type": steps.append(.type(value))
            case "--key": steps.append(.key(value))
            case "--commit": steps.append(.commit(value))
            case "--preedit":
                steps.append(Self.preedit(value))
            case "--drag", "--drop":
                let parts = value.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                let paths = parts.dropFirst(2)
                guard !paths.isEmpty, !paths.contains("") else { throw Failure("\(argument) needs x,y,path") }
                guard paths.allSatisfy({ !$0.utf8.contains(10) }) else { throw Failure("\(argument) paths cannot contain newlines") }
                let v = try numbers(parts[0] + "," + parts[1], 2, argument)
                steps.append(.files(v[0], v[1], Array(paths), released: argument == "--drop"))
            case "--bench": bench = value
            case "--glass":
                guard let chosen = GlassBackend(rawValue: value) else { throw Failure("--glass needs gpui or flat") }
                glass = chosen
            case "--mouse-down", "--mouse-drag", "--mouse-up":
                let v = try numbers(value, 2, argument)
                steps.append(.mouse(argument == "--mouse-down" ? 1 : argument == "--mouse-drag" ? 3 : 2, v[0], v[1]))
            case "--json": report = URL(fileURLWithPath: value)
            case "--frames":
                guard let count = Int(value), count > 0 else { throw Failure("--frames needs a positive integer") }
                frames = count
            case "--wait": steps.append(.wait(try numbers(value, 1, argument)[0]))
            default: throw Failure("unknown option \(argument)\n" + Self.usage)
            }
        }
        if element != nil, shot == nil { throw Failure("--element needs --shot") }
        if tree != nil, shot == nil { throw Failure("--tree needs --shot") }
        home = screen == nil && bench == nil
        if let screen {
            self.screen = URL(fileURLWithPath: screen)
        } else if bench != nil {
            self.screen = nil
            return
        } else {
            self.screen = Self.start()
        }
        guard let file = self.screen else { throw Failure(Self.usage) }
        let folder = file.deletingLastPathComponent()
        func find(_ name: String) -> URL? {
            var base = folder
            for _ in 0..<4 {
                for file in [base.appendingPathComponent(name), base.appendingPathComponent("assets/" + name)] where FileManager.default.fileExists(atPath: file.path) { return file }
                base.deleteLastPathComponent()
            }
            return nil
        }
        let beside = file.deletingPathExtension().appendingPathExtension("mock.json")
        let shared = folder.appendingPathComponent("desktop.json")
        if let own = try Self.defaults(shared)[file.deletingPathExtension().lastPathComponent] {
            title = own.title
            if mock == nil {
                if let name = own.mock, scenario == nil { mock = folder.appendingPathComponent(name) }
                scenario = scenario ?? own.scenario
            }
            background = own.background
            if theme == nil, explicitThemeName == nil, let name = own.theme { screenThemeName = name }
            if size == nil, let width = own.width, let height = own.height { size = CGSize(width: width, height: height) }
        }
        for file in [beside, file.deletingPathExtension().appendingPathExtension("mock.loom")] where mock == nil && FileManager.default.fileExists(atPath: file.path) { mock = file }
        prelude = prelude ?? find("prelude/prelude.loom") ?? find("prelude.loom")
        theme = theme ?? find("theme/themes.json")
        icons = icons ?? find("icons") ?? find("icons.lvt")
        strings = strings ?? find("Localizable.strings")
        media = media ?? find("media/media.json")
    }

    private static func preedit(_ value: String) -> Step {
        guard let mark = value.lastIndex(of: "@") else { return .preedit(value, .max, .max) }
        let offsets = value[value.index(after: mark)...].split(separator: ",", omittingEmptySubsequences: false)
        guard offsets.count == 2, let start = Double(offsets[0]), let end = Double(offsets[1]),
              start.isFinite, end.isFinite else { return .preedit(value, .max, .max) }
        let lower = UInt32(max(0, min(1_048_576, start)))
        let upper = UInt32(max(0, min(1_048_576, end)))
        return .preedit(String(value[..<mark]), lower, upper)
    }
}
