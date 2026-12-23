import Foundation

indirect enum KV {
    case c(Value)
    case s(Int32)
    case v(Int32)
    case local(Int32)
    case slot(Int32)
    case elem(Int32, Int32)
    case field(KV, Int32)
    case indexK(KV, Int32)
    case tuple([KV])
    case rec(Int32, [KV])
    case range([KV])
    case selem(Int32, Int32)
    case lidx(Int32, Int32)
}

struct KFail: Error {}

struct KMemo: Hashable {
    var base: UInt8
    var a: Int32
    var b: Int32
    var access: UInt8
    var param: Int32
    var scalar: Bool
}

struct KArgAtom: Hashable {
    var base: UInt8 = 0
    var a: Int32 = 0
    var b: Int32 = 0
    var access: UInt8 = 0
    var param: Int32 = 0
}

struct KExprKey: Hashable {
    var kind: Int32
    var count: UInt8
    var a0: KArgAtom
    var a1: KArgAtom
    var a2: KArgAtom
}

struct KEnv {
    var vals: [KV?]
    var root: Bool
    var size: Int?
    var stores = 0

    func get(_ l: Int32) -> KV {
        let i = Int(l)
        if i >= 0, i < vals.count, let v = vals[i] { return v }
        return root ? .local(l) : .c(.null)
    }
}

private indirect enum KMerge {
    case same(KV)
    case scalar(Int32)
    case box(Int32)
    case tuple([KMerge])
    case rec(Int32, [KMerge])
}

struct KConstant: Hashable {
    let value: Value

    static func == (a: KConstant, b: KConstant) -> Bool { identical(a.value, b.value) }

    static func identical(_ a: Value, _ b: Value) -> Bool {
        switch (a, b) {
        case let (.list(x), .list(y)): return x.count == y.count && zip(x, y).allSatisfy { identical($0, $1) }
        case let (.record(x), .record(y)):
            let sameKeys = x.shape === y.shape || x.count == y.count && zip(x.shape.keys, y.shape.keys).allSatisfy { LoomText.identical($0, $1) }
            return sameKeys && zip(x.values, y.values).allSatisfy { identical($0, $1) }
        default: return LazyEdit.identical(a, b)
        }
    }

    func hash(into hasher: inout Hasher) { hasher.combine(value) }
}

struct KCompiler {
    let program: [Expr]
    let speculate: Bool
    var code: [KI] = []
    var prologue: [KI] = []
    var consts: [Value] = []
    var constIndex: [KConstant: Int32] = [:]
    var names: [String] = []
    var nameIndex: [String: Int32] = [:]
    var caches: Int32 = 0
    var literals: [LoomRecordLiteral] = []
    var literalIndex: [ObjectIdentifier: Int32] = [:]
    var operands: [Int32] = []
    var sInit: [KS] = []
    var scalarConsts: [KConstant: Int32] = [:]
    var values: Int32 = 0
    var lists: Int32 = 0
    var memo: [[KMemo: Int32]] = [[:]]
    var exprMemo: [[KExprKey: (value: KV, cost: Int, operands: Int32, costDelta: Int32)]] = [[:]]
    var strings: Set<Int32> = []
    var inline: [Int32] = []
    var depth = 0
    var usesEnvironment = false
    var impureOps = 0
    var cost = 0
    var loops = 0
    var looping = false
    var inPlaceSlot: Int32?
    var inPlaceList: Int32 = -1
    var nest = 0
    var memoIndexReg: Int32 = -1
    var columns: Int32 = 0
    var memos: Int32 = 0
    var memoIndices: [Int32] = []
    var volatileSlots: Set<Int32> = []
    var homeIndex: [Int32: Int] = [:]
    var homes: [KHome] = []
    var assigned: Set<Int32> = []
    var liveIn: Set<Int32> = []
    var loopIndex: Int32 = 0
    var pendingSteps = 0

    static let inlineDepth = 10

    init(program: [Expr], speculate: Bool) {
        self.program = program
        self.speculate = speculate
    }

    mutating func compileInPlace(_ expr: Expr, _ slot: Int32) -> Kernel? {
        guard expr.code.count == 2, case .slot(slot) = expr.code[0], case .each(.map, _, _) = expr.code[1] else { return nil }
        inPlaceSlot = slot
        volatileSlots = [slot]
        guard let k = compileRoot(expr), inPlaceList >= 0 else { return nil }
        let reads: Set<KOp> = [.slotV, .slotS, .slotFieldV, .slotFieldS, .slotIndexV, .slotElemFieldV, .slotElemFieldS, .stIndex, .stField, .stRec]
        guard !k.code.contains(where: { $0.op == .applyV || $0.op == .hostV || (reads.contains($0.op) && $0.a == slot) }) else { return nil }
        k.inPlaceList = inPlaceList
        return k
    }

    mutating func compileRoot(_ expr: Expr) -> Kernel? {
        do {
            var env = KEnv(vals: [], root: true, size: nil)
            let r = try run(expr.code, 0, expr.code.count, &env)
            let result = try operand(r)
            try emit(KI(op: .ret))
            let body = code
            code = prologue
            try relocate(body, by: prologue.count)
            guard code.count <= Kernel.codeLimit else { return nil }
            return Kernel(code: code, consts: consts, names: names, caches: Int(caches), shapes: literals.map { $0.shape }, operands: operands, callees: [], sInit: sInit,
                          values: Int(values), lists: Int(lists), result: result, baseCost: cost, usesEnvironment: usesEnvironment, columns: Int(columns), memos: Int(memos), memoIndices: memoIndices)
        } catch {
            return nil
        }
    }

    mutating func emit(_ i: KI) throws {
        guard code.count < Kernel.codeLimit else { throw KFail() }
        code.append(i)
    }

    mutating func newS(_ initial: KS = .null) throws -> Int32 {
        guard sInit.count < Kernel.registerLimit else { throw KFail() }
        sInit.append(initial)
        return Int32(sInit.count - 1)
    }

    mutating func newV() throws -> Int32 {
        guard values < Int32(Kernel.registerLimit) else { throw KFail() }
        values += 1
        return values - 1
    }

    mutating func newL() throws -> Int32 {
        guard lists < Int32(Kernel.registerLimit) else { throw KFail() }
        lists += 1
        return lists - 1
    }

    mutating func constS(_ v: Value) throws -> Int32 {
        let key = KConstant(value: v)
        if let r = scalarConsts[key] { return r }
        guard let k = KS(v) else { throw KFail() }
        let r = try newS(k)
        scalarConsts[key] = r
        return r
    }

    mutating func site(_ s: LoomFieldSite) -> Int32 {
        if let i = nameIndex[s.name] { return i }
        names.append(s.name)
        nameIndex[s.name] = Int32(names.count - 1)
        return Int32(names.count - 1)
    }

    mutating func newCache() -> Int32 {
        caches += 1
        return caches - 1
    }

    mutating func literal(_ l: LoomRecordLiteral) -> Int32 {
        if let i = literalIndex[ObjectIdentifier(l)] { return i }
        literals.append(l)
        literalIndex[ObjectIdentifier(l)] = Int32(literals.count - 1)
        return Int32(literals.count - 1)
    }

    mutating func constant(_ v: Value) -> Int32 {
        let key = KConstant(value: v)
        if let i = constIndex[key] { return i }
        consts.append(v)
        constIndex[key] = Int32(consts.count - 1)
        return Int32(consts.count - 1)
    }

