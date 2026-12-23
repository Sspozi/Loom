use super::parent;
use location::LoomLocation;
use safer_ffi::prelude::*;
use settings::LoomPortalAppearance;
use shortcuts::{Shortcut, Signal};
use std::{
    collections::HashMap,
    num::NonZeroU32,
    sync::{Mutex, MutexGuard, PoisonError},
    thread,
};
use zbus::{
    blocking::{Connection, MessageIterator, connection::Builder, fdo::DBusProxy},
    message::{Flags, Message, Type},
    zvariant::{DynamicType, Fd, ObjectPath, OwnedObjectPath, OwnedValue, Value},
};

mod location;
mod settings;
mod shortcuts;

const BUS: &str = "org.freedesktop.DBus";
const SERVICE: &str = "org.freedesktop.portal.Desktop";
const PATH: &str = "/org/freedesktop/portal/desktop";
const CHOOSER: &str = "org.freedesktop.portal.FileChooser";
const OPEN: &str = "org.freedesktop.portal.OpenURI";
const INHIBIT: &str = "org.freedesktop.portal.Inhibit";
const CAMERA: &str = "org.freedesktop.portal.Camera";
const MEMORY: &str = "org.freedesktop.portal.MemoryMonitor";
const IDLE: u32 = 8;
const MANAGER: &str = "org.freedesktop.FileManager1";
const REQUEST: &str = "org.freedesktop.portal.Request";
const SESSION: &str = "org.freedesktop.portal.Session";
const BODY_LIMIT: usize = 4 << 20;
const HANDLE_LIMIT: usize = 4 << 10;
const URI_LIMIT: usize = 32 << 10;
const COUNT_LIMIT: usize = 4096;

type Event = extern "C" fn(u32, u32, u32, char_p::Raw);
type Located = extern "C" fn(char_p::Raw, LoomLocation);
type Appeared = extern "C" fn(u32, bool, LoomPortalAppearance);
type Filter = (String, Vec<(u32, String)>);

#[derive(Clone, Copy)]
enum Reply {
    Handle(u32),
    Appearance(u32, Appeared),
}

impl Reply {
    fn finish(self, event: Event, message: Option<&Message>) {
        match self {
            Self::Handle(id) => {
                let handle = message
                    .map(Message::body)
                    .filter(|body| body.data().len() <= HANDLE_LIMIT)
                    .and_then(|body| body.deserialize::<OwnedObjectPath>().ok());
                emit(event, 1, id, handle.is_some() as u32, handle.as_ref().map_or("", |path| path.as_str()));
            }
            Self::Appearance(id, appeared) => {
                let appearance = message.and_then(settings::read);
                appeared(id, appearance.is_some(), appearance.unwrap_or_default());
            }
        }
    }
}

struct Portal {
    connection: Connection,
    event: Event,
    owner: String,
    pending: HashMap<NonZeroU32, Reply>,
    options: HashMap<String, Value<'static>>,
    filters: Vec<Filter>,
}

static PORTAL: Mutex<Option<Portal>> = Mutex::new(None);

fn lock() -> MutexGuard<'static, Option<Portal>> {
    PORTAL.lock().unwrap_or_else(PoisonError::into_inner)
}

fn portal<T>(f: impl FnOnce(&mut Portal) -> T) -> Option<T> {
    lock().as_mut().map(f)
}

fn emit(event: Event, kind: u32, id: u32, code: u32, text: &str) {
    if let Ok(text) = char_p::Box::try_from(text.to_owned()) {
        event(kind, id, code, text.as_ref().into());
    }
}

fn accepts(uri: &str) -> bool {
    uri.len() <= URI_LIMIT
        && uri.get(..7).is_some_and(|scheme| scheme.eq_ignore_ascii_case("file://"))
        && !uri.chars().any(char::is_control)
}

fn outcome(code: u32, mut results: HashMap<String, OwnedValue>) -> (u32, Vec<String>) {
    if code != 0 {
        return (code, Vec::new());
    }
    results
        .remove("uris")
        .and_then(|value| Vec::<String>::try_from(value).ok())
        .filter(|uris| !uris.is_empty() && uris.len() <= COUNT_LIMIT && uris.iter().all(|uri| accepts(uri)))
        .map_or((u32::MAX, Vec::new()), |uris| (0, uris))
}

