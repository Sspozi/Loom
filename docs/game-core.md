# Game core

The building blocks for games in 2D and 3D: the fixed-step loop, collision layers, the game camera, pixel art, tilemaps (including Tiled import), sprite sheets, the platformer controller, A* and the 3D navmesh, and writing your own controllers in Loom on physics primitives.
Read it when you build a game or a game-like interaction, or need its determinism and budget rules. The compact syntax summary is the [game](../Sources/LoomCompiler/Docs/game.md) topic (`loomc docs game`); this page has the full behaviour.

Related pages: [Physics in Loom](physics.md) (body kinds, joints, events), [Loom2D](loom2d.md), [Loom3D](loom3d.md), [Loom3D physics](loom3d-physics.md), [Audio](audio.md).

The compiler converts inline pixel art, tilemaps and sprite sheet definitions into document constants, and resolves and parses Tiled JSON imports at compile time.

## Example

A complete platformer level: pixel-art tiles and hero, a sprite sheet, a tilemap with solid and one-way tiles, collision layers and a follow camera.

```swift
import p2d
pixels tiles(palette: ["g": "#5bbf4a", "d": "#7a4b2a"], size: [16, 8], data: """
gggggggg dddddddd
gggggggg dddddddd
dddddddd dddddddd
dddddddd dddddddd
dddddddd dddddddd
dddddddd dddddddd
dddddddd dddddddd
dddddddd dddddddd
""")
pixels heroArt(palette: ["r": "#e53935", "k": "#222222"], size: [32, 8], data: """
..kkkk.. ..kkkk.. ..kkkk.. ..kkkk..
..rrrr.. ..rrrr.. ..rrrr.. ..rrrr..
.rrrrrr. .rrrrrr. .rrrrrr. rrrrrrrr
.rrrrrr. .rrrrrr. .rrrrrr. .rrrrrr.
..rrrr.. ..rrrr.. ..rrrr.. ..rrrr..
..r..r.. .r...r.. ..r.r... ..r..r..
..r..r.. r....r.. ..r.r... .r....r.
.kk..kk. kk...kk. .kk.kk.. kk....kk
""")
spritesheet hero(image: "heroArt", frame: 8, clips: ["idle": ["frames": [0]], "run": ["frames": [1, 2], "fps": 10], "jump": ["frames": [3]], "fall": ["frames": [3]]])
tilemap level(tileset: "tiles", tile: 8, legend: ["#": 0, "=": 1], collision: ["#": .solid, "=": .oneWay], markers: ["@": "spawn"], data: """
.@..........
......===...
############
""")
state ticks = 0
on fixedTick(dt) { ticks += 1 }
on land(id, speed) { if speed > 400 { p2d.cameraShake(0.4) } }

Physics(gravity: [0, 900], layers: ["hero", "ground"], world: [96, 24], camera: .follow("hero", deadZone: [16, 8]), tickHz: 60) {
    Tilemap("level", layer: "ground")
    Sprite("hero").offset(x: 8, y: 0).body(.platformer, layer: "hero", collidesWith: ["ground"], speed: 80, jumpHeight: 24).id("hero")
}.frame(height: 200)
```

The sprite has no `clip:`, so it picks `idle`, `run`, `jump` or `fall` from the platformer state. Arrows or WASD and Space move it (`keys: true` is the default).

## Physics primitives

| | 2D | 3D |
|---|---|---|
| Container | `Physics { … }` for Loom views | `Scene3D { … }` for scene nodes |
| Bodies and joints | `.body(…)`, `.joint(…)` | `.body3d(…)`, `.joint3d(…)` |
| Explicit body shapes | `.box`, `.rounded`, `.circle`, `.capsule` | `.box`, `.sphere`, `.capsule`, `.hull` |
| Game controllers | `.body(.platformer)` | `.body3d(.character)`, `.body3d(.vehicle)` and `.body3d(.wheel)` |
| Coordinates | Points, positive Y down | World units, positive Y up |

Both containers support rigid and sensor bodies, joints, deformables and force fields. The table lists document-level shape overrides. The Swift solvers also expose geometry used below the document layer, such as 2D tile polygons and 3D heightfields. See [Physics in Loom](physics.md) for body kinds, materials, joints and events.

## Loom modules

