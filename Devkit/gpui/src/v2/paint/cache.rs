use super::*;
use gpu::GpuTexture;
use std::hash::{BuildHasherDefault, Hasher};

/// A multiply-rotate hash over 8-byte words. Keys are display list bytes the
/// app produced, so collision attacks do not apply, and SipHash dominated
/// frames whose keys span whole subtrees.
#[derive(Default)]
pub(in crate::v2) struct Fast(u64);

impl Hasher for Fast {
    fn write(&mut self, bytes: &[u8]) {
        const K: u64 = 0x517c_c1b7_2722_0a95;
        let mut h = self.0;
        let (words, tail) = bytes.as_chunks::<8>();
        for word in words {
            h = (h.rotate_left(5) ^ u64::from_le_bytes(*word)).wrapping_mul(K);
        }
        let mut last = [0; 8];
        last[..tail.len()].copy_from_slice(tail);
        h = (h.rotate_left(5) ^ u64::from_le_bytes(last) ^ (bytes.len() as u64) << 56).wrapping_mul(K);
        self.0 = h;
    }

    fn write_u64(&mut self, n: u64) {
        self.0 = (self.0.rotate_left(5) ^ n).wrapping_mul(0x517c_c1b7_2722_0a95);
    }

    fn finish(&self) -> u64 {
        self.0 ^ (self.0 >> 32)
    }
}

pub(in crate::v2) type Map<K, V> = HashMap<K, V, BuildHasherDefault<Fast>>;

struct FrameUse {
    used: bool,
    has_gradient: bool,
    created: bool,
}

impl FrameUse {
    fn new(has_gradient: bool) -> Self {
        Self {
            used: true,
            has_gradient,
            created: true,
        }
    }

    fn begin(&mut self) {
        self.used = false;
        self.created = false;
    }

    fn draw(&mut self, bounds: [f32; 4], isolated: bool, damage: &mut Vec<[f32; 4]>) {
        self.used = true;
        if self.has_gradient && (self.created || isolated) {
            damage.push(bounds);
        }
    }
}

// Offscreen layers are kept while they are drawn every frame, and evicted
// targets are recycled by size so steady animation allocates no textures.
pub(super) struct Layer {
    pub content: GpuTexture,
    pub mask: Option<GpuTexture>,
    pub size: (u32, u32),
    rounded: bool,
    first: u64,
    usage: FrameUse,
}

struct SizedTarget {
    exact: (u32, u32),
    target: (u32, u32),
    uses: u32,
    last: u64,
    changed: bool,
}

impl SizedTarget {
    fn used_within(&self, frames: u64, now: u64) -> bool {
        now.saturating_sub(self.last) <= frames
    }
}

pub(super) const PAGE: u32 = crate::budget::PAGE;
pub(super) const GUTTER: u32 = crate::budget::GUTTER;

pub(super) struct Page {
    pub level: u32,
    pub height: u32,
    owner: Option<usize>,
    pub texture: Option<GpuTexture>,
    pub written: bool,
    pub scene: Scene,
    shelf: crate::budget::ScratchShelf,
}

impl Page {
    fn alloc(&mut self, w: u32, h: u32) -> Option<(u32, u32)> {
        self.shelf.alloc(self.height, w, h)
    }
}

#[derive(Default)]
pub(in crate::v2) struct Cache {
    pub(super) pages: Vec<Page>,
    levels: Vec<crate::budget::ScratchLevel>,
    pub(super) spare_scenes: Vec<Scene>,
    recycled: Vec<((u32, u32), GpuTexture)>,
    pub(super) lookup_key: Vec<u8>,
    // Uncached layers by the frame they first appeared in and their last.
    layer_seen: Map<(u64, u64), (u64, u64)>,
    layers: Map<Vec<u8>, Layer>,
    layer_bytes: usize,
    pool: Map<(u32, u32), Vec<(Option<GpuTexture>, u64)>>,
    large_sizes: Map<(u32, u32), (u64, u64)>,
    sized: Vec<SizedTarget>,
    pool_bytes: usize,
    skipped_paints: u64,
    scratch_needed: u32,
    // Uncached targets drawn this frame return to the pool when it ends.
    transient: Vec<Layer>,
    #[cfg(has_effects)]
    gradient_key: Vec<u8>,
    pub(super) uniforms: Vec<f32>,
    // Uncached gradients by the frame they first appeared in and their last.
    fresh: Map<(u64, u64), (u64, u64)>,
    gradient_damage: Vec<[f32; 4]>,
    frame: u64,
    raster_budget: usize,
    /// Offscreen renders since creation, for tests.
    pub(in crate::v2) rasters: usize,
    pub(in crate::v2) blurs: usize,
    pub(in crate::v2) targets: usize,
    tiles: Map<Vec<u8>, (Rc<Texture>, FrameUse)>,
    // Built paths by their commands, style, transform and clip. Entries own
    // their commands, so the address in a key cannot be reused while cached.
    #[cfg(has_paths)]
    paths: Map<Vec<u8>, (Rc<[u8]>, Option<gpui::PaintedPath>, bool)>,
    #[cfg(has_paths)]
    path_key: Vec<u8>,
    outlines: Map<Vec<u8>, (Rc<slice::Outline>, bool)>,
    outline_key: Vec<u8>,
    pub(super) retained: Vec<Rc<Texture>>,
    pub(super) retained_texts: Vec<Rc<[Glyph]>>,
}

