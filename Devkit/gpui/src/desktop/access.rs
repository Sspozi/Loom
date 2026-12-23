use super::window::settle;
use gpui::{
    A11ySubtreeBuilder, AccessibleAction, App, Bounds, Div, Element, ElementId, GlobalElementId,
    InspectorElementId, LayoutId, Pixels, Role, Stateful, Toggled, Window,
    accesskit::{ActionData, CustomAction, Node, NodeId, Rect},
};
use safer_ffi::prelude::*;
use std::cell::{Cell, RefCell};

const DISABLED: u32 = 1;
const CHECKABLE: u32 = 1 << 1;
const CHECKED: u32 = 1 << 2;
const SELECTABLE: u32 = 1 << 3;
const SELECTED: u32 = 1 << 4;
const PRESS: u32 = 1 << 5;
const MENU: u32 = 1 << 6;
const ADJUST: u32 = 1 << 7;
const RANGE: u32 = 1 << 8;
const FOCUS: u32 = 1 << 9;
const FOCUSED: u32 = 1 << 10;
const EDIT: u32 = 1 << 11;
const REVEAL: u32 = 1 << 12;

const SHRINK_BYTES: usize = 16 * 1024;
const SHRINK_LOW_FRAMES: u8 = 64;
const MIN_SHRUNK_NODES: usize = 16;
const MIN_SHRUNK_ACTIONS: usize = 16;
const MIN_SHRUNK_TEXT: usize = 512;

const ACTIONS: [(u32, AccessibleAction); 8] = [
    (PRESS, AccessibleAction::Click),
    (MENU, AccessibleAction::ShowContextMenu),
    (ADJUST, AccessibleAction::Increment),
    (ADJUST, AccessibleAction::Decrement),
    (FOCUS, AccessibleAction::Focus),
    (EDIT, AccessibleAction::SetValue),
    (REVEAL, AccessibleAction::ScrollIntoView),
    (0, AccessibleAction::CustomAction),
];

const ROLES: [Role; 20] = [
    Role::Group,
    Role::Button,
    Role::CheckBox,
    Role::RadioButton,
    Role::Label,
    Role::Link,
    Role::Image,
    Role::Slider,
    Role::ProgressIndicator,
    Role::Meter,
    Role::TextInput,
    Role::MultilineTextInput,
    Role::SearchInput,
    Role::PasswordInput,
    Role::RadioGroup,
    Role::Row,
    Role::MenuItem,
    Role::TabList,
    Role::Tab,
    Role::Switch,
];

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, PartialEq)]
pub struct LoomAccessNode {
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    role: u32,
    flags: u32,
    value: f64,
    low: f64,
    high: f64,
}

#[derive(Clone, Copy, Default, PartialEq, Eq)]
struct Span {
    start: u32,
    end: u32,
}

impl Span {
    fn is_empty(self) -> bool {
        self.start == self.end
    }
}

#[derive(Clone, Copy, PartialEq)]
struct Entry {
    key: (u64, u32),
    info: LoomAccessNode,
    label: Span,
    value: Span,
    help: Span,
    actions: Span,
}

#[derive(Default)]
struct Snapshot {
    nodes: Vec<Entry>,
    actions: Vec<Span>,
    text: String,
}

impl PartialEq for Snapshot {
    fn eq(&self, other: &Self) -> bool {
        self.text.len() == other.text.len()
            && self.nodes == other.nodes
            && self.actions == other.actions
            && self.text == other.text
    }
}

impl Snapshot {
    fn clear(&mut self) {
        self.nodes.clear();
        self.actions.clear();
        self.text.clear();
    }

    fn copy_from(&mut self, other: &Self) {
        self.nodes.clear();
        self.nodes.extend_from_slice(&other.nodes);
        self.actions.clear();
        self.actions.extend_from_slice(&other.actions);
        self.text.clear();
        self.text.push_str(&other.text);
    }

    fn push_text(&mut self, piece: &str) -> Option<Span> {
        let start = u32::try_from(self.text.len()).ok()?;
        let end = start.checked_add(u32::try_from(piece.len()).ok()?)?;
        self.text.push_str(piece);
        Some(Span { start, end })
    }

