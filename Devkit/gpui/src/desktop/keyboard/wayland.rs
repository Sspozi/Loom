use super::Changes;
use std::{fs::File, os::unix::fs::FileExt, thread};
use wayland_client::{
    Connection, Dispatch, Proxy, QueueHandle, WEnum,
    protocol::{
        wl_keyboard::{self, KeymapFormat, WlKeyboard},
        wl_registry::{self, WlRegistry},
        wl_seat::{self, Capability, WlSeat},
    },
};

const SIZE_LIMIT: u32 = 4 << 20;
const GROUP_LIMIT: usize = 32;

struct State {
    seat: Option<(u32, WlSeat)>,
    keyboard: Option<WlKeyboard>,
    changes: Changes,
}

fn names(keymap: &str) -> Vec<String> {
    let mut names = Vec::new();
    for line in keymap.lines() {
        let Some((group, name)) = line.trim().strip_prefix("name[").and_then(|line| line.split_once("]=")) else { continue };
        let index = group.trim_start_matches(|c: char| !c.is_ascii_digit()).parse().unwrap_or(0);
        if (1..=GROUP_LIMIT).contains(&index) {
            names.resize(names.len().max(index), String::new());
            names[index - 1] = name.trim().trim_end_matches(';').trim_matches('"').into();
        }
    }
    names
}

fn read(file: &File, size: u32) -> Option<String> {
    let mut bytes = vec![0; size.min(SIZE_LIMIT) as usize];
    file.read_exact_at(&mut bytes, 0).ok()?;
    Some(String::from_utf8_lossy(&bytes).into_owned())
}

impl State {
    fn release(&mut self) {
        if let Some(keyboard) = self.keyboard.take().filter(|keyboard| keyboard.version() >= wl_keyboard::REQ_RELEASE_SINCE) {
            keyboard.release();
        }
    }
}

impl Dispatch<WlRegistry, ()> for State {
    fn event(state: &mut Self, registry: &WlRegistry, event: wl_registry::Event, _: &(), _: &Connection, queue: &QueueHandle<Self>) {
        match event {
            wl_registry::Event::Global { name, interface, version } if interface == WlSeat::interface().name && state.seat.is_none() => {
                state.seat = Some((name, registry.bind(name, version.min(7), queue, ())));
            }
            wl_registry::Event::GlobalRemove { name } if state.seat.as_ref().is_some_and(|(seat, _)| *seat == name) => {
                state.release();
                state.seat = None;
            }
            _ => {}
        }
    }
}

impl Dispatch<WlSeat, ()> for State {
    fn event(state: &mut Self, seat: &WlSeat, event: wl_seat::Event, _: &(), _: &Connection, queue: &QueueHandle<Self>) {
        let wl_seat::Event::Capabilities { capabilities: WEnum::Value(capabilities) } = event else { return };
        if !capabilities.contains(Capability::Keyboard) {
            state.release();
        } else if state.keyboard.is_none() {
            state.keyboard = Some(seat.get_keyboard(queue, ()));
        }
    }
}

impl Dispatch<WlKeyboard, ()> for State {
    fn event(state: &mut Self, _: &WlKeyboard, event: wl_keyboard::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        if let wl_keyboard::Event::Keymap { format: WEnum::Value(KeymapFormat::XkbV1), fd, size } = event
            && let Some(keymap) = read(&fd.into(), size)
        {
            state.changes.publish(names(&keymap));
        }
    }
}

pub fn connect(changes: Changes) -> Option<()> {
    let connection = Connection::connect_to_env().ok()?;
    let mut queue = connection.new_event_queue();
    connection.display().get_registry(&queue.handle(), ());
    let mut state = State { seat: None, keyboard: None, changes };
    for _ in 0..3 {
        queue.roundtrip(&mut state).ok()?;
    }
    thread::Builder::new()
        .name("loom-keyboard".into())
        .spawn(move || while queue.blocking_dispatch(&mut state).is_ok() {})
        .ok()?;
    Some(())
}

#[cfg(test)]
mod tests {
    use super::names;

    #[test]
    fn only_the_names_of_groups_are_read() {
        let keymap = "xkb_types {\n\t\tlevel_name[1]= \"Any\";\n};\nxkb_symbols \"(unnamed)\" {\n\tname[Group1]=\"English (US)\";\n\tname[Group3]=\"Russian (phonetic, Windows)\";\n";
        assert_eq!(names(keymap), ["English (US)", "", "Russian (phonetic, Windows)"]);
        assert_eq!(names("name[2]=\"German\";"), ["", "German"]);
        assert!(names("name[Group0]=\"a\";\nname[Group99]=\"b\";\nname[Group]=\"c\";").is_empty());
    }
}
