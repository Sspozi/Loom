# Performance

Loom is built so that the work an update, a scroll event or a theme switch does is proportional to what changed, not to the size of the screen, and so that nothing runs while a screen is at rest: no timers, display links or polling unless an animation, a physics world or a playing medium needs them.

## Reactivity and updates

- **Fine-grained dependencies.** Each expression records the state slots it reads. A change re-evaluates only the dependent properties, and a property whose new value equals the old one is dropped. Paint-only changes skip layout. A dependency set stores the words for slots above the first 64 only from its first non-empty word, so checks, unions and memory skip the empty words below it.
- **Field-level dependencies through calls and lets.** A record slot read as `s.field` depends on that top-level field only. An expression that passes a slot to a function (or calls one that does) is marked `refinable` when the document is linked; the first time a record change with known keys reaches it, a stack-flow pass over its bytecode (`LoomReadFlow`) follows every slot to the instruction that consumes it, and `LoomArgumentReads` gives each called function the fields each parameter reads, through nested calls, recursion (a fixed point) and lambdas. Anything else (a builtin, a comparison, a ternary that returns the record, a `let` alias inside a function, a backward jump) counts as the whole record. The result is cached per runtime, so decoding and expressions that never pass a slot cost nothing extra. When a view `let` rebinds, its subtree re-evaluates only the expressions that read the changed locals, and a `let` holding a record passes on its changed top-level keys, checked against a per-expression summary of the locals it reads (cached on first use). On a farm-shaped document (60 plots, a HUD, a 40-row window; `ReactivityTests`, Release) a selection change costs 80 evaluations and 33 µs instead of 148 and 88 µs; when the record goes through `let`s, 83 and 63 µs instead of 220 and 109 µs; with hand-written copies that drop the UI fields, 81 and 25 µs instead of 83 and 34 µs.
- **Paint only what changed.** `opacity` and transform changes (`scale`, `rotation`, `offsetX`, `offsetY`, and a new `transform(matrix:)` or `rotation3D` value) set only that layer property instead of repainting the layer. When an update changes nothing but such properties, it skips the render walk (the motion path, `Renderer.motionRenders`): it also takes a `Rect` whose literal background changes to another literal colour (`Element.backgroundPaint`, recoloured in place), a stack whose drawn subtree holds no lists, scrolls, text fields or native controls (the whole container moves), and a `MetalView` whose only change is its shader value (`Element.uniformPaint`, redrawn alone through `Renderer.uniformRenders`). An update that changes no element skips the render entirely, so the `MetalView`s beside it keep their last image. `LayerMotionTests` and `ShaderFastPathTests` fail if an update of these kinds walks the tree. An element whose frame moved is repositioned, not repainted, and a layerless container passes a reposition to its children only when it moved itself, so a change inside a stack does not revisit its untouched siblings. Inherited font and colour changes reach text descendants only when the container's font or `foreground` value actually changed.
- **Native media controls.** A `Media` element's control is reapplied (`LoomNativeControl.update`) only when it is created, its element changed (its style stamp), the theme changed, its size changed or its rect in the view moved (a scroll, a resize, a layout shift); an update that leaves the element where it was only places the view. A host control that redraws on every `update` (the wallet amount field's 3D diamond re-rendered its Metal content three times a frame) now redraws only when the document changes or moves it (`NativeMediaUpdateTests`). Text fields and other field inputs are still reapplied on every update.
- **Shared glyph atlases.** A glyph atlas texture (`textures: [["glyphs": …]]`) and its layout are shared by every `MetalView` that asks for the same glyphs, font, features, outline and scale: a view created later (the wallet amount field adds a melt view per changed digit on each keystroke) binds the texture already built instead of laying out, rasterising and uploading the atlas again. Textures are held weakly and go away with their last view (`ShaderFastPathTests.testMetalViewsWithTheSameGlyphAtlasShareOneTexture`).
- **Raised layers.** Content lifted above native views (`.aboveNatives()`, content over `Media`) is re-placed after every update, but a Core Animation transaction is opened only when a raised layer's bounds, position or corner radius actually change; before, every update committed one more transaction for nothing, twice a frame on the wallet amount field (`RaisedPlacementTests`).
- **Relayout boundaries.** A changed element inside a `VStack` row is re-measured under its old proposal first; when its size is unchanged it is re-placed in its old frame and the row's siblings are not visited. Texts, fixed-size elements and `ZStack`s of intrinsic children reuse their measured size for proposals that cannot change it, so a ticking label or badge in a long list re-places only itself.
- **Picture sizes.** A `LoomImageSource` without its own `imageSize` starts a load to tell a picture's natural size, so layout does not ask where the answer cannot change a frame: for a picture that fills a `ZStack` of known size (a `frame`, a percentage of the width, an `aspect`), directly or together with shapes in a `ZStack` that fills it, as in a media tile (`PictureMeasureTests`).
- **Shrinking a row.** When the children of an `HStack` do not fit, they shrink in `priority(n)` order: the pass sorts them once and counts the lower-priority siblings left by binary search, so it costs O(n log n) in the number of children for any mix of priorities.
- **Eager grid rows.** `Grid` measures each cell and keeps one maximum height per row. Placement uses that height for every cell in the row.
- **Scroll and size bindings.** `ScrollView(offset: $y)` and `.geometry($g)` write their slot only when the value changes, in the same update as the scroll or the layout; when the new value changes the layout, the view lays out again in that update (at most twice). After a layout, a `.geometry` value that flips back to its previous value within 0.25 s is not written again, so a layout that depends on its own size settles. Views without these bindings cost nothing.
- **Selector index.** An expression like `selected == i` is indexed by the row's value. Changing `selected` touches two rows, not every row.
- **Row scopes.** Each `for` row and each `let` owns one scope holding its locals. Every element under it shares that scope, so a changed item is written once per row, and a keyed reconcile updates rows in place.
- **Hot expressions.** Expressions that run often are fused into a faster form after they have run a few times, and numeric expressions run over unboxed values. The fused form lives only in memory; the binary format does not change. Inside the fused form, scalar math (`sin`, `cos`, `tan`, `atan2`, `pow`, `floor`, `ceil`, `round`), boxing, register moves, constants, local and slot reads and value arithmetic run in the dispatch loop, which takes its register spans once per entry; only builtin calls, string, collection and record work leave it (`Kernel.slowSteps`, `KernelTests`). On the wallet amount field (Release, interleaved runs) this cut main-thread time per animation frame by 17% and per melt frame by 20%.
- **Short-circuit operators.** `a && b`, `a || b` and `a ?? b` skip the right side once the left side decides the result (falsy, truthy, not nil) in the interpreter, the FastTree walk and its scalar program, and kernels (the `shortCircuit` instruction, format 10). A right side that only reads one value (a constant, a slot, a local, a field of either, an empty list or record) keeps the eager operator and its fast paths, so those expressions keep their bytes. Dependencies still come from both sides, so a change on the right re-evaluates the expression as before. On the Telegram chat list with 400 chats, where `filling && i >= 0 && i < 12 && !topicRows()` scanned every row for every row (Release `loom-bench --doc-update`, 5 alternating runs, main-thread instructions): opening 150.8 → 77.6 M (30.1 → 22.0 ms), a selection change 36.4 → 16.9 M (7.0 → 3.9 ms), a changed row 115.4 → 4.7 M (16.0 → 1.4 ms). Settings, the chat header, the composer and search open and update within ±2%.
- **Regular expression captures.** A search thread keeps the full match and the requested group in four inline scalar offsets. The compiled pattern remains shareable across requests for different capture groups.
- **String slices.** `substring` walks to the requested grapheme boundaries and copies the selected text. Short previews avoid traversing the rest of the string.
- **Shared static styles.** A node's leading constant modifiers (`Rect().fill(.surface).frame(width: 40, height: 40).cornerRadius(20)`, a stack's `spacing` and `padding`) are applied once into a shared style the second time the node is instantiated; later instances copy it and apply only the props after that prefix. The prefix stops at the first expression, binding or action, so source order is always respected. The shared style keeps colour tokens, so a theme switch recolours it like any other style. Writing constant modifiers before dynamic ones lets more of a repeated row share its style.
- **Shared document preparation.** Work that depends only on a document is done once per document, not once per view. A runtime takes its node scan (pagers, focus, load-more, geometry bindings and the other flags its init used to collect by walking every prop) and the compiled kernels of its hot expressions from `LoomDocumentCache`. A later view of the same document (the next wallet card, a composer part, a reopened modal) under app trust runs a kernel from that expression's first evaluation instead of interpreting it 16 times and compiling it again; other trust levels keep the interpreter's warm-up and its step metering and only skip the compile. Each view runs its own copy of a kernel (`Kernel.instance()` shares the immutable code and gives the copy its own registers, counters and deopt state), so a kernel that deopts in one view falls back there only. The cache is keyed by the decoded document: copies of a `Document` share its entry, a document whose nodes, root or expressions change (an edit, a live reload, a new decode) gets a new one, and the entry of a document nobody holds any more is dropped when the next document is added. None of the cached work depends on trust, libraries or theme. It keeps at most 32 documents and 4 MB, counted from the capacities of the kernels' arrays, evicting the least recently used, and `LoomCaches.purge()` (memory pressure) empties it. The first view of a document costs what it did. Release, main-thread instructions of the second and later views: `wallet.card` 238.9 → 127.5 M (−47%, two kernels of 395 KB), `chat.input` 1.73 → 1.55 M (−10%, the scan), `chat.header.stack` 0.85 → 0.78 M; a document with no compiled kernels and few props opens as before.

