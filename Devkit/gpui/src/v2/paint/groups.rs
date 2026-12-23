use super::*;
use cache::{GUTTER, PAGE};
use gpu::GpuTexture;
use objc2_metal::MTLTexture;

fn transform(p: &[u8]) -> Transform {
    let [a, b, c, d, x, y] = floats(p, 0);
    Transform::from_row(a, b, c, d, x, y)
}

fn map(bounds: Rect, m: Transform) -> Rect {
    tiny_skia::Rect::from_xywh(
        bounds.left().0,
        bounds.top().0,
        bounds.size.width.0,
        bounds.size.height.0,
    )
    .and_then(|r| r.transform(m))
    .map(|r| rect(r.left(), r.top(), r.width(), r.height()))
    .unwrap_or_default()
}

fn cover(bounds: Rect) -> Rect {
    if bounds.is_empty() {
        return Rect::default();
    }
    let x = bounds.left().0.floor();
    let y = bounds.top().0.floor();
    rect(
        x,
        y,
        bounds.right().0.ceil() - x,
        bounds.bottom().0.ceil() - y,
    )
}

fn extent(area: Rect) -> (u32, u32) {
    (area.size.width.0 as u32, area.size.height.0 as u32)
}

fn path_bounds(item: &Record) -> Rect {
    let p = item.p;
    let margin = if word(p, 16) == 1 {
        scalar(p, 24).abs() * scalar(p, 40).max(1.)
    } else {
        0.
    };
    let mut bounds = Rect::default();
    for cmd in item.path.unwrap().as_chunks::<28>().0 {
        let n = match word(cmd, 0) {
            0 | 1 => 1,
            2 => 2,
            3 => 3,
            _ => 0,
        };
        for j in 0..n {
            let [x, y] = floats(cmd, 4 + 8 * j);
            bounds = bounds.join(&rect(x - 1., y - 1., 2., 2.));
        }
    }
    bounds.dilate(Px(margin))
}

fn measure(items: Records<'_>, range: Range<usize>, m: Transform) -> Rect {
    let mut total = Rect::default();
    let mut i = range.start;
    while i < range.end {
        if let Records::List(list) = items
            && let Some([x, y, w, h]) = list.leaf_rect(i)
        {
            total = total.join(&map(rect(x, y, w, h), m));
            i += 1;
            continue;
        }
        let item = &items.at(i);
        let p = item.p;
        let children = i + 1..item.end;
        let area = match item.op {
            6 => map(path_bounds(item), m),
            9 | 72 | 74 => measure(items, children, m),
            70 => {
                let [dx, dy, blur] = floats(p, 0);
                let content = measure(items, children, m);
                let offset = point(Px(m.sx * dx + m.kx * dy), Px(m.ky * dx + m.sy * dy));
                let stretch = (m.sx.abs() + m.kx.abs()).max(m.ky.abs() + m.sy.abs());
                let shadow = (content + offset).dilate(Px(3. * blur * stretch));
                content.join(&shadow)
            }
            11 => measure(items, children, m.pre_concat(transform(p))),
            66 => measure(items, i + 1..item.split, m).intersect(&measure(
                items,
                item.split + 1..item.end,
                m,
            )),
            _ => {
                let [x, y, w, h] = floats(p, if matches!(item.op, 5 | 21) { 16 } else { 0 });
                let mut r = rect(x, y, w, h);
                if item.op == 3 && word(p, 60) & 255 != 0 {
                    let [dx, dy, blur, spread] = floats(p, 44);
                    r = r.join(&(r + point(Px(dx), Px(dy))).dilate(Px(spread + 3. * blur.max(0.))));
                }
                map(r, m)
            }
        };
        total = total.join(&area);
        i = item.end + 1;
    }
    total
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_turned_group_measures_its_shadow_where_it_is_cast() {
        let shadow: Vec<u8> = [100f32.to_bits(), 0, 2f32.to_bits(), 0xff, 0].iter().flat_map(|w| w.to_le_bytes()).collect();
        let mut quad = vec![0; 64];
        for (i, v) in [0f32, 0., 10., 10.].iter().enumerate() {
            quad[4 * i..4 * i + 4].copy_from_slice(&v.to_le_bytes());
        }
        let mut items = [Record::leaf(70, &shadow), Record::leaf(3, &quad), Record::leaf(71, &[])];
        (items[0].end, items[1].end, items[2].end) = (2, 1, 2);
        let quarter = measure(Records::Slice(&items), 0..3, Transform::from_row(0., 1., -1., 0., 0., 0.));
        assert!(quarter.bottom().0 >= 116., "{quarter:?}");
        let half = measure(Records::Slice(&items), 0..3, Transform::from_scale(-1., -1.));
        assert!(half.left().0 <= -116., "{half:?}");
    }

    #[test]
    fn measuring_list_rectangles_keeps_shadow_and_transform_bounds() {
        let mut list = List::default();
        let mut quad = [0u8; 72];
        for (index, value) in [2.5f32, 3., 40., 20.].iter().enumerate() {
            let start = 8 + index * 4;
            quad[start..start + 4].copy_from_slice(&value.to_le_bytes());
        }
        list.push(3, &quad, None, None, None, None).unwrap();
        quad[52..56].copy_from_slice(&30f32.to_le_bytes());
        quad[68] = 255;
        list.push(3, &quad, None, None, None, None).unwrap();
        list.link(size(DevicePixels(100), DevicePixels(100)), 1.).unwrap();

        let inline = [list.record(0), list.record(1)];
        for m in [Transform::identity(), Transform::from_row(0., 1., -1., 0., 0., 0.)] {
            let expected = measure(Records::Slice(&inline), 0..2, m);
            assert_eq!(measure(Records::List(&list), 0..2, m), expected);
        }
    }

    #[test]
    fn panel_returns_stack_quad_for_opaque_matching_outline() {
        let mut p = [0u8; 64];
        for (i, v) in [2f32, 3., 40., 20., 6., 6., 6., 6.].iter().enumerate() {
            p[4 * i..4 * i + 4].copy_from_slice(&v.to_le_bytes());
        }
        p[32..36].copy_from_slice(&[255, 10, 20, 30]);
        let mut items = [Record {
            curve: CornerCurve::Continuous,
            ..Record::leaf(3, &p)
        }];
        items[0].end = 0;
        let (quad, curve) = panel(Records::Slice(&items), 0..1).unwrap();
        assert_eq!(curve, CornerCurve::Continuous);
        assert_eq!(&quad[..32], &p[..32]);
        assert_eq!(&quad[32..36], &[255, 255, 255, 255]);
        assert_eq!(&quad[36..], &[0u8; 28][..]);

        p[32] = 128;
        let translucent = [Record::leaf(3, &p)];
        assert!(panel(Records::Slice(&translucent), 0..1).is_none());
    }
}

