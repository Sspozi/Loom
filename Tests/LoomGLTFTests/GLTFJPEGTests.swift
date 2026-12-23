import Foundation
import LoomWireBytes
import XCTest
@testable import LoomGLTF

final class GLTFJPEGTests: XCTestCase {
    private struct Sample {
        let name: String
        let width: Int
        let height: Int
        let checksum: UInt32
        let jpeg: String
    }

    private let samples = [
        Sample(name: "gray", width: 30, height: 30, checksum: 0x5918D56D, jpeg: "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDACgcHiMeGSgjISMtKygwPGRBPDc3PHtYXUlkkYCZlo+AjIqgtObDoKrarYqMyP/L2u71////m8H////6/+b9//j/wAALCAAeAB4BAREA/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/9oACAEBAAA/ALiCpkFUtbl2WqRDOZG547D/AOvisZRxXRIKmQVgarL51++MYjGwcenX9c1Ao4rokFPllEEDynGEUnBOM+1cuCWYsxJJOST3qVRxXRIKpa3NstUiGcyNz9B/9fFYyCplHFf/2Q=="),
        Sample(name: "halfColor", width: 27, height: 11, checksum: 0x0076513A, jpeg: "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAALABsDASIAAhEBAxEB/8QAFAABAAAAAAAAAAAAAAAAAAAAB//EACkQAAEBBwIEBwAAAAAAAAAAAAMBAAIEBQYRIQgiBxIzQRQkJ0JRVcT/xAAWAQEBAQAAAAAAAAAAAAAAAAAGAAT/xAAlEQABAwIDCQAAAAAAAAAAAAABAgMEAAUGEUESEyIxQnKRosH/2gAMAwEAAhEDEQA/ADzXDUEPH8O6YlLxFEc83SKh4blXeMQSOkfVbWuimGllX3YvZVYHoWWdPDMOtcbvp3j7D8zH9CDdsPDF7K7IuttTcJrhW46VEk9xAAGgAAyHIaUMwNGbj4YY3fUVn3UPnmmahZZ08fDNEFLPKi29mOKFG7ce1GaIMbvhR47Nikxk7VU4cdf/2Q=="),
        Sample(name: "progressive", width: 33, height: 15, checksum: 0x705EE076, jpeg: "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDACgcHiMeGSgjISMtKygwPGRBPDc3PHtYXUlkkYCZlo+AjIqgtObDoKrarYqMyP/L2u71////m8H////6/+b9//j/2wBDASstLTw1PHZBQXb4pYyl+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj/wgARCAAPACEDASEAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAP/xAAWAQEBAQAAAAAAAAAAAAAAAAAAAQL/2gAMAwEAAhADEAAAAbM0AAA//8QAFBABAAAAAAAAAAAAAAAAAAAAMP/aAAgBAQABBQIv/8QAFBEBAAAAAAAAAAAAAAAAAAAAIP/aAAgBAwEBPwFf/8QAFBEBAAAAAAAAAAAAAAAAAAAAIP/aAAgBAgEBPwFf/8QAFBABAAAAAAAAAAAAAAAAAAAAMP/aAAgBAQAGPwIv/8QAFBABAAAAAAAAAAAAAAAAAAAAMP/aAAgBAQABPyEv/9oADAMBAAIAAwAAABARERH/xAAUEQEAAAAAAAAAAAAAAAAAAAAg/9oACAEDAQE/EF//xAAUEQEAAAAAAAAAAAAAAAAAAAAg/9oACAECAQE/EF//xAAUEAEAAAAAAAAAAAAAAAAAAAAw/9oACAEBAAE/EC//2Q=="),
        Sample(name: "restarts", width: 27, height: 11, checksum: 0x8165C12D, jpeg: "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABALDA4MChAODQ4SERATGCgaGBYWGDEjJR0oOjM9PDkzODdASFxOQERXRTc4UG1RV19iZ2hnPk1xeXBkeFxlZ2P/2wBDARESEhgVGC8aGi9jQjhCY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2P/wAARCAALABsDARIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAABAX/xAAnEAABAwMCBQUBAAAAAAAAAAABAgMRAAQSBUETITFRwRQlMmFxkf/EABgBAAIDAAAAAAAAAAAAAAAAAAADAQIF/8QAJBEAAAUEAgEFAAAAAAAAAAAAAAECAxEEEiExEyJxBSNRsfD/3QAEAAj/2gAMAwEAAhEDEQA/AKGnrDL6lKkgpjl+ig6lfNDUnJSvqnYdhRRHb7p6PATS1CeQz+SgC0K+fcvVi8dAb4ZIyASJkb/2n3dq0665cYZIiS4CcYA79NqbVkhi1LeEyX6QplqHjtLrGPIFd6d6NoOcXOTjGMefqmNXXsTjGHyaWnKe81Fc1yMpTOlT9jXpmLUkiRIduzdJCEPLWQZgk+aTbOpbYSh1XScgee9HqDLykS3ryKVznYltHCZLWB//2Q=="),
        Sample(name: "progressiveRestarts", width: 32, height: 16, checksum: 0xA2073186, jpeg: "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDACgcHiMeGSgjISMtKygwPGRBPDc3PHtYXUlkkYCZlo+AjIqgtObDoKrarYqMyP/L2u71////m8H////6/+b9//j/2wBDASstLTw1PHZBQXb4pYyl+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj/wgARCAAQACADAUEAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAP/xAAWAQEBAQAAAAAAAAAAAAAAAAAAAgP/3QAEAAf/2gAMAwEAAhADEAAAAbDCAP/EABUQAQEAAAAAAAAAAAAAAAAAAAAg/9oACAEBAAEFAr//0H//xAAUEQEAAAAAAAAAAAAAAAAAAAAQ/9oACAEDAQE/AT//xAAUEQEAAAAAAAAAAAAAAAAAAAAQ/9oACAECAQE/AT//xAAVEAEBAAAAAAAAAAAAAAAAAAAAIP/aAAgBAQAGPwK//9B//8QAFRABAQAAAAAAAAAAAAAAAAAAACD/2gAIAQEAAT8hv//Qf//aAAwDAQACAAMAAAAQ/wD/AP/EABQRAQAAAAAAAAAAAAAAAAAAABD/2gAIAQMBAT8QP//EABQRAQAAAAAAAAAAAAAAAAAAABD/2gAIAQIBAT8QP//EABUQAQEAAAAAAAAAAAAAAAAAAAAg/9oACAEBAAE/EL//0H//2Q=="),
        Sample(name: "plainRGB", width: 12, height: 16, checksum: 0xBBE8FDA8, jpeg: "/9j/7gAOQWRvYmUAZAAAAAAA/9sAQwD//////////////////////////////////////////////////////////////////////////////////////8AAEQgAEAAMA1IRAEcRAEIRAP/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/aAAwDUgBHAEIAAD8AP89fw/zyaP8APsOf/wBVH+T/AJ/Lp3x9aMZox7fp/wDXo/z/AJ5pf5/5zxx/P+VHv2+mP/19/wCdHP6f4e3YUmCemf8AP4ijp2z+X9eaQgnt/Ov/2Q=="),
    ]

