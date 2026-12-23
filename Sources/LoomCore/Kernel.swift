import Foundation

struct KS {
    var bits: UInt64
    var tag: UInt8

    static let tNull: UInt8 = 0
    static let tBool: UInt8 = 1
    static let tInt: UInt8 = 2
    static let tDouble: UInt8 = 3
    static let null = KS(bits: 0, tag: 0)

    @inline(__always)
    init(bits: UInt64, tag: UInt8) {
        self.bits = bits
        self.tag = tag
    }

    @inline(__always)
    static func bool(_ b: Bool) -> KS { KS(bits: b ? 1 : 0, tag: tBool) }

    @inline(__always)
    static func int(_ i: Int) -> KS { KS(bits: UInt64(bitPattern: Int64(i)), tag: tInt) }

    @inline(__always)
    static func double(_ d: Double) -> KS { KS(bits: d.bitPattern, tag: tDouble) }

    @inline(__always)
    var i: Int { Int(Int64(bitPattern: bits)) }

    @inline(__always)
    var d: Double { Double(bitPattern: bits) }

    @inline(__always)
    var int: Int? { tag == KS.tInt ? i : nil }

    @inline(__always)
    init?(_ v: Value) {
        switch v {
        case .null: self = .null
        case let .bool(b): self = .bool(b)
        case let .int(i): self = .int(i)
        case let .double(d): self = .double(d)
        default: return nil
        }
    }

    @inline(__always)
    var value: Value {
        switch tag {
        case KS.tBool: return .bool(bits != 0)
        case KS.tInt: return .int(i)
        case KS.tDouble: return .double(d)
        default: return .null
        }
    }

    @inline(__always)
    var isTruthy: Bool {
        switch tag {
        case KS.tDouble: return d != 0
        case KS.tNull: return false
        default: return bits != 0
        }
    }

    @inline(__always)
    var asDouble: Double? {
        switch tag {
        case KS.tDouble: return d
        case KS.tInt: return Double(i)
        case KS.tBool: return bits != 0 ? 1 : 0
        default: return nil
        }
    }

    @inline(__always)
    var asInt: Int? {
        switch tag {
        case KS.tInt: return i
        case KS.tDouble: return d.isFinite && Swift.abs(d) < 9.2e18 ? Int(d) : nil
        case KS.tBool: return bits != 0 ? 1 : 0
        default: return nil
        }
    }

    @inline(__always)
    static func pair(_ a: KS, _ b: KS) -> UInt16 { UInt16(a.tag) << 8 | UInt16(b.tag) }

    static let dd: UInt16 = 0x0303
    static let ii: UInt16 = 0x0202
}

enum KOp: UInt8 {
    case smov, sadd, ssub, smul, sdiv, smod, slt, sle, sgt, sge, seq, sne, sand, sor, scoal, sneg, snot
    case ssqrt, ssin, scos, stan, sabs, sfloor, sceil, sround, satan2, spow, smin, smax
    case unbox, box, vmov, vclear, notv, negv
    case localV, localS, slotV, slotS
    case fieldV, fieldS, localFieldV, localFieldS, slotFieldV, slotFieldS, elemV, elemFieldV, elemFieldS
    case indexV, indexKV, indexKS, localIndexKS, localIndexKV
    case vconst
    case binV, binVS, callV, hostV, applyV, concat, mkList, mkRecord
    case jmp, jmpF, jmpFV, jmpT, jmpTV
    case listLoad, listCount, rangeInit, loopTest, loopNext, rangeItem
    case listReserve, listAppend, listAppendItem, listFinish, sinc, minmax, sumV, sortList
    case sumSlotFieldS, sumSlotFieldV, sortSlotFieldV, filterSlotFieldDistanceS
    case slotIndexV, slotElemFieldV, slotElemFieldS, stIndex, stField, astep, lhead, listIndexV, listIndexS
    case elemColS, cltF, cleF, cgtF, cgeF
    case mulAddL, mulAddR, mulSubL, mulSubR, subMulL, subMulR, addMulL, addMulR, mulMulL, mulMulR, smov2, smovJ
    case takeList, putList, recInto, elemSet, stRec
    case stMark, stDiff, stAdd, costV, charge, deopt, ret
}

struct KI {
    var op: KOp
    var d: Int32 = 0
    var a: Int32 = 0
    var b: Int32 = 0
    var c: Int32 = 0
    var e: Int32 = 0

    var hasTarget: Bool {
        switch op {
        case .jmp, .jmpF, .jmpFV, .jmpT, .jmpTV, .loopTest, .loopNext, .lhead, .cltF, .cleF, .cgtF, .cgeF, .smovJ: return true
        default: return false
        }
    }
}

struct KColumn {
    var gen: UInt64 = 0
    var valid = false
    var cache: UInt64 = 0
    var data = ContiguousArray<KS>()

    @inline(never)
    static func miss(_ c: inout KColumn, _ list: [Value], _ gen: UInt64, _ k: KS, _ names: [String], _ name: Int32) -> KS? {
        guard k.tag == KS.tInt else { return nil }
        let at = k.i
        if c.gen != gen {
            c.gen = gen
            c.data.removeAll(keepingCapacity: true)
            var valid = true
            for x in list {
                guard let y = KMath.fieldS(x, &c.cache, names, name) else {
                    valid = false
                    break
                }
                c.data.append(y)
            }
            if !valid { c.data.removeAll(keepingCapacity: true) }
            c.valid = valid
            if valid {
                guard at >= 0, at < c.data.count else { return nil }
                return c.data[at]
            }
        }
        guard at >= 0, at < list.count else { return nil }
        return KMath.fieldS(list[at], &c.cache, names, name)
    }
}

struct KTextMemo {
    var at = 0
    var valid = ContiguousArray<Bool>()
    var inputs = ContiguousArray<String>()
    var ascii = ContiguousArray<Bool>()
    var outputs = ContiguousArray<Value>()

    static let limit = 8192

    mutating func call(_ fn: Builtin, _ value: Value, slot: Int? = nil) -> Value {
        let n: Int
        if let slot, slot >= 0 {
            n = slot
        } else {
            n = at
            at &+= 1
        }
        guard case let .string(text) = value else { return LoomText.changeCase(fn, value) }
        if n < valid.count, valid[n], KTextMemo.same(inputs[n], ascii[n], text) { return outputs[n] }
        let r = LoomText.changeCase(fn, value)
        if n < valid.count {
            valid[n] = true
            inputs[n] = text
            ascii[n] = LoomText.isASCII(text)
            outputs[n] = r
        } else if n < KTextMemo.limit {
            let missing = n - valid.count
            if missing > 0 {
                valid.append(contentsOf: repeatElement(false, count: missing))
                inputs.append(contentsOf: repeatElement("", count: missing))
                ascii.append(contentsOf: repeatElement(true, count: missing))
                outputs.append(contentsOf: repeatElement(.null, count: missing))
            }
            valid.append(true)
            inputs.append(text)
            ascii.append(LoomText.isASCII(text))
            outputs.append(r)
        }
        return r
    }

    static func same(_ cached: String, _ ascii: Bool, _ text: String) -> Bool {
        guard cached.utf8.count == text.utf8.count else { return false }
        return ascii ? cached == text : LoomText.identical(cached, text)
    }
}

struct KRegs {
    var s: ContiguousArray<KS>
    var v: ContiguousArray<Value>
    var l: ContiguousArray<[Value]>
    var lgen: ContiguousArray<UInt64>
    var cache: ContiguousArray<UInt64>
    var columns: ContiguousArray<KColumn>
    var code: ContiguousArray<KI>
    var args: ContiguousArray<Value>
    var memos: ContiguousArray<KTextMemo>
    var gen: UInt64
}

struct KFrame {
    var membership = ListMembership.first
    var args: ContiguousArray<Value>
    var memos = ContiguousArray<KTextMemo>()
    var slots: [Value]
    var target: [Value]
    var locals: ValueBuffer
    var gen: UInt64
    var log = KLog()
    let consts: [Value]
    let shapes: [LoomShape]
    let names: [String]
    let operands: [Int32]
    let env: LoomEnvironment?
    let program: [Expr]
    let loop: KLoopRun?

    @inline(__always)
    func slot(_ k: Int) -> Value {
        k >= 0 && k < slots.count ? slots[k] : .null
    }

    @inline(__always)
    func local(_ k: Int) -> Value {
        locals.at(k) ?? .null
    }
}

#if compiler(>=6.3)
@available(macOS 10.14.4, *)
typealias KRegisterBuffer<T> = MutableSpan<T>
#else
typealias KRegisterBuffer<T> = ContiguousArray<T>
#endif

@available(macOS 10.14.4, *)
enum KArr {
    @inline(__always)
    static func operand(_ o: Int32, _ s: borrowing KRegisterBuffer<KS>, _ v: borrowing KRegisterBuffer<Value>) -> Value {
        o >= 0 ? v[Int(o)] : s[Int(-1 - o)].value
    }

    @inline(__always)
    static func loaded(_ n: Int, _ g: inout KRegisterBuffer<UInt64>, _ f: inout KFrame) {
        f.gen &+= 1
        g[n] = f.gen
    }

