import Foundation
import LoomCore

public struct LoomTickBudget {
    public var budgetMs: Double = 4
    public var lastMs: Double = 0
    public var maxMs: Double = 0
    public var overruns = 0
    public var ticks = 0
    public var frozen = false
    public var diagnostic = ""

    static let overrunsToFreeze = 8
    static let warmupTicks = 30

    static func defaultMs(_ trust: LoomTrust) -> Double {
        switch trust {
        case .untrusted: return 2
        case .user: return 4
        case .app: return 8
        }
    }

    mutating func record(_ ms: Double) -> Bool {
        ticks += 1
        guard ticks > LoomTickBudget.warmupTicks else { return false }
        lastMs = ms
        maxMs = max(maxMs, ms)
        if ms > budgetMs { overruns += 1 } else { overruns = max(0, overruns - 1) }
        guard !frozen, overruns >= LoomTickBudget.overrunsToFreeze || ms > max(budgetMs * 8, 100) else { return false }
        frozen = true
        diagnostic = String(format: "on fixedTick took %.2f ms, over its %.2f ms budget; document physics logic is frozen", ms, budgetMs)
        return true
    }
}
