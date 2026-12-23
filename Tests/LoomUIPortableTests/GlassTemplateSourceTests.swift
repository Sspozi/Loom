import Foundation
import XCTest
@testable import LoomUI

final class GlassTemplateSourceTests: XCTestCase {
    private enum Source: GlassTemplateSource {
        static var available = false
        static var cache: [LoomGlassKey: Data] = [:]
        static var captures = 0
        static var result: Data?

        static func capture(_ key: LoomGlassKey) -> Data? {
            captures += 1
            return result
        }
    }

    override func setUp() {
        super.setUp()
        Source.available = false
        Source.cache = [:]
        Source.captures = 0
        Source.result = nil
    }

    func testCacheHitPrecedesAvailabilityAndMissCanRetry() {
        let light = LoomGlassKey(dark: false, tint: [])
        let dark = LoomGlassKey(dark: true, tint: [])
        Source.cache[light] = Data([1])
        XCTAssertEqual(Source.data(light), Data([1]))
        XCTAssertNil(Source.data(dark))
        XCTAssertEqual(Source.captures, 0)
        Source.available = true
        XCTAssertNil(Source.data(dark))
        Source.result = Data([2])
        XCTAssertEqual(Source.data(dark), Data([2]))
        XCTAssertEqual(Source.data(dark), Data([2]))
        XCTAssertEqual(Source.captures, 2)
        XCTAssertEqual(Source.data(light), Data([1]))
    }

    func testFullCacheIsEvictedOnlyAfterSuccessfulCapture() {
        let key = LoomGlassKey(dark: true, tint: [])
        for i in 0..<LoomGlassTemplatePlan.cacheLimit {
            Source.cache[LoomGlassKey(dark: false, tint: [CGFloat(i)])] = Data()
        }
        Source.available = true
        XCTAssertNil(Source.data(key))
        XCTAssertEqual(Source.cache.count, LoomGlassTemplatePlan.cacheLimit)
        Source.result = Data([3])
        XCTAssertEqual(Source.data(key), Data([3]))
        XCTAssertEqual(Source.cache, [key: Data([3])])
    }
}