    static func gather(_ n: Int, _ start: Int, _ operands: [Int32], _ s: borrowing KRegisterBuffer<KS>, _ v: borrowing KRegisterBuffer<Value>, _ nested: inout Bool) -> [Value] {
        var out: [Value] = []
        out.reserveCapacity(n)
        var j = start
        let end = start + n
        while j < end {
            let o = operands[j]
            if o >= 0 {
                let x = v[Int(o)]
                if x.isCollection { nested = true }
                out.append(x)
            } else {
                out.append(s[Int(-1 - o)].value)
            }
            j += 1
        }
        return out
    }

    @inline(__always)
    static func hasCollection(_ n: Int, _ start: Int, _ operands: [Int32], _ v: borrowing KRegisterBuffer<Value>) -> Bool {
        var j = start
        let end = start + n
        while j < end {
            let o = operands[j]
            if o >= 0, v[Int(o)].isCollection { return true }
            j += 1
        }
        return false
    }
}

final class Kernel {
    let code: [KI]
    let consts: [Value]
    let names: [String]
    let caches: Int
    let columnCount: Int
    let memoCount: Int
    let memoIndices: [Int32]
    let shapes: [LoomShape]
    let operands: [Int32]
    let callees: [Expr]
    let sInit: ContiguousArray<KS>
    let values: Int
    let lists: Int
    let result: Int32
    let baseCost: Int
    let usesEnvironment: Bool
    var inPlaceList: Int32 = -1
    var scratch: KLoopRun?
    var runs = 0
    var deopts = 0
    private(set) var slowSteps = 0
    private var spare: KRegs?

    init?(code: [KI], consts: [Value], names: [String], caches: Int, shapes: [LoomShape], operands: [Int32], callees: [Expr], sInit: [KS], values: Int, lists: Int, result: Int32, baseCost: Int, usesEnvironment: Bool, columns: Int = 0, memos: Int = 0, memoIndices: [Int32] = []) {
        let fused = Kernel.fuse(code)
        guard caches >= 0, columns >= 0, memos >= 0, values >= 0, lists >= 0,
              memoIndices.count <= memos,
              memoIndices.allSatisfy({ $0 == -1 || ($0 >= 0 && Int($0) < sInit.count) }),
              Kernel.valid(fused, consts: consts.count, names: names.count, caches: caches, shapes: shapes, operands: operands,
                           s: sInit.count, v: values, l: lists, columns: columns, memos: memos),
              result < 0 ? Int(-1 - result) < sInit.count : Int(result) < values else { return nil }
        self.code = fused
        columnCount = columns
        memoCount = memos
        self.memoIndices = memoIndices
        self.consts = consts
        self.names = names
        self.caches = caches
        self.shapes = shapes
        self.operands = operands
        self.callees = callees
        self.sInit = ContiguousArray(sInit)
        self.values = values
        self.lists = lists
        self.result = result
        self.baseCost = baseCost
        self.usesEnvironment = usesEnvironment
        spare = makeRegs(generation: 1)
    }

    private init(sharing kernel: Kernel, makesRegisters: Bool) {
        code = kernel.code
        columnCount = kernel.columnCount
        memoCount = kernel.memoCount
        memoIndices = kernel.memoIndices
        consts = kernel.consts
        names = kernel.names
        caches = kernel.caches
        shapes = kernel.shapes
        operands = kernel.operands
        callees = kernel.callees
        sInit = kernel.sInit
        values = kernel.values
        lists = kernel.lists
        result = kernel.result
        baseCost = kernel.baseCost
        usesEnvironment = kernel.usesEnvironment
        inPlaceList = kernel.inPlaceList
        if makesRegisters { spare = makeRegs(generation: 1) }
    }

    func template() -> Kernel { Kernel(sharing: self, makesRegisters: false) }

    func instance() -> Kernel { Kernel(sharing: self, makesRegisters: true) }

    var retainedBytes: Int {
        var bytes = 160 + 7 * 32 + code.capacity * MemoryLayout<KI>.stride + consts.capacity * MemoryLayout<Value>.stride
        bytes += operands.capacity * MemoryLayout<Int32>.stride + sInit.capacity * MemoryLayout<KS>.stride
        bytes += memoIndices.capacity * MemoryLayout<Int32>.stride
        bytes += callees.capacity * MemoryLayout<Expr>.stride + shapes.capacity * MemoryLayout<LoomShape>.stride
        bytes += names.capacity * MemoryLayout<String>.stride
        for name in names where name.utf8.count > 15 { bytes += 32 + name.utf8.count }
        return bytes
    }

    static func valid(_ code: [KI], consts: Int, names: Int, caches: Int, shapes: [LoomShape], operands: [Int32], s: Int, v: Int, l: Int, columns: Int, memos: Int = 0) -> Bool {
        func S(_ x: Int32) -> Bool { x >= 0 && Int(x) < s }
        func V(_ x: Int32) -> Bool { x >= 0 && Int(x) < v }
        func L(_ x: Int32) -> Bool { x >= 0 && Int(x) < l }
        func O(_ x: Int32) -> Bool { x >= 0 ? Int(x) < v : Int(-1 - x) < s }
        func K(_ x: Int32) -> Bool { x >= 0 && Int(x) < caches }
        func N(_ x: Int32) -> Bool { x >= 0 && Int(x) < names }
        func C(_ x: Int32) -> Bool { x >= 0 && Int(x) < consts }
        func H(_ x: Int32, _ n: Int32) -> Bool { x >= 0 && Int(x) < shapes.count && Int(n) == shapes[Int(x)].count }
        var pc = 0
        func T(_ x: Int32) -> Bool { x >= 0 && Int(x) <= code.count && (Int(x) > pc || code[Int(x)].op == .lhead) }
        func OL(_ start: Int32, _ n: Int32) -> Bool {
            guard start >= 0, n >= 0, Int(start) + Int(n) <= operands.count else { return false }
            var j = Int(start)
            while j < Int(start) + Int(n) {
                if !O(operands[j]) { return false }
                j += 1
            }
            return true
        }
        guard !code.isEmpty else { return false }
        while pc < code.count {
            let i = code[pc]
            let ok: Bool
            switch i.op {
            case .smov, .sneg, .snot, .ssqrt, .ssin, .scos, .stan, .sabs, .sfloor, .sceil, .sround:
                ok = S(i.d) && S(i.a)
            case .sadd, .ssub, .smul, .sdiv, .smod, .slt, .sle, .sgt, .sge, .seq, .sne, .sand, .sor, .scoal, .satan2, .spow, .smin, .smax:
                ok = S(i.d) && S(i.a) && S(i.b)
            case .unbox, .notv: ok = S(i.d) && V(i.a)
            case .box: ok = V(i.d) && S(i.a)
            case .vmov, .negv: ok = V(i.d) && V(i.a)
            case .vclear: ok = V(i.d)
            case .localV, .slotV, .localIndexKV: ok = V(i.d)
            case .localS, .slotS, .localIndexKS, .sinc: ok = S(i.d)
            case .fieldV: ok = V(i.d) && V(i.a) && K(i.c) && N(i.e)
            case .fieldS: ok = S(i.d) && V(i.a) && K(i.c) && N(i.e)
            case .localFieldV, .slotFieldV: ok = V(i.d) && K(i.c) && N(i.e)
            case .localFieldS, .slotFieldS: ok = S(i.d) && K(i.c) && N(i.e)
            case .elemV, .listIndexV: ok = V(i.d) && L(i.a) && S(i.b)
            case .listIndexS: ok = S(i.d) && L(i.a) && S(i.b)
            case .elemFieldV: ok = V(i.d) && L(i.a) && S(i.b) && K(i.c) && N(i.e)
            case .elemFieldS: ok = S(i.d) && L(i.a) && S(i.b) && K(i.c) && N(i.e)
            case .elemColS: ok = S(i.d) && L(i.a) && S(i.b) && i.c >= 0 && Int(i.c) < columns && N(i.e)
            case .indexV: ok = V(i.d) && V(i.a) && O(i.b)
            case .indexKV: ok = V(i.d) && V(i.a) && i.c >= 0
            case .indexKS: ok = S(i.d) && V(i.a) && i.c >= 0
            case .vconst: ok = V(i.d) && C(i.a)
            case .binV: ok = V(i.d) && O(i.a) && O(i.b) && BinaryOp(rawValue: UInt8(truncatingIfNeeded: i.c)) != nil && i.c >= 0 && i.c <= 255
            case .binVS: ok = S(i.d) && O(i.a) && O(i.b) && BinaryOp(rawValue: UInt8(truncatingIfNeeded: i.c)) != nil && i.c >= 0 && i.c <= 255
            case .callV: ok = V(i.d) && OL(i.a, i.b) && i.c >= 0 && i.c <= 255 && Builtin(rawValue: UInt8(truncatingIfNeeded: i.c)) != nil && i.e >= 0 && Int(i.e) <= memos
            case .stMark: ok = S(i.d)
            case .stDiff: ok = S(i.d) && S(i.a)
            case .stAdd: ok = S(i.a)
            case .costV: ok = OL(i.a, i.b) && i.c >= 0 && i.c <= 255 && Builtin(rawValue: UInt8(truncatingIfNeeded: i.c)) != nil
            case .hostV, .concat, .mkList: ok = V(i.d) && OL(i.a, i.b)
            case .applyV: ok = V(i.d) && OL(i.a, i.b) && i.c >= 0
            case .mkRecord: ok = V(i.d) && OL(i.a, i.b) && H(i.c, i.b)
            case .jmp: ok = T(i.a)
            case .jmpF, .jmpT: ok = T(i.a) && S(i.b)
            case .jmpFV, .jmpTV: ok = T(i.a) && V(i.b)
            case .listLoad: ok = L(i.d) && V(i.b)
            case .listCount: ok = S(i.d) && L(i.b)
            case .rangeInit: ok = S(i.d) && S(i.a) && i.b <= 2 && OL(i.c, i.b)
            case .loopTest: ok = T(i.a) && S(i.b) && S(i.c)
            case .loopNext:
                ok = i.a >= 0 && Int(i.a) < pc && code[Int(i.a)].op == .loopTest && S(i.b) && i.c >= 1
            case .rangeItem: ok = S(i.d) && S(i.a) && S(i.b)
            case .listReserve: ok = L(i.d) && S(i.a)
            case .listAppend: ok = L(i.d) && (i.c != 0 ? V(i.a) : O(i.a))
            case .listAppendItem: ok = L(i.d) && S(i.b) && (i.c >= 0 ? L(i.c) : S(i.e))
            case .listFinish: ok = V(i.d) && L(i.a)
            case .sortList: ok = V(i.d) && L(i.a) && L(i.b) && i.a != i.b
            case .minmax: ok = V(i.d) && O(i.a) && V(i.b) && O(i.e)
            case .sumV: ok = V(i.d) && O(i.a)
            case .sumSlotFieldS: ok = S(i.d) && i.a >= 0 && K(i.c) && N(i.e)
            case .sumSlotFieldV, .sortSlotFieldV: ok = V(i.d) && i.a >= 0 && K(i.c) && N(i.e)
            case .filterSlotFieldDistanceS:
                ok = V(i.d) && i.a >= 0 && K(i.c) && N(i.e) && OL(i.b, 2) && operands[Int(i.b)] < 0 && operands[Int(i.b) + 1] < 0
            case .slotIndexV: ok = V(i.d) && O(i.b)
            case .slotElemFieldV: ok = V(i.d) && O(i.b) && K(i.c) && N(i.e)
            case .slotElemFieldS: ok = S(i.d) && O(i.b) && K(i.c) && N(i.e)
            case .stIndex: ok = O(i.b) && (i.e != 0 ? V(i.c) : O(i.c))
            case .stField: ok = O(i.b) && O(i.c) && K(i.d) && N(i.e)
            case .astep: ok = i.c >= 0
            case .lhead: ok = T(i.a) && i.c >= 0 && i.e >= 0
            case .cltF, .cleF, .cgtF, .cgeF: ok = S(i.d) && T(i.a) && S(i.b) && S(i.c)
            case .mulAddL, .mulAddR, .mulSubL, .mulSubR, .subMulL, .subMulR, .addMulL, .addMulR, .mulMulL, .mulMulR:
                ok = S(i.d) && S(i.a) && S(i.b) && S(i.c) && S(i.e)
            case .smov2: ok = S(i.d) && S(i.a) && S(i.c) && S(i.e)
            case .smovJ: ok = S(i.d) && S(i.b) && T(i.a)
            case .takeList, .putList: ok = L(i.d)
            case .recInto: ok = L(i.d) && OL(i.a, i.b) && H(i.c, i.b) && S(i.e)
            case .elemSet: ok = L(i.d) && O(i.a) && S(i.e)
            case .stRec: ok = OL(i.d, i.e) && O(i.b) && H(i.c, i.e)
            case .charge: ok = V(i.a)
            case .deopt, .ret: ok = true
            }
            if !ok { return false }
            pc += 1
        }
        return true
    }

