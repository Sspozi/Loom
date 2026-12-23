import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class PropKeyFormatTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/format")

    private func version(_ data: Data) -> UInt16 { UInt16(data[4]) | UInt16(data[5]) << 8 }

    private func everyPropertyDocument() -> Document {
        let keys = PropKey.allCases
        var nodes: [Node] = [Node(kind: .vstack)]
        var start = 0
        while start < keys.count {
            let chunk = keys[start..<min(start + 60, keys.count)]
            nodes.append(Node(kind: .rect, props: chunk.map { Prop($0, .constant(.int(Int($0.rawValue)))) }))
            start += chunk.count
        }
        nodes[0].children = NodeChildren(Array(1..<Int32(nodes.count)))
        return Document(title: "every property", nodes: nodes)
    }

    private func decodeFailure(_ data: Data) -> String? {
        do {
            _ = try Document(data: data)
            return nil
        } catch let error as DecodeError {
            return error.message
        } catch {
            return "\(error)"
        }
    }

    func testADocumentWithEveryPropertyRoundTrips() throws {
        XCTAssertGreaterThan(PropKey.allCases.count, 256)
        let document = everyPropertyDocument()
        let data = document.encoded()
        XCTAssertEqual(version(data), 9)
        let decoded = try Document(data: data)
        XCTAssertEqual(decoded, document)
        XCTAssertEqual(Set(decoded.nodes.flatMap { $0.props.map(\.key) }), Set(PropKey.allCases))
        XCTAssertEqual(decoded.encoded(), data)
    }

    func testOldDocumentsDecodeAndKeepTheirBytes() throws {
        let compiledVersions: [UInt16: UInt16] = [6: 10, 8: 10, 9: 10]
        for expected: UInt16 in [4, 6, 7, 8, 9] {
            let data = try Data(contentsOf: fixtures.appendingPathComponent("format.v\(expected).loomb"))
            XCTAssertEqual(version(data), expected)
            let document = try Document(data: data)
            XCTAssertEqual(document.encoded(), data, "format \(expected) is written back byte for byte")
            let source = try String(contentsOf: fixtures.appendingPathComponent("format.v\(expected).loom"), encoding: .utf8)
            let compiled = try LoomCompiler.compile(source)
            XCTAssertEqual(version(compiled.encoded()), compiledVersions[expected] ?? expected, "the compiler writes the format this source needs")
            let runtime = LoomRuntime(document: document)
            _ = runtime.flush()
            XCTAssertFalse(runtime.root.children.isEmpty)
        }
    }

    func testTheCompilerWritesFormat9OnlyForPropertiesAbove255() throws {
        let plain = try LoomCompiler.compile(#"Text("$5").font(size: 24, weight: .bold, design: .rounded)"#).encoded()
        XCTAssertLessThan(version(plain), 9)
        let wide = try LoomCompiler.compile(#"Text("$5").font(size: 24, weight: .bold, design: .rounded, features: ["cv09"])"#).encoded()
        XCTAssertEqual(version(wide), 9)
        let decoded = try Document(data: wide)
        XCTAssertEqual(decoded.nodes.compactMap { $0.prop(.fontFeatures) }, [.constant(.list([.string("cv09")]))])
    }

    func testPropertiesAbove255NeedFormat9() throws {
        let data = everyPropertyDocument().encoded()
        var older = data
        older[4] = 8
        XCTAssertEqual(decodeFailure(older), "bad prop tag")
        var newer = data
        newer[4] = 11
        XCTAssertEqual(decodeFailure(newer), "unsupported version 11")
        let narrow = Document(nodes: [Node(kind: .rect, props: [Prop(.onAccessibilityAdjust, .constant(true))])]).encoded()
        XCTAssertLessThan(version(narrow), 9)
        XCTAssertNil(decodeFailure(narrow))
    }

    func testAnUnknownPropertyIsRejected() throws {
        XCTAssertEqual(PropKey.fontFeatures.rawValue & 0xff, PropKey.text.rawValue)
        let first = Prop(.fontFeatures, .constant(.string("ss01")))
        var wide = Document(nodes: [Node(kind: .rect, props: [first, Prop(.fontFeatures, .constant(.string("cv09")))])]).encoded()
        let narrow = Document(nodes: [Node(kind: .rect, props: [first, Prop(.text, .constant(.string("cv09")))])]).encoded()
        XCTAssertEqual(wide.count, narrow.count)
        let differences = (6..<wide.count).filter { wide[$0] != narrow[$0] }
        XCTAssertEqual(differences.count, 1)
        let tag = try XCTUnwrap(differences.first)
        XCTAssertEqual(wide[tag], 1 << PropKey.valueTagBits)
        wide[tag] = 0xfc
        XCTAssertEqual(decodeFailure(wide), "bad prop key")
    }

    func testTheKeySpaceFitsTheEncodingAndTheCompilerSet() {
        XCTAssertLessThanOrEqual(PropKey.allCases.count, PropKey.encodableCount)
        XCTAssertLessThanOrEqual(PropKey.allCases.count, SIMD8<UInt64>.scalarCount * 64)
        XCTAssertEqual(Set(PropKey.allCases.map(\.rawValue)).count, PropKey.allCases.count)
        for key in PropKey.allCases { XCTAssertLessThan(Int(key.rawValue), min(PropKey.encodableCount, SIMD8<UInt64>.scalarCount * 64)) }
    }

    func testTheCompilerKeepsTheLastOfARepeatedPropertyAbove255() throws {
        let document = try LoomCompiler.compile(#"Text("$").fontFeatures(["ss01"]).padding(2).fontFeatures(["cv09"])"#)
        let features = document.nodes.flatMap(\.props).filter { $0.key == .fontFeatures }
        XCTAssertEqual(features.map(\.value), [.constant(.list([.string("cv09")]))])
    }

    func testAPropKeyKeepsAPropAtItsSize() {
        XCTAssertEqual(MemoryLayout<PropKey>.size, 2)
        XCTAssertEqual(MemoryLayout<Prop>.stride, 24)
        XCTAssertEqual(MemoryLayout<FontSpec>.size, 53)
    }
}