fn is_genuine(kind: Type, sender: &str, owner: &str) -> bool {
    !sender.is_empty() && (sender == owner || kind == Type::Error && sender == BUS)
}

fn list(event: Event, shortcuts: &[Shortcut]) {
    for shortcut in shortcuts {
        emit(event, 8, 0, 0, &shortcut.id);
        if let Some(trigger) = &shortcut.trigger {
            emit(event, 9, 0, 0, trigger);
        }
    }
}

fn receive(event: Event, located: Located, message: &Message) {
    let header = message.header();
    let sender = header.sender().map(|name| name.as_str()).unwrap_or_default();
    let path = header.path().map(|path| path.as_str()).filter(|path| path.len() <= HANDLE_LIMIT).unwrap_or_default();
    let genuine = portal(|p| is_genuine(message.message_type(), sender, &p.owner)) == Some(true);
    match message.message_type() {
        kind @ (Type::MethodReturn | Type::Error) if genuine => {
            if let Some(reply) = header.reply_serial().and_then(|serial| portal(|p| p.pending.remove(&serial)).flatten()) {
                reply.finish(event, (kind == Type::MethodReturn).then_some(message));
            }
        }
        Type::Signal => match (header.interface().map(|name| name.as_str()), header.member().map(|name| name.as_str())) {
            (Some(REQUEST), Some("Response")) if genuine => {
                let body = message.body();
                let parsed = (body.data().len() <= BODY_LIMIT)
                    .then(|| body.deserialize::<(u32, HashMap<String, OwnedValue>)>().ok())
                    .flatten();
                if let Some((0, results)) = &parsed
                    && let Some(answer) = shortcuts::answer(results)
                {
                    list(event, answer.shortcuts.as_deref().unwrap_or_default());
                    emit(event, 10, 0, answer.shortcuts.is_some() as u32, answer.session.as_deref().unwrap_or_default());
                }
                emit(event, 5, 0, parsed.as_ref().map_or(u32::MAX, |(code, _)| *code), path);
                let (code, uris) = parsed.map_or((u32::MAX, Vec::new()), |(code, results)| outcome(code, results));
                for uri in &uris {
                    emit(event, 2, 0, 0, uri);
                }
                emit(event, 3, 0, code, path);
            }
            (Some(SESSION), Some("Closed")) if genuine => emit(event, 6, 0, 0, path),
            (Some(location::INTERFACE), Some("LocationUpdated")) if genuine && path == PATH => {
                if let Some((session, place)) = location::update(message)
                    && let Ok(session) = char_p::Box::try_from(session)
                {
                    located(session.as_ref().into(), place);
                }
            }
            (Some(shortcuts::INTERFACE), Some(member)) if genuine && path == PATH => match shortcuts::signal(member, message) {
                Some(Signal::Activated(session, id)) => {
                    emit(event, 8, 0, 0, &id);
                    emit(event, 11, 0, 1, &session);
                }
                Some(Signal::Deactivated(session, id)) => {
                    emit(event, 8, 0, 0, &id);
                    emit(event, 11, 0, 0, &session);
                }
                Some(Signal::Changed(session, shortcuts)) => {
                    list(event, &shortcuts);
                    emit(event, 12, 0, 0, &session);
                }
                None => {}
            },
            (Some(settings::INTERFACE), Some("SettingChanged")) if genuine && path == PATH => {
                if settings::changed(message) {
                    emit(event, 7, 0, 0, "");
                }
            }
            (Some(MEMORY), Some("LowMemoryWarning")) if genuine && path == PATH => {
                if let Ok(level) = message.body().deserialize::<u8>() {
                    emit(event, 13, 0, level.into(), "");
                }
            }
            (Some(BUS), Some("NameOwnerChanged")) if sender == BUS => {
                let Ok((name, old, new)) = message.body().deserialize::<(String, String, String)>() else {
                    return;
                };
                if name == SERVICE {
                    let started = !new.is_empty();
                    portal(|p| p.owner = new);
                    if !old.is_empty() {
                        emit(event, 4, 0, 0, "");
                    }
                    if started {
                        emit(event, 7, 0, 0, "");
                    }
                }
            }
            _ => {}
        },
        _ => {}
    }
}