    static func pair(_ x: KI, _ y: KI) -> KI? {
        switch (x.op, y.op) {
        case (.smov, .smov): return KI(op: .smov2, d: x.d, a: x.a, c: y.a, e: y.d)
        case (.smov, .jmp): return KI(op: .smovJ, d: x.d, a: y.a, b: x.a)
        default: break
        }
        let arithmetic: Set<KOp> = [.sadd, .ssub, .smul]
        guard arithmetic.contains(x.op), arithmetic.contains(y.op), y.a == x.d || y.b == x.d else { return nil }
        let left = y.a == x.d
        let other = left ? y.b : y.a
        var op: KOp?
        switch (x.op, y.op) {
        case (.smul, .sadd): op = left ? .mulAddL : .mulAddR
        case (.smul, .ssub): op = left ? .mulSubL : .mulSubR
        case (.ssub, .smul): op = left ? .subMulL : .subMulR
        case (.sadd, .smul): op = left ? .addMulL : .addMulR
        case (.smul, .smul): op = left ? .mulMulL : .mulMulR
        default: break
        }
        guard let op else { return nil }
        return KI(op: op, d: y.d, a: x.a, b: x.b, c: other, e: x.d)
    }

    static func fuse(_ code: [KI]) -> [KI] {
        var out = code
        var n = 0
        while n + 1 < out.count {
            let x = code[n], y = code[n + 1]
            if let p = pair(x, y) { out[n] = p }
            if y.op == .jmpF, y.b == x.d {
                var op: KOp?
                switch x.op {
                case .slt: op = .cltF
                case .sle: op = .cleF
                case .sgt: op = .cgtF
                case .sge: op = .cgeF
                default: break
                }
                if let op { out[n] = KI(op: op, d: x.d, a: y.a, b: x.a, c: x.b) }
            }
            n += 1
        }
        return out
    }

    static let registerLimit = 8192
    static let codeLimit = 32768

    static func buildInPlace(_ index: Int, _ program: [Expr], slot: Int32) -> Kernel? {
        guard index >= 0, index < program.count else { return nil }
        var c = KCompiler(program: program, speculate: true)
        return c.compileInPlace(program[index], slot)
    }

    static func build(_ index: Int, _ program: [Expr], speculate: Bool = true) -> Kernel? {
        guard index >= 0, index < program.count else { return nil }
        var c = KCompiler(program: program, speculate: speculate)
        return c.compileRoot(program[index])
    }

    static let supported: Bool = {
        if #available(macOS 10.14.4, *) { return true }
        return false
    }()

    private func makeRegs(generation: UInt64) -> KRegs {
        KRegs(s: Kernel.owned(sInit), v: Kernel.owned(ContiguousArray(repeating: .null, count: values)), l: Kernel.owned(ContiguousArray(repeating: [], count: lists)),
              lgen: Kernel.owned(ContiguousArray(repeating: 0, count: lists)), cache: Kernel.owned(ContiguousArray(repeating: 0, count: caches)),
              columns: Kernel.owned(ContiguousArray(repeating: KColumn(), count: columnCount)), code: ContiguousArray(code), args: [],
              memos: ContiguousArray(repeating: KTextMemo(), count: memoCount), gen: generation)
    }

    private static func owned<T>(_ array: ContiguousArray<T>) -> ContiguousArray<T> {
        var array = array
        array.reserveCapacity(Swift.max(1, array.count))
        return array
    }

    func frame(slots: [Value], locals: ValueBuffer, env: LoomEnvironment?, program: [Expr], loop: KLoopRun?) -> (KRegs, KFrame) {
        var taken: KRegs?
        swap(&taken, &spare)
        var regs: KRegs
        if let r = taken {
            regs = r
            taken = nil
            var j = 0
            while j < regs.s.count {
                regs.s[j] = sInit[j]
                j += 1
            }
        } else {
            regs = makeRegs(generation: UInt64(runs) << 20)
        }
        let gen = regs.gen
        return (regs, KFrame(args: [], slots: slots, target: [], locals: locals, gen: gen,
                             consts: consts, shapes: shapes, names: names, operands: operands, env: env, program: program, loop: loop))
    }

    func recycle(_ r: inout KRegs, _ f: inout KFrame) {
        r.gen = f.gen
        var j = 0
        while j < r.v.count {
            r.v[j] = .null
            j += 1
        }
        j = 0
        while j < r.l.count {
            r.l[j] = []
            r.lgen[j] = 0
            j += 1
        }
        r.args.removeAll(keepingCapacity: true)
        guard r.s.count == sInit.count, r.v.count == values, r.l.count == lists, r.lgen.count == lists, r.cache.count == caches,
              r.columns.count == columnCount, r.memos.count == memoCount, r.code.count == code.count else { return }
        spare = r
    }

    func runInPlace(_ items: inout [Value], _ slots: [Value], _ locals: ValueBuffer, _ env: LoomEnvironment?, _ program: [Expr], _ steps: inout Int, _ r: KLoopRun) -> Bool {
        guard #available(macOS 10.14.4, *) else { return false }
        guard steps + baseCost <= VM.stepLimit, inPlaceList >= 0, Int(inPlaceList) < lists else { return false }
        runs &+= 1
        var (regs, f) = frame(slots: slots, locals: locals, env: env, program: program, loop: r)
        swap(&f.target, &items)
        swap(&f.log, &r.log)
        var st = steps
        var ok = false
        if execute(&regs, &f, &st), !f.log.started, st + baseCost <= VM.stepLimit {
            steps = st + baseCost
            ok = true
        } else {
            let n = Int(inPlaceList)
            if f.log.started { swap(&regs.l[n], &f.target) }
            for u in f.log.undo.reversed() where u.index >= 0 && u.index < f.target.count {
                KLoopStore.revertElement(&f.target[u.index], u)
            }
            f.log.undo.removeAll()
            f.log.started = false
        }
        swap(&f.log, &r.log)
        swap(&f.target, &items)
        recycle(&regs, &f)
        if !ok { deopts &+= 1 }
        return ok
    }