Individual host list edits append to their pending batch in place when several updates share a flush.

## Documents

The lexer classifies ASCII identifier characters by byte value. Other graphemes use Unicode letter and number checks, and token locations retain their UTF-16 offsets and grapheme columns.

Document-only compilation skips the source map. The compiler records view ranges and maps nodes to source when the editor or another caller uses `compileWithSourceMap`.

The parser tracks function and handler names in separate sets while reading declarations. It keeps declarations in source order for code generation and reports duplicates at the original validation point.

A compiled document is small (a typical settings screen is about 2 KB) and decodes in microseconds. The decoded form is compact as well: runs of consecutive child indices are stored as a range, identical property lists are shared across the document, and ASCII string tables skip re-validation. Decoding is bounded and validated; see [security.md](security.md).

When at least eight property lists repeat in a document of 256 nodes or more, the decoder starts reusing recently validated property lists up to 128 bytes long. A hit compares the whole encoded list and charges its constant values to the document budget.

Document JSON parsing scans a contiguous byte array within its 64 KiB input limit. Host UTF-8 decoding keeps the string view and accepts its existing caller-defined limit.

JSON decoding converts plain integers from their scanned digits. Decimal and exponent tokens use the existing exact-integer and floating-point conversion, including numbers outside the native integer range.

