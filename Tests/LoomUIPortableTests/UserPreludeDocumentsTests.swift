import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class UserPreludeDocumentsTests: XCTestCase {
    private typealias Prelude = LoomUserPrelude

    private var documents = Prelude.RetainedDocuments()

    override func setUp() {
        super.setUp()
        documents = Prelude.RetainedDocuments()
    }

    private func document() throws -> Document { try LoomCompiler.compile("Text(\"a\")") }

    private func memo(_ key: String = "1", cost: Int = 1) throws -> Prelude.Resolved {
        Prelude.Resolved(key: key, document: try document(), cost: cost)
    }

    private func entries(_ compiled: [String: Prelude.Compiled]) -> [String: Prelude.Entry] {
        compiled.mapValues { Prelude.Entry(servedKey: "", key: "1", compiled: $0) }
    }

    private func keep(_ ids: String..., cost: Int = 1, use: Prelude.Use = .open) throws {
        for id in ids { _ = documents.keep(try memo(cost: cost), id: id, use: use) }
    }

    private var kept: String { ["a", "b", "c", "d"].filter { documents[$0] != nil }.joined() }

    func testTheDocumentOpenedLongestAgoLeavesFirst() throws {
        documents.maxCount = 2
        try keep("a", "b")
        XCTAssertNotNil(documents.find("a", key: "1", use: .open))
        try keep("c")
        XCTAssertEqual(kept, "ac")
        XCTAssertNotNil(documents.find("a", key: "1", use: .prewarm(evicting: true)))
        try keep("d")
        XCTAssertEqual(kept, "cd", "a prewarm is not an open")
        XCTAssertEqual(documents.count, 2)
        XCTAssertEqual(documents.cost, 2)
    }

    func testAsManyLeaveAsTheBytesOfTheNewOneNeed() throws {
        documents.maxCost = 10
        try keep("a", "b", "c", cost: 3)
        try keep("d", cost: 7)
        XCTAssertEqual(kept, "cd")
        XCTAssertEqual(documents.cost, 10)
        try keep("a", cost: 11)
        XCTAssertEqual(kept, "cd", "a document over the limit is shown but not kept")
        try keep("c", cost: 3)
        XCTAssertEqual(documents.cost, 10, "the same copy is not counted twice")
        documents.maxCount = 0
        try keep("b")
        XCTAssertNil(documents["b"])
    }

    func testACopyWithAnotherKeyTakesThePlaceOfTheOldOne() throws {
        let first = try memo("1", cost: 4), again = try memo("1", cost: 4), second = try memo("2", cost: 6)
        XCTAssertTrue(documents.keep(first, id: "a", use: .open) === first)
        XCTAssertTrue(documents.keep(again, id: "a", use: .open) === first)
        XCTAssertNil(documents.find("a", key: "2", use: .open))
        XCTAssertTrue(documents.keep(second, id: "a", use: .open) === second)
        XCTAssertTrue(documents["a"] === second)
        XCTAssertEqual(documents.cost, 6)
        documents.maxCost = 5
        let third = try memo("3", cost: 7)
        XCTAssertTrue(documents.keep(third, id: "a", use: .open) === third)
        XCTAssertNil(documents["a"], "the old copy leaves even when the new one is not kept")
        XCTAssertEqual(documents.cost, 0)
    }

    func testAChildIsKeptOnlyWhereThereIsRoom() throws {
        documents.maxCount = 2
        documents.maxCost = 10
        try keep("a", cost: 6)
        try keep("b", cost: 5, use: .prewarm(evicting: false))
        XCTAssertEqual(kept, "a")
        try keep("b", cost: 4, use: .prewarm(evicting: false))
        XCTAssertEqual(kept, "ab")
        try keep("c", cost: 0, use: .prewarm(evicting: false))
        XCTAssertEqual(kept, "ab")
        try keep("c", cost: 5, use: .prewarm(evicting: true))
        XCTAssertEqual(kept, "bc")
    }

    func testOnlyNamedScreensThatCanBeDecodedAreStarted() throws {
        let token = try document().identityToken
        let entries = entries(["a": .file, "b": .memory(Data()), "c": .failure("no"), "d": .served, "e": .file, "f": .file, "g": .file, "h": .file])
        try keep("e")
        let named = ["home", "a", "x", "b", "c", "d", "e", "home.b", "f", "g", "h"]
        XCTAssertEqual(documents.startPrewarming(named, of: "home", document: token, entries: entries), ["a", "b", "f", "g"])
        XCTAssertEqual(documents.startPrewarming(named, of: "home", document: token, entries: entries), ["h"], "the first four are still running")
        documents.finishPrewarming("b")
        XCTAssertEqual(documents.startPrewarming(["a", "b", "h"], of: "b", document: token, entries: entries), [])
        XCTAssertEqual(documents.startPrewarming(["a", "b", "h"], of: "c", document: token, entries: entries), ["b"])
    }

    func testNothingIsStartedWithoutRoomForEveryChild() throws {
        let token = try document().identityToken, entries = entries(["b": .file, "c": .file])
        documents.maxCount = 2
        try keep("a")
        XCTAssertEqual(documents.startPrewarming(["b", "c"], of: "a", document: token, entries: entries), [])
        XCTAssertTrue(documents.isSettled("a", document: token))
        XCTAssertEqual(documents.startPrewarming(["b"], of: "a", document: token, entries: entries), ["b"])
    }

    func testAScanHoldsUntilADocumentLeavesOrAnEntryChanges() throws {
        let opened = try document(), token = opened.identityToken, other = try document().identityToken
        let entries = entries(["b": .file])
        func scan() -> [String] { documents.startPrewarming(["b"], of: "a", document: token, entries: entries) }
        XCTAssertFalse(documents.isSettled("a", document: token))
        XCTAssertEqual(scan(), ["b"])
        XCTAssertFalse(documents.isSettled("a", document: token), "a started child settles nothing")
        try keep("b", use: .prewarm(evicting: false))
        documents.finishPrewarming("b")
        XCTAssertEqual(scan(), [])
        XCTAssertTrue(documents.isSettled("a", document: token))
        XCTAssertFalse(documents.isSettled("a", document: other))
        XCTAssertFalse(documents.isSettled("b", document: token))
        documents.drop("c")
        XCTAssertTrue(documents.isSettled("a", document: token), "nothing left")
        documents.epoch += 1
        XCTAssertFalse(documents.isSettled("a", document: token))
        XCTAssertEqual(scan(), [])
        documents.drop("b")
        XCTAssertFalse(documents.isSettled("a", document: token))
        XCTAssertEqual(scan(), ["b"])
    }

    func testMemoryPressureEmptiesEverythingButTheRunningChildren() throws {
        let token = try document().identityToken, entries = entries(["b": .file])
        try keep("a", cost: 5)
        XCTAssertEqual(documents.startPrewarming(["b"], of: "a", document: token, entries: entries), ["b"])
        XCTAssertEqual(documents.startPrewarming(["b"], of: "a", document: token, entries: entries), [])
        documents.dropAll()
        XCTAssertEqual(documents.count, 0)
        XCTAssertEqual(documents.cost, 0)
        XCTAssertFalse(documents.isSettled("a", document: token))
        XCTAssertEqual(documents.startPrewarming(["b"], of: "a", document: token, entries: entries), [], "b is still running")
    }

    func testAVerdictHoldsForTheSameDocumentAndTheSameRules() throws {
        let bundled = try LoomCompiler.compile("state on = false\nText(\"a\")"), other = try document()
        let verdict = Prelude.Verdict(bundled: bundled.identityToken, trust: .app, states: 1, refusesSensitive: true, checksSkin: false, problem: nil)
        XCTAssertTrue(verdict.matches(bundled, trust: .app, refusesSensitive: true, checksSkin: false))
        XCTAssertFalse(verdict.matches(other, trust: .app, refusesSensitive: true, checksSkin: false))
        XCTAssertFalse(verdict.matches(bundled, trust: .user, refusesSensitive: true, checksSkin: false))
        XCTAssertFalse(verdict.matches(bundled, trust: .app, refusesSensitive: false, checksSkin: false))
        XCTAssertFalse(verdict.matches(bundled, trust: .app, refusesSensitive: true, checksSkin: true))
        let counted = Prelude.Verdict(bundled: bundled.identityToken, trust: .app, states: 2, refusesSensitive: true, checksSkin: false, problem: nil)
        XCTAssertFalse(counted.matches(bundled, trust: .app, refusesSensitive: true, checksSkin: false))
    }
}