    func run(_ slots: [Value], _ locals: ValueBuffer, _ env: LoomEnvironment?, _ program: [Expr], _ steps: inout Int) -> Value? {
        guard #available(macOS 10.14.4, *) else { return nil }
        guard steps + baseCost <= VM.stepLimit else { return nil }
        runs &+= 1
        var (regs, f) = frame(slots: slots, locals: locals, env: env, program: program, loop: nil)
        var st = steps
        var out: Value?
        if execute(&regs, &f, &st) {
            st += baseCost
            if st <= VM.stepLimit {
                steps = st
                out = result >= 0 ? regs.v[Int(result)] : regs.s[Int(-1 - result)].value
            }
        }
        recycle(&regs, &f)
        if out == nil { deopts &+= 1 }
        return out
    }

    @available(macOS 10.14.4, *)
    func execute(_ regs: inout KRegs, _ f: inout KFrame, _ st: inout Int) -> Bool {
        swap(&f.args, &regs.args)
        swap(&f.memos, &regs.memos)
        var j = 0
        while j < f.memos.count {
            f.memos[j].at = 0
            j += 1
        }
        let done = execute(&regs.code, &regs.s, &regs.v, &regs.l, &regs.lgen, &regs.cache, &regs.columns, &f, &st)
        swap(&f.memos, &regs.memos)
        swap(&f.args, &regs.args)
        return done
    }

