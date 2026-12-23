# Loom2D

How the Loom2D rigid-body engine runs `Physics { … }` containers: installation, the per-view runtime and clock, the solver, confetti particles, trust limits and the bench.
Read it when a physics document behaves or costs more than expected, or when you embed Loom2D in a host. The syntax (`Physics`, `.body`, `.joint`, `p2d.*`) is in the [physics](../Sources/LoomCompiler/Docs/physics.md) topic (`loomc docs physics`).

Related pages: [Physics in Loom](physics.md) (deformables, joint kinds, fields, events, queries), [Game core](game-core.md) (fixed-step loop, camera, tilemaps, sprites, platformer, pathfinding), [Loom3D physics](loom3d-physics.md) (the 3D solver).

## Example

```swift
import p2d
state cards = [["id": "a", "x": 30], ["id": "b", "x": 160]]
state hits = 0
state rests = 0
on collide(a, b, speed) { if speed > 400 { hits += 1 } }
on settle() { rests += 1 }

Physics(gravity: [0, 1600]) {
    for c in cards key c.id {
        Text(c.id).padding(14).frame(width: 150, height: 86).background(.accent).cornerRadius(16)
            .offset(x: c.x, y: 20).body(.dynamic, restitution: 0.25, drag: true).id(c.id)
    }
    Circle().frame(width: 44, height: 44).offset(x: 300, y: 300).body(.static)
}.frame(height: 560).fillWidth()
Button("Shake") { p2d.shake(900) }
```

Spawn a body by appending a row to the list a `for` draws, and remove it by removing the row. Celebrations need no bodies: `Physics { content }` plus `p2d.burst(x, y, count)` or `p2d.confetti(count)`.

## Installation and isolation

- `Loom2D` is its own SwiftPM target in this package. It depends on LoomCore, LoomUI, LoomGame, LoomDeformables and the C atomics in Loom2DAtomics, and no library target depends on it. A host that wants physics links it and calls `Loom2D.install()` once at launch; every document and the editor can then use physics.
- LoomCore knows only data: `PropKey.physics` (a `Physics` container is a `ZStack` with that property) and `PropKey.body`, both stored in `Style`'s rare box, plus the `p2d` library declaration. Its actions forward to `LoomStandardLibrary.pluginActions`, which stay empty until Loom2D installs them.
- LoomUI has one generic plugin point, `LoomPlugins.register { view, document in plugin? }`, shared with Loom3D (see "Composite transforms" in [loom3d.md](loom3d.md)). Documents that don't use physics pay almost nothing for it:
  - the factories run once per document load, and only when at least one is registered;
  - a view with no plugin pays one `isEmpty` check per update and per mouse event;
  - the renderer pays one optional check per `applyTransform` call. That pointer (the transform composer) is nil unless a plugin declares `needs: .transforms`; `LoomPhysicsPlugin` does only when the document has a `.body`, so a confetti-only `Physics` keeps stack culling.

## Runtime