    private func bytes(_ sample: Sample) throws -> [UInt8] { [UInt8](try XCTUnwrap(Data(base64Encoded: sample.jpeg))) }

    private func marker(_ value: UInt8, in jpeg: [UInt8]) throws -> Int {
        try XCTUnwrap(jpeg.indices.dropLast().first { jpeg[$0] == 0xFF && jpeg[$0 + 1] == value })
    }

    func testReadsTheSamePixelsAsLibjpeg() throws {
        for sample in samples {
            let image = try XCTUnwrap(GLTFJPEG.rgba(bytes(sample), maxSourcePixels: 1024), sample.name)
            XCTAssertEqual([image.width, image.height], [sample.width, sample.height], sample.name)
            XCTAssertEqual(LoomInflater.crc32(image.pixels[...]), sample.checksum, sample.name)
        }
    }

    func testRejectsImagesOverThePixelLimitAndCutFiles() throws {
        for sample in samples {
            let jpeg = try bytes(sample)
            XCTAssertNil(GLTFJPEG.rgba(jpeg, maxSourcePixels: sample.width * sample.height - 1), sample.name)
            let end = try marker(0xDA, in: jpeg) + 12
            for length in 0..<end { XCTAssertNil(GLTFJPEG.rgba(Array(jpeg.prefix(length)), maxSourcePixels: 1024), "\(sample.name) \(length)") }
            XCTAssertEqual(GLTFJPEG.rgba(jpeg.dropLast(2), maxSourcePixels: 1024)?.pixels, GLTFJPEG.rgba(jpeg, maxSourcePixels: 1024)?.pixels, sample.name)
        }
    }

    func testRejectsScansThatRepeatAndImagesWithoutEnoughData() throws {
        let jpeg = try bytes(samples[0])
        let scan = try marker(0xDA, in: jpeg)
        XCTAssertNil(GLTFJPEG.rgba(jpeg.dropLast(2) + jpeg[scan...], maxSourcePixels: 1024))
        var huge = jpeg
        let frame = try marker(0xC0, in: jpeg)
        huge.replaceSubrange((frame + 5)..<(frame + 9), with: [0x20, 0, 0x20, 0])
        XCTAssertNil(GLTFJPEG.rgba(huge, maxSourcePixels: 64 << 20))
    }

    func testRejectsUnsupportedFrames() throws {
        let jpeg = try bytes(samples[1])
        let frame = try marker(0xC0, in: jpeg)
        for (offset, value) in [(1, 0xC3), (1, 0xC9), (4, 12), (9, 4), (11, 0), (11, 0x51), (11, 0x32)] as [(Int, UInt8)] {
            var changed = jpeg
            changed[frame + offset] = value
            XCTAssertNil(GLTFJPEG.rgba(changed, maxSourcePixels: 1024), "byte \(offset) set to \(value)")
        }
    }

    func testTexturesKeepJPEGImages() throws {
        for sample in samples where sample.name != "plainRGB" {
            let texture = try XCTUnwrap(GLTFTextureDecoder.rgba(Data(bytes(sample)), maxDimension: 64, maxSourcePixels: 1024), sample.name)
            let scale = min(1, 64 / Double(max(sample.width, sample.height)))
            XCTAssertEqual(Double(texture.width), Double(sample.width) * scale, accuracy: 1, sample.name)
            XCTAssertEqual(Double(texture.height), Double(sample.height) * scale, accuracy: 1, sample.name)
            XCTAssertEqual(texture.pixels.count, texture.width * texture.height * 4, sample.name)
        }
    }

    func testDeepGrayTexturesKeepEveryRow() throws {
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAADEAQAAABDc8pJAAAAG0lEQVR4nGP4DwQNDf//M5w4AWEy2NiAqIYGAAusEf0aMhqSAAAAAElFTkSuQmCC"))
        let texture = try XCTUnwrap(GLTFTextureDecoder.rgba(png, maxDimension: 64, maxSourcePixels: 1024))
        XCTAssertEqual([texture.width, texture.height], [2, 3])
        for (value, expected) in zip(texture.pixels, [255, 255, 255, 255, 128, 128, 128, 255, 200, 200, 200, 255, 128, 128, 128, 128, 60, 60, 60, 255, 64, 64, 64, 128]) { XCTAssertEqual(Int(value), expected, accuracy: 1) }
    }
}
