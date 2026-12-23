import Foundation

struct HostFileTypes {
    private struct Rule {
        let weight: Int
        let length: Int
        let type: String
        let isExact: Bool
    }

    private var names: [String: Rule] = [:]
    private var suffixes: [String: Rule] = [:]
    private var patterns: [(glob: String, rule: Rule)] = []

    init(databases: [String]) {
        for database in databases {
            guard let text = try? String(contentsOfFile: database + "/mime/globs2", encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") where !line.hasPrefix("#") {
                add(line.split(separator: ":", omittingEmptySubsequences: false).map(String.init))
            }
        }
    }

    func type(forFileName name: String) -> String? {
        let found = best(name, isExact: true) ?? best(name.lowercased(), isExact: false)
        return found?.type
    }

    private mutating func add(_ fields: [String]) {
        guard fields.count >= 3, let weight = Int(fields[0]), !fields[2].isEmpty, fields[2] != "__NOGLOBS__" else { return }
        let glob = fields[2]
        let rule = Rule(weight: weight, length: glob.count, type: fields[1], isExact: fields.dropFirst(3).contains { $0.split(separator: ",").contains("cs") })
        let isWild = { (text: Substring) in text.contains { "*?[".contains($0) } }
        if !isWild(glob[...]) {
            keep(rule, at: glob, in: \.names)
        } else if glob.hasPrefix("*."), !isWild(glob.dropFirst()) {
            keep(rule, at: String(glob.dropFirst()), in: \.suffixes)
        } else {
            patterns.append((glob, rule))
        }
    }

    private mutating func keep(_ rule: Rule, at key: String, in rules: WritableKeyPath<HostFileTypes, [String: Rule]>) {
        if let known = self[keyPath: rules][key], known.weight >= rule.weight { return }
        self[keyPath: rules][key] = rule
    }

    private func best(_ name: String, isExact: Bool) -> Rule? {
        var found: [Rule] = []
        if let rule = names[name] { found.append(rule) }
        for dot in name.indices where name[dot] == "." {
            if let rule = suffixes[String(name[dot...])] { found.append(rule) }
        }
        found += patterns.filter { fnmatch($0.glob, name, 0) == 0 }.map(\.rule)
        return found.filter { isExact || !$0.isExact }.max { ($0.weight, $0.length) < ($1.weight, $1.length) }
    }
}