// Pixels of new gradient bitmaps per frame, and the largest one cached.
const RASTER_BUDGET: usize = 256 * 1024;
const MAX_GRADIENT_PIXELS: usize = 256 * 256;
const LAYER_BUDGET: usize = 256 * 1024 * 1024;
const POOL_BUDGET: usize = 128 * 1024 * 1024;
const POOL_IDLE_FRAMES: u64 = 2;
const SIZED_IDLE_FRAMES: u64 = 6;
const SETTLED_USES: u32 = 3;
const STILL_FRAMES: u64 = 30;
pub(super) const SPARE_SCENE_LIMIT: usize = 8;
const TILE_LIMIT: usize = 256;
#[cfg(has_paths)]
const PATH_LIMIT: usize = 1024;
const OUTLINE_LIMIT: usize = 1024;
const RECYCLED_CAPACITY_LIMIT: usize = 256;
const LOOKUP_KEY_CAPACITY_LIMIT: usize = 64 * 1024;

fn texture_bytes((w, h): (u32, u32)) -> usize {
    w as usize * h as usize * 4
}

fn keep_exact(sized: &mut Vec<SizedTarget>, exact: (u32, u32), frame: u64) {
    sized.retain(|known| known.exact != exact);
    sized.push(SizedTarget {
        exact,
        target: exact,
        uses: 1,
        last: frame,
        changed: false,
    });
}

fn digest_key(bytes: &[u8]) -> (u64, u64) {
    let mut a = Fast(0);
    a.write(bytes);
    let mut b = Fast(0x9e37_79b9_7f4a_7c15);
    b.write(bytes);
    (a.finish(), b.finish())
}

impl Cache {
    #[cfg(test)]
    pub(in crate::v2) fn tile_count(&self) -> usize {
        self.tiles.len()
    }

    #[cfg(test)]
    pub(in crate::v2) fn layer_count(&self) -> usize {
        self.layers.len()
    }

    #[cfg(test)]
    pub(in crate::v2) fn pooled_pages(&self, height: u32) -> usize {
        self.pool.get(&(PAGE, height)).map_or(0, |entries| {
            entries.len() - crate::budget::deferred_count(entries)
        })
    }

    pub(in crate::v2) fn target_bytes(&self) -> (usize, usize) {
        let deferred: usize =
            crate::budget::scratch_reuse_heights(crate::budget::SHORT_PAGE_HEIGHT)
                .filter_map(|height| {
                    let entries = self.pool.get(&(PAGE, height))?;
                    Some(crate::budget::deferred_count(entries) * texture_bytes((PAGE, height)))
                })
                .sum();
        (self.layer_bytes, self.pool_bytes - deferred)
    }

    pub(in crate::v2) fn begin(&mut self, reset: bool) {
        self.pages.clear();
        for level in &mut self.levels {
            level.clear();
        }
        self.retained.clear();
        self.retained_texts.clear();
        if reset {
            self.tiles.clear();
            self.fresh.clear();
            for (_, layer) in std::mem::take(&mut self.layers) {
                self.recycle(layer);
            }
            self.layer_bytes = 0;
            self.layer_seen.clear();
        }
        for layer in self.layers.values_mut() {
            layer.usage.begin();
        }
        for (_, usage) in self.tiles.values_mut() {
            usage.begin();
        }
        self.frame += 1;
        self.raster_budget = RASTER_BUDGET;
        self.gradient_damage.clear();
        self.drop_unused_scratch_pages();
    }

    fn drop_unused_scratch_pages(&mut self) {
        let keep = self.scratch_needed;
        if keep == 0 {
            return;
        }
        let mut freed = 0usize;
        self.pool.retain(|size, textures| {
            if size.0 == PAGE
                && size.1 > keep
                && size.1 == crate::budget::scratch_page_height(size.1)
                && !self.sized.iter().any(|known| known.target == *size)
            {
                freed += textures.len() * texture_bytes(*size);
                false
            } else {
                true
            }
        });
        self.pool_bytes = self.pool_bytes.saturating_sub(freed);
    }

    pub(super) fn project_gradient_damage(&mut self, start: usize, bounds: [f32; 4]) {
        if self.gradient_damage.len() > start {
            self.gradient_damage.truncate(start);
            self.gradient_damage.push(bounds);
        }
    }

    pub(in crate::v2) fn gradient_damage(&self) -> &[[f32; 4]] {
        &self.gradient_damage
    }

    #[cfg(has_effects)]
    pub(in crate::v2) fn clear_gradient_damage(&mut self) {
        self.gradient_damage.clear();
    }