    mutating func hoist(_ k: KMemo, _ i: KI) throws {
        guard prologue.count < Kernel.codeLimit else { throw KFail() }
        prologue.append(i)
        memo[0][k] = i.d
    }

    func recall(_ k: KMemo) -> Int32? {
        for level in memo.reversed() { if let r = level[k] { return r } }
        return nil
    }

    mutating func remember(_ k: KMemo, _ r: Int32) {
        memo[memo.count - 1][k] = r
    }

    mutating func pushScope() {
        memo.append([:])
        exprMemo.append([:])
    }

    mutating func popScope() {
        memo.removeLast()
        exprMemo.removeLast()
    }

    mutating func argAtom(_ k: KV) -> KArgAtom? {
        switch k {
        case let .c(v):
            if case let .double(d) = v, d.isNaN || (d == 0 && d.sign == .minus) { return nil }
            return KArgAtom(base: 0, a: constant(v), b: 0, access: 0, param: 0)
        case let .field(base, s):
            guard let (bk, ba, bb) = baseKey(base) else { return nil }
            return KArgAtom(base: bk, a: ba, b: bb, access: 1, param: s)
        case let .indexK(base, n):
            guard let (bk, ba, bb) = baseKey(base) else { return nil }
            return KArgAtom(base: bk, a: ba, b: bb, access: 2, param: n)
        default:
            guard let (bk, ba, bb) = baseKey(k) else { return nil }
            return KArgAtom(base: bk, a: ba, b: bb, access: 0, param: 0)
        }
    }

    mutating func makeExprKey(kind: Int32, _ args: [KV]) -> KExprKey? {
        guard !looping, inPlaceSlot == nil, volatileSlots.isEmpty, args.count <= 3 else { return nil }
        var a0 = KArgAtom(), a1 = KArgAtom(), a2 = KArgAtom()
        if args.count > 0 {
            guard let x = argAtom(args[0]) else { return nil }
            a0 = x
        }
        if args.count > 1 {
            guard let x = argAtom(args[1]) else { return nil }
            a1 = x
        }
        if args.count > 2 {
            guard let x = argAtom(args[2]) else { return nil }
            a2 = x
        }
        return KExprKey(kind: kind, count: UInt8(args.count), a0: a0, a1: a1, a2: a2)
    }

    func recallExpr(_ k: KExprKey) -> (value: KV, cost: Int, operands: Int32, costDelta: Int32)? {
        guard !looping, inPlaceSlot == nil, volatileSlots.isEmpty else { return nil }
        for level in exprMemo.reversed() { if let r = level[k] { return r } }
        return nil
    }

    mutating func rememberExpr(_ k: KExprKey, _ r: KV, _ c: Int, operands start: Int32 = -1, costDelta: Int32 = -1) {
        guard !looping, inPlaceSlot == nil, volatileSlots.isEmpty, !aggregate(r) else { return }
        exprMemo[exprMemo.count - 1][k] = (r, Swift.max(0, c), start, costDelta)
    }

    mutating func addCost(_ delta: Int) throws {
        let (next, overflow) = cost.addingReportingOverflow(delta)
        guard !overflow, next <= LoomRuntimeLimits.appExpressionSteps else { throw KFail() }
        cost = next
    }

    func loopInvariant(_ k: KV) -> Bool {
        switch k {
        case .local: return true
        case let .slot(s): return !volatileSlots.contains(s)
        default: return false
        }
    }

    var later: Set<Int32> = []

    func localReads(_ ops: ArraySlice<ActionOp>) -> Set<Int32> {
        var out: Set<Int32> = []
        var seen: Set<Int32> = []
        func expr(_ x: Int32) {
            guard x >= 0, Int(x) < program.count, seen.insert(x).inserted else { return }
            for ins in program[Int(x)].code {
                switch ins {
                case let .local(l), let .localField(l, _): out.insert(l)
                case let .localIndex(l, k):
                    out.insert(l)
                    out.insert(k)
                case let .each(_, f, _), let .apply(f, _): expr(f)
                default: break
                }
            }
        }
        func walk(_ ops: ArraySlice<ActionOp>) {
            for op in ops {
                switch op {
                case let .setLocal(_, e): expr(e)
                case let .setIndex(_, i, e):
                    expr(i)
                    expr(e)
                case let .setField(_, i, _, e):
                    expr(i)
                    expr(e)
                case let .ifElse(c, t, o):
                    expr(c)
                    walk(t[...])
                    walk(o[...])
                default:
                    out.formUnion(homeIndex.keys)
                }
            }
        }
        walk(ops)
        return out
    }

    mutating func noteRead(_ l: Int32) {
        if homeIndex[l] != nil, !assigned.contains(l) { liveIn.insert(l) }
    }

    static func isScalar(_ v: Value) -> Bool {
        switch v {
        case .null, .bool, .int, .double: return true
        default: return false
        }
    }

    func scalarish(_ k: KV) -> Bool {
        switch k {
        case .s: return true
        case let .c(v): return KCompiler.isScalar(v)
        default: return false
        }
    }

    func aggregate(_ k: KV) -> Bool {
        switch k {
        case .tuple, .rec, .range: return true
        case let .c(v):
            switch v {
            case .list, .record, .spans: return true
            default: return false
            }
        default: return false
        }
    }

    func stringy(_ k: KV) -> Bool {
        switch k {
        case let .c(v): if case .string = v { return true }
        case let .v(r): return strings.contains(r)
        default: break
        }
        return false
    }

    func baseKey(_ k: KV) -> (UInt8, Int32, Int32)? {
        switch k {
        case let .local(l): return (1, l, 0)
        case let .slot(s): return (2, s, 0)
        case let .v(r): return (3, r, 0)
        case let .elem(l, i): return (4, l, i)
        case let .s(r): return (5, r, 0)
        case let .selem(s, k): return (7, s, k)
        case let .lidx(l, k): return (9, l, k)
        default: return nil
        }
    }

