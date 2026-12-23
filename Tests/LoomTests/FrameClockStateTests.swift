import LoomCoreAnimation
import XCTest

final class FrameClockStateTests: XCTestCase {
    func testFrameRatePreferenceResolutionMatchesFastAndSteadyRules() {
        XCTAssertEqual(LoomFrameRatePreference.steady(60), LoomFrameRatePreference(minimum: 60, maximum: 60, preferred: 60))
        XCTAssertNil(LoomFrameRatePreference.fast(screenRate: 60, lowPower: false))
        XCTAssertNil(LoomFrameRatePreference.fast(screenRate: 120, lowPower: true))
        XCTAssertEqual(
            LoomFrameRatePreference.fast(screenRate: 144, lowPower: false),
            LoomFrameRatePreference(minimum: 80, maximum: 120, preferred: 120)
        )
        XCTAssertEqual(
            LoomFrameRatePreference.resolve(wantsFast: true, pacedRate: 40, maxRate: 0, screenRate: 120, lowPower: true),
            LoomFrameRatePreference(minimum: 40, maximum: 40, preferred: 40)
        )
        XCTAssertEqual(
            LoomFrameRatePreference.resolve(wantsFast: true, pacedRate: nil, maxRate: 30, screenRate: 90, lowPower: false),
            LoomFrameRatePreference(minimum: 80, maximum: 90, preferred: 90)
        )
        XCTAssertEqual(
            LoomFrameRatePreference.resolve(wantsFast: false, pacedRate: nil, maxRate: 30, screenRate: 120, lowPower: false),
            LoomFrameRatePreference(minimum: 10, maximum: 30, preferred: 30)
        )
        XCTAssertEqual(
            LoomFrameRatePreference.resolve(wantsFast: false, pacedRate: nil, maxRate: 5, screenRate: 120, lowPower: false),
            LoomFrameRatePreference(minimum: 5, maximum: 5, preferred: 5)
        )
        XCTAssertNil(LoomFrameRatePreference.resolve(wantsFast: false, pacedRate: nil, maxRate: 0, screenRate: 120, lowPower: false))
    }

    func testPolicyClampingAndPacingMath() {
        XCTAssertEqual(LoomFrameClockPolicy.clampedFramePeriod(0.0001), LoomFrameClockPolicy.minFramePeriod, accuracy: 1e-9)
        XCTAssertEqual(LoomFrameClockPolicy.clampedFramePeriod(1.0), LoomFrameClockPolicy.maxFramePeriod, accuracy: 1e-9)
        XCTAssertEqual(LoomFrameClockPolicy.clampedFramePeriod(1.0 / 60), 1.0 / 60, accuracy: 1e-9)

        XCTAssertEqual(LoomFrameClockPolicy.clampedRequestedFps(.nan, untrusted: false), 0)
        XCTAssertEqual(LoomFrameClockPolicy.clampedRequestedFps(.infinity, untrusted: true), 30)
        XCTAssertEqual(LoomFrameClockPolicy.clampedRequestedFps(-5, untrusted: false), 0)
        XCTAssertEqual(LoomFrameClockPolicy.clampedRequestedFps(0, untrusted: true), 30)
        XCTAssertEqual(LoomFrameClockPolicy.clampedRequestedFps(120, untrusted: true), 30)
        XCTAssertEqual(LoomFrameClockPolicy.clampedRequestedFps(15, untrusted: true), 15)

        XCTAssertEqual(LoomFrameClockPolicy.clampedBenchRate(-10), 1)
        XCTAssertEqual(LoomFrameClockPolicy.clampedBenchRate(999), 240)
        XCTAssertEqual(LoomFrameClockPolicy.clampedBenchRate(90), 90)

        XCTAssertEqual(LoomFrameClockPolicy.topRate(cap: 120, screenRate: 144), 120)
        XCTAssertEqual(LoomFrameClockPolicy.topRate(cap: 120, screenRate: 60), 60)

        XCTAssertEqual(LoomFrameClockPolicy.divisor(screenRate: 60, pacedScreenRate: 80, fixedDivisor: 4, systemCapped: true, pacerDivisor: 3), 1)
        XCTAssertEqual(LoomFrameClockPolicy.divisor(screenRate: 120, pacedScreenRate: 80, fixedDivisor: 3, systemCapped: true, pacerDivisor: 1), 3)
        XCTAssertEqual(LoomFrameClockPolicy.divisor(screenRate: 120, pacedScreenRate: 80, fixedDivisor: nil, systemCapped: true, pacerDivisor: 1), 2)
        XCTAssertEqual(LoomFrameClockPolicy.divisor(screenRate: 120, pacedScreenRate: 80, fixedDivisor: nil, systemCapped: false, pacerDivisor: 3), 3)

        XCTAssertNil(LoomFrameClockPolicy.pacedRate(divisor: 1, topRate: 120, requestedRate: 120))
        XCTAssertNil(LoomFrameClockPolicy.pacedRate(divisor: 2, topRate: 120, requestedRate: 60))
        XCTAssertEqual(LoomFrameClockPolicy.pacedRate(divisor: 2, topRate: 120, requestedRate: 90), 60)

        XCTAssertFalse(LoomFrameClockPolicy.shouldPace(isAutoMode: false, screenRate: 120, pacedScreenRate: 80, requestedRate: 120, topRate: 120))
        XCTAssertFalse(LoomFrameClockPolicy.shouldPace(isAutoMode: true, screenRate: 60, pacedScreenRate: 80, requestedRate: 60, topRate: 60))
        XCTAssertFalse(LoomFrameClockPolicy.shouldPace(isAutoMode: true, screenRate: 120, pacedScreenRate: 80, requestedRate: 120 / Float(LoomFramePacer.lowest), topRate: 120))
        XCTAssertTrue(LoomFrameClockPolicy.shouldPace(isAutoMode: true, screenRate: 120, pacedScreenRate: 80, requestedRate: 120, topRate: 120))

        XCTAssertEqual(LoomFrameClockPolicy.desiredTimerRate(wantsFast: true, screenRate: 48, maxRate: 15, pacedRate: nil), 60)
        XCTAssertEqual(LoomFrameClockPolicy.desiredTimerRate(wantsFast: true, screenRate: 120, maxRate: 15, pacedRate: 60), 60)
        XCTAssertEqual(LoomFrameClockPolicy.desiredTimerRate(wantsFast: false, screenRate: 120, maxRate: 0, pacedRate: nil), 60)
        XCTAssertEqual(LoomFrameClockPolicy.desiredTimerRate(wantsFast: false, screenRate: 120, maxRate: 30, pacedRate: 20), 20)
    }