    pub(super) fn finish(&mut self) {
        let mut freed_bytes = 0usize;
        for (_, layer) in self.layers.extract_if(|_, layer| !layer.usage.used) {
            freed_bytes += Self::layer_size(&layer);
            let size = layer.size;
            let frame = self.frame;
            let in_use = |known: &SizedTarget| known.target == size && known.last == frame;
            if layer.rounded && !self.sized.iter().any(in_use) {
                continue;
            }
            for texture in [Some(layer.content), layer.mask].into_iter().flatten() {
                self.recycled.push((size, texture));
            }
        }
        self.layer_bytes -= freed_bytes;
        let mut recycled = std::mem::take(&mut self.recycled);
        for (size, texture) in recycled.drain(..) {
            self.give(size, texture);
        }
        if recycled.capacity() > RECYCLED_CAPACITY_LIMIT {
            recycled.shrink_to(RECYCLED_CAPACITY_LIMIT);
        }
        self.recycled = recycled;
        if self.lookup_key.capacity() > LOOKUP_KEY_CAPACITY_LIMIT {
            self.lookup_key.shrink_to(LOOKUP_KEY_CAPACITY_LIMIT);
        }
        if self.outline_key.capacity() > LOOKUP_KEY_CAPACITY_LIMIT {
            self.outline_key.clear();
            self.outline_key.shrink_to(LOOKUP_KEY_CAPACITY_LIMIT);
        }
        for layer in std::mem::take(&mut self.transient) {
            for texture in [Some(layer.content), layer.mask].into_iter().flatten() {
                self.give(layer.size, texture);
            }
        }
        self.tiles.retain(|_, (_, usage)| usage.used);
        if self.tiles.len() > TILE_LIMIT {
            let mut excess = self.tiles.len() - TILE_LIMIT;
            self.tiles.retain(|_, _| {
                if excess > 0 {
                    excess -= 1;
                    false
                } else {
                    true
                }
            });
        }
        #[cfg(has_paths)]
        {
            self.paths.retain(|_, (_, _, used)| std::mem::take(used));
            if self.paths.len() > PATH_LIMIT {
                let mut excess = self.paths.len() - PATH_LIMIT;
                self.paths.retain(|_, _| {
                    if excess > 0 {
                        excess -= 1;
                        false
                    } else {
                        true
                    }
                });
            }
        }
        self.outlines.retain(|_, (_, used)| std::mem::take(used));
        let frame = self.frame;
        self.fresh.retain(|_, (_, last)| *last == frame);
        self.layer_seen.retain(|_, (_, last)| *last == frame);
        self.large_sizes
            .retain(|_, (_, last)| frame.saturating_sub(*last) <= POOL_IDLE_FRAMES + 1);
        self.sized
            .retain(|known| known.used_within(SIZED_IDLE_FRAMES, frame));
        let mut scratch_needed = 0u32;
        for mut page in std::mem::take(&mut self.pages) {
            page.scene.clear();
            self.spare_scenes.push(page.scene);
            if page.owner.is_none() {
                let fit = crate::budget::scratch_page_height(page.shelf.needed);
                scratch_needed = scratch_needed.max(fit);
                if page.height > fit {
                    continue;
                }
                self.return_target((PAGE, page.height), page.texture);
            } else {
                scratch_needed = scratch_needed.max(crate::budget::scratch_page_height(page.shelf.needed));
            }
        }
        self.scratch_needed = scratch_needed;
        if self.spare_scenes.len() > SPARE_SCENE_LIMIT {
            self.spare_scenes.truncate(SPARE_SCENE_LIMIT);
        }
        self.skipped_paints = 0;
        self.trim_pool(POOL_IDLE_FRAMES);
    }

    pub(in crate::v2) fn skip_paint(&mut self) {
        if self.skipped_paints < POOL_IDLE_FRAMES {
            self.skipped_paints += 1;
            if self.skipped_paints == POOL_IDLE_FRAMES {
                self.trim_pool(0);
            }
        }
    }

    fn trim_pool(&mut self, max_idle: u64) {
        let frame = self.frame;
        let mut freed = 0usize;
        self.pool.retain(|size, textures| {
            let bytes = texture_bytes(*size);
            let before = textures.len();
            let once = self.large_sizes.get(size).is_some_and(|(first, last)| first == last);
            let idle = if once { 0 } else { max_idle };
            textures.retain(|(_, returned)| frame.saturating_sub(*returned) <= idle);
            freed += (before - textures.len()) * bytes;
            !textures.is_empty()
        });
        self.pool_bytes = self.pool_bytes.saturating_sub(freed);
    }

    fn layer_size(layer: &Layer) -> usize {
        texture_bytes(layer.size) * (1 + layer.mask.is_some() as usize)
    }

    fn recycle(&mut self, layer: Layer) {
        self.layer_bytes -= Self::layer_size(&layer);
        for texture in [Some(layer.content), layer.mask].into_iter().flatten() {
            self.give(layer.size, texture);
        }
    }

    /// Returns a render target to the pool once nothing draws it any more.
    pub(super) fn give(&mut self, size: (u32, u32), texture: GpuTexture) {
        self.return_target(size, Some(texture));
    }