    mutating func toBox(_ k: KV) throws -> Int32 {
        switch k {
        case let .v(r): return r
        case let .c(v):
            let key = KMemo(base: 0, a: constant(v), b: 0, access: 0, param: 0, scalar: false)
            if let r = recall(key) { return r }
            let d = try newV()
            try emit(KI(op: .vconst, d: d, a: key.a))
            if case .string = v { strings.insert(d) }
            remember(key, d)
            return d
        case let .s(r):
            let key = KMemo(base: 5, a: r, b: 0, access: 0, param: 0, scalar: false)
            if let x = recall(key) { return x }
            let d = try newV()
            try emit(KI(op: .box, d: d, a: r))
            remember(key, d)
            return d
        case let .local(l):
            let key = KMemo(base: 1, a: l, b: 0, access: 0, param: 0, scalar: false)
            if let x = recall(key) { return x }
            let d = try newV()
            try hoist(key, KI(op: .localV, d: d, a: l))
            return d
        case let .slot(s):
            if volatileSlots.contains(s) { throw KFail() }
            let key = KMemo(base: 2, a: s, b: 0, access: 0, param: 0, scalar: false)
            if let x = recall(key) { return x }
            let d = try newV()
            try hoist(key, KI(op: .slotV, d: d, a: s))
            return d
        case let .selem(s, k):
            let key = KMemo(base: 7, a: s, b: k, access: 0, param: 0, scalar: false)
            if let x = recall(key) { return x }
            let d = try newV()
            try emit(KI(op: .slotIndexV, d: d, a: s, b: k))
            remember(key, d)
            return d
        case let .lidx(l, k):
            let key = KMemo(base: 9, a: l, b: k, access: 0, param: 0, scalar: false)
            if let x = recall(key) { return x }
            let d = try newV()
            try emit(KI(op: .listIndexV, d: d, a: l, b: k))
            remember(key, d)
            return d
        case let .elem(l, i):
            let key = KMemo(base: 4, a: l, b: i, access: 0, param: 0, scalar: false)
            if let x = recall(key) { return x }
            let d = try newV()
            try emit(KI(op: .elemV, d: d, a: l, b: i))
            remember(key, d)
            return d
        case let .field(base, s):
            guard let (bk, ba, bb) = baseKey(base) else { return try toBox(.field(.v(try toBox(base)), s)) }
            let key = KMemo(base: bk, a: ba, b: bb, access: 1, param: s, scalar: false)
            if let x = recall(key) { return x }
            let d = try newV()
            switch base {
            case let .local(l): try hoist(key, KI(op: .localFieldV, d: d, a: l, c: newCache(), e: s))
            case let .slot(x) where volatileSlots.contains(x): try emit(KI(op: .slotFieldV, d: d, a: x, c: newCache(), e: s))
            case let .slot(x): try hoist(key, KI(op: .slotFieldV, d: d, a: x, c: newCache(), e: s))
            case let .selem(x, k): try emit(KI(op: .slotElemFieldV, d: d, a: x, b: k, c: newCache(), e: s))
            case let .elem(l, i): try emit(KI(op: .elemFieldV, d: d, a: l, b: i, c: newCache(), e: s))
            default: try emit(KI(op: .fieldV, d: d, a: try toBox(base), c: newCache(), e: s))
            }
            remember(key, d)
            return d
        case let .indexK(base, n):
            if case let .slot(x) = base, volatileSlots.contains(x) { return try toBox(.selem(x, try operand(.c(.int(Int(n)))))) }
            guard let (bk, ba, bb) = baseKey(base) else { return try toBox(.indexK(.v(try toBox(base)), n)) }
            let key = KMemo(base: bk, a: ba, b: bb, access: 2, param: n, scalar: false)
            if let x = recall(key) { return x }
            let d = try newV()
            if case let .local(l) = base {
                try emit(KI(op: .localIndexKV, d: d, a: l, c: n))
            } else {
                try emit(KI(op: .indexKV, d: d, a: try toBox(base), c: n))
            }
            remember(key, d)
            return d
        case let .tuple(items):
            let start = try operandList(items)
            let d = try newV()
            try emit(KI(op: .mkList, d: d, a: start, b: Int32(items.count)))
            return d
        case let .rec(lit, items):
            let l = literals[Int(lit)]
            let start = try operandList(l.source.map { $0 >= 0 && $0 < items.count ? items[$0] : .c(.null) })
            let d = try newV()
            try emit(KI(op: .mkRecord, d: d, a: start, b: Int32(l.source.count), c: lit))
            return d
        case let .range(args):
            let start = try operandList(args)
            let d = try newV()
            try emit(KI(op: .callV, d: d, a: start, b: Int32(args.count), c: Int32(Builtin.range.rawValue)))
            return d
        }
    }

    mutating func toScalar(_ k: KV) throws -> Int32 {
        switch k {
        case let .s(r): return r
        case let .c(v):
            if KCompiler.isScalar(v) { return try constS(v) }
            throw KFail()
        case .tuple, .rec, .range: throw KFail()
        case let .v(r):
            let key = KMemo(base: 3, a: r, b: 0, access: 0, param: 0, scalar: true)
            if let x = recall(key) { return x }
            let d = try newS()
            try emit(KI(op: .unbox, d: d, a: r))
            remember(key, d)
            return d
        case let .local(l):
            let key = KMemo(base: 1, a: l, b: 0, access: 0, param: 0, scalar: true)
            if let x = recall(key) { return x }
            let d = try newS()
            try hoist(key, KI(op: .localS, d: d, a: l))
            return d
        case let .slot(s):
            if volatileSlots.contains(s) { throw KFail() }
            let key = KMemo(base: 2, a: s, b: 0, access: 0, param: 0, scalar: true)
            if let x = recall(key) { return x }
            let d = try newS()
            try hoist(key, KI(op: .slotS, d: d, a: s))
            return d
        case .elem, .selem:
            let b = try toBox(k)
            return try toScalar(.v(b))
        case let .lidx(l, i):
            let key = KMemo(base: 9, a: l, b: i, access: 0, param: 0, scalar: true)
            if let x = recall(key) { return x }
            let d = try newS()
            try emit(KI(op: .listIndexS, d: d, a: l, b: i))
            remember(key, d)
            return d
        case let .field(base, s):
            guard let (bk, ba, bb) = baseKey(base) else { return try toScalar(.field(.v(try toBox(base)), s)) }
            let key = KMemo(base: bk, a: ba, b: bb, access: 1, param: s, scalar: true)
            if let x = recall(key) { return x }
            let d = try newS()
            switch base {
            case let .local(l): try hoist(key, KI(op: .localFieldS, d: d, a: l, c: newCache(), e: s))
            case let .slot(x) where volatileSlots.contains(x): try emit(KI(op: .slotFieldS, d: d, a: x, c: newCache(), e: s))
            case let .slot(x): try hoist(key, KI(op: .slotFieldS, d: d, a: x, c: newCache(), e: s))
            case let .selem(x, k): try emit(KI(op: .slotElemFieldS, d: d, a: x, b: k, c: newCache(), e: s))
            case let .elem(l, i) where nest >= 2:
                columns += 1
                try emit(KI(op: .elemColS, d: d, a: l, b: i, c: columns - 1, e: s))
            case let .elem(l, i): try emit(KI(op: .elemFieldS, d: d, a: l, b: i, c: newCache(), e: s))
            default: try emit(KI(op: .fieldS, d: d, a: try toBox(base), c: newCache(), e: s))
            }
            remember(key, d)
            return d
        case let .indexK(base, n):
            if case let .slot(x) = base, volatileSlots.contains(x) { return try toScalar(.selem(x, try operand(.c(.int(Int(n)))))) }
            guard let (bk, ba, bb) = baseKey(base) else { return try toScalar(.indexK(.v(try toBox(base)), n)) }
            let key = KMemo(base: bk, a: ba, b: bb, access: 2, param: n, scalar: true)
            if let x = recall(key) { return x }
            let d = try newS()
            if case let .local(l) = base {
                try emit(KI(op: .localIndexKS, d: d, a: l, c: n))
            } else {
                try emit(KI(op: .indexKS, d: d, a: try toBox(base), c: n))
            }
            remember(key, d)
            return d
        }
    }

    mutating func operand(_ k: KV) throws -> Int32 {
        if scalarish(k) { return -1 - (try toScalar(k)) }
        if let r = loadedScalar(k) { return -1 - r }
        return try toBox(k)
    }