- `LoomPhysicsPlugin` keeps one `P2World` per view. After every render it walks only the `Physics` container's subtree. It creates a body for each new element with `.body`, destroys bodies whose elements are gone, and moves static and kinematic bodies that the layout moved. Dynamic bodies own their position after creation.
- A body starts at its element's layout frame, plus `.offset` and `.rotation`. From then on its layer gets `transform = local · rotate(angle) · translate(body - layout centre)`, where `local` is the element's own scale, rotation3D and matrix, composed (and tweened) by `LoomView.composedTransform`. Frames, layout and contents never change, so there is no relayout and no repaint per frame. The renderer asks the plugin for the transform whenever it re-applies the element's geometry, so a re-render never snaps a body back.
- **Clock.** `LoomView.loomFrames`, the shared visible-only display link (no frames while hidden, occluded or minimised; at most 30 fps for untrusted documents). It runs a fixed 120 Hz step, at most 4 steps per frame (time beyond that is dropped), and interpolates between the last two steps. All awake bodies are written in one `CATransaction` with actions disabled. When every body is asleep it writes the final transforms, runs `on settle()` and unsubscribes, so an idle world costs no CPU. Actions, drags, new bodies and container resizes start the clock again.
- **Input.** `mouseDown` over a body with `drag: true` creates a mouse joint (6 Hz, damping 0.7, force 1000·m·g). A body with `onTap` gets the tap. Without either, `on tap(x, y)` gets the click in container coordinates (also when the document has `on drag`: a press on such a body that doesn't move runs `on tap` on release).
- **Events.** Begin-touch events go to `on collide(a, b, speed)` and sensor entries to `on sensor(sensor, visitor)`, at most 16 of each per frame, after the frame's transforms are written.
- **Joints** (`.joint(...)`, `PropKey.joint`, a list of records compiled from every `.joint` modifier of an element). After each render's body walk, the joints of bodies whose spec is new are built once every `to:` id resolves: a body, or an element with that id whose laid-out centre is recorded during the walk (ids are recorded only in documents that use joints). Removing a body destroys its own joints and those of bodies jointed to it, which are rebuilt when the target comes back. A world-anchored joint (no `to:`, or a non-body element) moves its anchor when the layout moves. Joints between two non-dynamic bodies are refused. A `.rope` with `links:` is n dynamic capsule links (category bit 31, so links don't collide with each other) pinned by revolute joints, plus a max-length rope from end to end so the chain can't stretch. It is drawn as one `CAShapeLayer` path behind the bodies, rebuilt only while a link is awake.
- **Scroll inertia.** When a scroll view that contains the container moves, every jointed dynamic body is shifted by `inertia · Δoffset` (at most 40 pt per event), so `Physics(inertia:)` makes hanging views wobble on fast scrolls.
- **Read-back.** `p2d.position/angle/positions` are sources. A watcher emits after the frame's transforms, at most every `everyMs` of the plugin's clock (the sum of frame times, so tests are deterministic), and once more on the frame the world settles; the runtime drops unchanged values, so a body at rest costs nothing. Values are rounded to 0.1 pt and 0.1°.
- **Queries.** `p2d.body`, `p2d.pointQuery` and `p2d.raycast` are pure library functions that read the world of the view whose mouse, key or frame event is running handlers.
- **Game input.** `on key(code, down)` / `on keyUp(code)` run before focus handling; a click in the container makes the view first responder when the document has key handlers. `on drag/drop` come from the plugin's own press tracking (bodies with `drag: true` through the mouse joint, other bodies and empty space by pointer). `on tick(dt)` runs at the end of a frame at most `Loom2D.maxTicksPerSecond` (15 / 30 / 60 by trust) times per second; a document with `on tick` keeps the clock running (the world itself still sleeps, so a step costs only the pair update).
- **Hit testing.** Points are mapped through the inverse of the body transform about the element's centre, so taps, press and hover states land on moved and rotated bodies. A view without plugins pays one nil check per walked element.

## Solver

The design follows Box2D v3, reimplemented in Swift (`Sources/Loom2D/Portable`). This folder holds the world, solver and queries, and the game rules for the camera, controllers and tile maps. It imports no Apple framework, and its tests also run on Linux and Windows. The plugin, sprite and tile layers, letters and confetti around it need LoomUI on macOS.