fn apply(m: Transform, x: f32, y: f32) -> [f32; 2] {
    [m.sx * x + m.kx * y + m.tx, m.ky * x + m.sy * y + m.ty]
}

const MAX_SHADOW_PIXELS: f32 = 8_388_608.;
const MAX_SHADOW_SIDE: f32 = 8192.;
/// Shadows with a smaller sigma are blurred at full size, pixel by pixel.
const UNREDUCED_SIGMA: f32 = 8.;

pub(in crate::v2) fn shadow_sigma(radius: f32) -> f32 {
    if radius > 3. { radius - 0.4 } else { radius }
}

/// The scale a shadow is blurred at. A scale in motion rounds up to a quarter
/// octave, so that growing content reuses one texture.
pub(in crate::v2) fn shadow_scale(scale: f32) -> f32 {
    let quarters = (scale * 4.).round();
    if quarters > 0. && (scale * 4. - quarters).abs() < 0.001 {
        return quarters / 4.;
    }
    ((scale.log2() * 4.).ceil() / 4.).exp2()
}

fn outline<'a>(item: &Record<'a>) -> Option<&'a [u8]> {
    match item.op {
        3 if word(item.p, 60) & 255 == 0 => Some(&item.p[..32]),
        4 | 7 | 64 | 65 | 69 => Some(&item.p[..32]),
        5 => Some(&item.p[16..48]),
        _ => None,
    }
}

fn panel(items: Records<'_>, range: Range<usize>) -> Option<([u8; 64], CornerCurve)> {
    let first = &items.at(range.start);
    let shape = outline(first)?;
    let base = if first.op == 7 {
        &(range.start + 1 < first.end).then(|| items.at(range.start + 1))?
    } else {
        first
    };
    let covers = |base: &Record, inner: &[u8]| {
        let [x, y, w, h] = floats(shape, 0);
        let [bx, by, bw, bh] = floats(inner, 0);
        let square = floats::<4>(inner, 16) == [0.; 4];
        (inner == shape && base.curve == first.curve || square) && bx <= x && by <= y && bx + bw >= x + w && by + bh >= y + h
    };
    if base.op != 3 || word(base.p, 32) & 255 != 255 || !covers(base, outline(base)?) {
        return None;
    }
    let mut i = range.start;
    while i < range.end {
        let item = items.at(i);
        if outline(&item)? != shape || item.curve != first.curve {
            return None;
        }
        i = item.end + 1;
    }
    let mut quad = [0u8; 64];
    quad[..32].copy_from_slice(shape);
    quad[32..36].fill(255);
    Some((quad, first.curve))
}