    fn return_target(&mut self, size: (u32, u32), texture: Option<GpuTexture>) {
        let bytes = texture_bytes(size);
        if self.pool_bytes + bytes <= POOL_BUDGET {
            self.pool_bytes += bytes;
            crate::budget::return_target(self.pool.entry(size).or_default(), texture, self.frame);
        }
    }

    pub(super) fn target_size(&mut self, exact: (u32, u32)) -> (u32, u32) {
        let frame = self.frame;
        if let Some(known) = self.sized.iter_mut().find(|known| known.exact == exact) {
            known.uses += (known.last < frame) as u32;
            known.last = frame;
            let target = known.target;
            if known.uses <= SETTLED_USES {
                return target;
            }
            known.target = exact;
            known.changed = false;
            let in_use = |known: &SizedTarget| {
                known.target == target && known.used_within(POOL_IDLE_FRAMES, frame)
            };
            if !self.sized.iter().any(in_use) {
                self.drop_spares(target);
            }
            return exact;
        }
        let mut changed = false;
        let mut keeps_changing = false;
        for known in &self.sized {
            if known.last < frame
                && known.used_within(POOL_IDLE_FRAMES + 1, frame)
                && crate::budget::changed_slightly(known.exact, exact)
            {
                changed = true;
                keeps_changing |= known.changed;
            }
        }
        let shared = (
            crate::budget::changing_target_side(exact.0),
            crate::budget::changing_target_side(exact.1),
        );
        let target = if keeps_changing && dimensions(shared.0, shared.1).is_ok() {
            self.drop_left_targets(exact, shared);
            shared
        } else {
            exact
        };
        self.sized.push(SizedTarget {
            exact,
            target,
            uses: 1,
            last: frame,
            changed,
        });
        target
    }

    fn drop_left_targets(&mut self, exact: (u32, u32), target: (u32, u32)) {
        let frame = self.frame;
        let recent = |last: u64| last + 1 >= frame;
        let beside = self.large_sizes.get(&target).is_some_and(|(_, last)| recent(*last));
        for index in 0..self.sized.len() {
            let known = &self.sized[index];
            let left = known.target != target
                && known.last < frame
                && crate::budget::changed_slightly(known.exact, exact)
                && self
                    .large_sizes
                    .get(&known.target)
                    .is_some_and(|(_, last)| !beside || !recent(*last));
            if left {
                self.drop_spares(known.target);
            }
        }
    }

    fn drop_spares(&mut self, size: (u32, u32)) {
        if let Some(spares) = self.pool.remove(&size) {
            let freed = spares.len() * texture_bytes(size);
            self.pool_bytes = self.pool_bytes.saturating_sub(freed);
        }
    }

    pub(super) fn take(&mut self, size: (u32, u32)) -> Option<GpuTexture> {
        self.take_target(size, false).flatten()
    }

    fn take_target(&mut self, size: (u32, u32), defer: bool) -> Option<Option<GpuTexture>> {
        if size.0.max(size.1) > PAGE {
            self.large_sizes.entry(size).or_insert((self.frame, self.frame)).1 = self.frame;
        }
        let texture = crate::budget::take_target(self.pool.get_mut(&size)?, defer)?;
        self.pool_bytes -= texture_bytes(size);
        Some(texture)
    }

    /// Whether an uncached layer was also drawn in the previous frame, in
    /// which case it is worth a texture of its own.
    pub(super) fn lookup_layer_stable(&mut self) -> bool {
        let frame = self.frame;
        let digest = digest_key(self.lookup_key.as_slice());
        if let Some((first, last)) = self.layer_seen.get_mut(&digest) {
            *last = frame;
            return *first < frame;
        }
        self.layer_seen.insert(digest, (frame, frame));
        false
    }

    /// Reserves a rectangle in this frame's scratch pages, or None if it is
    /// larger than a page.
    pub(super) fn slot(
        &mut self,
        renderer: &mut MetalRenderer,
        level: u32,
        w: u32,
        h: u32,
    ) -> Result<Option<(usize, u32, u32)>> {
        let padded_height = crate::budget::padded(h);
        if crate::budget::padded(w) > PAGE || padded_height > PAGE {
            return Ok(None);
        }
        let depth = level as usize;
        if depth >= self.levels.len() {
            self.levels.resize_with(depth + 1, Default::default);
        }
        for index in self.levels[depth].recent.into_iter().flatten() {
            let page = &mut self.pages[index];
            let Some((x, y)) = page.alloc(w, h) else {
                continue;
            };
            if !page.written {
                return self.place(renderer, index, (x, y), w, h).map(Some);
            }
            if let Some(owner) = page.owner {
                let needed = page.shelf.needed;
                self.pages[owner].shelf.needed = self.pages[owner].shelf.needed.max(needed);
            }
            return Ok(Some((index, x, y)));
        }
        let needed = crate::budget::scratch_page_height(padded_height);
        let owner = depth
            .checked_sub(2)
            .and_then(|source| self.levels[source].take(needed))
            .map(|index| self.pages[index].owner.unwrap_or(index));
        let (height, texture) = if let Some(index) = owner {
            let page = &self.pages[index];
            (page.height, page.texture.clone())
        } else {
            let defer = self.levels[depth].has_gap(w, h);
            crate::budget::scratch_reuse_heights(needed)
                .find_map(|height| Some((height, self.take_target((PAGE, height), defer)?)))
                .unwrap_or((needed, None))
        };
        let mut page = Page {
            written: false,
            level,
            height,
            owner,
            texture,
            scene: self.spare_scenes.pop().unwrap_or_default(),
            shelf: Default::default(),
        };
        let at = page.alloc(w, h).context("scratch page overflow")?;
        let shelves = &mut self.levels[depth];
        if let Some(index) = shelves.recent[1] {
            let older = &self.pages[index];
            if older.written
                && crate::budget::scratch_page_height(older.shelf.needed) == older.height
            {
                shelves.remember(index, older.height, &older.shelf);
            }
        }
        let index = self.pages.len();
        shelves.add(index, height);
        self.pages.push(page);
        self.place(renderer, index, at, w, h).map(Some)
    }