fn connect(connection: Connection, event: Event, located: Located) -> zbus::Result<()> {
    let messages = MessageIterator::from(&connection);
    let bus = DBusProxy::new(&connection)?;
    let rules = [
        format!("type='signal',sender='{SERVICE}',interface='{REQUEST}',member='Response'"),
        format!("type='signal',sender='{SERVICE}',interface='{SESSION}',member='Closed'"),
        format!("type='signal',sender='{SERVICE}',path='{PATH}',interface='{}',member='LocationUpdated'", location::INTERFACE),
        format!(
            "type='signal',sender='{SERVICE}',path='{PATH}',interface='{}',member='SettingChanged',arg0='{}'",
            settings::INTERFACE,
            settings::NAMESPACE
        ),
        format!("type='signal',sender='{SERVICE}',path='{PATH}',interface='{}'", shortcuts::INTERFACE),
        format!("type='signal',sender='{SERVICE}',path='{PATH}',interface='{MEMORY}',member='LowMemoryWarning'"),
        format!("type='signal',sender='{BUS}',interface='{BUS}',member='NameOwnerChanged',arg0='{SERVICE}'"),
    ];
    for rule in &rules {
        bus.add_match_rule(rule.as_str().try_into()?)?;
    }
    let owner = bus.get_name_owner(SERVICE.try_into()?).map(|name| name.to_string()).unwrap_or_default();
    let name = connection.unique_name().map(|name| name.to_string()).unwrap_or_default();
    *lock() = Some(Portal { connection, event, owner, pending: HashMap::new(), options: HashMap::new(), filters: Vec::new() });
    emit(event, 0, 0, 0, &name);
    thread::Builder::new().name("loom-portal".into()).spawn(move || {
        for message in messages {
            match message {
                Ok(message) => receive(event, located, &message),
                Err(_) => break,
            }
        }
        lock().take();
        emit(event, 4, 1, 0, "");
    })?;
    Ok(())
}

#[ffi_export]
pub fn loom_portal_connect(event: extern "C" fn(u32, u32, u32, char_p::Raw), located: extern "C" fn(char_p::Raw, LoomLocation)) -> bool {
    lock().is_none()
        && Builder::session()
            .and_then(|builder| builder.method_timeout(std::time::Duration::from_secs(3)).build())
            .and_then(|connection| connect(connection, event, located))
            .is_ok()
}

fn open(member: &str, target: impl serde::Serialize + zbus::zvariant::Type) -> bool {
    let Some(connection) = portal(|p| p.connection.clone()) else { return false };
    let options = HashMap::<&str, Value>::new();
    connection
        .call_method(Some(SERVICE), PATH, Some(OPEN), member, &(parent::or_window(""), target, options))
        .is_ok_and(|reply| reply.body().deserialize::<OwnedObjectPath>().is_ok())
}

#[ffi_export]
pub fn loom_portal_open_uri(uri: char_p::Ref<'_>) -> bool {
    open("OpenURI", uri.to_str())
}

#[ffi_export]
pub fn loom_portal_open_file(path: char_p::Ref<'_>, reveal: bool) -> bool {
    let Ok(file) = std::fs::File::open(path.to_str()) else { return false };
    open(if reveal { "OpenDirectory" } else { "OpenFile" }, Fd::from(&file))
}

#[ffi_export]
pub fn loom_portal_show_items(uris: char_p::Ref<'_>) -> bool {
    let Some(connection) = portal(|p| p.connection.clone()) else { return false };
    let items: Vec<_> = uris.to_str().lines().collect();
    connection
        .call_method(Some(MANAGER), "/org/freedesktop/FileManager1", Some(MANAGER), "ShowItems", &(items, ""))
        .is_ok()
}

#[ffi_export]
pub fn loom_portal_text(name: char_p::Ref<'_>, text: char_p::Ref<'_>) {
    portal(|p| p.options.insert(name.to_string(), Value::from(text.to_string())));
}

