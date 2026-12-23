
#![allow(dead_code)]

use std::collections::BinaryHeap;

pub const PAGE: u32 = 2048;
pub const SHORT_PAGE_HEIGHT: u32 = 256;
pub const GUTTER: u32 = 2;
pub const PREPARED_IDLE_SWEEPS: u32 = 1;
pub const PREPARED_COPY_CAP: usize = 32;

pub fn padded(extent: u32) -> u32 {
    extent.saturating_add(2 * GUTTER)
}

const PAGE_HEIGHTS: usize = (PAGE / SHORT_PAGE_HEIGHT).ilog2() as usize + 1;

#[derive(Default)]
pub struct ScratchLevel {
    pub recent: [Option<usize>; 2],
    available: [Vec<usize>; PAGE_HEIGHTS],
    gaps: [BinaryHeap<(u32, usize)>; PAGE_HEIGHTS],
}

impl ScratchLevel {
    fn bucket(height: u32) -> usize {
        (height / SHORT_PAGE_HEIGHT).ilog2() as usize
    }

    pub fn add(&mut self, index: usize, height: u32) {
        self.recent = [Some(index), self.recent[0]];
        self.available[Self::bucket(height)].push(index);
    }

    pub fn take(&mut self, needed: u32) -> Option<usize> {
        self.available[Self::bucket(needed)..].iter_mut().find_map(Vec::pop)
    }

    pub fn remember(&mut self, index: usize, height: u32, shelf: &ScratchShelf) {
        let width = PAGE - shelf.x;
        let remaining = height - shelf.y;
        if width > 2 * GUTTER && remaining >= SHORT_PAGE_HEIGHT {
            self.gaps[Self::bucket(remaining)].push((width, index));
        }
    }

    fn gap_bucket(&self, w: u32, h: u32) -> Option<usize> {
        let width = padded(w);
        let needed = scratch_page_height(padded(h));
        (Self::bucket(needed)..PAGE_HEIGHTS).find(|&bucket| {
            self.gaps[bucket]
                .peek()
                .is_some_and(|&(free, _)| free >= width)
        })
    }

    pub fn has_gap(&self, w: u32, h: u32) -> bool {
        self.gap_bucket(w, h).is_some()
    }

    pub fn take_gap(&mut self, w: u32, h: u32) -> Option<usize> {
        let bucket = self.gap_bucket(w, h)?;
        self.gaps[bucket].pop().map(|(_, index)| index)
    }

    pub fn clear(&mut self) {
        self.recent = [None; 2];
        for pages in &mut self.available {
            pages.clear();
        }
        for gaps in &mut self.gaps {
            gaps.clear();
        }
    }
}

pub fn deferred_count<T>(entries: &[(Option<T>, u64)]) -> usize {
    entries.partition_point(|(texture, _)| texture.is_none())
}

pub fn return_target<T>(entries: &mut Vec<(Option<T>, u64)>, mut texture: Option<T>, frame: u64) {
    if texture.is_none() {
        let first = deferred_count(entries);
        if let Some((available, _)) = entries.get_mut(first) {
            texture = available.take();
        }
    }
    entries.push((texture, frame));
}

pub fn take_target<T>(entries: &mut Vec<(Option<T>, u64)>, defer: bool) -> Option<Option<T>> {
    let (mut texture, _) = entries.pop()?;
    if defer
        && texture.is_some()
        && let Some(last) = deferred_count(entries).checked_sub(1)
    {
        std::mem::swap(&mut entries[last].0, &mut texture);
    }
    Some(texture)
}

#[derive(Default)]
pub struct ScratchShelf {
    pub needed: u32,
    x: u32,
    y: u32,
    row_height: u32,
}

impl ScratchShelf {
    pub fn alloc(&mut self, height: u32, w: u32, h: u32) -> Option<(u32, u32)> {
        let (w, h) = (padded(w), padded(h));
        if w > PAGE || h > height {
            return None;
        }
        let wrap = self.x + w > PAGE;
        let y = if wrap { self.y + self.row_height } else { self.y };
        if y + h > height {
            return None;
        }
        if wrap {
            self.y = y;
            self.x = 0;
            self.row_height = 0;
        }
        let at = (self.x + GUTTER, self.y + GUTTER);
        self.x += w;
        self.row_height = self.row_height.max(h);
        self.needed = self.needed.max(self.y + self.row_height);
        Some(at)
    }
}

