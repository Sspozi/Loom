# Shaders

How Metal shaders reach a Loom view: the built-in shaders every document may use, `shader` blocks in app documents, `.metal` files in a Swift package, the trust rules and how shaded views render. Read it before adding a visual effect with `.shader`, `.colorEffect`, `.distortionEffect`, `.layerEffect` or `MetalView`. The authoring guide (macros, `u.args`, the built-in table) is [Sources/LoomCompiler/Docs/shaders.md](../Sources/LoomCompiler/Docs/shaders.md), also printed by `loomc docs shaders`.

```loom
shader glowPulse """
LOOM_COLOR_EFFECT(glowPulse) {
    half4 tint = loom_color(u.args[0]);
    return color + tint * half(0.3 + 0.2 * sin(u.time * 3)) * color.a;
}
"""

Text("Premium").padding(8).background("accent").cornerRadius(8).colorEffect("glowPulse", "gold", animated: true)
```

## Where shaders come from

| Source | Who may use it | Compiled |
|---|---|---|
| Built-ins: `identity`, `grayscale`, `tint`, `shimmer`, `noise`, `wave`, `ripple`, `pixellate`, `glow`, `aurora`, `gradient`, and the instanced `atlas` and `quad` | Every document, including untrusted ones | Shipped in LoomUI's metallib |
| A top-level `shader name """ … """` block | App-trust documents only | Ahead of time by `loomc`, or at load from the source in the document |
| A `.metal` file in a Swift package, registered with `LoomShaders.register(bundle: .module)` | Documents rendered at app trust | By SwiftPM or Xcode into the package's `default.metallib` |

A name is looked up in the document's own library, then in registered package libraries, then as `loom_<name>` among the built-ins. An unknown name, or no Metal device, shows the plain view.

## Shader blocks

- The compiler checks that the block defines `LOOM_COLOR_EFFECT(name)`, `LOOM_DISTORTION_EFFECT(name)`, `LOOM_LAYER_EFFECT(name)` or `LOOM_FILL(name)` with the block's own name; that each call's kind matches (`MetalView` needs `LOOM_FILL`, `.colorEffect` a colour effect, and so on; `.shader` takes any effect); that a call passes no more arguments than the body reads; and that literal colours and numbers go where the body reads `loom_color(u.args[i])` or a number. It stores the source in `meta["shaders"]`.
- `loomc` compiles the blocks with `xcrun metal` and `metallib`, embeds the library in the `.loomb` (`meta["shaderLibrary"]`) and reports the first Metal error at its `.loom` line. A document shipped this way compiles nothing at run time.
- A document that carries only source (an app-trusted development override) compiles it at load with Metal's out-of-process compiler (`makeLibrary(source:)`); its views stay plain until the library is ready.
- Each document has its own library, keyed by a hash of its program, so two documents may use the same shader name. At most 16 document libraries are kept, least recently used first out.

## Package shaders

Write the function in a `.metal` file in your package's target, with the same macros from `Sources/LoomUI/Shaders/LoomShaderHeader.metal` (include it by a path relative to your file):

```metal
#include "LoomShaderHeader.metal"

LOOM_COLOR_EFFECT(premium_glow) {
    half4 tint = loom_color(u.args[0]);
    return color + tint * half(0.3 + 0.2 * sin(u.time * 3)) * color.a;
}
```

Call `LoomShaders.register(bundle: .module)` once before a screen uses it, then `.colorEffect("premium_glow", "gold", animated: true)`.

## How shaded views render

