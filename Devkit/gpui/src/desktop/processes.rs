use safer_ffi::prelude::*;
use std::{cell::RefCell, path::Path};
use winsafe::{DwmAttr, EnumWindows, HPROCESS, HVERSIONINFO, HWND, co};

const STILL_ACTIVE: u32 = 259;
const FRAME: &str = "ApplicationFrameWindow";

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
pub struct LoomProcessWindow {
    handle: u64,
    process: u32,
    enabled: bool,
    visible: bool,
    cloaked: bool,
    tool: bool,
    top_level: bool,
    minimized: bool,
    last_active: bool,
}

thread_local! {
    static WINDOWS: RefCell<Vec<LoomProcessWindow>> = const { RefCell::new(Vec::new()) };
}

fn handle(window: &HWND) -> u64 {
    window.ptr() as u64
}

fn describe(window: &HWND) -> LoomProcessWindow {
    let last = window.GetAncestor(co::GA::ROOTOWNER).and_then(|owner| owner.GetLastActivePopup());
    LoomProcessWindow {
        handle: handle(window),
        process: window.GetWindowThreadProcessId().1,
        enabled: window.IsWindowEnabled(),
        visible: window.IsWindowVisible(),
        cloaked: matches!(window.DwmGetWindowAttribute(co::DWMWA::CLOAKED), Ok(DwmAttr::Cloaked(state)) if state.raw() != 0),
        tool: window.style_ex().has(co::WS_EX::TOOLWINDOW),
        top_level: window.GetAncestor(co::GA::ROOT).is_some_and(|root| root == *window),
        minimized: window.IsIconic(),
        last_active: last.is_some_and(|last| last == *window),
    }
}

fn find(handle: u64) -> Option<HWND> {
    let mut found = None;
    let _ = EnumWindows(|window| {
        if self::handle(&window) == handle {
            found = Some(window);
        }
        found.is_none()
    });
    found
}

fn start(process: &HPROCESS) -> Option<i64> {
    if process.GetExitCodeProcess().ok()? != STILL_ACTIVE {
        return None;
    }
    let created = process.GetProcessTimes().ok()?.0;
    Some(i64::from(created.dwHighDateTime) << 32 | i64::from(created.dwLowDateTime))
}

fn description(path: &str) -> Option<String> {
    let info = HVERSIONINFO::GetFileVersionInfo(path).ok()?;
    let language = *info.langs_and_cps().ok()?.first()?;
    let text = info.str_val(language, "FileDescription").ok()?;
    Some(text.trim_end_matches('\0').trim().to_owned()).filter(|text| !text.is_empty())
}

fn name(process: &HPROCESS) -> Option<String> {
    let path = process.QueryFullProcessImageName(co::PROCESS_NAME::WIN32).ok()?;
    description(&path).or_else(|| Some(Path::new(&path).file_stem()?.to_string_lossy().into_owned()))
}

fn open(process: u32) -> Option<impl std::ops::Deref<Target = HPROCESS>> {
    HPROCESS::OpenProcess(co::PROCESS::QUERY_LIMITED_INFORMATION, false, process).ok()
}

fn tell(text: Option<String>, found: extern "C" fn(char_p::Raw)) {
    if let Some(text) = text.and_then(|text| char_p::Box::try_from(text).ok()) {
        found(text.as_ref().into());
    }
}

#[ffi_export]
pub fn loom_process_start(process: u32) -> i64 {
    open(process).and_then(|process| start(&process)).unwrap_or(-1)
}

#[ffi_export]
pub fn loom_process_name(process: u32, found: extern "C" fn(char_p::Raw)) {
    tell(open(process).and_then(|process| name(&process)), found);
}

#[ffi_export]
pub fn loom_process_windows(process: u32) -> u32 {
    let mut windows = Vec::new();
    let _ = EnumWindows(|window| {
        if window.GetWindowThreadProcessId().1 == process {
            windows.push(describe(&window));
        }
        true
    });
    let count = windows.len() as u32;
    WINDOWS.set(windows);
    count
}

#[ffi_export]
pub fn loom_process_window(index: u32) -> LoomProcessWindow {
    WINDOWS.with_borrow(|windows| windows.get(index as usize).copied().unwrap_or_default())
}

#[ffi_export]
pub fn loom_process_foreground() -> LoomProcessWindow {
    HWND::GetForegroundWindow().map(|window| describe(&window)).unwrap_or_default()
}

#[ffi_export]
pub fn loom_process_frame_title(window: u64, found: extern "C" fn(char_p::Raw)) {
    let framed = find(window).filter(|window| window.GetClassName().is_ok_and(|class| class == FRAME));
    tell(framed.and_then(|window| window.GetWindowText().ok()).filter(|title| !title.is_empty()), found);
}

#[ffi_export]
pub fn loom_process_restore(window: u64) -> bool {
    find(window).is_some_and(|window| window.ShowWindowAsync(co::SW::RESTORE).is_ok())
}

#[ffi_export]
pub fn loom_process_focus(window: u64) -> bool {
    find(window).is_some_and(|window| window.SetForegroundWindow())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::process;

    #[test]
    fn only_a_running_process_has_a_start() {
        let own = loom_process_start(process::id());
        assert!(own > 0);
        assert_eq!(own, loom_process_start(process::id()));
        assert_eq!((loom_process_start(0), loom_process_start(u32::MAX)), (-1, -1));
    }

    #[test]
    fn a_program_is_named_by_its_description_or_its_file() {
        let own = open(process::id()).and_then(|process| name(&process)).unwrap();
        assert_eq!(own, std::env::current_exe().unwrap().file_stem().unwrap().to_string_lossy());
        let shell = std::env::var("ComSpec").unwrap();
        assert!(description(&shell).is_some_and(|name| !name.contains('\0') && !name.eq_ignore_ascii_case("cmd")));
        assert_eq!(description("C:\\loom-missing.exe"), None);
    }

    #[test]
    fn a_missing_window_is_neither_restored_nor_focused() {
        assert!(!loom_process_restore(0) && !loom_process_focus(0));
        assert!(!loom_process_restore(u64::MAX) && !loom_process_focus(u64::MAX));
        assert_eq!(loom_process_window(u32::MAX).handle, 0);
    }

    #[test]
    fn listed_windows_belong_to_the_process_and_can_be_found() {
        let mut owner = 0;
        EnumWindows(|window| {
            owner = window.GetWindowThreadProcessId().1;
            owner == 0
        })
        .ok();
        for index in 0..loom_process_windows(owner) {
            let window = loom_process_window(index);
            assert!(window.process == owner && window.top_level && window.handle != 0);
        }
    }
}
