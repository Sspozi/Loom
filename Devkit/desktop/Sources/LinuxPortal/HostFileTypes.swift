import Foundation

struct HostFileTypes {
    private struct Rule {
        let weight: Int
        let length: Int
        let type: String
        let database: Int

        static func best(_ first: Rule?, _ second: Rule?) -> Rule? {
            guard let first else { return second }
            guard let second else { return first }
            return (first.weight, first.length, -first.database) < (second.weight, second.length, -second.database) ? second : first
        }
    }

    private struct Index {
        var names: [String: Rule] = [:]
        var suffixes: [String: Rule] = [:]
        var patterns: [(glob: String, rule: Rule)] = []

        mutating func add(_ glob: String, _ rule: Rule) {
            let isWild = { (text: Substring) in text.contains { "*?[".contains($0) } }
            if !isWild(glob[...]) {
                names[glob] = Rule.best(names[glob], rule)
            } else if glob.hasPrefix("*."), !isWild(glob.dropFirst()) {
                let suffix = String(glob.dropFirst())
                suffixes[suffix] = Rule.best(suffixes[suffix], rule)
            } else {
                patterns.append((glob, rule))
            }
        }

        func bestGlob(for name: String) -> Rule? {
            var found: Rule?
            for dot in name.indices where name[dot] == "." {
                found = Rule.best(found, suffixes[String(name[dot...])])
            }
            for (glob, rule) in patterns where fnmatch(glob, name, 0) == 0 {
                found = Rule.best(found, rule)
            }
            return found
        }
    }

    private var sensitive = Index()
    private var insensitive = Index()

    init(databases: [String]) {
        var overriddenTypes = Set<Substring>()
        for (order, database) in databases.enumerated() {
            guard let text = try? String(contentsOfFile: database + "/mime/globs2", encoding: .utf8) else { continue }
            var overrides = Set<Substring>()
            var previousSensitive: ArraySlice<Substring>?
            for line in text.split(separator: "\n") where !line.hasPrefix("#") {
                let fields = line.split(separator: ":", omittingEmptySubsequences: false)
                let caseSensitive = fields.count > 3 && fields[3].split(separator: ",").contains("cs")
                let unflaggedTwin = fields.count == 3 && fields.prefix(3) == previousSensitive
                previousSensitive = caseSensitive ? fields.prefix(3) : nil
                guard fields.count >= 3, !unflaggedTwin else { continue }
                let type = fields[1]
                if fields[2] == "__NOGLOBS__" {
                    overrides.insert(type)
                } else if !overriddenTypes.contains(type) {
                    add(fields, database: order, caseSensitive: caseSensitive)
                }
            }
            overriddenTypes.formUnion(overrides)
        }
    }

    func type(forFileName name: String) -> String? {
        let folded = name.lowercased()
        if let literal = Rule.best(sensitive.names[name], insensitive.names[folded]) { return literal.type }
        return Rule.best(sensitive.bestGlob(for: name), insensitive.bestGlob(for: folded))?.type
    }

    private mutating func add(_ fields: [Substring], database: Int, caseSensitive: Bool) {
        guard let weight = Int(fields[0]), !fields[2].isEmpty else { return }
        let glob = String(fields[2])
        let rule = Rule(weight: weight, length: glob.count, type: String(fields[1]), database: database)
        if caseSensitive {
            sensitive.add(glob, rule)
        } else {
            insensitive.add(glob.lowercased(), rule)
        }
    }
}