    fn push_node(
        &mut self,
        key: (u64, u32),
        info: LoomAccessNode,
        label: &str,
        value: &str,
        help: &str,
    ) {
        let origin = self.text.len();
        let Some(actions_at) = u32::try_from(self.actions.len()).ok() else {
            return;
        };
        let pushed = (|| {
            let label = self.push_text(label)?;
            let value = self.push_text(value)?;
            let help = self.push_text(help)?;
            let actions = Span {
                start: actions_at,
                end: actions_at,
            };
            Some(Entry {
                key,
                info,
                label,
                value,
                help,
                actions,
            })
        })();
        match pushed {
            Some(entry) => self.nodes.push(entry),
            None => self.text.truncate(origin),
        }
    }

    fn push_action(&mut self, name: &str) {
        if self.nodes.is_empty() {
            return;
        }
        let Ok(next_action) = u32::try_from(self.actions.len().saturating_add(1)) else {
            return;
        };
        let Some(span) = self.push_text(name) else {
            return;
        };
        self.actions.push(span);
        if let Some(last) = self.nodes.last_mut() {
            last.actions.end = next_action;
        }
    }

    fn str(&self, span: Span) -> &str {
        &self.text[span.start as usize..span.end as usize]
    }

    fn action_spans(&self, span: Span) -> &[Span] {
        &self.actions[span.start as usize..span.end as usize]
    }

    fn used_bytes(&self) -> usize {
        self.nodes.len() * size_of::<Entry>()
            + self.actions.len() * size_of::<Span>()
            + self.text.len()
    }

    fn capacity_bytes(&self) -> usize {
        self.nodes.capacity() * size_of::<Entry>()
            + self.actions.capacity() * size_of::<Span>()
            + self.text.capacity()
    }

    fn shrink_to_used(&mut self) {
        self.nodes.shrink_to(self.nodes.len().max(MIN_SHRUNK_NODES));
        self.actions
            .shrink_to(self.actions.len().max(MIN_SHRUNK_ACTIONS));
        self.text.shrink_to(self.text.len().max(MIN_SHRUNK_TEXT));
    }
}

type Perform = extern "C" fn(u64, u32, u32, f64, char_p::Raw);

const UPDATE_PERIOD: f64 = 0.1;

#[derive(Default)]
struct Tree {
    active: bool,
    updating: bool,
    updated: Option<f64>,
    scale: f64,
    current: Snapshot,
    shown: Snapshot,
    ids: Vec<NodeId>,
    peak_bytes: usize,
    low_frames: u8,
    frame_open: bool,
}

impl Tree {
    fn begin(&mut self, active: bool, scale: f64, now: f64) {
        let continues = active && self.active && self.scale == scale;
        let recent = self.updated.is_some_and(|at| (0. ..UPDATE_PERIOD).contains(&(now - at)));
        self.updating = active && !(continues && recent);
        if self.updating {
            self.updated = Some(now);
        }
        if self.updating || !active {
            self.begin_frame(active, scale);
        }
    }

    fn next_update(&self, now: f64) -> Option<f64> {
        let at = self.updated.filter(|_| self.active && !self.updating)?;
        Some((at + UPDATE_PERIOD - now).clamp(0.03, UPDATE_PERIOD))
    }

    fn arena_capacity_bytes(&self) -> usize {
        self.current
            .capacity_bytes()
            .max(self.shown.capacity_bytes())
            .max(self.ids.capacity() * size_of::<NodeId>())
    }

    fn begin_frame(&mut self, active: bool, scale: f64) {
        if self.frame_open {
            self.finish_frame();
        }
        self.active = active;
        self.scale = scale;
        self.current.clear();
        if !active {
            self.shown.clear();
            self.ids.clear();
        }
        self.frame_open = true;
    }

    fn finish_frame(&mut self) {
        self.frame_open = false;
        let cap = self.arena_capacity_bytes();
        if cap > SHRINK_BYTES {
            self.peak_bytes = self.peak_bytes.max(cap);
        }
        if self.peak_bytes > SHRINK_BYTES {
            let used = self
                .current
                .used_bytes()
                .max(self.ids.len() * size_of::<NodeId>());
            if used <= self.peak_bytes / 4 {
                self.low_frames = self.low_frames.saturating_add(1);
                if self.low_frames >= SHRINK_LOW_FRAMES {
                    if self.current.capacity_bytes() > SHRINK_BYTES {
                        self.current.shrink_to_used();
                    }
                    if self.shown.capacity_bytes() > SHRINK_BYTES {
                        self.shown.shrink_to_used();
                    }
                    if self.ids.capacity() * size_of::<NodeId>() > SHRINK_BYTES {
                        self.ids.shrink_to(self.ids.len().max(MIN_SHRUNK_NODES));
                    }
                    if self.arena_capacity_bytes() <= SHRINK_BYTES {
                        self.peak_bytes = 0;
                        self.low_frames = 0;
                    }
                }
            } else {
                self.low_frames = 0;
            }
        }
    }
}

