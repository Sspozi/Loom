use super::parent;
use safer_ffi::prelude::*;
use std::{
    collections::HashMap,
    sync::{Mutex, MutexGuard, PoisonError},
    thread,
    time::Duration,
};
use zbus::{
    blocking::{Connection, MessageIterator, connection::Builder, fdo::DBusProxy},
    message::{Message, Type},
    zvariant::OwnedValue,
};

const BUS: &str = "org.freedesktop.DBus";
const PROPERTIES: &str = "org.freedesktop.DBus.Properties";
const SERVICE: &str = "org.gnome.NautilusPreviewer";
const INTERFACE: &str = "org.gnome.NautilusPreviewer2";
const PATH: &str = "/org/gnome/NautilusPreviewer";
const INVALID: &str = "org.freedesktop.DBus.Error.InvalidArgs";
const PATIENCE: Duration = Duration::from_secs(10);

static PREVIEWER: Mutex<Option<Connection>> = Mutex::new(None);

fn lock() -> MutexGuard<'static, Option<Connection>> {
    PREVIEWER.lock().unwrap_or_else(PoisonError::into_inner)
}

fn visibility(message: &Message) -> Option<bool> {
    let header = message.header();
    if message.message_type() != Type::Signal {
        return None;
    }
    match header.member()?.as_str() {
        "PropertiesChanged" if header.path()?.as_str() == PATH => {
            let (interface, changed, _): (String, HashMap<String, OwnedValue>, Vec<String>) = message.body().deserialize().ok()?;
            changed.get("Visible").filter(|_| interface == INTERFACE).and_then(|visible| visible.downcast_ref().ok())
        }
        "NameOwnerChanged" if header.sender()?.as_str() == BUS => {
            let (name, old, _): (String, String, String) = message.body().deserialize().ok()?;
            (name == SERVICE && !old.is_empty()).then_some(false)
        }
        _ => None,
    }
}

fn connect(connection: Connection, changed: extern "C" fn(bool)) -> zbus::Result<()> {
    let messages = MessageIterator::from(&connection);
    let bus = DBusProxy::new(&connection)?;
    let rules = [
        format!("type='signal',sender='{SERVICE}',path='{PATH}',interface='{PROPERTIES}',member='PropertiesChanged',arg0='{INTERFACE}'"),
        format!("type='signal',sender='{BUS}',interface='{BUS}',member='NameOwnerChanged',arg0='{SERVICE}'"),
    ];
    for rule in &rules {
        bus.add_match_rule(rule.as_str().try_into()?)?;
    }
    *lock() = Some(connection);
    thread::Builder::new().name("loom-previewer".into()).spawn(move || {
        for message in messages {
            let Ok(message) = message else { break };
            if let Some(visible) = visibility(&message) {
                changed(visible);
            }
        }
        lock().take();
        changed(false);
    })?;
    Ok(())
}

fn show(connection: &Connection, uri: &str) -> bool {
    let parent = parent::or_window("");
    let recent = connection.call_method(Some(SERVICE), PATH, Some(INTERFACE), "ShowFile", &(uri, &parent, false, ""));
    match recent {
        Err(zbus::Error::MethodError(name, ..)) if name.as_str() == INVALID => {
            connection.call_method(Some(SERVICE), PATH, Some(INTERFACE), "ShowFile", &(uri, &parent, false)).is_ok()
        }
        reply => reply.is_ok(),
    }
}

#[ffi_export]
pub fn loom_previewer_connect(changed: extern "C" fn(bool)) -> bool {
    lock().is_none()
        && Builder::session().and_then(|builder| builder.method_timeout(PATIENCE).build()).and_then(|connection| connect(connection, changed)).is_ok()
}

#[ffi_export]
pub fn loom_previewer_show(uri: char_p::Ref<'_>) -> bool {
    let connection = lock().clone();
    connection.is_some_and(|connection| show(&connection, uri.to_str()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use zbus::zvariant::Value;

    fn changed(path: &'static str, interface: &str, values: &[(&str, Value<'_>)]) -> Message {
        let values: HashMap<_, _> = values.iter().map(|(name, value)| (*name, value)).collect();
        Message::signal(path, PROPERTIES, "PropertiesChanged").unwrap().sender(":1.4").unwrap().build(&(interface, values, Vec::<&str>::new())).unwrap()
    }

    fn owner(sender: &'static str, name: &str, old: &str) -> Message {
        Message::signal("/org/freedesktop/DBus", BUS, "NameOwnerChanged").unwrap().sender(sender).unwrap().build(&(name, old, "")).unwrap()
    }

    #[test]
    fn the_window_of_the_previewer_is_followed() {
        for visible in [true, false] {
            assert_eq!(visibility(&changed(PATH, INTERFACE, &[("Visible", visible.into())])), Some(visible));
        }
        assert_eq!(visibility(&changed(PATH, INTERFACE, &[("ParentHandle", "x11:0".into())])), None);
        assert_eq!(visibility(&changed(PATH, INTERFACE, &[("Visible", "yes".into())])), None);
        assert_eq!(visibility(&changed(PATH, "org.example.Other", &[("Visible", true.into())])), None);
        assert_eq!(visibility(&changed("/org/example", INTERFACE, &[("Visible", true.into())])), None);
    }

    #[test]
    fn a_previewer_that_ends_has_no_window() {
        assert_eq!(visibility(&owner(BUS, SERVICE, ":1.4")), Some(false));
        assert_eq!(visibility(&owner(BUS, SERVICE, "")), None);
        assert_eq!(visibility(&owner(BUS, "org.example.Other", ":1.4")), None);
        assert_eq!(visibility(&owner(":1.9", SERVICE, ":1.4")), None);
    }
}
