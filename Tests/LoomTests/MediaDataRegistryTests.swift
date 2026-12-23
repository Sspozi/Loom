import Foundation
import LoomCore
import XCTest

final class MediaDataRegistryTests: XCTestCase {
    func testRegisteredBytesFollowReplacementAndRemoval() throws {
        let id = #function
        let firstBytes = Data([0, 1, 255])
        let name = LoomMediaData.register(firstBytes, id: id)
        defer { LoomMediaData.remove(id: id) }

        XCTAssertEqual(name, "lottie:data:\(id)")
        let source = try XCTUnwrap(LoomMediaSource(name + ":once"))
        let first = try XCTUnwrap(source.payload)
        XCTAssertEqual(first.kind, "lottie")
        XCTAssertEqual(first.data, firstBytes)
        XCTAssertEqual(LoomMediaData.payload(id: id), first)

        let replacement = Data([2, 0, 254])
        XCTAssertEqual(LoomMediaData.register(replacement, id: id), name)
        let second = try XCTUnwrap(source.payload)
        XCTAssertEqual(second.data, replacement)
        XCTAssertGreaterThan(second.revision, first.revision)

        LoomMediaData.remove(id: id)
        XCTAssertNil(source.payload)
        XCTAssertNil(LoomMediaData.payload(id: id))
    }

    func testPayloadRequiresMatchingKindAndDataSource() throws {
        let id = #function
        let name = LoomMediaData.register(Data([1]), kind: "gif", id: id)
        defer { LoomMediaData.remove(id: id) }

        let matching = try XCTUnwrap(LoomMediaSource(name))
        let wrongKind = try XCTUnwrap(LoomMediaSource("lottie:data:\(id)"))
        let named = try XCTUnwrap(LoomMediaSource("gif:\(id)"))
        XCTAssertNotNil(matching.payload)
        XCTAssertNil(wrongKind.payload)
        XCTAssertNil(named.payload)
    }
}
