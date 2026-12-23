@testable import Loom3D
import LoomCore
import LoomModelPayload
import LoomSIMD
import XCTest

final class ModelRigTests: XCTestCase {
    private func character(_ spec: RigSpec) throws -> (AnimationPlayer3D, CharacterRig3D) {
        let player = AnimationPlayer3D(asset: try Model3DAsset(id: "rig", payload: DemoRig3D.payload()))
        let rig = CharacterRig3D(spec: spec)
        player.rig = rig
        return (player, rig)
    }

    private func node(at position: F3 = .zero, speed: Float? = nil) -> RigNode3D {
        var instance = M4(diagonal: F4(1, 1, 1, 1))
        instance.columns.3 = F4(position, 1)
        return RigNode3D(instance: instance, position: position, speed: speed)
    }

    private func pose(_ player: AnimationPlayer3D, _ joint: String) throws -> M4 {
        let index = try XCTUnwrap(player.asset.skeleton?.jointIndex(named: joint))
        return player.globalPose[index]
    }

    private func height(_ player: AnimationPlayer3D, _ joint: String) throws -> Float { try pose(player, joint).columns.3.y }

    func testModelBuildsItsSkeletonClipsAndBounds() throws {
        let asset = try Model3DAsset(id: "rig", payload: DemoRig3D.payload())
        XCTAssertEqual(asset.skeleton?.joints.count, DemoRig3D.defs.count)
        XCTAssertEqual(asset.clips.map(\.name).sorted(), ["breathe", "idle", "jog", "walk"])
        XCTAssertEqual(asset.submeshes.count, 4)
        XCTAssertTrue(asset.submeshes.allSatisfy { $0.isSkinned && $0.triangles * 3 == $0.indices.count })
        XCTAssertThrowsError(try Model3DAsset(id: "broken", data: Data([1, 2, 3])))
    }

    private func trianglePlayer(
        positions: [Float] = [-1, -1, 0, 1, -1, 0, 1, 1, 0],
        joints: [ModelPreviewPayload.Joint], indices: [UInt16], weights: [Float],
        tracks: [ModelPreviewPayload.AnimationTrack], cards: [Float] = []
    ) throws -> AnimationPlayer3D {
        let mesh = ModelPreviewPayload.Mesh(
            positions: positions, normals: [], texcoords: [], indices: [0, 1, 2], material: -1,
            jointIndices: indices + indices + indices, jointWeights: weights + weights + weights, cards: cards
        )
        let asset = try Model3DAsset(id: "triangle", payload: .init(
            meshes: [mesh], materials: [], textures: [], skeleton: .init(joints: joints),
            animations: [.init(name: "move", duration: 1, tracks: tracks)]
        ))
        return AnimationPlayer3D(asset: asset)
    }

    private func trianglePositions(_ player: AnimationPlayer3D) -> [F3] {
        player.asset.submeshes[0].vertices.map { v in
            AnimationPlayer3D.skinPoint(
                F3(v.px, v.py, v.pz), normal: F3(0, 0, 1),
                joints: .init(v.j0, v.j1, v.j2, v.j3), weights: F4(v.w0, v.w1, v.w2, v.w3),
                skinMatrices: player.skinMatrices
            ).position
        }
    }

    func testSkinStartsInTheBindPoseBeforeAClipPlays() throws {
        var inverseBind = M3D.identity
        inverseBind.columns.3.x = -5
        let player = try trianglePlayer(
            positions: [4, -1, 0, 6, -1, 0, 6, 1, 0],
            joints: [
                .init(name: "root", parentIndex: -1, bindTranslation: F3(5, 0, 0)),
                .init(name: "part", parentIndex: 0, bindScale: .zero, inverseBindMatrix: inverseBind),
            ],
            indices: [1, 0, 0, 0], weights: [1, 0, 0, 0],
            tracks: [.init(jointIndex: 1, times: [0, 1], scales: [0, 0, 0, 1, 1, 1])]
        )
        XCTAssertEqual(trianglePositions(player), Array(repeating: F3(5, 0, 0), count: 3))
        let collapsed = try XCTUnwrap(player.asset.posedBounds(player.skinMatrices, hidden: []))
        XCTAssertEqual(collapsed.0, collapsed.1)
        player.play(clip: "move", loop: false, startTime: 1)
        player.evaluatePose()
        XCTAssertEqual(trianglePositions(player), [F3(4, -1, 0), F3(6, -1, 0), F3(6, 1, 0)])
    }