#[ffi_export]
pub fn loom_portal_flag(name: char_p::Ref<'_>, on: bool) {
    portal(|p| p.options.insert(name.to_string(), Value::from(on)));
}

#[ffi_export]
pub fn loom_portal_path(name: char_p::Ref<'_>, path: char_p::Ref<'_>) {
    portal(|p| p.options.insert(name.to_string(), Value::from(path.to_bytes_with_null().to_vec())));
}

#[ffi_export]
pub fn loom_portal_filter(name: char_p::Ref<'_>) {
    portal(|p| p.filters.push((name.to_string(), Vec::new())));
}

#[ffi_export]
pub fn loom_portal_rule(kind: u32, pattern: char_p::Ref<'_>) {
    portal(|p| {
        if let Some((_, rules)) = p.filters.last_mut() {
            rules.push((kind, pattern.to_string()));
        }
    });
}

fn call(id: u32, interface: &str, member: &str, body: &(impl serde::Serialize + DynamicType)) {
    request(Reply::Handle(id), interface, member, body);
}

fn request(reply: Reply, interface: &str, member: &str, body: &(impl serde::Serialize + DynamicType)) {
    let failed = portal(|p| {
        let message = Message::method_call(PATH, member)
            .and_then(|call| call.destination(SERVICE))
            .and_then(|call| call.interface(interface))
            .and_then(|call| call.build(body));
        let Ok(message) = message else { return Some(p.event) };
        let serial = message.primary_header().serial_num();
        p.pending.insert(serial, reply);
        if p.connection.send(&message).is_ok() {
            return None;
        }
        p.pending.remove(&serial).map(|_| p.event)
    });
    if let Some(Some(event)) = failed {
        reply.finish(event, None);
    }
}

#[ffi_export]
pub fn loom_portal_appearance(id: u32, appeared: extern "C" fn(u32, bool, LoomPortalAppearance)) {
    request(Reply::Appearance(id, appeared), settings::INTERFACE, "ReadAll", &([settings::NAMESPACE].as_slice(),));
}

#[ffi_export]
pub fn loom_portal_send(id: u32, member: char_p::Ref<'_>, parent: char_p::Ref<'_>, title: char_p::Ref<'_>) {
    let Some((mut options, filters)) = portal(|p| (std::mem::take(&mut p.options), std::mem::take(&mut p.filters))) else { return };
    if !filters.is_empty() {
        options.insert("filters".into(), Value::from(filters));
    }
    call(id, CHOOSER, member.to_str(), &(parent::or_window(parent.to_str()), title.to_str(), options));
}

#[ffi_export]
pub fn loom_portal_create_session(id: u32, token: char_p::Ref<'_>, accuracy: u32) {
    let options = HashMap::from([("session_handle_token", Value::from(token.to_str())), ("accuracy", Value::from(accuracy))]);
    call(id, location::INTERFACE, "CreateSession", &(options,));
}

#[ffi_export]
pub fn loom_portal_start_session(id: u32, session: char_p::Ref<'_>, token: char_p::Ref<'_>) {
    let session = ObjectPath::try_from(session.to_str()).unwrap_or_default();
    let options = HashMap::from([("handle_token", Value::from(token.to_str()))]);
    call(id, location::INTERFACE, "Start", &(session, parent::or_window(""), options));
}

#[ffi_export]
pub fn loom_portal_inhibit(id: u32, token: char_p::Ref<'_>, reason: char_p::Ref<'_>) {
    let options = HashMap::from([("handle_token", Value::from(token.to_str())), ("reason", Value::from(reason.to_str()))]);
    call(id, INHIBIT, "Inhibit", &(parent::or_window(""), IDLE, options));
}

#[ffi_export]
pub fn loom_portal_access_camera(id: u32, token: char_p::Ref<'_>) {
    let options = HashMap::from([("handle_token", Value::from(token.to_str()))]);
    call(id, CAMERA, "AccessCamera", &(options,));
}

#[ffi_export]
pub fn loom_portal_create_shortcuts(id: u32, token: char_p::Ref<'_>, session: char_p::Ref<'_>) {
    let options = HashMap::from([("handle_token", Value::from(token.to_str())), ("session_handle_token", Value::from(session.to_str()))]);
    call(id, shortcuts::INTERFACE, "CreateSession", &(options,));
}

