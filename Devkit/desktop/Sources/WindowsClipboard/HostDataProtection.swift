#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformWindows

final class HostDataProtection: WindowsDataProtection {
    func protect(_ data: Data, entropy: Data) -> Data? { run(opens: false, [UInt8](data), [UInt8](entropy)) }

    func unprotect(_ data: Data, entropy: Data) -> Data? { run(opens: true, [UInt8](data), [UInt8](entropy)) }

    private func run(opens: Bool, _ data: [UInt8], _ entropy: [UInt8]) -> Data? {
        guard let count = Int(exactly: loom_protect_bytes(opens, data, data.count, entropy, entropy.count)), count >= 0 else { return nil }
        var result = [UInt8](repeating: 0, count: count)
        return loom_take_protected(&result, count) ? Data(result) : nil
    }
}
#endif
