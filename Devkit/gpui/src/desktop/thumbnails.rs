use safer_ffi::prelude::*;
use std::{
    collections::HashMap,
    num::NonZeroU32,
    sync::{Mutex, MutexGuard, PoisonError},
    thread,
};
use zbus::{
    blocking::{Connection, MessageIterator, fdo::DBusProxy},
    message::{Flags, Message, Type},
};

const BUS: &str = "org.freedesktop.DBus";
const SERVICE: &str = "org.freedesktop.thumbnails.Thumbnailer1";
const PATH: &str = "/org/freedesktop/thumbnails/Thumbnailer1";
const COUNT_LIMIT: usize = 256;

type Finished = extern "C" fn(u32);

#[derive(Default)]
struct Jobs {
    asked: HashMap<NonZeroU32, u32>,
    running: HashMap<u32, u32>,
    early: Vec<u32>,
}

#[derive(Debug, PartialEq)]
enum Event {
    Accepted(NonZeroU32, u32),
    Refused(NonZeroU32),
    Finished(u32),
    Lost,
}

struct Thumbnails {
    connection: Connection,
    jobs: Jobs,
}

static THUMBNAILS: Mutex<Option<Thumbnails>> = Mutex::new(None);

fn lock() -> MutexGuard<'static, Option<Thumbnails>> {
    THUMBNAILS.lock().unwrap_or_else(PoisonError::into_inner)
}

impl Jobs {
    fn receive(&mut self, event: &Event) -> Vec<u32> {
        match event {
            Event::Accepted(serial, handle) => {
                let Some(id) = self.asked.remove(serial) else { return Vec::new() };
                let early = self.early.contains(handle);
                if !early {
                    self.running.insert(*handle, id);
                }
                if self.asked.is_empty() {
                    self.early.clear();
                }
                early.then_some(id).into_iter().collect()
            }
            Event::Refused(serial) => self.asked.remove(serial).into_iter().collect(),
            Event::Finished(handle) => {
                let id = self.running.remove(handle);
                if id.is_none() && !self.asked.is_empty() && self.early.len() < COUNT_LIMIT {
                    self.early.push(*handle);
                }
                id.into_iter().collect()
            }
            Event::Lost => {
                self.early.clear();
                self.asked.drain().map(|(_, id)| id).chain(self.running.drain().map(|(_, id)| id)).collect()
            }
        }
    }

    fn cancel(&mut self, id: u32) -> Option<u32> {
        self.asked.retain(|_, asked| *asked != id);
        let handle = self.running.iter().find(|(_, running)| **running == id).map(|(handle, _)| *handle)?;
        self.running.remove(&handle);
        Some(handle)
    }
}

fn parse(message: &Message) -> Option<Event> {
    let header = message.header();
    match message.message_type() {
        Type::MethodReturn => {
            let serial = header.reply_serial()?;
            Some(message.body().deserialize().map_or(Event::Refused(serial), |handle| Event::Accepted(serial, handle)))
        }
        Type::Error => header.reply_serial().map(Event::Refused),
        Type::Signal => match header.member()?.as_str() {
            "Finished" => message.body().deserialize().ok().map(Event::Finished),
            "NameOwnerChanged" if header.sender()?.as_str() == BUS => {
                let (name, old, _): (String, String, String) = message.body().deserialize().ok()?;
                (name == SERVICE && !old.is_empty()).then_some(Event::Lost)
            }
            _ => None,
        },
        _ => None,
    }
}

fn connect(connection: Connection, finished: Finished) -> zbus::Result<()> {
    let messages = MessageIterator::from(&connection);
    let bus = DBusProxy::new(&connection)?;
    let rules = [
        format!("type='signal',sender='{SERVICE}',interface='{SERVICE}',member='Finished'"),
        format!("type='signal',sender='{BUS}',interface='{BUS}',member='NameOwnerChanged',arg0='{SERVICE}'"),
    ];
    for rule in &rules {
        bus.add_match_rule(rule.as_str().try_into()?)?;
    }
    *lock() = Some(Thumbnails { connection, jobs: Jobs::default() });
    thread::Builder::new().name("loom-thumbnails".into()).spawn(move || {
        for message in messages {
            let Ok(message) = message else { break };
            if let Some(event) = parse(&message) {
                let ids = lock().as_mut().map(|thumbnails| thumbnails.jobs.receive(&event)).unwrap_or_default();
                ids.into_iter().for_each(|id| finished(id));
            }
        }
        let ids = lock().take().map(|mut thumbnails| thumbnails.jobs.receive(&Event::Lost)).unwrap_or_default();
        ids.into_iter().for_each(|id| finished(id));
    })?;
    Ok(())
}

fn send(connection: &Connection, member: &str, flags: Option<Flags>, body: &(impl serde::Serialize + zbus::zvariant::DynamicType)) -> zbus::Result<NonZeroU32> {
    let call = Message::method_call(PATH, member)?.destination(SERVICE)?.interface(SERVICE)?;
    let message = match flags {
        Some(flags) => call.with_flags(flags)?,
        None => call,
    }
    .build(body)?;
    connection.send(&message)?;
    Ok(message.primary_header().serial_num())
}