- One shared `MTLDevice`, command queue and pipeline cache, created on first use.
- A shaded element always has its own layer. Its children render into a detached source layer; its own background, border and contents are held aside while it is shaded, and a sublayer shows the result. Shadow, mask, blur, opacity and transforms stay on the element's layer and apply to the output.
- A view that redraws on demand renders into a ring of at most three BGRA `IOSurface`s and sets the finished one as its sublayer's contents in the same transaction. It never waits for a drawable on the main thread: when every surface is still on screen, the view keeps its last image, counts a skipped frame (`skippedFrames`) and draws again 4 ms later. Only an `animated: true` view makes a `CAMetalLayer`, presented from the render queue. When a view goes away, its surfaces wait one second in a shared pool (`LoomShaderSurfacePool`, at most 8 MiB, purged with the other caches) for a view of the same pixel size, so a view that replaces another, such as a mode switch, allocates nothing.
- The content is captured with `render(in:)` only when the subtree's layers change, including when asynchronous text or images arrive. A static shader drops its input texture after drawing, and keeps it once its arguments start changing so later changes redraw without a new capture.
- Arguments bind to state: a change redraws the shader and never relayouts. Drawing is on demand and presented in the same Core Animation transaction as the layer tree, so geometry and content change in the same frame. An update that changes only a shader value, an instance list or the element's opacity or transform redraws that one view without the render walk; a full render refreshes only the `MetalView`s of its own `LoomView`. A glyph atlas resolves its font once per theme and backing scale.
- Animated shaders (`animated: true`) tick from one shared display link, only while their window is visible, and pause when occluded, in Low Power Mode and with Reduce Motion. Nothing runs at rest.
- `MetalView` output is clipped to the view's `cornerRadius`.
- Native controls (switches, text fields, hosted media) are views above the layer tree and are never shaded.

## LoomDesktop

GPUI gives a host no way to run its own shaders on Windows, so LoomDesktop draws the built-in `MetalView` fills on the CPU on every desktop system. `gradient`, `aurora` and `meshGradient` are evaluated on a 128 × 128 grid that GPUI scales to the view, within 2 levels of the shader's colours. `blob` is a path. A frame evaluates at most 16 such grids; further views start with 16 × 16 points, and those that stay still sharpen in the next frames.

On a fill, `clock:`, `passes:` and `animatesArgs:` are ignored. An animated fill runs at normal speed, also in Low Power Mode, and stands still with Reduce Motion. With `.mask(image:)` a fill is not drawn. `atlas`, `quad` and custom Metal are not drawn: the view stays plain.

The built-in shaders over a view's content (`grayscale`, `tint`, `shimmer`, `noise`, `wave`, `ripple`, `pixellate`, `mosaic`, `glow`) also run on the CPU. The host draws the view into a bitmap at the window's scale and applies the shader's formula to it. The view's own shadow and `.blur` stay outside the effect, and a shadow with `path: false` has the shape of the effect's result.

Blur passes run after the shader over a view's content, also after `identity`, with `edge`, `within` and `linear`. The bitmap has fewer pixels when the blur is wide, and `scale` is ignored. A changed radius jumps. A chain with a custom pass is not drawn: the view stays plain.

- A still effect is computed once and kept while neither the content nor the arguments change. A moving one keeps the bitmap and computes only its pixels in each frame. Its bitmap has at most half a megapixel, so a larger moving view gets softer. One megapixel takes from 6 ms (`tint`) to 55 ms (`ripple`).
- The effect is drawn only where the view is visible, with a margin for the pixels that it moves. In a turned view and under a shadow with `path: false` it is drawn whole.
- `.alphaMorphology` is drawn by the same code and has the same limits. It is applied after the shader of the view, and computed again only when something in it changes.
- With Reduce Motion a moving effect stands still, and `mosaic` shows the sharp view. `mosaic` asks for no more frames once every cell is sharp.
- The view stays plain with `passes:`, and when it contains an emoji, an inner shadow, glass or a `.blend(...)`. Scroll views, text fields and media stay plain too. A rotated, mirrored or skewed view keeps its effect where the renderer can turn a bitmap, else it stays plain.

## Watchdog

Each draw reads the command buffer's GPU time. Three frames in a row over budget, 8 ms at app trust and 2 ms below it, switch that shader off for that library and show the plain view.

## Benchmark

`swift run -c release loombench` at the repository root runs the same wave shader over the same card in Loom (`.shader("wave", animated: true)`) and in SwiftUI (`.layerEffect` in a `TimelineView(.animation)`), with one card and with six, animated and static, each in a fresh process.

## Rules and pitfalls