Type checking a fully populated record literal validates each supplied field once. For a partial literal it finds the first absent required field in lexical order.

The compiler follows direct wrapper calls from known pure functions. Each wrapper is considered once before bytecode generation.

The inliner reuses the expanded size of a function body at the same remaining depth during one compilation. Argument substitutions are still counted at each call site. The recursive size estimate walks arguments, list items, string parts and record fields directly to keep closure frames off the stack when compiling nested expressions on dispatch workers.

After the compiler emits a theme warning, repeated component expansions reuse the diagnostic decision for the same source location and token. Distinct tokens and source locations still produce their own warnings.

Building the documentation search index reuses the stem of recurring ASCII words across its sections. The temporary cache holds up to 4,096 words of at most 64 bytes and is released after each index build.

A document finds its tooltip nodes (`.tooltip` and `.help`) the first time a `LoomView` shows it and keeps them with the document, so a screen created again from the same document does not walk its nodes; changing `nodes` or `root`, or loading a new document, finds them again. `loombench create <sections> <views>` measures `LoomView` creation.

The editor resolves local declarations against their closing brace in one pass after scanning symbols. Closed sibling blocks contribute no local names at the caret, and an unfinished block remains open through the end of the source.

The editor reuses its local-time formatter when appending timestamped events to the Events tab.

The editor can recolor one complete line inside a triple-quoted string or block comment. It verifies the edit against the previous UTF-16 source and adjusts the cached ranges of the block and following tokens. Edits near delimiters or after a change outside the block use a full highlight to restore the lexer context.

Rendered text search reuses the clipped glyph rectangles for each match when checking its visibility and building its highlight path.

A lazy text search prepares the projection document once per `advance` call. Rows share the state size calculation only while the live slots have the same array storage. Each row still runs in a fresh runtime with its own limits. The batch releases the shared data before returning to the run loop.

Rendered text snapshots check single-unit UTF-16 clusters directly for object replacement markers and use the Unicode range search for longer clusters.

Reloading a live view reuses prepared graphics paths, gradients and clips for SVG drawings with identical vector data.

## Lazy lists

A `List`, `List(.horizontal)` or `LazyGrid` instantiates rows only near the viewport and releases far rows.