    func testRegistryThrottlesOrdersBracketsAndSnapshotsReentrantly() {
        let registry = LoomFrameClockRegistry()
        var events: [String] = []
        var sharedFlags: [Bool] = []
        var secondId = -1

        let firstId = registry.add(maxFps: 10, fast: false) { dt in
            events.append("1:\(String(format: "%.2f", dt))")
            registry.remove(secondId)
        }
        secondId = registry.add(maxFps: 0, fast: true) { dt in
            events.append("2:\(String(format: "%.2f", dt))")
        }

        XCTAssertEqual(registry.count, 2)
        XCTAssertTrue(registry.wantsFast)
        XCTAssertEqual(registry.maxRate, 0)
        XCTAssertEqual(registry.requestedRate(screenRate: 120), 120)

        var traceTags: [String] = []
        registry.deliver(
            at: 10.0,
            ordered: true,
            bracket: { shared, body in
                sharedFlags.append(shared)
                body()
            },
            onSubscriberTick: { id, fast, run in
                traceTags.append("\(id)\(fast ? "f" : "")")
                run()
            },
            afterTicks: {
                events.append("after")
            }
        )

        XCTAssertEqual(sharedFlags, [true])
        XCTAssertEqual(traceTags, ["\(firstId)", "\(secondId)f"])
        XCTAssertEqual(events, ["1:0.00", "2:0.00", "after"])
        XCTAssertEqual(registry.count, 1)
        XCTAssertFalse(registry.wantsFast)
        XCTAssertEqual(registry.maxRate, 10)
        XCTAssertEqual(registry.requestedRate(screenRate: 120), 10)

        events.removeAll()
        registry.deliver(at: 10.089, ordered: true, bracket: { shared, body in
            sharedFlags.append(shared)
            body()
        })
        XCTAssertEqual(sharedFlags, [true, false])
        XCTAssertTrue(events.isEmpty)

        registry.deliver(at: 10.091, ordered: true)
        XCTAssertEqual(events, ["1:0.09"])

        events.removeAll()
        registry.resetLastTimestamps(to: 20.0)
        registry.deliver(at: 20.05, ordered: true)
        XCTAssertTrue(events.isEmpty)

        registry.deliver(at: 20.10, ordered: true)
        XCTAssertEqual(events, ["1:0.10"])
    }

    func testNextTickIsTheEarliestTimeASubscriberMayRun() {
        let registry = LoomFrameClockRegistry()
        var passed: [Double] = []
        XCTAssertNil(registry.nextTick(after: 0))
        let capped = registry.add(maxFps: 10, initialTimestamp: 0) { passed.append($0) }
        XCTAssertEqual(registry.nextTick(after: 0) ?? 0, 0.09, accuracy: 1e-9)
        registry.deliver(at: 0.05, ordered: true)
        XCTAssertEqual(passed, [])
        registry.deliver(at: 0.1, ordered: true)
        XCTAssertEqual(passed, [0.1])
        XCTAssertEqual(registry.nextTick(after: 0.12) ?? 0, 0.19, accuracy: 1e-9)

        _ = registry.add(maxFps: 1) { _ in }
        XCTAssertEqual(registry.nextTick(after: 0.12), 0.12)
        registry.deliver(at: 0.12, ordered: true)
        XCTAssertEqual(registry.nextTick(after: 0.12) ?? 0, 0.19, accuracy: 1e-9)
        registry.remove(capped)
        XCTAssertEqual(registry.nextTick(after: 0.12) ?? 0, 1.02, accuracy: 1e-9)
        _ = registry.add(maxFps: 0, initialTimestamp: 0.12) { _ in }
        XCTAssertEqual(registry.nextTick(after: 0.12), 0.12)
    }

    func testAPauseCountsForTheRateButNotForTheStep() {
        let registry = LoomFrameClockRegistry()
        var passed: [Double] = []
        _ = registry.add(maxFps: 10, initialTimestamp: 0.1) { passed.append($0) }
        registry.pause(for: 0.02)
        registry.deliver(at: 0.2, ordered: true)
        registry.deliver(at: 0.3, ordered: true)
        XCTAssertEqual(passed.count, 2)
        XCTAssertEqual(passed.first ?? 0, 0.08, accuracy: 1e-9)
        XCTAssertEqual(passed.last ?? 0, 0.1, accuracy: 1e-9)
    }
}
