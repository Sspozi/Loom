import XCTest
import Foundation
import LoomSIMD
@testable import LoomGame

final class PathfindingTests: XCTestCase {
    private struct Random {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state >> 33
        }
        mutating func unit() -> Float {
            Float(next() % 1_000_000) / 1_000_000
        }
        mutating func range(_ low: Float, _ high: Float) -> Float {
            low + (high - low) * unit()
        }
    }

    private func grid(_ rows: [String]) -> (width: Int, height: Int, cells: [UInt8]) {
        let width = rows[0].count
        var cells: [UInt8] = []
        for row in rows {
            for character in row {
                switch character {
                case "#": cells.append(255)
                case "$": cells.append(254)
                default: cells.append(0)
                }
            }
        }
        return (width, rows.count, cells)
    }

    private func cost(_ path: [SIMD2<Int32>], cells: [UInt8], width: Int) -> Double {
        var total = 0.0
        for index in 1..<max(1, path.count) {
            let a = path[index - 1], b = path[index]
            let dx = abs(Int(a.x) - Int(b.x)), dy = abs(Int(a.y) - Int(b.y))
            XCTAssertTrue(dx <= 1 && dy <= 1 && dx + dy > 0)
            let value = Double(cells[Int(b.y) * width + Int(b.x)])
            total += (dx + dy == 2 ? 2.0.squareRoot() : 1) * (1 + value / 16)
        }
        return total
    }

    private func assertNoCornerCutting(_ path: [SIMD2<Int32>], cells: [UInt8], width: Int) {
        for index in 1..<max(1, path.count) {
            let a = path[index - 1], b = path[index]
            XCTAssertNotEqual(cells[Int(b.y) * width + Int(b.x)], 255)
            if a.x != b.x && a.y != b.y {
                XCTAssertNotEqual(cells[Int(a.y) * width + Int(b.x)], 255)
                XCTAssertNotEqual(cells[Int(b.y) * width + Int(a.x)], 255)
            }
        }
    }

    func testStraightRunsAndTurnsMatchStepwiseSmoothing() {
        let finder = LoomGridPathfinder()
        let width = 64
        var cells = [UInt8](repeating: 0, count: width * width)
        for y in 0..<48 { cells[y * width + 32] = 255 }
        for y in 22..<64 { cells[y * width + 50] = 255 }
        let targets: [SIMD2<Int32>] = [[0, 63], [31, 31], [63, 63], [63, 0]]
        for target in targets {
            for diagonal in [false, true] {
                var raw: [SIMD2<Int32>] = []
                XCTAssertTrue(finder.findPath(width: width, height: width, blocked: cells, from: .zero, to: target, diagonal: diagonal, into: &raw))
                let expanded = finder.lastExpanded
                var expected: [SIMD2<Int32>] = [.zero]
                for i in 2..<raw.count {
                    if !LoomGridPathfinder.lineIsClear(width: width, height: width, blocked: cells, from: expected.last!, to: raw[i]) {
                        expected.append(raw[i - 1])
                    }
                }
                expected.append(target)
                XCTAssertTrue(finder.findPath(width: width, height: width, blocked: cells, from: .zero, to: target, diagonal: diagonal, smooth: true, into: &raw))
                XCTAssertEqual(raw, expected)
                XCTAssertEqual(finder.lastExpanded, expanded)
            }
        }
    }

    func testGridStraightLine() {
        let finder = LoomGridPathfinder()
        var path: [SIMD2<Int32>] = []
        let cells = [UInt8](repeating: 0, count: 10)
        XCTAssertTrue(finder.findPath(width: 10, height: 1, blocked: cells, from: [0, 0], to: [9, 0], into: &path))
        XCTAssertEqual(path, (0..<10).map { SIMD2<Int32>(Int32($0), 0) })
        XCTAssertTrue(finder.findPath(width: 10, height: 1, blocked: cells, from: [0, 0], to: [9, 0], smooth: true, into: &path))
        XCTAssertEqual(path, [[0, 0], [9, 0]])
        XCTAssertTrue(finder.findPath(width: 10, height: 1, blocked: cells, from: [3, 0], to: [3, 0], into: &path))
        XCTAssertEqual(path, [[3, 0]])
    }

    func testGridAroundWallExactLengths() {
        let map = grid([
            "..#..",
            "..#..",
            "..#..",
            "..#..",
            ".....",
        ])
        let finder = LoomGridPathfinder()
        var path: [SIMD2<Int32>] = []
        XCTAssertTrue(finder.findPath(width: map.width, height: map.height, blocked: map.cells, from: [0, 0], to: [4, 0], diagonal: false, into: &path))
        XCTAssertEqual(path.first, [0, 0])
        XCTAssertEqual(path.last, [4, 0])
        XCTAssertEqual(path.count, 13)
        XCTAssertEqual(cost(path, cells: map.cells, width: map.width), 12, accuracy: 1e-6)
        for index in 1..<path.count {
            XCTAssertEqual(abs(path[index].x - path[index - 1].x) + abs(path[index].y - path[index - 1].y), 1)
        }
        XCTAssertTrue(finder.findPath(width: map.width, height: map.height, blocked: map.cells, from: [0, 0], to: [4, 0], diagonal: true, into: &path))
        XCTAssertEqual(cost(path, cells: map.cells, width: map.width), 8 + 2 * 2.0.squareRoot(), accuracy: 1e-5)
        assertNoCornerCutting(path, cells: map.cells, width: map.width)
    }

    func testGridNoCornerCutting() {
        let map = grid([
            ".#",
            "#.",
        ])
        let finder = LoomGridPathfinder()
        var path: [SIMD2<Int32>] = []
        XCTAssertFalse(finder.findPath(width: 2, height: 2, blocked: map.cells, from: [0, 0], to: [1, 1], into: &path))
        XCTAssertTrue(path.isEmpty)
        let open = grid([
            "...",
            ".#.",
            "...",
        ])
        XCTAssertTrue(finder.findPath(width: 3, height: 3, blocked: open.cells, from: [0, 0], to: [2, 2], into: &path))
        assertNoCornerCutting(path, cells: open.cells, width: 3)
        XCTAssertEqual(cost(path, cells: open.cells, width: 3), 4, accuracy: 1e-6)
        XCTAssertTrue(finder.findPath(width: 3, height: 3, blocked: open.cells, from: [0, 0], to: [2, 2], smooth: true, into: &path))
        XCTAssertEqual(path.count, 3)
    }

    func testGridUnreachable() {
        let map = grid([
            "..#..",
            "..#..",
            "..#..",
        ])
        let finder = LoomGridPathfinder()
        var path: [SIMD2<Int32>] = [[7, 7]]
        XCTAssertFalse(finder.findPath(width: map.width, height: map.height, blocked: map.cells, from: [0, 0], to: [4, 2], into: &path))
        XCTAssertTrue(path.isEmpty)
    }

    func testGridBlockedOrOutsideEndpoints() {
        let map = grid([
            ".#.",
            "...",
        ])
        let finder = LoomGridPathfinder()
        var path: [SIMD2<Int32>] = []
        XCTAssertFalse(finder.findPath(width: 3, height: 2, blocked: map.cells, from: [1, 0], to: [2, 1], into: &path))
        XCTAssertFalse(finder.findPath(width: 3, height: 2, blocked: map.cells, from: [0, 0], to: [1, 0], into: &path))
        XCTAssertFalse(finder.findPath(width: 3, height: 2, blocked: map.cells, from: [-1, 0], to: [2, 1], into: &path))
        XCTAssertFalse(finder.findPath(width: 3, height: 2, blocked: map.cells, from: [0, 0], to: [3, 1], into: &path))
        XCTAssertFalse(finder.findPath(width: 3, height: 2, blocked: map.cells, from: [0, 0], to: [2, 2], into: &path))
        XCTAssertFalse(finder.findPath(width: 4, height: 2, blocked: map.cells, from: [0, 0], to: [2, 1], into: &path))
        XCTAssertFalse(finder.findPath(width: 0, height: 2, blocked: map.cells, from: [0, 0], to: [0, 0], into: &path))
        XCTAssertFalse(finder.findPath(width: -3, height: -2, blocked: map.cells, from: [0, 0], to: [0, 0], into: &path))
        XCTAssertFalse(finder.findPath(width: Int.max, height: Int.max, blocked: map.cells, from: [0, 0], to: [0, 0], into: &path))
        XCTAssertFalse(finder.findPath(width: 1 << 21, height: 1, blocked: map.cells, from: [0, 0], to: [0, 0], into: &path))
        XCTAssertTrue(path.isEmpty)
    }

    func testGridCostsSteerAroundExpensiveCells() {
        let map = grid([
            ".......",
            ".$$$$$.",
            ".......",
        ])
        let finder = LoomGridPathfinder()
        var path: [SIMD2<Int32>] = []
        for diagonal in [false, true] {
            XCTAssertTrue(finder.findPath(width: map.width, height: map.height, blocked: map.cells, from: [0, 1], to: [6, 1], diagonal: diagonal, into: &path))
            for point in path {
                XCTAssertEqual(map.cells[Int(point.y) * map.width + Int(point.x)], 0)
            }
        }
        var cheap = map.cells
        for index in cheap.indices where cheap[index] == 254 { cheap[index] = 2 }
        XCTAssertTrue(finder.findPath(width: map.width, height: map.height, blocked: cheap, from: [0, 1], to: [6, 1], diagonal: false, into: &path))
        XCTAssertEqual(path.count, 7)
    }

    func testGridSmoothingReducesWaypointsAndKeepsSegmentsClear() {
        var rows = [String](repeating: String(repeating: ".", count: 30), count: 30)
        for y in 0..<24 {
            var row = Array(rows[y])
            row[10] = "#"
            rows[y] = String(row)
        }
        for y in 6..<30 {
            var row = Array(rows[y])
            row[20] = "#"
            rows[y] = String(row)
        }
        let map = grid(rows)
        let finder = LoomGridPathfinder()
        var raw: [SIMD2<Int32>] = []
        var smooth: [SIMD2<Int32>] = []
        for diagonal in [false, true] {
            XCTAssertTrue(finder.findPath(width: 30, height: 30, blocked: map.cells, from: [0, 0], to: [29, 29], diagonal: diagonal, smooth: false, into: &raw))
            XCTAssertTrue(finder.findPath(width: 30, height: 30, blocked: map.cells, from: [0, 0], to: [29, 29], diagonal: diagonal, smooth: true, into: &smooth))
            XCTAssertLessThan(smooth.count, raw.count)
            XCTAssertLessThanOrEqual(smooth.count, 6)
            XCTAssertEqual(smooth.first, [0, 0])
            XCTAssertEqual(smooth.last, [29, 29])
            for index in 1..<smooth.count {
                let a = smooth[index - 1], b = smooth[index]
                XCTAssertTrue(LoomGridPathfinder.lineIsClear(width: 30, height: 30, blocked: map.cells, from: a, to: b))
                let start = SIMD2<Double>(Double(a.x) + 0.5, Double(a.y) + 0.5)
                let end = SIMD2<Double>(Double(b.x) + 0.5, Double(b.y) + 0.5)
                for sample in 0...2000 {
                    let point = start + (end - start) * (Double(sample) / 2000)
                    let x = Int(point.x.rounded(.down)), y = Int(point.y.rounded(.down))
                    XCTAssertNotEqual(map.cells[y * 30 + x], 255)
                }
            }
        }
    }

    func testGridLineOfSightCornerRule() {
        let map = grid([
            ".#",
            "..",
        ])
        XCTAssertFalse(LoomGridPathfinder.lineIsClear(width: 2, height: 2, blocked: map.cells, from: [0, 0], to: [1, 1]))
        XCTAssertFalse(LoomGridPathfinder.lineIsClear(width: 2, height: 2, blocked: map.cells, from: [0, 1], to: [1, 0]))
        let open = grid([
            "..",
            "..",
        ])
        XCTAssertTrue(LoomGridPathfinder.lineIsClear(width: 2, height: 2, blocked: open.cells, from: [0, 0], to: [1, 1]))
    }

    func testGridHorizontalLineOfSightUsesOnlyItsInclusiveSpan() {
        let map = grid([
            "#####",
            ".$.#.",
            "#####",
        ])
        func clear(_ from: SIMD2<Int32>, _ to: SIMD2<Int32>) -> Bool {
            LoomGridPathfinder.lineIsClear(width: map.width, height: map.height, blocked: map.cells, from: from, to: to)
        }

        XCTAssertTrue(clear([0, 1], [2, 1]))
        XCTAssertTrue(clear([2, 1], [0, 1]))
        XCTAssertFalse(clear([2, 1], [4, 1]))
        XCTAssertFalse(clear([4, 1], [3, 1]))
        XCTAssertFalse(clear([3, 1], [3, 1]))
        XCTAssertTrue(clear([4, 1], [4, 1]))
    }

    func testGridVerticalLineOfSightUsesColumnStrideAndInclusiveEndpoints() {
        let map = grid([
            "##...#",
            "##$###",
            "##.###",
            "######",
        ])
        func clear(_ from: SIMD2<Int32>, _ to: SIMD2<Int32>) -> Bool {
            LoomGridPathfinder.lineIsClear(width: map.width, height: map.height, blocked: map.cells, from: from, to: to)
        }

        XCTAssertTrue(clear([2, 0], [2, 2]))
        XCTAssertTrue(clear([2, 2], [2, 0]))
        XCTAssertFalse(clear([2, 0], [2, 3]))
        XCTAssertFalse(clear([2, 3], [2, 0]))
        XCTAssertTrue(clear([2, 1], [2, 1]))
        XCTAssertFalse(clear([2, 3], [2, 3]))
        XCTAssertFalse(clear([2, -1], [2, 2]))
        XCTAssertFalse(clear([2, 2], [2, 4]))
        XCTAssertFalse(clear([6, 0], [6, 2]))
    }

    func testGridMaxExpandedCutOff() {
        let cells = [UInt8](repeating: 0, count: 100 * 100)
        let finder = LoomGridPathfinder()
        var path: [SIMD2<Int32>] = []
        XCTAssertFalse(finder.findPath(width: 100, height: 100, blocked: cells, from: [0, 0], to: [99, 99], maxExpanded: 10, into: &path))
        XCTAssertTrue(path.isEmpty)
        XCTAssertLessThanOrEqual(finder.lastExpanded, 11)
        XCTAssertTrue(finder.findPath(width: 100, height: 100, blocked: cells, from: [0, 0], to: [99, 99], into: &path))
        XCTAssertEqual(path.count, 100)
        XCTAssertGreaterThan(finder.lastExpanded, 0)
    }

    private func maze(size: Int, seed: UInt64) -> [UInt8] {
        var random = Random(state: seed)
        var cells = [UInt8](repeating: 0, count: size * size)
        for index in cells.indices {
            let roll = random.next() % 100
            if roll < 28 {
                cells[index] = 255
            } else if roll < 35 {
                cells[index] = UInt8(random.next() % 200)
            }
        }
        cells[0] = 0
        cells[size * size - 1] = 0
        return cells
    }

    func testGridDeterminism() {
        let cells = maze(size: 64, seed: 7)
        let first = LoomGridPathfinder(), second = LoomGridPathfinder()
        var a: [SIMD2<Int32>] = [], b: [SIMD2<Int32>] = [], c: [SIMD2<Int32>] = []
        let foundA = first.findPath(width: 64, height: 64, blocked: cells, from: [0, 0], to: [63, 63], into: &a)
        let foundB = first.findPath(width: 64, height: 64, blocked: cells, from: [0, 0], to: [63, 63], into: &b)
        let foundC = second.findPath(width: 64, height: 64, blocked: cells, from: [0, 0], to: [63, 63], into: &c)
        XCTAssertEqual(foundA, foundB)
        XCTAssertEqual(foundA, foundC)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a, c)
    }

    func testGridScratchCapacitiesStableAfterWarmUp() {
        let cells = maze(size: 128, seed: 11)
        let finder = LoomGridPathfinder()
        var path: [SIMD2<Int32>] = []
        _ = finder.findPath(width: 128, height: 128, blocked: cells, from: [0, 0], to: [127, 127], smooth: true, into: &path)
        let capacities = finder.scratchCapacities
        let pathCapacity = path.capacity
        for _ in 0..<100 {
            _ = finder.findPath(width: 128, height: 128, blocked: cells, from: [0, 0], to: [127, 127], smooth: true, into: &path)
            XCTAssertEqual(finder.scratchCapacities, capacities)
            XCTAssertEqual(path.capacity, pathCapacity)
        }
        _ = finder.findPath(width: 16, height: 16, blocked: cells, from: [0, 0], to: [15, 15], into: &path)
        XCTAssertEqual(finder.scratchCapacities, capacities)
    }

    func testGridPerformanceMaze256() {
        let size = 256
        var seed: UInt64 = 3
        var cells = maze(size: size, seed: seed)
        let finder = LoomGridPathfinder()
        var path: [SIMD2<Int32>] = []
        while !finder.findPath(width: size, height: size, blocked: cells, from: [0, 0], to: [255, 255], into: &path) {
            seed += 1
            cells = maze(size: size, seed: seed)
        }
        var times: [Double] = []
        for _ in 0..<100 {
            let start = DispatchTime.now().uptimeNanoseconds
            _ = finder.findPath(width: size, height: size, blocked: cells, from: [0, 0], to: [255, 255], diagonal: true, smooth: false, maxExpanded: LoomGridPathfinder.maxCells, into: &path)
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
        }
        times.sort()
        print("LoomGridPathfinder 256x256 maze median \(times[50]) ms, expanded \(finder.lastExpanded), path \(path.count)")
        XCTAssertFalse(path.isEmpty)
    }

    private func square(_ x: Float, _ z: Float, _ size: Float = 1, y: Float = 0) -> [SIMD3<Float>] {
        [SIMD3(x, y, z), SIMD3(x + size, y, z), SIMD3(x + size, y, z + size), SIMD3(x, y, z + size)]
    }

    private func rect(_ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float, y: Float = 0) -> [SIMD3<Float>] {
        [SIMD3(x0, y, z0), SIMD3(x0, y, z1), SIMD3(x1, y, z1), SIMD3(x1, y, z0)]
    }

    private func assertOnMesh(_ mesh: LoomNavMesh, _ path: [SIMD3<Float>], file: StaticString = #filePath, line: UInt = #line) {
        for point in path {
            XCTAssertNotNil(mesh.polygon(at: point, maxDistance: 1e-3), "\(point)", file: file, line: line)
        }
    }

    private func assertClose(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ tolerance: Float = 1e-4, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(simd_distance(a, b), tolerance, "\(a) vs \(b)", file: file, line: line)
    }

    func testNavMeshGridOfTiles() {
        var polygons: [[SIMD3<Float>]] = []
        for z in 0..<3 {
            for x in 0..<3 {
                polygons.append(square(Float(x), Float(z)))
            }
        }
        let mesh = LoomNavMesh(polygons: polygons)
        XCTAssertEqual(mesh.polygonCount, 9)
        XCTAssertEqual(mesh.portalCount, 12)
        var path: [SIMD3<Float>] = []
        XCTAssertTrue(mesh.findPath(from: [0.5, 0, 0.5], to: [2.5, 0, 2.5], into: &path))
        XCTAssertEqual(path.count, 2)
        assertClose(path[0], [0.5, 0, 0.5])
        assertClose(path[1], [2.5, 0, 2.5])
        XCTAssertTrue(mesh.findPath(from: [0.2, 0, 0.3], to: [0.7, 0, 0.6], into: &path))
        XCTAssertEqual(path.count, 2)
        assertClose(mesh.centroid(4), [1.5, 0, 1.5])
    }

    func testNavMeshRampBetweenPlatforms() {
        let low = rect(0, 0, 2, 2, y: 0)
        let ramp = [SIMD3<Float>(2, 0, 1.5), SIMD3<Float>(4, 1, 1.5), SIMD3<Float>(4, 1, 2), SIMD3<Float>(2, 0, 2)]
        let high = rect(4, 0, 6, 2, y: 1)
        let mesh = LoomNavMesh(polygons: [low, ramp, high])
        XCTAssertEqual(mesh.polygonCount, 3)
        XCTAssertEqual(mesh.portalCount, 2)
        var path: [SIMD3<Float>] = []
        XCTAssertTrue(mesh.findPath(from: [1, 0, 0.2], to: [5, 1, 0.2], into: &path))
        XCTAssertEqual(path.count, 4)
        assertClose(path[0], [1, 0, 0.2])
        assertClose(path[1], [2, 0, 1.5])
        assertClose(path[2], [4, 1, 1.5])
        assertClose(path[3], [5, 1, 0.2])
        assertOnMesh(mesh, path)
        XCTAssertTrue(mesh.findPath(from: [1, 0, 1.75], to: [5, 1, 1.75], into: &path))
        assertOnMesh(mesh, path)
        XCTAssertEqual(path.last?.y ?? 0, 1, accuracy: 1e-4)
        XCTAssertTrue(mesh.findPath(from: [0.5, 5, 1.8], to: [3, 0.6, 1.8], into: &path))
        assertOnMesh(mesh, path)
        assertClose(path[path.count - 1], mesh.nearest([3, 0.6, 1.8])!.point)
        XCTAssertEqual(mesh.polygon(at: path[path.count - 1], maxDistance: 1e-3), 1)
    }

    func testNavMeshTJunctionConnects() {
        let big = rect(0, 0, 2, 2)
        let top = rect(2, 0, 3, 1)
        let bottom = rect(2, 1, 3, 2)
        let mesh = LoomNavMesh(polygons: [big, top, bottom])
        XCTAssertEqual(mesh.portalCount, 3)
        var path: [SIMD3<Float>] = []
        XCTAssertTrue(mesh.findPath(from: [0.5, 0, 0.5], to: [2.5, 0, 1.5], into: &path))
        assertClose(path.first!, [0.5, 0, 0.5])
        assertClose(path.last!, [2.5, 0, 1.5])
    }

    func testNavMeshGapDoesNotConnect() {
        let mesh = LoomNavMesh(polygons: [rect(0, 0, 1, 1), rect(1.05, 0, 2, 1)])
        XCTAssertEqual(mesh.portalCount, 0)
        var path: [SIMD3<Float>] = []
        XCTAssertFalse(mesh.findPath(from: [0.5, 0, 0.5], to: [1.5, 0, 0.5], into: &path))
        XCTAssertTrue(path.isEmpty)
        let welded = LoomNavMesh(polygons: [rect(0, 0, 1, 1), rect(1.005, 0, 2, 1)])
        XCTAssertEqual(welded.portalCount, 1)
    }

    func testNavMeshRoutesBetweenConnectedPolygonsOnly() {
        let tiles = (0..<32).map { x in rect(Float(x), 0, Float(x + 1), 1) }
        let upper = rect(0, 0, 32, 1, y: 2)
        let mesh = LoomNavMesh(polygons: tiles + [upper])
        var path: [SIMD3<Float>] = []
        let start = SIMD3<Float>(0.5, 0, 0.5), goal = SIMD3<Float>(31.5, 0, 0.5)
        XCTAssertTrue(mesh.findPath(from: start, to: goal, into: &path))
        XCTAssertEqual(path.first, start)
        XCTAssertEqual(path.last, goal)
        XCTAssertFalse(mesh.findPath(from: start, to: SIMD3(31.5, 2, 0.5), into: &path))
        XCTAssertTrue(path.isEmpty)
        XCTAssertTrue(mesh.findPath(from: goal, to: start, into: &path))
        XCTAssertEqual(path.first, goal)
        XCTAssertEqual(path.last, start)
    }

    func testNavMeshStepHeightAgainstClimb() {
        let lowStep = LoomNavMesh(polygons: [rect(0, 0, 1, 1), rect(1, 0, 2, 1, y: 0.3)])
        XCTAssertEqual(lowStep.portalCount, 1)
        var path: [SIMD3<Float>] = []
        XCTAssertTrue(lowStep.findPath(from: [0.5, 0, 0.5], to: [1.5, 0.3, 0.5], into: &path))
        assertOnMesh(lowStep, path)
        let highStep = LoomNavMesh(polygons: [rect(0, 0, 1, 1), rect(1, 0, 2, 1, y: 0.5)])
        XCTAssertEqual(highStep.portalCount, 0)
        XCTAssertFalse(highStep.findPath(from: [0.5, 0, 0.5], to: [1.5, 0.5, 0.5], into: &path))
    }

    func testNavMeshUCorridorFunnelCorners() {
        let left = rect(0, 0, 1, 3)
        let bottom = rect(0, 3, 3, 4)
        let right = rect(2, 0, 3, 3)
        for polygons in [[left, bottom, right], [Array(left.reversed()), bottom, Array(right.reversed())]] {
            let mesh = LoomNavMesh(polygons: polygons)
            XCTAssertEqual(mesh.portalCount, 2)
            var path: [SIMD3<Float>] = []
            XCTAssertTrue(mesh.findPath(from: [0.5, 0, 0.5], to: [2.5, 0, 0.5], into: &path))
            XCTAssertEqual(path.count, 4)
            guard path.count == 4 else { continue }
            assertClose(path[0], [0.5, 0, 0.5])
            assertClose(path[1], [1, 0, 3])
            assertClose(path[2], [2, 0, 3])
            assertClose(path[3], [2.5, 0, 0.5])
            XCTAssertTrue(mesh.findPath(from: [2.5, 0, 0.5], to: [0.5, 0, 0.5], into: &path))
            XCTAssertEqual(path.count, 4)
            guard path.count == 4 else { continue }
            assertClose(path[1], [2, 0, 3])
            assertClose(path[2], [1, 0, 3])
        }
    }

    func testNavMeshNearestAndPolygonLookup() {
        let mesh = LoomNavMesh(polygons: [rect(0, 0, 1, 1), rect(1, 0, 2, 1), rect(0, 0, 1, 1, y: 3)])
        XCTAssertEqual(mesh.polygon(at: [0.5, 0.1, 0.5]), 0)
        XCTAssertEqual(mesh.polygon(at: [0.5, 2.8, 0.5]), 2)
        XCTAssertEqual(mesh.polygon(at: [1.5, 0, 0.5]), 1)
        XCTAssertNil(mesh.polygon(at: [0.5, 1.5, 0.5], maxDistance: 1))
        XCTAssertNil(mesh.polygon(at: [5, 0, 5]))
        XCTAssertNil(mesh.polygon(at: [-1, 0, 0.5]))
        let onMesh = mesh.nearest([1.5, 0.2, 0.5])
        XCTAssertEqual(onMesh?.polygon, 1)
        assertClose(onMesh!.point, [1.5, 0, 0.5])
        let outside = mesh.nearest([4, 0, 0.5])
        XCTAssertEqual(outside?.polygon, 1)
        assertClose(outside!.point, [2, 0, 0.5])
        let far = mesh.nearest([100, 0, -50])
        XCTAssertEqual(far?.polygon, 1)
        assertClose(far!.point, [2, 0, 0])
        XCTAssertNil(mesh.nearest([4, 0, 0.5], maxDistance: 1))
        XCTAssertNil(mesh.nearest([.nan, 0, 0]))
        let upper = mesh.nearest([0.5, 2.6, 0.5])
        XCTAssertEqual(upper?.polygon, 2)
    }

    func testNavMeshDegenerateInputs() {
        let nan = Float.nan
        let cases: [[[SIMD3<Float>]]] = [
            [],
            [[]],
            [[SIMD3(0, 0, 0)]],
            [[SIMD3(0, 0, 0), SIMD3(1, 0, 0)]],
            [[SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(2, 0, 0)]],
            [[SIMD3(0, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 1, 1)]],
            [[SIMD3(nan, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 0, 1)]],
            [[SIMD3(.infinity, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 0, 1)]],
            [[SIMD3(0, 0, 0), SIMD3(0, 0, 0), SIMD3(0, 0, 0)]],
            [(0..<17).map { index in SIMD3(cos(Float(index) * 0.3), 0, sin(Float(index) * 0.3)) }],
            [Array([SIMD3<Float>(0, 0, 0), SIMD3(2, 0, 0), SIMD3(1, 0, 0.5), SIMD3(2, 0, 2), SIMD3(0, 0, 2)].reversed())],
            [[SIMD3(-1e30, 0, 0), SIMD3(1e30, 0, 0), SIMD3(0, 0, 1e30)]],
            [square(0, 0), square(0, 0), square(0, 0)],
        ]
        for polygons in cases {
            let mesh = LoomNavMesh(polygons: polygons, climb: .nan, weld: -.infinity)
            XCTAssertEqual(mesh.polygonCount <= 3, true)
            var path: [SIMD3<Float>] = []
            _ = mesh.findPath(from: [0, 0, 0], to: [1, 0, 1], into: &path)
            _ = mesh.findPath(from: [nan, 0, 0], to: [1, 0, 1], into: &path)
            _ = mesh.nearest([0.5, 0, 0.5])
            _ = mesh.polygon(at: [0.5, 0, 0.5])
            _ = mesh.centroid(-1)
            _ = mesh.centroid(1000)
        }
        XCTAssertEqual(LoomNavMesh(polygons: []).polygonCount, 0)
        XCTAssertEqual(LoomNavMesh(polygons: [[SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(2, 0, 0)]]).polygonCount, 0)
        let many = (0..<5000).map { index in square(Float(index % 100), Float(index / 100)) }
        XCTAssertEqual(LoomNavMesh(polygons: many).polygonCount, LoomNavMesh.maxPolygons)
    }

    func testNavMeshScratchCapacitiesStableAfterWarmUp() {
        var polygons: [[SIMD3<Float>]] = []
        for z in 0..<20 {
            for x in 0..<20 where !(x == 10 && z < 15) {
                polygons.append(square(Float(x), Float(z)))
            }
        }
        let mesh = LoomNavMesh(polygons: polygons)
        var path: [SIMD3<Float>] = []
        XCTAssertTrue(mesh.findPath(from: [0.5, 0, 0.5], to: [19.5, 0, 0.5], into: &path))
        let capacities = mesh.scratchCapacities
        let pathCapacity = path.capacity
        for _ in 0..<100 {
            XCTAssertTrue(mesh.findPath(from: [0.5, 0, 0.5], to: [19.5, 0, 0.5], into: &path))
            XCTAssertEqual(mesh.scratchCapacities, capacities)
            XCTAssertEqual(path.capacity, pathCapacity)
        }
        XCTAssertTrue(path.contains { simd_distance($0, [10, 0, 15]) < 1e-4 }, "\(path)")
        XCTAssertTrue(path.contains { simd_distance($0, [11, 0, 15]) < 1e-4 }, "\(path)")
        assertOnMesh(mesh, path)
    }

    func testNavMeshFuzz() {
        var random = Random(state: 99)
        var path: [SIMD3<Float>] = []
        for _ in 0..<500 {
            var polygons: [[SIMD3<Float>]] = []
            let count = Int(random.next() % 40)
            let gridSnap = random.next() % 2 == 0
            for _ in 0..<count {
                let sides = Int(random.next() % 19)
                var center = SIMD3<Float>(random.range(-10, 10), random.range(-2, 2), random.range(-10, 10))
                if gridSnap { center = center.rounded(.down) }
                let radius = random.range(0, 3)
                let tilt = SIMD2<Float>(random.range(-0.6, 0.6), random.range(-0.6, 0.6))
                var points: [SIMD3<Float>] = []
                for side in 0..<sides {
                    let angle = Float(side) / Float(max(1, sides)) * 2 * .pi
                    var offset = SIMD3<Float>(cos(angle) * radius, 0, sin(angle) * radius)
                    if gridSnap {
                        offset = SIMD3<Float>(side % 4 < 2 ? 0 : 1, 0, (side + 1) % 4 < 2 ? 0 : 1)
                    }
                    offset.y = tilt.x * offset.x + tilt.y * offset.z
                    var point = center + offset
                    if random.next() % 200 == 0 { point.x = .nan }
                    points.append(point)
                }
                if random.next() % 2 == 0 { points.reverse() }
                polygons.append(points)
            }
            let mesh = LoomNavMesh(polygons: polygons, climb: random.range(0, 1), weld: random.range(0, 0.1))
            for _ in 0..<4 {
                let from = SIMD3<Float>(random.range(-14, 14), random.range(-3, 3), random.range(-14, 14))
                let to = SIMD3<Float>(random.range(-14, 14), random.range(-3, 3), random.range(-14, 14))
                let found = mesh.findPath(from: from, to: to, into: &path)
                if found {
                    guard let start = mesh.nearest(from), let goal = mesh.nearest(to) else {
                        XCTFail("path without endpoints")
                        continue
                    }
                    XCTAssertGreaterThanOrEqual(path.count, 2)
                    assertClose(path.first!, start.point)
                    assertClose(path.last!, goal.point)
                    for point in path {
                        XCTAssertTrue(point.x.isFinite && point.y.isFinite && point.z.isFinite)
                    }
                } else {
                    XCTAssertTrue(path.isEmpty)
                }
                _ = mesh.polygon(at: from)
                _ = mesh.nearest(to, maxDistance: random.range(0, 5))
            }
        }
    }
}
