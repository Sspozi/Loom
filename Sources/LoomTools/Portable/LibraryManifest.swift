import Foundation
import LoomCore

public struct LoomLibraryManifest: Codable {
    struct Function: Codable {
        struct Parameter: Codable {
            let name: String
            let type: String
            let nullable: Bool
        }

        let name: String
        let parameters: [String]
        let parameterDetails: [Parameter]?
        let optional: Int
        let kind: String
        let access: String
        let summary: String
        let permission: String?
        let returnType: String?
        let examples: [String]?
        let sensitive: String?
    }

    let name: String
    let summary: String
    let binding: String?
    let functions: [Function]

    public static func load(_ file: URL) throws -> LoomLibrary {
        let manifest = try LoomPortableJSON.decode(Self.self, file: file)
        var seen = Set<String>()
        guard !manifest.name.isEmpty, !manifest.name.contains(".") else {
            throw LoomToolError("invalid library name \(manifest.name)")
        }
        let functions = try manifest.functions.map { function -> LoomFunction in
            let kind: LoomFunction.Kind
            switch function.kind {
            case "source": kind = .source
            case "action": kind = .action
            case "pure": kind = .pure
            case "async": kind = .async
            default: throw LoomToolError("invalid function kind \(function.kind)")
            }
            let dedupeKey = function.name + "#" + (kind == .async ? "async" : "sync")
            guard function.name.hasPrefix(manifest.name + "."), seen.insert(dedupeKey).inserted,
                  (0...function.parameters.count).contains(function.optional) else {
                throw LoomToolError("invalid library declaration for \(function.name)")
            }
            guard let access = LoomAccess.allCases.first(where: { $0.name == function.access }) else {
                throw LoomToolError("invalid function access \(function.access)")
            }
            var sensitive: LoomSensitivity?
            if let name = function.sensitive {
                guard let value = LoomSensitivity.allCases.first(where: { String(describing: $0) == name }) else {
                    throw LoomToolError("invalid function sensitivity \(name)")
                }
                sensitive = value
            }
            let types: [String]
            if let details = function.parameterDetails, details.map(\.name) == function.parameters {
                types = details.map { $0.type + ($0.nullable ? "?" : "") }
            } else {
                types = []
            }
            return LoomFunction(function.name, function.parameters, parameterTypes: types, optional: function.optional,
                                kind: kind, access: access, returnType: function.returnType, permission: function.permission,
                                example: function.examples?.first, sensitive: sensitive, summary: function.summary)
        }
        return LoomLibrary(name: manifest.name, summary: manifest.summary, binding: manifest.binding, functions: functions)
    }

    public static func data(_ library: LoomLibrary) throws -> Data {
        let functions = library.functions.map { function -> Function in
            let kind: String
            switch function.kind {
            case .pure: kind = "pure"
            case .action: kind = "action"
            case .source: kind = "source"
            case .async: kind = "async"
            }
            let details = function.parameterTypes.count == function.parameters.count && !function.parameters.isEmpty
                ? zip(function.parameters, function.parameterTypes).map { name, type in
                    Function.Parameter(name: name, type: type.hasSuffix("?") ? String(type.dropLast()) : type, nullable: type.hasSuffix("?"))
                }
                : nil
            return Function(name: function.name, parameters: function.parameters, parameterDetails: details, optional: function.optional,
                            kind: kind, access: function.access.name, summary: function.summary, permission: function.permission,
                            returnType: function.returnType, examples: function.example.map { [$0] }, sensitive: function.sensitive.map { String(describing: $0) })
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(LoomLibraryManifest(name: library.name, summary: library.summary, binding: library.binding, functions: functions))
    }
}