- Custom Metal needs app trust at compile time and at render time. In user and untrusted documents a `shader` block is a compile error, and `.shader` accepts only the built-in names.
- Below app trust every numeric shader argument is clamped to ±64.
- `u.time` advances only with `animated: true`.
- Return premultiplied colours; `loom_color(u.args[i])` premultiplies a colour argument for you.
- A shader that is too slow is switched off silently (see [Watchdog](#watchdog)); check the GPU time before shipping a heavy effect.

## Independent samples

A shader's first fragment texture remains its own content. App-trust documents may supply two further textures and Metal sampler states, with normalized coordinates and independently selected filtering and addressing. The [authoring guide](../Sources/LoomCompiler/Docs/shaders.md#independent-texture-inputs) contains a compilable example. Registry images and layer captures use premultiplied sRGB bytes. Seeded noise uses the high byte of a wrapping 32-bit linear congruential generator, advancing with multiplier 1664525 and increment 1013904223 in row-major order. It uploads to an R8 texture.

Input preparation shares a serial worker. Each consumer retains its textures until its specification or source changes. A source element is rasterized from its layer tree on the main queue outside the renderer's commit, with the source kept in place. Core Animation presentation changes can request new captures on the view frame clock. Protected subtrees and feedback through a containing or contained element are excluded. The renderer checks the document's current trust before resolving assets and enforces the ordinary shader GPU watchdog. Reservations cover at most 32 MiB of input pixel payload across preparing, retained and in-flight textures.

## Passes

`passes:` on `MetalView`, `.shader`, `.colorEffect`, `.distortionEffect` and `.layerEffect` runs a chain after the named shader, in one command buffer. Each pass writes an intermediate texture that the next one reads; the last writes the drawable. The [authoring guide](../Sources/LoomCompiler/Docs/shaders.md#passes) has the syntax.

- **Blur.** `["blur": radius]` is a separable Gaussian, horizontal then vertical, with σ = `radius` points (at most 100); `["blur": [x, y]]` gives each direction its own σ, which is what a blur stretched by a non-uniform scale needs. Weights are computed on the CPU and paired so one bilinear tap reads two texels (at most 64 taps a direction); a σ above 40 source pixels first halves the input with bilinear 2 × 2 averages until it fits. The horizontal pass reduces only the width and the vertical pass only the height, so each decimation is filtered by its own Gaussian. Edges read transparent black; `"edge": "extend"` repeats the edge pixels instead (a clamp-to-edge sampler), as an image blur with edge extension does. Blur passes are built in and allowed at every trust.
- **Custom passes.** `["shader": name, "args": [...]]` runs a document or package shader (app trust at compile and render time) with the previous output as its content (`color`, `layer.sample`) and the element's own unprocessed content as `inputs.source(position)`. The independent `textures:` are bound to every pass.
- **Resolution.** `"scale"` (0.125…1, or `[x, y]` per axis) sets a pass's output size relative to the view's pixels, rounded to whole pixels. `u.scale` is the output's pixels per point and the content is sampled at its own scale (`u.contentScale`), so a shader is written in points whatever the resolution. A reduced last pass is upsampled into the drawable by a bilinear copy.
- **Intermediate textures** are private `bgra8Unorm` render targets from one process-wide pool: reused within a frame as soon as a pass has read them, returned when the command buffer completes, at most 64 MiB alive and 16 MiB idle, and drained when the last view with passes goes away. A frame that would exceed the cap draws the plain view.
- **Animation.** Under `.animation` (or an update's curve) a change of numeric pass values (blur radii, custom pass arguments) is interpolated on the view's frame clock along that curve, including springs, so a blur radius animates without document work per frame. A change of the passes' shape (count, shader names, scales) jumps.
- **Budget.** The watchdog times the whole chain: 8 ms at app trust and 2 ms below it, three frames in a row, switch it off.
- **Unchanged sources.** A `MetalView` that fills itself, is not `animated` and has no instances or texture inputs keeps the image its own shader drew (`LoomPassSource`, one pooled texture per view) and redraws only the passes while the shader's name, arguments and pixel size stay the same; `u.time` doesn't advance there, so the image can't depend on when it is drawn. A wallet card's bevel is a clear source under a pass whose arguments follow the tilt, so a tilt frame encodes one pass instead of two (`ShaderFastPathTests.testAnUnchangedSourceIsDrawnOnceWhileItsPassesChange`).
- **Cost.** A shader without `passes:` encodes exactly as before; the only addition to every shaded draw is binding the content texture a second time at `texture(3)` for `inputs.source`. Documents without shaders don't reach this code.

## Still MetalViews

`MetalView(..., still: true)` renders into a BGRA `IOSurface` tagged sRGB (`kIOSurfaceColorSpace`, the drawable's colour space), waits for the GPU and sets the surface as the contents of a plain sublayer. Nothing is read back to the CPU, and the window server matches the surface's colour on the GPU as it does for the drawable; a `CGImage` in the same place would be colour-converted on the CPU at every commit that sets it. Surfaces are cached process-wide under a hash of the shader name, library, packed arguments, passes, instances, pixel size and scale, with a use count: views showing the same key share one surface, and a surface no view shows stays idle until 8 MiB of idle surfaces push it out (`LoomStillShaderCache`). Views with texture inputs render their own surface and skip the cache. The time uniform is 0 so a cached surface doesn't depend on when it was drawn; `animated: true` takes the drawable path. Under a 3D transform the surface is sampled by Core Animation like any layer contents. Release cost (340 × 214 points at 2x): a new render is about 0.6 ms of main-thread CPU and 1.3 ms of wall time; 20 identical views add 2 MB of footprint where 20 drawable views add 26 to 29 MB.

## Instances

`MetalView(name, instances: [...])` draws one quad per record in a single instanced draw call (`drawPrimitives(…, instanceCount:)`) with premultiplied source-over blending. The [authoring guide](../Sources/LoomCompiler/Docs/shaders.md#instances) has the fields.

- **Shaders.** The fragment function is written with `LOOM_INSTANCE(name)` and receives `instance.uv` (0…1 across the quad), `instance.cellUV` (the same point inside the instance's atlas cell of texture input 0), `instance.opacity`, `instance.cell`, `instance.index` and `instance.args` (a `float4`), plus `position` in view points and the usual `u` and `inputs`. The vertex stage is built in (`loom_instance_vertex`): it scales and rotates each quad about its centre in points. The built-ins `atlas` (texture input 0 at the cell, tinted by an optional colour argument) and `quad` (a solid colour) are available at every trust.
- **Data.** Each instance packs into 64 bytes (centre, size, scale, rotation, opacity, cell, cell rectangle, four custom floats), uploaded once per draw into one buffer. Instances are part of the shader value, so a change redraws and never relayouts or recaptures.
- **Cells.** `"grid": [columns, rows]` on a texture input divides it into cells numbered row by row; a glyph atlas input (below) names its cells by glyph. An instance with no width and height takes its cell's size.
- **Motion.** Under `.animation` (or an update's curve) every numeric instance field animates on the view's frame clock. Instances are matched by `"key"` (by position without one), so reordering keeps each instance's own motion. A spring curve integrates each field with its velocity (240 Hz substeps), so a new target re-aims an instance in flight without a jump in position or speed; other curves restart from the shown value. Unmatched instances appear at their target.
- **Trails.** A record with `"trail"` expands into its motion-blur copies in Swift while the list is admitted (`LoomShaderTrail`), with the same arithmetic a document would use, so a moving glyph costs one record instead of up to 18 (`ShaderTrailTests`).
- **Limits.** 512 instances below app trust and 16,384 at app trust, checked by the compiler for literal lists and at run time. Fields are finite and clamped to ±10⁶; opacity to 0…1; `"cell"` to 0…65,535; at most 4 `"args"`.
- **Cost.** Documents without `instances:` don't reach this code: the state checks one optional field and the plain draw path is unchanged.

## Glyph atlases

A texture input `["glyphs": "0123456789.,", "size": 32, "weight": "semibold"]` renders each distinct grapheme of the string into one cell of an atlas, so instances can draw text one glyph at a time (rolling digits, morphing amounts) without capturing a live text view.

- **Same text stack as `Text`.** The font comes from the theme's `font(_:)` with the same `FontSpec` fields `Text` uses (`size`, `weight`, `design`, `font` for a named style, `digits`), and each glyph is a `CTLine` drawn with `CTLineDraw` into a premultiplied sRGB bitmap at the view's backing scale, white, without font smoothing, so a tinted instance reproduces CoreText's coverage (the test matches `CTLineDraw` within 2 levels).
- **Cells.** All cells have one size: the union of every glyph's ink and typographic bounds plus one point, rounded out to whole pixels, so baselines line up across cells. Each glyph's origin sits at the same whole-pixel position in its cell. An instance with `"glyph": "7"` and no width or height is drawn at its cell's size with `"x"`, `"y"` as the glyph's baseline origin; `"cell": i` addresses glyphs by their order in the string.
- **Building.** Layout runs on the main thread once per string, font and scale (cached on the input); drawing and upload run on the shared texture worker, like the other inputs. At most 256 distinct glyphs, 16 cells a row, and the usual 2,048-pixel and 1-megapixel limits per input.
- Glyph atlases are texture inputs, so they need app trust like the others.
