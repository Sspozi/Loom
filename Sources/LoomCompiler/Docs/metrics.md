# Exact metrics

Sizes, timings, spring constants, formulas and formats of the built-in controls, scroll views, lists, text and images. Not needed to write a screen; read it to match another renderer pixel for pixel or for the exact behaviour of a control. Each entry names the reference topic that documents the view or modifier itself.

[Controls](#controls) · [Lists and scroll](#lists-and-scroll) · [Text](#text) · [Images and SVG](#images-and-svg) · [Layout](#layout). Animation and surface effects are in the `effect-metrics` topic.

## Controls

### Toggle metrics

    HStack { Text("Notifications"); Spacer(); Toggle(isOn: $notifications).accessibilityLabel("Notifications") }

A switch, 44x24. The thumb and the track colour settle with a spring (response 0.47, damping fraction 0.7, 0.988 s), and pressing it widens the thumb to 40x24 (0.2 s easeInEaseOut) until release. Dragging more than 3 pt moves the thumb with the pointer: past the middle it springs to the other side, and a 3 pt rubber-band offset follows the pointer (`d / (|d| + 3) * 3`);
release keeps the side it is on (writing the binding or running `onTap` only when that side differs), and Escape while pressed puts it back without animation and cancels the tap. `disabled` uses the `disabledTrack` colour and a 0.6 thumb.
`.offTint(token)` and `.disabledTint(token)` replace the off and the disabled track colour (for example `.offTint("red").disabledTint("secondary@0.6")`). A tap writes the binding or runs `onTap`. A host can back it with a native switch.

### Slider styles

    HStack { Slider(value: $volume, min: 0, max: 100).accessibilityLabel("Volume"); Text("\(round(volume))%") }

With an explicit `step`, VoiceOver also gets Up and Down actions.
**Track slider:** `lineWidth: 3` gives a track that many points tall (`.background`, default `track`) with a `.tint` fill (default `accent`), both floored to device pixels, and a flat knob as tall as the view, a 1 pt `.borderColor` ring (default `separator`) around a `.foreground` disc (default `card`).
In that mode a click changes nothing until the mouse moves, a drag runs `onChange` at every step, and mouse-up runs it once more with the final position. **Vertical slider:** `vertical: true` (a volume control): the padding leaves the knob's box, the knob is as wide as that box, a `.foreground` disc (default `card`) with a 2 pt `.borderColor` ring (default `accent`;
`.offTint` at the minimum) and a black 0.3 shadow (blur 5, 2 pt down); the track (`lineWidth`, default 4, `.background`) runs between the knob's centre at either end, with the `.tint` fill below the knob. A press on the knob drags it by 1/track per point; a click elsewhere in the view lands on mouse-up, snapped to `step` counted from the top;
the scroll wheel over it moves it by `scrollingDeltaY`/track. Only vertical sliders take the wheel. Example: `Slider(value: $volume, step: 0.1, vertical: true).padding(h: 6, v: 11).frame(width: 30, height: 100).clip()` (`.clip()` clips the knob's shadow to the control). The knob lands on whole device pixels.
**Scrubber:** `knob: d` on a plain slider gives a white `d` pt knob with a black 0.5 shadow (blur 1.5, 0.5 pt), a 2 pt track (`.background`, default `track`) inset by `d/2` at both ends, the value mapped across that track, and a square `.tint` fill (default `accent`);
`origin: x` fills from `x` instead of `min`, draws a 4x12 tick at `x`, and a double click sets the value to `x` (to `min` without one). A press moves the knob at once; `onScrub` gets `start` on mouse down and `end` after the release's `onChange`.
**Progress and seek bars:** `.linear([...])` on a `lineWidth` slider: `align` ("bottom" default, "center", "top"), `round`, `radius` (progress corner;
the view's own `.cornerRadius` clips it and the hover fill), `minimum` (at least `lineWidth` wide), `fetching` + `fetchingColor` (default `disabledTrack`), `ranges: [[from, to]]` (buffered ranges, shown while they contain the value), `preview` + `previewColor`, `scrubber: "image"`, `live: false` (the bar follows the drag, `onChange` on release),
`scrubUsesControlWidth: true` (hover and drag previews use the full-precision fraction across the control, while the progress value uses the inset track);
`.playback(["duration", "begin", "offset", "speed", "seek"])` beside it is one render-server run of the width and scrubber, kept while the new position is within 0.2 s of the running one, and a run that has already ended draws its end state without adding an animation;
`.tint` is the progress, `.background` the container (clear by default), `.padding` the insets, `.hoverColor` the hover fill, `.animation(duration:, curve:)` animates value changes.

### onScrub phases

On a `Slider(lineWidth:)`, `onScrub` receives `phase` and `value`. Press sends `"start"`. With `live: false`, `"move"` gives `null` on press and the pointer value during a drag. Release sends `"end"` before `onChange`, then `"move"` with `null` for linear bars. If disabled at release, an active scrub gets only `"end"`.
`"hover"` gives the pointer value (`min`…`max`) over the bar, including on drags, and `null` on exit. Only documents using `onScrub` track it on mouse moves.

### Segments metrics

A segmented control drawn by Loom: a liquid-glass capsule (style it with `.glass(appearance: "dark", …)`;
`dark` also makes the titles white), medium 14 pt titles (13 compact) in slots of the title width + 32 that share the free width, a selection pill (the text colour at 0.075, 0.1 in dark) that slides on a 0.4 s spring and, with liquid glass, a selection lens: a blurred resting backdrop, and on press a lifted glass lens that magnifies the titles (grow 0.3 s,
travel after 0.1 s over 0.4 s, at least 0.35 s lifted, drop 0.45 s). The host can supply the glass and lens rendering; without it the capsule and pill draw flat. Mouse down lifts and moves the pill, a drag moves it with the pointer, mouse up selects the nearest (a release outside without a drag keeps the selection);
when the titles don't fit, the wheel and drags scroll the strip and a selection scrolls into view. `onChange` (or the binding) gets `newValue` = the index when it changes; `.onTap` runs on every pick, also of the selected segment.
`position: p` moves the pill to a fractional index (0.5 is halfway between the first two slots, interpolating their frames) for a `Pager`'s `.onPage { pos = position }`: at once while `p` differs from `selected`, with the spring when it lands on it; a change of `selected` itself still springs, and a stale `position` never overrides it.
VoiceOver: a radio group whose value is the selected title, with an action per title.
`compact` is 30 pt high, regular 40; the width defaults to 68 per title + 6, or the titles (each + 32, plus 6) when wider, up to the space it gets; disabled draws at 0.45. `.padding` insets the drawn capsule and its clicks from the element's frame. `overlapping: true` uses intrinsic slots: each slot is its label width plus 24 pt and overlaps the next by 8 pt;
its parent handles overflow. `selected: -1` hides the selection. Pass `["id": key, "title": label]` records to keep individual VoiceOver radio buttons stable as the options change.

### CodeField metrics

A one-time code entry: `count` cells of 40x40, 8 pt apart, 10 pt padding on each side (so `count * 48 + 12` by 40 unless framed), centred in the frame, radius 10, filled with `surface`. Digits are 24 pt monospaced medium in `text` at y 7 (`secondary` while `.disabled`).
They pop in over 0.2 s (alpha, a 5 pt rise and a scale spring from 0.1: mass 5, stiffness 900, damping 88) and leave scaling to 0.01 with a fade. The focused cell has a 1 pt `accent` border, none while disabled.
It is a field input: the screen focuses it on open, `ui.focus(id)` takes the first empty cell (the last when the code is full), and a click focuses the cell under the pointer. A digit fills the focused cell and moves right; from the last cell it moves to the first empty one. Delete clears the cell and moves left. Tab and Right move right and Left moves left, both wrapping.
Return submits a full code, or focuses and shakes the first empty cell. Another key shakes the cell and beeps. Paste fills every cell when it holds exactly `count` digits. A disabled field ignores keys and paste. The binding gets the digits typed so far; writing it from the file clears or fills the cells (focus moves to the first empty one).
`onChange` runs after each edit with `newValue` `["code": s, "kind": "type" | "delete" | "paste"]`. `onTap` runs on submit: a full code typed in the last cell, Tab or Right from the last cell of a full code, Return, or a paste. `ui.shake(id)` shakes the whole field and beeps (a wrong code);
`ui.shake(id, true)` focuses and shakes the first empty cell without a beep (a code that is too short). The host passes Return to a focused code field before `meta returnKey`. VoiceOver sees a group (`.accessibility` label) of text fields "Digit n of m" valued with their digits.

### Pointer feedback metrics

`pressScale(s)` replaces press dimming with a spring to scale `s` about the centre and back on release (`pressScale(1.03)` grows, `pressScale(0.97)` shrinks). The view has its own layer without edge antialiasing.

## Lists and scroll

### Horizontal scroll views

`ScrollView(.horizontal)` (also `axis: "horizontal"`) lays direct children left to right without a scroller or bounce. When content overflows, the wheel and vertical trackpad deltas over it scroll sideways instead of scrolling the enclosing list.
`reveal:` centres a clipped or hidden child by ID on first layout or a change of ID, content width or direction. If it ends in the left half, the offset stays 0. Narrowing scrolls just enough to keep a fully visible child in view.
`justify: .center` always centres on reveal (clamped `midX - width / 2`). Later ID or content width changes use a spring (mass 3, stiffness 1000, damping 500, 0.35 s). During it, `matchedGeometry` moves in viewport space. Direction and resize corrections are immediate.
`ScrollView(.horizontal, wheel: "horizontal")` sets the `stripWheel` property. `"horizontal"` is the only value `wheel:` accepts. It takes trackpad gestures that start more horizontal than vertical and wheel events with a horizontal delta.
It scrolls by the horizontal delta and lets the surrounding list scroll vertically even over a strip wider than its row.

### Pager physics

Swipeable pages, compiled to a `ScrollView(.horizontal)` with the `pager` flag: each child is a page as big as the pager, with its own scroll position (give a page a `ScrollView` and it keeps its offset while other pages show). Only the selected page is rendered, plus the neighbour while a drag or a settle shows it; the others keep their elements and state but no layers.
A horizontal trackpad drag over the pager (its first non-zero delta horizontal, towards an existing page, not over a scrolling strip or a row with `.reveal`/`onSwipe`) moves the pages with the fingers, without rubber band; the first event only attaches the neighbour. It consumes its events and the momentum after them.
On release it switches when faster than 180 pt/s over the last 0.1 s in the drag direction or past 0.35 of the width, otherwise it goes back. Every settle, and a change of `selection` from the screen (a tab click, `on key("tab")`), runs a spring (mass 3, stiffness 1000, damping 500, 0.4 s); a jump over several pages slides the new page in from the next slot.
`selection: value` with `.onChange { … newValue … }` works too. `.onPage { … }` runs with `position` (0 = first page, fractional while dragging) and `animated` on every drag event (`false`), and once with the target when the gesture settles (`true`); a selection the screen sets itself doesn't run it (the screen already has the page, and `Segments(selected:)` springs to it);
it reports events, not frames, since the pill animates its own settle. A screen that moves Tab between pages handles it: `on key(name) { if name == "tab" { page = (page + 1) % n } else { ui.pass() } }`. `LoomView.pagerBlocksSwipeBack` is true while a pager is past its first page, so a host can turn navigation swipe-back off then.

### Elastic edges

`.elastic("top")` on a vertical `ScrollView` picks the edges that rubber-band: `"both"` (the default, also `true`), `"top"`, `"bottom"` or `"none"` (also `false`). A stretched edge is a real offset (negative above the top, past the end below the bottom), so scroll observers, `.loadMore` and hosted views see it; a pull-to-refresh or a reveal above the list can read it.
The stretch is `(1 - 1 / (x * 0.55 / d + 1)) * d` of the drag `x` past the edge (`d` the viewport height), momentum that runs into an edge stretches it at half rate, and release springs it back critically damped. A view-wide `LoomView.scrollElasticity = .none` turns it off for every scroll; a short list with `elastic` on still bounces under a trackpad.

### Grid placement

A lazy, keyed grid: the lazy `List` laid out in columns. `columns: n` gives n equal columns (`LazyGrid(3)` is the same); `minCellWidth: w` instead fits as many columns of at least `w` as the width allows. `spacing` is the gap between columns (default 8), `rowSpacing` between rows (default `spacing`). Cells fill each row left to right;

### Swipe action options

`.reveal(leading: [...], trailing: [...]) { emit("reveal", item.id, action) }` on a row's top element gives it swipe actions: a horizontal trackpad swipe over the row slides its content and reveals the buttons on that side; past the confirmation distance the row rubber-bands (d^0.7) and arms the edge button with a haptic, and releasing it then runs the action;
releasing past half the buttons' width (or with velocity) leaves the row open, otherwise it closes. A click on a button runs the action; a click elsewhere or a vertical scroll closes the row. The block gets `action`, the option id (it is stored as `onReveal`; the options as the `reveal` record).
Options are records `["id": "pin", "title": l10n("…"), "icon": "icon.pin", "color": .green, "iconColor": .white, "textColor": .secondary, "destructive": false, "fill": false]`: `icon` names an image (no icon draws the title inside the pill), the outermost option (first leading, last trailing) is the one a full swipe runs,
`destructive` makes it the edge button that never consolidates, `fill: true` slides the row out (width + 74) and closes it 0.3 s after (for an action that removes the row, such as archiving). `style: "pills"` sizes every pill to the widest title;
`surface: .token` with `surfaceRadius:` (14) and `surfaceInset:` (3) draws the highlight behind the sliding content (under the row, so the row must not paint an opaque background). Swiping another row closes the open one with its animation. Drags update per event;
every settle runs on Core Animation as keyframes (simulated once per input on the main run loop, nothing per frame).

### Reorder drag

`for … key … { … }.onMove { emit("move", from, to) }` lets the user drag the loop's rows to reorder them. `onMove` is the only modifier a `for` takes.
- **Drag:** the drag starts when the pointer leaves the pressed row vertically, and that press does not tap. The row follows the pointer in y above everything, unclipped, with the background and corners it will have where it lands, and its `Divider`s hidden. The slot it will land in shows the colour behind the card, and the other rows slide (0.25 s).
  The scroll view autoscrolls on drag events past its edges.
- **Drop:** the row lands (0.25 s), then `onMove` runs with `from` and `to`, indexes into the loop's list. It does not run when the row lands where it started.
- **Order:** the new order and the rows' `index` hold until the list changes, so set the reordered list from the handler and nothing moves again: `func moved(l, from, to) = …` built from `slice` and `+`, then `.onMove { items = moved(items, from, to) }`, or a library action that saves it.
- **Separators:** draw a row's separator inside the row, after its content (`if i < count(list) - 1`), so it moves with the row.
- **Fixed rows:** `.moveDisabled(cond)` on a row's top element keeps that row from lifting, and the dragged row's drop stops at the contiguous run of movable rows around it, so it never lands in or across fixed rows. Keep every row in one loop and bind the condition, so a row that becomes movable updates in place.
- **VoiceOver:** every movable row gets Move Up and Move Down actions within its run (Move Earlier and Move Later in a horizontal line).
- **Horizontal:** in an `HStack` or directly in a `ScrollView(.horizontal)` the same drag runs along x: it starts when the pointer leaves the item sideways, and the strip autoscrolls past its left and right edges.
- **`.onMove(hold: true) { … }`** is a tab-strip drag: the drag starts after a 0.35 s hold (`LoomView.longPressDelay`) with the pointer still within 2 pt of the press; that press does not tap. The item follows the pointer directly with no plate behind it and no gap, the others slide 0.2 s easeOut, and the drop lands in 0.2 s easeOut.
  Items in other loops of the same line stay put, so a fixed first tab is its own loop.
- **Horizontal rows** (an `HStack`/`HList` loop of chips on a clear strip): the lifted chip draws only itself and its slot shows the strip's own background (no card colour, no gap), as with `hold`. Mark fixed chips at either end (an All or an Add chip) `.moveDisabled(true)`.
- **Lazy lists:** a lazy `List` or `LazyGrid` loop reorders the same way, within its section (see `List` and `LazyGrid`).

## Text

### Line metrics

`lineHeight(1.4)` sets each line box to 1.4 × font size, and `lineHeight(points: 20)` (`lineHeightPoints`) sets it to 20 pt.
Like CSS `line-height` in WebKit, it splits extra space above and below the glyphs (baseline = (L − (ascent + descent)) / 2 + ascent, with no box rounding), preserving the height of a ported HTML card.
It inherits like `font` (`.font(size: 14).lineHeight(1.3)` on the root for `body { font-size: 14px; line-height: 1.3 }`). Otherwise see **Text box height** for the default.

**Text box height.** A `Text` box is `lines × (lineHeight + spacing)` tall, with `lineHeight = floor(ascent + descent)` and `spacing = floor(lineHeight × 0.12)` (13 pt: 16 per line, 15 pt: 19, 18 pt: 23).
Glyphs sit at the top, leaving spacing below even the last line, so omit compensating `padding(bottom: 1/2/3)`. A `lineHeight(...)` text is exactly as tall as its lines.

`smoothFonts()` enables Core Graphics font smoothing (slightly heavier strokes), off by default.
With `textAlign(.center)`, smoothed text centres without whole-point rounding, like an AppKit label (`NSTextField(labelWithString:)` with `alignment = .center`). `Text(t).smoothFonts().textAlign(.center)` matches the label in the same frame.

`strikeStyle("legacy")` draws the text's strikethrough (`strikethrough()` or span `strike`) itself: Core Text does not draw the line; a 1 pt rect in the range's colour is filled at the baseline minus half the cap height of the range's font, unrounded, from the floored to the ceiled offsets of each attribute run on each line. Copy still carries the strikethrough.
Without it (the default) Core Text draws the line on whole pixels.

### Counter and roll metrics

**Animated counters.** `Text("\(count)").counter()` puts each character on a glyph layer at its plain `Text` position, with equal-width (tabular) digits.
- When the text changes, only the changed characters move: the old one rises 0.6 of the line height, shrinks to 0.3 and fades out while the new one comes up from below, grows from 0.3 and fades in, in 0.42 s on the curve `(0.3, 0, 0.2, 1)`; nothing is clipped. Digits go up when the number grows and down when it shrinks; `counter(reversed: true)` flips that (countdowns).
- The common prefix and suffix stay put and the rest is paired from the right, so `99` → `100` changes the two nines and brings in a new `1`, and kept characters glide to their new x on the same curve. When the width change moves the counter itself (centred or trailing), its glyphs glide from their old place too.
- A change during a change continues from what is on screen: leaving glyphs keep leaving, and a digit coming back (`18` → `19` → `18`) turns around from where it is.
- `counter(count: n)` animates only that substring, keeping one prefix and one suffix (`"12 participants"` with `count: "12"`). `kerned:` is accepted but has no effect (positions always use the whole line). There are no modes, so `counter("rolling")` is a compile error.
  Arguments compile to the Text's `counter`, `counterCount`, `counterKerned` and `counterReversed` properties.
- The first value, colour and font changes don't animate. Everything runs on Core Animation: nothing on the main thread while it animates, nothing at idle.

**Rolling digits in.** `Text(…).roll(pending:, at:, duration: 0.42, delay: 0, turns: 2, curve: cubicBezier(0.25, 0, 0.2, 1))` rolls a one-line text's digits up from zero once: every digit becomes a column that steps from 0 through `value + 10 * min(turns, prefix / 10)` values (`prefix` is the number read so far, capped at 1,000,000), each value rising 0.6 of the line height,
shrinking to 0.3 and fading as the next comes up, on linear keyframes sampled at 120 Hz from `curve`; the other characters stay put.
- `pending: true` shows zero and waits. The roll starts at `at + delay`, with absolute `at` in `CACurrentMediaTime` seconds, and lasts `duration`. Texts using one clock stay in step.
- Each `at` plays once; a past one doesn't play. `at: 0` (or dropping `roll`) removes it, and so does a change of the text mid-roll.
- The hidden text bitmap stays under the columns until the roll ends to prevent flicker. Core Animation uses one bitmap per distinct glyph, with no main-thread work during playback or work afterward. The record compiles to the Text's `roll` property.

### Block backgrounds and quotes

- **Block backgrounds.** A record with `background` and `block: true` joins adjacent block runs of that colour. Line boxes add 5 pt to the line height and 5 pt on each side. Lines differing in width by less than 40 pt are made equally wide.
  Outer corners are rounded (half the height on one line, 10 pt on several). Narrower lines have concave 5 pt corners at their joins. One fill avoids dark overlaps. Pad the Text by 5 pt left and right and about 4 pt top and bottom to fit the block.
- **Block quotes.** A record's `quote: ["id": "q1", "color": .accent, "secondary": …, "tertiary": …, "icon": "icon.quote", "space": 4]` makes its run a block quote. Neighbouring runs with an equal `quote` record form one block, whose lines break `space` x 2 + 20 pt narrower and start `space` x 2 pt in; `space` + the line spacing goes above the block and 1.5 x `space` below it.
  Each line's box (the line height + 2 x `space`, the line width + 28 pt) merges with the next into one rect as wide as the widest, filled with `color` at 0.1 (3 pt corners), with the 3 pt bar on its leading edge (dashed with `secondary`, and `tertiary`;
  a `secondary` with alpha 0.2 is the monochrome style) and `icon` (an image name, tinted `color`) 4 pt from its top trailing corner. A text with a `lineLimit` lays its last allowed line out indented and spaced, without a block. Quoted lines are start-aligned. Spans have no collapsing.
- **Code blocks.** A quote record with `code: true` fills with `tertiary` (else `color`) at 0.25 instead of `color` at 0.1, like a chat bubble's `pre` block. `header: "swift"` adds 20 pt above the first line and a 22 pt bar across the top (rounded top corners, `color` at 0.2).
  The title uses the text's font at medium weight in `color`, inset 8 pt. The block is at least the title width plus quote insets. The `icon` (e.g. a copy glyph), tinted `color`, sits 3 pt from the bar's trailing end instead of at the block's corner. `link: "copy:1"` sends that target to the Text's `onLink` when the bar is clicked so the document can copy the block's text.

## Images and SVG

### Image details

`contentMode("slice T L B R")` stretches a theme image as a nine-slice with cap insets in points (one value for all sides, two for vertical and horizontal), the corners at their own size, through Core Animation `contentsCenter`: cheap to resize and exact at every frame of an animated resize; pair it with `hardEdges()`.
`contentMode("nine T L B R")` instead draws the nine parts into a bitmap at the frame size (`drawInRect(withCapInsets:)`), sampling across the part edges, so a source whose stretched strip isn't uniform (a corner radius larger than the inset) still draws correctly; it redraws on resize.
`crossfade()` (or `crossfade(seconds)`, 0.2 by default): a changed name cross-fades its contents (linear), a name appearing after `""` fades in (easeOut); a freshly created image never fades.
`checkmark("selectedName").selected(on)` makes it a selection control on one layer: both images centred at their own size, the frame is the larger one, and the checkmark image appears over the image with a 0.2 s easeOut fade and a scale spring from 0.2 (mass 5, stiffness 900, damping 88, sped to 0.3 s) and leaves the same way.
The scale pivots on the checkmark's bottom-right corner (translate(w/2, h/2) · scale · translate(-w/2, -h/2), halves floored to device pixels); a change mid-way starts from what is on screen. A state change sets only that layer's animations (no repaint, no layout). It is a VoiceOver check box with a 0/1 value (`accessibility(role: "radioButton")` for a radio).

### SVG support

`Svg(…)` takes literal SVG (`<…>`) or a relative path without `..`, resolved beside the `.loom` file by `loomc` or by the host (default: main bundle).
Each drawing is validated and compiled once per `.loomb`. A one-axis `frame`, even in percent, keeps its aspect ratio.

- **Drawn:** `path` (the whole grammar;
  arcs become cubics), `rect` (with `rx`/`ry`), `circle`, `ellipse`, `line`, `polyline`, `polygon`, `g`, nested `svg` and `symbol` through `use`, `use`/`defs` (local `#id` references), `transform` (`matrix`, `translate`, `scale`, `rotate`, `skewX`, `skewY`), `transform-origin`, `viewBox`, `preserveAspectRatio`, `fill`, `stroke`, `stroke-width`, `stroke-linecap`, `stroke-linejoin`,
  `stroke-miterlimit`, `stroke-dasharray`, `stroke-dashoffset`, `pathLength`, `paint-order`, `fill-rule`, `clip-rule`, `opacity`, `fill-opacity`, `stroke-opacity`, `color`/`currentColor`, `display`, `visibility`, `linearGradient` and `radialGradient` (`gradientUnits`, `gradientTransform`, `spreadMethod`, focal points, stops with `stop-opacity`, `href` inheritance),
  `clipPath` (both units, also clipped itself) and the same properties inside `style="…"` and `<style>` sheets. Colours: hex, `rgb()`/`rgba()`, `hsl()`/`hsla()` and the CSS names. Lengths take `px`, `pt`, `mm`, `cm`, `in`, `em` and `%`.
- **Markers.** Set `marker-start`, `marker-mid`, `marker-end` or `marker` to `url(#id)`. `orient` accepts angles, `auto` and `auto-start-reverse`. Only solid `context-fill` and `context-stroke` work. Gradient context paints and markers under `objectBoundingBox` clips are skipped with a warning.
- **Ignored with a compile warning:** `script` (never run), `on…` event attributes, external references (`href`/`url()` outside the document), `foreignObject`, `image`, `filter`, `mask`, `pattern`, `text`, CSS variables, SMIL animations, `clip-path` on one of several clip shapes. Only XML entities and character references are expanded.
- **`<style>` selectors:** type, `*`, `.class`, `#id`, `[name]`, `[name=value]` and `:root`, joined by a space or `>`. Others, `transform` and `@media` conditions warn.
- **`switch`:** draws the first supported child with no `requiredExtensions`.
- **Limits.** App and user documents: 50,000 elements, 1,000,000 path points, 256 stops per gradient, nesting 48, `use` depth 8, 8 MB of SVG. Untrusted: 2,000 elements, 40,000 points, 32 stops, nesting 24, `use` depth 4, 256 KB. Expanded `use` copies count as elements. Decoding a `.loomb` checks these limits and every index, range and number again.
- **Rendering.** Layer mode uses one CAShapeLayer per fill or stroke and a masked CAGradientLayer per gradient. Views share a bounded Core Graphics bitmap cache keyed by size, scale, `currentColor` and tint. Memory pressure purges it.
  Flattened rows draw `Svg` into their bitmap. `tint(.token)` recolours the whole drawing.

## Layout

### Pixel centring

`pixelCenter()` on a stack floors centring to device pixels (half points on Retina) on the cross axis, and on the main axis if the stack is taller (wider) than its children and none is flexible. Default centring floors to whole points.
- `pixelCenter("round")` rounds the offset to the nearest whole point instead (`round((H - h) / 2)`). On a `ZStack` it rounds both axes to whole points.
- `pixelCenter("roundX")` rounds the horizontal centre to whole points and snaps the vertical inset from the bottom to backing pixels.
- A plain `pixelCenter()` leaves a `ZStack` flooring to whole points.

`ceilShares()` on a stack gives every flexible child the rounded-up share of the free space (`ceil(free / n)`), so the children can overflow the stack by up to n-1 pt. Without it each child gets the rounded-down share and the last one takes the rest.

### Aspect ratio table

`aspect(ratio)` fixes width ÷ height. Width determines height if set explicitly (`frame(width:)`, including percentages) or if the content has no height. Otherwise the content height wins and the ratio is ignored. At 400 pt:

| View | Frame |
|---|---|
| `Rect().frame(width: "100%").aspect(1)` | 400 × 400 |
| `Rect().fillWidth().aspect(2)` | 400 × 200 |
| `ZStack { Text("A") }.frame(width: "100%").aspect(1)` | 400 × 400 |
| `ZStack { Text("A") }.fillWidth().aspect(1)` | 400 × 16: the ratio is ignored |

A square tile in a grid cell is `frame(width: "100%").aspect(1)`.