    func testAnimatedBoundsDoNotDependOnTheBindScale() throws {
        func player(_ scale: F3) throws -> AnimationPlayer3D {
            try trianglePlayer(
                joints: [.init(name: "moving", parentIndex: -1, bindScale: scale,
                               inverseBindMatrix: M4(diagonal: F4(1 / scale.x, 1 / scale.y, 1 / scale.z, 1)))],
                indices: [0, 0, 0, 0], weights: [1, 0, 0, 0],
                tracks: [.init(jointIndex: 0, times: [0, 1], translations: [0, 0, 0, 10, 0, 0])]
            )
        }
        let reference = try player(F3(repeating: 1)).asset
        for scale in [F3(repeating: 0.01), F3(repeating: 100), F3(-2, 0.25, 4)] {
            let scaled = try player(scale)
            XCTAssertLessThan(simd_length(scaled.asset.lo - reference.lo), 0.001)
            XCTAssertLessThan(simd_length(scaled.asset.hi - reference.hi), 0.001)
            scaled.play(clip: "move", loop: false, startTime: 1)
            scaled.evaluatePose()
            let vertex = trianglePositions(scaled)[1]
            XCTAssertEqual(vertex.x, 11, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(scaled.asset.hi.x + 0.001, vertex.x)
        }
    }

    func testAnimatedBoundsContainMixedSkinWeights() throws {
        let player = try trianglePlayer(
            joints: [.init(name: "base", parentIndex: -1), .init(name: "accent", parentIndex: 0)],
            indices: [0, 1, 0, 0], weights: [0.995, 0.005, 0, 0],
            tracks: [.init(jointIndex: 1, times: [0, 1], scales: [1, 1, 1, 500, -30, 2])]
        )
        player.play(clip: "move", loop: false)
        for t in [Float(0), 0.5, 1] {
            player.setTime(t)
            player.evaluatePose()
            for position in trianglePositions(player) {
                for axis in 0 ..< 3 {
                    XCTAssertGreaterThanOrEqual(position[axis] + 0.001, player.asset.lo[axis])
                    XCTAssertLessThanOrEqual(position[axis] - 0.001, player.asset.hi[axis])
                }
            }
        }
    }

    func testAnimatedBoundsSkipUnusedJointsButKeepPointInfluences() throws {
        let player = try trianglePlayer(
            positions: Array(repeating: 0, count: 9),
            joints: [
                .init(name: "parent", parentIndex: -1, bindTranslation: F3(100, 0, 0)),
                .init(name: "child", parentIndex: 0, bindTranslation: F3(-100, 0, 0)),
            ],
            indices: [1, 0, 0, 0], weights: [1, 0, 0, 0],
            tracks: [.init(jointIndex: 1, times: [0, 1], translations: [-100, 0, 0, -90, 0, 0])]
        )
        player.play(clip: "move", loop: false, startTime: 1)
        player.evaluatePose()
        XCTAssertEqual(trianglePositions(player), Array(repeating: F3(10, 0, 0), count: 3))
        XCTAssertEqual(player.asset.lo, .zero)
        XCTAssertEqual(player.asset.hi, F3(10, 0, 0))
    }

    func testAnimatedBoundsContainAcceptedSkinWeightTotals() throws {
        for origin: Float in [-1000, 1000] {
            var inverseBind = M4(diagonal: F4(0.01, 0.01, 0.01, 1))
            inverseBind.columns.3.x = -origin / 100
            for weight: Float in [0.99, 1.01] {
                let player = try trianglePlayer(
                    positions: [origin - 1, -1, 0, origin + 1, -1, 0, origin + 1, 1, 0],
                    joints: [.init(name: "moving", parentIndex: -1, bindTranslation: F3(origin, 0, 0),
                                   bindScale: F3(repeating: 100), inverseBindMatrix: inverseBind)],
                    indices: [0, 0, 0, 0], weights: [weight, 0, 0, 0],
                    tracks: [.init(jointIndex: 0, times: [0, 1], translations: [origin, 0, 0, origin + 10, 0, 0])]
                )
                player.play(clip: "move", loop: false)
                for time: Float in [0, 1] {
                    player.setTime(time)
                    player.evaluatePose()
                    let points = trianglePositions(player)
                    XCTAssertEqual(points[1].x, (origin + 1 + 10 * time) * weight, accuracy: 0.001)
                    XCTAssertGreaterThanOrEqual(points[0].x + 0.001, player.asset.lo.x)
                    XCTAssertLessThanOrEqual(points[1].x - 0.001, player.asset.hi.x)
                }
            }
        }
        let mesh = ModelPreviewPayload.Mesh(
            positions: [-1, -1, 0, 1, -1, 0, 1, 1, 0], normals: [], texcoords: [], indices: [0, 1, 2], material: -1
        )
        let asset = try Model3DAsset(id: "static", payload: .init(meshes: [mesh], materials: [], textures: []))
        XCTAssertEqual(asset.lo, F3(-1, -1, 0))
        XCTAssertEqual(asset.hi, F3(1, 1, 0))
    }

    func testAnimatedBoundsKeepTheReachOfSkinnedCards() throws {
        let player = try trianglePlayer(
            joints: [.init(name: "moving", parentIndex: -1, bindScale: F3(repeating: 100),
                           inverseBindMatrix: M4(diagonal: F4(0.01, 0.01, 0.01, 1)))],
            indices: [0, 0, 0, 0], weights: [1, 0, 0, 0],
            tracks: [.init(jointIndex: 0, times: [0, 1], translations: [0, 0, 0, 100, 0, 0])],
            cards: [0, 0, 3, 4, 0, 0]
        )
        player.play(clip: "move", loop: false, startTime: 1)
        player.evaluatePose()
        let position = trianglePositions(player)[1]
        let packed = player.asset.submeshes[0].vertices[1].pad0
        let dx = Float(Int16(truncatingIfNeeded: packed)) / 1024
        let dy = Float(Int16(truncatingIfNeeded: packed >> 16)) / 1024
        XCTAssertEqual(position.x, 101, accuracy: 0.001)
        XCTAssertEqual(F3(dx, dy, 0), F3(3, 4, 0))
        let right = F3(0.6, -0.8, 0), up = F3(0.8, 0.6, 0)
        for scale in [F3(repeating: 1), F3(2, 0.25, 3), F3(2, 0, 1)] {
            let world = M3D.transformBounds(M4(diagonal: F4(scale, 1)), player.asset.lo, player.asset.hi)
            let corner = position * scale + (right * dx + up * dy) * abs(scale.x)
            XCTAssertLessThanOrEqual(corner.x, world.1.x)
        }
    }

    func testMaterialNamesDropTheirCopyNumber() {
        XCTAssertEqual(ModelMaterial3D.key("Skin.001"), "skin")
        XCTAssertEqual(ModelMaterial3D.key(" Leather.12 "), "leather")
        XCTAssertEqual(ModelMaterial3D.key("v1.5a"), "v1.5a")
        XCTAssertEqual(ModelMaterial3D.key("stone."), "stone.")
    }

    func testUploadReleasesTheVertices() throws {
        final class Upload: ModelUpload3D {}
        let mesh = try XCTUnwrap(Model3DAsset(id: "rig", payload: DemoRig3D.payload()).submeshes.first)
        XCTAssertFalse(mesh.vertices.isEmpty)
        mesh.upload = Upload()
        XCTAssertTrue(mesh.vertices.isEmpty && mesh.indices.isEmpty)
        XCTAssertGreaterThan(mesh.triangles, 0)
    }

    func testFeetStandOnTheGroundUnderEachOfThem() throws {
        var spec = RigSpec()
        spec.footIK = RigFootIK(feet: ["foot_L", "foot_R"])
        let (player, rig) = try character(spec)
        player.play(clip: "idle", speed: 0)
        rig.probe = { x, _, _, _ in .init(height: x > 0 ? 0.2 : 0, normal: F3(0, 1, 0)) }
        rig.step(node: node(speed: 0), player: player, dt: 0, docClip: "idle")
        XCTAssertEqual(try height(player, "foot_L"), 0.2 + DemoRig3D.ankleHeight, accuracy: 0.01)
        XCTAssertEqual(try height(player, "foot_R"), DemoRig3D.ankleHeight, accuracy: 0.01)
        let hip = try pose(player, "thigh_L").columns.3, knee = try pose(player, "shin_L").columns.3
        XCTAssertEqual(simd_length(knee - hip), simd_length(F3(0, 0.42, -0.01)), accuracy: 1e-3)
        XCTAssertGreaterThan(knee.z, 0.02)
    }

    func testHeadTurnsToTheTargetAndStopsAtItsLimit() throws {
        func yaw(_ target: F3) throws -> Float {
            var spec = RigSpec()
            spec.lookAt = RigLookAt(point: target, joints: ["head", "neck", "spine_3"], smoothing: 0)
            let (player, rig) = try character(spec)
            player.play(clip: "idle", speed: 0)
            rig.lookTarget = target
            rig.step(node: node(speed: 0), player: player, dt: 0, docClip: "idle")
            let forward = try pose(player, "head").columns.2
            return atan2(forward.x, forward.z) * 180 / .pi
        }
        XCTAssertEqual(try yaw(F3(1.73, 1.65, 3)), 30, accuracy: 2)
        XCTAssertEqual(try yaw(F3(5, 1.65, 0.01)), 70, accuracy: 2)
    }

    func testLocomotionPicksTheClipFromTheMeasuredSpeed() throws {
        func run(at speed: Float) throws -> AnimationPlayer3D {
            var spec = RigSpec()
            spec.locomotion = RigLocomotion(walk: "walk", run: "jog", idle: "idle")
            let (player, rig) = try character(spec)
            for frame in 0 ..< 120 {
                rig.step(node: node(at: F3(0, 0, Float(frame) / 60 * speed)), player: player, dt: 1 / 60, docClip: nil)
                player.advance(dt: 1 / 60)
            }
            XCTAssertEqual(rig.speed, speed, accuracy: 0.05)
            return player
        }
        XCTAssertEqual(try run(at: 0).clipName, "idle")
        let walk = try run(at: DemoRig3D.walkSpeed)
        XCTAssertEqual(walk.clipName, "walk")
        XCTAssertEqual(walk.speed, 1, accuracy: 0.05)
    }

    func testSpringChainKeepsItsBoneLengths() throws {
        var spec = RigSpec()
        spec.springs = [RigSpring(joints: (1 ... 5).map { "scarf_\($0)" }, wind: F3(4, 0, 1))]
        let (player, rig) = try character(spec)
        player.play(clip: "idle")
        for frame in 0 ..< 90 {
            rig.step(node: node(at: F3(sin(Float(frame) / 9), 0, 0)), player: player, dt: 1 / 60, docClip: "idle")
            for link in 1 ..< 5 {
                let a = try pose(player, "scarf_\(link)").columns.3, b = try pose(player, "scarf_\(link + 1)").columns.3
                let bound = DemoRig3D.defs[DemoRig3D.index("scarf_\(link + 1)")].at - DemoRig3D.defs[DemoRig3D.index("scarf_\(link)")].at
                XCTAssertEqual(simd_length(b - a), simd_length(bound), accuracy: 1e-3)
            }
        }
    }

    func testTransformsUndoThemselves() {
        let transform = M3D.trs(F3(1, 2, 3), F3(0, 90, 0), F3(2, 1, 1))
        let corner = transform * F4(0.5, 0.5, 0.5, 1)
        for (actual, expected) in zip([corner.x, corner.y, corner.z], [Float(1.5), 2.5, 2]) { XCTAssertEqual(actual, expected, accuracy: 1e-5) }
        let back = transform.inverse * corner
        for (actual, expected) in zip([back.x, back.y, back.z, back.w], [Float(0.5), 0.5, 0.5, 1]) { XCTAssertEqual(actual, expected, accuracy: 1e-5) }
    }
}