    @available(macOS 10.14.4, *)
    private func execute(_ ka: inout ContiguousArray<KI>, _ s: inout ContiguousArray<KS>, _ v: inout ContiguousArray<Value>, _ l: inout ContiguousArray<[Value]>, _ g: inout ContiguousArray<UInt64>,
                         _ cache: inout ContiguousArray<UInt64>, _ columns: inout ContiguousArray<KColumn>, _ f: inout KFrame, _ st: inout Int) -> Bool {
        var pc = 0
        let code = ka.span
        let end = code.count
        #if compiler(>=6.3)
        var s = s.mutableSpan
        var v = v.mutableSpan
        var l = l.mutableSpan
        var g = g.mutableSpan
        var cache = cache.mutableSpan
        #endif
        var cols = columns.mutableSpan
        while pc < end {
            let i = code[pc]
            pc &+= 1
            let d = Int(i.d)
            switch i.op {
            case .smov: s[d] = s[Int(i.a)]
            case .sadd: s[d] = KMath.add(s[Int(i.a)], s[Int(i.b)])
            case .ssub: s[d] = KMath.sub(s[Int(i.a)], s[Int(i.b)])
            case .smul: s[d] = KMath.mul(s[Int(i.a)], s[Int(i.b)])
            case .sdiv: s[d] = KMath.div(s[Int(i.a)], s[Int(i.b)])
            case .smod: s[d] = KMath.mod(s[Int(i.a)], s[Int(i.b)])
            case .slt: s[d] = KMath.lt(s[Int(i.a)], s[Int(i.b)])
            case .sle: s[d] = KMath.le(s[Int(i.a)], s[Int(i.b)])
            case .sgt: s[d] = KMath.gt(s[Int(i.a)], s[Int(i.b)])
            case .sge: s[d] = KMath.ge(s[Int(i.a)], s[Int(i.b)])
            case .seq: s[d] = .bool(KMath.equal(s[Int(i.a)], s[Int(i.b)]))
            case .sne: s[d] = .bool(!KMath.equal(s[Int(i.a)], s[Int(i.b)]))
            case .sand:
                let a = s[Int(i.a)]
                s[d] = a.isTruthy ? s[Int(i.b)] : a
            case .sor:
                let a = s[Int(i.a)]
                s[d] = a.isTruthy ? a : s[Int(i.b)]
            case .scoal:
                let a = s[Int(i.a)]
                s[d] = a.tag == KS.tNull ? s[Int(i.b)] : a
            case .sneg:
                let x = s[Int(i.a)]
                if x.tag == KS.tDouble {
                    s[d] = .double(-x.d)
                } else if x.tag == KS.tInt, x.i != .min {
                    s[d] = .int(0 &- x.i)
                } else {
                    s[d] = .double(-(x.asDouble ?? 0))
                }
            case .snot: s[d] = .bool(!s[Int(i.a)].isTruthy)
            case .ssqrt:
                if let x = s[Int(i.a)].asDouble, x >= 0 { s[d] = .double(x.squareRoot()) } else { s[d] = .null }
            case .sabs: s[d] = KMath.abs(s[Int(i.a)])
            case .smin:
                let a = s[Int(i.a)], b = s[Int(i.b)]
                s[d] = a.tag == KS.tNull || (b.tag != KS.tNull && (KMath.compare(b, a) ?? 0) < 0) ? b : a
            case .smax:
                let a = s[Int(i.a)], b = s[Int(i.b)]
                s[d] = a.tag == KS.tNull || (b.tag != KS.tNull && (KMath.compare(a, b) ?? 0) < 0) ? b : a
            case .sinc:
                let x = s[d]
                if x.tag == KS.tInt { s[d] = .int(x.i &+ 1) }
            case .listAppend:
                if i.c != 0 {
                    var x = Value.null
                    swap(&x, &v[Int(i.a)])
                    l[d].append(x)
                } else {
                    let x = i.a >= 0 ? v[Int(i.a)] : s[Int(-1 - i.a)].value
                    l[d].append(x)
                }
            case .jmp:
                pc = Int(i.a)
            case .jmpF:
                if !s[Int(i.b)].isTruthy { pc = Int(i.a) }
            case .jmpT:
                if s[Int(i.b)].isTruthy { pc = Int(i.a) }
            case .jmpFV:
                if !v[Int(i.b)].isTruthy { pc = Int(i.a) }
            case .jmpTV:
                if v[Int(i.b)].isTruthy { pc = Int(i.a) }
            case .sumSlotFieldS:
                let source = f.slot(Int(i.a))
                var total = KS.int(0)
                if case let .list(rows) = source {
                    for row in rows {
                        guard let field = KMath.fieldS(row, &cache[Int(i.c)], f.names, i.e) else { return false }
                        total = KMath.add(total, field)
                        st &+= 3
                        if st > VM.stepLimit { return false }
                    }
                } else if case .record = source { return false }
                s[d] = total
            case .sumSlotFieldV:
                let source = f.slot(Int(i.a))
                var total = Value.int(0)
                if case let .list(rows) = source {
                    for row in rows {
                        let field = KMath.field(row, &cache[Int(i.c)], f.names, i.e)
                        st += VM.cost(field)
                        if st > VM.stepLimit { return false }
                        total = VM.binary(.add, total, field)
                        st &+= 3
                        if st > VM.stepLimit { return false }
                    }
                } else if case .record = source { return false }
                v[d] = total
            case .sortSlotFieldV:
                let source = f.slot(Int(i.a))
                if case let .list(rows) = source {
                    var keys: [Value] = []
                    keys.reserveCapacity(Swift.min(rows.count, VM.collectionLimit))
                    for row in rows {
                        let key = KMath.field(row, &cache[Int(i.c)], f.names, i.e)
                        st += VM.cost(key)
                        if st > VM.stepLimit { return false }
                        keys.append(key)
                        st &+= 3
                        if st > VM.stepLimit { return false }
                    }
                    v[d] = VM.sortedItems(rows, by: keys)
                } else if case .record = source {
                    return false
                } else {
                    v[d] = .list([])
                }
            case .filterSlotFieldDistanceS:
                let source = f.slot(Int(i.a))
                let center = s[Int(-1 - f.operands[Int(i.b)])]
                let limit = s[Int(-1 - f.operands[Int(i.b) + 1])]
                var matches: [Value] = []
                if case let .list(rows) = source {
                    for row in rows {
                        guard let value = KMath.fieldS(row, &cache[Int(i.c)], f.names, i.e) else { return false }
                        if KMath.lt(KMath.abs(KMath.sub(value, center)), limit).isTruthy {
                            matches.append(row)
                        }
                        st &+= 8
                        if st > VM.stepLimit { return false }
                    }
                } else if case .record = source { return false }
                v[d] = .list(matches)
            case .loopTest:
                let k = s[Int(i.b)], n = s[Int(i.c)]
                guard KS.pair(k, n) == KS.ii else { return false }
                if k.i >= n.i { pc = Int(i.a) }
            case .loopNext:
                let k = s[Int(i.b)]
                guard k.tag == KS.tInt else { return false }
                let next = k.i &+ 1
                s[Int(i.b)] = .int(next)
                st &+= Int(i.c)
                if st > VM.stepLimit { return false }
                let t = code[Int(i.a)]
                let n = s[Int(t.c)]
                guard n.tag == KS.tInt else { return false }
                pc = next >= n.i ? Int(t.a) : Int(i.a) + 1
            case .mulAddL:
                let t = KMath.mul(s[Int(i.a)], s[Int(i.b)])
                s[Int(i.e)] = t
                s[d] = KMath.add(t, s[Int(i.c)])
                pc &+= 1
            case .mulAddR:
                let t = KMath.mul(s[Int(i.a)], s[Int(i.b)])
                s[Int(i.e)] = t
                s[d] = KMath.add(s[Int(i.c)], t)
                pc &+= 1
            case .mulSubL:
                let t = KMath.mul(s[Int(i.a)], s[Int(i.b)])
                s[Int(i.e)] = t
                s[d] = KMath.sub(t, s[Int(i.c)])
                pc &+= 1
            case .mulSubR:
                let t = KMath.mul(s[Int(i.a)], s[Int(i.b)])
                s[Int(i.e)] = t
                s[d] = KMath.sub(s[Int(i.c)], t)
                pc &+= 1
            case .subMulL:
                let t = KMath.sub(s[Int(i.a)], s[Int(i.b)])
                s[Int(i.e)] = t
                s[d] = KMath.mul(t, s[Int(i.c)])
                pc &+= 1
            case .subMulR:
                let t = KMath.sub(s[Int(i.a)], s[Int(i.b)])
                s[Int(i.e)] = t
                s[d] = KMath.mul(s[Int(i.c)], t)
                pc &+= 1
            case .addMulL:
                let t = KMath.add(s[Int(i.a)], s[Int(i.b)])
                s[Int(i.e)] = t
                s[d] = KMath.mul(t, s[Int(i.c)])
                pc &+= 1
            case .addMulR:
                let t = KMath.add(s[Int(i.a)], s[Int(i.b)])
                s[Int(i.e)] = t
                s[d] = KMath.mul(s[Int(i.c)], t)
                pc &+= 1
            case .mulMulL:
                let t = KMath.mul(s[Int(i.a)], s[Int(i.b)])
                s[Int(i.e)] = t
                s[d] = KMath.mul(t, s[Int(i.c)])
                pc &+= 1
            case .mulMulR:
                let t = KMath.mul(s[Int(i.a)], s[Int(i.b)])
                s[Int(i.e)] = t
                s[d] = KMath.mul(s[Int(i.c)], t)
                pc &+= 1
            case .smov2:
                s[d] = s[Int(i.a)]
                s[Int(i.e)] = s[Int(i.c)]
                pc &+= 1
            case .smovJ:
                s[d] = s[Int(i.b)]
                pc = Int(i.a)
            case .cltF:
                let r = KMath.lt(s[Int(i.b)], s[Int(i.c)])
                s[d] = r
                pc = r.isTruthy ? pc &+ 1 : Int(i.a)
            case .cleF:
                let r = KMath.le(s[Int(i.b)], s[Int(i.c)])
                s[d] = r
                pc = r.isTruthy ? pc &+ 1 : Int(i.a)
            case .cgtF:
                let r = KMath.gt(s[Int(i.b)], s[Int(i.c)])
                s[d] = r
                pc = r.isTruthy ? pc &+ 1 : Int(i.a)
            case .cgeF:
                let r = KMath.ge(s[Int(i.b)], s[Int(i.c)])
                s[d] = r
                pc = r.isTruthy ? pc &+ 1 : Int(i.a)
            case .elemColS:
                let k = s[Int(i.b)]
                let c = Int(i.c), n = Int(i.a)
                if k.tag == KS.tInt, cols[c].gen == g[n], k.i >= 0, k.i < cols[c].data.count {
                    s[d] = cols[c].data[k.i]
                } else {
                    guard let x = KColumn.miss(&cols[c], l[n], g[n], k, f.names, i.e) else { return false }
                    s[d] = x
                }
            case .rangeItem:
                let lo = s[Int(i.a)], k = s[Int(i.b)]
                guard KS.pair(lo, k) == KS.ii else { return false }
                s[d] = .int(lo.i &+ k.i)
            case .elemFieldS:
                let k = s[Int(i.b)]
                let n = Int(i.a)
                guard k.tag == KS.tInt, k.i >= 0, k.i < l[n].count,
                      let x = KMath.fieldS(l[n][k.i], &cache[Int(i.c)], f.names, i.e) else { return false }
                s[d] = x
            case .fieldS:
                guard let x = KMath.fieldS(v[Int(i.a)], &cache[Int(i.c)], f.names, i.e) else { return false }
                s[d] = x
            case .fieldV:
                let x = KMath.field(v[Int(i.a)], &cache[Int(i.c)], f.names, i.e)
                v[d] = x
            case .listIndexS:
                let k = s[Int(i.b)]
                let n = Int(i.a)
                if k.tag == KS.tInt, k.i >= 0, k.i < l[n].count {
                    guard let x = KMath.scalar(l[n][k.i]) else { return false }
                    s[d] = x
                } else {
                    guard let x = KS(VM.subscriptValue(.list(l[n]), k.value)) else { return false }
                    s[d] = x
                }
            case .lhead:
                guard let r = f.loop else { return false }
                if !KLoopRun.head(r, &f.log, &st, Int(i.c), Int(i.e)) {
                    if f.log.exhausted { return false }
                    f.log.exhausted = true
                    pc = Int(i.a)
                }
            case .charge:
                st += VM.cost(v[Int(i.a)])
                if st > VM.stepLimit { return false }
            case .ret:
                return true
            case .vclear: v[d] = .null
            case .slotIndexV:
                let key = i.b >= 0 ? v[Int(i.b)] : s[Int(-1 - i.b)].value
                v[d] = KLoopStore.element(f.slot(Int(i.a)), key)
            case .slotElemFieldS:
                let key = i.b >= 0 ? v[Int(i.b)] : s[Int(-1 - i.b)].value
                guard let x = KLoopStore.elementFieldS(f.slot(Int(i.a)), key, &cache[Int(i.c)], f.names, i.e) else { return false }
                s[d] = x
            case .astep:
                guard f.loop != nil else { return false }
                f.log.iterSteps += Int(i.c)
            case .stIndex:
                guard f.loop != nil else { return false }
                var x: Value
                if i.e != 0 {
                    x = .null
                    swap(&x, &v[Int(i.c)])
                } else {
                    x = i.c >= 0 ? v[Int(i.c)] : s[Int(-1 - i.c)].value
                }
                let key = i.b >= 0 ? v[Int(i.b)] : s[Int(-1 - i.b)].value
                guard KLoopStore.storeIndex(&f.slots, i.a, key, x, &f.log) else { return false }
            case .stField:
                guard f.loop != nil, i.e >= 0, Int(i.e) < f.names.count else { return false }
                let key = i.b >= 0 ? v[Int(i.b)] : s[Int(-1 - i.b)].value
                let x = i.c >= 0 ? v[Int(i.c)] : s[Int(-1 - i.c)].value
                guard KLoopStore.storeField(&f.slots, i.a, key, x, f.names[Int(i.e)], &cache[Int(i.d)], &f.log) else { return false }
            case .elemSet:
                guard f.loop != nil, let k = s[Int(i.e)].int, k >= 0, k < l[d].count else { return false }
                let x = i.a >= 0 ? v[Int(i.a)] : s[Int(-1 - i.a)].value
                KLoopStore.elementSet(&l[d][k], x, k, &f.log)
                f.gen &+= 1
                g[d] = f.gen
            case .recInto:
                guard f.loop != nil, let k = s[Int(i.e)].int, k >= 0, k < l[d].count else { return false }
                let n = Int(i.b), start = Int(i.a)
                var j = start
                while j < start + n {
                    let o = f.operands[j]
                    if o >= 0, v[Int(o)].isCollection { break }
                    j += 1
                }
                guard j == start + n, var rec = KLoopStore.takeRecord(&l[d][k], f.shapes[Int(i.c)], n) else {
                    guard slowStep(i, &s, &v, &l, &g, &cache, &f, &st) else { return false }
                    continue
                }
                var changed = false
                j = 0
                while j < n {
                    let o = f.operands[start + j]
                    if o < 0 {
                        if KLoopStore.putScalar(&rec, j, s[Int(-1 - o)], k, &f.log, -1) { changed = true }
                    } else {
                        if KLoopStore.putBoxed(&rec, j, v[Int(o)], k, &f.log, -1) { changed = true }
                    }
                    j += 1
                }
                if changed { f.log.changed = true }
                l[d][k] = .record(rec)
                f.gen &+= 1
                g[d] = f.gen
            case .stRec:
                guard f.loop != nil else { return false }
                let n = Int(i.e), start = Int(i.d), p = Int(i.a)
                var j = start
                while j < start + n {
                    let o = f.operands[j]
                    if o >= 0, v[Int(o)].isCollection { break }
                    j += 1
                }
                guard j == start + n else {
                    guard slowStep(i, &s, &v, &l, &g, &cache, &f, &st) else { return false }
                    continue
                }
                guard p >= 0, p < f.slots.count, case .list = f.slots[p] else { return false }
                let key = i.b >= 0 ? v[Int(i.b)] : s[Int(-1 - i.b)].value
                guard let k = key.asInt else { break }
                var whole = Value.null
                swap(&whole, &f.slots[p])
                guard case var .list(list) = whole else {
                    f.slots[p] = whole
                    return false
                }
                whole = .null
                guard k >= 0, k < list.count else {
                    f.slots[p] = .list(list)
                    break
                }
                guard var rec = KLoopStore.takeRecord(&list[k], f.shapes[Int(i.c)], n) else {
                    f.slots[p] = .list(list)
                    guard slowStep(i, &s, &v, &l, &g, &cache, &f, &st) else { return false }
                    continue
                }
                var changed = false
                j = 0
                while j < n {
                    let o = f.operands[start + j]
                    if o < 0 {
                        if KLoopStore.putScalar(&rec, j, s[Int(-1 - o)], k, &f.log, i.a) { changed = true }
                    } else {
                        if KLoopStore.putBoxed(&rec, j, v[Int(o)], k, &f.log, i.a) { changed = true }
                    }
                    j += 1
                }
                if changed { f.log.touch(i.a) }
                list[k] = .record(rec)
                f.slots[p] = .list(list)
            case .stan: s[d] = s[Int(i.a)].asDouble.map { .double(Foundation.tan($0)) } ?? .null
            case .ssin: s[d] = s[Int(i.a)].asDouble.map { .double(Foundation.sin($0)) } ?? .null
            case .scos: s[d] = s[Int(i.a)].asDouble.map { .double(Foundation.cos($0)) } ?? .null
            case .sfloor, .sceil, .sround:
                let a = s[Int(i.a)]
                if a.tag == KS.tInt { s[d] = a }
                else if let number = a.asDouble {
                    let rule: FloatingPointRoundingRule = i.op == .sfloor ? .down : i.op == .sceil ? .up : .toNearestOrAwayFromZero
                    s[d] = KMath.toInt(number.rounded(rule))
                } else { s[d] = .null }
            case .satan2:
                if let y = s[Int(i.a)].asDouble, let x = s[Int(i.b)].asDouble { s[d] = .double(Foundation.atan2(y, x)) } else { s[d] = .null }
            case .spow: s[d] = KMath.pow(s[Int(i.a)], s[Int(i.b)])
            case .unbox:
                guard let x = KS(v[Int(i.a)]) else { return false }
                s[d] = x
            case .box: v[d] = s[Int(i.a)].value
            case .vmov:
                let x = v[Int(i.a)]
                v[d] = x
            case .notv: s[d] = .bool(!v[Int(i.a)].isTruthy)
            case .negv:
                let x = v[Int(i.a)]
                if case let .int(n) = x, n != .min { v[d] = .int(0 &- n) } else { v[d] = .double(-(x.asDouble ?? 0)) }
            case .localV:
                v[d] = f.local(Int(i.a))
            case .localS:
                guard let x = KS(f.local(Int(i.a))) else { return false }
                s[d] = x
            case .slotV:
                v[d] = f.slot(Int(i.a))
            case .slotS:
                guard let x = KS(f.slot(Int(i.a))) else { return false }
                s[d] = x
            case .indexKV:
                let x = KMath.index(v[Int(i.a)], Int(i.c))
                v[d] = x
            case .indexKS:
                guard let x = KS(KMath.index(v[Int(i.a)], Int(i.c))) else { return false }
                s[d] = x
            case .localIndexKV:
                v[d] = KMath.index(f.local(Int(i.a)), Int(i.c))
            case .localIndexKS:
                guard let x = KS(KMath.index(f.local(Int(i.a)), Int(i.c))) else { return false }
                s[d] = x
            case .vconst: v[d] = f.consts[Int(i.a)]
            case .binV:
                guard let op = BinaryOp(rawValue: UInt8(truncatingIfNeeded: i.c)) else { return false }
                let a = (i.a >= 0 ? v[Int(i.a)] : s[Int(-1 - i.a)].value), b = (i.b >= 0 ? v[Int(i.b)] : s[Int(-1 - i.b)].value)
                st += VM.binaryCost(op, a, b)
                v[d] = VM.binary(op, a, b)
            case .binVS:
                guard let op = BinaryOp(rawValue: UInt8(truncatingIfNeeded: i.c)) else { return false }
                let a = (i.a >= 0 ? v[Int(i.a)] : s[Int(-1 - i.a)].value), b = (i.b >= 0 ? v[Int(i.b)] : s[Int(-1 - i.b)].value)
                st += VM.binaryCost(op, a, b)
                guard let x = KS(VM.binary(op, a, b)) else { return false }
                s[d] = x
            default:
                guard slowStep(i, &s, &v, &l, &g, &cache, &f, &st) else { return false }
            }
        }
        return false
    }

