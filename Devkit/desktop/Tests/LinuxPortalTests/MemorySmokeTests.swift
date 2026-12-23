import Foundation
import LinuxPortal
import PlatformServices
import XCTest

final class MemorySmokeTests: XCTestCase {
    func testLowMemoryWarningsInADesktopSession() throws {
        guard ProcessInfo.processInfo.environment["LOOM_MEMORY_SMOKE"] != nil else { throw XCTSkip("LOOM_MEMORY_SMOKE is not set") }
        XCTAssertTrue(LinuxPlatform.install())
        let warned = expectation(description: "low memory")
        let observation = Platform.current.memoryPressure.observe(on: .main) {
            print("memory smoke: \($0)")
            XCTAssertEqual($0, .critical)
            warned.fulfill()
        }
        defer { observation.cancel() }
        wait(for: [warned], timeout: 30)
    }
}