    fn place(
        &mut self,
        renderer: &mut MetalRenderer,
        index: usize,
        (x, y): (u32, u32),
        w: u32,
        h: u32,
    ) -> Result<(usize, u32, u32)> {
        let page = &self.pages[index];
        let depth = page.level as usize;
        let owner = page.owner.unwrap_or(index);
        if owner != index {
            let needed = page.shelf.needed;
            self.pages[owner].shelf.needed = self.pages[owner].shelf.needed.max(needed);
        }
        if self.pages[index].texture.is_some() {
            self.pages[index].written = true;
            return Ok((index, x, y));
        }
        if self.pages[owner].texture.is_none() {
            let level = &mut self.levels[depth];
            if let Some(older) = level.take_gap(w, h) {
                let page = &mut self.pages[older];
                let (left, top) = page.alloc(w, h).context("scratch gap overflow")?;
                level.remember(older, page.height, &page.shelf);
                return Ok((older, left, top));
            }
            let page = &mut self.pages[owner];
            self.targets += 1;
            page.texture = Some(renderer.new_scene_texture(dimensions(PAGE, page.height)?)?);
        }
        if owner != index {
            self.pages[index].texture = self.pages[owner].texture.clone();
        }
        self.pages[index].written = true;
        Ok((index, x, y))
    }

    pub(super) fn layer_for_lookup(
        &mut self,
        exact: Option<(u32, u32)>,
        bounds: [f32; 4],
        isolated: bool,
    ) -> Option<&Layer> {
        let layer = self.layers.get_mut(self.lookup_key.as_slice())?;
        if let Some(exact) = exact
            && layer.rounded
            && self.frame - layer.first > STILL_FRAMES
        {
            keep_exact(&mut self.sized, exact, self.frame);
            return None;
        }
        layer
            .usage
            .draw(bounds, isolated, &mut self.gradient_damage);
        Some(layer)
    }

    pub(super) fn store_transient_layer(
        &mut self,
        size: (u32, u32),
        content: GpuTexture,
        mask: Option<GpuTexture>,
    ) {
        self.transient.push(Layer {
            content,
            mask,
            size,
            rounded: false,
            first: self.frame,
            usage: FrameUse::new(false),
        });
    }

    /// Keeps a layer for later frames if it fits the budget, and otherwise
    /// until the end of this frame.
    pub(super) fn store_layer(
        &mut self,
        key: Vec<u8>,
        size: (u32, u32),
        rounded: bool,
        content: GpuTexture,
        mask: Option<GpuTexture>,
        has_gradient: bool,
    ) {
        let layer = Layer {
            content,
            mask,
            size,
            rounded,
            first: self.frame,
            usage: FrameUse::new(has_gradient),
        };
        let bytes = Self::layer_size(&layer);
        if self.layer_bytes + bytes > LAYER_BUDGET {
            self.transient.push(layer);
            return;
        }
        self.layer_bytes += bytes;
        if let Some(old) = self.layers.insert(key, layer) {
            self.layer_bytes -= Self::layer_size(&old);
            if !old.rounded {
                self.transient.push(old);
            }
        }
    }

    /// Returns the outline of a path that casts a shadow, found again only when
    /// its commands, style, transform or blur change.
    pub(super) fn outline(
        &mut self,
        item: &Record,
        m: Transform,
        sigma: f32,
        find: impl FnOnce() -> slice::Outline,
    ) -> Rc<slice::Outline> {
        let key = &mut self.outline_key;
        key.clear();
        for v in [m.sx, m.ky, m.kx, m.sy, m.tx, m.ty, sigma] {
            key.extend(v.to_le_bytes());
        }
        key.extend_from_slice(&item.p[16..]);
        key.extend_from_slice(item.path.map_or(&[], |commands| commands));
        if let Some((outline, used)) = self.outlines.get_mut(key.as_slice()) {
            *used = true;
            return outline.clone();
        }
        let outline = Rc::new(find());
        if self.outlines.len() < OUTLINE_LIMIT {
            self.outlines.insert(key.clone(), (outline.clone(), true));
        }
        outline
    }