- **Storage.** Every buffer grows geometrically when a count first passes its capacity and is reused by every later step, so a world holds about what its peak contact count needs. Steps make no allocations once the world has reached its contact count (`testNoAllocationsPerStep`). Bodies are split into a hot `P2BodyState` (velocity, flags, delta position and rotation: 32 bytes, all the solver touches) and a cold `P2BodySim`. Shapes, contacts, constraints, joints, tree nodes and event lists live in `P2Buffer`s: contiguous arenas. There are no classes, ARC traffic or existentials in the step.
- **Broadphase.** Two dynamic AABB trees, one static and one moving, with fat AABBs (0.1 m margin, plus two steps of displacement on the side a moving body travels to). Only moved proxies query, and pairs persist in an open-addressing pair map. A moving proxy that leaves its fat box keeps its leaf: the leaf takes the new box and its ancestors grow to contain it. Every step the enlarged part of the moving tree is rebuilt top-down on one worker while the others run the narrowphase.
- **Narrowphase.** Circles; polygons with a radius cover rounded boxes, capsules (2 vertices) and segments. SAT with reference-face clipping and rounded-corner segment distance, speculative contacts (4 linear slops), and feature ids that carry warm-start impulses across steps.
- **Soft step.** Sub-steps (default 4), each running integrate velocities → warm start → solve with bias → integrate positions → relax, then a restitution pass (threshold 1 m/s). Friction, optional rolling resistance, and stiffer softness against static bodies. Contact hertz is 30 (capped at a quarter of the sub-step rate), damping ratio 10, push-out capped at 3 m/s.
- **Graph colouring.** Every step the touching awake contacts are coloured greedily in contact order: dynamic-vs-dynamic contacts take colours 0…19, contacts with a static or kinematic body take colours 1…23 (they don't claim the other body). Contacts that find no colour go to an overflow list solved serially. Within a colour no dynamic body appears twice, so its constraints can be solved in any order and on any thread with the same result.
- **Wide contact solver** (`Solver.swift`). Each colour is packed into bundles of 4 constraints in struct-of-arrays form (`SIMD4<Float>` per field). Two-point and one-point manifolds go into separate bundles, so circles don't pay for an empty second point. A kernel loads both bodies of 4 lanes as 16-byte rows, transposes them with lane shuffles, solves normal, friction and rolling resistance for 4 contacts with fused multiply-adds, transposes back and stores whole rows of dynamic bodies only.
- **Threads.** `P2WorkerPool.shared` owns a fixed pool (up to 6 threads, at most half the cores) that sleeps on semaphores between steps. A world with at least 512 bundles runs the whole solve as one job: each stage hands out blocks through an atomic counter and ends in a spin barrier; joints and overflow contacts run serially on the calling thread inside the colour stages. Collide (≥ 2048 contacts), finalize (≥ 1024 awake bodies), pair finding (≥ 256 moved proxies) and continuous sweeps (≥ 64 fast bodies) compute in parallel and apply their side effects serially in the original order. `P2WorldDef.workers` (default 4, clamped to 1…64) caps the threads per world; 1 turns them off.
- **Continuous collision.** After the step, a dynamic body that moved more than half its smallest extent is swept against static shapes by conservative advancement on GJK distance. A bullet is also swept against non-bullet dynamic bodies.
- **Sleep.** Union-find islands over touching contacts and joints between dynamic bodies. An island sleeps when all of its bodies have been slow (0.05 m/s) for 0.5 s. A touching contact or an action wakes it, and a moving kinematic body keeps the bodies that touch it or are joined to it awake. A kinematic body that starts to move, or any body that `setTransform` moves, wakes the bodies that touch it or are joined to it. A step with nothing awake returns after the pair update.
- **Joints.** Distance (rigid, spring, min/max), revolute (limit, motor), weld (soft linear and angular), mouse, motor, prismatic (limit, motor, spring) and wheel (spring, motor). All are soft constraints, solved in the same sub-step loop.
- **Queries.** `rayCastClosest` (circles, polygons, capsules, rounded polygons), `queryPoint`, `shapeCast` and `castBox`. The casts translate a fixed-orientation convex shape against the current body poses. They merge the obstacle and reflected cast edges in angular order and intersect the path with the resulting offset faces and circular corners. This handles shallow approaches and exact tangencies without a step limit. A nonzero sweep reports the earliest fraction in `[0, 1)`; initial overlap or separation within the linear slop counts as zero. Sensors are excluded. The platformer’s `castBox` also returns the surface normal and skips initial contact with one-way platforms.
- **Determinism.** A fixed order, no hashing of addresses, colours that never share a dynamic body, and parallel phases whose side effects apply serially. The same inputs give bit-identical results on any number of threads (`testDeterminism`, `testSameResultForAnyThreadCount`).

## Particles

`p2d.burst` and `p2d.confetti` (`Particles.swift`) are a UI effect, not rigid bodies:

- **Simulation.** Struct-of-arrays buffers (position, velocity, angle, spin, flutter phase, life, size, colour, shape), grown only when a burst needs more room. Each frame integrates gravity (the container's), air drag, a sideways sway, spin and a flip (the y axis scaled by the cosine of the phase, which reads as a piece turning in 3D). Pieces bounce once off the bottom edge when `bounds` is on and fade over their last 0.6 s.
- **Metal batcher.** One `CAMetalLayer` over the container. Every live piece is a 32-byte instance, and a frame is one instanced draw of a 4-vertex strip, with rectangles and circles anti-aliased in the fragment shader. The pipeline is compiled once per process. Instance buffers are triple-buffered behind a semaphore that never blocks: a frame with no free buffer is skipped. Drawables are capped at 24 MB in total by lowering the layer's scale for huge containers.
- **Drawable wait.** The time `nextDrawable` blocks (vsync) is reported as `stats.drawableWaitMs` and is not counted in the frame time, so the watchdog never pauses a world for waiting on the display.
- **Cost when idle.** The particles share the physics frame clock, which stops when the last piece has faded and every body sleeps. The layer, its drawables and its buffers are released at that moment.
- **Fallback.** Without a Metal device (or with `Loom2D.forceLayerParticles`), up to 300 pooled `CALayer`s draw the first 300 pieces.

## Limits

| Trust | Bodies and joints | Live particles | Clock |
|---|---|---|---|
| untrusted | 200 bodies, 100 joints | 300 | 30 fps, 15 ticks/s, read-back ≥ 100 ms |
| user | 1000 bodies, 1000 joints | 2000 | display rate, 30 ticks/s, read-back ≥ 16 ms |
| app | 4000 bodies, 4000 joints | 6000 | display rate, 60 ticks/s, read-back every frame allowed |

All trust levels also share these limits:

- at most 4 steps per frame, and at most 16 events of each kind per frame;
- parameters are clamped (density 0.001…1000, restitution 0…1.5, friction 0…10, speeds ±20000 pt/s, scale 1…1000);
- non-finite input is ignored;
- the solver refuses a body, shape or joint with a coordinate or parameter that is not finite or exceeds 10¹² in magnitude, a polygon of more than 256 input points (an accepted polygon keeps a convex hull of at most 8 vertices), and anything past a world's capacity (2²² shapes, 2²⁴ polygon vertex rows, 2²⁰ joints; no contact is created past 2²²). A refused create returns -1 and sets `P2World.lastAdmissionError`; an element whose body or shape is refused gets no body, and Debug and diagnostics builds record an `invalid input` diagnostic for it;
- a watchdog pauses the world, and drops its particles, after 30 consecutive frames over the frame budget (4 ms untrusted, 8 ms user, 12 ms app). It stays paused until the document changes its `Physics` arguments.

A view with an effect budget (`LoomView.effectBudget`; Telegram sets `LoomEffectBudget.plugin` on plugin pages, panels and tabs) runs physics only in one-shot runs, whatever its trust:

- a run ends by itself after 2 s of visible time, 240 solver steps or 240 ms of frame time, or after 8 frames in a row over 4 ms; the world then freezes (no steps, particles released) instead of pausing for good. Debug builds run the solver unoptimized (about 30–60× slower: 280 falling boxes take about 1 ms a frame in Release and 35–60 ms in Debug), so there the two frame-time limits are 16× larger (`LoomPhysicsPlugin.unoptimizedSlowdown`); the time, step, frame and size limits are the same;
- each run needs a user action handled by that view (`LoomRuntime.userActions` counts clicks, keys and commands; the plugin counts drags on bodies). The first run of a view is free, and a user action during a run starts a fresh run in its place. `LoomUserActionGate` holds the credit;
- at most 300 bodies, 100 joints, 300 live particles, 30 fps, a 120 Hz solver, 4 substeps, 4 steps per frame and `timeScale` ≤ 1;
- Core Animation emitters in the same view are one-shot (0.5 s of emission, lifetime ≤ 2 s, 300 particles per burst, 4 bursts per user action). `BoundedPhysicsTests` and `BoundedEmitterTests` cover both.

`PluginTests.testRandomBodySpecsNeverCrash` fuzzes the runtime values, and `Physics2DAdmissionFuzzTests` drives the solver and documents with extreme values and checks that every refused create reports a reason.

## Benchmarks and profiling

Static bodies skip mass and extent recomputation as shapes are attached. A tilemap chunk can add many shapes to one static body, so registration inserts each collider into the broad phase without walking the body's existing shapes.

```sh
LOOM_BENCH=1 swift build -c release --product loom2dbench && .build/release/loom2dbench
```

The scenes mirror Box2D's samples: large pyramid, many bodies, tumbler and joint grid. Options:

| Option | Effect |
|---|---|
| `--threads N` | Worker threads (default 1) |
| `--quick` | Shorter runs |
| `--only <name part>` | Run matching scenes only |
| `--steps N` | Steps per scene |
| `--repeat N` | Run each scene N times, for profiling |
| `--phases` | Per-phase ms from `P2World.profile` |
| `--trace N` | Awake bodies and contacts every N steps |
| `--memory` | Bytes per buffer |
| `--stats` | Touching and one-point contacts, bundles |

The table has avg, median, min, p95 and max ms, instructions per step (whole process, from `proc_pid_rusage`), allocations during timed steps and during their last half, bytes per body, and instructions per awake body-step. Instructions are the number to compare on a busy machine. When a scene falls asleep at a different step in two builds, compare instructions per awake body-step.

For readable profiles, build with debug info and a dSYM, then record with xctrace:

```sh
LOOM_BENCH=1 swift build -c release --product loom2dbench -Xswiftc -g
dsymutil .build/release/loom2dbench -o .build/release/loom2dbench.dSYM
xctrace record --template 'Time Profiler' --output pyr.trace --launch -- .build/release/loom2dbench --only "100 rows" --threads 1
```

Without the dSYM the release binary's frames stay unsymbolicated; with it, inlined frames appear too.

## Demos

The Demo gallery ([tools/demo.md](tools/demo.md)) has Loom2D pages for particles (**Particles**), joints and motors (**Joints and motors**), picking and hit tests (**Picking and hit tests**) and a many-body stress scene (**Stress: many bodies**), plus the deformable, field and game pages listed in [Physics in Loom](physics.md) and [Game core](game-core.md).

## Rules and pitfalls

- The host must call `Loom2D.install()`. Without it a `Physics` container is an ordinary `ZStack` and `p2d.*` actions do nothing.
- A dynamic body owns its pose once created: later `.offset` or `.rotation` changes don't move it. Use `p2d.place`, `p2d.velocity` or `p2d.reset()`. Static and kinematic bodies follow layout.
- Give bodies an `.id(...)`: events report `""` for bodies without one, and actions, joints and read-back sources address bodies by id.
- Elements with a zero-size frame don't become bodies, and bodies past the trust cap (200 / 1000 / 4000, or a lower `maxBodies:`) are silently not created. At most 16 `.joint` modifiers per element are used.
- Parameters outside their ranges are clamped and non-finite values ignored, without a diagnostic. A body the solver refuses ([Limits](#limits)) is not created; Debug and diagnostics builds record an `invalid input` diagnostic for it. A world over its frame budget for 30 frames is paused until its `Physics` arguments change.
- `on tick` keeps the frame clock running while the view is visible; set `paused:` when the game isn't running. `on tick` is capped at 15 / 30 / 60 calls per second by trust, so scale motion by `dt`. For deterministic game logic use `on fixedTick` ([Game core](game-core.md)).
- Read-back sources (`p2d.position`, `p2d.angle`, `p2d.positions`) cost a relayout of every view that reads the slot; prefer the pure `p2d.body(id)` query inside actions.
- Physics is in points with Y down; the solver works in metres through `scale:` (default 50 points per metre).