#[ffi_export]
pub fn loom_portal_bind_shortcut(
    id: u32,
    session: char_p::Ref<'_>,
    shortcut: char_p::Ref<'_>,
    description: char_p::Ref<'_>,
    trigger: char_p::Ref<'_>,
    parent: char_p::Ref<'_>,
    token: char_p::Ref<'_>,
) {
    let session = ObjectPath::try_from(session.to_str()).unwrap_or_default();
    let mut details = HashMap::from([("description", Value::from(description.to_str()))]);
    if !trigger.to_str().is_empty() {
        details.insert("preferred_trigger", Value::from(trigger.to_str()));
    }
    let options = HashMap::from([("handle_token", Value::from(token.to_str()))]);
    call(id, shortcuts::INTERFACE, "BindShortcuts", &(session, [(shortcut.to_str(), details)].as_slice(), parent::or_window(parent.to_str()), options));
}

fn close(handle: &str, interface: &str) {
    portal(|p| {
        let message = Message::method_call(handle, "Close")
            .and_then(|call| call.destination(SERVICE))
            .and_then(|call| call.interface(interface))
            .and_then(|call| call.with_flags(Flags::NoReplyExpected))
            .and_then(|call| call.with_flags(Flags::NoAutoStart))
            .and_then(|call| call.build(&()));
        message.and_then(|message| p.connection.send(&message))
    });
}

#[ffi_export]
pub fn loom_portal_close(handle: char_p::Ref<'_>) {
    close(handle.to_str(), REQUEST);
}

#[ffi_export]
pub fn loom_portal_close_session(session: char_p::Ref<'_>) {
    close(session.to_str(), SESSION);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn results(uris: &[&str]) -> HashMap<String, OwnedValue> {
        let uris: Vec<String> = uris.iter().map(|uri| uri.to_string()).collect();
        HashMap::from([("uris".into(), OwnedValue::try_from(Value::from(uris)).unwrap())])
    }

    #[test]
    fn chosen_files_keep_their_order() {
        assert_eq!(outcome(0, results(&["file:///b", "FILE:///a%20b"])), (0, vec!["file:///b".into(), "FILE:///a%20b".into()]));
    }

    #[test]
    fn dismissal_ignores_the_results() {
        assert_eq!(outcome(1, results(&["file:///a"])), (1, Vec::new()));
        assert_eq!(outcome(2, HashMap::new()), (2, Vec::new()));
    }

    #[test]
    fn invalid_results_fail() {
        let rejected = (u32::MAX, Vec::new());
        assert_eq!(outcome(0, HashMap::new()), rejected);
        assert_eq!(outcome(0, results(&[])), rejected);
        assert_eq!(outcome(0, results(&["file:///a", "https://example.com"])), rejected);
        assert_eq!(outcome(0, results(&["file:///a\n"])), rejected);
        assert_eq!(outcome(0, results(&["é"])), rejected);
        assert_eq!(outcome(0, results(&[&format!("file:///{}", "a".repeat(URI_LIMIT))])), rejected);
        assert_eq!(outcome(0, results(&vec!["file:///a"; COUNT_LIMIT + 1])), rejected);
        let text = HashMap::from([("uris".into(), OwnedValue::try_from(Value::from("file:///a")).unwrap())]);
        assert_eq!(outcome(0, text), rejected);
    }

    #[test]
    fn only_the_service_and_bus_errors_are_genuine() {
        for kind in [Type::MethodReturn, Type::Error, Type::Signal] {
            assert!(is_genuine(kind, ":1.7", ":1.7"));
            assert!(!is_genuine(kind, ":1.8", ":1.7"));
            assert!(!is_genuine(kind, "", ""));
            assert_eq!(is_genuine(kind, BUS, ":1.7"), kind == Type::Error);
        }
    }

    #[test]
    fn filters_have_the_portal_signature() {
        let filters: Vec<Filter> = vec![("*.txt".into(), vec![(0, "*.txt".into())])];
        assert_eq!(Value::from(filters).value_signature().to_string(), "a(sa(us))");
    }
}