    func loadedScalar(_ k: KV) -> Int32? {
        switch k {
        case let .local(l): return recall(KMemo(base: 1, a: l, b: 0, access: 0, param: 0, scalar: true))
        case let .slot(s): return recall(KMemo(base: 2, a: s, b: 0, access: 0, param: 0, scalar: true))
        case let .v(r): return recall(KMemo(base: 3, a: r, b: 0, access: 0, param: 0, scalar: true))
        case let .lidx(l, i): return recall(KMemo(base: 9, a: l, b: i, access: 0, param: 0, scalar: true))
        case let .field(base, n):
            guard let (bk, ba, bb) = baseKey(base) else { return nil }
            return recall(KMemo(base: bk, a: ba, b: bb, access: 1, param: n, scalar: true))
        case let .indexK(base, n):
            guard let (bk, ba, bb) = baseKey(base) else { return nil }
            return recall(KMemo(base: bk, a: ba, b: bb, access: 2, param: n, scalar: true))
        default: return nil
        }
    }

    mutating func operandList(_ items: [KV]) throws -> Int32 {
        var regs: [Int32] = []
        regs.reserveCapacity(items.count)
        for x in items { regs.append(try operand(x)) }
        guard operands.count + regs.count <= Kernel.codeLimit * 64 else { throw KFail() }
        let start = Int32(operands.count)
        operands.append(contentsOf: regs)
        return start
    }

    mutating func field(_ base: KV, _ s: LoomFieldSite) throws -> KV {
        switch base {
        case let .c(v): return .c(VM.field(v, s.name))
        case .s: return .c(.null)
        case let .tuple(items):
            switch s.name {
            case "count": return .c(.int(items.count))
            case "first": return items.first ?? .c(.null)
            case "last": return items.last ?? .c(.null)
            case "isEmpty": return .c(.bool(items.isEmpty))
            default: return .c(.null)
            }
        case let .rec(lit, items):
            let keys = literals[Int(lit)].keys
            if let i = keys.lastIndex(of: s.name) { return items[i] }
            return .c(.null)
        case .local, .slot, .v, .elem, .selem: return .field(base, site(s))
        case .field, .indexK, .range, .lidx: return .field(.v(try toBox(base)), site(s))
        }
    }

    mutating func index(_ base: KV, _ i: KV) throws -> KV {
        if case let .c(b) = base, case let .c(k) = i { return .c(VM.subscriptValue(b, k)) }
        if case let .slot(x) = base, volatileSlots.contains(x) { return .selem(x, try operand(i)) }
        if looping, speculate, case let .local(l) = base, scalarish(i) {
            let key = KMemo(base: 8, a: l, b: 0, access: 0, param: 0, scalar: false)
            var list: Int32
            if let r = recall(key) {
                list = r
            } else {
                let src = try toBox(base)
                list = try newL()
                try hoist(key, KI(op: .listLoad, d: list, b: src, c: 1))
            }
            return .lidx(list, try toScalar(i))
        }
        switch base {
        case let .tuple(items):
            if case let .c(k) = i {
                guard let n = k.asInt, n >= 0, n < items.count else { return .c(.null) }
                return items[n]
            }
        case let .rec(lit, items):
            if case let .c(k) = i {
                let keys = literals[Int(lit)].keys
                if let j = keys.lastIndex(of: k.text) { return items[j] }
                return .c(.null)
            }
        case .local, .slot, .v, .elem:
            if case let .c(.int(n)) = i, n >= 0, n <= Int(Int32.max) { return .indexK(base, Int32(n)) }
        default: break
        }
        let b = try toBox(base)
        let key = try operand(i)
        let d = try newV()
        try emit(KI(op: .indexV, d: d, a: b, b: key))
        return .v(d)
    }

    mutating func scalarOp(_ op: KOp, _ a: KV, _ b: KV) throws -> KV {
        let x = try toScalar(a), y = try toScalar(b)
        return .s(try pure(op, x, y))
    }

    mutating func pure(_ op: KOp, _ x: Int32, _ y: Int32 = 0) throws -> Int32 {
        let commutative = op == .sadd || op == .smul || op == .seq || op == .sne
        let (p, q) = commutative && y < x ? (y, x) : (x, y)
        let key = KMemo(base: 6, a: p, b: q, access: op.rawValue, param: 0, scalar: true)
        if let r = recall(key) { return r }
        let d = try newS()
        try emit(KI(op: op, d: d, a: x, b: y))
        remember(key, d)
        return d
    }

    func maybeScalar(_ k: KV) -> Bool {
        switch k {
        case .s, .local, .slot, .elem, .field, .indexK, .selem, .lidx: return true
        case let .c(v): return KCompiler.isScalar(v)
        case let .v(r): return !strings.contains(r)
        case .tuple, .rec, .range: return false
        }
    }

    mutating func generic(_ op: BinaryOp, _ a: KV, _ b: KV, scalarResult: Bool) throws -> KV {
        let x = try operand(a), y = try operand(b)
        if scalarResult {
            let d = try newS()
            try emit(KI(op: .binVS, d: d, a: x, b: y, c: Int32(op.rawValue)))
            return .s(d)
        }
        let d = try newV()
        try emit(KI(op: .binV, d: d, a: x, b: y, c: Int32(op.rawValue)))
        if op == .add, stringy(a) || stringy(b) { strings.insert(d) }
        return .v(d)
    }

    static func scalarCode(_ op: BinaryOp) -> KOp {
        switch op {
        case .add: return .sadd
        case .sub: return .ssub
        case .mul: return .smul
        case .div: return .sdiv
        case .mod: return .smod
        case .lt: return .slt
        case .le: return .sle
        case .gt: return .sgt
        case .ge: return .sge
        case .eq: return .seq
        case .ne: return .sne
        case .and: return .sand
        case .or: return .sor
        case .coalesce: return .scoal
        }
    }

    mutating func binary(_ op: BinaryOp, _ a: KV, _ b: KV) throws -> KV {
        if case let .c(x) = a, case let .c(y) = b { return .c(VM.binary(op, x, y)) }
        let both = scalarish(a) && scalarish(b)
        switch op {
        case .eq, .ne:
            if both { return try scalarOp(KCompiler.scalarCode(op), a, b) }
            return try generic(op, a, b, scalarResult: true)
        case .and, .or, .coalesce:
            if both { return try scalarOp(KCompiler.scalarCode(op), a, b) }
            return try generic(op, a, b, scalarResult: false)
        case .add:
            if stringy(a) || stringy(b) || aggregate(a) || aggregate(b) { return try generic(op, a, b, scalarResult: false) }
            if both || speculate { return try scalarOp(.sadd, a, b) }
            return try generic(op, a, b, scalarResult: false)
        case .lt, .le, .gt, .ge:
            if both || (speculate && !stringy(a) && !stringy(b) && !aggregate(a) && !aggregate(b)) { return try scalarOp(KCompiler.scalarCode(op), a, b) }
            return try generic(op, a, b, scalarResult: true)
        case .sub, .mul, .div, .mod:
            if both || (speculate && !stringy(a) && !stringy(b) && !aggregate(a) && !aggregate(b)) { return try scalarOp(KCompiler.scalarCode(op), a, b) }
            return try generic(op, a, b, scalarResult: false)
        }
    }