impl Painter<'_, '_> {
    /// Renders children into a private texture on the GPU, in the command
    /// buffer of the frame that samples it.
    /// The children are clipped to the area inset by the gutter.
    fn raster(
        &mut self,
        range: Range<usize>,
        area: Rect,
        target: (u32, u32),
        m: Transform,
    ) -> Result<GpuTexture> {
        let (w, h) = extent(area);
        let size = dimensions(target.0, target.1)?;
        let g = GUTTER as f32;
        let state = State {
            matrix: m.post_translate(-area.left().0, -area.top().0),
            clip: rect(g, g, w as f32 - 2. * g, h as f32 - 2. * g),
            alpha: 1.,
            rounded: None,
        };
        let mut scene = self.cache.spare_scenes.pop().unwrap_or_default();
        scene.clear();
        let result = (|| {
            self.immediate += 1;
            let drawn = self.draw(&mut scene, state, range);
            self.immediate -= 1;
            drawn?;
            scene.finish();
            self.cache.rasters += 1;
            let texture = match self.cache.take(target) {
                Some(texture) => texture,
                None => {
                    self.cache.targets += 1;
                    self.renderer.new_scene_texture(size)?
                }
            };
            self.renderer.encode_offscreen(&scene, &texture)?;
            Ok(texture)
        })();
        scene.clear();
        if self.cache.spare_scenes.len() < cache::SPARE_SCENE_LIMIT {
            self.cache.spare_scenes.push(scene);
        }
        result
    }

