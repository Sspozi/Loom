import Foundation
import XCTest
@testable import LoomTiledImport

final class TiledInflaterTests: XCTestCase {
    private let cells: [UInt8] = (0..<96).map { (index: Int) -> UInt8 in index % 4 == 0 ? UInt8(truncatingIfNeeded: index * index / 16) : 0 }
    private let stored = "eAEBYACf/wAAAAABAAAABAAAAAkAAAAQAAAAGQAAACQAAAAxAAAAQAAAAFEAAABkAAAAeQAAAJAAAACpAAAAxAAAAOEAAAAAAAAAIQAAAEQAAABpAAAAkAAAALkAAADkAAAAEQAAABuvB+U="
    private let fixed = "eAFjYGBgYARiFiDmBGIBIJYEYhUgNgRiByAOBOIUIK4E4glAvBKIjwDxQwYIUARiFyDOhMrvBOInQCwIxAAbrwfl"
    private let dynamic = "eAEFwTERgCAAAMD3jsVNR0fuLEADBgvQgcUItqAGEdwp4p1B+IcFASs2HDiRkFFQ8aChY+ADRFy40fDix44JG68H5Q=="
    private let zeros = "eNpjYBgFo2AUDHcAAAPoAAE="

    private func bytes(_ text: String) throws -> [UInt8] { [UInt8](try XCTUnwrap(Data(base64Encoded: text))) }

    func testReadsStoredFixedAndDynamicBlocks() throws {
        for text in [stored, fixed, dynamic] {
            XCTAssertEqual(TiledInflater.zlib(try bytes(text), expected: 96), cells)
        }
    }

    func testRepeatsThatOverlapTheirSource() throws {
        XCTAssertEqual(TiledInflater.zlib(try bytes(zeros), expected: 1000), [UInt8](repeating: 0, count: 1000))
    }

    func testRejectsOtherSizesTruncationAndTrailingBytes() throws {
        for text in [stored, fixed, dynamic] {
            let stream = try bytes(text)
            for expected in [-1, 0, 95, 97, Int.max] { XCTAssertNil(TiledInflater.zlib(stream, expected: expected)) }
            for length in 0..<stream.count { XCTAssertNil(TiledInflater.zlib([UInt8](stream.prefix(length)), expected: 96)) }
            XCTAssertNil(TiledInflater.zlib(stream + [0], expected: 96))
        }
    }

    func testRejectsBrokenCodesAndDistances() {
        for body: [UInt8] in [[0x07], [0x01, 1, 0, 0, 0, 7], [0x03, 0x02, 0x00, 0x00], [0xFD, 0xFF, 0xFF, 0xFF], [0x05, 0, 0, 0, 0, 0, 0, 0, 0, 0]] {
            XCTAssertNil(TiledInflater.raw(body[...], expected: 4), "\(body)")
        }
    }

    func testDamagedStreamsGetTheSameAnswerFromTheSystemLibrary() throws {
        for text in [stored, fixed, dynamic, zeros] {
            let stream = try bytes(text)
            let expected = text == zeros ? 1000 : 96
            for index in stream.indices {
                for bit in 0..<8 {
                    var damaged = stream
                    damaged[index] ^= 1 << bit
                    XCTAssertEqual(TiledInflater.zlib(damaged, expected: expected), TiledCompression.inflate(Data(damaged), expected: expected), "byte \(index) bit \(bit)")
                }
            }
        }
    }

    func testChecksums() {
        let digits = Array("123456789".utf8)
        XCTAssertEqual(TiledInflater.crc32(digits[...]), 0xCBF4_3926)
        XCTAssertEqual(TiledInflater.adler32(digits), 0x091E_01DE)
        XCTAssertEqual(TiledInflater.adler32([]), 1)
    }
}