    /// Returns the tiles of a path, built again only when its commands,
    /// style, transform or clip change.
    #[cfg(has_paths)]
    pub(super) fn path(&mut self, item: &Record, state: State) -> Result<Option<gpui::PaintedPath>> {
        let commands = item.path.unwrap();
        let m = state.matrix;
        let affine = [m.sx, m.ky, m.kx, m.sy, m.tx, m.ty];
        let mask = state.mask();
        let key = &mut self.path_key;
        key.clear();
        key.extend((Rc::as_ptr(commands) as *const u8 as usize).to_le_bytes());
        key.extend((commands.len() as u64).to_le_bytes());
        let clip = mask.bounds;
        for v in affine.into_iter().chain([
            clip.origin.x.0,
            clip.origin.y.0,
            clip.size.width.0,
            clip.size.height.0,
        ]) {
            key.extend(v.to_le_bytes());
        }
        key.extend_from_slice(&item.p[16..]);
        if let Some((_, path, used)) = self.paths.get_mut(key.as_slice()) {
            *used = true;
            return Ok(path.clone());
        }
        let path = crate::paths::build(commands, &item.p[16..], affine, mask)
            .context("path paint failed")?;
        self.paths
            .insert(key.clone(), (commands.clone(), path.clone(), true));
        Ok(path)
    }

    /// Returns a cached bitmap for a gradient that has kept its parameters
    /// since the previous frame, rasterizing it within this frame's budget.
    /// Changing gradients return None and are drawn by a shader instead.
    #[cfg(has_effects)]
    pub(super) fn gradient(
        &mut self,
        renderer: &MetalRenderer,
        item: &Record,
        (w, h): (u32, u32),
        force: bool,
        isolated: bool,
        bounds: [f32; 4],
    ) -> Result<Option<AtlasTile>> {
        // Only the output resolution and normalized gradient affect the bitmap.
        // Bounds and corner radii are applied by the sprite shader.
        let key = &mut self.gradient_key;
        key.clear();
        for value in [item.op, w, h] {
            key.extend(value.to_le_bytes());
        }
        key.extend_from_slice(&item.p[32..]);
        let pixels = w as usize * h as usize;
        if let Some((tex, usage)) = self.tiles.get_mut(key.as_slice()) {
            usage.draw(bounds, isolated, &mut self.gradient_damage);
            return Ok(Some(tex.tile));
        }
        let frame = self.frame;
        let digest = digest_key(key.as_slice());
        let stable = self
            .fresh
            .get(&digest)
            .is_some_and(|(first, _)| *first < frame);
        if !force && !(stable && pixels <= MAX_GRADIENT_PIXELS && pixels <= self.raster_budget) {
            if isolated && pixels <= MAX_GRADIENT_PIXELS {
                self.gradient_damage.push(bounds);
            }
            match self.fresh.get_mut(&digest) {
                Some((_, last)) => *last = frame,
                None => {
                    self.fresh.insert(digest, (frame, frame));
                }
            }
            return Ok(None);
        }
        if dimensions(w, h).is_err() || pixels > crate::effects::MAX_PIXELS {
            return Ok(None);
        }
        self.raster_budget = self.raster_budget.saturating_sub(pixels);
        self.fresh.remove(&digest);
        if stable {
            self.gradient_damage.push(bounds);
        }
        let data = crate::effects::gradient(item.op, item.p, w, h).context("gradient failed")?;
        let tex = Texture::bgra(renderer, w, h, w as usize * 4, &data)?;
        let tile = tex.tile;
        self.tiles.insert(key.clone(), (tex, FrameUse::new(stable)));
        Ok(Some(tile))
    }
}

pub(super) fn write_key<'a>(
    out: &mut Vec<u8>,
    items: impl Iterator<Item = Record<'a>>,
    parameters: &[f32],
) {
    write_records_key(out, 0, items, parameters, true);
}

pub(super) fn write_source_key<'a>(
    out: &mut Vec<u8>,
    items: impl Iterator<Item = Record<'a>>,
    scale: f32,
    source: Rect,
) {
    write_records_key(
        out,
        0,
        items,
        &[
            scale,
            source.left().0,
            source.top().0,
            source.size.width.0,
            source.size.height.0,
        ],
        false,
    );
}

pub(super) fn write_shadow_key<'a>(
    out: &mut Vec<u8>,
    items: impl Iterator<Item = Record<'a>>,
    scale: f32,
    sigma: f32,
    source: Rect,
) {
    write_records_key(
        out,
        1,
        items,
        &[
            scale,
            source.left().0,
            source.top().0,
            source.size.width.0,
            source.size.height.0,
        ],
        false,
    );
    out.extend_from_slice(&sigma.to_le_bytes());
}

