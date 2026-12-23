import Foundation
import LoomCore

struct Prelude {
    let text: String
    let libraries: LoomLibraries
    let nativeControls: Set<NodeKind>

    private static var known: [URL: Prelude] = [:]

    static func cached(_ file: URL?) throws -> Prelude {
        guard let file else { return try Prelude(nil) }
        if let made = known[file] { return made }
        let made = try Prelude(file)
        known[file] = made
        return made
    }

    init(_ file: URL?) throws {
        guard let file else {
            text = ""
            libraries = .standard
            nativeControls = []
            return
        }
        let folder = file.deletingLastPathComponent()
        let core = try String(contentsOf: file, encoding: .utf8)
        let sources = { (name: String) -> [URL] in
            let files = try? FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent(name), includingPropertiesForKeys: nil)
            return (files ?? []).filter { $0.pathExtension == "loom" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        for module in sources("modules") {
            LoomHostModules.register("telegram:" + module.deletingPathExtension().lastPathComponent, text: try String(contentsOf: module, encoding: .utf8))
        }
        let families = try sources("families").map {
            LoomPreludeBundle.Family(name: $0.deletingPathExtension().lastPathComponent, text: try String(contentsOf: $0, encoding: .utf8))
        }
        let whole = families.isEmpty || LoomPreludeBundle(core) != nil ? core
            : LoomPreludeBundle(core: core + "\n" + (try Self.forwarding(folder.appendingPathComponent("contracts.json"))), families: families).text
        text = Self.expand(whole)
        let telegram = folder.appendingPathComponent("TelegramLibraries.json")
        libraries = try Self.registry(telegram)
        nativeControls = FileManager.default.fileExists(atPath: telegram.path) ? [.textField] : []
    }

    private struct Contracts: Decodable {
        struct Link: Decodable {
            let base, variant, component: String?
            let map: [String: String]?
            let content: Bool?
            let parameters: [String]?
        }

        let contracts: [String: Link]
    }

    private static func forwarding(_ file: URL) throws -> String {
        guard FileManager.default.fileExists(atPath: file.path) else { return "" }
        let links = try JSONDecoder().decode(Contracts.self, from: Data(contentsOf: file)).contracts
        func component(_ name: String) -> String { links[name]?.component ?? name }
        return links.sorted { $0.key < $1.key }.compactMap { name, link -> String? in
            guard let base = link.base, let parameters = link.parameters else { return nil }
            var arguments = parameters.map { parameter -> String in
                let key = String(parameter.prefix { !" =:".contains($0) })
                return "\(link.map?[key] ?? key): \(key)"
            }
            if let variant = link.variant { arguments.append("variant: .\(variant)") }
            let call = "\(component(base))(\(arguments.joined(separator: ", ")))" + (link.content == true ? " { content }" : "")
            return "component \(component(name))(\(parameters.joined(separator: ", "))) { \(call) }\n"
        }.joined()
    }

    private static func expand(_ text: String) -> String {
        guard text.contains("{{") else { return text }
        let alphas = [0.6] + (0...32).map { i -> Double in
            let t = Double(i) / 32
            return 0.6 * (1 - t * t * t * (t * (t * 6 - 15) + 10))
        }
        let colors = "[" + alphas.map { "color(.background, opacity: \($0))" }.joined(separator: ", ") + "]"
        let stops = "[0.0, " + (0...32).map { String(0.4 + 0.6 * Double($0) / 32) }.joined(separator: ", ") + "]"
        return text.replacingOccurrences(of: "{{barFadeColors}}", with: colors).replacingOccurrences(of: "{{barFadeStops}}", with: stops)
    }

    private struct Declaration: Decodable {
        struct Function: Decodable {
            let name, summary, kind, access: String
            let parameters, parameterTypes: [String]?
            let optional: Int?
            let returnType: String?
        }

        let name, summary: String
        let scope: String?
        let functions: [Function]
    }

    private static func registry(_ file: URL) throws -> LoomLibraries {
        guard FileManager.default.fileExists(atPath: file.path) else { return .standard }
        let kinds: [String: LoomFunction.Kind] = ["action": .action, "async": .async, "pure": .pure, "source": .source]
        let declared = LoomLibraries()
        for library in LoomLibraries.standard.libraries.values { declared.declare(library) }
        for entry in try JSONDecoder().decode([Declaration].self, from: Data(contentsOf: file)) where entry.scope != "host" {
            let prefix = entry.name + "."
            declared.declare(LoomLibrary(name: entry.name, summary: entry.summary, functions: try entry.functions.map { f in
                guard let kind = kinds[f.kind], let access = LoomAccess.allCases.first(where: { $0.name == f.access }) else { throw Failure("bad declaration \(f.name)") }
                return LoomFunction(f.name.hasPrefix(prefix) ? f.name : prefix + f.name, f.parameters ?? [], parameterTypes: f.parameterTypes ?? [],
                                    optional: f.optional ?? 0, kind: kind, access: access, returnType: f.returnType, summary: f.summary)
            }))
        }
        let registry = LoomLibraries.standard.merged(with: declared)
        if registry.function("ui.pass", kind: .action) != nil {
            registry.implementAction("ui.pass") { _, call in (call.origin as? Screen)?.passEvent() }
        }
        Screen.implementMenu(in: registry)
        Screen.implementConfirm(in: registry)
        if registry.function("ui.focus", kind: .action) != nil {
            registry.implementAction("ui.focus") { arguments, call in
                guard let id = arguments.first?.asString else { return }
                (call.origin as? Screen)?.wantFocus(id, selectAll: arguments.count > 1 && arguments[1].isTruthy)
            }
        }
        if registry.function("ui.unfocus", kind: .action) != nil {
            registry.implementAction("ui.unfocus") { _, call in (call.origin as? Screen)?.endEditing() }
        }
        return registry
    }
}

final class Environment: LoomEnvironment {
    var strings: [String: String] = [:]
    var sizes: (String) -> CGSize? = { _ in nil }
    var symbols: (String) -> Bool = { _ in false }

