import Foundation
import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class HostProgramsTests: XCTestCase {
    private final class Bus: PortalWorkspaceBus {
        func openURI(_ uri: String) -> Bool { false }
        func openFile(_ path: String) -> Bool { false }
        func showItems(_ uris: [String]) -> Bool { false }
        func openDirectory(containing path: String) {}
    }

    func testThisProgramIsFoundWithoutAWindow() throws {
        let workspace = PortalWorkspace(bus: Bus(), base: Platform.current.workspace, processShell: HostPrograms())
        let own = try XCTUnwrap(workspace.runningApplication(processIdentifier: ProcessInfo.processInfo.processIdentifier))
        XCTAssertTrue(own.isCurrent)
        XCTAssertFalse(own.isTerminated)
        XCTAssertFalse(own.canActivate)
        XCTAssertNil(workspace.runningApplication(processIdentifier: Int32.max))
    }

    func testAnotherProgramComesToTheFront() throws {
        guard let given = ProcessInfo.processInfo.environment["LOOM_PROGRAMS_SMOKE"], let process = Int32(given) else { throw XCTSkip("LOOM_PROGRAMS_SMOKE is not set") }
        let workspace = PortalWorkspace(bus: Bus(), base: Platform.current.workspace, processShell: HostPrograms())
        let program = try XCTUnwrap(workspace.runningApplication(processIdentifier: process))
        XCTAssertNotEqual(workspace.frontmostApplication?.localizedName, program.localizedName)
        XCTAssertTrue(program.canActivate)
        program.activate()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(workspace.frontmostApplication?.localizedName, program.localizedName)
    }
}
