import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class ChatSelectionLayoutTests: XCTestCase {
    final class Measurer: TextMeasurer {
        var texts = 0
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            texts += 1
            let w = CGFloat(max(1, element.style.text.count) * 7)
            if maxWidth.isFinite, w > maxWidth, maxWidth > 0 {
                return CGSize(width: maxWidth, height: 16 * (w / maxWidth).rounded(.up))
            }
            return CGSize(width: w, height: 16)
        }
        func imageSize(_ element: Element) -> CGSize { CGSize(width: 20, height: 20) }
    }

    struct Node {
        var kind: NodeKind
        var text: String
        var frame: CGRect
    }

    func collect(_ e: Element, into out: inout [Node]) {
        out.append(Node(kind: e.kind, text: e.kind == .text ? e.style.text : "", frame: e.frame))
        for c in e.children { collect(c, into: &out) }
    }

    func scene() -> String {
        """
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
                        }.frame(width: selecting ? 44 : 0, height: 22).opacity(selecting ? 1 : 0).clip().animation(.snappy)
                        HStack(spacing: 8, alignment: .bottom) {
                            if m.out { Spacer() } else { Spacer().frame(width: 34, height: 1) }
                            VStack(spacing: 5, alignment: .leading) {
                                if !m.out { Text(m.sender).font(size: 13, weight: "semibold").lineLimit(1) }
                                if m.kind == "voice" {
                                    Path("M0 0h2v20h-2z").fill("accent@0.4").frame(width: 180, height: 20)
                                } else if m.kind == "file" {
                                    RadialProgress("fetching", progress: m.progress).frame(width: 34, height: 34)
                                } else if m.kind == "sticker" {
                                    Media("sticker:1").frame(width: 80, height: 80)
                                }
                                if m.text != "" { Text(m.text).font(size: 14) }
                                HStack(spacing: 6) {
                                    if count(m.reactions) > 0 {
                                        Text(m.reactions[0].emoji).font(size: 14).keyframes(scale: [1, 1.2, 1], duration: 0.45, restart: m.reactions[0].count)
                                    }
                                    Spacer()
                                    Text(m.time).font(size: 11)
                                }
                            }.padding(h: 12, v: 8).frame(maxWidth: 400)
                                .background(m.out ? .accent : .card)
                                .cornerRadius(18)
                                .shadow(color: .black, radius: 3, y: 1, opacity: 0.08)
                            if !m.out { Spacer() }
                        }.padding(h: 12, top: 8, bottom: 2).fillWidth()
                            .background(on ? "accent@0.16" : "clear")
                            .grow().animation(.snappy)
                    }.fillWidth()
                }
            }
        }.grow()
        """
    }

    func messages() -> [Value] {
        (1...10).map { i in
            let kind = i % 5 == 0 ? "voice" : i % 5 == 1 ? "file" : i % 5 == 2 ? "sticker" : "text"
            let reactions: [Value] = i % 3 == 0 ? [.record(["emoji": .string("🔥"), "count": .int(3)])] : []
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

    func session() throws -> (LoomLayoutSession, Measurer) {
        let document = try LoomCompiler.compile(scene(), trust: .app)
        let measurer = Measurer()
        let session = LoomLayoutSession(document: document, state: ["messages": .list(messages()), "selecting": .bool(false), "picked": .list([])], measurer: measurer, trust: .app, visibleRowsOnly: true)
        _ = session.layout(in: CGSize(width: 960, height: 1360))
        session.realizeAllRows(containing: [.text, .rect, .media, .radialProgress])
        _ = session.layout(in: CGSize(width: 960, height: 1360))
        return (session, measurer)
    }

    func testSelectingSlidesWrappersWithoutResizingBubbleText() throws {
        let (session, measurer) = try session()
        var before: [Node] = []
        collect(session.runtime.root, into: &before)
        let texts = measurer.texts
        session.runtime.set("selecting", .bool(true))
        _ = session.layout(in: CGSize(width: 960, height: 1360))
        var after: [Node] = []
        collect(session.runtime.root, into: &after)
        XCTAssertEqual(before.count, after.count)
        XCTAssertEqual(measurer.texts, texts)
        var wrappers = 0
        for i in before.indices {
            if before[i].kind == .text {
                XCTAssertEqual(before[i].frame, after[i].frame)
                XCTAssertEqual(before[i].text, after[i].text)
            }
            if before[i].kind == .rect || before[i].kind == .media || before[i].kind == .radialProgress {
                XCTAssertEqual(before[i].frame.size, after[i].frame.size)
            }
            if before[i].frame.size != after[i].frame.size { wrappers += 1 }
        }
        XCTAssertGreaterThan(wrappers, 0)
        let bubbles = zip(before, after).filter { $0.0.kind == .vstack && $0.0.frame.width == 400 }
        XCTAssertFalse(bubbles.isEmpty)
        for (old, new) in bubbles {
            XCTAssertEqual(old.frame.size, new.frame.size)
        }
    }

    func testPickingARowLeavesOtherBubbleTextFramesUnchanged() throws {
        let (session, measurer) = try session()
        session.runtime.set("selecting", .bool(true))
        _ = session.layout(in: CGSize(width: 960, height: 1360))
        var before: [Node] = []
        collect(session.runtime.root, into: &before)
        let texts = measurer.texts
        session.runtime.set("picked", .list([.int(10)]))
        _ = session.layout(in: CGSize(width: 960, height: 1360))
        var after: [Node] = []
        collect(session.runtime.root, into: &after)
        XCTAssertEqual(measurer.texts, texts)
        let beforeTexts = before.filter { $0.kind == .text }
        let afterTexts = after.filter { $0.kind == .text }
        XCTAssertEqual(beforeTexts.map(\.text), afterTexts.map(\.text))
        XCTAssertEqual(beforeTexts.map(\.frame), afterTexts.map(\.frame))
    }
}