    mutating func unary(_ op: UnaryOp, _ a: KV) throws -> KV {
        if case let .c(x) = a {
            switch op {
            case .not: return .c(.bool(!x.isTruthy))
            case .neg:
                if case let .int(i) = x, i != .min { return .c(.int(0 &- i)) }
                return .c(.double(-(x.asDouble ?? 0)))
            }
        }
        switch op {
        case .not:
            if scalarish(a) { return .s(try pure(.snot, try toScalar(a))) }
            let d = try newS()
            try emit(KI(op: .notv, d: d, a: try toBox(a)))
            return .s(d)
        case .neg:
            if scalarish(a) || (speculate && !aggregate(a) && !stringy(a)) { return .s(try pure(.sneg, try toScalar(a))) }
            let d = try newV()
            try emit(KI(op: .negv, d: d, a: try toBox(a)))
            return .v(d)
        }
    }

    static let invariantText: Set<Builtin> = [.upper, .lower, .trim]
    static let memoLimit: Int32 = 16

    static let foldable: Set<Builtin> = [.min, .max, .abs, .round, .floor, .ceil, .sin, .cos, .tan, .atan2, .pow, .sqrt, .clamp, .str, .upper, .lower, .count, .hex]
    static let pureCalls: Set<Builtin> = [.lower, .upper, .trim, .count, .indexOf, .contains, .substring, .startsWith, .endsWith, .isEmpty, .utf16, .abs, .round, .floor, .ceil, .min, .max, .clamp, .sqrt, .sin, .cos, .tan, .atan2, .pow, .str, .fixed, .hex, .compact, .parseInt, .parseDouble]

    mutating func call(_ fn: Builtin, _ args: [KV]) throws -> KV {
        if !KCompiler.pureCalls.contains(fn), fn != .range { impureOps += 1 }
        if fn == .range, args.count == 1 || args.count == 2 { return .range(args) }
        if KCompiler.foldable.contains(fn) {
            var values: [Value] = []
            for a in args {
                guard case let .c(v) = a else { break }
                values.append(v)
            }
            if values.count == args.count {
                let r = VM.call(fn, values, nil)
                if KCompiler.isScalar(r) || (r.asString.map { $0.utf8.count <= 64 } ?? false) { return .c(r) }
            }
        }
        if fn == .count, args.count == 1, case let .tuple(items) = args[0] { return .c(.int(items.count)) }
        let exprKey = KCompiler.pureCalls.contains(fn) ? makeExprKey(kind: Int32(fn.rawValue), args) : nil
        if let exprKey, let hit = recallExpr(exprKey) {
            try addCost(hit.cost)
            if hit.operands >= 0 {
                try emit(KI(op: .costV, a: hit.operands, b: Int32(args.count), c: Int32(fn.rawValue)))
            }
            return hit.value
        }
        let savedCost = cost
        if looping, fn == .count, args.count == 1, loopInvariant(args[0]) {
            let start = try operandList(args)
            let d = try newV()
            let r = try newS()
            prologue.append(KI(op: .callV, d: d, a: start, b: 1, c: Int32(fn.rawValue)))
            prologue.append(KI(op: .unbox, d: r, a: d))
            return .s(r)
        }
        let numeric = args.allSatisfy { scalarish($0) || (speculate && !aggregate($0) && !stringy($0)) }
        if numeric {
            var op: KOp?
            switch (fn, args.count) {
            case (.sqrt, 1): op = .ssqrt
            case (.sin, 1): op = .ssin
            case (.cos, 1): op = .scos
            case (.tan, 1): op = .stan
            case (.abs, 1): op = .sabs
            case (.floor, 1): op = .sfloor
            case (.ceil, 1): op = .sceil
            case (.round, 1): op = .sround
            case (.atan2, 2): op = .satan2
            case (.pow, 2): op = .spow
            case (.min, 2): op = .smin
            case (.max, 2): op = .smax
            default: break
            }
            if let op {
                let a = try toScalar(args[0])
                let b = args.count > 1 ? try toScalar(args[1]) : 0
                let out = KV.s(try pure(op, a, b))
                if let exprKey { rememberExpr(exprKey, out, cost - savedCost) }
                return out
            }
        }
        if fn.requiresEnvironment {
            usesEnvironment = true
            impureOps += 1
        }
        if nest > 0 || looping, KCompiler.invariantText.contains(fn), args.count == 1, loopInvariant(args[0]) {
            let start = try operandList(args)
            let d = try newV()
            guard prologue.count < Kernel.codeLimit else { throw KFail() }
            prologue.append(KI(op: .callV, d: d, a: start, b: 1, c: Int32(fn.rawValue)))
            strings.insert(d)
            let out = KV.v(d)
            if let exprKey { rememberExpr(exprKey, out, cost - savedCost, operands: start) }
            return out
        }
        let start = try operandList(args)
        let d = try newV()
        var memo: Int32 = 0
        if nest > 0, fn == .lower || fn == .upper, args.count == 1, memos < KCompiler.memoLimit {
            memos += 1
            memo = memos
            memoIndices.append(memoIndexReg)
        }
        try emit(KI(op: .callV, d: d, a: start, b: Int32(args.count), c: Int32(fn.rawValue), e: memo))
        switch fn {
        case .str, .upper, .lower, .trim, .join, .fixed, .hex, .compact, .substring, .padStart, .padEnd, .replace, .format, .l10n, .plural, .emojiStripSkinTone, .emojiWithSkinTone, .emojiNormalize: strings.insert(d)
        default: break
        }
        let out = KV.v(d)
        if let exprKey { rememberExpr(exprKey, out, cost - savedCost, operands: start) }
        return out
    }

    mutating func relocate(_ buffer: [KI], by offset: Int) throws {
        guard code.count + buffer.count <= Kernel.codeLimit else { throw KFail() }
        for var i in buffer {
            if i.hasTarget { i.a += Int32(offset) }
            code.append(i)
        }
    }

    fileprivate mutating func plan(_ a: KV, _ b: KV) throws -> KMerge {
        if case let .c(x) = a, case let .c(y) = b, KConstant.identical(x, y) { return .same(a) }
        if scalarish(a) && scalarish(b) { return .scalar(try newS()) }
        if speculate, scalarish(a) || scalarish(b), maybeScalar(a), maybeScalar(b) { return .scalar(try newS()) }
        if case let .tuple(xs) = a, case let .tuple(ys) = b, xs.count == ys.count {
            var parts: [KMerge] = []
            for (x, y) in zip(xs, ys) { parts.append(try plan(x, y)) }
            return .tuple(parts)
        }
        if case let .rec(la, xs) = a, case let .rec(lb, ys) = b, la == lb {
            var parts: [KMerge] = []
            for (x, y) in zip(xs, ys) { parts.append(try plan(x, y)) }
            return .rec(la, parts)
        }
        return .box(try newV())
    }

    fileprivate mutating func fill(_ k: KV, _ p: KMerge) throws {
        switch p {
        case .same: break
        case let .scalar(r): try emit(KI(op: .smov, d: r, a: try toScalar(k)))
        case let .box(r): try emit(KI(op: .vmov, d: r, a: try toBox(k)))
        case let .tuple(parts):
            guard case let .tuple(items) = k else { throw KFail() }
            for (x, q) in zip(items, parts) { try fill(x, q) }
        case let .rec(_, parts):
            guard case let .rec(_, items) = k else { throw KFail() }
            for (x, q) in zip(items, parts) { try fill(x, q) }
        }
    }