/// Page heights are the powers of two from the short page to the full one.
pub fn scratch_page_height(padded_height: u32) -> u32 {
    padded_height.clamp(SHORT_PAGE_HEIGHT, PAGE).next_power_of_two()
}

fn changing_step(extent: u32) -> u32 {
    (extent.next_power_of_two() / 16).max(8)
}

pub fn changing_target_side(extent: u32) -> u32 {
    extent.next_multiple_of(changing_step(extent))
}

pub fn changed_slightly(from: (u32, u32), to: (u32, u32)) -> bool {
    from.0.abs_diff(to.0) <= changing_step(to.0) && from.1.abs_diff(to.1) <= changing_step(to.1)
}

pub fn scratch_page_bytes(height: u32) -> usize {
    PAGE as usize * height as usize * 4
}

pub fn scratch_reuse_heights(needed: u32) -> impl Iterator<Item = u32> {
    std::iter::successors(Some(needed), |height| Some(height * 2)).take_while(|height| *height <= PAGE)
}

pub fn scratch_page_fits(allocated: u32, needed: u32) -> bool {
    allocated >= needed && allocated <= PAGE
}

pub fn oversized_scratch_bytes(allocated: u32, padded_height: u32) -> usize {
    let needed = scratch_page_height(padded_height);
    if allocated > needed {
        scratch_page_bytes(allocated) - scratch_page_bytes(needed)
    } else {
        0
    }
}

