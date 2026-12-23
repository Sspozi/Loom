use futures::{StreamExt, channel::mpsc};
use gpui::App;
use resvg::usvg::roxmltree::{Document, Node, ParsingOptions};
use safer_ffi::prelude::*;
use std::{
    cell::Cell,
    collections::HashMap,
    fs,
    sync::{LazyLock, Mutex, MutexGuard, PoisonError},
};

mod wayland;
mod x11;

const RULES: &str = "/usr/share/X11/xkb/rules/evdev.xml";

type Layouts = HashMap<String, (String, String)>;

#[derive(Clone)]
struct Changes(mpsc::UnboundedSender<()>);

impl Changes {
    fn publish(&self, names: Vec<String>) {
        let mut keyboard = keyboard();
        if keyboard.names != names {
            keyboard.names = names;
            _ = self.0.unbounded_send(());
        }
    }

    fn select(&self, name: &str) {
        let mut keyboard = keyboard();
        if keyboard.selected != name {
            name.clone_into(&mut keyboard.selected);
            _ = self.0.unbounded_send(());
        }
    }
}

struct Watch {
    changed: extern "C" fn(),
    changes: Changes,
    received: mpsc::UnboundedReceiver<()>,
}

#[derive(Default)]
struct Keyboard {
    names: Vec<String>,
    selected: String,
}

impl Keyboard {
    fn describe(&self, layouts: &Layouts) -> (String, String, i32) {
        let (codes, variants): (Vec<_>, Vec<_>) =
            self.names.iter().map(|name| layouts.get(name).map_or(("", ""), |(layout, variant)| (layout, variant))).unzip();
        let selected = self.names.iter().position(|name| *name == self.selected).and_then(|index| index.try_into().ok());
        (codes.join(","), variants.join(","), selected.unwrap_or(-1))
    }
}

static KEYBOARD: Mutex<Keyboard> = Mutex::new(Keyboard { names: Vec::new(), selected: String::new() });
static LAYOUTS: LazyLock<Layouts> = LazyLock::new(|| fs::read_to_string(RULES).map(|rules| layouts(&rules)).unwrap_or_default());

thread_local! {
    static WATCH: Cell<Option<Watch>> = const { Cell::new(None) };
}

fn keyboard() -> MutexGuard<'static, Keyboard> {
    KEYBOARD.lock().unwrap_or_else(PoisonError::into_inner)
}

fn layouts(rules: &str) -> Layouts {
    fn item<'a>(node: Node<'a, '_>, tag: &str) -> &'a str {
        let config = node.children().find(|child| child.has_tag_name("configItem"));
        config.and_then(|config| config.children().find(|child| child.has_tag_name(tag))?.text()).unwrap_or_default()
    }
    let mut found = Layouts::new();
    let options = ParsingOptions { allow_dtd: true, ..Default::default() };
    let Ok(document) = Document::parse_with_options(rules, options) else { return found };
    for layout in document.descendants().filter(|node| node.has_tag_name("layout")) {
        let code = item(layout, "name");
        found.insert(item(layout, "description").into(), (code.into(), String::new()));
        for variant in layout.descendants().filter(|node| node.has_tag_name("variant")) {
            found.insert(item(variant, "description").into(), (code.into(), item(variant, "name").into()));
        }
    }
    found
}

pub fn watch(cx: &mut App) {
    let Some(Watch { changed, changes, mut received }) = WATCH.take() else { return };
    changes.select(cx.keyboard_layout().name());
    cx.on_keyboard_layout_change(move |cx| changes.select(cx.keyboard_layout().name())).detach();
    cx.spawn(async move |_| {
        while received.next().await.is_some() {
            while received.try_recv().is_ok() {}
            changed();
        }
    })
    .detach();
}

#[ffi_export]
pub fn loom_keyboard_observe(changed: extern "C" fn()) -> bool {
    let (sender, received) = mpsc::unbounded();
    let changes = Changes(sender);
    let connected = wayland::connect(changes.clone()).or_else(|| x11::connect(changes.clone())).is_some();
    if connected {
        WATCH.set(Some(Watch { changed, changes, received }));
    }
    connected
}

#[ffi_export]
pub fn loom_keyboard_layouts(found: extern "C" fn(char_p::Raw, char_p::Raw, i32)) {
    let (layouts, variants, selected) = keyboard().describe(&LAYOUTS);
    if let (Ok(layouts), Ok(variants)) = (char_p::Box::try_from(layouts), char_p::Box::try_from(variants)) {
        found(layouts.as_ref().into(), variants.as_ref().into(), selected);
    }
}

#[cfg(test)]
mod tests {
    use super::{Keyboard, layouts};

    const RULES: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE xkbConfigRegistry SYSTEM "xkb.dtd">
<xkbConfigRegistry version="1.1"><layoutList>
<layout><configItem><name>us</name><description>English (US)</description></configItem><variantList>
<variant><configItem><name>rus</name><description>Russian (US, phonetic)</description></configItem></variant></variantList></layout>
<layout><configItem><name>ru</name><description>Russian</description></configItem></layout>
</layoutList></xkbConfigRegistry>"#;

    fn described(names: &[&str], selected: &str) -> (String, String, i32) {
        Keyboard { names: names.iter().map(|name| (*name).into()).collect(), selected: selected.into() }.describe(&layouts(RULES))
    }

    #[test]
    fn names_of_a_keymap_become_layouts_and_variants() {
        let found = described(&["English (US)", "Russian (US, phonetic)", "Russian"], "Russian (US, phonetic)");
        assert_eq!(found, ("us,us,ru".into(), ",rus,".into(), 1));
    }

    #[test]
    fn an_unknown_layout_keeps_its_place() {
        assert_eq!(described(&["My own", "Russian"], "Russian"), (",ru".into(), ",".into(), 1));
        assert_eq!(described(&["English (US)"], "unknown"), ("us".into(), String::new(), -1));
    }

    #[test]
    fn broken_rules_name_nothing() {
        assert!(layouts("<xkbConfigRegistry><layout>").is_empty());
    }
}
