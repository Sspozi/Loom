#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import XCTest
@testable import WindowsClipboard

final class SecretsTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-secrets-\(UUID().uuidString)")

    private var secrets: PlatformSecrets {
        WindowsPlatform(FakeOwner(), secrets: WindowsSecrets(folder: folder, protection: HostDataProtection())).secrets
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    func testSecretsOutliveTheObjectThatWroteThem() throws {
        let large = Data((0..<(1 << 20)).map { UInt8(truncatingIfNeeded: $0) })
        try secrets.add(large, service: "bot", account: "東京 👋")
        try secrets.add(Data(), service: "bot", account: "empty")
        XCTAssertEqual(try secrets.accounts(service: "bot"), ["empty", "東京 👋"])
        XCTAssertEqual(try secrets.read(service: "bot", account: "東京 👋"), large)
        XCTAssertEqual(try secrets.read(service: "bot", account: "empty"), Data())
        XCTAssertTrue(try secrets.replace(Data([1]), service: "bot", account: "東京 👋"))
        XCTAssertEqual(try secrets.read(service: "bot", account: "東京 👋"), Data([1]))
        try secrets.remove(service: "bot", account: "東京 👋")
        XCTAssertNil(try secrets.read(service: "bot", account: "東京 👋"))
    }

    func testOnlyTheRightEntropyOpensASecret() throws {
        let host = HostDataProtection()
        let secret = Data("correct horse battery staple".utf8)
        let sealed = try XCTUnwrap(host.protect(secret, entropy: Data("1:sa".utf8)))
        XCTAssertNil(sealed.range(of: secret))
        XCTAssertEqual(host.unprotect(sealed, entropy: Data("1:sa".utf8)), secret)
        XCTAssertNil(host.unprotect(sealed, entropy: Data("1:sb".utf8)))
        XCTAssertNil(host.unprotect(sealed, entropy: Data()))
        XCTAssertNil(host.unprotect(sealed.dropLast(), entropy: Data("1:sa".utf8)))
        XCTAssertNil(host.unprotect(Data(), entropy: Data()))
    }

    func testSecretsWorkFromSeveralThreads() throws {
        let host = HostDataProtection()
        let lock = NSLock()
        var opened = 0
        DispatchQueue.concurrentPerform(iterations: 32) { index in
            let secret = Data(repeating: UInt8(index), count: index * 100)
            guard let sealed = host.protect(secret, entropy: Data([UInt8(index)])), host.unprotect(sealed, entropy: Data([UInt8(index)])) == secret else { return }
            lock.withLock { opened += 1 }
        }
        XCTAssertEqual(opened, 32)
    }

    func testTheInstalledPlatformKeepsSecrets() {
        let saved = Platform.current
        defer { Platform.install(saved) }
        WindowsPlatform.install()
        XCTAssertTrue(Platform.current.secrets is WindowsSecrets)
        XCTAssertTrue(Platform.current.secrets === Platform.current.secrets)
    }
}
#endif
