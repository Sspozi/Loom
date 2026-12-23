# Loom documentation

Loom is a declarative UI engine for macOS: documents in a small SwiftUI-like language compile to validated data that renders natively with Core Animation. The author's guide is embedded in `loomc` and lives in [Sources/LoomCompiler/Docs](../Sources/LoomCompiler/Docs); this folder holds the engine pages for hosts and contributors. Start with `loomc docs start`, then `loomc docs state` and the topic for your task.

## Writing documents (`loomc docs <topic>`)

| Task | Topic |
|---|---|
| Mental model, build loop, what standalone `loomc` lacks, rules, task index | [start](../Sources/LoomCompiler/Docs/start.md) |
| Slots, `$` bindings, controls over list items, assignment targets, functions, handlers, events, timers | [state](../Sources/LoomCompiler/Docs/state.md) |
| Components, modules, types, libraries, expressions, functions, lambdas, `await` | [language](../Sources/LoomCompiler/Docs/language.md) |
| Size and placement, containers, responsive layouts, `geometry`, `offset`, drawing order | [layout](../Sources/LoomCompiler/Docs/layout.md) |
| Lazy lists and grids, scroll offset, `scroll.to`, sections, sticky headers, paging, swipe actions, reordering | [lists](../Sources/LoomCompiler/Docs/lists.md) |
| Dialogs, sheets, toasts, drop-downs and menus drawn by the document | [overlays](../Sources/LoomCompiler/Docs/overlays.md) |
| Taps and pointer positions, gestures, hover, keys, focus, text input, drag and drop | [input](../Sources/LoomCompiler/Docs/input.md) |
| VoiceOver labels, values, roles, actions and rows | [accessibility](../Sources/LoomCompiler/Docs/accessibility.md) |
| Buttons, switches, sliders, segments, text fields, pickers | [controls](../Sources/LoomCompiler/Docs/controls.md) |
| Every view with the topic that documents it; text, images, shapes, SVG, hosted content | [views](../Sources/LoomCompiler/Docs/views.md) |
| Fonts, markdown, spans, highlights, counters | [text](../Sources/LoomCompiler/Docs/text.md) |
| Colour tokens and font styles; corners, borders, shadows, gradients, blur, glass | [theme](../Sources/LoomCompiler/Docs/theme.md), [surface](../Sources/LoomCompiler/Docs/surface.md) |
| Animating changes: transitions, lists, shared elements, keyframe timelines, gesture- and scroll-driven motion | [animation](../Sources/LoomCompiler/Docs/animation.md) |
| Tests, mock files, scenarios, screenshots, the element tree | [testing](../Sources/LoomCompiler/Docs/testing.md) |
| A message you don't understand | [troubleshooting](../Sources/LoomCompiler/Docs/troubleshooting.md) |
| Built-in functions | [stdlib](../Sources/LoomCompiler/Docs/stdlib.md) |
| Complex screens built from the primitives: a chat thread, a media grid with a viewer, a profile with a collapsing header | [recipes](../Sources/LoomCompiler/Docs/recipes.md) |
| Host screens, overrides, `meta` keys; the `loom_*` agent tools | [screens](../Sources/LoomCompiler/Docs/screens.md), [agents](../Sources/LoomCompiler/Docs/agents.md) |
| Exact sizes, timings and formulas of controls and effects | [metrics](../Sources/LoomCompiler/Docs/metrics.md), [effect-metrics](../Sources/LoomCompiler/Docs/effect-metrics.md) |
| The Swift side of a host: native views, click routing, hosted media, host text, glass | [hosting](../Sources/LoomCompiler/Docs/hosting.md) |
| Product views: radial progress, story rings, charts | [specialised](../Sources/LoomCompiler/Docs/specialised.md) |
| Shaders, physics, 3D, games, audio | [shaders](../Sources/LoomCompiler/Docs/shaders.md), [physics](../Sources/LoomCompiler/Docs/physics.md), [scene3d](../Sources/LoomCompiler/Docs/scene3d.md), [game](../Sources/LoomCompiler/Docs/game.md), [audio](../Sources/LoomCompiler/Docs/audio.md) |
| One entry, one section or a search | `loomc docs Toggle`, `loomc docs lists sticky`, `loomc docs search scroll bottom` |
| Every name the running engine knows; library functions; the host's prelude | `loomc docs reference`, `loomc docs libraries`, `loomc docs prelude` |

## Engine pages

| Area | Page |
|---|---|
| Embed a `LoomView` in an app: host profile, context, theme, images, native controls, scrolling, navigation | [architecture.md](architecture.md) |
| How lists stay stable: anchoring, height hints, opening at a row | [list-stability.md](list-stability.md) |
| Grids: `LazyGrid`, sections, per-cell motion, drag reorder | [grids.md](grids.md) |
| `async`/`await` in actions, timeouts, cancellation, `await all`/`race` | [async.md](async.md) |
| Charts with every option | [charts.md](charts.md) |
| Metal shaders | [shaders.md](shaders.md) |
| Screen–host contract, run-time overrides, live reload, signing | [overrides.md](overrides.md) |
| Keep a screen fast; caches and limits; measuring | [performance.md](performance.md) |
| Trust levels, grants, resource limits, threats | [security.md](security.md) |
| Where unsafe Swift remains, why it is memory-safe, parsers and helper processes | [unsafe.md](unsafe.md) |
| Check and test a plugin or widget without a host | [Devkit](../Devkit/README.md) |
| 2D and 3D bodies, joints, fields, events and queries | [physics.md](physics.md), [loom2d.md](loom2d.md), [loom3d-physics.md](loom3d-physics.md) |
| Metal 3D scenes, voxels, terrain; models | [loom3d.md](loom3d.md), [3d-models.md](3d-models.md) |
| Game loop, tilemaps, sprites, controllers, pathfinding | [game-core.md](game-core.md) |
| Sound effects, music, audio payloads | [audio.md](audio.md) |
| `loomc` commands and flags | [tools/cli.md](tools/cli.md) |
| The developer window and the Demo gallery | [tools/editor.md](tools/editor.md), [tools/demo.md](tools/demo.md) |

## What a host provides

- **Prelude, libraries and tooling.** A host's components and library functions reach the compiler as a host profile (`LoomHostProfile`; `loomc export-profile <dir>` writes it as data). Check your documents against that profile ([Devkit](../Devkit/README.md)). The profile's `LoomHostTooling` tells the developer tools where the host keeps its screens and strings; the engine's own profile names no host ([architecture.md](architecture.md#host-profile)).
- **Services.** `ui` and `store` are host libraries over the host's own dialogs and storage; standalone `loomc` reports `unknown library ui` or `unknown library store`. Compiling third-party source in a sandboxed process and decoding untrusted model and audio files are host services ([3d-models.md](3d-models.md), [audio.md](audio.md)); the engine's helper-side parsers and what they return are in [unsafe.md](unsafe.md#parsers-and-helper-processes).
- **Native controls, image sources and theme.** Provided through `LoomUIContext` ([architecture.md](architecture.md#context-theme-and-strings)).
