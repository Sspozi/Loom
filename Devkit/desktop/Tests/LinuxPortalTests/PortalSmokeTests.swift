import Foundation
import LinuxPortal
import PlatformServices
import XCTest

final class PortalSmokeTests: XCTestCase {
    func testFilePanelsInADesktopSession() throws {
        let driver = try setting("LOOM_PORTAL_SMOKE")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("portal-" + UUID().uuidString, isDirectory: true)
        let nested = folder.appendingPathComponent("Папка", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a b.txt", "c#1%.txt", "Отчёт №1.txt"] { try Data().write(to: folder.appendingPathComponent(name)) }
        XCTAssertTrue(LinuxPlatform.install())
        let bus = try XCTUnwrap(HostPortalBus.connect())
        XCTAssertTrue(bus.uniqueName.hasPrefix(":"))
        let panels = Platform.current.filePanels
        let text = ["txt"]

        func check<Value>(_ step: String, _ expected: String, _ names: @escaping (Value) -> [String],
                          _ show: (@escaping (PlatformPanelResult<Value>) -> Void) -> PlatformPanel, act: ((PlatformPanel) -> Void)? = nil) throws {
            var results: [String] = []
            let finished = expectation(description: step)
            let panel = show { result in
                switch result {
                case let .chosen(value): results.append(names(value).joined(separator: ", "))
                case .cancelled: results.append("cancelled")
                case .failed: results.append("failed")
                }
                finished.fulfill()
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: driver)
            process.arguments = [step, folder.path]
            try process.run()
            if let act { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { act(panel) } }
            wait(for: [finished], timeout: 40)
            process.waitUntilExit()
            print("portal smoke: \(step): \(results.joined(separator: " | "))")
            XCTAssertEqual(results, [expected], step)
            XCTAssertEqual(bus.observationCount, 0, step)
        }
        let names: ([URL]) -> [String] = { $0.map(\.lastPathComponent) }

        try check("open", "Отчёт №1.txt", names) { panels.open(PlatformOpenPanelRequest(allowedFileExtensions: text, directoryURL: folder), host: .modal, completion: $0) }
        try check("open-many", "a b.txt, c#1%.txt, Отчёт №1.txt", names) {
            panels.open(PlatformOpenPanelRequest(allowsMultipleSelection: true, allowedFileExtensions: text, directoryURL: folder), host: .modal, completion: $0)
        }
        try check("folder", "Папка", names) {
            panels.open(PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true, directoryURL: nested), host: .modal, completion: $0)
        }
        try check("save", "Отчёт 2.txt", { [$0.lastPathComponent] }) {
            panels.save(PlatformSavePanelRequest(nameFieldStringValue: "Отчёт 2", allowedFileExtensions: text, directoryURL: folder), host: .modal, completion: $0)
        }
        try check("dismiss", "cancelled", names) { panels.open(PlatformOpenPanelRequest(directoryURL: folder), host: .modal, completion: $0) }
        try check("cancel", "cancelled", names, { panels.open(PlatformOpenPanelRequest(directoryURL: folder), host: .modal, completion: $0) }, act: { $0.cancel() })
        try check("service-loss", "failed", names) { panels.open(PlatformOpenPanelRequest(directoryURL: folder), host: .modal, completion: $0) }
        try check("open-after-loss", "Отчёт №1.txt", names) {
            panels.open(PlatformOpenPanelRequest(allowedFileExtensions: text, directoryURL: folder), host: .modal, completion: $0)
        }
    }

    private func setting(_ name: String) throws -> String {
        guard let value = ProcessInfo.processInfo.environment[name] else { throw XCTSkip("\(name) is not set") }
        return value
    }
}
