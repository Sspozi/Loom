import Foundation
import LoomCompiler
import LoomCore

final class LoomMockSession {
    struct Call {
        let name: String
        let arguments: [Value]
    }

    private struct Delivery {
        let due: Double
        let order: UInt64
        let run: () -> Void
        let timer: TimerHandle?

        func precedes(_ other: Delivery) -> Bool {
            due < other.due || (due == other.due && order < other.order)
        }
    }

    private final class TimerHandle {
        var cancelled = false
    }

    private final class Subscription {
        var cancelled = false
    }

    private(set) var calls: [Call] = []
    private(set) var errors: [String] = []
    private var cursors: [String: Int] = [:]
    private var pending: [Delivery] = []
    private var nextOrder: UInt64 = 0
    private var time: Double = 0
    private var automatic = false
    private let recordCalls: Bool

    init(recordCalls: Bool = true) {
        self.recordCalls = recordCalls
    }

    func startLiveDelivery() {
        automatic = true
        let deliveries = pending.sorted { $0.order < $1.order }
        pending.removeAll()
        for delivery in deliveries { schedule(max(0, delivery.due - time), delivery.run) }
    }

    func libraries(_ registry: LoomLibraries, document: Document, responses: [String: Value]) -> LoomLibraries {
        let libraries = LoomLibraries().merged(with: registry)
        let unimplemented = Set(registry.unimplemented)
        for name in document.functions {
            let scripted = responses[name]
            let missing = unimplemented.contains(name)
            let isClock = name.hasPrefix("time.") || name == "motion.reduced"
            for function in registry.functions(named: name) {
                switch function.kind {
                case .pure where scripted != nil || missing:
                    libraries.implement(name) { [weak self] arguments in
                        self?.response(name, arguments, scripted)?.value ?? .null
                    }
                case .pure where recordCalls:
                    libraries.implement(name) { [weak self] arguments in
                        self?.record(name, arguments)
                        return registry.callPure(name, arguments)
                    }
                case .action where scripted != nil || missing:
                    libraries.implementAction(name) { [weak self] arguments, call in
                        guard let self, let response = self.response(name, arguments, scripted) else { return }
                        for reply in response.replies {
                            guard let handler = reply["handler"]?.asString, !handler.isEmpty,
                                  let delay = self.delay(reply["delayMs"], name) else {
                                self.errors.append("\(name): reply requires a handler and a valid delay")
                                continue
                            }
                            let args = reply["args"]?.asList ?? []
                            self.schedule(delay) { call.send(handler == "$event" ? arguments.first?.text ?? "" : handler, args) }
                        }
                    }
                case .action where recordCalls:
                    libraries.implementAction(name) { [weak self] arguments, call in
                        self?.record(name, arguments)
                        registry.callAction(name, arguments, call)
                    }
                case .source where scripted != nil || missing || isClock:
                    libraries.implementSource(name) { [weak self] arguments, _, emit in
                        let subscription = Subscription()
                        guard let self, let response = self.response(name, arguments, scripted) else { return {} }
                        if let value = response.value { emit(value) }
                        for publication in response.publications {
                            guard let value = publication["value"], let delay = self.delay(publication["delayMs"], name) else {
                                self.errors.append("\(name): publication requires a value and a valid delay")
                                continue
                            }
                            self.schedule(delay) { if !subscription.cancelled { emit(value) } }
                        }
                        return { subscription.cancelled = true }
                    }
                case .async where scripted == nil && name == "time.sleep":
                    libraries.implementAsync(name) { [weak self] arguments, call in
                        guard let self else { return }
                        self.record(name, arguments)
                        let milliseconds = arguments.first?.asDouble ?? 0
                        guard milliseconds.isFinite && milliseconds > 0 else { return call.reply(.bool(true)) }
                        self.schedule(min(3_600_000, milliseconds)) { call.reply(.bool(true)) }
                    }
                case .async where scripted != nil || missing:
                    libraries.implementAsync(name) { [weak self] arguments, call in
                        guard let self else { return }
                        let response = self.response(name, arguments, scripted)
                        self.schedule(self.delay(response?.delay, name) ?? 0) {
                            if let failure = response?.failure { call.fail(failure) } else { call.reply(response?.value ?? .null) }
                        }
                    }
                default:
                    break
                }
            }
        }
        return libraries
    }

    struct Response {
        var value: Value?
        var failure: Value?
        var delay: Value?
        var replies: [[String: Value]] = []
        var publications: [[String: Value]] = []
    }

    private func record(_ name: String, _ arguments: [Value]) {
        if recordCalls { calls.append(Call(name: name, arguments: arguments)) }
    }