thread_local! {
    static PERFORM: Cell<Option<Perform>> = const { Cell::new(None) };
    static TREE: RefCell<Tree> = RefCell::default();
}

pub fn begin(window: &Window, now: f64) {
    let active = window.is_a11y_active();
    let scale = f64::from(window.scale_factor());
    TREE.with_borrow_mut(|tree| tree.begin(active, scale, now));
}

pub fn next_update(now: f64) -> Option<f64> {
    TREE.with_borrow(|tree| tree.next_update(now))
}

pub fn reset() {
    TREE.with_borrow_mut(|tree| *tree = Tree::default());
}

pub fn changed() -> bool {
    TREE.with_borrow_mut(|tree| {
        if tree.frame_open {
            tree.finish_frame();
        }
        tree.active && tree.current != tree.shown
    })
}

fn supported_actions(flags: u32, named: bool) -> impl Iterator<Item = (u32, AccessibleAction)> {
    ACTIONS
        .into_iter()
        .enumerate()
        .filter_map(move |(code, (flag, action))| {
            let requested = flags & flag != 0 || (named && action == AccessibleAction::CustomAction);
            let allowed = flags & DISABLED == 0
                || matches!(
                    action,
                    AccessibleAction::Focus | AccessibleAction::ScrollIntoView
                );
            (requested && allowed).then_some((code as u32, action))
        })
}

fn node(snapshot: &Snapshot, entry: &Entry, scale: f64) -> Node {
    let info = entry.info;
    let has = |flag: u32| info.flags & flag != 0;
    let mut node = Node::new(ROLES.get(info.role as usize).copied().unwrap_or(Role::Group));
    let (x, y) = (f64::from(info.x), f64::from(info.y));
    node.set_bounds(Rect::new(
        x * scale,
        y * scale,
        (x + f64::from(info.w)) * scale,
        (y + f64::from(info.h)) * scale,
    ));
    let label = snapshot.str(entry.label);
    let value = snapshot.str(entry.value);
    let help = snapshot.str(entry.help);
    if info.role == 4 {
        node.set_value(label);
    } else {
        if !label.is_empty() {
            node.set_label(label);
        }
        if !value.is_empty() {
            node.set_value(value);
        }
    }
    if !help.is_empty() {
        node.set_description(help);
    }
    if has(DISABLED) {
        node.set_disabled();
    }
    if has(CHECKABLE) {
        node.set_toggled(if has(CHECKED) {
            Toggled::True
        } else {
            Toggled::False
        });
    }
    if has(SELECTABLE) {
        node.set_selected(has(SELECTED));
    }
    if has(RANGE) {
        node.set_numeric_value(info.value);
        node.set_min_numeric_value(info.low);
        node.set_max_numeric_value(info.high);
    }
    let actions = snapshot.action_spans(entry.actions);
    for (_, action) in supported_actions(info.flags, !actions.is_empty()) {
        node.add_action(action);
        if action == AccessibleAction::CustomAction {
            node.set_custom_actions(
                actions
                    .iter()
                    .enumerate()
                    .map(|(id, &span)| CustomAction {
                        id: id as i32,
                        description: snapshot.str(span).to_owned(),
                    })
                    .collect::<Vec<_>>(),
            );
        }
    }
    node
}

fn describe(builder: &mut A11ySubtreeBuilder) {
    TREE.with_borrow_mut(|tree| {
        tree.ids.clear();
        for entry in &tree.current.nodes {
            let id = builder.synthetic_node_id(entry.key);
            builder.push_child(id, node(&tree.current, entry, tree.scale));
            if entry.info.flags & FOCUSED != 0 {
                builder.parent_node().set_active_descendant(id);
            }
            tree.ids.push(id);
        }
        tree.shown.copy_from(&tree.current);
        if tree.frame_open {
            tree.finish_frame();
        }
    });
}

fn perform((id, part): (u64, u32), code: u32, value: f64, text: &str) {
    let Some(perform) = PERFORM.get() else {
        return;
    };
    if text.is_empty() {
        perform(id, part, code, value, char_p::Ref::from(c"").into());
        return;
    }
    let Some(text) = super::field::sanitized_c_box(text) else {
        return;
    };
    perform(id, part, code, value, text.as_ref().into());
}