    fileprivate func merged(_ p: KMerge) -> KV {
        switch p {
        case let .same(k): return k
        case let .scalar(r): return .s(r)
        case let .box(r): return .v(r)
        case let .tuple(parts): return .tuple(parts.map(merged))
        case let .rec(l, parts): return .rec(l, parts.map(merged))
        }
    }

    mutating func condition(_ k: KV) throws -> (scalar: Bool, reg: Int32) {
        if scalarish(k) { return (true, try toScalar(k)) }
        return (false, try toBox(k))
    }

    private mutating func ternary(_ cond: KV, _ code0: [Instr], _ a: Range<Int>, _ b: Range<Int>, _ env: inout KEnv) throws -> KV {
        if case let .c(v) = cond {
            let r = v.isTruthy ? a : b
            return try run(code0, r.lowerBound, r.upperBound, &env)
        }
        let (scalar, reg) = try condition(cond)
        let before = cost
        let saved = code
        code = []
        pushScope()
        cost = 0
        var envA = env
        let x = try run(code0, a.lowerBound, a.upperBound, &envA)
        let costA = cost
        var bufA = code
        popScope()
        code = []
        pushScope()
        cost = 0
        var envB = env
        let y = try run(code0, b.lowerBound, b.upperBound, &envB)
        let costB = cost
        var bufB = code
        popScope()
        guard envA.stores == env.stores, envB.stores == env.stores else { throw KFail() }
        let p = try plan(x, y)
        code = bufA
        pushScope()
        try fill(x, p)
        popScope()
        bufA = code
        code = bufB
        pushScope()
        try fill(y, p)
        popScope()
        bufB = code
        code = saved
        cost = before + 2 + Swift.max(costA, costB)
        let jf = code.count
        try emit(KI(op: scalar ? .jmpF : .jmpFV, a: 0, b: reg))
        try relocate(bufA, by: code.count)
        let j = code.count
        try emit(KI(op: .jmp, a: 0))
        code[jf].a = Int32(code.count)
        try relocate(bufB, by: code.count)
        code[j].a = Int32(code.count)
        return merged(p)
    }

    private mutating func shortCircuit(_ op: BinaryOp, _ left: KV, _ code0: [Instr], _ right: Range<Int>, _ env: inout KEnv) throws -> KV {
        if case let .c(v) = left {
            if VM.decides(op, v) { return left }
            return try run(code0, right.lowerBound, right.upperBound, &env)
        }
        let test: KV
        let jumpsWhenTrue: Bool
        switch op {
        case .and:
            test = left
            jumpsWhenTrue = false
        case .or:
            test = left
            jumpsWhenTrue = true
        case .coalesce:
            test = try binary(.eq, left, .c(.null))
            jumpsWhenTrue = false
        default:
            throw KFail()
        }
        let (scalar, reg) = try condition(test)
        let before = cost
        let saved = code
        code = []
        pushScope()
        cost = 0
        var envRight = env
        let y = try run(code0, right.lowerBound, right.upperBound, &envRight)
        let costRight = cost
        var evaluated = code
        popScope()
        guard envRight.stores == env.stores else { throw KFail() }
        let p = try plan(left, y)
        code = evaluated
        pushScope()
        try fill(y, p)
        popScope()
        evaluated = code
        code = []
        pushScope()
        try fill(left, p)
        popScope()
        let kept = code
        code = saved
        cost = before + 1 + costRight
        let skip = code.count
        let jump: KOp = jumpsWhenTrue ? (scalar ? .jmpT : .jmpTV) : (scalar ? .jmpF : .jmpFV)
        try emit(KI(op: jump, a: 0, b: reg))
        try relocate(evaluated, by: code.count)
        let end = code.count
        try emit(KI(op: .jmp, a: 0))
        code[skip].a = Int32(code.count)
        try relocate(kept, by: code.count)
        code[end].a = Int32(code.count)
        return merged(p)
    }

    private mutating func apply(_ f: Int32, _ args: [KV], tail: Bool) throws -> KV {
        cost += 1
        guard f >= 0, Int(f) < program.count else { return .c(.null) }
        guard tail ? depth / VM.tailDepthUnit < VM.tailDepthLimit : depth % VM.tailDepthUnit < VM.callDepthLimit else { throw KFail() }
        let calleeDepth = depth + (tail ? VM.tailDepthUnit : 1)
        let key = makeExprKey(kind: -1 - f, args)
        if let key, let hit = recallExpr(key) {
            try addCost(hit.cost)
            if hit.costDelta >= 0 {
                try emit(KI(op: .stAdd, a: hit.costDelta))
            }
            return hit.value
        }
        if inline.count < KCompiler.inlineDepth, !inline.contains(f), code.count < Kernel.codeLimit / 2 {
            let callee = program[Int(f)]
            var size = args.count
            if case let .frame(s)? = callee.code.first { size = Swift.max(size, Int(s)) }
            var env = KEnv(vals: args.map { Optional($0) }, root: false, size: size)
            let callerDepth = depth
            let savedCost = cost
            let savedImpure = impureOps
            inline.append(f)
            depth = calleeDepth
            defer {
                inline.removeLast()
                depth = callerDepth
            }
            let mark = key == nil ? -1 : try newS()
            if mark >= 0 {
                try emit(KI(op: .stMark, d: mark))
            }
            let result = try run(callee.code, 0, callee.code.count, &env)
            try charge(result)
            if let key, impureOps == savedImpure {
                let delta = try newS()
                try emit(KI(op: .stDiff, d: delta, a: mark))
                rememberExpr(key, result, cost - savedCost, costDelta: delta)
            }
            return result
        }
        impureOps += 1
        let start = try operandList(args)
        let d = try newV()
        try emit(KI(op: .applyV, d: d, a: start, b: Int32(args.count), c: f, e: Int32(calleeDepth)))
        return .v(d)
    }

    private mutating func charge(_ result: KV) throws {
        switch result {
        case let .c(v): cost += VM.cost(v)
        case let .tuple(items): cost += items.count
        case let .rec(lit, _): cost += literals[Int(lit)].source.count
        case let .v(r): try emit(KI(op: .charge, a: r))
        default: break
        }
    }