#[ffi_export]
pub fn loom_thumbnails_connect(finished: Finished) -> bool {
    lock().is_none() && Connection::session().and_then(|connection| connect(connection, finished)).is_ok()
}

#[ffi_export]
pub fn loom_thumbnails_queue(id: u32, uri: char_p::Ref<'_>, kind: char_p::Ref<'_>, flavor: char_p::Ref<'_>) -> bool {
    lock().as_mut().is_some_and(|thumbnails| {
        let body = (vec![uri.to_str()], vec![kind.to_str()], flavor.to_str(), "foreground", 0u32);
        send(&thumbnails.connection, "Queue", None, &body).is_ok_and(|serial| {
            thumbnails.jobs.asked.insert(serial, id);
            true
        })
    })
}

#[ffi_export]
pub fn loom_thumbnails_cancel(id: u32) {
    if let Some(thumbnails) = lock().as_mut()
        && let Some(handle) = thumbnails.jobs.cancel(id)
    {
        _ = send(&thumbnails.connection, "Dequeue", Some(Flags::NoReplyExpected), &(handle,));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn serial(number: u32) -> NonZeroU32 {
        NonZeroU32::new(number).unwrap()
    }

    fn asked(jobs: &[(u32, u32)]) -> Jobs {
        Jobs { asked: jobs.iter().map(|(number, id)| (serial(*number), *id)).collect(), ..Jobs::default() }
    }

    #[test]
    fn a_job_finishes_once_with_its_own_id() {
        let mut jobs = asked(&[(5, 1), (6, 2)]);
        assert!(jobs.receive(&Event::Accepted(serial(5), 40)).is_empty());
        assert!(jobs.receive(&Event::Accepted(serial(6), 41)).is_empty());
        assert_eq!(jobs.receive(&Event::Finished(41)), [2]);
        assert!(jobs.receive(&Event::Finished(41)).is_empty());
        assert_eq!(jobs.receive(&Event::Finished(40)), [1]);
    }

    #[test]
    fn a_job_that_finishes_before_its_reply_is_not_lost() {
        let mut jobs = asked(&[(5, 1)]);
        assert!(jobs.receive(&Event::Finished(40)).is_empty());
        assert_eq!(jobs.receive(&Event::Accepted(serial(5), 40)), [1]);
        assert!(jobs.early.is_empty() && jobs.running.is_empty());
        assert!(jobs.receive(&Event::Finished(77)).is_empty());
        assert!(jobs.early.is_empty());
    }

    #[test]
    fn a_refusal_and_a_lost_service_finish_what_is_open() {
        let mut jobs = asked(&[(5, 1), (6, 2), (7, 3)]);
        assert_eq!(jobs.receive(&Event::Refused(serial(5))), [1]);
        jobs.receive(&Event::Accepted(serial(6), 40));
        let mut lost = jobs.receive(&Event::Lost);
        lost.sort_unstable();
        assert_eq!(lost, [2, 3]);
        assert!(jobs.receive(&Event::Lost).is_empty());
    }

    #[test]
    fn a_cancelled_job_is_taken_from_the_service_only_when_it_has_a_handle() {
        let mut jobs = asked(&[(5, 1), (6, 2)]);
        jobs.receive(&Event::Accepted(serial(5), 40));
        assert_eq!(jobs.cancel(1), Some(40));
        assert_eq!(jobs.cancel(2), None);
        assert!(jobs.receive(&Event::Accepted(serial(6), 41)).is_empty());
        assert!(jobs.running.is_empty());
    }

    fn signal(sender: &'static str, member: &'static str) -> zbus::message::Builder<'static> {
        Message::signal(PATH, SERVICE, member).unwrap().sender(sender).unwrap()
    }

    #[test]
    fn messages_of_the_wrong_shape_are_refused() {
        assert_eq!(parse(&signal(":1.2", "Finished").build(&(7u32,)).unwrap()), Some(Event::Finished(7)));
        assert_eq!(parse(&signal(":1.2", "Finished").build(&("7",)).unwrap()), None);
        assert_eq!(parse(&signal(":1.2", "Ready").build(&(7u32,)).unwrap()), None);
        assert_eq!(parse(&signal(BUS, "NameOwnerChanged").build(&(SERVICE, ":1.2", "")).unwrap()), Some(Event::Lost));
        assert_eq!(parse(&signal(BUS, "NameOwnerChanged").build(&(SERVICE, "", ":1.2")).unwrap()), None);
        assert_eq!(parse(&signal(":1.9", "NameOwnerChanged").build(&(SERVICE, ":1.2", "")).unwrap()), None);
        let call = Message::method_call(PATH, "Queue").unwrap().build(&()).unwrap();
        let number = call.primary_header().serial_num();
        assert_eq!(parse(&Message::method_return(&call.header()).unwrap().build(&(9u32,)).unwrap()), Some(Event::Accepted(number, 9)));
        assert_eq!(parse(&Message::method_return(&call.header()).unwrap().build(&("9",)).unwrap()), Some(Event::Refused(number)));
    }
}