    fn isolate(&mut self, scene: &mut Scene, state: State, i: usize) -> Result<()> {
        let item = &self.items.at(i);
        let mut children = i + 1..item.end;
        let mut m = state.matrix;
        let mut projection = Transform::identity();
        if item.op == 11 {
            let scale = m.sx.hypot(m.ky).max(m.sy.hypot(m.kx));
            projection = m.pre_scale(1. / scale, 1. / scale);
            m = Transform::from_scale(scale, scale);
        }
        let Some(inverse) = projection.invert() else {
            return Ok(());
        };
        let mut bounds = measure(
            self.items,
            i + 1..if item.op == 66 { item.split } else { item.end },
            m,
        );
        if item.op == 66 {
            children.start = item.split + 1;
            bounds = bounds.intersect(&measure(self.items, children.clone(), m));
        }
        let source = cover(bounds.intersect(&map(state.clip, inverse)));
        let dest = cover(map(source, projection).intersect(&state.clip));
        if source.is_empty() || dest.is_empty() {
            return Ok(());
        }
        let size = extent(source);
        // The texture depends on the children, scale, subpixel offset and
        // source rectangle. Projection, opacity and clip corners are applied
        // when compositing, so rotating or fading a group reuses its texture.
        if item.op == 11 {
            cache::write_source_key(
                &mut self.cache.lookup_key,
                self.items.iter(children.clone()),
                m.sx,
                source,
            );
        } else {
            cache::write_key(
                &mut self.cache.lookup_key,
                self.items.iter(i..item.end + 1),
                &[
                    m.sx,
                    m.sy,
                    m.tx - source.left().0,
                    m.ty - source.top().0,
                    source.size.width.0,
                    source.size.height.0,
                ],
            );
        }
        let (sw, sh) = size;
        // Own textures carry a transparent border like scratch slots, so the
        // filtered edges of a rotated group match whichever one it uses.
        let padded = (sw + 2 * GUTTER, sh + 2 * GUTTER);
        let g = GUTTER as f32;
        let own_uv = |target: (u32, u32)| {
            [
                g / target.0 as f32,
                g / target.1 as f32,
                (g + sw as f32) / target.0 as f32,
                (g + sh as f32) / target.1 as f32,
            ]
        };
        let mut mask_offset = [0., 0.];
        let placement = [
            dest.origin.x.0,
            dest.origin.y.0,
            dest.size.width.0,
            dest.size.height.0,
        ];
        let exact = (self.immediate == 0).then_some(padded);
        let cached = self
            .cache
            .layer_for_lookup(exact, placement, self.level != 0 || self.immediate != 0)
            .map(|layer| (layer.content.clone(), layer.mask.clone(), own_uv(layer.size)));
        let masked = item.op == 66;
        let wide = if masked { 2 * sw + 2 * GUTTER } else { sw };
        let stable =
            cached.is_none() && self.immediate == 0 && self.cache.lookup_layer_stable();
        let slot = match cached {
            Some(_) => None,
            None if self.immediate > 0 || stable => None,
            // Children that change every frame share a scratch page.
            None => self.cache.slot(self.renderer, self.level, wide, sh)?,
        };
        let damage_start = self.cache.gradient_damage().len();
        let (content, mask, uv) = if let Some(layer) = cached {
            layer
        } else if let Some((page, x, y)) = slot {
                self.cache.rasters += 1;
                let mut target = std::mem::take(&mut self.cache.pages[page].scene);
                let at = |x: u32| State {
                    matrix: m.post_translate(x as f32 - source.left().0, y as f32 - source.top().0),
                    clip: rect(x as f32, y as f32, sw as f32, sh as f32),
                    alpha: 1.,
                    rounded: None,
                };
                self.level += 1;
                let mut drawn = self.draw(&mut target, at(x), children);
                if masked && drawn.is_ok() {
                    drawn = self.draw(&mut target, at(x + sw + 2 * GUTTER), i + 1..item.split);
                }
                self.level -= 1;
                self.cache.pages[page].scene = target;
                drawn?;
                let width = PAGE as f32;
                let height = self.cache.pages[page].height as f32;
                let uv = [
                    x as f32 / width,
                    y as f32 / height,
                    (x + sw) as f32 / width,
                    (y + sh) as f32 / height,
                ];
                if masked {
                    mask_offset = [(sw + 2 * GUTTER) as f32 / width, 0.];
                }
                let texture = self.cache.pages[page]
                    .texture
                    .clone()
                    .context("missing scratch texture")?;
                (texture.clone(), masked.then_some(texture), uv)
        } else {
            let owned_key = (self.immediate == 0).then(|| self.cache.lookup_key.clone());
            let area = source.dilate(Px(g));
            let reads_below = self.items.iter(i + 1..item.end)
                .any(|child| matches!(child.op, 69 | 72));
            let target = if stable || reads_below || item.op == 11 {
                padded
            } else {
                self.cache.target_size(padded)
            };
            let content = self.raster(children, area, target, m)?;
            let mask = if masked {
                Some(self.raster(i + 1..item.split, area, target, m)?)
            } else {
                None
            };
            if let Some(key) = owned_key {
                self.cache.store_layer(
                    key,
                    target,
                    target != padded,
                    content.clone(),
                    mask.clone(),
                    self.cache.gradient_damage().len() > damage_start,
                );
            } else {
                self.cache
                    .store_transient_layer(target, content.clone(), mask.clone());
            }
            (content, mask, own_uv(target))
        };
        self.cache.project_gradient_damage(damage_start, placement);
        self.composite(scene, state, i, source, dest, projection, content, mask, uv, mask_offset)
    }

    #[allow(clippy::too_many_arguments)]
    fn composite(
        &mut self,
        scene: &mut Scene,
        state: State,
        i: usize,
        source: Rect,
        dest: Rect,
        projection: Transform,
        content: GpuTexture,
        mask: Option<GpuTexture>,
        uv: [f32; 4],
        mask_offset: [f32; 2],
    ) -> Result<()> {
        let item = &self.items.at(i);
        let (l, t, r, b) = (
            source.left().0,
            source.top().0,
            source.right().0,
            source.bottom().0,
        );
        gpu::layer(
            self.renderer,
            scene,
            state,
            gpu::Layer {
                content: &content,
                mask: mask.as_ref(),
                corners: [
                    apply(projection, l, t),
                    apply(projection, r, t),
                    apply(projection, r, b),
                    apply(projection, l, b),
                ],
                bounds: dest,
                uv,
                mask_offset,
                opacity: state.alpha,
                rounded: (item.op == 7).then(|| state.shape(item)),
                style: if item.op == 72 {
                    gpu::Style::Blend(word(item.p, 0))
                } else {
                    gpu::Style::Normal
                },
            },
        )
    }

