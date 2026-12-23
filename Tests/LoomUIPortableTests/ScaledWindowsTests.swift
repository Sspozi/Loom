import Foundation
@testable import LoomCore
import LoomGeometry
import XCTest

private final class Root: LoomScaledRoot {
    var frame: CGRect
    var bounds: CGRect
    var isHidden = false
    var childHosts: [LoomHost] = []
    let autoresizesSubviews = true
    var needsLayout = false
    var log: (String) -> Void = { _ in }
    var layout: () -> Void = {}

    init(_ size: CGSize) {
        frame = CGRect(origin: .zero, size: size)
        bounds = frame
    }

    func removeFromSuperview() {}
    func setBoundsSize(_ size: CGSize) {
        bounds.size = size
        log("bounds \(Int(size.width))")
    }
    func resizeSubviews(withOldSize oldSize: CGSize) { log("subviews from \(Int(oldSize.width))") }
    func layoutSubtreeIfNeeded() {
        guard needsLayout else { return }
        needsLayout = false
        log("layout")
        layout()
    }
}

private final class Window: LoomScaledWindow {
    var frame = CGRect(x: 0, y: 0, width: 800, height: 600)
    let windowNumber = 1
    var backingScaleFactor: CGFloat = 2
    let isKeyWindow = false
    let focusTarget: LoomFocusTarget? = nil
    var minSize = CGSize.zero
    let maxSize = CGSize(width: 5000, height: 5000)
    let root = Root(CGSize(width: 800, height: 600))
    var scaledRoot: LoomScaledRoot? { root }

    func convertPoint(toScreen point: CGPoint) -> CGPoint { point }
    func convertPoint(fromScreen point: CGPoint) -> CGPoint { point }
    func makeKeyAndOrderFront(_ sender: Any?) {}
}

private final class Document: LoomRescaledDocument {
    var frameWindow: LoomHostWindow?
    var isRescaling = false
    var isCommitted = true
    var renderPasses = 0
    var factor: CGFloat = 1
    var log: (String) -> Void = { _ in }

    init(_ window: Window) { frameWindow = window }

    func prepareScale(_ metrics: LoomInterfaceScale) -> Bool {
        defer { factor = metrics.factor }
        guard factor != metrics.factor else { return false }
        log("prepare \(Int(metrics.factor * 100))\(isRescaling ? " rescaling" : "")")
        return true
    }

    func renderAtNewScale() {
        renderPasses += 1
        log("draw")
    }

    func notifyThemeListeners() { log("listeners") }
}

final class ScaledWindowsTests: XCTestCase {
    private var log: [String] = []
    private var kept: [Document] = []
    private var announced: (LoomScaledWindows.Step, LoomScaledWindow) -> Void = { _, _ in }
    private lazy var windows = LoomScaledWindows(instantly: { [unowned self] changes in
        log.append("begin")
        changes()
        log.append("commit")
    }, announce: { [unowned self] step, window in
        log.append("\(step)")
        announced(step, window)
    })
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    private func shown(percent: Int = 100, documents: Int = 1) -> (window: Window, documents: [Document]) {
        let window = Window()
        windows.install(on: window, percent: percent) { [screen] _ in screen }
        let documents = (0..<documents).map { _ in Document(window) }
        for document in documents { windows.attach(document, to: window) {} }
        window.root.log = { [unowned self] in log.append($0) }
        for document in documents { document.log = { [unowned self] in log.append($0) } }
        kept = documents
        log = []
        return (window, documents)
    }

    func testANewScaleReachesTheWindowItsContentAndItsDocumentsInOrder() {
        let (window, documents) = shown()
        windows.setPercent(200)
        XCTAssertEqual(log, ["begin", "changed", "prepare 200 rescaling", "bounds 400", "subviews from 1200", "layout", "laidOut", "draw", "listeners", "commit"])
        XCTAssertEqual(windows.metrics(for: window), LoomInterfaceScale(percent: 200, backing: 2))
        XCTAssertFalse(documents[0].isRescaling)
    }

    func testTheSameScaleChangesNothing() {
        let (window, _) = shown(percent: 150)
        windows.setPercent(150)
        XCTAssertEqual(log, [])
        windows.refresh()
        windows.changedScreen(window)
        XCTAssertEqual(log, ["begin", "commit", "begin", "commit"])
    }

    func testAnotherBackingDrawsAgainWithoutALayout() {
        let (window, documents) = shown()
        documents[0].factor = 0
        window.backingScaleFactor = 1
        windows.changedScreen(window)
        XCTAssertEqual(log, ["begin", "changed", "prepare 100 rescaling", "draw", "listeners", "commit"])
    }