    @available(macOS 10.14.4, *)
    @inline(never)
    private func slowStep(_ i: KI, _ s: inout KRegisterBuffer<KS>, _ v: inout KRegisterBuffer<Value>, _ l: inout KRegisterBuffer<[Value]>, _ g: inout KRegisterBuffer<UInt64>,
                          _ cache: inout KRegisterBuffer<UInt64>, _ f: inout KFrame, _ st: inout Int) -> Bool {
        slowSteps &+= 1
        let d = Int(i.d)
        switch i.op {
        case .localFieldV:
            v[d] = KMath.field(f.local(Int(i.a)), &cache[Int(i.c)], f.names, i.e)
        case .localFieldS:
            guard let x = KMath.fieldS(f.local(Int(i.a)), &cache[Int(i.c)], f.names, i.e) else { return false }
            s[d] = x
        case .slotFieldV:
            v[d] = KMath.field(f.slot(Int(i.a)), &cache[Int(i.c)], f.names, i.e)
        case .slotFieldS:
            guard let x = KMath.fieldS(f.slot(Int(i.a)), &cache[Int(i.c)], f.names, i.e) else { return false }
            s[d] = x
        case .elemV:
            let n = Int(i.a)
            guard let k = s[Int(i.b)].int, k >= 0, k < l[n].count else { return false }
            let x = l[n][k]
            v[d] = x
        case .elemFieldV:
            let n = Int(i.a)
            guard let k = s[Int(i.b)].int, k >= 0, k < l[n].count else { return false }
            let x = KMath.field(l[n][k], &cache[Int(i.c)], f.names, i.e)
            v[d] = x
        case .indexV:
            let base = v[Int(i.a)]
            let key = KArr.operand(i.b, s, v)
            if case let .string(t) = base { st += t.utf8.count >> 5 }
            v[d] = VM.subscriptValue(base, key)
        case .callV:
            guard let fn = Builtin(rawValue: UInt8(truncatingIfNeeded: i.c)) else { return false }
            let n = Int(i.b)
            let start = Int(i.a)
            if n == 1, fn == .lower || fn == .upper {
                let value = KArr.operand(f.operands[start], s, v)
                st += VM.size(value)
                guard st <= VM.stepLimit else { return false }
                if i.e > 0 {
                    let m = Int(i.e) - 1
                    let reg = m < memoIndices.count ? memoIndices[m] : -1
                    let slot = reg >= 0 ? s[Int(reg)].int : nil
                    v[d] = f.memos[m].call(fn, value, slot: slot)
                } else {
                    v[d] = LoomText.changeCase(fn, value)
                }
                break
            }
            if n == 2, fn == .contains {
                let collection = KArr.operand(f.operands[start], s, v)
                let needle = KArr.operand(f.operands[start + 1], s, v)
                st += VM.size(collection) + VM.size(needle)
                guard st <= VM.stepLimit else { return false }
                v[d] = f.membership.lookup(collection, needle, site: start) ?? VM.contains(collection, needle)
                break
            }
            f.args.removeAll(keepingCapacity: true)
            var j = start
            while j < start + n {
                let x = KArr.operand(f.operands[j], s, v)
                f.args.append(x)
                j += 1
            }
            let args = ValueBuffer(f.args)
            st += VM.cost(fn, args)
            if st > VM.stepLimit { return false }
            v[d] = VM.call(fn, args, f.env)
        case .stMark:
            s[d] = .int(st)
        case .stDiff:
            s[d] = .int(st - s[Int(i.a)].i)
        case .stAdd:
            st += s[Int(i.a)].i
            if st > VM.stepLimit { return false }
        case .costV:
            guard let fn = Builtin(rawValue: UInt8(truncatingIfNeeded: i.c)) else { return false }
            let n = Int(i.b)
            let start = Int(i.a)
            f.args.removeAll(keepingCapacity: true)
            var j = start
            while j < start + n {
                f.args.append(KArr.operand(f.operands[j], s, v))
                j += 1
            }
            st += VM.cost(fn, ValueBuffer(f.args))
            if st > VM.stepLimit { return false }
        case .hostV:
            let n = Int(i.b)
            let start = Int(i.a)
            var args: [Value] = []
            args.reserveCapacity(n)
            var j = start
            while j < start + n {
                args.append(KArr.operand(f.operands[j], s, v))
                j += 1
            }
            st += 1
            v[d] = f.env?.host(i.c, args) ?? .null
        case .applyV:
            let n = Int(i.b)
            let start = Int(i.a)
            let c = Int(i.c)
            guard c >= 0, c < f.program.count else { return false }
            let callee = f.program[c]
            let owner = VMStack.current
            var stack = owner.take()
            let base = stack.count
            var j = start
            while j < start + n {
                stack.append(KArr.operand(f.operands[j], s, v))
                j += 1
            }
            let r: Value
            if case let .frame(fs)? = callee.code.first {
                let size = Swift.max(n, Int(fs))
                stack.appendNulls(size - n)
                r = VM.interpret(callee, from: 1, f.slots, VMLocals(frame: base, size: size), f.env, f.program, Int(i.e), &st, &stack)
            } else {
                r = VM.run(callee, f.slots, VMLocals(frame: base, size: n), f.env, f.program, Int(i.e), &st, &stack)
            }
            stack.trim(to: base)
            owner.give(&stack)
            st += 1 + VM.cost(r)
            if st > VM.stepLimit { return false }
            v[d] = r
        case .concat:
            let n = Int(i.b)
            let start = Int(i.a)
            var out = ""
            var fits = true
            var j = start
            while j < start + n && fits {
                let t = KArr.operand(f.operands[j], s, v).text
                fits = out.utf8.count + t.utf8.count <= VM.stringLimit
                if fits { out += t }
                j += 1
            }
            st += out.utf8.count >> 5
            v[d] = fits ? .string(out) : .null
        case .mkList:
            var nested = false
            let made = Value.list(KArr.gather(Int(i.b), Int(i.a), f.operands, s, v, &nested))
            if nested {
                let nodes = LoomRuntimeLimits.consumed(made)
                st += nodes >> 4
                v[d] = nodes <= LoomRuntimeLimits.valueNodes ? made : .null
            } else {
                v[d] = made
            }
        case .mkRecord:
            var nested = false
            let made = Value.record(LoomRecord(shape: f.shapes[Int(i.c)], values: KArr.gather(Int(i.b), Int(i.a), f.operands, s, v, &nested)))
            if nested {
                let nodes = LoomRuntimeLimits.consumed(made)
                st += nodes >> 4
                v[d] = nodes <= LoomRuntimeLimits.valueNodes ? made : .null
            } else {
                v[d] = made
            }
        case .listLoad:
            switch v[Int(i.b)] {
            case let .list(items): l[d] = items
            case .record: return false
            case _ where i.c != 0: return false
            default: l[d] = []
            }
            KArr.loaded(d, &g, &f)
        case .listCount:
            s[d] = .int(l[Int(i.b)].count)
        case .rangeInit:
            let n = Int(i.b)
            let start = Int(i.c)
            let a0 = n > 0 ? KArr.operand(f.operands[start], s, v) : .null
            let a1 = n > 1 ? KArr.operand(f.operands[start + 1], s, v) : .null
            let lo = n > 1 ? (a0.asInt ?? 0) : 0
            let hi = n > 1 ? (a1.asInt ?? 0) : (a0.asInt ?? 0)
            var count = 0
            if hi > lo {
                let span = hi.subtractingReportingOverflow(lo)
                count = span.overflow ? VM.collectionLimit : Swift.min(span.partialValue, VM.collectionLimit)
            }
            st += count >> 4
            s[d] = .int(lo)
            s[Int(i.a)] = .int(count)
        case .listReserve:
            if let n = s[Int(i.a)].int, n > 0 { l[d].reserveCapacity(Swift.min(n, VM.collectionLimit)) }
        case .listAppendItem:
            guard let k = s[Int(i.b)].int else { return false }
            if i.c >= 0 {
                let n = Int(i.c)
                guard k >= 0, k < l[n].count else { return false }
                let x = l[n][k]
                l[d].append(x)
            } else {
                guard let lo = s[Int(i.e)].int else { return false }
                l[d].append(.int(lo &+ k))
            }
        case .listFinish:
            var items: [Value] = []
            swap(&items, &l[Int(i.a)])
            KArr.loaded(Int(i.a), &g, &f)
            v[d] = .list(items)
        case .sortList:
            var keys: [Value] = []
            swap(&keys, &l[Int(i.b)])
            KArr.loaded(Int(i.b), &g, &f)
            guard keys.count == l[Int(i.a)].count else { return false }
            v[d] = VM.sortedItems(l[Int(i.a)], by: keys)
        case .minmax:
            let r = KArr.operand(i.a, s, v)
            let best = v[d]
            let isMin = i.c != 0
            if r != .null, best == .null || (VM.compare(r, best).map { isMin ? $0 < 0 : $0 > 0 } ?? false) {
                v[d] = r
                v[Int(i.b)] = KArr.operand(i.e, s, v)
            }
        case .sumV:
            let x = KArr.operand(i.a, s, v)
            v[d] = VM.binary(.add, v[d], x)
        case .slotIndexV:
            let key = KArr.operand(i.b, s, v)
            v[d] = KLoopStore.element(f.slot(Int(i.a)), key)
        case .slotElemFieldV:
            let key = KArr.operand(i.b, s, v)
            v[d] = KLoopStore.elementField(f.slot(Int(i.a)), key, &cache[Int(i.c)], f.names, i.e)
        case .slotElemFieldS:
            let key = KArr.operand(i.b, s, v)
            guard let x = KLoopStore.elementFieldS(f.slot(Int(i.a)), key, &cache[Int(i.c)], f.names, i.e) else { return false }
            s[d] = x
        case .listIndexV:
            let k = s[Int(i.b)]
            let n = Int(i.a)
            if k.tag == KS.tInt, k.i >= 0, k.i < l[n].count {
                let x = l[n][k.i]
                v[d] = x
            } else {
                v[d] = VM.subscriptValue(.list(l[n]), k.value)
            }
        case .stIndex:
            guard f.loop != nil else { return false }
            var x: Value
            if i.e != 0 {
                x = .null
                swap(&x, &v[Int(i.c)])
            } else {
                x = KArr.operand(i.c, s, v)
            }
            let key = KArr.operand(i.b, s, v)
            return KLoopStore.storeIndex(&f.slots, i.a, key, x, &f.log)
        case .stRec:
            guard f.loop != nil else { return false }
            let n = Int(i.e), start = Int(i.d)
            var nested = KArr.hasCollection(n, start, f.operands, v)
            let key = KArr.operand(i.b, s, v)
            let shape = f.shapes[Int(i.c)]
            if !nested, let done = KLoopStore.storeRecord(&f.slots, i.a, key, shape, n, start, f.operands, s, v, &f.log) { return done }
            var made = Value.record(LoomRecord(shape: shape, values: KArr.gather(n, start, f.operands, s, v, &nested)))
            if nested {
                let nodes = LoomRuntimeLimits.consumed(made)
                st += nodes >> 4
                if nodes > LoomRuntimeLimits.valueNodes { made = .null }
            }
            return KLoopStore.storeIndex(&f.slots, i.a, key, made, &f.log)
        case .stField:
            guard f.loop != nil, i.e >= 0, Int(i.e) < f.names.count else { return false }
            let key = KArr.operand(i.b, s, v), x = KArr.operand(i.c, s, v)
            return KLoopStore.storeField(&f.slots, i.a, key, x, f.names[Int(i.e)], &cache[Int(i.d)], &f.log)
        case .astep:
            guard f.loop != nil else { return false }
            f.log.iterSteps += Int(i.c)
        case .takeList:
            guard f.loop != nil else { return false }
            swap(&l[d], &f.target)
            KArr.loaded(d, &g, &f)
            f.log.started = true
        case .putList:
            guard f.loop != nil else { return false }
            swap(&l[d], &f.target)
            KArr.loaded(d, &g, &f)
            f.log.started = false
        case .recInto:
            guard f.loop != nil, let k = s[Int(i.e)].int, k >= 0, k < l[d].count else { return false }
            let n = Int(i.b), start = Int(i.a)
            var nested = KArr.hasCollection(n, start, f.operands, v)
            let shape = f.shapes[Int(i.c)]
            if !nested, KLoopStore.recordInto(&l[d][k], shape, n, start, f.operands, s, v, k, &f.log) {
                KArr.loaded(d, &g, &f)
                break
            }
            var made = Value.record(LoomRecord(shape: shape, values: KArr.gather(n, start, f.operands, s, v, &nested)))
            if nested {
                let nodes = LoomRuntimeLimits.consumed(made)
                st += nodes >> 4
                if nodes > LoomRuntimeLimits.valueNodes { made = .null }
            }
            KLoopStore.elementSet(&l[d][k], made, k, &f.log)
            KArr.loaded(d, &g, &f)
        case .elemSet:
            guard f.loop != nil, let k = s[Int(i.e)].int, k >= 0, k < l[d].count else { return false }
            let x = KArr.operand(i.a, s, v)
            KLoopStore.elementSet(&l[d][k], x, k, &f.log)
            KArr.loaded(d, &g, &f)
        case .deopt, .ret:
            return false
        default:
            return false
        }
        return true
    }
}