- Unrealised rows use the height of the first measured row (or the host's `rowHeightHint`), corrected when they are realised. A correction recomputes offsets from that row on in one vectorised pass, never a walk over every row.
- In app documents, a full pass over `.rowHeight(row.height)` reads the field directly. A single row view using only `.sticky(row.header)` or only `.section(row.header)` gets the same shortcut. Every row still contributes to the layout, including offscreen rows. Profiling and lower trust levels keep the usual expression accounting.
- An update that inserts, deletes, moves or changes items costs the size of the edit, not of the list: old and new items are compared from both ends, only the edited range is keyed, and the offsets after it shift with one vectorised add.
- Republishing a list in which most items are the same values costs nothing per unchanged row: realised rows with an unchanged item are not evaluated, measured or redrawn, even when the list is derived in the document (`let shown = filter(rows, …)`), and a change of a value from outside the row only re-evaluates the expressions that read it. `loombench rows 400 20 let-heavy` measures the first population and a 1-of-400 change.
- Filtered and sorted list projections skip source index shifts when a host inserts or removes a row at the tail.
- A batch of host edits that removes or inserts rows in many places, in order from one end of the list to the other, shifts the rows in between about once, not once per edit.
- For an existing `sortBy` projection, Loom tracks how many rows move during a batch of host updates. If repeated shifts become expensive, it sorts the remaining changed positions once and merges them into the existing order. Equal keys keep their source order. The temporary markers and positions last only until the batch finishes.
- When rows above the viewport get their real height, the scroll offset moves by the same amount in the same pass, so visible rows never jump. [list-stability.md](list-stability.md) has the full stability rules.
- A scroll event costs what enters or leaves the viewport: stale rows are found from the realised index span, only rows whose subtree changed are measured and placed, and the containers above the scroll view are not repainted.

Keyed snapshots that insert or remove rows without changing the order of survivors can identify the retained rows in one linear pass. A snapshot that moves an existing row still computes the longest increasing subsequence.

### Prefetch and release

Rows and their layers are built between frames, when the run loop is idle, so a scroll event usually only moves a layer.

| Setting | Default | Meaning |
|---|---|---|
| `lazyMargin` | 1.5 viewports | how far ahead rows are realised; a document sets it with `meta lazyMargin = <viewports>` |
| `lazyGridMargin` | as `lazyMargin` | the same for `LazyGrid`, `meta lazyGridMargin = <viewports>` |
| `lazyRefill` | 1 viewport | an idle pass is requested when fewer realised rows than this are left ahead |
| `lazyKeep` | 4 viewports (grids 1.5) | rows beyond this are released |
| `prefetchSlice` | 1 ms | the most one idle pass spends realising rows before it yields to the run loop |

Layers are created a fixed distance beyond the viewport and a scroll event asks for an idle pass only when the created rows ahead run low, so prefetch runs in batches, not after every event. Rows leaving the keep range are detached by the next idle pass, not by the scroll event. An idle pass renders only when it realised a row in the rendered range, released a row that still had layers, or moved a scroll anchor.

### One Core Animation commit per scroll frame

Every top-level `CATransaction` on the main thread is a separate commit to the render server. While a view's scroll frame clock runs, Loom queues bitmap deliveries (text, flattened rows, images) and idle prefetch passes and applies them at the next frame, before its scroll step, in that frame's one transaction. With no scroll clock running, deliveries apply at once, and nothing new wakes the main thread.

- Host image sources (`LoomImageSource`) that deliver after `loadImage` has returned join the same frame automatically. An image delivered inside `loadImage` (a cached one) applies at once.
- Host code that changes layers from its own signals while a list scrolls should call `LoomView.performOnScrollFrame(_:)`. It runs the closure at once when no scroll clock runs, inside a frame or off the main thread; otherwise it queues it for the next frame, in order.
- Core Animation retains every layer a transaction changes until its commit ends; freeing the last reference there forces a second commit. Engine and host code that removes layers while a list scrolls should pool them or keep them alive past the commit. Row bitmaps replaced during scroll frames are released off the main thread for the same reason.
- A bitmap that lands mid-frame shows one frame later. Inside a frame, `presentation()` reports the previous commit for layers the frame has already changed.
- A view that hosts native views groups their updates in one transaction per scroll step and per update, so they don't commit one by one. That transaction joins the run loop's commit (`LoomFrameCommit.joinRunLoopCommit`) instead of committing on its own, so AppKit's display pass for the hosted views and the idle prefetch land in the same commit. Wheel and frame-clock steps keep their own explicit commit. `ScrollFrameCommitTests` checks both paths with a probe animation that only a commit starts.

### Layers and drawing

- **Static layer tree.** A scroll step moves the scroll layer; rows are created ahead by idle passes and detached in batches, so most frames attach and detach nothing.
- **Row flattening.** A list row with no live controls (toggle, slider, text field, spinner) or animations is drawn on a background queue into one bitmap. A visible row that changes keeps its old bitmap until the new one is ready, and a recycled layer drops its bitmap so it never shows another row's content.
- **Parallel synchronous drawing.** Bitmaps that must be in the current frame (first frame, theme switch, rows reached by a fast fling) are collected during the render walk and drawn concurrently before the transaction commits; equal text is drawn once.
- **Layer economy.** Pure layout containers create no layers, layers are pooled, and culling works on row index windows with hysteresis. In a non-lazy `ScrollView`, culling also reaches down through plain stack and grid containers.
- **Hosted playback.** Hosted players (`LoomHostedLayer.playsMedia`) and native controls that conform to `LoomNativePlaybackControl` start when they enter the viewport and stop shortly after they leave it. With `pacesHostedStartsWhileScrolling`, a view paces starts while it scrolls: a player starts only after it has been visible briefly, a few start per pass, and nothing new starts when the scroll would carry the cell out again before its first frame. The static first frame is shown from the start.

## Text

- Markdown links use a temporary UTF-8 byte array only when the text contains a possible link separator `](`. A host that drops unmatched opening brackets also needs the scan for a lone `[`. An iterative stack tracks open label brackets. Target searches skip past each accepted link and stop at the first missing closing parenthesis, so incomplete links take linear work. Link ranges still use UTF-16 offsets.
- `replace` can normalize a printable ASCII delimiter in long ASCII text with a checked byte pass. It checks the final UTF-8 length before allocating the output.
- `split` scans CRLF separators through the input’s UTF-8 bytes and converts each resulting field once. Bare CR and LF characters stay inside the field.
- CoreText layouts are cached per string, font and width (4,000 boxes, least recently used out). A single-line fast path skips the typesetter. A box laid out at width W serves every width from its used width up to W, since greedy line breaking is monotonic. Colour comes from the context, so a colour change does not relayout. A highlight does not either: spans that differ only in `color` and in a `background` with `backgroundPadding: 0` take the lines of the same text without them. Core Text could shape some texts differently at a change of colour (inside a ligature, next to right-to-left or combining characters, in fonts other than the system's); those are shaped with their spans.
- The text of upcoming list rows is evaluated and shaped on a background queue before the rows are realised, at infinite width and at the widths each text template wrapped at before, so scrolling a list of wrapped text shapes nothing on the main thread.
- When a layout has many texts that need new layouts (opening a screen, a large state change), they are shaped concurrently before layout. The result equals a serial layout.
- Text is rasterised in batches on a background queue, and equal strings share one bitmap.
- Accessibility requests share the parsed text and links when inferring a role and reading the label of a Markdown or span-based Text. Each request reads the current content, including changes made before the next layout.

## Theme switches

A theme switch with the same fonts runs one colour pass over the layers that resolved a colour token: no new context, layout, text shaping or render walk. Shaped text keeps its lines and redraws its runs in the new colours. A font change takes the full path. See [architecture.md](architecture.md#context-theme-and-strings).

## Memory

Caches that hold memory while values keep changing are bounded and are emptied by `LoomCaches.purge()` and by memory pressure:

| Cache | Limit |
|---|---|
| Text layouts (`TextSystem`, per string, font and width) | 4,000 boxes |
| Text bitmaps (`TextRasterizer`) | 4,000 images, 32 MB |
| Glyph ink (`LoomGlyphInk`) | 256 slots per font, 64 fonts, then cleared |
| Learned wrap widths | 3 per text node |
| Images (`LoomImagePipeline`) | 4,096 images, 64 MB; partial stages 1,024, 16 MB |
| `ImageLayer` tinted images | 512, 16 MB |
| Vector rasters | 512, 32 MB |
| Chart labels (`ChartTextCache`) | 1,024 labels, 8 MB; the least recently used go first |
| Drawn boxes, flattened drawings, progress paints, toggle knobs, story rings | 256 / 2 MB, 256 / 2 MB, 256 / 4 MB, 32 / 1 MB, 128 / 2 MB |

Purging also drops the shared spinner frame sets and wallpaper stills and transitions. Layers that are already displaying an image keep it until their contents change.

A `LoomView` that opts in with `imageReleaseDelay` (`nil` by default, from `LoomView.defaultImageReleaseDelay`, so nothing is dropped unless a screen asks) and has been out of its window, or hidden with an ancestor, for that many seconds drops the images its source delivered (`LoomImageSource`) and keeps a 24-pixel copy of each distinct bitmap, made off the main thread. Layers showing the same bitmap share that copy. One timer runs per hidden view and showing the view again cancels it; a visible view never drops. On return, before the first frame, each image is asked for again: an image the source delivers inside `loadImage` (its cache) is back at once, otherwise the source's `thumbnailImage(_:size:scale:)`, or the 24-pixel copy, is shown and the full image cross-fades in when it arrives. An image loaded while the view is hidden is dropped again after the same delay. Flattened rows keep their bitmaps.

A `Text` that shows a new string on every update fills the text caches up to their limits and stays there; it does not grow without bound. An animated `counter()` holds its leaving digits until their fade ends.

## Rules and pitfalls

- Write constant modifiers before dynamic ones in repeated rows, so the constant prefix is shared.
- Keep list rows static where you can: live controls, running animations and watched images keep a row from being flattened into one bitmap.
- A `Text` that produces a new string on every update in many rows fills the text caches; format to the precision the user sees.
- Larger `lazyMargin` or `lazyKeep` values trade memory for fewer realisations while scrolling.
- From host code, change layers during scrolling only through `LoomView.performOnScrollFrame(_:)`, and pool layers you remove.
- Measure Release builds with a run loop, not Debug builds or tight loops over `handle`.

## Measuring

- `loomc profile <screen> [--scenario name]` measures synchronous opening, an update and fixed scroll steps with the main-thread instruction counter. The editor's **Profile → Measure preview** gives the same report at the preview size ([tools/cli.md](tools/cli.md), [tools/editor.md](tools/editor.md)).
- `loombench` renders the same scene in Loom and in SwiftUI, static and animated, and reports frames, CPU, GPU, wakeups and footprint. `loombench hit` measures hit testing and `loombench parity` compares the two renderings pixel by pixel. `loom2dbench`, `loom3dphysbench` and `loomaudiobench` measure the plugins ([loom2d.md](loom2d.md), [loom3d-physics.md](loom3d-physics.md), [audio.md](audio.md)).
- Measure Release builds, prefer instruction counts to wall time, and alternate runs of the base and the changed binary.
- A bench or test that calls `LoomView.handle` in a loop without a run loop lets work the app would run on the next main-queue turn pile up (bitmap deliveries, Core Animation's releases of old backing stores). That is not a leak; drain the main queue between updates (`CFRunLoopRunInMode(.defaultMode, 0, true)`). Background rasterisation uses `DispatchQueue.concurrentPerform`, whose per-thread continuation caches look like growth for the first few thousand updates and then stay flat.

The [layout bench](../Benchmarks/LoomLayoutBench/README.md) replays 28 dense messenger screens on Core Animation and GPUI and compares two builds.

## Replaying display frames in a test

Debug and instrumented Release builds (`-Xswiftc -DLOOM_TEST_CLOCK`) expose `LoomTestAnimationClock(view:framesPerSecond:)`. Create the view with `rendersInitially: false`, attach the clock before its first render, apply the scripted inputs and call `advance()` for each recorded frame. Each view has its own integer frame index. The clock drives its Core Animation layer timeline, frame subscribers and animated shaders together. Shader time starts at the frame where the shader is mounted. Production Release builds omit the hook.

## Host clocks and image caches

- **One app-wide frame source.** Host code that animates outside a `LoomView` (a layer effect, a player clock, a value tween) subscribes to `LoomScreenFrames.shared.link(maxFps:)` or runs a `LoomTween`, never its own `CVDisplayLink`, `CADisplayLink` or timer. A link keeps its own cadence and stops when released; the source runs at the slowest divisor of the screen rate that gives every link its ticks (one 25 fps link: 24 Hz on a 120 Hz screen), commits a frame with several links in one transaction and stops in the background (`isForeground`). Inside a document use `LoomView.loomFrames`, which also stops while the view is hidden (`ScreenFramesTests`).
- **One scoped image cache.** Host image caches are `LoomScopedImageCache`: count and byte limits, idle expiry, entries tied to the screen that showed them (`noteDisplayed`), and idle images nothing else holds parked in `NSPurgeableData`, outside the footprint until a read copies them back (about 18 µs for 512 KB) or finds them purged. `removeUnusedFromAll()` is the memory-pressure hook (`ScopedImageCacheTests`).
