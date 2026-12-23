use super::window;
use gpui::CursorStyle;
use safer_ffi::prelude::*;
use std::cell::RefCell;

#[derive(Default)]
struct Pointer {
    page: u32,
    asked: Option<u32>,
    held: Option<u32>,
}

impl Pointer {
    fn show(&mut self, page: u32) -> u32 {
        if page != self.page {
            self.page = page;
            self.asked = None;
        }
        self.held.or(self.asked).unwrap_or(page)
    }
}

thread_local! {
    static POINTER: RefCell<Pointer> = RefCell::default();
}

pub fn show(page: u32) -> u32 {
    POINTER.with_borrow_mut(|p| p.show(page))
}

pub fn style(kind: u32) -> CursorStyle {
    match kind {
        1 => CursorStyle::PointingHand,
        2 => CursorStyle::IBeam,
        3 => CursorStyle::ResizeLeftRight,
        4 => CursorStyle::ResizeUpDown,
        5 | 6 | 9 if cfg!(target_os = "windows") => CursorStyle::PointingHand,
        5 => CursorStyle::OpenHand,
        6 => CursorStyle::ClosedHand,
        7 => CursorStyle::Crosshair,
        8 => CursorStyle::OperationNotAllowed,
        9 => CursorStyle::DragCopy,
        10 => CursorStyle::ContextualMenu,
        11 => CursorStyle::ResizeUpLeftDownRight,
        12 => CursorStyle::ResizeUpRightDownLeft,
        13 => CursorStyle::ResizeLeft,
        14 => CursorStyle::ResizeRight,
        15 => CursorStyle::ResizeUp,
        16 => CursorStyle::ResizeDown,
        17 => CursorStyle::IBeamCursorForVerticalLayout,
        18 => CursorStyle::DragLink,
        _ => CursorStyle::Arrow,
    }
}

fn change(f: impl FnOnce(&mut Pointer)) {
    POINTER.with_borrow_mut(f);
    window::loom_host_redraw();
}

#[ffi_export]
pub fn loom_cursor_ask(kind: u32) {
    change(|p| p.asked = Some(kind));
}

#[ffi_export]
pub fn loom_cursor_hold(kind: u32) {
    change(|p| p.held = Some(kind));
}

#[ffi_export]
pub fn loom_cursor_release() {
    change(|p| {
        p.held = None;
        p.asked = None;
    });
}

#[cfg(target_os = "windows")]
#[ffi_export]
pub fn loom_cursor_visible(visible: bool) {
    winsafe::ShowCursor(visible);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_asked_cursor_lasts_until_the_page_shows_another() {
        let mut pointer = Pointer::default();
        assert_eq!(pointer.show(1), 1);
        pointer.asked = Some(5);
        assert_eq!([pointer.show(1), pointer.show(1)], [5, 5]);
        assert_eq!([pointer.show(0), pointer.show(1)], [0, 1]);
    }

    #[test]
    fn a_held_cursor_stays_over_every_part_of_the_page() {
        let mut pointer = Pointer { held: Some(6), ..Pointer::default() };
        assert_eq!([pointer.show(0), pointer.show(1), pointer.show(2)], [6, 6, 6]);
        pointer.asked = Some(7);
        assert_eq!(pointer.show(2), 6);
        pointer.held = None;
        assert_eq!([pointer.show(2), pointer.show(3)], [7, 3]);
    }
}