enum KMath {
    @inline(__always)
    static func toInt(_ d: Double) -> KS {
        guard d.isFinite, Swift.abs(d) < 9.2e18 else { return .double(d) }
        return .int(Int(d))
    }

    @inline(__always)
    static func field(_ x: Value, _ cache: inout UInt64, _ names: [String], _ n: Int32) -> Value {
        if case let .record(r) = x {
            let c = cache
            if UInt32(truncatingIfNeeded: c >> 32) == r.shape.id {
                let i = Int(UInt32(truncatingIfNeeded: c))
                return i < r.values.count ? r.values[i] : .null
            }
        }
        return fieldMiss(x, &cache, names, n)
    }

    @inline(__always)
    static func fieldS(_ x: Value, _ cache: inout UInt64, _ names: [String], _ n: Int32) -> KS? {
        if case let .record(r) = x {
            let c = cache
            if UInt32(truncatingIfNeeded: c >> 32) == r.shape.id {
                let i = Int(UInt32(truncatingIfNeeded: c))
                guard i < r.values.count else { return .null }
                switch r.values[i] {
                case let .double(y): return .double(y)
                case let .int(y): return .int(y)
                case let .bool(y): return .bool(y)
                case .null: return .null
                default: return nil
                }
            }
        }
        return KS(fieldMiss(x, &cache, names, n))
    }

