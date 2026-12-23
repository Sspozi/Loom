import AppKit
import CoreText
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class LazyRowResourceTests: XCTestCase {
    private struct Version: Hashable {
        let key: String
        let revision: Int
    }

    private struct Payload {
        let version: Version
        let id: String
        let generation: UInt64
        let line: CTLine

        var spans: Value {
            .list([.record(["host": .string(id), "gen": .int(Int(generation)), "text": .string("Fallback")])])
        }
    }

    private final class ViewPublisher: @unchecked Sendable {
        var view: LoomView?

        init(_ view: LoomView) {
            self.view = view
        }

        func publishAndRelease() {
            view?.publish("show", .bool(false))
            view = nil
        }
    }

    private final class Probe {
        let registry = LoomHostText()
        var current: [LoomLazyRowLifetime: Payload] = [:]
        var lookup: [Version: Payload] = [:]
        var realized: [LoomLazyRowLifetime] = []
        var retired: [LoomLazyRowLifetime] = []
        var heightForKey: (String) -> Int = { _ in 40 }
        var metadataReads = 0
        var misses: Set<Version> = []
        var subscriptions = 0
        var onPrepare: ((LoomLazyRowLifetime) -> Void)?
        var onRetire: ((LoomLazyRowLifetime, Payload) -> Void)?
        var onSubscribe: (() -> Void)?
        private var nextID = 0

        func context() -> LoomUIContext {
            let library = LoomLibrary(name: "lease", summary: "Realized row test resources.", functions: [
                LoomFunction("spans", ["key", "revision"], access: .app, summary: "Reads the current payload."),
                LoomFunction("visible", ["key", "revision"], access: .app, summary: "Reads from speculative metadata."),
                LoomFunction("feed", kind: .source, access: .app, summary: "Tracks source activation."),
            ])
            let libraries = LoomLibraries([library])
            libraries.implement("lease.spans") { [weak self] args in
                self?.read(args)?.spans ?? .list([.record(["text": .string("Fallback")])])
            }
            libraries.implement("lease.visible") { [weak self] args in
                self?.metadataReads += 1
                _ = self?.read(args)
                return .bool(true)
            }
            libraries.implementSource("lease.feed") { [weak self] _, _, push in
                self?.subscriptions += 1
                self?.onSubscribe?()
                push(.int(1))
                return {}
            }
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libraries
            return context
        }

        private func read(_ args: [Value]) -> Payload? {
            guard let key = args[0].asString, let revision = args[1].asInt else { return nil }
            let version = Version(key: key, revision: revision)
            let payload = lookup[version]
            if payload == nil { misses.insert(version) }
            return payload
        }

        func bind(_ view: LoomView, list: Element) -> Bool {
            view.bindLazyRowResources(to: list, prepare: { [self] lifetime, item in
                XCTAssertTrue(Thread.isMainThread)
                guard case let .record(raw) = item, let revision = raw["rev"]?.asInt else {
                    return XCTFail("Expected the original compact row record")
                }
                XCTAssertEqual(raw.count, 3)
                XCTAssertEqual(raw["k"], lifetime.key)
                XCTAssertEqual(raw["h"], .int(heightForKey(lifetime.key.text)))
                realized.append(lifetime)
                _ = stage(lifetime, revision: revision)
                onPrepare?(lifetime)
            }, retire: { [self] lifetime in
                XCTAssertTrue(Thread.isMainThread)
                guard let payload = current.removeValue(forKey: lifetime) else { return XCTFail("Lifetime ended twice") }
                onRetire?(lifetime, payload)
                release(payload)
                retired.append(lifetime)
            })
        }

        func stage(_ lifetime: LoomLazyRowLifetime, revision: Int) -> Payload? {
            let version = Version(key: lifetime.key.text, revision: revision)
            nextID += 1
            let id = "rows/\(nextID)"
            let string = NSAttributedString(string: "Hosted \(version.key) revision \(revision)", attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black,
            ])
            let line = CTLineCreateWithAttributedString(string)
            guard let layout = LoomHostTextLayout(lines: [line], origins: [CGPoint(x: 0, y: 13)],
                                                  size: CGSize(width: 156, height: 17), lineHeight: 17, string: string,
                                                  paletteIdentity: LoomTheme.light.identity, supported: true),
                  let generation = registry.admit([(id: id, layout: layout)])?.first else {
                XCTFail("The scoped registry must admit every realized test payload")
                return nil
            }
            let payload = Payload(version: version, id: id, generation: generation, line: line)
            lookup[version] = payload
            current[lifetime] = payload
            return payload
        }

        func release(_ payload: Payload) {
            if lookup[payload.version]?.id == payload.id { lookup[payload.version] = nil }
            registry.unregister(payload.id)
        }

        func lifetime(_ key: String) -> LoomLazyRowLifetime? {
            realized.last { $0.key == .string(key) }
        }
    }

    private func source(extra: String = "", child: String = "", withSource: Bool = false) -> String {
        """
        import lease
        state rows = []
        state show = true
        \(withSource ? "state feed = 0 from lease.feed()" : "")
        ScrollView {
            List(spacing: 0) {
                if show {
                    for row in rows key row.k {
                        if lease.visible(row.k, row.rev) != false {
                            let spans = lease.spans(row.k, row.rev)
                            Text(spans: spans).frame(height: row.h).fillWidth().id("m" + row.k)
                            \(child)
                        }
                    }
                }
                \(extra)
            }
        }.fillHeight()
        """
    }

    private func makeView(_ probe: Probe, source: String? = nil, trust: LoomTrust = .app) throws -> LoomView {
        let context = probe.context()
        let document = try LoomCompiler.compile(source ?? self.source(), libraries: context.libraries, trust: .app)
        let view = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 240, height: 80),
                            trust: trust, startsSources: false, rendersInitially: false, hostTextRegistry: probe.registry)
        view.renderer.flattenRows = false
        view.renderMargins = (create: 0, keep: 0)
        installHeightHint(view.runtime)
        return view
    }

    private func installHeightHint(_ runtime: LoomRuntime) {
        runtime.rowHeightHint = { _, item in
            guard case let .record(raw) = item, let height = raw["h"]?.asInt else { return nil }
            return CGFloat(height)
        }
    }

    private func rows(_ count: Int, height: (Int) -> Int = { _ in 40 }) -> Value {
        .list((0..<count).map { .record(["k": .string("r\($0)"), "h": .int(height($0)), "rev": .int(1)]) })
    }

    private func assertDrawn(_ view: LoomView, payload: Payload, file: StaticString = #filePath, line: UInt = #line) {
        let element = view.element(id: "m" + payload.version.key)
        let layer = element?.renderObject as? TextLayer
        XCTAssertTrue(layer?.box?.lines.first === payload.line, file: file, line: line)
        XCTAssertEqual(layer?.box?.key.host?.generation, payload.generation, file: file, line: line)
        XCTAssertEqual(element?.frame.height, 40, file: file, line: line)
    }

    private func drainUntil(_ predicate: () -> Bool) {
        let deadline = Date().addingTimeInterval(1)
        while !predicate(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(predicate())
    }

    func testFirstFrameAndMassivePublicRevealUseOnlyRealizedLeases() throws {
        let probe = Probe()
        let view = try makeView(probe)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertTrue(probe.bind(view, list: list))
        view.hostedViewsFollowScroll = true
        let hint = view.runtime.rowHeightHint
        var hintedUnseen = false
        view.runtime.rowHeightHint = { element, item in
            if case let .record(raw) = item, raw["k"] == .string("r4500") {
                XCTAssertNil(probe.lifetime("r4500"))
                hintedUnseen = true
            }
            return hint?(element, item)
        }
        view.runtime.set("rows", rows(5000))
        XCTAssertTrue(probe.realized.isEmpty)
        var firstFrame = false
        view.onUpdate = { [weak view] _ in
            guard let view, !firstFrame, let lifetime = probe.lifetime("r0"), let payload = probe.current[lifetime] else { return }
            self.assertDrawn(view, payload: payload)
            firstFrame = true
        }
        view.updateNow()
        view.runtime.rowHeightHint = hint
        XCTAssertTrue(hintedUnseen)
        XCTAssertTrue(firstFrame)
        let first = try XCTUnwrap(probe.lifetime("r0"))
        let firstPayload = try XCTUnwrap(probe.current[first])
        let scroll = try XCTUnwrap(view.firstScroll())
        let admissions = probe.realized
        let reads = probe.metadataReads
        XCTAssertFalse(view.reveal(id: "missing", animated: false, flash: false))
        XCTAssertGreaterThan(probe.metadataReads, reads + 4000)
        XCTAssertTrue(probe.misses.contains(Version(key: "r4500", revision: 1)))
        XCTAssertEqual(probe.realized, admissions)
        XCTAssertNil(list.lazyRows?[4500])
        XCTAssertNil(probe.lifetime("r4500"))
        XCTAssertNotNil(probe.registry.layout(firstPayload.id))

        XCTAssertTrue(view.reveal(id: "mr4500", animated: false, flash: false))
        let revealed = try XCTUnwrap(probe.lifetime("r4500"))
        let payload = try XCTUnwrap(probe.current[revealed])
        assertDrawn(view, payload: payload)
        XCTAssertGreaterThan(scroll.scrollOffset.y, 100_000)
        XCTAssertLessThan(probe.realized.count, 30)
        let old = try XCTUnwrap(view.element(id: "mr0"))
        probe.onRetire = { [weak old] lifetime, _ in
            if lifetime == first { XCTAssertNil(old?.renderObject) }
        }
        drainUntil { probe.retired.contains(first) }
        XCTAssertNil(probe.registry.layout(firstPayload.id))
        assertDrawn(view, payload: payload)
    }

    func testMovesCoalescedReinsertAndBackedRefreshPreservePhysicalLifetime() throws {
        let probe = Probe()
        let view = try makeView(probe)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertTrue(probe.bind(view, list: list))
        view.runtime.set("rows", rows(12))
        view.updateNow()
        let lifetime = try XCTUnwrap(probe.lifetime("r0"))
        let payload = try XCTUnwrap(probe.current[lifetime])
        let row = try XCTUnwrap(list.lazyRows?[0])
        let rowItem = try XCTUnwrap(row.locals.first)
        XCTAssertTrue(view.runtime.applyListOps("rows", [.move(key: .string("r0"), to: 1, from: 0)]))
        view.updateNow()
        XCTAssertTrue(list.lazyRows?[1] === row)
        XCTAssertTrue(view.runtime.applyListOps("rows", [.remove(key: .string("r0"), at: 1), .insert(at: 0, record: rowItem)]))
        view.updateNow()
        XCTAssertTrue(list.lazyRows?[0] === row)
        XCTAssertTrue(probe.lifetime("r0") === lifetime)
        XCTAssertFalse(probe.retired.contains(lifetime))

        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let detaches = view.layerDetaches
        view.renderer.scale = window.backingScaleFactor == 1 ? 2 : 1
        view.viewDidChangeBackingProperties()
        XCTAssertEqual(view.layerDetaches, detaches)
        view.update(context: probe.context())
        XCTAssertTrue(list.lazyRows?[0] === row)
        XCTAssertTrue(probe.lifetime("r0") === lifetime)
        XCTAssertFalse(probe.retired.contains(lifetime))
        assertDrawn(view, payload: payload)
    }

    func testSameNodeKeyEditsReplaceOnlyTheAffectedBoundPhysicalRow() throws {
        let probe = Probe()
        let view = try makeView(probe)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertTrue(probe.bind(view, list: list))
        view.runtime.set("rows", rows(30))
        view.updateNow()
        let originalRow = try XCTUnwrap(list.lazyRows?[0])
        let stableRow = try XCTUnwrap(list.lazyRows?[1])
        let original = try XCTUnwrap(probe.lifetime("r0"))
        let stable = try XCTUnwrap(probe.lifetime("r1"))

        XCTAssertTrue(view.runtime.applyListOps("rows", [.patch(key: .string("r0"), fields: ["k": .string("patched")], at: 0)]))
        view.updateNow()
        XCTAssertFalse(list.lazyRows?[0] === originalRow)
        XCTAssertTrue(list.lazyRows?[1] === stableRow)
        XCTAssertEqual(probe.retired, [original])
        let patchedRow = try XCTUnwrap(list.lazyRows?[0])
        let patched = try XCTUnwrap(probe.lifetime("patched"))
        assertDrawn(view, payload: try XCTUnwrap(probe.current[patched]))

        let record: Value = .record(["k": .string("updated"), "h": .int(40), "rev": .int(1)])
        XCTAssertTrue(view.runtime.applyListOps("rows", [
            .move(key: .string("r1"), to: 0, from: 1),
            .update(key: .string("patched"), record: record, at: 1),
        ]))
        view.updateNow()
        XCTAssertFalse(list.lazyRows?[1] === patchedRow)
        XCTAssertTrue(list.lazyRows?[0] === stableRow)
        XCTAssertTrue(probe.lifetime("r1") === stable)
        XCTAssertEqual(probe.retired, [original, patched])
        let updated = try XCTUnwrap(probe.lifetime("updated"))
        assertDrawn(view, payload: try XCTUnwrap(probe.current[updated]))
    }

    func testPrepareCannotReenterRowRealizationOrReplaceTheRuntime() throws {
        let probe = Probe()
        let view = try makeView(probe)
        let runtime = view.runtime
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        let context = probe.context()
        let document = try LoomCompiler.compile("Text(\"replacement\")", libraries: context.libraries, trust: .app)
        XCTAssertTrue(probe.bind(view, list: list))
        probe.onPrepare = { [weak view] lifetime in
            guard lifetime.key == .string("r0"), let view else { return }
            XCTAssertNil(view.runtime.realize(list, row: 0))
            XCTAssertNil(view.runtime.realize(list, row: 1))
            XCTAssertFalse(view.runtime.applyListOps("rows", [.remove(key: lifetime.key, at: 0)]))
            XCTAssertTrue(view.runtime.flush().removed.isEmpty)
            view.runtime.set("show", .bool(false))
            view.updateNow()
            view.update(context: context, document: document)
            XCTAssertEqual(view.renderPasses, 0)
        }
        view.runtime.set("rows", rows(10))
        view.updateNow()
        probe.onPrepare = nil
        XCTAssertTrue(view.runtime === runtime)
        XCTAssertEqual(view.runtime.value(of: "show"), .bool(true))
        XCTAssertEqual(probe.realized.filter { $0.key == .string("r0") }.count, 1)
        XCTAssertTrue(probe.retired.isEmpty)
        assertDrawn(view, payload: try XCTUnwrap(probe.current[try XCTUnwrap(probe.lifetime("r0"))]))
    }

    func testSameTurnUnrealizeAndRealizeRetireOnlyTheOldLifetimeAfterPaint() throws {
        let probe = Probe()
        let view = try makeView(probe)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertTrue(probe.bind(view, list: list))
        view.runtime.set("rows", rows(12))
        view.updateNow()
        let first = try XCTUnwrap(probe.lifetime("r0"))
        let old = try XCTUnwrap(view.element(id: "mr0"))
        let oldPayload = try XCTUnwrap(probe.current[first])
        view.runtime.unrealize(list, row: 0)
        XCTAssertNotNil(old.renderObject)
        XCTAssertTrue(probe.retired.isEmpty)
        XCTAssertNotNil(view.runtime.realize(list, row: 0))
        let second = try XCTUnwrap(probe.lifetime("r0"))
        let payload = try XCTUnwrap(probe.current[second])
        XCTAssertNotEqual(first, second)
        XCTAssertNotEqual(payload.generation, oldPayload.generation)
        XCTAssertNotNil(probe.registry.layout(oldPayload.id))
        probe.onRetire = { [weak view, weak old] lifetime, _ in
            guard lifetime == first, let view else { return }
            XCTAssertTrue(view.element(id: "mr0") === old)
            self.assertDrawn(view, payload: payload)
        }
        view.updateNow()
        XCTAssertEqual(probe.retired, [first])
        XCTAssertNil(probe.registry.layout(oldPayload.id))
        assertDrawn(view, payload: payload)

        let replacement = Value.record(["k": .string("replacement"), "h": .int(40), "rev": .int(1)])
        let replaced = try XCTUnwrap(view.element(id: "mr0"))
        var sawReplacement = false
        probe.onRetire = { [weak view, weak replaced, weak probe] lifetime, _ in
            guard lifetime == second, let view, let probe,
                  let next = probe.lifetime("replacement"), let prepared = probe.current[next] else { return }
            XCTAssertNil(replaced?.renderObject)
            self.assertDrawn(view, payload: prepared)
            sawReplacement = true
        }
        XCTAssertTrue(view.runtime.applyListOps("rows", [.remove(key: second.key, at: 0), .insert(at: 0, record: replacement)]))
        view.updateNow()
        XCTAssertTrue(sawReplacement)
        XCTAssertEqual(probe.retired, [first, second])
    }

    func testStagedRevisionAndSameTurnDeleteKeepFrozenTextAndRejectBackgroundHostReads() throws {
        let probe = Probe()
        let view = try makeView(probe, source: """
        import lease
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for row in rows key row.k {
                    ZStack {
                        Text(spans: lease.spans(row.k, row.rev)).frame(height: row.h).fillWidth().id("m" + row.k)
                    }.frame(height: row.h).fillWidth().background(.accent)
                     .transition("|shrink/0.3").id("exit" + row.k)
                }
            }
        }.fillHeight()
        """)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertTrue(probe.bind(view, list: list))
        view.runtime.set("rows", rows(40))
        view.updateNow()
        let token = try XCTUnwrap(probe.lifetime("r0"))
        let first = try XCTUnwrap(probe.current[token])
        let element = try XCTUnwrap(view.element(id: "mr0"))
        let hostKey = TextSystem.key(text: "", like: element)
        let text = view.textSystem
        let ordinaryText = TextSystem(theme: .light, hostTextRegistry: probe.registry)
        ordinaryText.hostTextTrust = .app
        XCTAssertEqual(text.cachedBox(hostKey, width: .greatestFiniteMagnitude)?.key.host?.generation, first.generation)
        let shaped = expectation(description: "background layout and warm cache lookup")
        DispatchQueue.global().async {
            let generation = text.currentGeneration
            text.warm([(hostKey, [80])], generation: generation)
            XCTAssertNil(text.cachedBox(hostKey, width: .greatestFiniteMagnitude)?.key.host)
            XCTAssertNil(text.layout(hostKey, width: 80, generation: generation)?.key.host)
            XCTAssertEqual(ordinaryText.layout(hostKey, width: 80, generation: nil)?.key.host?.generation, first.generation)
            shaped.fulfill()
        }
        wait(for: [shaped], timeout: 2)

        let second = try XCTUnwrap(probe.stage(token, revision: 2))
        XCTAssertTrue(view.runtime.applyListOps("rows", [.patch(key: .string("r0"), fields: ["rev": .int(2)], at: 0)]))
        var sawRebind = false
        view.onUpdate = { [weak view] _ in
            guard let view else { return }
            self.assertDrawn(view, payload: second)
            XCTAssertNotNil(probe.registry.layout(first.id))
            sawRebind = true
        }
        view.updateNow()
        view.onUpdate = nil
        XCTAssertTrue(sawRebind)
        XCTAssertTrue(probe.lifetime("r0") === token)
        probe.release(first)
        XCTAssertNil(probe.registry.layout(first.id))
        let frozen = try XCTUnwrap(element.renderObject as? TextLayer)
        let box = try XCTUnwrap(frozen.box)
        let wrapper = try XCTUnwrap(view.element(id: "exitr0"))
        let retiringTop = try XCTUnwrap(wrapper.renderObject as? LoomLayer)
        let host = try XCTUnwrap(retiringTop.superlayer)
        XCTAssertTrue(frozen.superlayer === retiringTop)
        XCTAssertEqual(LoomTransition(wrapper.style.transition).exit, LoomTransition("|shrink/0.3").exit)

        let third = try XCTUnwrap(probe.stage(token, revision: 3))
        let oldLayout = try XCTUnwrap(probe.registry.layout(second.id))
        let previousKey = TextSystem.key(text: "", like: element)
        let mayRead = DispatchSemaphore(value: 0)
        let staleJob = expectation(description: "queued host layout after retirement")
        DispatchQueue.global().async {
            mayRead.wait()
            let generation = text.currentGeneration
            text.warm([(previousKey, [80])], generation: generation)
            XCTAssertNil(text.cachedBox(previousKey, width: .greatestFiniteMagnitude)?.key.host)
            staleJob.fulfill()
        }
        XCTAssertTrue(view.runtime.applyListOps("rows", [
            .patch(key: .string("r0"), fields: ["rev": .int(3)], at: 0), .remove(key: .string("r0"), at: 0),
        ]))
        probe.onRetire = { [weak wrapper, weak element, weak frozen, weak retiringTop, weak host, weak probe] lifetime, ending in
            guard lifetime == token else { return }
            XCTAssertEqual(ending.id, third.id)
            XCTAssertNil(wrapper?.renderObject)
            XCTAssertNil(element?.renderObject)
            XCTAssertTrue(retiringTop?.superlayer === host)
            XCTAssertTrue(frozen?.superlayer === retiringTop)
            XCTAssertEqual((retiringTop?.animation(forKey: "retire") as? CABasicAnimation)?.keyPath, "opacity")
            XCTAssertEqual((retiringTop?.animation(forKey: "retireScale") as? CABasicAnimation)?.keyPath, "transform.scale")
            XCTAssertNil(frozen?.animation(forKey: "retire"))
            XCTAssertTrue(frozen?.box === box)
            XCTAssertNotNil(probe?.registry.layout(second.id))
            XCTAssertNotNil(probe?.registry.layout(third.id))
        }
        view.updateNow()
        XCTAssertEqual(probe.retired.filter { $0 == token }, [token])
        XCTAssertNil(probe.registry.layout(third.id))
        probe.release(second)
        XCTAssertNil(probe.registry.layout(second.id))
        XCTAssertTrue(frozen.box?.lines.first === second.line)
        probe.registry.register(second.id, oldLayout)
        mayRead.signal()
        wait(for: [staleJob], timeout: 2)
        probe.registry.unregister(second.id)
    }

    func testBudgetedIdleRealizationProvidesTheLeaseForLaterPaint() throws {
        let probe = Probe()
        let view = try makeView(probe)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertTrue(probe.bind(view, list: list))
        view.lazyMargin = 3
        view.lazyRefill = 3
        view.prefetchBudget = 2
        var idleTokens: [LoomLazyRowLifetime] = []
        probe.onPrepare = { [weak view] lifetime in
            if (view?.metrics.idlePasses ?? 0) > 0 { idleTokens.append(lifetime) }
        }
        view.runtime.set("rows", rows(1000))
        view.updateNow()
        XCTAssertTrue(idleTokens.isEmpty)
        drainUntil { !idleTokens.isEmpty }
        let idle = try XCTUnwrap(idleTokens.first)
        let idlePayload = try XCTUnwrap(probe.current[idle])
        XCTAssertTrue(view.reveal(id: "m" + idle.key.text, animated: false, flash: false))
        assertDrawn(view, payload: idlePayload)
    }

    func testIdleEvictionThatSkipsProjectionStillEndsTheNeverDrawnLease() throws {
        let probe = Probe()
        let view = try makeView(probe)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertTrue(probe.bind(view, list: list))
        view.lazyMargin = 0
        view.lazyRefill = 0
        view.lazyKeep = 1
        view.runtime.set("rows", rows(1000))
        view.updateNow()
        let farRow = try XCTUnwrap(view.runtime.realize(list, row: 900))
        let far = try XCTUnwrap(probe.lifetime("r900"))
        let farPayload = try XCTUnwrap(probe.current[far])
        view.updateNow()
        XCTAssertFalse(farRow.rendered)
        XCTAssertNil(view.element(id: "mr900")?.renderObject)
        XCTAssertNotNil(probe.registry.layout(farPayload.id))
        var skipped = false
        let renders = view.metrics.idleRenders
        let passes = view.metrics.idlePasses
        probe.onRetire = { [weak view, weak farRow] lifetime, _ in
            guard lifetime == far, let view else { return }
            XCTAssertGreaterThan(view.metrics.idlePasses, passes)
            XCTAssertEqual(view.metrics.idleRenders, renders)
            XCTAssertNil(farRow?.renderObject)
            skipped = true
        }
        drainUntil { skipped }
        XCTAssertNil(probe.registry.layout(farPayload.id))
        XCTAssertEqual(probe.retired.filter { $0 == far }, [far])
    }

    func testBindingIsIsolatedToTheTrustedLazyInstanceAndEndsWithItsConditionalAncestor() throws {
        let probe = Probe()
        let child = """
        VStack {
            for child in ["inner"] key child {
                Text(child + row.k).id("child" + row.k)
            }
        }
        """
        let extra = """
        for ordinary in rows key ordinary.k {
            Text(ordinary.k).id("ordinary" + ordinary.k).frame(height: ordinary.h)
        }
        """
        let view = try makeView(probe, source: source(extra: extra, child: child))
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let other = try XCTUnwrap(view.runtime.lazyForEaches.last)
        XCTAssertFalse(list === other)
        XCTAssertTrue(probe.bind(view, list: list))
        XCTAssertFalse(probe.bind(view, list: list))
        view.runtime.set("rows", rows(1))
        view.updateNow()
        let ordinary = try XCTUnwrap(view.element(id: "ordinaryr0"))
        let childText = try XCTUnwrap(view.element(id: "childr0"))
        let eager = try XCTUnwrap(childText.parent?.parent)
        XCTAssertEqual(eager.kind, .forEach)
        XCTAssertFalse(eager.isLazy)
        XCTAssertFalse(probe.bind(view, list: eager))
        XCTAssertEqual(childText.style.text, "innerr0")
        XCTAssertEqual(ordinary.style.text, "r0")
        let hosted = try XCTUnwrap(view.element(id: "mr0"))
        let lifetime = try XCTUnwrap(probe.lifetime("r0"))
        assertDrawn(view, payload: try XCTUnwrap(probe.current[lifetime]))
        var detached = false
        probe.onRetire = { [weak hosted, weak ordinary] token, _ in
            guard token == lifetime else { return }
            XCTAssertNil(hosted?.renderObject)
            XCTAssertNotNil(ordinary?.renderObject)
            detached = true
        }
        view.runtime.set("show", .bool(false))
        view.updateNow()
        XCTAssertTrue(detached)
        XCTAssertEqual(probe.retired, [lifetime])
        XCTAssertFalse(probe.bind(view, list: list))
        XCTAssertFalse(view.runtime.lazyForEaches.contains { $0 === list })
        view.runtime.set("show", .bool(true))
        view.updateNow()
        XCTAssertEqual(probe.realized, [lifetime])
        XCTAssertNil((view.element(id: "mr0")?.renderObject as? TextLayer)?.box?.key.host)

        let untrusted = try makeView(probe, trust: .untrusted)
        let untrustedList = try XCTUnwrap(untrusted.runtime.lazyForEaches.first)
        XCTAssertFalse(probe.bind(untrusted, list: untrustedList))
        XCTAssertFalse(probe.bind(untrusted, list: other))
        untrusted.runtime.set("rows", rows(4))
        untrusted.updateNow()
        XCTAssertNotNil(untrusted.element(id: "mr0"))
        XCTAssertEqual(probe.realized, [lifetime])
    }

    func testDisabledLazyAdmissionAndForeignListBindingAreRejected() throws {
        let probe = Probe()
        let view = try makeView(probe)
        let other = try makeView(probe)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let foreign = try XCTUnwrap(other.runtime.lazyForEaches.first)
        XCTAssertFalse(probe.bind(view, list: foreign))
        XCTAssertTrue(probe.bind(view, list: list))
        view.runtime.lazyAllowed = false
        view.runtime.set("rows", rows(6))
        view.updateNow()
        XCTAssertNotNil(view.element(id: "mr0")?.renderObject)
        XCTAssertTrue(probe.realized.isEmpty)
        XCTAssertEqual(probe.registry.count, 0)
    }

    func testConsumedFlushKeepsScopedRemovalCustodyThroughReentrantRetirement() throws {
        let probe = Probe()
        let view = try makeView(probe)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertTrue(probe.bind(view, list: list))
        view.runtime.set("rows", rows(2))
        view.updateNow()
        let first = try XCTUnwrap(view.element(id: "mr0"))
        let second = try XCTUnwrap(view.element(id: "mr1"))
        let expected = Set(probe.realized)
        let token = try XCTUnwrap(probe.lifetime("r0"))
        let payload = try XCTUnwrap(probe.current[token])
        let rawKey = TextSystem.key(text: "", like: first)
        let text = view.textSystem
        let staleGeneration = text.currentGeneration
        let layout = try XCTUnwrap(probe.registry.layout(payload.id))

        view.runtime.set("show", .bool(false))
        let consumed = view.runtime.flush()
        XCTAssertFalse(consumed.removed.isEmpty)
        XCTAssertTrue(consumed.removed.contains { view.runtime.tracksLazyRowRemoval($0) })
        XCTAssertTrue(view.hasPendingUpdate)
        XCTAssertNotNil(first.renderObject)
        XCTAssertNotNil(second.renderObject)
        XCTAssertTrue(text.requiresMainThreadHostText)
        var starting: Set<LoomLazyRowLifetime> = []
        probe.onRetire = { [weak view] lifetime, _ in
            XCTAssertTrue(starting.insert(lifetime).inserted)
            XCTAssertNil(first.renderObject)
            XCTAssertNil(second.renderObject)
            XCTAssertTrue(text.requiresMainThreadHostText)
            if starting.count == 1 {
                view?.updateNow()
                XCTAssertEqual(starting.count, 1)
                XCTAssertTrue(text.requiresMainThreadHostText)
            }
        }
        view.updateNow()
        probe.onRetire = nil
        XCTAssertEqual(starting, expected)
        XCTAssertEqual(Set(probe.retired), expected)
        XCTAssertEqual(probe.retired.count, expected.count)
        XCTAssertFalse(view.runtime.hasPendingLazyRowRemovals)
        XCTAssertFalse(text.requiresMainThreadHostText)

        let freshGeneration = text.currentGeneration
        let newRegistration = probe.registry.register(payload.id, layout)
        defer { probe.registry.unregister(payload.id) }
        let shaped = expectation(description: "stale and fresh host shaping after the last retirement")
        DispatchQueue.global().async {
            text.warm([(rawKey, [])], generation: staleGeneration)
            XCTAssertNil(text.cachedBox(rawKey, width: .greatestFiniteMagnitude, generation: staleGeneration))
            XCTAssertNil(text.layout(rawKey, width: 80, generation: staleGeneration))
            XCTAssertEqual(text.layout(rawKey, width: 80, generation: freshGeneration)?.key.host?.generation, newRegistration)
            shaped.fulfill()
        }
        wait(for: [shaped], timeout: 2)
    }

    func testConsumedFlushDetachesTransparentChildOfLiveLeasedRow() throws {
        let probe = Probe()
        let child = """
        if showChild {
            let childSpans = lease.spans(row.k, row.rev)
            Text(spans: childSpans).frame(height: 18).fillWidth().id("leasedChild")
        }
        """
        let extra = """
        if showChild {
            Text("Ordinary").frame(height: 18).fillWidth().id("ordinary")
        }
        """
        let view = try makeView(probe, source: "state showChild = true\n" + source(extra: extra, child: child))
        let runtime = view.runtime
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        XCTAssertTrue(probe.bind(view, list: list))
        runtime.set("rows", rows(1))
        view.updateNow()
        let row = try XCTUnwrap(list.lazyRows?[0])
        let lifetime = try XCTUnwrap(probe.lifetime("r0"))
        let payload = try XCTUnwrap(probe.current[lifetime])
        let childText = try XCTUnwrap(view.element(id: "leasedChild"))
        let transparentRoot = try XCTUnwrap(childText.parent)
        let childLayer = try XCTUnwrap(childText.renderObject as? TextLayer)
        let ordinary = try XCTUnwrap(view.element(id: "ordinary"))
        let ordinaryLayer = try XCTUnwrap(ordinary.renderObject as? TextLayer)
        XCTAssertTrue(transparentRoot.kind.isTransparent)
        XCTAssertNil(transparentRoot.renderObject)
        XCTAssertTrue(childLayer.box?.lines.first === payload.line)
        XCTAssertNotNil(childLayer.superlayer)
        XCTAssertNotNil(ordinaryLayer.superlayer)

        runtime.set("showChild", .bool(false))
        let consumed = runtime.flush()
        XCTAssertTrue(consumed.removed.contains { $0 === transparentRoot })
        XCTAssertTrue(consumed.removed.contains { $0 === ordinary })
        XCTAssertTrue(runtime.tracksLazyRowRemoval(transparentRoot))
        XCTAssertFalse(runtime.tracksLazyRowRemoval(ordinary))
        XCTAssertNotNil(childLayer.superlayer)

        view.updateNow()
        XCTAssertNil(childText.renderObject)
        XCTAssertNil(childLayer.superlayer)
        XCTAssertTrue(ordinary.renderObject === ordinaryLayer)
        XCTAssertNotNil(ordinaryLayer.superlayer)
        XCTAssertFalse(runtime.hasPendingLazyRowRemovals)
        XCTAssertTrue(list.lazyRows?[0] === row)
        XCTAssertTrue(probe.lifetime("r0") === lifetime)
        XCTAssertTrue(probe.retired.isEmpty)
        XCTAssertNotNil(probe.registry.layout(payload.id))
        assertDrawn(view, payload: payload)
    }

    func testBindingRejectsAKeyThatCanChangeWithoutTheRawItem() throws {
        let probe = Probe()
        let dynamicKey = "state prefix = \"prefix\"\n" + source().replacingOccurrences(of: "key row.k", with: "key prefix + row.k")
        let view = try makeView(probe, source: dynamicKey)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertFalse(probe.bind(view, list: list))
        view.runtime.set("rows", rows(1))
        view.updateNow()
        XCTAssertEqual(list.lazyRows?[0]?.key, .string("prefixr0"))
        XCTAssertTrue(probe.realized.isEmpty)
        XCTAssertFalse(view.textSystem.requiresMainThreadHostText)
    }

    func testRetirementDefersReplacementUntilBothOldRowsEnd() throws {
        let probe = Probe()
        let view = try makeView(probe)
        let oldRuntime = view.runtime
        let list = try XCTUnwrap(oldRuntime.lazyForEaches.first)
        XCTAssertTrue(probe.bind(view, list: list))
        oldRuntime.set("rows", rows(2))
        view.updateNow()
        let oldTokens = Set(probe.realized)
        let oldIDs = probe.current.values.map { $0.id }
        XCTAssertEqual(oldTokens.count, 2)
        XCTAssertEqual(oldIDs.count, 2)

        let context = probe.context()
        let replacement = try LoomCompiler.compile("state replacement = true\n" + source(withSource: true),
                                                   libraries: context.libraries, trust: .app)
        var requested = false
        var binds = 0
        probe.onSubscribe = { [weak probe] in
            XCTAssertEqual(binds, 1)
            XCTAssertEqual(probe.map { Set($0.retired) }, oldTokens)
            for id in oldIDs { XCTAssertNil(probe?.registry.layout(id)) }
        }
        probe.onRetire = { [weak view, weak probe] _, _ in
            guard !requested, let view, let probe else { return }
            requested = true
            XCTAssertTrue(oldIDs.allSatisfy { probe.registry.layout($0) != nil })
            view.update(context: context, document: replacement, bindLazyRowResources: { [weak probe] replacementView in
                guard let probe else { return XCTFail("The resource host must still be alive") }
                binds += 1
                XCTAssertEqual(Set(probe.retired), oldTokens)
                for id in oldIDs { XCTAssertNil(probe.registry.layout(id)) }
                guard let newList = replacementView.runtime.lazyForEaches.first else { return XCTFail("Replacement lazy list missing") }
                XCTAssertTrue(probe.bind(replacementView, list: newList))
            })
            XCTAssertEqual(binds, 0)
            XCTAssertTrue(view.runtime === oldRuntime)
        }
        var updateCount = 0
        view.onUpdate = { [weak view] _ in
            updateCount += 1
            XCTAssertEqual(view?.runtime.document, replacement)
        }
        oldRuntime.set("rows", .list([]))
        view.updateNow()
        view.onUpdate = nil
        probe.onRetire = nil
        probe.onSubscribe = nil
        XCTAssertEqual(updateCount, 1)
        XCTAssertTrue(requested)
        XCTAssertEqual(binds, 1)
        XCTAssertEqual(probe.subscriptions, 1)
        XCTAssertEqual(Set(probe.retired), oldTokens)
        XCTAssertEqual(view.runtime.document, replacement)
    }

    func testScrollDoesNotNotifyObserversOfRuntimeReplacedDuringRetirement() throws {
        for consumeFlush in [false, true] {
            let probe = Probe()
            let view = try makeView(probe)
            let oldRuntime = view.runtime
            let list = try XCTUnwrap(oldRuntime.lazyForEaches.first)
            XCTAssertTrue(probe.bind(view, list: list))
            oldRuntime.set("rows", rows(1))
            view.updateNow()
            let scroll = try XCTUnwrap(view.firstScroll())
            var observed: [Element] = []
            let observer = view.addScrollObserver { observed.append($0) }
            defer { view.removeScrollObserver(observer) }
            view.applyScroll(scroll)
            XCTAssertEqual(observed.count, 1)
            XCTAssertTrue(observed.first === scroll)
            observed = []

            let context = probe.context()
            let replacement = try LoomCompiler.compile("Text(\"Replacement\")", libraries: context.libraries, trust: .app)
            probe.onRetire = { [weak view] _, _ in
                view?.update(context: context, document: replacement)
            }
            var updateCount = 0
            view.onUpdate = { _ in updateCount += 1 }
            oldRuntime.set("rows", .list([]))
            if consumeFlush { _ = oldRuntime.flush() }
            view.applyScroll(scroll)
            view.onUpdate = nil
            probe.onRetire = nil

            XCTAssertEqual(view.runtime.document, replacement)
            XCTAssertEqual(updateCount, 1)
            XCTAssertFalse(observed.contains { $0 === scroll })
        }
    }

    func testDocumentReplacementDetachesPendingRowsAndBindsBeforeActivatingSources() throws {
        let probe = Probe()
        let view = try makeView(probe, source: source(withSource: true))
        let retiredRuntime = view.runtime
        let list = try XCTUnwrap(retiredRuntime.lazyForEaches.first)
        XCTAssertTrue(probe.bind(view, list: list))
        view.startSources()
        probe.heightForKey = { (Int($0.dropFirst()) ?? 0).isMultiple(of: 2) ? 40 : 86 }
        view.runtime.set("rows", rows(600) { $0.isMultiple(of: 2) ? 40 : 86 })
        view.updateNow()
        let oldText = try XCTUnwrap(view.element(id: "mr0"))
        let oldLifetime = try XCTUnwrap(probe.lifetime("r0"))
        let oldTokens = Set(probe.realized)
        retiredRuntime.unrealize(list, row: 0)
        let pending = retiredRuntime.flush()
        XCTAssertFalse(pending.removed.isEmpty)
        XCTAssertNotNil(oldText.renderObject)
        XCTAssertTrue(probe.retired.isEmpty)
        probe.onRetire = { [weak oldText] lifetime, _ in
            if lifetime == oldLifetime { XCTAssertNil(oldText?.renderObject) }
        }
        let context = probe.context()
        let replacement = try LoomCompiler.compile("state replacement = true\n" + source(withSource: true),
                                                   libraries: context.libraries, trust: .app)
        var rebound = false
        probe.onSubscribe = {
            XCTAssertTrue(rebound)
            XCTAssertEqual(Set(probe.retired), oldTokens)
            XCTAssertEqual(probe.registry.count, 0)
        }
        view.update(context: context, document: replacement, bindLazyRowResources: { replacementView in
            XCTAssertTrue(replacementView === view)
            XCTAssertFalse(replacementView.runtime === retiredRuntime)
            XCTAssertEqual(replacementView.runtime.document, replacement)
            XCTAssertEqual(retiredRuntime.activeSubscriptions, 0)
            guard let replacementList = replacementView.runtime.lazyForEaches.first else { return XCTFail("Replacement lazy list missing") }
            XCTAssertEqual(replacementList.rowCount, 600)
            replacementView.replaceTheme(replacementView.theme)
            XCTAssertTrue(replacementList.children.isEmpty)
            XCTAssertEqual(replacementList.rowHeights[541], 0)
            self.installHeightHint(replacementView.runtime)
            XCTAssertTrue(probe.bind(replacementView, list: replacementList))
            XCTAssertEqual(replacementList.rowHeights[541], 86)
            XCTAssertTrue(replacementList.children.isEmpty)
            rebound = true
        })
        probe.onSubscribe = nil
        XCTAssertTrue(rebound)
        XCTAssertEqual(probe.subscriptions, 2)
        XCTAssertEqual(Set(probe.retired), oldTokens)
        let newLifetime = try XCTUnwrap(probe.lifetime("r0"))
        XCTAssertNotEqual(oldLifetime, newLifetime)
        assertDrawn(view, payload: try XCTUnwrap(probe.current[newLifetime]))
        let replacementList = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertNil(replacementList.lazyRows?[541])
        XCTAssertEqual(replacementList.rowOffsets[541], 34_060)
        XCTAssertEqual(replacementList.rowHeights[541], 86)
        XCTAssertTrue(view.textSystem.requiresMainThreadHostText)

        let admissions = probe.realized
        let unrelated = try LoomCompiler.compile("state unrelated = true\n" + source(), libraries: context.libraries, trust: .app)
        view.update(context: context, document: unrelated)
        XCTAssertEqual(probe.realized, admissions)
        XCTAssertFalse(view.textSystem.requiresMainThreadHostText)
        XCTAssertTrue(probe.current.isEmpty)
        XCTAssertEqual(probe.registry.count, 0)
        XCTAssertNotNil(view.element(id: "mr0")?.renderObject)
        XCTAssertNil((view.element(id: "mr0")?.renderObject as? TextLayer)?.box?.key.host)
    }

    func testOffMainPublisherLastReleaseDetachesAndRetiresOnMain() throws {
        let probe = Probe()
        weak var weakView: LoomView?
        let publisher = try autoreleasepool {
            let view = try makeView(probe)
            weakView = view
            let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
            XCTAssertTrue(probe.bind(view, list: list))
            view.runtime.set("rows", rows(2))
            view.updateNow()
            let departing = try XCTUnwrap(view.element(id: "mr0"))
            let survivor = try XCTUnwrap(view.element(id: "mr1"))
            view.runtime.unrealize(list, row: 0)
            _ = view.runtime.flush()
            XCTAssertNotNil(departing.renderObject)
            XCTAssertNotNil(survivor.renderObject)
            probe.onRetire = { _, _ in
                XCTAssertNil(departing.renderObject)
                XCTAssertNil(survivor.renderObject)
            }
            return ViewPublisher(view)
        }
        let expected = Set(probe.realized)
        let released = expectation(description: "publisher releases last view reference off main")
        DispatchQueue.global().async {
            autoreleasepool { publisher.publishAndRelease() }
            released.fulfill()
        }
        wait(for: [released], timeout: 2)
        XCTAssertNil(weakView)
        drainUntil { Set(probe.retired) == expected }
        XCTAssertEqual(probe.retired.count, expected.count)
        XCTAssertEqual(probe.registry.count, 0)
    }

    func testViewTeardownDetachesPendingAndLiveRowsWithoutKeepingTheOwner() throws {
        let probe = Probe()
        weak var weakView: LoomView?
        weak var weakRuntime: LoomRuntime?
        try autoreleasepool {
            let view = try makeView(probe)
            weakView = view
            weakRuntime = view.runtime
            let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
            XCTAssertTrue(probe.bind(view, list: list))
            view.runtime.set("rows", rows(200))
            view.updateNow()
            let departing = try XCTUnwrap(view.element(id: "mr0"))
            let live = try XCTUnwrap(view.element(id: "mr1"))
            weak let weakDeparting = departing
            weak let weakLive = live
            probe.onRetire = { _, _ in
                XCTAssertNil(weakDeparting?.renderObject)
                XCTAssertNil(weakLive?.renderObject)
            }
            view.runtime.unrealize(list, row: 0)
            XCTAssertNotNil(departing.renderObject)
            XCTAssertNotNil(live.renderObject)
        }
        drainUntil { weakView == nil && weakRuntime == nil }
        XCTAssertEqual(Set(probe.retired), Set(probe.realized))
        XCTAssertEqual(probe.retired.count, probe.realized.count)
        XCTAssertTrue(probe.current.isEmpty)
        XCTAssertEqual(probe.registry.count, 0)
    }
}