    func testADocumentThatDrewDuringTheLayoutIsNotDrawnTwice() {
        let (window, documents) = shown()
        window.root.layout = { documents[0].renderPasses += 1 }
        windows.setPercent(200)
        XCTAssertEqual(log.suffix(3), ["laidOut", "listeners", "commit"])
    }

    func testADocumentWaitsForItsFirstDrawing() {
        let (_, documents) = shown()
        documents[0].isCommitted = false
        windows.setPercent(200)
        XCTAssertEqual(log.suffix(3), ["laidOut", "listeners", "commit"])
    }

    func testAListenerThatResizesTheContentGetsASecondLayout() {
        let (window, _) = shown()
        announced = { step, _ in if step == .laidOut { window.root.frame.size.width = 1000 } }
        windows.setPercent(200)
        XCTAssertEqual(log.dropFirst(6).prefix(5), ["laidOut", "bounds 500", "subviews from 900", "layout", "draw"])
    }

    func testDocumentsThatLeftTheWindowKeepTheirScale() {
        let (_, documents) = shown(documents: 3)
        documents[0].frameWindow = nil
        announced = { step, _ in if step == .laidOut { documents[1].frameWindow = nil } }
        windows.setPercent(200)
        XCTAssertEqual(documents.map(\.factor), [1, 2, 2])
        XCTAssertEqual(documents.map(\.renderPasses), [0, 0, 1])
    }

    func testAScaleChangedByAListenerDoesNotStartInsideTheOther() {
        let (window, documents) = shown()
        announced = { [unowned self] step, _ in if step == .changed { windows.setPercent(150) } }
        windows.setPercent(200)
        XCTAssertEqual(log.filter { $0 == "changed" }.count, 1)
        XCTAssertEqual(windows.metrics(for: window).factor, 2)
        XCTAssertEqual(documents[0].factor, 2)
        XCTAssertEqual(windows.percent, 150)
    }

    func testAWindowIsScaledOnceTheAppKnowsItsScreen() {
        let main = Window(), panel = Window(), late = Window()
        windows.activated(main)
        windows.attach(Document(main), to: main) { XCTFail("no window is scaled before the first install") }
        windows.install(on: main, percent: 200) { [screen] in $0 === panel ? nil : screen }
        windows.activated(panel)
        windows.attach(Document(panel), to: panel) { XCTFail("the panel has no screen") }
        windows.activated(late)
        XCTAssertEqual([main, panel, late].map { windows.metrics(for: $0).factor }, [2, 1, 2])
    }

    func testANewDocumentKnowsItsControllerBeforeItTakesTheScale() {
        let window = Window(), document = Document(window)
        windows.install(on: window, percent: 200) { [screen] _ in screen }
        document.log = { [unowned self] in log.append($0) }
        log = []
        windows.attach(document, to: window) { log.append("adopt") }
        XCTAssertEqual(log, ["adopt", "prepare 200", "draw"])
    }

    func testAResizeMovesTheContentOnlyOfAScaledWindow() {
        let (window, _) = shown()
        window.root.frame.size.width = 1000
        windows.resized(window)
        windows.resized(Window())
        XCTAssertEqual(log, [])
        announced = { [unowned self] step, _ in if step == .laidOut { windows.resized(window) } }
        windows.setPercent(200)
        XCTAssertEqual(log.filter { $0 == "bounds 500" }.count, 1)
        window.root.frame.size.width = 1200
        log = []
        windows.resized(window)
        XCTAssertEqual(log, ["bounds 600", "subviews from 1100"])
        XCTAssertTrue(window.root.needsLayout)
    }

    func testTheMinimumOfAScaledWindowFitsItsScreen() {
        let (window, _) = shown()
        let other = Window(), size = CGSize(width: 700, height: 1000)
        window.frame.size.height = 2000
        for window in [window, other] { windows.setMinimum(size, for: window) }
        XCTAssertEqual(window.minSize, CGSize(width: 700, height: 900))
        XCTAssertEqual(other.minSize, size)
        window.frame.size.width = 650
        windows.refresh()
        XCTAssertEqual(window.minSize, CGSize(width: 650, height: 900))
    }

    func testAClosedWindowIsForgotten() {
        weak var closed: Window?
        func open() { closed = shown().window }
        open()
        kept = []
        XCTAssertNil(closed)
        announced = { _, _ in XCTFail("no window is left") }
        windows.setPercent(200)
        XCTAssertEqual(log, ["begin", "commit"])
    }
}