    @inline(__always)
    static func scalar(_ x: Value) -> KS? {
        switch x {
        case let .double(y): return .double(y)
        case let .int(y): return .int(y)
        case let .bool(y): return .bool(y)
        case .null: return .null
        default: return nil
        }
    }

    @inline(never)
    static func fieldMiss(_ base: Value, _ cache: inout UInt64, _ names: [String], _ n: Int32) -> Value {
        guard n >= 0, Int(n) < names.count else { return .null }
        let name = names[Int(n)]
        if case let .record(r) = base {
            guard let i = r.shape.index(of: name), i >= 0, i < r.values.count else {
                if r.shape.id != UInt32.max {
                    cache = UInt64(r.shape.id) << 32 | UInt64(UInt32.max)
                }
                return .null
            }
            if r.shape.id != UInt32.max {
                cache = UInt64(r.shape.id) << 32 | UInt64(i)
            }
            return r.values[i]
        }
        return VM.field(base, name)
    }

    @inline(__always)
    static func index(_ x: Value, _ k: Int) -> Value {
        if case let .list(l) = x { return k >= 0 && k < l.count ? l[k] : .null }
        return VM.subscriptValue(x, .int(k))
    }

    @inline(never)
    static func slow(_ op: BinaryOp, _ a: KS, _ b: KS) -> KS {
        KS(VM.binary(op, a.value, b.value)) ?? .null
    }

    @inline(__always)
    static func mixed(_ a: KS, _ b: KS) -> Bool {
        (a.tag & 0xFE) == 2 && (b.tag & 0xFE) == 2
    }

    @inline(__always)
    static func real(_ a: KS) -> Double {
        a.tag == KS.tDouble ? a.d : Double(a.i)
    }

    @inline(__always)
    static func add(_ a: KS, _ b: KS) -> KS {
        let k = KS.pair(a, b)
        if k == KS.dd { return .double(a.d + b.d) }
        if k == KS.ii {
            let (r, o) = a.i.addingReportingOverflow(b.i)
            return o ? .double(Double(a.i) + Double(b.i)) : .int(r)
        }
        if mixed(a, b) { return .double(real(a) + real(b)) }
        return slow(.add, a, b)
    }

    @inline(__always)
    static func sub(_ a: KS, _ b: KS) -> KS {
        let k = KS.pair(a, b)
        if k == KS.dd { return .double(a.d - b.d) }
        if k == KS.ii {
            let (r, o) = a.i.subtractingReportingOverflow(b.i)
            return o ? .double(Double(a.i) - Double(b.i)) : .int(r)
        }
        if mixed(a, b) { return .double(real(a) - real(b)) }
        return slow(.sub, a, b)
    }

    @inline(__always)
    static func abs(_ a: KS) -> KS {
        if a.tag == KS.tInt, a.i != .min { return .int(Swift.abs(a.i)) }
        return a.asDouble.map { .double(Swift.abs($0)) } ?? .null
    }

    @inline(__always)
    static func mul(_ a: KS, _ b: KS) -> KS {
        let k = KS.pair(a, b)
        if k == KS.dd { return .double(a.d * b.d) }
        if k == KS.ii {
            let (r, o) = a.i.multipliedReportingOverflow(by: b.i)
            return o ? .double(Double(a.i) * Double(b.i)) : .int(r)
        }
        if mixed(a, b) { return .double(real(a) * real(b)) }
        return slow(.mul, a, b)
    }

    @inline(__always)
    static func div(_ a: KS, _ b: KS) -> KS {
        let k = KS.pair(a, b)
        if k == KS.ii {
            let x = a.i, y = b.i
            if y == 0 { return .null }
            if !(x == .min && y == -1), x % y == 0 { return .int(x / y) }
            return .double(Double(x) / Double(y))
        }
        if mixed(a, b) {
            let y = real(b)
            return y != 0 ? .double(real(a) / y) : .null
        }
        return slow(.div, a, b)
    }

    @inline(__always)
    static func mod(_ a: KS, _ b: KS) -> KS {
        if KS.pair(a, b) == KS.ii, b.i != 0, !(a.i == .min && b.i == -1) { return .int(a.i % b.i) }
        return slow(.mod, a, b)
    }

    @inline(__always)
    static func lt(_ a: KS, _ b: KS) -> KS {
        let k = KS.pair(a, b)
        if k == KS.dd { return .bool(a.d < b.d) }
        if k == KS.ii { return .bool(a.i < b.i) }
        if mixed(a, b) { return .bool(mixedOrder(a, b) < 0) }
        return slow(.lt, a, b)
    }

    @inline(__always)
    static func le(_ a: KS, _ b: KS) -> KS {
        let k = KS.pair(a, b)
        if k == KS.dd { return .bool(!(a.d > b.d)) }
        if k == KS.ii { return .bool(a.i <= b.i) }
        if mixed(a, b) { return .bool(mixedOrder(a, b) <= 0) }
        return slow(.le, a, b)
    }

    @inline(__always)
    static func gt(_ a: KS, _ b: KS) -> KS {
        let k = KS.pair(a, b)
        if k == KS.dd { return .bool(a.d > b.d) }
        if k == KS.ii { return .bool(a.i > b.i) }
        if mixed(a, b) { return .bool(mixedOrder(a, b) > 0) }
        return slow(.gt, a, b)
    }

    @inline(__always)
    static func ge(_ a: KS, _ b: KS) -> KS {
        let k = KS.pair(a, b)
        if k == KS.dd { return .bool(!(a.d < b.d)) }
        if k == KS.ii { return .bool(a.i >= b.i) }
        if mixed(a, b) { return .bool(mixedOrder(a, b) >= 0) }
        return slow(.ge, a, b)
    }

    @inline(__always)
    static func equal(_ a: KS, _ b: KS) -> Bool {
        let k = KS.pair(a, b)
        if k == KS.ii { return a.i == b.i }
        if k == KS.dd { return a.d == b.d }
        if mixed(a, b) {
            return a.tag == KS.tInt ? Int(exactly: b.d) == a.i : Int(exactly: a.d) == b.i
        }
        return slowEqual(a, b)
    }

    @inline(never)
    static func slowEqual(_ a: KS, _ b: KS) -> Bool {
        VM.equal(a.value, b.value)
    }

    @inline(__always)
    private static func mixedOrder(_ a: KS, _ b: KS) -> Int {
        a.tag == KS.tInt ? VM.integerDoubleOrder(a.i, b.d) : -VM.integerDoubleOrder(b.i, a.d)
    }

    @inline(__always)
    static func compare(_ a: KS, _ b: KS) -> Int? {
        let k = KS.pair(a, b)
        if k == KS.ii { return a.i < b.i ? -1 : (a.i > b.i ? 1 : 0) }
        if k != KS.dd, mixed(a, b) { return mixedOrder(a, b) }
        guard let x = a.asDouble, let y = b.asDouble else { return nil }
        return x < y ? -1 : (x > y ? 1 : 0)
    }

    static func pow(_ a: KS, _ b: KS) -> KS {
        if a.tag == KS.tInt, b.tag == KS.tInt, let power = VM.integerPower(a.i, b.i) { return .int(power) }
        guard let x = a.asDouble, let y = b.asDouble else { return .null }
        let r = Foundation.pow(x, y)
        return r.isFinite ? .double(r) : .null
    }
}

extension VM {
    static func integerPower(_ base: Int, _ exponent: Int) -> Int? {
        guard exponent >= 0 else { return nil }
        var result = 1, factor = base, remaining = exponent
        while true {
            if remaining & 1 == 1 {
                let product = result.multipliedReportingOverflow(by: factor)
                if product.overflow { return nil }
                result = product.partialValue
            }
            remaining >>= 1
            if remaining == 0 { return result }
            let square = factor.multipliedReportingOverflow(by: factor)
            if square.overflow { return nil }
            factor = square.partialValue
        }
    }

    public static func kernelListing(program: [Expr], index: Int, speculate: Bool = true) -> String? {
        guard let k = Kernel.build(index, program, speculate: speculate) else { return nil }
        var out = "registers s\(k.sInit.count) v\(k.values) l\(k.lists) result \(k.result) base \(k.baseCost)\n"
        for (n, i) in k.code.enumerated() { out += "\(n) \(i.op) d\(i.d) a\(i.a) b\(i.b) c\(i.c) e\(i.e)\n" }
        return out
    }
}