- `import p2d` exposes actions and queries for `Physics`. `import g3d` exposes actions and queries for `Scene3D`. The built-in library declarations are in [LoomCore/Library.swift](../Sources/LoomCore/Library.swift). The host installs `Loom2D` and `Loom3D` for the corresponding runtime support. Game sound uses `import audio` and the [LoomAudio plugin](audio.md).
- Share document components and helpers with `import "./level.loom"` or `import level from "./level.loom"`. File imports resolve at compile time. See [Document modules](../Sources/LoomCompiler/Docs/language.md#document-modules) for permitted declarations and resolver rules.

Source paths below are relative to the repository root.

| Piece | Swift target | Source |
|---|---|---|
| Fixed clock, camera rig, sprites, platformer, pixel art, tilemaps, A* and navmesh | `LoomGame` | `Sources/LoomGame` |
| Tiled JSON import (used by the compiler) | `LoomTiledImport` | `Sources/LoomTiledImport` |
| Asset records and runtime libraries | `LoomCore` | `Sources/LoomCore/GameValues.swift`, `Library.swift` |
| Asset syntax, physics and scene code generation, file imports | `LoomCompiler` | `Sources/LoomCompiler/GameCodegen.swift`, `Codegen.swift`, `Codegen3D.swift`, `Modules.swift` |
| 2D game runtime and rigid-body solver | `Loom2D` | `Sources/Loom2D/Game2D.swift`, `PhysicsPlugin.swift`, `Portable/World.swift`, `Portable/GameQueries2D.swift`, `Portable/Camera2D.swift`, `Portable/Controllers2D.swift`, `Portable/Tiles2D.swift`, `Portable/Geometry.swift` |
| 3D game runtime and rigid-body solver | `Loom3D`, `Loom3DPhysics` | `Sources/Loom3D/Game3D.swift`, `Physics3D.swift`, `ScenePlugin.swift`, `Sources/Loom3DPhysics` |
| Game core gallery | `LoomTools` | `Sources/LoomTools/Gallery/GalleryGameCore.swift` |
| Tests | `LoomGameTests`, `Loom2DPortableTests`, `Loom2DTests`, `Loom3DTests` | `Tests/LoomGameTests`, `Tests/Loom2DTests/GameCoreTests.swift`, `Tests/Loom3DTests/GameCore3DTests.swift` |

## Game loop

`LoomFixedClock` counts time in 1/240 subticks of a step and snaps frame times that are a whole number of subticks, so a document stepped at 60 Hz and at 120 Hz takes exactly the same physics steps with the same inputs: positions are bit-identical (`testIdenticalResultsAt60And120Hz` in both 2D and 3D). Rendering interpolates between the last two steps with `alpha`.

```swift
import p2d
state slow = false
state paused = false
state frames = 0
on fixedTick(dt) { frames += 1 }
Physics(gravity: [0, 900], hz: 120, timeScale: slow ? 0.25 : 1, tickHz: 60, paused: paused) {
    Circle().frame(width: 24, height: 24).body(.dynamic).id("ball")
}
```

- `Physics(timeScale:)` and `Scene3D(timeScale:)` scale game time 0…8 (0 stops it); `paused:` stops the loop. Frames longer than 0.1 s are clamped; a frame that would need more steps than the cap (4 × ⌈timeScale⌉, at most 16) drops the rest (the game slows down instead of spiralling).
- `on fixedTick(dt)` runs before physics steps at `tickHz:` (default 60; capped at 15 / 30 / 60 per second for untrusted / user / app documents in 2D, 30 / 60 / unlimited in 3D), on game time, so game logic is as deterministic as the physics. `on tick(dt)` still runs once per displayed frame.
- `p2d.time()` and `g3d.fixedTime()` read the fixed-step game time. Changing `Physics(hz:)` during play keeps elapsed time and uses the new step duration for subsequent steps.
- The clock runs while a body is awake, a platformer is present, a `fixedTick` handler exists, a sprite plays, or the camera is still moving; a still world costs nothing per frame.

## Collision layers

```swift
Physics(layers: ["player", "enemy", "ground", "coin"]) {
    Tilemap("level", layer: "ground")
    Sprite("hero").body(.platformer, layer: "player", collidesWith: ["ground", "coin"])
    Circle().body(.sensor, layer: "coin", collidesWith: ["player"]).id("coin")
}
```

- `.body(layer:, collidesWith:)` and `.body3d(layer:, collidesWith:)` take a layer name or a list of names; `Physics(layers:)` / `Scene3D(layers:)` fix their bit order (names not listed get the next free bit; 29 layers in 2D, 27 in 3D). Numbers are still accepted as raw bitmasks, like `category:`/`mask:`.
- Two shapes touch only when each one's layer is in the other's `collidesWith`. Sensors follow the same rule, so a coin's `collidesWith: ["player"]` makes it fire `on sensor` for the player only. Kinematic bodies (platformers, 3D characters) also enter static sensors (spikes, checkpoints, tile triggers).
- Character controllers cast against their `collidesWith` only, so a 3D character with `collidesWith: ["ground"]` walks through a "glass" layer.
- `p2d.raycast(…, layers)`, `p2d.shapeCast(…, layers)`, `g3d.raycast(…, layers)` and `g3d.shapeCast(…, layers)` take an optional layer list as their last argument.

## Camera

2D: `Physics(world: [w, h], camera: .follow("hero", smoothing: 0.12, deadZone: [60, 40], lookAhead: [0.25, 0], bounds: [x, y, w, h], zoom: 2, shake: 12, shakeDecay: 1.6))`.

- The camera moves the container's content with one `sublayerTransform` (pixel-snapped, no per-body work); taps, hover and drags map back through it (`LoomViewPlugin.contentTransform(for:)`), so `on tap(x, y)` and `p2d.pointQuery` get world coordinates.
- `smoothing:` is the time constant in seconds (0 snaps). `deadZone:` is a box around the centre the target moves in freely. `lookAhead:` leads the camera by velocity × seconds. `bounds:` (default the `world:` size) keeps the view inside the level; a level smaller than the view centres. `.fixed(at: [x, y])` holds a point.
- Set `camera:` to `nil` to restore the container's original drawing and input coordinates.
- `p2d.cameraShake(amount)` adds trauma 0…1 that decays at `shakeDecay` per second; the offset is smooth noise seeded by `Physics(seed:)`, so a replay shakes the same way. `p2d.camera()` returns the visible rectangle.
- The rig (`LoomCameraRig`) steps on fixed physics steps and is interpolated like bodies; results don't depend on the frame rate.

3D: `Scene3D(camera: .follow("hero", offset: [0, 6, 8], smoothing: 0.15, deadZone: [1, 0, 1], lookAhead: 0.3, bounds: [[-20, 0, -20], [20, 0, 20]], shake: 0.25))` uses the same rig on the look-at target; `g3d.cameraShake(amount)` shakes any camera (a fixed one too). Without `deadZone:`, `lookAhead:`, `bounds:` and `shake:` the 3D follow camera simply eases towards its target with `smoothing:`.

## Pixel art

```swift
pixels hero(palette: ["k": "#222", "s": "#ffd7a8", "r": "#e53935"], size: [16, 8], data: """
..kkkk....kkkk..
.kssssk..kssssk.
…
""")
```

A top-level `pixels` declaration is a small indexed image compiled to a run-length constant (at most 512 × 512, 60 colours; `.` is transparent and whitespace is ignored, so frames and tiles can be spaced apart). Its name works wherever an image name does in tilemaps and sprite sheets, so a document carries its art with no files and no image decoding.

## Tilemaps

```swift
tilemap level(tileset: "tiles", tile: 16, legend: ["#": 0, "=": 2, "/": 4, "^": 6], collision: ["#": .solid, "=": .oneWay, "/": .slopeRight], triggers: ["^": "spikes"], markers: ["@": "spawn", "c": "coin"], data: """
........................
.@.......c..............
.......====.............
...................^^...
############/###########
""")
tilemap castle(tiled: "castle.tmj")
```

- `tileset:` names a `pixels` declaration or an image, `tile:` the tile size in pixels, `columns:` (1…4096), `margin:` and `spacing:` (0…1024 pixels) describe an image atlas. `legend:` maps characters to 0-based tile indexes; `.` and space are empty, and blank rows count; only a blank last line before the closing quotes is dropped.
- `collision:` gives tiles `.solid`, `.oneWay` (pass from below, stand on top, drop through with down + jump), `.slopeRight` (rises to the right), `.slopeLeft` or `.none`. `triggers:` makes tiles sensors whose id is the trigger name (`on sensor("spikes", "hero")`). `markers:` are objects, not tiles: `p2d.objects("coin")` lists them as `["x":, "y":, "w":, "h":, "type":, "name":, "id":, "props":]` in container points.
- `layers: ["back": """…""", "ground": """…"""]` stacks several grids; `collides: ["ground"]` limits colliders to some layers.
- `tiled:` imports a Tiled JSON map (`.tmj`/`.json` file next to the document, or the JSON inline): orthogonal tile layers (CSV, or base64 data uncompressed, zlib- or gzip-compressed, flip flags), object layers, embedded tilesets with `collision`/`solid`/`oneWay` properties or a tile `type` (tiles and map objects use `class` when `type` is missing or empty), `trigger` properties and per-tile collision polygons, rectangles and ellipses (as inscribed octagons). zstd compression, infinite maps and external `.tsx` tilesets are rejected with an error. Parsing happens in the compiler (for plugins, the host's sandboxed compiler); the runtime only reads the compiled constant.
- `Tilemap("level", scale: 2, layer: "ground", collidesWith: […], friction: 0.6, draw: ["back", "ground"], collide: true)` places the map inside `Physics`. Its frame is the map size × `scale`.
- Tiled collision polygons use a convex hull by default. To keep notches and cutouts, set the Boolean custom property `preserveConcavity` to `true` on the **tile** in the tileset. Use simple outlines in either winding order, without holes or self-intersections. The importer splits each outline into convex pieces, rotates them around the object origin in pixels and clips them to the tile. It accepts up to 256 input points and 50 corners after removing repeated and straight-through points. The resulting colliders must fit 8 polygons per tile, each with at most 8 vertices; simplify the outline if the compiler reports too many pieces.
- Colliders: solid tiles merge greedily into rectangles per 16 × 16 chunk, one-way tiles into thin strips, slopes and custom shapes into convex polygons; each chunk is one static body. `p2d.tile(x, y, layer?)` reads the tile under a point (legend index + 1, or the Tiled gid; 0 is empty) and `p2d.setTile(x, y, tile, layer?)` writes one in the same numbering, rebuilding only that chunk's colliders and bitmap.
- Rendering: each visible 16 × 16 chunk is drawn once into one bitmap layer and cached; chunks outside the camera are culled, with at most 6 new chunks drawn per frame and at most 48 / 160 / 512 cached chunk bitmaps (untrusted / user / app). Unflipped tiles draw directly into their destination rectangles. Tiled flip flags use a per-tile orientation transform.
- Limits: 4096 tiles per side, 1024 × 1024 pixels and 8 collision shapes per tile, 1 M cells over all layers, 16 layers, 32 tilesets, 4096 objects, 8 MB of Tiled JSON. Tiled atlases have the `columns:`, `margin:` and `spacing:` ranges above.

### External Tiled JSON tilesets in Swift

`LoomTiledImport` can import a map and its tilesets from memory. Pass the map as `String` or `Data`, its path within a virtual resource root, and a dictionary of JSON tileset bytes keyed by normalized paths from that root:

```swift
import Foundation
import LoomTiledImport

let level = try LoomTiled.parse(mapData, mapPath: "maps/level.tmj", externalTilesets: [
    "sets/forest.tsj": forestData
])
```

A map entry `{"firstgid":17,"source":"../sets/forest.tsj"}` uses the map's `firstgid` and resolves the source relative to `maps/level.tmj`. If `forest.tsj` declares `"image":"../art/trees.png"`, the resulting `LoomTileset.image` is `art/trees.png`. Embedded atlas paths in this mode are relative to the map. The importer never opens files, fetches URLs or loads images. It does not search by basename.

Use `/` in dictionary keys. References accept `/`, `\`, `.` and `..` within the root. Absolute paths, drive names, URLs, control characters, empty components and directory references are invalid. Both input and resolved paths must fit 256 UTF-8 bytes. The map and all referenced tileset documents together must fit `LoomTiled.maxBytes` (8 MiB); repeated references count each time, unused dictionary entries do not. The 32-tileset limit includes embedded sets.

Supply standalone `.tsj` or `.json` tilesets with `tilewidth` and `tileheight` and, if present, `type` set to `tileset`. The map reference contains only `firstgid` and `source`; the external document cannot supply either. Tileset dimensions, counts and IDs must be integers. Atlas geometry, tile properties and collision objects use the embedded tileset parser. XML `.tsx`, image collections and nested references are not supported.

The original `LoomTiled.parse(_:)` overloads and the `tiled:` compiler path still require embedded tilesets and keep only the atlas basename.

## Sprites

```swift
spritesheet heroSheet(image: "hero", frame: 16, clips: [
    "idle": ["frames": [0, 1], "fps": 3],
    "run": ["frames": [2, 3, 4, 5], "fps": 12, "events": ["1": "step", "3": "step"]],
    "jump": ["frames": [6], "loop": false],
    "land": ["frames": [7, 0], "fps": 12, "loop": false, "next": "idle"]
])
Sprite("heroSheet", clip: state, flip: facing < 0, speed: 1, playing: true, scale: 2)
```

- `frame:` is the cell size (a number or `[w, h]`); `columns:` defaults to the image width / frame width for `pixels` atlases. Each clip has `frames:` (cell indexes, row-major), `fps:` (0 holds), `loop:` (default true), `next:` (clip to switch to when a non-looping clip ends) and `events:` (frame position → event name).
- `on spriteEvent(name, id, clip)` fires when a clip enters a marked frame, including frame 0 when a platformer changes clips. `on spriteEnd(id, clip)` fires when a non-looping clip ends. `p2d.play(id, clip, restart?)` switches clips from an action.
- A sprite that is a `.body(.platformer)` with no `clip:` picks `idle`, `run`, `jump` or `fall` from the controller state and flips with its facing.
- Frames advance on game time (paused and slowed with the loop) and draw by changing one layer's `contentsRect`; atlases are decoded once per document.

## Platformer controller

```swift
Sprite("heroSheet").offset(x: 40, y: 100)
    .body(.platformer, speed: 220, acceleration: 2400, airControl: 0.65, jumpHeight: 80, coyote: 0.1, buffer: 0.12, slope: 50, airJumps: 0, snap: 8, keys: true)
    .id("hero")
```

- A kinematic box moved by collide-and-slide casts (`P2World.castBox`), not by forces: no jitter, no sliding on slopes, exact ground snapping.
- Coyote time (`coyote:` seconds after leaving a ledge a jump still works), jump buffer (`buffer:` seconds a press before landing is remembered), variable jump height (releasing jump early applies `lowJumpGravity:` × gravity; falling uses `fallGravity:`; `maxFall:` caps the speed), `jumpHeight:` in points sets the jump speed from gravity, `airJumps:` for double jumps.
- Walks up and down slopes up to `slope:` degrees at constant speed, slides off steeper ones, snaps down steps up to `snap:` points, stands on one-way platforms and drops through them with down + jump, rides moving kinematic platforms, and stops at walls and ceilings.
- `keys: true` (default) reads arrows / WASD / space directly; `p2d.input(id, move, jump, down)` drives it from code (touch buttons, AI). `p2d.velocity` and `p2d.push` set or add velocity (springs, knock-back).
- `p2d.controller(id)` returns `["x":, "y":, "vx":, "vy":, "grounded":, "state": "idle" | "run" | "jump" | "fall", "facing": ±1, "wall": -1 | 0 | 1, "coyote":]`. Events: `on land(id, speed)`, `on jump(id)`.

## Pathfinding

- `p2d.path(x1, y1, x2, y2, diagonal?)` runs A* over the first `Tilemap`'s blocked grid (solid, slope and custom collision tiles block) and returns the smoothed path as `[[x, y], …]` tile centres in container points, or nil. Diagonal moves never cut corners. For a horizontal or vertical visibility check, the smoother scans the matching row or column span, including both endpoints. Once a path query builds the blocked grid, a tile edit refreshes just that cell using the collision layers. The search budget is 65 536 expanded cells for untrusted documents; `LoomGridPathfinder` reuses its buffers, so repeated queries don't allocate.
- `.navmesh()` on 3D nodes adds their top faces (boxes and planes exactly, other meshes their bounding box top) to the scene's navmesh; faces that share edges or touch within 5 cm connect, steps up to 0.35 units count as connected. Where the step varies along a shared edge, only the span within that height limit is available for crossing. A single point of contact is not a crossing. `g3d.navPath(x1, y1, z1, x2, y2, z2)` returns the funnel-smoothed corner list, `g3d.navNearest(x, y, z)` the closest point on the mesh, and `g3d.navigate(id, x, y, z, speed?)` walks a `.body3d(.character)` along the path on physics steps and fires `on arrive3d(id)`; `g3d.walk` cancels it. Moving a `.navmesh()` node rebuilds the mesh and its component labels.

## Write your own physics in Loom

Controllers (flight, cars, characters, camera behaviours) are `.loom` code on a small set of engine primitives, not Swift special cases. The engine owns bodies, collisions, queries and the fixed step; a document (or a plugin) owns the behaviour in `on fixedTick`, so it is as deterministic as the physics and runs in the budgeted VM like any other document code.

### Primitives

| Kind | API |
|---|---|
| Bodies | `.body3d(.custom, mass:, inertia: [x, y, z], shape:, layer:, collidesWith:, velocity:, linearDamping:, angularDamping:, gravityScale:)` is a plain dynamic body with no built-in behaviour (`mass:` rescales the shape-derived mass, `inertia:` sets the principal moments). 2D: `.body(.custom, …)`. |
| State | `g3d.body(id)` → `["position", "center", "rotation": [x, y, z, w], "velocity", "spin" (rad/s), "forward" (-z), "up", "right", "mass", "awake"]`, vectors as `[x, y, z]` lists, read on the current step. 2D `p2d.body(id)` also has `spin` and `mass`. |
| Forces | `g3d.force(id, [fx, fy, fz], at?)`, `g3d.torque(id, [tx, ty, tz])` (both for the current step), `g3d.applyImpulse(id, [ix, iy, iz], at?)`, `g3d.angularImpulse(id, […])`; `g3d.setVelocity`, `g3d.setSpin(id, [wx, wy, wz])`, `g3d.place`, `g3d.orient(id, [x, y, z, w])`. 2D: `p2d.force(id, fx, fy, x?, y?)`, `p2d.torque(id, t)`. |
| Input | `p2d.keys()`, `g3d.keys()`: the keys held now (sorted names as in `on key`), polled from `on fixedTick`. |
| Queries | `p2d.boxCast(width, height, x1, y1, x2, y2, layers?, ignore?, oneWay?)` sweeps an axis-aligned box (the platformer controller's collide-and-slide cast) and returns `["id", "x", "y", "fraction", "nx", "ny", "vx", "vy", "oneWay"]`: enough to write a kinematic character controller in Loom. `g3d.raycast(…, layers)`, `g3d.shapeCast(radius, …, layers)`, `g3d.overlap([x, y, z], radius, layers)`, `g3d.contacts(id)` → touching shapes now (`id`, `normal` into the body, `point`, `impulse`), plus the begin/end/impulse handlers (`on collide3d`, `physicsContactBegin3d`, `physicsContactEnd3d`, `physicsContactImpulse3d`). |
| Joints | `.joint3d(to:, kind: .hinge / .spring / .fixed / .distance / …)` as before. |
| Camera | `g3d.setCamera(eye, target, up?, fov?)` places the camera (with roll) until `g3d.setCamera()`; call it from `on tick` so it follows interpolated bodies. `.attach(to: "id")` makes any node follow another node's transform (wings, props, a letter in the beak). |
| Clock | `on fixedTick(dt)` runs before each physics step at `tickHz:`; `g3d.fixedTime()`. |

Built-in modules are imported by name and need no files: `import v from "loom:vec3"` (vectors, `qmul`, `qrotate`, `qaxis`, `slerp`, `nlerp`, `spinTo`, `damp`, `curve`, `asin`, `exp`, …), `loom:flight`, `loom:wind`, `loom:chase`, `import v from "loom:vec2"` (2D vectors as `[x, y]`: `add`, `sub`, `scale`, `madd`, `dot`, `cross`, `len`, `len2`, `dist`, `norm`, `perp`, `angle`, `fromAngle`, `rotate`, `lerp`, `clampLen`, `reflect`, and the overlap tests `circles`, `rects`, `inRect`, `circleRect` on `[x, y, w, h]` rectangles) and `import steer from "loom:steer"` (steering behaviours on `["p": [x, y], "v": [vx, vy]]` agents: `seek`, `flee`, `arrive`, `pursue`, `evade`, `wander`, `separate`, `align`, `cohere`, `flock`, `avoidWalls`, `integrate`, tuned by a `steer.defaults`-shaped record; `response` is how fast, per second, the velocity turns toward the desired one, capped at `maxForce`). Their source is in `Sources/LoomCompiler/Docs/modules/`; copy one into a plugin to change it. Pure functions may bind up to 64 `let`s; bindings don't count against the 32-call recursion limit.

### Budget

In a `Scene3D`, `on fixedTick` is timed in thread CPU time against a per-tick budget: 2 / 4 / 8 ms for untrusted / user / app documents (`Scene3D(tickBudget:)` can only lower it). After a 30-tick warm-up, 8 overruns in a row or one tick over max(8 × budget, 100 ms) freeze the document's fixed-tick logic for good: the handler never runs again, physics keeps running, `on budget3d(message)` fires once and `g3d.tickBudget()` reports `["budgetMs", "lastMs", "maxMs", "frozen", "diagnostic"]`. Each handler is still bounded by the VM's step limit, so a single tick can't hang.

### Worked example: a bird

```swift
import g3d
import flight from "loom:flight"
import wind from "loom:wind"
import chase from "loom:chase"
state s = flight.start
state cam = chase.start([0, 12, 30])
state air = wind.withVolumes(wind.field([1, 0, -0.4], 2.5, 0.5, 0.8), [wind.volume([-34, 0, -6], [-22, 40, 6], [0, 5, 0], 3)])
state target = nil

on fixedTick(dt) {
    let b = g3d.body("bird")
    let feel = flight.feeler(b, 1.2)
    let hit = g3d.shapeCast(0.4, b.position[0], b.position[1], b.position[2], feel[0], feel[1], feel[2], ["world"])
    let pilot = target == nil ? nil : flight.autopilot(flight.bird, s, b, target, hit, true)
    let input = pilot ?? flight.controls(pitch, roll, 0, 0, flapping)
    s = flight.step(flight.bird, s, b, g3d.contacts("bird"), input, wind.at(air, b.position, g3d.fixedTime()), 9.81, dt)
    g3d.force("bird", s.force)
    g3d.setSpin("bird", s.spin)
    if s.impulse[1] != 0 { g3d.applyImpulse("bird", s.impulse) }
}

on tick(dt) {
    let b = g3d.body("bird")
    cam = chase.step(chase.defaults, cam, g3d.position("bird"), b.forward, b.velocity, s.bank, s.landed, dt)
    g3d.setCamera(cam.eye, cam.look, chase.up(cam), 60)
}

Mesh(.box).size([0.35, 0.3, 0.7]).body3d(.custom, mass: 0.4, layer: "flyer", collidesWith: ["world"]).id("bird")
```

- `flight.step(preset, state, body, contacts, input, wind, g, dt)` returns the next state: `force` (aerodynamic lift and drag from angle of attack, flapping thrust, engine thrust or rotor thrust; gravity stays with the engine), `spin` (the attitude controller as an angular velocity), `impulse` (takeoff), and `landed`, `stalled`, `airspeed`, `aoa`, `bank`, `pitch`, `heading`, `phase`, `state` (`gliding`, `flapping`, `stalled`, `flaring`, `landed`, `hovering`).
- Presets: `flight.bird` (flap for lift, glide, bank-to-turn, stall, hover-in perch, takeoff), `flight.glider`, `flight.plane` (throttle, direct pitch/roll/yaw with control authority by airspeed, pitch stability, stall), `flight.helicopter` and `flight.drone` (hover with altitude hold, collective, tilt to strafe, yaw). They are records: change a field to tune one.
- Input: `flight.controls(pitch, roll, yaw, throttle, flap)`; `flight.flap(s)` gives a single flap. `flight.autopilot(preset, s, body, target, hit, landing)` steers to a point, climbs away from the feeler hit (`flight.feeler(body, seconds)` is the point to cast to), glides down a slope and, for birds, hovers in for the last metres; its `arrived` tells the document to perch (`g3d.place`).
- Animation: `flight.clips(s)` → `["flap":, "glide":, "land":]` weights for `.mix(…)` on a glTF bird; `s.phase` drives procedural wings.
- Wind: `wind.field(direction, strength, gust, turbulence)` with `wind.volume(lo, hi, velocity, falloff)` boxes (updrafts, gaps between houses); `wind.at(field, p, t)` is deterministic in position and fixed time.
- Camera: `chase.step` (lag, look-ahead, bank roll, orbit shot when landed), `chase.pull(cam, raycast)` pulls in when a building is between the target and the camera, `chase.up(cam)` is the rolled up vector.

The Loom Demo page Loom3D → Flight puts these together. Tests: `Tests/Loom3DTests/CustomPhysics3DTests.swift` (primitives, budget), `FlightModuleTests.swift` (glide ratio, stall, flapping climb and bank turn, plane and drone, roof perch, 60 vs 120 Hz determinism, the gallery delivery).

## Performance characteristics

- Game logic in `.loom` is interpreted, so per-entity math costs two to three orders of magnitude more than the same Swift; keep it to what the frame needs (a few hundred entities at 120 Hz). Small vector functions are inlined and their list literals folded away, element and field writes (`ents[i].x = …`, `append`, `remove`) edit the list in place in O(1), and `app` documents get 4M expression steps per evaluation.
- Hot paths don't allocate: the clock, camera rig, sprite animator and platformer step are value types updated in place; `castBox` uses the world's query scratch; `LoomGridPathfinder` reuses its buffers; sprite and tile rendering only touch layers whose frame or chunk changed.
- Sprite animation and facing look up platformer controllers by body ID. The body index supports lookups while the ordered controller array drives the simulation.
- Tile colliders and bitmaps are built per 16 × 16 chunk, so `p2d.setTile` rebuilds one chunk. Chunks on the same tilemap reuse the tileset collision lookup.
- While building the navmesh, Loom groups polygons connected by portals. Routes between disconnected groups return before A* search.
- A world with nothing awake, no platformer, no `fixedTick` handler, no playing sprite and a settled camera costs nothing per frame.
- Engine solver costs are measured with `loom2dbench` and `loom3dphysbench` ([Loom2D](loom2d.md#benchmarks-and-profiling), [Loom3D physics](loom3d-physics.md#bench-and-tests)).

## Security

- Untrusted plugin content is `.loom` source only. `pixels`, `tilemap`, `spritesheet` and Tiled JSON are parsed and validated by the compiler (for plugins, the host's sandboxed compiler) and become constants; the runtime re-validates every value it reads (`LoomGameValues`) and clamps sizes, counts and numbers, so a malformed constant can't crash or exhaust memory.
- Image atlases referenced by name go through the document's normal image loader and its trust limits.
- Budgets per trust level: fixed ticks per second, cached tile chunk bitmaps, A* expansion count, 32 navmesh agents, and the body and step limits of [Loom2D](loom2d.md#limits) and [Loom3D physics](loom3d-physics.md#trust-budgets-and-watchdog).

## Rules and pitfalls

- Put deterministic game logic in `on fixedTick(dt)`, not `on tick(dt)`: only the fixed tick runs on game time, so it gives the same result at 60 and 120 Hz and pauses and slows with `paused:` and `timeScale:`. `on tick` runs once per displayed frame.
- `on fixedTick` is capped by trust (2D: 15 / 30 / 60 per second for untrusted / user / app; 3D: 30 / 60 / unlimited), and frames longer than 0.1 s or needing more than 4 × ⌈timeScale⌉ steps (at most 16) drop the excess time: the game slows down instead of catching up.
- In a `Scene3D` the fixed tick has a CPU budget (2 / 4 / 8 ms by trust). Runaway logic is frozen for good after the warm-up: the handler never runs again while physics continues; watch for `on budget3d(message)` and read `g3d.tickBudget()`. Every handler, in 2D and 3D, is also bounded by the VM's step limit.
- Collision needs both directions: each shape's layer must be in the other's `collidesWith`. Up to 29 named layers in 2D and 27 in 3D; names not listed in `layers:` take the next free bit, so list them to keep bit order stable.
- Character controllers cast only against their `collidesWith` layers; a layer they don't list is walked through.
- Asset declarations (`pixels`, `tilemap`, `spritesheet`) are top-level constants: they can't depend on state. Edit tiles at run time with `p2d.setTile`.
- Tiled import accepts orthogonal, finite maps only; zstd-compressed layer data and external `.tsx` tilesets are compile errors (zlib and gzip are accepted where zlib is available). A gzip layer must contain one complete member with exactly four bytes per cell after decompression. Optional header fields are skipped within the input bounds, the header checksum (when present), CRC32 and uncompressed size are checked, and trailing data is rejected. The `tiled:` file is read from next to the document when it compiles, so a changed map needs a recompile.
- Asset limits: 4096 tiles per side, 1024 × 1024 pixels and 8 collision shapes per tile, 1 M cells over all layers, 16 layers, 32 tilesets, 4096 objects, 8 MB of Tiled JSON, `pixels` up to 512 × 512 and 60 colours. The compiler rejects assets over them; values reaching the runtime are clamped again. Run-time budgets: 65 536 A* expansions for untrusted documents, 32 navmesh agents, at most 6 new tile chunks drawn per frame.
- Coordinates: 2D games use container points with Y down (`p2d.objects`, `p2d.path`, `on tap` get world coordinates when a camera is set); 3D games use world units with Y up.