fn listen(window: &mut Window) {
    TREE.with_borrow(|tree| {
        if !tree.active || tree.ids.is_empty() {
            return;
        }
        for (&id, entry) in tree.ids.iter().zip(&tree.shown.nodes) {
            let key = entry.key;
            for (code, action) in supported_actions(entry.info.flags, !entry.actions.is_empty()) {
                window.on_a11y_action(id, action, move |data, window, cx| {
                    let (value, text) = match data {
                        Some(ActionData::NumericValue(value)) => (*value, ""),
                        Some(ActionData::CustomAction(index)) => (f64::from(*index), ""),
                        Some(ActionData::Value(text)) => (f64::NAN, &**text),
                        _ => (f64::NAN, ""),
                    };
                    perform(key, code, value, text);
                    settle(window, cx);
                });
            }
        }
    });
}

pub struct Described(pub Stateful<Div>);

impl Element for Described {
    type RequestLayoutState = <Stateful<Div> as Element>::RequestLayoutState;
    type PrepaintState = <Stateful<Div> as Element>::PrepaintState;

    fn id(&self) -> Option<ElementId> {
        self.0.id()
    }

    fn source_location(&self) -> Option<&'static std::panic::Location<'static>> {
        self.0.source_location()
    }

    fn a11y_role(&self) -> Option<Role> {
        Some(Role::Group)
    }

    fn a11y_synthetic_children(
        &mut self,
        _: &mut Self::PrepaintState,
        builder: &mut A11ySubtreeBuilder,
    ) {
        describe(builder);
    }

    fn request_layout(
        &mut self,
        id: Option<&GlobalElementId>,
        inspector: Option<&InspectorElementId>,
        window: &mut Window,
        cx: &mut App,
    ) -> (LayoutId, Self::RequestLayoutState) {
        self.0.request_layout(id, inspector, window, cx)
    }

    fn prepaint(
        &mut self,
        id: Option<&GlobalElementId>,
        inspector: Option<&InspectorElementId>,
        bounds: Bounds<Pixels>,
        layout: &mut Self::RequestLayoutState,
        window: &mut Window,
        cx: &mut App,
    ) -> Self::PrepaintState {
        self.0.prepaint(id, inspector, bounds, layout, window, cx)
    }

    fn paint(
        &mut self,
        id: Option<&GlobalElementId>,
        inspector: Option<&InspectorElementId>,
        bounds: Bounds<Pixels>,
        layout: &mut Self::RequestLayoutState,
        prepaint: &mut Self::PrepaintState,
        window: &mut Window,
        cx: &mut App,
    ) {
        listen(window);
        self.0.paint(id, inspector, bounds, layout, prepaint, window, cx);
    }
}

#[ffi_export]
pub fn loom_host_access(perform: Perform) {
    PERFORM.set(Some(perform));
}

#[ffi_export]
pub fn loom_access_active() -> bool {
    TREE.with_borrow(|tree| tree.updating)
}

#[ffi_export]
pub fn loom_access_node(
    id: u64,
    part: u32,
    info: LoomAccessNode,
    label: char_p::Ref<'_>,
    value: char_p::Ref<'_>,
    help: char_p::Ref<'_>,
) {
    TREE.with_borrow_mut(|tree| {
        tree.current.push_node(
            (id, part),
            info,
            label.to_str(),
            value.to_str(),
            help.to_str(),
        );
    });
}

