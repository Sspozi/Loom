import Foundation
import LoomCore

extension Codegen {
    static let navGridLabels: Set<String> = ["id", "origin", "size", "cell", "blocked", "open"]
    static let navShapeKeys: Set<String> = ["x", "z", "r", "radius", "w", "width", "d", "depth", "rot", "rotation"]
    static let navGridUsage = "NavGrid takes an id, then origin: [x, z], size: [w, d], cell:, blocked: and open:"

    static func navNumbers(_ e: ExprAST) -> [Double]? {
        guard case let .list(items) = e else { return nil }
        var out: [Double] = []
        for item in items {
            switch item {
            case let .literal(v):
                guard let d = v.asDouble, d.isFinite else { return nil }
                out.append(d)
            case let .unary(.neg, .literal(v)):
                guard let d = v.asDouble, d.isFinite else { return nil }
                out.append(-d)
            default:
                return nil
            }
        }
        return out
    }

    static func isSingleValue(_ e: ExprAST) -> Bool {
        switch e {
        case let .literal(value): return value != .null
        case .record, .unary(.neg, .literal): return true
        default: return false
        }
    }

    func navShapes(_ label: String, _ e: ExprAST, _ loc: Location) throws {
        guard case let .list(items) = e else {
            if Codegen.isSingleValue(e) { throw error("NavGrid(\(label):) is a list of shapes such as [[x, z, r]] or [[x, z, w, d]]", loc) }
            return
        }
        for item in items {
            if case .list = item, let n = Codegen.navNumbers(item) {
                guard (3...5).contains(n.count), n[2] > 0, n.count < 4 || n[3] > 0 else {
                    throw error("NavGrid(\(label):) takes [x, z, r] circles, [x, z, w, d] boxes and [x, z, w, d, degrees] turned boxes with positive sizes", loc)
                }
            } else if case let .literal(value) = item, value != .null {
                throw error("NavGrid(\(label):) is a list of shapes such as [[x, z, r]] or [[x, z, w, d]], not a list of numbers", loc)
            } else if case let .record(fields) = item {
                for (key, _) in fields where !Codegen.navShapeKeys.contains(key) {
                    throw error("NavGrid(\(label):) shapes are records of x, z and r, or x, z, w, d and rot", loc)
                }
            }
        }
    }

    mutating func navGridNode(_ args: [Arg], _ children: [ViewAST]?, _ trailing: [StmtAST]?, _ modifiers: [Modifier], _ scope: Scope, _ loc: Location) throws -> [Int32] {
        guard children == nil, trailing == nil else { throw error("NavGrid takes no children or action", loc) }
        var fields: [(String, ExprAST)] = []
        var ids: [Modifier] = []
        for (i, a) in args.enumerated() {
            let loc = a.loc ?? loc
            guard case let .expr(e) = a.value else { throw error(Codegen.navGridUsage, loc) }
            let label = a.label ?? (i == 0 ? "id" : "")
            guard Codegen.navGridLabels.contains(label), !fields.contains(where: { $0.0 == label }), label != "id" || ids.isEmpty else {
                throw error(Codegen.navGridUsage, loc)
            }
            switch label {
            case "id":
                ids.append(Modifier(name: "id", args: [Arg(label: nil, value: .expr(e))], loc: loc))
                continue
            case "cell":
                if case let .literal(v) = e { guard let d = v.asDouble, (0.05...10).contains(d) else { throw error("NavGrid(cell:) is 0.05…10 world units", loc) } }
            case "size":
                let n = Codegen.navNumbers(e)
                guard n.map({ $0.count == 2 && $0[0] > 0 && $0[1] > 0 }) ?? !Codegen.isSingleValue(e) else { throw error("NavGrid(size:) is [width, depth] in world units, both positive", loc) }
            case "origin":
                let n = Codegen.navNumbers(e)
                guard n.map({ $0.count == 2 }) ?? !Codegen.isSingleValue(e) else { throw error("NavGrid(origin:) is the [x, z] corner with the smallest x and z", loc) }
            default:
                try navShapes(label, e, loc)
            }
            fields.append((label, e))
        }
        guard fields.contains(where: { $0.0 == "size" }) else { throw error("NavGrid needs size: [width, depth]", loc) }
        for m in modifiers {
            guard m.name == "id", ids.isEmpty else { throw error("NavGrid takes only one .id(…)", m.loc) }
            ids.append(m)
        }
        var props: [Prop] = [Prop(.node3d, try propValue(.record([("kind", .literal(.string("navgrid"))), ("navgrid", .record(fields))]), scope))]
        for m in ids { try modifier(m, props: &props, scope: scope) }
        return [add(Node(kind: .rect, props: Codegen.dedupe(props), children: []))]
    }
}