    init(_ file: URL?) throws {
        guard let file else { return }
        strings = try Self.parse(String(contentsOf: file, encoding: .utf8))
    }

    static func parse(_ text: String) throws -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            let body = line.trimmingCharacters(in: .whitespaces)
            guard body.hasPrefix("\"") else { continue }
            let record = body.dropFirst().dropLast(2)
            guard body.hasSuffix("\";"), let pair = record.range(of: "\" = \"") else { throw Failure("bad string line: \(line)") }
            func clean(_ s: Substring) -> String {
                var scalars = s.unicodeScalars.makeIterator()
                var decoded = String.UnicodeScalarView()
                while let scalar = scalars.next() {
                    guard scalar == "\\", let following = scalars.next() else {
                        decoded.append(scalar)
                        continue
                    }
                    switch following {
                    case "n": decoded.append("\n")
                    case "\\", "\"": decoded.append(following)
                    default:
                        decoded.append(scalar)
                        decoded.append(following)
                    }
                }
                return String(decoded)
            }
            result[clean(record[..<pair.lowerBound])] = clean(record[pair.upperBound...])
        }
        return result
    }

    func localized(_ key: String) -> String {
        if let known = strings[key] { return known }
        if key.contains(".") { Log.missing("string", key) }
        return key
    }

    func formatted(_ key: String, _ args: [Value]) -> String? {
        let count = args.first?.asInt
        let template: String?
        if let count, key.hasSuffix("_other") {
            let base = String(key.dropLast("_other".count))
            template = strings[base + (count.magnitude == 1 ? "_one" : "_other")] ?? strings[key] ?? strings[base + "_countable"]
        } else {
            template = count.flatMap({ strings[key + ($0 == 1 ? "_one" : "_other")] ?? strings[key + "_countable"] }) ?? strings[key]
        }
        guard let format = template else { return nil }
        var out = "", next = 0
        var rest = format[...]
        while let mark = rest.firstIndex(of: "%") {
            out += rest[..<mark]
            rest = rest[rest.index(after: mark)...]
            if rest.first == "%" {
                out += "%"
                rest.removeFirst()
                continue
            }
            var index = next
            if let dollar = rest.firstIndex(of: "$"), let at = Int(rest[..<dollar]) {
                index = at - 1
                rest = rest[rest.index(after: dollar)...]
            } else {
                next += 1
            }
            while rest.first == "l" { rest.removeFirst() }
            if rest.first == "@" || rest.first == "d" { rest.removeFirst() }
            if args.indices.contains(index) { out += args[index].text }
        }
        return out + rest
    }

    func imageSize(_ name: String) -> CGSize? { sizes(name) }

    func drawsSymbol(_ name: String) -> Bool? { symbols(name) }
}
