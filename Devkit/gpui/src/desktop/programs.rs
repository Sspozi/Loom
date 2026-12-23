use safer_ffi::prelude::*;
use std::{env, path::Path, sync::OnceLock};
use x11rb::{
    connection::Connection,
    errors::ReplyError,
    protocol::xproto::{Atom, AtomEnum, ClientMessageEvent, ConnectionExt as _, EventMask, Window},
    rust_connection::RustConnection,
};

const FROM_THE_USER: u32 = 2;
const LIST_LIMIT: u32 = 4096;

struct Programs {
    connection: RustConnection,
    root: Window,
    active: Atom,
    stacking: Atom,
    process: Atom,
}

static PROGRAMS: OnceLock<Option<Programs>> = OnceLock::new();

impl Programs {
    fn connect() -> Option<Self> {
        let (connection, index) = RustConnection::connect(None).ok()?;
        let root = connection.setup().roots.get(index)?.root;
        let atom = |name: &[u8]| Some(connection.intern_atom(false, name).ok()?.reply().ok()?.atom);
        let (active, stacking, process) = (atom(b"_NET_ACTIVE_WINDOW")?, atom(b"_NET_CLIENT_LIST_STACKING")?, atom(b"_NET_WM_PID")?);
        Some(Self { connection, root, active, stacking, process })
    }

    fn values(&self, window: Window, property: Atom, kind: AtomEnum) -> Result<Vec<u32>, ReplyError> {
        let reply = self.connection.get_property(false, window, property, kind, 0, LIST_LIMIT)?.reply()?;
        Ok(reply.value32().map(Iterator::collect).unwrap_or_default())
    }

    fn process(&self, window: Window) -> Option<i32> {
        let process = *self.values(window, self.process, AtomEnum::CARDINAL).ok()?.first()?;
        process.try_into().ok().filter(|process| *process > 0)
    }

    fn frontmost(&self) -> Option<i32> {
        let window = *self.values(self.root, self.active, AtomEnum::WINDOW).ok()?.first()?;
        self.process(window)
    }

    fn window(&self, process: i32) -> Option<Window> {
        let windows = self.values(self.root, self.stacking, AtomEnum::WINDOW).ok()?;
        windows.into_iter().rev().find(|window| self.process(*window) == Some(process))
    }

    fn activate(&self, window: Window) -> Result<(), ReplyError> {
        let request = ClientMessageEvent::new(32, window, self.active, [FROM_THE_USER, x11rb::CURRENT_TIME, 0, 0, 0]);
        let mask = EventMask::SUBSTRUCTURE_NOTIFY | EventMask::SUBSTRUCTURE_REDIRECT;
        self.connection.send_event(false, self.root, mask, request)?.check()
    }
}

fn programs() -> Option<&'static Programs> {
    PROGRAMS.get()?.as_ref()
}

#[ffi_export]
pub fn loom_programs_connect() -> bool {
    let elsewhere = env::var_os("WAYLAND_DISPLAY").is_some_and(|display| !display.is_empty()) || Path::new("/.flatpak-info").exists();
    PROGRAMS.get_or_init(|| if elsewhere { None } else { Programs::connect() }).is_some()
}

#[ffi_export]
pub fn loom_programs_frontmost() -> i32 {
    programs().and_then(Programs::frontmost).unwrap_or_default()
}

#[ffi_export]
pub fn loom_programs_window(process: i32) -> u32 {
    programs().and_then(|programs| programs.window(process)).unwrap_or_default()
}

#[ffi_export]
pub fn loom_programs_activate(window: u32) {
    if let Some(programs) = programs() {
        _ = programs.activate(window);
    }
}

#[cfg(test)]
mod tests {
    use super::{FROM_THE_USER, Programs};
    use std::env;
    use x11rb::{
        connection::Connection,
        protocol::{
            Event,
            xproto::{AtomEnum, ChangeWindowAttributesAux, ConnectionExt as _, CreateWindowAux, EventMask, PropMode, WindowClass},
        },
        wrapper::ConnectionExt as _,
    };

    #[test]
    #[ignore = "requires a private X11 server and GPUI_TEST_ISOLATED_DISPLAY=$DISPLAY"]
    fn windows_belong_to_their_processes() {
        assert_eq!(env::var("GPUI_TEST_ISOLATED_DISPLAY").unwrap(), env::var("DISPLAY").unwrap());
        let (manager, programs) = (Programs::connect().unwrap(), Programs::connect().unwrap());
        let window = |process: Option<u32>| {
            let id = manager.connection.generate_id().unwrap();
            let class = WindowClass::INPUT_OUTPUT;
            manager.connection.create_window(0, id, manager.root, 0, 0, 10, 10, 0, class, 0, &CreateWindowAux::new()).unwrap().check().unwrap();
            if let Some(process) = process {
                manager.connection.change_property32(PropMode::REPLACE, id, manager.process, AtomEnum::CARDINAL, &[process]).unwrap().check().unwrap();
            }
            id
        };
        let set = |property, windows: &[u32]| {
            manager.connection.change_property32(PropMode::REPLACE, manager.root, property, AtomEnum::WINDOW, windows).unwrap().check().unwrap();
        };
        let (lower, unnamed, upper, broken) = (window(Some(70)), window(None), window(Some(70)), window(Some(u32::MAX)));
        assert_eq!((programs.frontmost(), programs.window(70)), (None, None));

        set(manager.stacking, &[lower, unnamed, upper, broken]);
        assert_eq!((programs.window(70), programs.window(71), programs.window(-1)), (Some(upper), None, None));
        for (active, process) in [(upper, Some(70)), (unnamed, None), (broken, None), (0, None)] {
            set(manager.active, &[active]);
            assert_eq!(programs.frontmost(), process);
        }

        let events = ChangeWindowAttributesAux::new().event_mask(EventMask::SUBSTRUCTURE_NOTIFY);
        manager.connection.change_window_attributes(manager.root, &events).unwrap().check().unwrap();
        programs.activate(lower).unwrap();
        let Event::ClientMessage(request) = manager.connection.wait_for_event().unwrap() else { panic!("no request") };
        assert_eq!((request.window, request.type_, request.data.as_data32()[0]), (lower, manager.active, FROM_THE_USER));
    }
}
