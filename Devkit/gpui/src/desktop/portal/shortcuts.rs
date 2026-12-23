use std::collections::HashMap;
use zbus::{
    message::Message,
    zvariant::{Array, ObjectPath, OwnedValue, Value},
};

pub const INTERFACE: &str = "org.freedesktop.portal.GlobalShortcuts";
const BODY_LIMIT: usize = 64 << 10;
const COUNT_LIMIT: usize = 64;
const TRIGGER: &str = "trigger_description";

#[derive(Debug, PartialEq)]
pub struct Shortcut {
    pub id: String,
    pub trigger: Option<String>,
}

#[derive(Debug, Default, PartialEq)]
pub struct Answer {
    pub session: Option<String>,
    pub shortcuts: Option<Vec<Shortcut>>,
}

#[derive(Debug, PartialEq)]
pub enum Signal {
    Activated(String, String),
    Deactivated(String, String),
    Changed(String, Vec<Shortcut>),
}

fn text(value: &Value<'_>) -> Option<String> {
    match value {
        Value::Str(text) => Some(text.to_string()),
        Value::ObjectPath(path) => Some(path.to_string()),
        _ => None,
    }
}

fn shortcut(id: &str, trigger: Option<&Value<'_>>) -> Shortcut {
    Shortcut { id: id.to_owned(), trigger: trigger.and_then(|value| value.downcast_ref::<&str>().ok()).map(str::to_owned) }
}

fn list(values: &Array<'_>) -> Option<Vec<Shortcut>> {
    if values.len() > COUNT_LIMIT {
        return None;
    }
    values
        .iter()
        .map(|value| {
            let Value::Structure(fields) = value else { return None };
            let [Value::Str(id), Value::Dict(details)] = fields.fields() else { return None };
            let trigger = details.iter().find(|(name, _)| matches!(name, Value::Str(name) if name.as_str() == TRIGGER));
            Some(shortcut(id, trigger.map(|(_, value)| value)))
        })
        .collect()
}

pub fn answer(results: &HashMap<String, OwnedValue>) -> Option<Answer> {
    let session = results.get("session_handle").and_then(|value| text(value));
    let shortcuts = results.get("shortcuts").and_then(|value| match &**value {
        Value::Array(values) => list(values),
        _ => None,
    });
    (session.is_some() || shortcuts.is_some()).then_some(Answer { session, shortcuts })
}

