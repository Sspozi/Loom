use ashpd::WindowIdentifier;
use gpui::{AnyWindowHandle, AsyncApp};
use raw_window_handle::{HasDisplayHandle, HasWindowHandle};
use std::sync::{Mutex, PoisonError};

static PARENT: Mutex<Option<WindowIdentifier>> = Mutex::new(None);

pub async fn name(window: AnyWindowHandle, cx: &mut AsyncApp) {
    let handles = window.update(cx, |_, window, _| {
        let surface = HasWindowHandle::window_handle(window).ok()?.as_raw();
        Some((surface, window.display_handle().ok().map(|display| display.as_raw())))
    });
    let Ok(Some((surface, display))) = handles else { return };
    let identifier = WindowIdentifier::from_raw_handle(&surface, display.as_ref()).await;
    *PARENT.lock().unwrap_or_else(PoisonError::into_inner) = identifier;
}

pub fn or_window(given: &str) -> String {
    if !given.is_empty() {
        return given.into();
    }
    PARENT.lock().unwrap_or_else(PoisonError::into_inner).as_ref().map(ToString::to_string).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_dialog_without_a_window_belongs_to_the_app_window() {
        assert_eq!(or_window(""), "");
        *PARENT.lock().unwrap() = Some(WindowIdentifier::from_xid(0x2a));
        assert_eq!(or_window(""), "x11:2a");
        assert_eq!(or_window("wayland:sheet"), "wayland:sheet");
    }
}
