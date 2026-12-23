import Foundation
import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class AccessibilityHostStub: LoomAccessibilityHost {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: 20, height: 12) }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    let runtime: LoomRuntime
    var trust = LoomTrust.app
    var readsSensitive = false
    var natives: Set<String> = []
    var ownParts: Set<String> = []
    var textActions: Set<String> = []
    var secrets: [String: String] = [:]
    var shown: LoomShownControl?

    init(_ source: String) throws {
        let session = LoomLayoutSession(document: try LoomCompiler.compile("""
        state on = true
        state v = 0.5
        state pick = 1
        state name = "Ann"
        state chosen = ""
        \(source)
        """), measurer: Measurer(), trust: .app)
        runtime = session.runtime
        _ = session.layout(in: CGSize(width: 400, height: 400))
    }

    func element(_ id: String = "view", file: StaticString = #filePath, line: UInt = #line) throws -> Element {
        var match = runtime.root.style.id == id ? runtime.root : nil
        runtime.root.forEachDescendant { if $0.style.id == id { match = $0 } }
        return try XCTUnwrap(match, file: file, line: line)
    }

    func change(_ name: String, _ value: Value) {
        runtime.set(name, value)
        _ = runtime.flush()
    }

    func isInteractive(_ e: Element) -> Bool { e.isInteractive(nativeKinds: []) }
    func hasNativeView(_ e: Element) -> Bool { natives.contains(e.style.id) }
    func hasOwnParts(_ e: Element) -> Bool { ownParts.contains(e.style.id) }
    func offersTextActions(_ e: Element) -> Bool { textActions.contains(e.style.id) }
    func secretText(_ e: Element) -> String? { secrets[e.style.secretText] }
    func shownControl(_ e: Element) -> LoomShownControl? { shown }

    func styledText(_ e: Element) -> LoomAccessibilityText? {
        guard !e.style.markdown.isEmpty else { return nil }
        let markdown = LoomMarkdown.parse(e.style.text)
        return (markdown.string as NSString, markdown.links)
    }
}