    /// The index of the only path in a shadow, and its transform.
    fn only_path(&self, i: usize, mut m: Transform) -> Option<(usize, Transform)> {
        let (mut index, mut end) = (i + 1, self.items.at(i).end);
        while let Some(item) = (index < end).then(|| self.items.at(index))
            && item.op == 11
            && item.end + 1 == end
        {
            m = m.pre_concat(transform(item.p));
            (index, end) = (index + 1, item.end);
        }
        (index + 1 == end && self.items.at(index).path.is_some()).then_some((index, m))
    }

    fn shadow(&mut self, scene: &mut Scene, state: State, i: usize) -> Result<()> {
        let item = &self.items.at(i);
        let [dx, dy, blur] = floats(item.p, 0);
        let color = word(item.p, 12);
        let m = state.matrix;
        let scale = m.sx;
        if color & 255 == 0 || scale <= 0. {
            return Ok(());
        }
        let drawn = shadow_scale(scale);
        let stretch = scale / drawn;
        let sigma = shadow_sigma(blur * drawn);
        let reach = (3. * sigma).ceil() + GUTTER as f32;
        let local = Transform::from_scale(drawn, drawn);
        let items = self.items;
        let alone = self.only_path(i, local);
        let whole = sigma < UNREDUCED_SIGMA;
        let reduced_pixels = if whole { 0. } else { (sigma / 2.).ceil() };
        let outline = alone.map(|(index, m)| {
            let path = items.at(index);
            self.cache.outline(&path, m, sigma, || slice::Outline {
                bounds: measure(items, index..index + 1, m),
                slices: slice::slices(&path, m, reach + reduced_pixels, whole),
            })
        });
        let bounds = match &outline {
            Some(outline) => outline.bounds,
            None => measure(items, i + 1..item.end, local),
        };
        let offset = point(Px(m.tx + dx * scale), Px(m.ty + dy * scale));
        let visible = (state.clip - offset).map(|v| Px(v.0 / stretch));
        let mut source = cover(bounds);
        let too_large = |area: Rect| {
            area.size.width.0 * area.size.height.0 > MAX_SHADOW_PIXELS
                || area.size.width.0.max(area.size.height.0) > MAX_SHADOW_SIDE
        };
        let sliced = outline
            .as_ref()
            .and_then(|outline| outline.slices.as_ref().zip(alone))
            .filter(|(slices, _)| !too_large(slices.shrink(bounds)));
        if sliced.is_none() && too_large(source) {
            source = cover(source.intersect(&visible.dilate(Px(reach))));
        }
        let shape = source.dilate(Px(reach));
        if source.is_empty() || !shape.intersects(&visible) {
            return Ok(());
        }
        let panel = if sliced.is_none() {
            panel(self.items, i + 1..item.end)
        } else {
            None
        };
        let panel_record = panel.as_ref().map(|(quad, curve)| {
            [Record {
                curve: *curve,
                ..Record::leaf(3, quad)
            }]
        });
        let mut raster = shape;
        let mut repeated = [0.; 4];
        match (&sliced, &panel_record) {
            (Some((slices, _)), _) => {
                raster = slices.shrink(bounds).dilate(Px(reach));
                repeated = slices.repeated(raster);
                cache::write_slices_key(&mut self.cache.lookup_key, &slices.key, sigma, raster);
            }
            (None, Some(quad)) => {
                cache::write_shadow_key(&mut self.cache.lookup_key, quad.iter().copied(), drawn, sigma, source);
            }
            (None, None) => {
                cache::write_shadow_key(
                    &mut self.cache.lookup_key,
                    self.items.iter(i + 1..item.end),
                    drawn,
                    sigma,
                    source,
                );
            }
        }
        let dest = shape.map(|v| Px(v.0 * stretch)) + offset;
        let (l, t, r, b) = (dest.left().0, dest.top().0, dest.right().0, dest.bottom().0);
        let placement = [l, t, r - l, b - t];
        let damage_start = self.cache.gradient_damage().len();
        let texture = match self
            .cache
            .layer_for_lookup(None, placement, self.level != 0 || self.immediate != 0)
        {
            Some(layer) => layer.content.clone(),
            None => {
                let key = self.cache.lookup_key.clone();
                let commands: Rc<[u8]>;
                let path;
                let (items, range, matrix) = match (sliced, &panel_record) {
                    (Some((slices, (index, _))), _) => {
                        commands = Rc::from(slices.path.as_slice());
                        path = [Record {
                            path: Some(&commands),
                            ..Record::leaf(6, self.items.at(index).p)
                        }];
                        (Records::Slice(&path), 0..1, slices.matrix)
                    }
                    (None, Some(quad)) => (Records::Slice(quad), 0..1, local),
                    (None, None) => (self.items, i + 1..item.end, local),
                };
                let sharp = Painter {
                    renderer: &mut *self.renderer,
                    cache: &mut *self.cache,
                    items,
                    immediate: self.immediate,
                    level: self.level,
                }
                .raster(range, raster, extent(raster), matrix)?;
                let texture = self.renderer.blur(&sharp, sigma)?;
                self.cache.blurs += 1;
                if !std::ptr::eq(&*texture, &*sharp) {
                    self.cache.give(extent(raster), sharp);
                }
                let size = (texture.width() as u32, texture.height() as u32);
                let has_gradient = self.cache.gradient_damage().len() > damage_start;
                self.cache
                    .store_layer(key, size, false, texture.clone(), None, has_gradient);
                texture
            }
        };
        self.cache.project_gradient_damage(damage_start, placement);
        gpu::layer(
            self.renderer,
            scene,
            state,
            gpu::Layer {
                content: &texture,
                mask: None,
                corners: [[l, t], [r, t], [r, b], [l, b]],
                bounds: dest,
                uv: [
                    0.,
                    0.,
                    shape.size.width.0 / raster.size.width.0,
                    shape.size.height.0 / raster.size.height.0,
                ],
                mask_offset: [0., 0.],
                opacity: state.alpha,
                rounded: None,
                style: gpu::Style::Shadow(color, repeated),
            },
        )
    }

