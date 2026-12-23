import Foundation
import XCTest
@testable import LoomCore

final class SHA256Tests: XCTestCase {
    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private func bytes(_ text: String) -> [UInt8] {
        Array(text.utf8)
    }

    func testDigestKnownAnswers() {
        XCTAssertEqual(hex(LoomSHA256.digest([])), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(hex(LoomSHA256.digest(bytes("abc"))), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(
            hex(LoomSHA256.digest(bytes("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"))),
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        )
    }

    func testHMACMatchesRFC4231() {
        let cases: [(key: [UInt8], message: [UInt8], mac: String)] = [
            ([UInt8](repeating: 0x0b, count: 20), bytes("Hi There"),
             "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"),
            (bytes("Jefe"), bytes("what do ya want for nothing?"),
             "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"),
            ([UInt8](repeating: 0xaa, count: 20), [UInt8](repeating: 0xdd, count: 50),
             "773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe"),
            (Array(1...25), [UInt8](repeating: 0xcd, count: 50),
             "82558a389a443c0ea4cc819899f2083a85f0faa3e578f8077a2e3ff46729665b"),
            ([UInt8](repeating: 0xaa, count: 131), bytes("Test Using Larger Than Block-Size Key - Hash Key First"),
             "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54"),
            ([UInt8](repeating: 0xaa, count: 131),
             bytes("This is a test using a larger than block-size key and a larger than block-size data. The key needs to be hashed before being used by the HMAC algorithm."),
             "9b09ffa71b942fcb27635fbcd5b0e944bfdc63644f0713938a7f51535c3a35e2"),
        ]
        for (index, entry) in cases.enumerated() {
            XCTAssertEqual(hex(LoomSHA256.hmac(key: entry.key, message: entry.message)), entry.mac, "case \(index + 1)")
        }
    }

    func testStreamingHasherMatchesOneShotAcrossChunkSizesAndSlices() {
        let messages: [[UInt8]] = [
            [],
            bytes("abc"),
        ] + [55, 56, 63, 64, 65, 128, 200].map { length in
            (0..<length).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }
        }
        let chunkSizes = [1, 3, 7, 17, 63, 64, 65]
        for message in messages {
            let expected = LoomSHA256.digest(message)
            let padded = Data([0xaa, 0xbb, 0xcc]) + Data(message) + Data([0xdd, 0xee])
            let slice = padded[(padded.startIndex + 3)..<(padded.endIndex - 2)]
            XCTAssertEqual(LoomSHA256.digest(slice), expected, "slice one-shot length \(message.count)")
            for chunkSize in chunkSizes {
                var hasher = LoomSHA256.Hasher()
                var offset = slice.startIndex
                while offset < slice.endIndex {
                    let end = slice.index(offset, offsetBy: chunkSize, limitedBy: slice.endIndex) ?? slice.endIndex
                    hasher.update(slice[offset..<end])
                    offset = end
                }
                XCTAssertEqual(hasher.finalize(), expected, "length \(message.count), chunk \(chunkSize)")
                XCTAssertEqual(hasher.finalize(), expected, "second finalize length \(message.count), chunk \(chunkSize)")
            }
        }
    }

    func testMatchesReferenceDigestsAcrossBlockBoundaries() {
        var digests: [UInt8] = [], codes: [UInt8] = []
        for length in 0...200 {
            let message = (0..<length).map { UInt8(($0 * 31 + length * 7) & 255) }
            let key = (0..<(length % 140)).map { UInt8(($0 * 17 + length * 13) & 255) }
            digests += LoomSHA256.digest(message)
            codes += LoomSHA256.hmac(key: key, message: message)
        }
        XCTAssertEqual(hex(LoomSHA256.digest(digests)), "f2f2cbebbe91cdad4379f0bbad470fe7106206989522a6badc5c9ca8023871dd")
        XCTAssertEqual(hex(LoomSHA256.digest(codes)), "a4f5463236204747b34841dea6f8025b24fc931bbe5bd68232c68800d93f4c0f")
    }
}
