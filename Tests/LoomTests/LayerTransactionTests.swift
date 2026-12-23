import LoomCoreAnimation
import XCTest

private enum Recorder: LoomTransactionHost {
    static var log: [String] = []
    static func begin() { log.append("begin") }
    static func commit() { log.append("commit") }
    static func flush() { log.append("flush") }
    static func disableActions() -> Bool { log.last == "actions off" }
    static func setDisableActions(_ flag: Bool) { log.append(flag ? "actions off" : "actions on") }
    static func setValue(_ value: Any?, forKey key: String) { log.append("\(key) \(value ?? "nil")") }
    static func setCompletionBlock(_ block: (() -> Void)?) { log.append("completion"); block?() }
}

final class LayerTransactionTests: XCTestCase {
    private typealias Transaction = LoomLayerTransactions<Recorder>

    override func setUp() { Recorder.log = [] }

    func testActionsAreTurnedOffInsideTheTransactionThatAskedForIt() {
        Transaction.begin()
        Transaction.still { Recorder.log.append("change") }
        Transaction.commit()
        XCTAssertEqual(Recorder.log, ["begin", "begin", "actions off", "change", "commit", "commit"])
    }

    func testAnInstantChangeJoinsTheFrameWithoutActionsOrDuration() {
        Transaction.instantly { Recorder.log.append("change") }
        XCTAssertEqual(Recorder.log, ["loom.frame true", "begin", "actions off", "animationDuration 0", "change", "commit"])
    }

    func testEveryCallReachesTheHost() {
        Transaction.disableActions()
        XCTAssertTrue(Transaction.actionsDisabled)
        Transaction.actionsDisabled = false
        XCTAssertFalse(Transaction.actionsDisabled)
        Transaction.joinRunLoopCommit()
        Transaction.onCompletion { Recorder.log.append("done") }
        Transaction.flush()
        XCTAssertEqual(Recorder.log, ["actions off", "actions on", "loom.frame true", "completion", "done", "flush"])
    }

    func testWithoutAnimationsACompletionRunsAfterTheChanges() {
        typealias Transaction = LoomLayerTransactions<LoomImmediateTransaction>
        var log: [String] = []
        let done = expectation(description: "completion")
        Transaction.begin()
        XCTAssertTrue(Transaction.actionsDisabled)
        Transaction.onCompletion { log.append("done"); done.fulfill() }
        Transaction.still { log.append("change") }
        Transaction.commit()
        XCTAssertEqual(log, ["change"])
        wait(for: [done], timeout: 5)
        XCTAssertEqual(log, ["change", "done"])
    }
}
