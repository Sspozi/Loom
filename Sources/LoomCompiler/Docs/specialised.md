# Specialised views

Views for particular products: radial and arc progress, voice and audio visualisation, story rings, countdown rings, pie charts and interactive charts. Read it only when a design needs one of them.

These views are leaving the engine: the engine keeps generic drawing primitives, and product visuals are components in the host's prelude, built from `Path`, `Rect`, gradients and masks. A waveform, for example, is one `Path` of rounded bars filled in one colour, and a second copy of it clipped to the played width. New product views are not added here.

[Progress and media indicators](#progress-and-media-indicators) · [Charts](#charts)

## Progress and media indicators

### RadialProgress

`RadialProgress("fetching", progress: p)`

Pass `progress: ["value": p, "finishFadeOnUpdate": true]` to finish the ring's fade-in when its progress changes. Numeric progress values keep the fade-in running. Set the optional integer `updateID` in the progress record to replay a status update even when its glyph and progress value are unchanged.

A round progress control drawn with Core Graphics into two rasters (disc and glyph; the ring, rotated by Core Animation). States: `"remote"` (download arrow), `"fetching"` (cancel cross and ring), `"impossible"` (ring only), `"play"`, `"success"` (check), `"icon"` (with `image:`), `"none"`.
Changes after the first state animate: arrow/cross morph 0.3 s, the arrow flowing into the ring 0.4 s, glyph swap 0.22 s (fade and 0.6 scale), ring fade 0.22 s, progress 0.2 s linear, 2 s ring rotation. Only a layer whose picture changes is redrawn, once per display frame while the transition runs (the view's frame clock, paused while the window is hidden);
resting pictures come from a shared bounded cache, and nothing runs at rest. `.background` fills the disc, `.color` strokes; `lineWidth:` (2), `twist:` (true), `clockwise:` (true), `cancelIcon:` (an image drawn instead of the cross), `iconOffset: [x, y]` (the glyph's offset from the centre), `animated:` (true;
`false` sets the state without animation), `force:` (jump to the progress), `cutout: true` (blend mode `.clear`: glyph and ring are cut out of the disc), `badge: [x, y, w, h]` (an ellipse cleared from disc and ring). 40 pt unless `.frame` sets the size.

Native hosts draw the same control without a `LoomView`: `LoomRadialProgressLayer` (LoomUI) is a plain `CALayer` that takes `LoomRadialProgressProps` (the attributes above, with resolved colours and the cancel icon as a `CGImage`) through `update(_:animated:)`.
Set `frameView` to the hosting view and call `frameViewMovedToWindow()` from its `viewDidMoveToWindow`; transitions tick on one frame clock per window and join the caller's Core Animation transaction, and resting pictures share the element's raster cache.

### InfiniteProgress

`InfiniteProgress(nil)` or `InfiniteProgress(0.4)`, `lineWidth:`, `inset:`

Also written `ArcProgress`.

`nil` spins the indefinite arc (2.5 s grow and shrink, 1.5 s rotation), a number animates the arc to that fraction (0.2 s plus up to 0.45 s for big jumps, ease in-out). `.color` strokes.

### VoiceBlob

`VoiceBlob(level: l, max: 0.3, animated: on, blobs: [[0, 0], [0.7, 0.8], [0.8, 0.9]])`

Speaking rings around an avatar: three shapes (`blobs:` lists the small, medium and big scale range; `[0, 0]` hides one) filled with `.color` at alphas 1, 0.3 and 0.15. A range whose first value is not 0 is a circle (the small blob), the others are random 8-point blobs that morph on Core Animation (one keyframe animation per cycle, ease-out, cycle length from the level).
`level` (0…`max`) scales the blobs, smoothed by `0.9` per 60 Hz frame and played as one keyframe animation with fitted timing; `animated: true` starts the morph and springs the rings from 0.1 (mass 5, stiffness 900, damping 88), `false` freezes the shapes and springs them back to 0.1 (mass 3, stiffness 1000, damping 500, 0.5 s).
Nothing runs on the main thread between cycles or at rest. 40x40 unless `.frame` sets the size.
Changing `max` rescales the current reading even if `level` stays the same. In LoomDesktop, waves with a minimum scale of zero stop requesting frames once they shrink to zero. Waves with a positive minimum can still move in silence. A fixed-size center circle needs no animation frames. With reduced motion LoomDesktop shows still rings.

### GlassWave

`GlassWave(level: l, max: 1.5, rest: 35, crests: 3, amplitude: 20, travel: 16, colors: [a, b], flat: false, animated: true)`

A capsule bar whose bottom edge runs in waves that follow an audio level (a call's status bar). The bar is `rest` points high; below it up to three stacked crests move and a soft shadow falls, so without a `.frame` height the view is as tall as the bar with its deepest wave.
The arguments other than `level` are stored as one record in the `glassWave` property.

    GlassWave(level: audioLevel, rest: 35, colors: speaking ? ["#33c659", "#0078ff"] : ["#0078ff", "#59c7f8"]).fillWidth()

- `level` (0…`max`) is smoothed by 0.93 per 60 Hz frame; it raises the speed and height of the next wave shapes and lowers the back crests by up to `travel` points. `amplitude` scales the shapes, `crests` (1…3) is how many are stacked, the last one opaque.
- `colors` are the left and right colour of a gradient twice as wide as the bar (default the text colour or accent); a change runs over 0.3 s.
- With liquid glass (macOS 26 on Apple silicon, unless the host turns it off with `LoomGlassWaves.enabled`) the bar refracts what is behind it, with a tinted fill, a matte front crest and light rims. Elsewhere the crests are translucent colour. `flat: true` draws only the still bar, with no glass and no frames.
- It draws on the GPU, once per display frame while it moves. There are no frames while the window is hidden, covered or minimised, the app is inactive, Reduce Motion is on, or `animated: false`; the last shape stays, and its surfaces are freed when the view leaves the window.
- `seed: n` makes the shapes repeatable for tests: every draw comes from `LoomGlassWaveRandom(seed: n)`, crest by crest from the back, first all the current shape's points and then the next one's, two draws a point (position, height). Without it they are random.
- `disc: 60` draws a round button instead of a bar: a circle of that diameter with two translucent rings around it that grow, wobble and speed up with the level (a voice recording button). It takes `level`, `max`, `colors`, `flat`, `animated` and `seed`; the bar's other metrics do nothing. Without a `.frame` it is large enough for the widest rings and the shadow.
- A disc smooths the level by 0.9 per 60 Hz frame. `animated: false` draws the rings back to three quarters of their size in 0.15 s and stops, `true` lets them out in 0.35 s. `flat: true` leaves only the circle. It keeps moving while the app is inactive.
- The wave is drawn by Metal, so it stays blank in `loom shot`.

### StoryRing

`StoryRing(count: n, unseen: k, active: a, close: c, live: l, rounded: r, colors: [c1, c2], closeColors: […], liveColors: […], seen: […], lineWidth: 2, seenWidth: 1, spacing: 1, loading: on, loadingColors: […], upload: p)`

A story ring around an avatar, drawn with Core Graphics; the arguments are stored as one record in the `storyRing` property. The ring fills the element: its outer edge is the frame (give the avatar inside it the frame inset by 3 pt). `count` stories of which the last `unseen` are unseen;
with 2 to 49 stories, not `live`, not `rounded` and `spacing` x 3 pt >= 2 pt, every story is a segment (a 3 pt gap, starting at the top, clockwise), the seen ones in `seen`, the unseen ones in the active colours; otherwise one ring (a rounded square for `rounded`, corner 33 %), in the active colours when `active` or `live`, else `seen`.
The line is `lineWidth` (2) when `active` (default `unseen > 0`), else `seenWidth` (1). Active colours: `liveColors` when `live` (#FF3777→#FF2D55), else `closeColors` when `close` (#7CD636→#26B470), else `colors` (#34C76F→#3DA1FD); `seen` defaults to #D8D8E1, or `secondary` at 50 % in a dark theme. Every gradient runs top to bottom; a single colour is a solid line.
`loading: true` cross-fades the ring (0.2 s easeOut) into loading dashes: 30 rotating dashes on the active radius, green/blue (green for `close`, `seen` when nothing is unseen; custom colours are ignored), or `loadingColors` when given; `upload: p` draws a rotating arc in `colors` up to `p` (at least 2.8 %), animated 0.3 s between values.
An open animation that starts from the avatar should start from the avatar element, never the ring: hand the host the avatar through `LoomView.interactionView(id:)` (a Loom `Image`) or a native avatar view. 40 pt unless `.frame` sets the size.

`.morphRadius()` on the element rounds that proxy with the element's `cornerRadius` or glass radius (`.morphRadius(12.5)`: that radius), at most half the shorter side; without it the proxy keeps the clipped layer's radius.

### FireTimer

`FireTimer(deadline: d, timeout: t, colors: […], disc: 36, paused: p)`

A countdown ring, optionally over a state disc: a round-capped ring (`lineWidth:`, 2) that empties from the top over the remaining time, sparks flying off its head into the gap, and with `disc:` a filled circle of that diameter behind it. `deadline` is in seconds since 1970 and `timeout` is the whole period; the ring stays at 99 % until the first 1 % has passed.
The ring and disc colour blends through `colors` (tokens or colour strings, device-RGB blend, evenly spaced over the period, stepping on whole seconds) by the elapsed share; one colour is static, and without `colors` the ring takes `.color`. An infinite deadline draws a still 99 % ring; a past deadline draws no ring;
`deadline: 0` or `timeout: 0` draw only the disc in the first colour (the last one when the deadline has passed). `paused: true` holds the ring and extends the deadline by the pause. Sparks freeze while paused by default.
With `sparksWhilePaused: true` (app-trusted documents only), the sparks use an alternative timing, motion and quadratic fade, drawn as a particle overlay on the view's visible frame clock, and keep coming from the held ring head while paused and visible; during the initial 99 % hold the overlay keeps its first particle raster.
`.onChange { }` gets `"half"` once half the period is gone (wall clock) and `"timeout"` when the ring empties; both only while the view is on screen. The ring's shape is drawn with Core Graphics into an 8-bit mask over a layer of the ring's colour, on a background queue, only when its head has moved half a device pixel, and never while static, paused or off-window;
a colour step only recolours the ring, the disc and the sparks; the default sparks use a Core Animation emitter whose position and angle follow the head. 50x50 unless `.frame` sets the size; the ring is 8 pt smaller than the width, centred half a point right and low.

## Sampled glyph smears

For `Text("")` with `keyframes(sampled: true, ...)`; see sampled keyframes on the animation page.

- `copies: ["count": c, "spacing": [...], "counts": [...], "alpha": [...], "weights": [[...]], "color": .secondary]` on a sampled `Text("")` with `text:` and `y:` tracks draws a smear: the element is copy 0, and copies 1 to c − 1 show the same frames in `color`.
  At key `j` copy `i` sits `spacing[j] × min(1, i / (counts[j] − 1))` above copy 0 (none when `counts[j]` ≤ 1) with opacity `alpha[j] × weights[counts[j]][i]`, or 0 when `counts[j]` ≤ `i`; both are linear between keys like the other tracks.
  The copies are sublayers computed in the engine, so one element replaces c elements; other paths ignore `copies`.
- `fall: [...]` gives the engine a fall to sample instead of `text:`, `y:`, `opacity:`, `times:` and the `copies` lists: points on a `step` grid over `spans`, `u = (t − start) / duration`, path `1 + path[0]·(u−1)³ + path[1]·(u−1)²`, `y = travel × (path − 1) + base`.
  Length is `min(max(speed[0]·(u−1)² + speed[1]·(u−1), 0) × travel / duration × scale, limit)`, copies `first + ⌊length / per⌋` (at most `most`) when length > `above`, else 1, and alpha `clamp(travel × path / line)²` (or `clamp(u / enter)` without `line`); opacity is alpha × `head`.
  Each point shows `glyphs[⌊t / tick + 0.0001⌋ − firstTick]`, key times are `t / length`, and the tracks start empty and end empty like a hand-written smear. The document keeps every choice; the engine only samples.

## Charts

The full chart guide, with every option, is the engine page [charts](../../../docs/charts.md).

### PieChart

`PieChart(items, text: total)`

A pie chart. `items` is a list of records `id`, `count`, `color`, optional `badge` and `particle`; sections with a positive count are drawn clockwise from 60°, each as a radial gradient (the colour, 4 % darker at both edges) masked to its annulus, a stroke (`.borderColor`, default `.background`;
`.lineWidth`, 1), and its percent label from 4 % up in the rounded bold font (`.tint`, default white). `text:` is the centre text in the same font (`.color`, default `.text`), set per character as a counter and shrunk from 15 pt until it fits the inner circle.
Hovering a section shrinks the others by 5 pt in linear steps (0.128 per 1/60 s, applied from the view's frame clock only while the chart is on screen) and shows the item's `badge` (a span list like `Text(spans:)`, or a string) in a blurred `window`-material bubble at the section's label point, fading in and out over 0.2 s;
a click runs `.onChange` with the item's id as `newValue` and hides the bubble. Counts animate as a count-up (the first fill starts every section from the mean; later changes from the previous count), stepped at 60 Hz from the view's frame clock until the last section lands; `text:` changes roll like `Text().counter()`.
`particle:` names an image that drifts outward from the centre on 24 tracks inside the section (Core Animation, frozen while the window is not key or Reduce Motion is on). The chart is 200x200 at the centre of its frame; the radius follows the shorter side. 200 pt tall, as wide as offered.

### Chart

`Chart(type: .line|.area|.stackedArea|.bars|.stackedBars|.percent|.step|.pie, series: [...], x: [...], range: $r, visible: $v)`

An interactive chart drawn by Loom ([charts](../../../docs/charts.md)). Compact columnar data: `x` is `[Double]`, `series` is a list of `["id", "name", "color", "darkColor", "values": [Double]]`.
Options (`options:` or named arguments): `dualAxis`, `xFormat` (`.auto`, `.day`, `.hour`, `.minutes5`, `.timeOfDay`), `currency` (`"TON"`, `"XTR"`), `rate`, `zoomable`, `zoomed`, `zoomToPie`, `header`, `title`, `style` (`.glass`, `.classic`, `.glassFill`), `animated`, `loading`, `skeletonSeries`, `error`, `minRange`, `paged`, `strings`.
Hover shows crosshair, bullets and tooltip; `.onZoom { ... x, index ... }` and `.onZoomOut { ... }` handle detail zoom. 250 pt tall unless framed (or skeleton/error height). The compiled element properties are `chartType`, `axisX`, `chartRange`, `chartVisible`, `chartOptions`, `onZoom` and `onZoomOut`.

### ChartPreview

`ChartPreview(type: .line, series: [...], x: [...], range: $r, visible: $v)`

Interactive 48 pt range-selector strip paired with `Chart`. Draws a cached mini-plot over `[0, 1]` with draggable left/right resize handles and center pan; updates `$range` without relayout.

### ChartLegend

`ChartLegend(series: [...], visible: $v, style: .glass)`

Wrapped flow of toggleable series pills paired with `Chart`. Click toggles a series (shakes when attempting to hide the last visible series); long-press solos/restores. Height is 0 for 0–1 series; updates `$visible` without relayout.
