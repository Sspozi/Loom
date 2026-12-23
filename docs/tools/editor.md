# Loom editor

The developer window (`LoomEditorView`, `LoomEditorBrowserView`, in `Sources/LoomTools/Editor/`): code editing with completion and diagnostics, a live preview, inspection, the Tree, State, Journal and Profile panes, saving overrides, and driving it from code. Read it when you embed the editor in a host's Debug build or automate it. The command-line equivalents are in [cli.md](cli.md); the Demo gallery's panes are in [demo.md](demo.md).

A host embeds it in its Debug build and decides how it opens (a menu item, a shortcut, a developer screen); tests and tools can drive it headless (see [Programmatic use](#programmatic-use)).

```swift
import LoomTools
import LoomUI

let context = LoomUIContext(theme: .light, localize: { $0 })
var config = LoomEditorConfiguration(title: "settings.main", source: source, context: context, prelude: prelude, save: { text in
    try? resolver.writeOverride(id: "settings.main", source: text)
})
config.trust = .user
let editor = LoomEditorView(config)

let window = LoomEditorBrowserWindow.present(title: "Loom", items: LoomGallery.browserItems(context: { context }, prelude: prelude, completion: LoomCompletionData()))
```

## Window layout

- **Three-zone layout:** translucent `.sidebar` workspace browser (searchable, collapsible sections for pages, plugins, projects and Demo tools), center code editor with optional minimap, and right live preview stage with device frames, zoom and theme controls. Clicks and Inspect follow the zoomed preview coordinates.
- **Open tabs bar:** Loom-rendered tab strip at the top of the workspace (`⌘W` closes the active tab and immediately releases its `LoomEditorView`, `LoomView` and `LoomRuntime`).
- **Collapsible bottom panel (`⌘J`):** unified Loom tab bar for **State**, **Events**, **Tree**, **Journal**, **Profile**, **Bytecode**, **Tests**, **Diagnostics**, **Tools** (Demo extras) and **Plugin** when the host gives the editor a panel (`setPluginPanel(_:)`).
- **Assistant (`⌘K`):** hands the current selection or element to the host's assistant (`LoomEditorView.openAssistant`, `openAssistantWithContext`, or an editor's `onInvokeAssistant`); the editor has no assistant of its own. The button's tooltip is the host profile's `tooling.assistantTooltip`.
- **Persistence & focus mode:** split ratios, sidebar/panel collapse state, selected bottom tab, minimap visibility, preview preset and zoom persist via `LoomEditorLayoutStore` (`UserDefaults`). **Focus mode (`⌘⇧F`)** hides the sidebar, tabs, bottom panel and Library Browser, restoring them on exit. Focus mode uses temporary pane visibility and keeps the saved layout for the next window. In the browser, the sidebar follows the Focus mode of the displayed tab.
- **Unified toolbar & status bar:** Loom-rendered chrome (`EditorChromeDocuments.swift`) with **Run**, **Test**, **Build**, **Export** and **Install / Apply** buttons with live state pills (`idle`, `running`, `passed`, `failed`, `disabled`), plus a 26 pt status bar showing clickable errors/warnings count, compile & render times, node/layer counts, bytecode size, active signature, cursor `Ln, Col`, current file and trust badge.

### Keyboard shortcuts

| Shortcut | Action |
|---|---|
| `⌘P` | Quick Open (pages, plugins, projects) |
| `⌘⇧P` | Command Palette (actions, panels, presets, themes). The arrow keys update the selection and keep it in view, including when wrapping between the first and last results. The list is rebuilt when the query changes. |
| `⌘B` | Toggle workspace sidebar |
| `⌘J` | Toggle bottom tools panel |
| `⌘R` | Run tests |
| `⌘K` | Open the host's assistant |
| `⌘/` | Toggle line comments on selected nonblank lines, preserving their line endings |
| `⌘⇧F` | Toggle focus mode |
| `⌘⇧L` | Toggle Library Browser |
| `⌘+` / `⌘-` / `⌘0` | Preview zoom in / out / 100% |
| `⌘W` | Close active tab (releases preview runtime) |
| `⌘S` / `⌃I` / `⌃Space` | Save or apply / format / trigger completion |

## Trust

A host opens the editor with a configuration, and its `trust` decides what the preview may call:

| Factory | Trust |
|---|---|
| `LoomEditorConfiguration(title:source:context:…)` | `.user` unless you set `trust` |
| `LoomEditorConfiguration.bundledScreen(id:bundledURL:resolver:…)` | `.app` for the bundled screen, the resolver's `overrideTrust` once an override exists; uses the host's libraries like the running screen |
| `LoomEditorConfiguration.chatFile(name:source:…)` | `.untrusted` for any external file, whatever its name |

## Code

- **Typography & syntax theme.** SF Mono 12.5 pt (19 pt line height) with Day and Night palettes, current-line highlight, accent gutter bar, bounded bracket matching (`() [] {}`) that skips delimiters in strings and comments, and an optional debounced code minimap with diagnostic ticks and viewport scrubbing. The minimap fits the first 2,400 source lines into its bitmap. In host editors using `LoomCodeEditorView.changedLines`, deleting trailing lines marks the last surviving line.
- **Diagnostics & inline previews.** Wavy error/warning squiggles, clickable gutter dots, inline diagnostic pills, hover cards for diagnostics and docs, inline color swatches next to theme color tokens (`.accent`, `.card`, …) and `#RRGGBB` literals, and inline image/SF Symbol thumbnails next to `Image("…")` / `RowIcon(name: "…")`. Inline theme images update when you switch Preview Theme. Click the status-bar badge or gutter dot to jump to the diagnostic, or apply available quick fixes in the Diagnostics tab.
- **Format.** Indents source and removes surplus blank lines while preserving the line endings of retained lines, including inside strings. A block comment moves as a whole and keeps its own indentation and blank lines.
- The editor reuses the most recent document symbol scan for completion, signature help, hover and the library browser. After an edit, the lexer can resume from a checkpoint on an unchanged line boundary outside strings and comments. The editor rebuilds symbol scopes from the resulting token stream and keeps ranges aligned with the editor’s UTF-16 offsets. Lexing errors use the same line-by-line recovery as a fresh scan.
- **Completion.** It appears while typing and on Esc or ⌃Space. Return or Tab accepts, ↑↓ move. Completing part of a Loom identifier replaces the whole name. If the call already has arguments or a block, completing its name keeps them. Each row shows a kind badge (`pure`, `action`, `source`, `async`, `component`, `modifier`, `view`, `library`, `timer`, `type`, `field`, `enum`, `state`, `token`, `string`), typed signature with parameter labels, required trust/permission badge (`app`, `user`, `chats.read`, …) and a one-line summary, alongside a live documentation detail pane (full summary, parameters, return shape and example). Backed by a cached per-library-set index (`LoomCompletionIndex`) so queries over thousands of items complete in well under 16 ms. It is context-aware and respects document trust and imports:
  - `import …` suggests libraries permitted by the document's trust (`.untrusted`, `.user`, `.app`);
  - `lib.` offers that imported library's functions. Large libraries are organized into subgroups (`lib.group.`). Source arguments with a fixed set of string values offer those values;
  - `await …` and `await(timeout: …) …` in actions suggest async library functions and local async helpers. Signature help and hover identify the overload used at the call site;
  - views, prelude components (from `LoomPrelude`), document components and functions, module exports, stdlib functions (including method syntax), timers (`after`, `every`, `debounce`, `throttle`, `.cancel()`), types and enum cases;
  - the plugin reference includes `plugin`, `network`, and manifest extension points. When comparing `context.point` or `input.point` to a string, completion offers the registered point names. Plugin calls run through the plugin compiler and host;
  - `.modifiers` (view modifiers, `Span` modifiers, and 3D modifiers inside `Scene3D`);
  - theme colour tokens inside `.color(.…)` / `.background(.…)`;
  - font styles in `.font(.…)` and enum values;
  - `$state` bindings and typed record fields (`record.field`);
  - l10n keys inside `l10n("…")`, image names inside `Image("…")` / `RowIcon(name: "…")`, and expressions inside `\(…)` string interpolation.
- **Signature help.** While typing arguments, both the status bar and a floating signature popover highlight the active parameter (positional or labelled) with its type and summary.
- **Hover docs & jump.** Hovering over any identifier in code opens a floating documentation popover showing the full entry (signature, kind, trust/permission, summary, parameters, return shape, example or prelude definition). ⌘-click or ⌥-click jumps to a document-local declaration (`state`, `component`, `func`, `type`, `enum`) or opens the symbol's entry in the Library Browser.
- **Library Browser.** Click **Library** in the top bar (or press ⌘⇧L) to toggle a searchable, filterable sidebar (`All`, `Libs`, `Prelude`, `Stdlib`, `Views`, `Mods`) listing every symbol available at the document's trust level, grouped by library/feature with `imported` badges, full documentation, and an **Insert** button (adding a missing `import <lib>` on a separate line, including after an unterminated final import). Source edits refresh the catalog after a typing pause. Search, filters, and insertion use the latest source immediately.
- **Editing keys.** In code, `() [] {} ""` auto-pair, Return between braces opens a block and typing a closer dedents. Inside strings and comments, brackets are ordinary text. An escaped quote at the end of a string keeps the closing quote. Code inside `\(…)` retains its usual pairing rules. ⌘/ comments lines, ⌃I formats and returns the caret to the indentation on the same line in LF and CRLF documents, ⌘⇧L toggles the Library Browser and ⌘F opens Find. Edits support undo.

The developer editor refreshes syntax colors from the full source when an edit touches an existing multiline comment or string. It keeps complete strings and comments before a lexing error and resumes highlighting on later lines. It highlights ordinary edited lines locally. The embedded `LoomCodeEditorView` refreshes JSON syntax colors for the edited line when line boundaries and string escapes allow it. Edits that can affect other JSON lines use a full highlight.

## Preview

- **Updates.** It recompiles 120 ms after the last keystroke and keeps state across edits. The status bar shows compile and render time, node count, binary size and layer count.
- **Inspecting.**
  - With Inspect on (or with ⌥ held), hovering outlines the element, displays a floating `kind · W × H` HUD pill, and clicking jumps to its code and selects it in the Tree tab.
  - Moving the caret outlines the element it belongs to (the compiler's source map).
- **Device frames, zoom, and environment.** Presets for **Fit**, fixed widths (`320`, `380`, `480`, `640` pt), **Floating Panel**, **Side Panel**, **Widget Small** and **Widget Large** over a dot-grid stage; zoom from 50% to 200% (`⌘+`/`⌘-`/`⌘0`) with unscaled inspector coordinates; Day/Night/Current theme switcher; RTL, raster scale (`Auto`/`1×`/`2×`/`3×`), locale (`Sys`/`EN`/`DE`/`AR`), overlays (Bounds/Perf/Keys) and Reset state.
- **State.** The State tab edits slots live (checkboxes for booleans, literals for the rest). Events lists every `emit`.

## Captures

Screenshots of the editor with its panes open:

- [Diagnostics](screenshots/editor/editor-after-diag-day.png)
- [Command palette](screenshots/editor/editor-after-palette-day.png)
- [Tests](screenshots/editor/editor-after-tests-day.png)

## Local mockup images

Debug mockups can refer to an image beside the mockup with `Image("mockup:photo.png")`. For local files with a filesystem generation identifier, the built-in source reuses the image across slots and viewport sizes while that file generation stays the same. Its image cache targets 16 MiB and 64 entries. Hosts that provide a decoder keep their own loading and cancellation behavior.

## Demo gallery

The [Demo tools guide](demo.md) covers the developer toolbar, panes and fixtures.

`LoomGallery` (`Sources/LoomTools/Gallery/`) is a set of documents in sections (`LoomGallery.sections`; the browser sidebar shows a header per section and the filter matches section names too) with live examples of everything the engine does, opened by the **Demo** button in the editor's top bar (shown when the host sets `LoomEditorView.openDemo`) or from wherever the host offers it. Each section has a title, a one-line note and a working example; Inspect (or ⌥-click) on an example jumps to its code. Pages:
- **Layout:** stacks, Grid, LazyGrid with grow/shrink reflow, List with sticky headers and swipe actions, horizontal ScrollView, Pager, Wrap, ViewThatFits.
- **Text:** fonts, spans and links, markdown, spoilers, custom emoji, Quote and CodeBlock, selection, the counter, TextField, SearchField, CodeField, RichInputRow.
- **Controls:** Button states, Toggle/Switch/Checkbox/Radio, Slider (plain, the `lineWidth:` knob slider, vertical), StepSlider, Segments, DatePicker, TimePicker, ColorPicker, `ui.menu`, `onMenu`, inline `Menu`, tooltips, keyboard focus.
- **Visuals:** shapes, Path and Svg, gradients (linear, radial, wallpaper, shimmer), shadows, animated blur, glass and glassGroup, backdrop blur and materials, particles, replicate and spoiler dust, shaders and MetalView, PieChart and Path/Rect charts.
- **Motion:** transitions (fade, pop, slide, bounce, grow|shrink), spring curves, a 3D flip, keyframes with restart and scrub, matchedGeometry, reveal and content transitions.
- **Media:** symbol and theme images, crossfade, content modes, Svg, Lottie, stickers, custom emoji, hosted video with `aboveNatives`.
- **Loom2D** and **Loom2D + native views:** a physics scene (drag, joints with a motor, collisions, shake, confetti), and bodies resting on a native text field and switch, drawn over or under them.
- **Loom3D** and **Loom3D + native views:** meshes, voxels, lights, shadows, PBR, spin and move, picking; and a `Panel3D` of real controls in the scene with a native field over it. A view hosts one Physics world and one Metal scene, so each combination is its own page.
- **Games** (`GalleryGames.swift`): six small original games with keyboard and mouse controls, a score and a restart, and the Message Finder; click the game first so it gets the keys. 2D: Shard Breaker (brick breaker, `p2d.body` keeps the comet's speed), Lantern Leap (platformer: `p2d.raycast` ground check, a kinematic mover, sensor lanterns), Comet Sweep (top-down shooter: spawned bodies, `bullet: true`, `p2d.burst` sparks). 3D: Grotto Tilt (tilt maze: `g3d.gravity`, sensor pits, follow camera), Slab Stacker (stacking with real 3D physics, `on collide3d` with the ground ends the round), Canyon Glide (fly-through: `on tick` flight, follow camera, streamed gates, `g3d.hit` spires).
- **Loom2D** capability pages (`GalleryEngine.swift`): joints and motors (a motorised revolute rotor, a rope chain, a revolute bridge, a prismatic lift, a weld), picking and hit tests (`p2d.pointQuery` on click, a `p2d.raycast` laser on drag with the hit point and normal), and a stress page (up to 2400 bodies with an fps readout from `time.frame()`).
- **Loom3D** capability pages: lighting and shadows (sun azimuth and elevation, orbiting point lights, ambient and fog), materials (a PBR roughness × metalness grid, unlit vs lambert vs PBR), joints and motors (hinge motor, slider lift, ball-joint chain, spring, fixed), picking and hit tests (`on tap3d` pins, `g3d.raycast` normals, `g3d.hit` overlaps), camera controls (perspective, ortho and follow cameras built from state) and a stress page (up to 2000 rigid bodies or 10000 instanced spinning nodes, fps readout).
- **Native + 2D** (`GalleryNative.swift`): native sliders, switches, a text field and buttons drive gravity, wind, colour, a motor and the clock live; balls bounce off the frames of a real text field, switch and button, and a slider moves the field while its static body follows.
- **Native + 3D**: a 3D object viewer beside a native settings form (shape, PBR material, orbit and zoom camera, lights, shadows); liquid glass, a backdrop-blurred HUD and native controls over a live scene; native text and tappable emoji on `Panel3D` layers and texture panels.
- **State and logic:** state and bindings, functions and lambdas, list actions, `emit` (see the Events tab), `l10n` and `plural`, theme tokens and light/dark pairs (use Day/Night), accessibility.
- **Also in Basics:** Charts, Storage, Loom Language, Async & Await, JSON, dates and types, and Parallel work and messages (a scoped runtime at user trust); further sections cover **Game core** and **Audio**, and Loom2D and Loom3D add soft bodies, ropes and cloth, fluids, a joints playground, fields and buoyancy, animated and glTF models, a character controller, vehicles and ragdolls, and flight.
- **Message Finder:** a courier fetches the best match for a search over messages the host supplies, through the library the host profile's tooling names (`tooling.galleryMessages`, with `messages.recent` and `messages.search`; `inbox` by default). The host implements those functions.

Gallery documents compile with app trust and the host's libraries. In a host they get the host's media and image sources, so Lottie, stickers and custom emoji are real; headless runs draw stubs. `EditorTests.testEveryGalleryPageCompilesAndRendersWithAppTrust` compiles and renders every page.

The Journal updates the text that enters and leaves its 500-entry trace window. Appending a record leaves existing text in place, including the current selection.

## Tree

The **Tree** tab (next to State and Events) shows the element tree of the preview: kind and `#id`, the frame in the preview, the number of Core Animation layers in the element's subtree, and flags (`hidden`, `culled` for an element that has no rendered layer now, `lazy n` for a lazy list). Selecting a node outlines it in purple in the preview and moves the caret to its code (the nearest element with source); picking an element in the preview (Inspect or ⌥-click) selects its node. It refreshes after each compile and, while the tab is shown, a quarter second after preview updates. The element tree opens its first levels for a new preview and preserves collapsed branches when the same preview refreshes. When scrolling a large tree, the outline reuses offscreen labels for newly visible rows.

## Saving

- **⌘S** writes `<overrides>/<id>.loom`, and the running screen reloads in place.
- **Live** applies every successful compile.
- **The contract.** A screen that drops a state slot of the bundled screen is shown with a warning and is not applied. Revert loads the bundled source.

## Programmatic use

These calls drive the editor the same way the tests and the shot tool do; automation and AI agents can use them too:
- `type`, `select`, `acceptCompletion`, `triggerCompletion`, `moveCompletion`, `showSignatureHelp`, `hoverCode(at:)`, `hoverCode(symbol:)`, `hideCodeHover`, `jumpToDefinition(at:)`, `jumpToDefinition(symbol:)`, `setLibraryBrowserVisible`, `searchLibraryBrowser`, `filterLibraryBrowser`, `selectLibraryBrowserItem`, `insertSelectedLibraryBrowserItem`, `pick(previewPoint:)`, `hover(previewPoint:)`, `setInspecting`, `selectTheme`, `selectWidth`, `showTree`, `selectInTree`;
- read back `source`, `title`, `selectedCode`, `completionLabels`, `completionItems`, `completionSelectedDoc`, `signatureHelp`, `isSignaturePopoverVisible`, `hoveredDoc`, `isLibraryBrowserVisible`, `libraryBrowserItems`, `libraryBrowserSelectedDoc`, `errorText`, `outlinedNodes`, `treeRows`, `treeSelection`.
- `LoomEditorBrowserView` / `LoomEditorBrowserWindow` put a sidebar of `LoomEditorBrowserItem`s (title, subtitle, a configuration factory) beside the editor; a host uses it for its screen list and the gallery.

## Rules and pitfalls

- Compiler diagnostic lines and columns identify the same token in LF and CRLF documents. The editor converts them to UTF-16 ranges for AppKit, underlining the full identifier or grapheme at the diagnostic location.

- The preview compiles at the configuration's `trust` (`.user` by default). Preview a plugin at `.user` and a widget at `.untrusted`, or calls that the host will reject work in the editor.
- The installed in-process compiler can reuse parsed syntax for an app-trusted file import when the source bytes match. Each compilation still resolves and validates imports, checks the module limits and links a fresh graph. The cache is bounded by entry count and retained source bytes.
- An override saved from the editor must keep every state slot of the bundled screen; the editor warns and does not apply one that drops a slot ([overrides.md](../overrides.md)).
- Close tabs you no longer need (`⌘W`): each open tab keeps its own `LoomView` and `LoomRuntime` alive.
- Headless shots of the editor draw host media and images as stubs unless the configuration supplies `media` and `images`.

## Watch and "why did this update" (design, not built)

The Profile pane answers "what took the time". Two inspector features would answer "what is the state now" and "why did this re-render"; both can be built on hooks that exist today.

- **Watch expressions.** A Watch list in the State tab takes a state path (`farm.plots[3].crop`) or a Loom expression. The editor compiles each entry as a one-expression document against the screen's state slots (`LoomCompiler.compile` with the same prelude and modules), evaluates it after every `flush()` of the preview runtime with `VM.eval` over `runtime.slots`, and shows the value with the redactor applied. Cost is paid only while the pane is open; nothing in the runtime changes.
- **Last evaluation reason.** `LoomDiagnostics.onDirty(id, flags)` and `onRender(reason)` already report which element became dirty and why. To name the cause, the runtime would record, per element, the changed slots that intersected the element's expression dependencies (`Expr.deps`, `fieldDeps`) in the flush that dirtied it, behind the same diagnostics build flag as the journal. The Tree tab then shows "updated because `tick` changed (Text.text, farm.loom:8:13)" for the selected element, using `Document.symbols` for the site. This touches the runtime's dependency tracking, so it should land after the reactivity work.

