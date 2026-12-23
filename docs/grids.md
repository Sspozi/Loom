# Lazy keyed grids

`LazyGrid`: a lazy, keyed `List` laid out in columns, with per-cell transitions, cross-row moves and drag reorder. Read it when a document shows many tiles (media, stickers, gifts, avatars) in rows. Row behaviour it shares with `List` (anchoring, prefetch, height hints) is in [list-stability.md](list-stability.md).

```loom
state tiles = [1, 2, 3, 4, 5]
state next = 6

VStack(spacing: 8) {
    Button("Add") { withAnimation(0.35) { tiles = [next] + tiles; next += 1 } }
    ScrollView {
        LazyGrid(columns: 3, spacing: 8, rowSpacing: 8) {
            for t in tiles key t {
                Text("\(t)").frame(height: 56).fillWidth().background(.accent).cornerRadius(10)
                    .transition("grow|shrink").animation(.snappy)
            }.onMove { emit("move", from, to) }
        }
    }
}
```

Use it instead of a `List` of chunked `HStack` rows (`chunk3(items)`, `range(ceil(count / 32))`): in that pattern, inserting or removing one item re-keys every following row, and a cell can never slide to a slot in another row.

## Arguments

| Argument | Meaning |
|---|---|
| `columns: n` (or `LazyGrid(n)`) | n equal columns |
| `minCellWidth: w` | as many columns of at least `w` as fit: `floor((width + spacing) / (w + spacing))`, from 1 to 64 |
| `spacing` | gap between columns, default 8 |
| `rowSpacing` | gap between rows and around section headers, default `spacing` |
| `cellHeight: h` | uniform-height fast path: every cell is `h` tall, cells are measured with that height, and offsets are arithmetic |

`List(columns: 3)` is the same grid: a grid is a `List` whose style has `columns` or `minCellWidth`. Without one of them, `LazyGrid` is a compile error.

To pick a column count by width, put `.geometry($size)` on the `ScrollView` and compute `columns:` from `size.width`: one lazy grid and one set of ids serve every width, and the first frame already has the right count.

## Geometry

- The column width is `(width - spacing * (n - 1)) / n`. A cell with no fixed width is as wide as its column. A cell with `frame(width:)` keeps its width and sits at the column's leading edge. To place fixed-width tiles exactly, make the grid `n * tile + (n - 1) * spacing` wide: 3 tiles of 109 pt with spacing 10 need 347 pt, which gives x = 0, 119 and 238.
- A grid row is as tall as its tallest cell. Each cell sits at the top of its row with its own height.
- A section header is a row whose top element has `.section(cond)` or `.sticky(cond)`. It ends the current grid row, spans the full width, and the next cell starts again in column 0. Sticky headers pin as in `List`.

## How it works

The grid keeps the lazy list's model, so everything `List` does applies per cell: keyed reconcile with incremental edits (`LazyEdit`), realisation near the viewport, idle prefetch and release, scroll anchoring ([list-stability.md](list-stability.md)), `rowHeightHint`, residual motion and `.transition` insert and delete transitions.

- **One offset per item.** `rowOffsets[i]` is the top of the grid row that holds item `i`, so all the cells of one row share an offset, and the offsets are non-decreasing. Every consumer that binary-searches offsets (realisation, the renderer's row ranges, hit windows, anchors, held positions, sticky headers) works unchanged. The places that step back to the start of a row are grid-aware: `Element.gridRowStart(i)` is used when realising the first visible row (so a row straddling the top realises every column), in the renderer's row range and in the hit window.
- **Columns.** `Element.gridColumn(i)` is `(i - sectionStart) % columns`. The section start is found by binary search in `sectionRows`, so no per-item column array is stored. `GridGeometry` (columns, cell width, spacings, width) lives in the forEach's scroll state box, which is allocated only for lazy lists.
- **Layout** (`LayoutEngine.lazyGrid`, `LoomCore/LazyGrid.swift`):
  - It measures only the realised cells whose layout is dirty, or every realised cell when the width or geometry changed.
  - When a measured cell changes height in a variable-height grid, the layout checks the other cells in its row. If a sibling is at least as tall as both the old and new heights, the cell keeps its new size without moving later rows. The check stops at section headers.
  - Changes that can affect row height and keyed edits that request reflow (`reflowFrom`) refill the offsets from the start of the affected grid row to the end. This is O(n − first changed) arithmetic and creates no elements.
  - With `cellHeight` and no sections, the refill is one multiply per item.
  - It places the realised cells at or after the first changed row. Placement is O(realised).
- **Updates.** An insert or a delete at index `p` shifts every following cell by one slot, so later cells change column and, at row ends, row. The runtime keeps the realised cells by key, the layout refills the offsets from `p`'s row, or from an earlier row when a cell before `p` becomes or stops being a section header, and each kept cell gets its new frame. Unrealised cells exist only as offsets.

## Motion

Motion is per cell:

- **Insert.** `.transition("grow|…")`, `springGrow`, `fade`, `bounce`: a cell whose key is new appears with its transition. Cells realised by scrolling do not animate in (`Renderer.realizedRow`).
- **Delete.** `.transition("…|shrink")`, `springShrink`, `fade`: the removed cell scales and fades in place while its neighbours move.
- **Move.** A kept cell whose frame changes moves from where it is shown to its new slot with the cell's `.animation(...)`: the presets `.spring`, `.snappy`, `.bouncy` and `.interactive`, a `.animation(spring: 0.4, bounce: 0.1)` record, or `animation(duration:curve:)` with an ease. The implicit action starts from the presentation value, so a second update during a move retargets from where the cell is, without a jump. Cells that cross row boundaries slide diagonally to their new row.
- **Without `.animation`,** cells follow the screen's `structuralAnimation`. They then animate like list rows: residual position animations relative to the anchored frame.
- **Off-screen cells.** Cells that move from outside the viewport to outside the viewport don't animate (the renderer's "still" rule), so a reflow costs layers only for the cells on screen.