    private mutating func each(_ op: EachOp, _ f: Int32, _ base: Int, _ source: KV, _ initial: KV?, _ env: KEnv) throws -> KV {
        guard f >= 0, Int(f) < program.count, op != .groupBy else { throw KFail() }
        guard depth % VM.tailDepthUnit + 1 < VM.callDepthLimit else { throw KFail() }
        if (op == .sum || op == .sortBy), !looping, nest == 0, inPlaceSlot == nil, case let .slot(slot) = source {
            let body = program[Int(f)].code
            var field: LoomFieldSite?
            if body.count == 2, case let .local(local) = body[0], local == Int32(base), case let .field(site) = body[1] { field = site }
            if body.count == 1, case let .localField(local, site) = body[0], local == Int32(base) { field = site }
            if let field {
                let name = site(field), cache = newCache()
                cost += 2
                if op == .sortBy {
                    let result = try newV()
                    try emit(KI(op: .sortSlotFieldV, d: result, a: slot, c: cache, e: name))
                    return .v(result)
                }
                if speculate {
                    let result = try newS()
                    try emit(KI(op: .sumSlotFieldS, d: result, a: slot, c: cache, e: name))
                    return .s(result)
                }
                let result = try newV()
                try emit(KI(op: .sumSlotFieldV, d: result, a: slot, c: cache, e: name))
                return .v(result)
            }
        }
        if op == .filter, speculate, !looping, nest == 0, inPlaceSlot == nil, case let .slot(slot) = source {
            let body = program[Int(f)].code
            var field: LoomFieldSite?
            var start = 0
            if body.count == 7, case let .local(local) = body[0], local == Int32(base), case let .field(site) = body[1] { field = site; start = 2 }
            if body.count == 6, case let .localField(local, site) = body[0], local == Int32(base) { field = site; start = 1 }
            if let field, case let .slot(center) = body[start],
               case .binary(.sub) = body[start + 1], case .call(.abs, 1) = body[start + 2],
               case let .push(limit) = body[start + 3], case .binary(.lt) = body[start + 4],
               KCompiler.isScalar(limit) {
                let name = site(field), cache = newCache()
                let centerReg = try toScalar(.slot(center))
                let args = try operandList([.s(centerReg), .c(limit)])
                let result = try newV()
                cost += 2
                try emit(KI(op: .filterSlotFieldDistanceS, d: result, a: slot, b: args, c: cache, e: name))
                return .v(result)
            }
        }
        // sortBy collects the keys like map, then sorts the loaded source list by them (`sortList`), so it needs that list.
        if op == .sortBy, case .range = source { throw KFail() }
        let i = try newS()
        let n = try newS()
        var lo: Int32 = -1
        var list: Int32 = -1
        var takeIn = false
        if let target = inPlaceSlot, op == .map, nest == 0, inPlaceList < 0, case let .slot(x) = source, x == target { takeIn = true }
        if case let .range(args) = source {
            lo = try newS()
            let start = try operandList(args)
            try emit(KI(op: .rangeInit, d: lo, a: n, b: Int32(args.count), c: start))
        } else if takeIn {
            list = try newL()
            inPlaceList = list
            try emit(KI(op: .takeList, d: list))
            try emit(KI(op: .listCount, d: n, b: list))
        } else if nest > 0, loopInvariant(source), baseKey(source) != nil {
            let src = try toBox(source)
            let key = KMemo(base: 10, a: src, b: 0, access: 0, param: 0, scalar: false)
            if let r = recall(key) {
                list = r
            } else {
                list = try newL()
                try hoist(key, KI(op: .listLoad, d: list, b: src))
            }
            try emit(KI(op: .listCount, d: n, b: list))
        } else {
            let src = try toBox(source)
            list = try newL()
            try emit(KI(op: .listLoad, d: list, b: src))
            try emit(KI(op: .listCount, d: n, b: list))
        }
        try emit(KI(op: .smov, d: i, a: try constS(.int(0))))
        let item: KV
        let itemReg: Int32
        if lo >= 0 {
            itemReg = try newS()
            item = .s(itemReg)
        } else {
            itemReg = -1
            item = .elem(list, i)
        }
        var accScalar = false
        var acc: Int32 = -1
        if op == .reduce, let initial {
            if scalarish(initial) {
                accScalar = true
                acc = try newS()
                try emit(KI(op: .smov, d: acc, a: try toScalar(initial)))
            } else {
                acc = try newV()
                try emit(KI(op: .vmov, d: acc, a: try toBox(initial)))
            }
        }
        if looping, env.root { for l in 0..<base { noteRead(Int32(l)) } }
        var vals: [KV?] = (0..<base).map { Optional(env.get(Int32($0))) }
        if op == .reduce { vals.append(accScalar ? .s(acc) : .v(acc)) }
        vals.append(item)
        vals.append(.s(i))
        var bodyEnv = KEnv(vals: vals, root: false, size: vals.count)
        let saved = code
        let savedCost = cost
        let savedMemoIndexReg = memoIndexReg
        code = []
        pushScope()
        cost = 0
        depth += 1
        loops += 1
        nest += 1
        memoIndexReg = i
        if lo >= 0 { try emit(KI(op: .rangeItem, d: itemReg, a: lo, b: i)) }
        let callee = program[Int(f)]
        var r = try run(callee.code, 0, callee.code.count, &bodyEnv)
        let scalarResult = scalarish(r) || (speculate && (accScalar || op == .sum) && !aggregate(r) && !stringy(r))
        if !scalarResult {
            switch r {
            case .c, .tuple, .rec: break
            default:
                let loaded = try operand(r)
                r = loaded < 0 ? .s(-1 - loaded) : .v(loaded)
            }
            try charge(r)
        }
        var exits: [Int] = []
        var out: Int32 = -1
        var result: KV = .c(.null)
        var setup: [KI] = []
        switch op {
        case .map where takeIn:
            if case let .rec(lit, items) = r {
                let shape = literals[Int(lit)]
                let start = try operandList(shape.source.map { $0 >= 0 && $0 < items.count ? items[$0] : .c(.null) })
                try emit(KI(op: .recInto, d: list, a: start, b: Int32(shape.source.count), c: lit, e: i))
            } else {
                try emit(KI(op: .elemSet, d: list, a: try operand(r), e: i))
            }
            result = .c(.null)
        case .map:
            out = try newL()
            setup.append(KI(op: .listReserve, d: out, a: n))
            let fresh = aggregate(r) && !scalarish(r)
            if case .c = r {
                try emit(KI(op: .listAppend, d: out, a: try operand(r)))
            } else {
                try emit(KI(op: .listAppend, d: out, a: try operand(r), c: fresh ? 1 : 0))
            }
            let d = try newV()
            result = .v(d)
        case .filter:
            out = try newL()
            let (sc, reg) = try condition(r)
            let skip = code.count
            try emit(KI(op: sc ? .jmpF : .jmpFV, a: 0, b: reg))
            try emit(KI(op: .listAppendItem, d: out, b: i, c: list, e: lo))
            code[skip].a = Int32(code.count)
            result = .v(try newV())
        case .any, .all:
            let res = try newS()
            setup.append(KI(op: .smov, d: res, a: try constS(.bool(op == .all))))
            let (sc, reg) = try condition(r)
            let skip = code.count
            if op == .any {
                try emit(KI(op: sc ? .jmpF : .jmpFV, a: 0, b: reg))
            } else {
                try emit(KI(op: sc ? .jmpT : .jmpTV, a: 0, b: reg))
            }
            try emit(KI(op: .smov, d: res, a: try constS(.bool(op == .any))))
            exits.append(code.count)
            try emit(KI(op: .jmp, a: 0))
            code[skip].a = Int32(code.count)
            result = .s(res)
        case .count:
            let hits = try newS()
            setup.append(KI(op: .smov, d: hits, a: try constS(.int(0))))
            let (sc, reg) = try condition(r)
            let skip = code.count
            try emit(KI(op: sc ? .jmpF : .jmpFV, a: 0, b: reg))
            try emit(KI(op: .sinc, d: hits))
            code[skip].a = Int32(code.count)
            result = .s(hits)
        case .find, .findIndex:
            let (sc, reg) = try condition(r)
            let skip = code.count
            try emit(KI(op: sc ? .jmpF : .jmpFV, a: 0, b: reg))
            if op == .find {
                let res = try newV()
                setup.append(KI(op: .vconst, d: res, a: constant(.null)))
                if lo >= 0 {
                    try emit(KI(op: .box, d: res, a: itemReg))
                } else {
                    try emit(KI(op: .elemV, d: res, a: list, b: i))
                }
                result = .v(res)
            } else {
                let res = try newS()
                setup.append(KI(op: .smov, d: res, a: try constS(.int(-1))))
                try emit(KI(op: .smov, d: res, a: i))
                result = .s(res)
            }
            exits.append(code.count)
            try emit(KI(op: .jmp, a: 0))
            code[skip].a = Int32(code.count)
        case .sum:
            if scalarResult || scalarish(r) {
                let accS = try newS()
                setup.append(KI(op: .smov, d: accS, a: try constS(.int(0))))
                let x = try toScalar(r)
                try emit(KI(op: .sadd, d: accS, a: accS, b: x))
                result = .s(accS)
            } else {
                let accV = try newV()
                setup.append(KI(op: .vconst, d: accV, a: constant(.int(0))))
                try emit(KI(op: .sumV, d: accV, a: try operand(r)))
                result = .v(accV)
            }
        case .minBy, .maxBy:
            let best = try newV()
            let accV = try newV()
            setup.append(KI(op: .vconst, d: best, a: constant(.null)))
            setup.append(KI(op: .vconst, d: accV, a: constant(.null)))
            let itemOp = lo >= 0 ? -1 - itemReg : try toBox(item)
            let rOp = try operand(r)
            try emit(KI(op: .minmax, d: best, a: rOp, b: accV, c: op == .minBy ? 1 : 0, e: itemOp))
            result = .v(accV)
        case .reduce:
            if accScalar {
                guard scalarResult || scalarish(r) else { throw KFail() }
                try emit(KI(op: .smov, d: acc, a: try toScalar(r)))
                result = .s(acc)
            } else {
                try emit(KI(op: .vmov, d: acc, a: try toBox(r)))
                result = .v(acc)
            }
        case .sortBy:
            out = try newL()
            setup.append(KI(op: .listReserve, d: out, a: n))
            if case .c = r {
                try emit(KI(op: .listAppend, d: out, a: try operand(r)))
            } else {
                try emit(KI(op: .listAppend, d: out, a: try operand(r), c: aggregate(r) && !scalarish(r) ? 1 : 0))
            }
            result = .v(try newV())
        case .groupBy:
            throw KFail()
        }
        let body = code
        let bodyCost = cost + 1
        depth -= 1
        nest -= 1
        memoIndexReg = savedMemoIndexReg
        popScope()
        code = saved
        cost = savedCost + 2
        for s in setup { try emit(s) }
        let head = code.count
        try emit(KI(op: .loopTest, a: 0, b: i, c: n))
        var relocated = body
        for e in exits { relocated[e].a = Int32(body.count + 1) }
        try relocate(relocated, by: head + 1)
        try emit(KI(op: .loopNext, a: Int32(head), b: i, c: Int32(bodyCost)))
        code[head].a = Int32(code.count)
        if op == .map || op == .filter, case let .v(d) = result {
            try emit(KI(op: .listFinish, d: d, a: out))
        }
        if op == .sortBy, case let .v(d) = result {
            guard list >= 0 else { throw KFail() }
            try emit(KI(op: .sortList, d: d, a: list, b: out))
        }
        if takeIn { try emit(KI(op: .putList, d: list)) }
        return result
    }

