use super::Changes;
use std::thread;
use x11rb::{
    errors::ReplyError,
    protocol::{
        Event,
        xkb::{ConnectionExt as _, EventType, ID, MapPart, NameDetail, SelectEventsAux},
        xproto::ConnectionExt as _,
    },
    connection::Connection as _,
    rust_connection::RustConnection,
};

fn names(connection: &RustConnection) -> Result<Vec<String>, ReplyError> {
    let groups = connection.xkb_get_names(ID::USE_CORE_KBD.into(), NameDetail::GROUP_NAMES)?.reply()?.value_list.groups;
    let name = |atom| Ok(String::from_utf8_lossy(&connection.get_atom_name(atom)?.reply()?.name).into_owned());
    groups.unwrap_or_default().into_iter().map(name).collect()
}

fn follow(connection: &RustConnection) -> Result<(), ReplyError> {
    let events = EventType::NEW_KEYBOARD_NOTIFY | EventType::NAMES_NOTIFY;
    let nothing = MapPart::from(0u16);
    connection.xkb_select_events(ID::USE_CORE_KBD.into(), EventType::from(0u16), events, nothing, nothing, &SelectEventsAux::new())?.check()
}

pub fn connect(changes: Changes) -> Option<()> {
    let (connection, _) = RustConnection::connect(None).ok()?;
    connection.xkb_use_extension(1, 0).ok()?.reply().ok().filter(|reply| reply.supported)?;
    follow(&connection).ok()?;
    changes.publish(names(&connection).ok()?);
    let listen = move || {
        while let Ok(event) = connection.wait_for_event() {
            if let (Event::XkbNewKeyboardNotify(_) | Event::XkbNamesNotify(_), Ok(names)) = (event, names(&connection)) {
                changes.publish(names);
            }
        }
    };
    thread::Builder::new().name("loom-keyboard".into()).spawn(listen).ok()?;
    Some(())
}