    /// Renders this frame's scratch pages, one pass each, before the frame
    /// that samples them.
    pub(super) fn flush(&mut self) -> Result<()> {
        self.cache.pages.sort_by_key(|page| std::cmp::Reverse(page.level));
        for page in &mut self.cache.pages {
            if page.written {
                let texture = page.texture.as_ref().context("missing scratch target")?;
                page.scene.finish();
                self.renderer.encode_offscreen(&page.scene, texture)?;
            }
        }
        Ok(())
    }

    pub(super) fn group(&mut self, scene: &mut Scene, mut state: State, i: usize) -> Result<()> {
        let item = &self.items.at(i);
        let children = i + 1..item.end;
        if children.is_empty() {
            return Ok(());
        }
        let single = &self.items.at(i + 1);
        let simple = children.len() == 1
            && match single.op {
                3 => word(single.p, 60) & 255 == 0,
                4 | 5 | 64 | 65 | 69 => true,
                _ => false,
            };
        match item.op {
            7 => {
                let clip = state.shape(item);
                state = state.with_content_mask(clip.bounds);
                if clip.is_rounded() {
                    if simple && state.shape(single).fits_inside_corners_of(&clip) {
                        state.rounded = Some(clip);
                    } else {
                        return self.isolate(scene, state, i);
                    }
                }
            }
            9 => {
                let opacity = scalar(item.p, 0).clamp(0., 1.);
                state.alpha *= opacity;
                let bordered_fill = single.op == 3
                    && word(single.p, 32) & 255 != 0
                    && scalar(single.p, 36) > 0.
                    && word(single.p, 40) & 255 != 0;
                if opacity > 0. && opacity < 1. && (!simple || bordered_fill) {
                    return self.isolate(scene, state, i);
                }
            }
            11 => {
                let m = state.matrix.pre_concat(transform(item.p));
                ensure!(m.is_finite(), "invalid matrix");
                if m.invert().is_none() {
                    return Ok(());
                }
                state.matrix = m;
                let nonuniform = (m.sx - m.sy).abs() > 1e-5 * m.sx.abs().max(m.sy.abs());
                if (m.kx != 0. || m.ky != 0. || m.sx <= 0. || m.sy <= 0. || nonuniform)
                    && !(children.len() == 1 && single.op == 6)
                {
                    return self.isolate(scene, state, i);
                }
            }
            66 | 74 => return self.isolate(scene, state, i),
            70 => {
                self.shadow(scene, state, i)?;
                if word(item.p, 16) != 0 {
                    return Ok(());
                }
            }
            72 => {
                state.alpha *= scalar(item.p, 4).clamp(0., 1.);
                if state.alpha > 0. {
                    return self.isolate(scene, state, i);
                }
            }
            _ => bail!("unexpected group"),
        }
        self.draw(scene, state, children)
    }
}