    mutating func run(_ code0: [Instr], _ start: Int, _ end: Int, _ env: inout KEnv) throws -> KV {
        var stack: [KV] = []
        func pop() throws -> KV {
            guard let x = stack.popLast() else { throw KFail() }
            return x
        }
        func popN(_ n: Int) throws -> [KV] {
            guard n <= stack.count else { throw KFail() }
            let r = Array(stack.suffix(n))
            stack.removeLast(n)
            return r
        }
        var pc = start
        while pc < end {
            cost += 1
            switch code0[pc] {
            case let .push(v): stack.append(.c(v))
            case let .slot(s): stack.append(.slot(s))
            case let .local(l):
                if looping, env.root { noteRead(l) }
                stack.append(env.get(l))
            case let .localField(l, s):
                cost += 1
                if looping, env.root { noteRead(l) }
                stack.append(try field(env.get(l), s))
            case let .localIndex(l, k):
                cost += 2
                if looping, env.root { noteRead(l) }
                stack.append(try index(env.get(l), .c(.int(Int(k)))))
            case let .field(s):
                let b = try pop()
                stack.append(try field(b, s))
            case .index:
                let i = try pop()
                let b = try pop()
                stack.append(try index(b, i))
            case let .unary(op):
                stack.append(try unary(op, try pop()))
            case let .binary(op):
                let b = try pop()
                let a = try pop()
                stack.append(try binary(op, a, b))
            case let .jumpIfFalse(t):
                let tt = Int(t)
                guard tt > pc + 1, tt <= end, case let .jump(e) = code0[tt - 1], Int(e) >= tt, Int(e) <= end else { throw KFail() }
                let c = try pop()
                stack.append(try ternary(c, code0, (pc + 1)..<(tt - 1), tt..<Int(e), &env))
                pc = Int(e)
                continue
            case let .shortCircuit(op, t):
                let tt = Int(t)
                guard tt > pc + 1, tt <= end else { throw KFail() }
                let a = try pop()
                stack.append(try shortCircuit(op, a, code0, (pc + 1)..<tt, &env))
                pc = tt
                continue
            case .jump:
                throw KFail()
            case let .call(fn, argc):
                let args = try popN(Int(argc))
                stack.append(try call(fn, args))
            case let .concat(n):
                let args = try popN(Int(n))
                let start = try operandList(args)
                let d = try newV()
                try emit(KI(op: .concat, d: d, a: start, b: Int32(args.count)))
                strings.insert(d)
                stack.append(.v(d))
            case let .makeList(n):
                stack.append(.tuple(try popN(Int(n))))
            case let .makeRecord(lit):
                guard lit.keys.count <= stack.count else { throw KFail() }
                stack.append(.rec(literal(lit), try popN(lit.keys.count)))
            case let .host(index, argc):
                let args = try popN(Int(argc))
                usesEnvironment = true
                impureOps += 1
                let start = try operandList(args)
                let d = try newV()
                try emit(KI(op: .hostV, d: d, a: start, b: Int32(args.count), c: index))
                stack.append(.v(d))
            case let .apply(f, argc):
                let args = try popN(Int(argc))
                stack.append(try apply(f, args, tail: pc == code0.count - 1))
            case let .each(op, f, base):
                let initial = op == .reduce ? try pop() : nil
                let source = try pop()
                stack.append(try each(op, f, Int(base), source, initial, env))
            case let .frame(size):
                if env.root {
                    env.size = Int(size)
                } else {
                    let s = Swift.max(env.size ?? env.vals.count, Int(size))
                    env.size = s
                    while env.vals.count < s { env.vals.append(.c(.null)) }
                }
            case let .store(k):
                let v = try pop()
                env.stores += 1
                if let size = env.size, Int(k) < size {
                    while env.vals.count <= Int(k) { env.vals.append(nil) }
                    env.vals[Int(k)] = v
                }
            }
            pc += 1
        }
        guard stack.count == 1 else { throw KFail() }
        return stack[0]
    }
}