pub fn pixmap_bytes(width: u32, height: u32) -> usize {
    width as usize * height as usize * 4
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scratch_levels_reuse_each_target_once_and_prefer_a_close_fit() {
        let mut level = ScratchLevel::default();
        level.add(0, 512);
        level.add(3, 256);
        level.add(6, 1024);
        level.add(9, 512);
        assert_eq!(level.recent, [Some(9), Some(6)]);
        assert_eq!(level.take(2048), None);
        assert_eq!(level.take(256), Some(3));
        assert_eq!(level.take(512), Some(9));
        assert_eq!(level.take(256), Some(0));
        assert_eq!(level.take(512), Some(6));
        assert_eq!(level.take(256), None);
        level.add(10, 2048);
        level.clear();
        assert_eq!(level.recent, [None, None]);
        assert_eq!(level.take(256), None);
    }

    #[test]
    fn a_deferred_target_reserves_a_size_without_moving_the_expiry_dates() {
        let mut entries = Vec::new();
        return_target(&mut entries, Some(11), 1);
        return_target(&mut entries, None, 2);
        return_target(&mut entries, Some(12), 2);
        return_target(&mut entries, None, 3);
        assert_eq!(deferred_count(&entries), 2);
        assert_eq!(
            entries.iter().map(|x| x.1).collect::<Vec<_>>(),
            [1, 2, 2, 3]
        );
        assert_eq!(take_target(&mut entries, true), Some(None));
        assert_eq!(deferred_count(&entries), 1);
        entries.retain(|(_, frame)| *frame >= 2);
        assert_eq!(deferred_count(&entries), 0);
        let mut ids = [
            take_target(&mut entries, true),
            take_target(&mut entries, false),
        ];
        ids.sort();
        assert_eq!(ids, [Some(Some(11)), Some(Some(12))]);
        assert_eq!(take_target(&mut entries, true), None);
    }

    #[test]
    fn a_real_target_precedes_a_deferred_one_when_no_shelf_fits() {
        let mut entries = Vec::new();
        return_target(&mut entries, Some(11), 1);
        return_target(&mut entries, None, 1);
        assert_eq!(take_target(&mut entries, false), Some(Some(11)));
        assert_eq!(take_target(&mut entries, false), Some(None));
        assert_eq!(take_target(&mut entries, false), None);
    }

    #[test]
    fn older_shelves_leave_both_gutters_and_never_lose_a_gap_on_a_miss() {
        let mut level = ScratchLevel::default();
        let mut shelf = ScratchShelf::default();
        assert_eq!(shelf.alloc(256, 1200, 200), Some((2, 2)));
        level.remember(4, 256, &shelf);
        assert_eq!(level.take_gap(841, 1), None);
        assert_eq!(level.take_gap(840, 253), None);
        assert_eq!(level.take_gap(800, 200), Some(4));
        assert_eq!(level.take_gap(1, 1), None);
        assert_eq!(shelf.alloc(256, 800, 200), Some((1206, 2)));
        level.remember(4, 256, &shelf);
        assert_eq!(level.take_gap(36, 252), Some(4));
        assert_eq!(shelf.alloc(256, 36, 252), Some((2010, 2)));
        level.remember(4, 256, &shelf);
        assert_eq!(level.take_gap(1, 1), None);
    }

    #[test]
    fn older_shelves_count_only_the_height_left_below_the_last_wrap() {
        let mut level = ScratchLevel::default();
        let mut shelf = ScratchShelf::default();
        assert_eq!(shelf.alloc(1024, 1800, 300), Some((2, 2)));
        assert_eq!(shelf.alloc(1024, 600, 400), Some((2, 306)));
        level.remember(7, 1024, &shelf);
        assert_eq!(level.take_gap(800, 800), None);
        assert_eq!(level.take_gap(800, 508), Some(7));
        assert_eq!(shelf.alloc(1024, 800, 508), Some((606, 306)));
        level.remember(7, 1024, &shelf);
        level.clear();
        assert_eq!(level.take_gap(1, 1), None);
    }

    #[test]
    fn older_shelves_match_height_before_width_without_taking_a_nested_target() {
        let mut level = ScratchLevel::default();
        for (index, height, width) in [(0, 1024, 1100), (1, 256, 1400), (2, 256, 1200)] {
            let mut shelf = ScratchShelf::default();
            assert!(shelf.alloc(height, width, 200).is_some());
            level.add(index, height);
            level.remember(index, height, &shelf);
        }
        assert_eq!(level.take_gap(800, 200), Some(2));
        assert_eq!(level.take_gap(800, 200), Some(0));
        assert_eq!(level.take(1024), Some(0));
        assert_eq!(level.take_gap(600, 200), Some(1));
        assert_eq!(level.take_gap(1, 1), None);
    }

    #[test]
    fn failed_wrap_leaves_room_for_a_narrow_slot() {
        let mut page = ScratchShelf::default();
        assert_eq!(page.alloc(256, 1200, 200), Some((2, 2)));
        assert_eq!(page.alloc(256, 2000, 200), None);
        assert_eq!(page.alloc(256, 800, 200), Some((1206, 2)));
        assert_eq!(page.needed, 204);
        assert_eq!(page.alloc(256, 2000, 48), Some((2, 206)));
        assert_eq!(page.needed, 256);
        assert_eq!(page.alloc(256, 2000, 1), None);
    }

    #[test]
    fn short_slots_use_quarter_megabyte_pages() {
        assert_eq!(scratch_page_height(padded(32)), SHORT_PAGE_HEIGHT);
        assert_eq!(scratch_page_height(SHORT_PAGE_HEIGHT), SHORT_PAGE_HEIGHT);
        assert_eq!(scratch_page_bytes(SHORT_PAGE_HEIGHT), 2 * 1024 * 1024);
        assert_eq!(scratch_page_bytes(PAGE), 16 * 1024 * 1024);
    }

    #[test]
    fn changing_targets_round_up_by_an_eighth_at_most() {
        let mut last = 0;
        for extent in 1..=16384 {
            let side = changing_target_side(extent);
            assert!(side >= extent && side >= last && side <= 16384);
            assert!(side - extent < 8.max(extent / 8 + 1), "{extent} became {side}");
            assert_eq!(changing_target_side(side), side);
            last = side;
        }
        assert_eq!((962..=1024).map(changing_target_side).max(), Some(1024));
        assert_eq!((2433..=2560).map(changing_target_side).min(), Some(2560));
    }

    #[test]
    fn slight_changes_are_smaller_than_a_step_on_both_sides() {
        assert!(changed_slightly((962, 2490), (964, 2493)));
        assert!(changed_slightly((1010, 2724), (962, 2490)));
        assert!(!changed_slightly((1044, 2724), (962, 2490)));
        assert!(!changed_slightly((1044, 2724), (1044, 1200)));
        assert!(!changed_slightly((200, 200), (962, 2490)));
    }

    #[test]
    fn page_heights_are_powers_of_two() {
        let heights = [(257, 512), (padded(380), 512), (513, 1024), (padded(580), 1024), (1025, PAGE), (PAGE + 4, PAGE)];
        for (needed, height) in heights {
            assert_eq!(scratch_page_height(needed), height);
        }
        assert_eq!(scratch_page_bytes(512), 4 * 1024 * 1024);
        assert_eq!(scratch_page_bytes(1024), 8 * 1024 * 1024);
    }

    #[test]
    fn overflowing_short_pages_cost_two_megabytes_each() {
        let before = scratch_page_bytes(SHORT_PAGE_HEIGHT) + scratch_page_bytes(1024);
        let after = scratch_page_bytes(SHORT_PAGE_HEIGHT) * 2;
        assert_eq!(before, 10 * 1024 * 1024);
        assert_eq!(after, 4 * 1024 * 1024);
        assert_eq!(before - after, 6 * 1024 * 1024);
    }

    #[test]
    fn unused_prepared_images_are_not_kept_across_idle_sweeps() {
        assert_eq!(PREPARED_IDLE_SWEEPS, 1);
        assert_eq!(PREPARED_COPY_CAP, 32);
        let copies_before = PREPARED_COPY_CAP * pixmap_bytes(512, 512);
        let copies_after = pixmap_bytes(512, 512);
        assert_eq!(copies_before, 32 * 1024 * 1024);
        assert_eq!(copies_after, 1024 * 1024);
    }

    #[test]
    fn overflowing_medium_pages_cost_eight_megabytes_each() {
        let needed = scratch_page_height(padded(580));
        assert_eq!(needed, 1024);
        let before = scratch_page_bytes(1024) + scratch_page_bytes(PAGE);
        let after = scratch_page_bytes(1024) * 2;
        assert_eq!(before, 24 * 1024 * 1024);
        assert_eq!(after, 16 * 1024 * 1024);
        assert_eq!(before - after, 8 * 1024 * 1024);
        assert_eq!(oversized_scratch_bytes(PAGE, padded(580)), 8 * 1024 * 1024);
    }

    #[test]
    fn scratch_reuse_prefers_the_smallest_fitting_page() {
        let heights = |needed| scratch_reuse_heights(needed).collect::<Vec<_>>();
        assert_eq!(heights(SHORT_PAGE_HEIGHT), [SHORT_PAGE_HEIGHT, 512, 1024, PAGE]);
        assert_eq!(heights(1024), [1024, PAGE]);
        assert_eq!(heights(PAGE), [PAGE]);
        assert!(scratch_page_fits(1024, SHORT_PAGE_HEIGHT));
        assert!(!scratch_page_fits(SHORT_PAGE_HEIGHT, 1024));
    }

    #[test]
    fn four_overflowing_medium_pages_drop_thirty_two_megabytes() {
        let pages = 4;
        let before = scratch_page_bytes(1024) + pages * scratch_page_bytes(PAGE);
        let after = (pages + 1) * scratch_page_bytes(1024);
        assert_eq!(before, 72 * 1024 * 1024);
        assert_eq!(after, 40 * 1024 * 1024);
        assert_eq!(before - after, 32 * 1024 * 1024);
    }

    #[test]
    fn multi_shelf_short_slots_need_the_used_page_height() {
        let shelf = padded(200);
        assert_eq!(shelf, 204);
        assert_eq!(scratch_page_height(shelf), SHORT_PAGE_HEIGHT);
        let used = shelf * 2;
        assert_eq!(used, 408);
        assert_eq!(scratch_page_height(used), 512);
        assert!(scratch_page_fits(1024, used));
        assert!(!scratch_page_fits(SHORT_PAGE_HEIGHT, used));
    }

    #[test]
    fn short_slots_do_not_keep_a_sixteen_megabyte_page() {
        let before = scratch_page_bytes(PAGE);
        let after = scratch_page_bytes(SHORT_PAGE_HEIGHT);
        assert_eq!(before, 16 * 1024 * 1024);
        assert_eq!(after, 2 * 1024 * 1024);
        assert_eq!(oversized_scratch_bytes(PAGE, padded(200)), 14 * 1024 * 1024);
        assert_eq!(
            oversized_scratch_bytes(1024, padded(200)),
            6 * 1024 * 1024
        );
    }
}
