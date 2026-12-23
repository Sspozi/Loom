# Loom

Declarative UI engine for macOS: a SwiftUI-like language compiled to a validated binary document and rendered with Core Animation layers.

```sh
swift build
swift test
swift build -c release --product loomc
```

## What it does

- **Language.** State slots and `$` bindings, components with slots, document modules, typed records and enums, lambdas, handlers, timers and `async`/`await` actions. Documents reach the outside world only through library functions the host declares, each with an access level checked against the document's trust (`untrusted`, `user`, `app`).
- **Layout and views.** Stacks, grids, `ViewThatFits`, `geometry` bindings, lazy lists and grids with keys, sections, sticky headers, paging, swipe actions and reordering; scroll views with a bound offset and `scroll.to`; text with markdown, spans and inline images; native text fields and controls.
- **Interaction.** Taps and menus with the pointer position, gestures, hover, key handlers, focus, drag and drop; VoiceOver labels, values, roles and actions.
- **Motion and surfaces.** Animated changes, transitions, shared elements, keyframe timelines, gesture- and scroll-driven motion; corners, shadows, gradients, blur, glass, particles and Metal shaders.
- **Plugins.** 2D and 3D physics, Metal 3D scenes with glTF models and terrain, a game core (fixed-step loop, tilemaps, sprites, pathfinding) and audio, each installed by the host.
- **Tools.** `loomc` checks, tests, renders, inspects and profiles documents headless; an editor with live preview and inspection; the documentation is embedded in the binary.
- **Safety.** External input is source only, compiled by the host; the decoder validates every index and size; the runtime bounds the work, memory and elements of less trusted documents; untrusted archives, metadata and signatures are parsed in a sandboxed helper.

## Modules

| Module | What it is |
|---|---|
| `LoomCore` | Values, bytecode, the binary codec, runtime and layout; no AppKit |
| `LoomCompiler` | The language; the prelude, libraries and tooling come from the host profile; embedded docs in `Sources/LoomCompiler/Docs` |
| [`LoomCoreAnimation`](docs/engine/core-animation.md) | Portable Swift layer values, explicit animation tracks and sampling |
| `LoomCoreAnimationCA` | Core Animation bindings for macOS and iOS |
| `LoomUI` | `LoomView`, the renderer, text and native controls |
| `LoomNavigation` | A generic navigation stack of screens |
| `LoomTools` | Editor, gallery, developer commands, agent tools |
| `Loom2D`, `Loom3D`, `Loom3DPhysics`, `LoomGame`, `LoomGLTF`, `LoomAudio` | Physics, 3D, games, glTF import and audio plugins |
| `LoomModelPayload`, `LoomAudioPayload`, `LoomWireBytes` | Model and audio payload formats with checked decoders |
| `LoomAssetCore`, `LoomAssetServer`, `LoomCMSVerifierServer`, `LoomAssetClient`, `LoomAssetWire`, `LoomServiceSandbox` | Parsing plugin archives, metadata and signatures in a sandboxed helper process, and the client that checks its replies |
| `loomc` | The command line: compile, check, test, shot, tree, profile, run, docs, agent tools, fuzz |

## Demos

Demo documents live in a separate repository, [TelegramMessenger/Loom-demo](https://github.com/TelegramMessenger/Loom-demo): basics, developer tools, games, 2D and 3D physics, native views and audio. The editor's Demo browser downloads them from there after asking, and keeps them on the Mac; set `LOOM_DEMOS_DIR` to a local checkout to use it instead.

## Documentation

Start with `loomc docs start` ([start.md](Sources/LoomCompiler/Docs/start.md)), then `loomc docs state` and the topic for your task; `loomc docs recipes` shows three complete screens. [docs/README.md](docs/README.md) indexes every page.

| Area | Pages |
|---|---|
| Writing documents | [start](Sources/LoomCompiler/Docs/start.md), [state](Sources/LoomCompiler/Docs/state.md), [language](Sources/LoomCompiler/Docs/language.md), [layout](Sources/LoomCompiler/Docs/layout.md), [lists](Sources/LoomCompiler/Docs/lists.md), [input](Sources/LoomCompiler/Docs/input.md), [recipes](Sources/LoomCompiler/Docs/recipes.md), [testing](Sources/LoomCompiler/Docs/testing.md) and the other topics in [Sources/LoomCompiler/Docs](Sources/LoomCompiler/Docs) (also `loomc docs <topic>`) |
| Engine | [architecture](docs/architecture.md), [performance](docs/performance.md), [list stability](docs/list-stability.md), [grids](docs/grids.md), [async](docs/async.md), [charts](docs/charts.md), [shaders](docs/shaders.md), [overrides](docs/overrides.md) |
| Safety | [security model](docs/security.md), [unsafe code and memory safety](docs/unsafe.md) |
| Physics, 3D, games, audio | [physics](docs/physics.md), [Loom2D](docs/loom2d.md), [Loom3D](docs/loom3d.md), [Loom3D physics](docs/loom3d-physics.md), [game core](docs/game-core.md), [3D models](docs/3d-models.md), [audio](docs/audio.md) |
| Tools | [loomc CLI](docs/tools/cli.md), [editor](docs/tools/editor.md), [Demo gallery](docs/tools/demo.md) |

Writing plugins and widgets against the engine: [Devkit](Devkit/README.md).

## Contributing

- **No unsafe code, in any case.** Pull requests must not add `Unsafe*Pointer`/`Unsafe*BufferPointer`, `withUnsafe*`, `withUnsafeTemporaryAllocation`, `unsafeBitCast`, `unsafeDowncast`, `Unmanaged`, `assumingMemoryBound`/`bindMemory`/`withMemoryRebound`, `loadUnaligned`/`copyMemory`, `@exclusivity(unchecked)`, `-enforce-exclusivity=unchecked` or `nonisolated(unsafe)`: not for speed, not with bounds checks, not in tests, tools or benches. Documents are untrusted input to the engine, and memory safety is what keeps a bad document from becoming code execution. Use `Array`, `Data`, `Span`/`MutableSpan` (gated with `#available`) and plain indexing. The existing unsafe constructs are listed in [docs/unsafe.md](docs/unsafe.md) and are being removed; a change never adds to that list. Pull requests that add any of these are rejected or reverted (four were reverted on 2026-12-02). `scripts/unsafe-diff.sh [<base> [<head>]]` lists the added lines that use one of them (Swift, build settings and scripts anywhere in the repository; documentation is not checked), and every pull request runs it.
- **The engine holds only generic drawing primitives.** Element kinds are shapes, paths, text, images, stacks, lists, controls and other building blocks every backend implements once. A product visual (a waveform, a story ring, a chart) is a component in the host's prelude, built from those primitives; extend a primitive when a component needs something it lacks. `Tests/Fixtures/element-kinds.json` records the kinds and only shrinks, and `ElementKindRatchetTests` fails on a new kind without an `allowed` entry that says why it is generic.
- No comments in code; clear names instead.
- A performance change states its measured before and after numbers.

## License

Loom is available under the [MIT License](LICENSE).