pub(super) fn write_slices_key(out: &mut Vec<u8>, path: &[u8], sigma: f32, area: Rect) {
    out.clear();
    out.push(2);
    for v in [
        sigma,
        area.left().0,
        area.top().0,
        area.size.width.0,
        area.size.height.0,
    ] {
        out.extend_from_slice(&v.to_le_bytes());
    }
    out.extend_from_slice(path);
}

fn write_records_key<'a>(
    out: &mut Vec<u8>,
    tag: u8,
    items: impl Iterator<Item = Record<'a>>,
    parameters: &[f32],
    skip_outer_alpha: bool,
) {
    out.clear();
    let needed = 1 + parameters.len() * 4 + items.size_hint().0 * 8;
    out.reserve(needed);
    out.push(tag);
    for v in parameters {
        out.extend_from_slice(&v.to_le_bytes());
    }
    for (i, item) in items.enumerate() {
        let op = item.op | (item.curve as u32) << 16;
        if skip_outer_alpha && i == 0 && matches!(item.op, 9 | 72) {
            out.extend_from_slice(&op.to_le_bytes());
            continue;
        }
        let header = u64::from(op) | (item.p.len() as u64) << 32;
        out.extend_from_slice(&header.to_le_bytes());
        out.extend_from_slice(item.p);
    }
}

#[cfg(test)]
pub(super) fn key(items: &[Record], parameters: &[f32]) -> Vec<u8> {
    let mut out = Vec::new();
    write_key(&mut out, items.iter().copied(), parameters);
    out
}

#[cfg(test)]
pub(super) fn source_key(items: &[Record], scale: f32, source: Rect) -> Vec<u8> {
    let mut out = Vec::new();
    write_source_key(&mut out, items.iter().copied(), scale, source);
    out
}

#[cfg(test)]
pub(super) fn shadow_key(items: &[Record], scale: f32, sigma: f32, source: Rect) -> Vec<u8> {
    let mut out = Vec::new();
    write_shadow_key(&mut out, items.iter().copied(), scale, sigma, source);
    out
}