pub fn signal(member: &str, message: &Message) -> Option<Signal> {
    let body = message.body();
    if body.data().len() > BODY_LIMIT {
        return None;
    }
    if member == "ShortcutsChanged" {
        let (session, shortcuts): (ObjectPath, Vec<(&str, HashMap<&str, Value>)>) = body.deserialize().ok()?;
        if shortcuts.len() > COUNT_LIMIT {
            return None;
        }
        let shortcuts = shortcuts.iter().map(|(id, details)| shortcut(id, details.get(TRIGGER))).collect();
        return Some(Signal::Changed(session.to_string(), shortcuts));
    }
    let (session, id, _, _): (ObjectPath, String, u64, HashMap<&str, Value>) = body.deserialize().ok()?;
    match member {
        "Activated" => Some(Signal::Activated(session.to_string(), id)),
        "Deactivated" => Some(Signal::Deactivated(session.to_string(), id)),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use zbus::zvariant::DynamicType;

    const SESSION: &str = "/org/freedesktop/portal/desktop/session/1_42/tg";

    type Listed<'a> = Vec<(&'a str, HashMap<&'a str, Value<'a>>)>;

    fn message<B: serde::Serialize + DynamicType>(member: &str, body: &B) -> Message {
        Message::signal("/org/freedesktop/portal/desktop", INTERFACE, member).unwrap().build(body).unwrap()
    }

    fn session() -> ObjectPath<'static> {
        ObjectPath::try_from(SESSION).unwrap()
    }

    fn talk<'a>(details: impl IntoIterator<Item = (&'a str, Value<'a>)>) -> Listed<'a> {
        vec![("talk", HashMap::from_iter(details))]
    }

    fn results<const N: usize>(values: [(&str, Value<'_>); N]) -> HashMap<String, OwnedValue> {
        message("Response", &HashMap::from(values)).body().deserialize().unwrap()
    }

    fn bound(id: &str, trigger: Option<&str>) -> Shortcut {
        Shortcut { id: id.into(), trigger: trigger.map(str::to_owned) }
    }

    fn listed(value: Value<'_>) -> Option<Vec<Shortcut>> {
        answer(&results([("session_handle", Value::from(SESSION)), ("shortcuts", value)])).unwrap().shortcuts
    }

    #[test]
    fn a_new_session_is_named_as_text_or_as_a_path() {
        let expected = Some(Answer { session: Some(SESSION.into()), shortcuts: None });
        assert_eq!(answer(&results([("session_handle", Value::from(SESSION))])), expected);
        assert_eq!(answer(&results([("session_handle", Value::from(session()))])), expected);
        assert_eq!(answer(&results([("session_handle", Value::from(1u32))])), None);
        assert_eq!(answer(&results([("uris", Value::from(vec!["file:///a"]))])), None);
        assert_eq!(answer(&HashMap::new()), None);
    }

    #[test]
    fn bound_shortcuts_keep_their_triggers() {
        let mut shortcuts = talk([("description", Value::from("Talk")), ("trigger_description", Value::from("Ctrl+Space"))]);
        shortcuts.push(("mute", HashMap::from([("trigger_description", Value::from(1u32))])));
        shortcuts.push(("deafen", HashMap::new()));
        let expected = vec![bound("talk", Some("Ctrl+Space")), bound("mute", None), bound("deafen", None)];
        assert_eq!(answer(&results([("shortcuts", Value::from(shortcuts))])), Some(Answer { session: None, shortcuts: Some(expected) }));
    }

    #[test]
    fn an_empty_list_differs_from_a_missing_or_broken_one() {
        assert_eq!(listed(Value::from(Listed::new())), Some(Vec::new()));
        assert_eq!(listed(Value::from("talk")), None);
        assert_eq!(listed(Value::from(vec!["talk"])), None);
        assert_eq!(listed(Value::from(vec![("talk", 1u32)])), None);
        assert_eq!(listed(Value::from(vec![(1u32, HashMap::from([("trigger_description", Value::from("F1"))]))])), None);
        let many = |count| Value::from((0..count).map(|_| ("talk", HashMap::new())).collect::<Listed>());
        assert_eq!(listed(many(COUNT_LIMIT)).map(|list| list.len()), Some(COUNT_LIMIT));
        assert_eq!(listed(many(COUNT_LIMIT + 1)), None);
    }

    #[test]
    fn presses_and_releases_name_their_session_and_shortcut() {
        let body = (session(), "talk", 7u64, HashMap::from([("activation_token", Value::from("token"))]));
        assert_eq!(signal("Activated", &message("Activated", &body)), Some(Signal::Activated(SESSION.into(), "talk".into())));
        assert_eq!(signal("Deactivated", &message("Deactivated", &body)), Some(Signal::Deactivated(SESSION.into(), "talk".into())));
        assert_eq!(signal("Paused", &message("Paused", &body)), None);
    }

    #[test]
    fn a_changed_trigger_is_reported_with_its_list() {
        let changed = |shortcuts: Listed<'_>| signal("ShortcutsChanged", &message("ShortcutsChanged", &(session(), shortcuts)));
        let expected = Signal::Changed(SESSION.into(), vec![bound("talk", Some("F9"))]);
        assert_eq!(changed(talk([("trigger_description", Value::from("F9"))])), Some(expected));
        assert_eq!(changed(Vec::new()), Some(Signal::Changed(SESSION.into(), Vec::new())));
        assert_eq!(changed((0..=COUNT_LIMIT).map(|_| ("talk", HashMap::new())).collect()), None);
    }

    #[test]
    fn malformed_signals_are_dropped() {
        let details = HashMap::<&str, Value>::new();
        for member in ["Activated", "Deactivated", "ShortcutsChanged"] {
            assert_eq!(signal(member, &message(member, &SESSION)), None);
            assert_eq!(signal(member, &message(member, &(SESSION, "talk", 7u64, &details))), None);
            assert_eq!(signal(member, &message(member, &(session(), "talk", 7u32, &details))), None);
        }
        let long = "a".repeat(BODY_LIMIT);
        assert_eq!(signal("Activated", &message("Activated", &(session(), long.as_str(), 7u64, &details))), None);
        let changed = (session(), talk([("trigger_description", Value::from(long.as_str()))]));
        assert_eq!(signal("ShortcutsChanged", &message("ShortcutsChanged", &changed)), None);
    }
}
