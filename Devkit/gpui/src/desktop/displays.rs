use display_info::DisplayInfo;
use gpui::App;
use safer_ffi::prelude::*;
use std::{cell::Cell, time::Duration};
use winsafe::{DEVMODE, EnumDisplayDevices, EnumDisplaySettings, GmidxEnum, HDC, HMONITOR, HWND, MONITORINFOEX, RECT, co, prelude::*};

const SETTLE: Duration = Duration::from_millis(100);

thread_local! {
    static CHANGED: Cell<Option<extern "C" fn()>> = const { Cell::new(None) };
    static BURST: Cell<u64> = const { Cell::new(0) };
}

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct LoomDisplay {
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,
    work_left: i32,
    work_top: i32,
    work_right: i32,
    work_bottom: i32,
    dpi: u32,
    refresh: u32,
    primary: bool,
    active: bool,
}

fn path(device: &str) -> String {
    EnumDisplayDevices(Some(device), Some(co::EDD::GET_DEVICE_INTERFACE_NAME))
        .map_while(Result::ok)
        .map(|monitor| monitor.DeviceID())
        .find(|path| !path.is_empty())
        .unwrap_or_else(|| device.to_owned())
}

fn refresh(device: &str) -> u32 {
    let mut mode = DEVMODE::default();
    match EnumDisplaySettings(Some(device), GmidxEnum::Enum(co::ENUM_SETTINGS::CURRENT), &mut mode) {
        Ok(true) => mode.dmDisplayFrequency,
        _ => 0,
    }
}

fn dpi(bounds: RECT) -> u32 {
    let center = (bounds.left.midpoint(bounds.right), bounds.top.midpoint(bounds.bottom));
    DisplayInfo::from_point(center.0, center.1).map_or(0, |info| (info.scale_factor * 96.).round() as u32)
}

fn describe(info: &MONITORINFOEX, active: bool) -> (String, LoomDisplay) {
    let device = info.szDevice();
    let (bounds, work) = (info.rcMonitor, info.rcWork);
    let display = LoomDisplay {
        left: bounds.left,
        top: bounds.top,
        right: bounds.right,
        bottom: bounds.bottom,
        work_left: work.left,
        work_top: work.top,
        work_right: work.right,
        work_bottom: work.bottom,
        dpi: dpi(bounds),
        refresh: refresh(&device),
        primary: info.dwFlags == co::MONITORINFOF::PRIMARY,
        active,
    };
    (path(&device), display)
}

fn displays() -> Vec<(String, LoomDisplay)> {
    let mut monitors: Vec<HMONITOR> = Vec::new();
    let listed = HDC::NULL.EnumDisplayMonitors(None, |monitor, _, _| {
        monitors.push(monitor);
        true
    });
    if listed.is_err() {
        return Vec::new();
    }
    let active = HWND::GetForegroundWindow().map(|window| window.MonitorFromWindow(co::MONITOR::DEFAULTTONEAREST));
    monitors
        .iter()
        .filter_map(|monitor| monitor.GetMonitorInfo().ok().map(|info| describe(&info, active.as_ref() == Some(monitor))))
        .collect()
}

pub fn watch(cx: &mut App) {
    cx.observe_displays(|_, cx| {
        let burst = BURST.get() + 1;
        BURST.set(burst);
        cx.spawn(async move |cx| {
            cx.background_executor().timer(SETTLE).await;
            if BURST.get() == burst
                && let Some(changed) = CHANGED.get()
            {
                changed();
            }
        })
        .detach();
    })
    .detach();
}

#[ffi_export]
pub fn loom_displays_observe(changed: extern "C" fn()) {
    CHANGED.set(Some(changed));
}

#[ffi_export]
pub fn loom_displays_list(display: extern "C" fn(char_p::Raw, LoomDisplay)) {
    for (path, value) in displays() {
        if let Ok(path) = char_p::Box::try_from(path) {
            display(path.as_ref().into(), value);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{sync::mpsc, thread};
    use winsafe::SetLastError;

    #[test]
    fn a_device_without_monitors_is_named_after_an_unrelated_error() {
        let (sender, receiver) = mpsc::channel();
        thread::spawn(move || {
            SetLastError(co::ERROR::ACCESS_DENIED);
            sender.send(path("no such display")).unwrap();
        });
        assert_eq!(receiver.recv_timeout(Duration::from_secs(5)).as_deref(), Ok("no such display"));
    }

    #[test]
    fn the_session_has_one_primary_display_with_usable_values() {
        let found = displays();
        println!("{found:#?}");
        assert_eq!(found.iter().filter(|(_, display)| display.primary).count(), 1);
        for (path, display) in &found {
            assert!(!path.is_empty());
            assert!(display.right > display.left && display.bottom > display.top);
            assert!(display.work_left >= display.left && display.work_right <= display.right);
            assert!(display.work_top >= display.top && display.work_bottom <= display.bottom);
            assert!(display.dpi >= 96);
        }
    }
}