#[ffi_export]
pub fn loom_access_action(name: char_p::Ref<'_>) {
    TREE.with_borrow_mut(|tree| tree.current.push_action(name.to_str()));
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::desktop::surface;

    fn sample_info(role: u32, flags: u32) -> LoomAccessNode {
        LoomAccessNode {
            x: 10.,
            y: 20.,
            w: 40.,
            h: 20.,
            role,
            flags,
            value: 42.,
            low: 0.,
            high: 100.,
        }
    }

    fn single_snapshot(
        key: (u64, u32),
        info: LoomAccessNode,
        label: &str,
        value: &str,
        help: &str,
        actions: &[&str],
    ) -> Snapshot {
        let mut snapshot = Snapshot::default();
        snapshot.push_node(key, info, label, value, help);
        for action in actions {
            snapshot.push_action(action);
        }
        snapshot
    }

    fn sync_for_test() {
        TREE.with_borrow_mut(|tree| {
            tree.ids.clear();
            for index in 0..tree.current.nodes.len() {
                tree.ids.push(NodeId(index as u64 + 1));
            }
            tree.shown.copy_from(&tree.current);
            if tree.frame_open {
                tree.finish_frame();
            }
        });
    }

    #[test]
    fn disabled_controls_keep_navigation_without_activation() {
        let disabled_flags = PRESS | DISABLED | MENU | FOCUS | REVEAL;
        let disabled = single_snapshot(
            (7, 0),
            sample_info(1, disabled_flags),
            "Send",
            "",
            "",
            &["Send silently"],
        );
        let button = node(&disabled, &disabled.nodes[0], 1.);
        assert!(button.is_disabled());
        assert!(button.supports_action(AccessibleAction::Focus));
        assert!(button.supports_action(AccessibleAction::ScrollIntoView));
        assert!(!button.supports_action(AccessibleAction::Click));
        assert!(!button.supports_action(AccessibleAction::ShowContextMenu));
        assert!(!button.supports_action(AccessibleAction::CustomAction));
        assert!(button.custom_actions().is_empty());
        assert_eq!(
            supported_actions(disabled_flags, true).collect::<Vec<_>>(),
            [
                (4, AccessibleAction::Focus),
                (6, AccessibleAction::ScrollIntoView)
            ]
        );

        let enabled_flags = disabled_flags & !DISABLED;
        let enabled = single_snapshot(
            (7, 0),
            sample_info(1, enabled_flags),
            "Send",
            "",
            "",
            &["Send silently"],
        );
        let enabled_node = node(&enabled, &enabled.nodes[0], 1.);
        assert!(enabled_node.supports_action(AccessibleAction::Click));
        assert!(enabled_node.supports_action(AccessibleAction::ShowContextMenu));
        assert!(enabled_node.supports_action(AccessibleAction::CustomAction));
        assert_eq!(enabled_node.custom_actions()[0].description, "Send silently");

        let slider_flags = DISABLED | RANGE | ADJUST | EDIT;
        let slider_snap = single_snapshot((7, 0), sample_info(7, slider_flags), "Volume", "", "", &[]);
        let slider = node(&slider_snap, &slider_snap.nodes[0], 1.);
        assert!(!slider.supports_action(AccessibleAction::Increment));
        assert!(!slider.supports_action(AccessibleAction::Decrement));
        assert!(!slider.supports_action(AccessibleAction::SetValue));
        assert_eq!(slider.numeric_value(), Some(42.));
        assert_eq!(supported_actions(slider_flags, false).count(), 0);
    }

    #[test]
    fn packed_arena_round_trips_text_actions_and_detects_every_mutation() {
        let _guard = crate::desktop::media::tests::exclusive();
        reset();
        TREE.with_borrow_mut(|tree| tree.begin_frame(true, 2.0));
        loom_access_action(c"Ignored orphan action".into());
        loom_access_node(
            1,
            0,
            sample_info(1, PRESS | CHECKABLE | CHECKED | SELECTABLE | SELECTED),
            c"Archive".into(),
            c"3 chats".into(),
            c"Archive selected conversations".into(),
        );
        loom_access_action(c"Pin".into());
        loom_access_action(c"Mute".into());
        loom_access_node(2, 1, sample_info(4, 0), c"Header caption".into(), c"Ignored".into(), c"".into());
        assert!(changed());
        sync_for_test();
        assert!(!changed());

        TREE.with_borrow(|tree| {
            assert_eq!(tree.shown.nodes.len(), 2);
            let first = node(&tree.shown, &tree.shown.nodes[0], tree.scale);
            assert_eq!(first.role(), Role::Button);
            assert_eq!(first.bounds(), Some(Rect::new(20., 40., 100., 80.)));
            assert_eq!(first.label(), Some("Archive"));
            assert_eq!(first.value(), Some("3 chats"));
            assert_eq!(first.description(), Some("Archive selected conversations"));
            assert_eq!(first.toggled(), Some(Toggled::True));
            assert_eq!(first.is_selected(), Some(true));
            assert_eq!(first.custom_actions().len(), 2);
            assert_eq!(first.custom_actions()[0].id, 0);
            assert_eq!(first.custom_actions()[0].description, "Pin");
            assert_eq!(first.custom_actions()[1].id, 1);
            assert_eq!(first.custom_actions()[1].description, "Mute");

            let second = node(&tree.shown, &tree.shown.nodes[1], tree.scale);
            assert_eq!(second.role(), Role::Label);
            assert_eq!(second.label(), None);
            assert_eq!(second.value(), Some("Header caption"));
        });

        let baseline = |a_label: &str, a_val: &str, a_act: Option<&str>, b_act: Option<&str>, flags: u32| {
            let mut snap = Snapshot::default();
            snap.push_node((1, 0), sample_info(1, flags), a_label, a_val, "help");
            if let Some(act) = a_act {
                snap.push_action(act);
            }
            snap.push_node((2, 0), sample_info(1, PRESS), "Row", "val", "");
            if let Some(act) = b_act {
                snap.push_action(act);
            }
            snap
        };

        let base = baseline("ab", "", Some("Pin"), None, PRESS);
        assert!(base == baseline("ab", "", Some("Pin"), None, PRESS));
        assert!(base != baseline("ac", "", Some("Pin"), None, PRESS));
        assert!(base != baseline("a", "b", Some("Pin"), None, PRESS));
        assert!(base != baseline("ab", "", Some("Pop"), None, PRESS));
        assert!(base != baseline("ab", "", None, Some("Pin"), PRESS));
        assert!(base != baseline("ab", "", Some("Pin"), None, PRESS | FOCUSED));

        TREE.with_borrow_mut(|tree| {
            tree.current = baseline("ab", "", Some("Pin"), None, PRESS);
            tree.shown = baseline("a", "b", Some("Pin"), None, PRESS);
            tree.active = true;
            tree.frame_open = false;
        });
        assert!(changed());
        TREE.with_borrow_mut(|tree| tree.active = false);
        assert!(!changed());
        reset();
    }

    #[test]
    fn sustained_low_usage_shrinks_arenas_and_ids_while_brief_dips_keep_capacity() {
        let _guard = crate::desktop::media::tests::exclusive();
        reset();
        let stage_count = |count: usize| {
            TREE.with_borrow_mut(|tree| tree.begin_frame(true, 1.0));
            for i in 0..count {
                loom_access_node(
                    i as u64,
                    0,
                    sample_info(1, PRESS),
                    c"Conversation title with unread badge".into(),
                    c"12 unread messages".into(),
                    c"Activate to open conversation".into(),
                );
                loom_access_action(c"Pin conversation".into());
            }
            TREE.with_borrow_mut(|tree| {
                tree.ids.clear();
                let id_count = if count > 100 { 2_500 } else { count };
                for idx in 0..id_count {
                    tree.ids.push(NodeId(idx as u64 + 1));
                }
                tree.shown.copy_from(&tree.current);
                if tree.frame_open {
                    tree.finish_frame();
                }
            });
        };

        stage_count(300);
        let (peak_cur, peak_shown, peak_ids) = TREE.with_borrow(|tree| {
            (
                tree.current.capacity_bytes(),
                tree.shown.capacity_bytes(),
                tree.ids.capacity() * size_of::<NodeId>(),
            )
        });
        assert!(peak_cur > SHRINK_BYTES);
        assert!(peak_shown > SHRINK_BYTES);
        assert!(peak_ids > SHRINK_BYTES);

        for _ in 0..usize::from(SHRINK_LOW_FRAMES - 1) {
            stage_count(2);
        }
        TREE.with_borrow(|tree| {
            assert_eq!(tree.current.capacity_bytes(), peak_cur);
            assert_eq!(tree.shown.capacity_bytes(), peak_shown);
            assert_eq!(tree.ids.capacity() * size_of::<NodeId>(), peak_ids);
        });

        stage_count(250);
        for _ in 0..usize::from(SHRINK_LOW_FRAMES - 1) {
            stage_count(2);
        }
        TREE.with_borrow(|tree| {
            assert_eq!(tree.current.capacity_bytes(), peak_cur);
            assert_eq!(tree.shown.capacity_bytes(), peak_shown);
            assert_eq!(tree.ids.capacity() * size_of::<NodeId>(), peak_ids);
        });

        stage_count(2);
        assert!(!changed());
        TREE.with_borrow(|tree| {
            assert!(tree.current.capacity_bytes() <= SHRINK_BYTES);
            assert!(tree.shown.capacity_bytes() <= SHRINK_BYTES);
            assert!(tree.ids.capacity() * size_of::<NodeId>() <= SHRINK_BYTES);
            assert_eq!(tree.shown.nodes.len(), 2);
            assert_eq!(tree.ids.len(), 2);
        });
        reset();
    }

    #[cfg(feature = "capture")]
    #[test]
    fn inactive_listen_returns_immediately_and_active_listen_registers_without_cloning() {
        use gpui::{AppContext, TestAppContext, TestDispatcher, px, size};

        let _guard = crate::desktop::media::tests::exclusive();
        reset();
        let mut cx = TestAppContext::build_with_text_system(
            TestDispatcher::new(0),
            None,
            gpui_platform::current_text_system(),
        );
        let handle = cx.open_window(size(px(320.), px(240.)), crate::desktop::window::screen_view);
        cx.update_window(handle.into(), |_, window, _| {
            begin(window, 0.);
            assert!(!loom_access_active());
            listen(window);

            TREE.with_borrow_mut(|tree| {
                tree.begin_frame(true, 1.0);
                tree.current.push_node((9, 1), sample_info(1, PRESS | FOCUS), "Send", "", "");
                tree.current.push_action("Schedule");
                tree.ids = vec![NodeId(77)];
                tree.shown.copy_from(&tree.current);
            });
            listen(window);
        })
        .unwrap();
        drop(cx);
        surface::recycle();
    }

    #[test]
    fn frames_in_a_row_describe_the_screen_at_a_steady_pace() {
        let mut tree = Tree::default();
        let mut described = vec![];
        for frame in 0..=25 {
            let now = f64::from(frame) / 100.;
            tree.begin(true, 2., now);
            if tree.updating {
                assert!(tree.current.nodes.is_empty());
                assert_eq!(tree.next_update(now), None);
                tree.current.push_node((7, 0), sample_info(1, PRESS), "Send", "", "");
                described.push(frame);
            } else {
                assert_eq!(tree.current.nodes.len(), 1);
                assert!(tree.next_update(now).is_some_and(|wait| wait <= UPDATE_PERIOD));
            }
        }
        assert_eq!(described, [0, 10, 20]);

        tree.begin(true, 1., 0.26);
        assert!(tree.updating, "a new scale moves every element");
        tree.begin(false, 1., 0.27);
        assert!(!tree.updating && tree.current.nodes.is_empty());
        assert_eq!(tree.next_update(0.27), None);
        tree.begin(true, 1., 0.28);
        assert!(tree.updating, "a tool that has just connected waits for nothing");
    }

    #[test]
    fn surface_recycle_clears_accessibility_tree() {
        let _guard = crate::desktop::media::tests::exclusive();
        reset();
        TREE.with_borrow_mut(|tree| {
            tree.begin_frame(true, 2.0);
            tree.current
                .push_node((7, 0), sample_info(1, PRESS), "Send", "", "");
            tree.shown.copy_from(&tree.current);
            tree.ids.push(NodeId(1));
            tree.finish_frame();
        });
        assert!(!changed());
        surface::recycle();
        assert!(!loom_access_active());
        TREE.with_borrow_mut(|tree| {
            assert!(tree.current.nodes.is_empty());
            assert!(tree.shown.nodes.is_empty());
            assert!(tree.ids.is_empty());
            assert_eq!(tree.current.capacity_bytes(), 0);
            assert_eq!(tree.shown.capacity_bytes(), 0);
            assert_eq!(tree.ids.capacity(), 0);
            tree.begin_frame(true, 1.0);
            tree.current
                .push_node((7, 0), sample_info(1, PRESS), "Send", "", "");
        });
        assert!(changed());
        surface::recycle();
    }

    #[test]
    fn perform_handles_empty_clean_and_nul_text() {
        thread_local! {
            static CALLS: RefCell<Vec<(u64, u32, u32)>> = RefCell::default();
        }
        extern "C" fn capture(id: u64, part: u32, code: u32, _: f64, _: char_p::Raw) {
            CALLS.with_borrow_mut(|calls| calls.push((id, part, code)));
        }
        let previous = PERFORM.replace(Some(capture));
        CALLS.with_borrow_mut(Vec::clear);
        perform((1, 2), 3, 0., "");
        perform((4, 5), 6, 0., "plain");
        perform((7, 8), 9, 0., "a\0b");
        PERFORM.set(previous);
        assert_eq!(CALLS.take(), vec![(1, 2, 3), (4, 5, 6), (7, 8, 9)]);
    }
}