## Drag reorder

`.onMove { from, to }` on the grid's `for` works on the lazy grid:

- **Starting a drag.** The drag starts after the pointer moves more than 4 pt. The lifted cell follows the pointer on both axes.
- **Picking the hole.** The hole is the slot under the pointer (`Element.gridIndex(at:)`: binary search on the offsets for the row, then the column from x).
- **Range.** A cell moves only within its section, so headers stay in place.
- **Reflow.** While dragging, `LoomRuntime.moveRow` reorders through `displayOrder`, and the other cells slide with the reorder curve. On drop, `onMove` gets `from` and `to`.
- **Accessibility.** The Move Earlier / Move Later accessibility actions use the same index.

## Tests

`swift test --filter LazyGrid` runs both suites.

- `LoomUITests.LazyGridTests` covers:
  - layout and adaptive columns, row heights, section headers and sticky headers;
  - virtualisation, a row straddling the top, the uniform path and `rowHeightHint`;
  - kept layers moving across rows, shrink and grow, no animation for scroll-realised cells, retargeting;
  - anchor stability on an insert above, O(visible) edits on 30,000 cells;
  - drag reorder across rows, section-bounded move ranges, the eager fallback.
- `LoomTests.LazyGridLayoutTests` covers the core geometry, offsets, sections, incremental refills and the arithmetic path, without a view.

## Converting a chunked grid

1. Replace `List { for row in chunk3(items) key row.id { HStack(spacing: s) { for item in row.items key item.id { Tile } } } }` with `LazyGrid(columns: 3, spacing: s, rowSpacing: v) { for item in items key item.id { Tile } }`.
2. Move the row's vertical padding to `rowSpacing`, plus a `Spacer` above and below the grid for the outer half-gaps.
3. Size the grid to `n * tile + (n - 1) * s` when the tiles have a fixed width.
4. Give the tile a `.transition` and an `.animation` when inserts, deletes or moves should animate.

## Rules and pitfalls

- Give the `for` a stable `key` (`key item.id`). Cells are tracked by key; without one, every insert re-keys the cells after it and they cannot slide.
- `LazyGrid` needs `columns:` or `minCellWidth:`; without either it is a compile error. `minCellWidth` yields 1 to 64 columns.
- A cell sits at the top of its row with its own height; give cells a fixed height, or `cellHeight:` on the grid, when rows should line up.
- A cell with `frame(width:)` does not stretch to its column; size the grid as `n * tile + (n - 1) * spacing` to place fixed-width tiles exactly.
- Cells realised by scrolling never play their insert transition, and cells that move entirely off screen do not animate.
- `.onMove` moves a cell only within its section.

### Keeping a cell in view

During a width change, the layout engine steps back to the first column of the row intersecting the viewport. It preserves the top of that cell relative to the viewport even when the new column count puts it in another row. A partially visible cell keeps its negative offset. Section headers do not compete with cells for the anchor.

For keyed edits the engine records the visible, realised cells in their old order before reconciliation. The first surviving cell keeps its own offset, including when it moves. If the entire visible window disappears, the replacement at the old first index inherits that offset, falling back to the last item for a truncated tail. The enclosing scroll view clamps the result. A top or bottom pin, elastic overscroll or an explicit scroll between the edit and placement takes precedence.