#[cfg(test)]
pub(super) fn slices_key(path: &[u8], sigma: f32, area: Rect) -> Vec<u8> {
    let mut out = Vec::new();
    write_slices_key(&mut out, path, sigma, area);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn write_keys_match_owned_keys_and_reuse_buffer() {
        let alpha_params = 0.5f32.to_le_bytes();
        let quad_params = [1u8, 2, 3, 4, 5, 6, 7, 8];
        let items = [
            Record {
                curve: CornerCurve::Continuous,
                ..Record::leaf(9, &alpha_params)
            },
            Record::leaf(3, &quad_params),
        ];
        let blend_items = [
            Record::leaf(72, &alpha_params),
            Record::leaf(3, &quad_params),
        ];
        let params = [2.0, 1.0, -3.5, 40.0, 50.0];
        let area = rect(4.0, 8.0, 64.0, 32.0);
        let path_bytes = [9u8, 8, 7, 6, 5];

        let mut buf = vec![0xff; 128];
        write_key(&mut buf, items.iter().copied(), &params);
        assert_eq!(buf, key(&items, &params));
        assert_eq!(buf[0], 0);

        write_key(&mut buf, blend_items.iter().copied(), &params);
        assert_eq!(buf, key(&blend_items, &params));

        write_source_key(&mut buf, items.iter().copied(), 2.0, area);
        assert_eq!(buf, source_key(&items, 2.0, area));
        assert_ne!(buf, key(&items, &[2.0, 4.0, 8.0, 64.0, 32.0]));

        write_shadow_key(&mut buf, items.iter().copied(), 2.0, 3.25, area);
        assert_eq!(buf, shadow_key(&items, 2.0, 3.25, area));
        assert_eq!(buf[0], 1);

        write_slices_key(&mut buf, &path_bytes, 1.5, area);
        assert_eq!(buf, slices_key(&path_bytes, 1.5, area));
        assert_eq!(buf[0], 2);
    }

    #[test]
    fn an_outline_is_found_once_while_it_is_drawn() {
        let mut cache = Cache::default();
        let (style, faded) = ([7u8; 40], [8u8; 40]);
        let [commands, copied, longer]: [Rc<[u8]>; 3] = [56, 56, 84].map(|size| vec![1; size].into());
        let item = |p, path| Record {
            path: Some(path),
            ..Record::leaf(6, p)
        };
        let scale = Transform::from_scale;
        let mut found = 0;
        let mut look = |cache: &mut Cache, item: Record, m: Transform, sigma: f32| {
            cache.outline(&item, m, sigma, || {
                found += 1;
                slice::Outline {
                    bounds: rect(found as f32, 0., 1., 1.),
                    slices: None,
                }
            });
            found
        };
        assert_eq!(look(&mut cache, item(&style, &commands), scale(2., 2.), 8.), 1);
        assert_eq!(look(&mut cache, item(&style, &copied), scale(2., 2.), 8.), 1);
        assert_eq!(look(&mut cache, item(&style, &commands), scale(1., 1.), 8.), 2);
        assert_eq!(look(&mut cache, item(&style, &commands), scale(2., 2.), 9.), 3);
        assert_eq!(look(&mut cache, item(&faded, &commands), scale(2., 2.), 8.), 4);
        assert_eq!(look(&mut cache, item(&style, &longer), scale(2., 2.), 8.), 5);
        cache.finish();
        assert_eq!(look(&mut cache, item(&style, &commands), scale(2., 2.), 8.), 5);
        cache.finish();
        assert_eq!(cache.outlines.len(), 1);
        cache.finish();
        assert_eq!(look(&mut cache, item(&style, &commands), scale(2., 2.), 8.), 6);
    }

    #[test]
    fn list_keys_use_local_offsets_and_match_inline_records() {
        let mut list = List::default();
        let opacity = 0.25f32.to_le_bytes();
        let mut quad = [0u8; 76];
        quad[72..].copy_from_slice(&1u32.to_le_bytes());
        list.push(9, &[0; 12], None, None, None, None).unwrap();
        let mut alpha = [0u8; 12];
        alpha[8..].copy_from_slice(&opacity);
        list.push(9, &alpha, None, None, None, None).unwrap();
        list.push(3, &quad, Some(CornerCurve::Continuous), None, None, None).unwrap();
        list.push(10, &[0; 8], None, None, None, None).unwrap();
        let items = Records::List(&list);
        let expected = [
            Record::leaf(9, &opacity),
            Record { curve: CornerCurve::Continuous, ..Record::leaf(3, &quad[8..72]) },
            Record::leaf(10, &[]),
        ];
        let source = rect(4., 8., 64., 32.);
        let mut out = Vec::new();
        write_key(&mut out, items.iter(1..4), &[2.]);
        assert_eq!(out, key(&expected, &[2.]));
        write_source_key(&mut out, items.iter(1..4), 2., source);
        assert_eq!(out, source_key(&expected, 2., source));
        write_shadow_key(&mut out, items.iter(1..4), 2., 1.5, source);
        assert_eq!(out, shadow_key(&expected, 2., 1.5, source));
    }

    #[test]
    fn lookup_key_stability_and_cloned_parent_isolation() {
        let mut cache = Cache::default();
        let parent = [Record::leaf(3, &[1, 2, 3, 4])];
        let child = [Record::leaf(3, &[5, 6, 7, 8])];
        let area = rect(0.0, 0.0, 20.0, 20.0);

        cache.frame = 1;
        write_source_key(&mut cache.lookup_key, parent.iter().copied(), 1.0, area);
        assert!(!cache.lookup_layer_stable());
        assert!(!cache.lookup_layer_stable());

        let owned_parent = cache.lookup_key.clone();
        write_source_key(&mut cache.lookup_key, child.iter().copied(), 1.0, area);
        assert_ne!(owned_parent, cache.lookup_key);
        assert_eq!(owned_parent, source_key(&parent, 1.0, area));
        assert!(!cache.lookup_layer_stable());

        cache.frame = 2;
        write_source_key(&mut cache.lookup_key, parent.iter().copied(), 1.0, area);
        assert!(cache.lookup_layer_stable());
    }

    #[test]
    fn digest_key_distinguishes_tags_lengths_and_bytes() {
        let base = b"\x00abcdefg";
        let same = b"\x00abcdefg";
        let diff_tag = b"\x01abcdefg";
        let diff_len = b"\x00abcdefgh";
        let diff_byte = b"\x00abcdeff";
        assert_eq!(digest_key(base), digest_key(same));
        assert_ne!(digest_key(base), digest_key(diff_tag));
        assert_ne!(digest_key(base), digest_key(diff_len));
        assert_ne!(digest_key(base), digest_key(diff_byte));
    }

    #[test]
    fn lookup_layer_stable_tracks_multiple_keys_across_frames() {
        let mut cache = Cache::default();
        let k1 = [Record::leaf(3, &[1, 0, 0, 0])];
        let k2 = [Record::leaf(3, &[2, 0, 0, 0])];
        let k3 = [Record::leaf(3, &[3, 0, 0, 0])];
        let area = rect(0.0, 0.0, 16.0, 16.0);

        cache.frame = 1;
        write_source_key(&mut cache.lookup_key, k1.iter().copied(), 1.0, area);
        assert!(!cache.lookup_layer_stable());
        write_source_key(&mut cache.lookup_key, k2.iter().copied(), 1.0, area);
        assert!(!cache.lookup_layer_stable());
        cache.finish();

        cache.frame = 2;
        write_source_key(&mut cache.lookup_key, k1.iter().copied(), 1.0, area);
        assert!(cache.lookup_layer_stable());
        write_source_key(&mut cache.lookup_key, k3.iter().copied(), 1.0, area);
        assert!(!cache.lookup_layer_stable());
        write_source_key(&mut cache.lookup_key, k2.iter().copied(), 1.0, area);
        assert!(cache.lookup_layer_stable());
        cache.finish();

        cache.frame = 3;
        write_source_key(&mut cache.lookup_key, k3.iter().copied(), 1.0, area);
        assert!(cache.lookup_layer_stable());
    }
}

