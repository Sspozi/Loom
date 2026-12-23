import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ChatSelectionRenderTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        LoomCaches.purge()
        super.tearDown()
    }

    private static let source = """
    state messages = []
    state selecting = false
    state picked = []
    ScrollView {
        List(spacing: 0) {
            for m in messages key m.id {
                let on = contains(picked, m.id)
                HStack(spacing: 0) {
                    ZStack {
                        Circle().fill(on ? .accent : .clear).border(on ? .accent : .white, 1.5).frame(width: 22, height: 22)
                        if on { Image("checkmark").frame(width: 10, height: 10) }
                    }.frame(width: selecting ? 44 : 0, height: 22).opacity(selecting ? 1 : 0).clip()
                    HStack(spacing: 8, alignment: .bottom) {
                        if m.out { Spacer() } else { Spacer().frame(width: 34, height: 1) }
                        VStack(spacing: 5, alignment: .leading) {
                            if !m.out { Text(m.sender).font(size: 13, weight: "semibold").lineLimit(1).id("sender-\\(m.id)") }
                            if m.kind == "voice" {
                                Path("M0 0h2v20h-2z").fill("accent@0.4").frame(width: 180, height: 20)
                            } else if m.kind == "file" {
                                RadialProgress("fetching", progress: m.progress).frame(width: 34, height: 34)
                            } else if m.kind == "sticker" {
                                Media("sticker:1").frame(width: 80, height: 80)
                            }
                            if m.text != "" { Text(m.text).font(size: 14).id("body-\\(m.id)") }
                            HStack(spacing: 6) {
                                if count(m.reactions) > 0 {
                                    Text(m.reactions[0].emoji).font(size: 14).keyframes(scale: [1, 1.2, 1], duration: 0.45, restart: m.reactions[0].count)
                                }
                                Spacer()
                                Text(m.time).font(size: 11).id("time-\\(m.id)")
                            }
                        }.padding(h: 12, v: 8).frame(maxWidth: 400)
                            .background(m.out ? .accent : .card)
                            .cornerRadius(18)
                            .shadow(color: .black, radius: 3, y: 1, opacity: 0.08)
                        if !m.out { Spacer() }
                    }.padding(h: 12, top: 8, bottom: 2).fillWidth()
                        .background(on ? "accent@0.16" : "clear")
                        .grow()
                }.fillWidth()
            }
        }
    }.grow()
    """

    private static func messages() -> [Value] {
        (1...8).map { i in
            let kind = i % 4 == 0 ? "voice" : i % 4 == 1 ? "file" : i % 4 == 2 ? "sticker" : "text"
            let reactions: [Value] = i % 2 == 0 ? [.record(["emoji": .string("🔥"), "count": .int(3)])] : []
            return .record([
                "id": .int(i),
                "out": .bool(i % 2 == 0),
                "kind": .string(kind),
                "sender": .string("Ada"),
                "text": .string(kind == "sticker" ? "" : "A longer message body that still fits in the bubble"),
                "time": .string("12:0\(i % 10)"),
                "peaks": .list((0..<8).map { _ in .double(0.4) }),
                "progress": .double(0.5),
                "reactions": .list(reactions)
            ])
        }
    }

    @MainActor private func host(selecting: Bool = false, picked: [Value] = [], theme: LoomTheme = .light) throws -> LoomView {
        let document = try LoomCompiler.compile(ChatSelectionRenderTests.source, trust: .app)
        let view = LoomView(document: document, theme: theme, initialState: [
            "messages": .list(ChatSelectionRenderTests.messages()),
            "selecting": .bool(selecting),
            "picked": .list(picked)
        ], frame: CGRect(x: 0, y: 0, width: 960, height: 720), trust: .app, rendersInitially: false)
        view.textSystem.sharedBoxes = nil
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    @MainActor private func pixels(_ view: LoomView) throws -> Data {
        let scale: CGFloat = 2
        let size = view.bounds.size
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -scale)
        view.renderer.root.render(in: context)
        let image = try XCTUnwrap(context.makeImage())
        return try XCTUnwrap(image.dataProvider?.data as Data?)
    }

    @MainActor private func textBoxes(_ view: LoomView) -> [String] {
        var out: [String] = []
        func visit(_ e: Element) {
            if e.kind == .text, let layer = e.renderObject as? TextLayer {
                out.append("\(e.style.id) \(layer.box?.string ?? "") \(layer.bounds.size)")
            }
            for c in e.children { visit(c) }
        }
        visit(view.runtime.root)
        return out.sorted()
    }

    @MainActor func testSelectingSlidesRowsWithoutRepaintingBubbleText() throws {
        for theme in [LoomTheme.light, LoomTheme.dark] {
            let view = try host(theme: theme)
            let beforeBoxes = textBoxes(view)
            let before = view.renderCounters
            view.runtime.set("selecting", .bool(true))
            view.updateNow()
            let deltaPainted = view.renderCounters.painted - before.painted
            let deltaSkipped = view.renderCounters.skippedRevisits - before.skippedRevisits
            XCTAssertGreaterThan(deltaSkipped, 0)
            XCTAssertLessThan(deltaPainted, 40)
            XCTAssertEqual(textBoxes(view), beforeBoxes)
            let fresh = try host(selecting: true, theme: theme)
            XCTAssertEqual(try pixels(view), try pixels(fresh))
        }
    }

    @MainActor func testPickingARowPaintsChromeWithoutReshapingBubbleText() throws {
        let view = try host(selecting: true)
        let beforeBoxes = textBoxes(view)
        let before = view.renderCounters
        let beforeRepaints = view.renderer.textRepaints
        view.runtime.set("picked", .list([.int(8)]))
        view.updateNow()
        XCTAssertEqual(textBoxes(view), beforeBoxes)
        XCTAssertEqual(view.renderer.textRepaints, beforeRepaints)
        XCTAssertLessThan(view.renderCounters.painted - before.painted, 12)
        let fresh = try host(selecting: true, picked: [.int(8)])
        XCTAssertEqual(try pixels(view), try pixels(fresh))
        view.theme = .dark
        view.updateNow()
        let dark = try host(selecting: true, picked: [.int(8)], theme: .dark)
        XCTAssertEqual(try pixels(view), try pixels(dark))
    }
}