    private func response(_ name: String, _ arguments: [Value], _ script: Value?) -> Response? {
        record(name, arguments)
        guard var value = script else { return nil }
        if case let .record(record) = value, let sequence = record["sequence"] {
            let index = cursors[name, default: 0]
            guard let replies = sequence.asList, index < replies.count else {
                errors.append("\(name): mock responses exhausted at call \(index + 1)")
                return nil
            }
            value = replies[index]
            cursors[name] = index + 1
        }
        return Self.parse(value)
    }

    static func parse(_ value: Value) -> Response {
        guard case let .record(fields) = value else { return Response(value: value) }
        let failure = fields["error"]
        let result = fields["value"]
        let reply = fields["reply"]
        let replyList = fields["replies"]
        let publish = fields["publish"]
        guard result != nil || reply != nil || replyList != nil || publish != nil else {
            return Response(value: value, failure: failure, delay: failure == nil ? nil : fields["delayMs"])
        }
        var replies = replyList?.asList?.compactMap(\.fixtureFields) ?? []
        if let reply = reply?.fixtureFields { replies.insert(reply, at: 0) }
        return Response(value: result, failure: failure, delay: fields["delayMs"], replies: replies, publications: publish?.asList?.compactMap(\.fixtureFields) ?? [])
    }

    private func delay(_ value: Value?, _ name: String) -> Double? {
        let delay = value.map { $0.asDouble ?? .nan } ?? 0
        guard (0...3_600_000).contains(delay) else {
            errors.append("\(name): delayMs is out of range")
            return nil
        }
        return delay
    }

    private func schedule(_ delay: Double, _ work: @escaping () -> Void) {
        if automatic {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay / 1000, execute: work)
        } else {
            enqueue(delay, run: work)
        }
    }

    func scheduleTimer(_ kind: LoomTimerKind, seconds: Double, fire: @escaping () -> Void) -> (() -> Void)? {
        guard !automatic else { return nil }
        let handle = TimerHandle()
        armTimer(handle, interval: seconds * 1000, repeats: kind == .every, fire: fire)
        return { [weak self] in
            handle.cancelled = true
            if let self, let index = self.pending.firstIndex(where: { $0.timer === handle }) {
                _ = self.removeDelivery(at: index)
            }
        }
    }

    private func armTimer(_ handle: TimerHandle, interval: Double, repeats: Bool, fire: @escaping () -> Void) {
        let run: () -> Void = { [weak self] in
            guard !handle.cancelled else { return }
            if repeats { self?.armTimer(handle, interval: interval, repeats: true, fire: fire) }
            fire()
        }
        if automatic {
            DispatchQueue.main.asyncAfter(deadline: .now() + interval / 1000, execute: run)
        } else {
            enqueue(interval, timer: handle, run: run)
        }
    }

    private func enqueue(_ delay: Double, timer: TimerHandle? = nil, run: @escaping () -> Void) {
        pending.append(Delivery(due: time + delay, order: nextOrder, run: run, timer: timer))
        nextOrder += 1
        siftUp(from: pending.count - 1)
    }

    private func siftUp(from index: Int) {
        var index = index
        while index > 0 {
            let parent = (index - 1) / 2
            guard pending[index].precedes(pending[parent]) else { return }
            pending.swapAt(index, parent)
            index = parent
        }
    }

    private func removeDelivery(at index: Int) -> Delivery {
        pending.swapAt(index, pending.count - 1)
        let removed = pending.removeLast()
        guard index < pending.count else { return removed }
        if index > 0, pending[index].precedes(pending[(index - 1) / 2]) {
            siftUp(from: index)
            return removed
        }
        var parent = index
        while parent < pending.count / 2 {
            let left = parent * 2 + 1
            let right = left + 1
            let child = right < pending.count && pending[right].precedes(pending[left]) ? right : left
            guard pending[child].precedes(pending[parent]) else { break }
            pending.swapAt(parent, child)
            parent = child
        }
        return removed
    }

    func advance(_ milliseconds: Double, settle: () -> Void) throws {
        guard (0...3_600_000).contains(milliseconds) else { throw LoomToolError("advance requires milliseconds between 0 and 3600000") }
        let end = time + milliseconds
        var remaining = 10_000
        while let next = pending.first, next.due <= end {
            guard remaining > 0 else { throw LoomToolError("mock delivery limit exceeded: more than 10000 replies and timer firings in one advance; advance in smaller steps or slow the every(…) timer") }
            remaining -= 1
            let delivery = removeDelivery(at: 0)
            time = delivery.due
            delivery.run()
            settle()
        }
        time = end
    }
}
