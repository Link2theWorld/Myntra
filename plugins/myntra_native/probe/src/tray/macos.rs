//! Through the accessibility interface, which is what VoiceOver reads.

use std::ffi::c_void;
use std::ptr::null;
use std::thread::sleep;
use std::time::{Duration, Instant};

use objc2_core_foundation::{
    CFArray, CFBoolean, CFNumber, CFRetained, CFString, CFType, CGPoint, CGRect, CGSize,
};
use objc2_core_graphics::{CGEvent, CGEventFlags, CGEventTapLocation};
use serde_json::json;

use super::*;
use crate::Check;
use crate::hand::{self, Button, Place};
use crate::stage::eventually;

pub const CHECKS: &[Check] = &[
    ("the icon says what it is", icon_says_what_it_is),
    ("the menu has every row", menu_has_every_row),
    (
        "a menu that is open means what it shows",
        old_menu_keeps_its_word,
    ),
    ("the menu is quick", menu_is_quick),
    ("the numbers move nothing", numbers_move_nothing),
    ("the keyboard reaches it", keyboard),
    ("with nothing to do nothing wakes up", nothing_wakes_up),
    ("it stays where it was put", stays_in_its_place),
];

const ESCAPE: u16 = 53;
const RETURN: u16 = 36;
const DOWN: u16 = 125;
const RIGHT: u16 = 124;
const LEFT: u16 = 123;
const F8: u16 = 100;

#[link(name = "ApplicationServices", kind = "framework")]
unsafe extern "C" {
    fn AXUIElementCreateApplication(pid: i32) -> *const c_void;
    fn AXUIElementCopyAttributeValue(
        element: &CFType,
        name: &CFString,
        value: *mut *const c_void,
    ) -> i32;
    fn AXUIElementSetMessagingTimeout(element: &CFType, seconds: f32) -> i32;
    fn AXValueGetValue(value: &CFType, kind: u32, into: *mut c_void) -> u8;
}

struct Element(CFRetained<CFType>);

fn owned(pointer: *const c_void) -> Option<CFRetained<CFType>> {
    // SAFETY: only for what the system has given for keeps, and every such thing is one
    // of these.
    std::ptr::NonNull::new(pointer.cast_mut().cast()).map(|it| unsafe { CFRetained::from_raw(it) })
}

impl Element {
    fn of(stage: &Stage) -> Self {
        let pid = i32::try_from(stage.pid()).expect("a process id");
        // SAFETY: any number will do, and the element is checked.
        let element = Self(owned(unsafe { AXUIElementCreateApplication(pid) }).expect("the stage"));
        // SAFETY: the element lives.
        unsafe { AXUIElementSetMessagingTimeout(&element.0, 2.0) };
        element
    }

    fn get(&self, name: &str) -> Option<CFRetained<CFType>> {
        let mut value = null();
        // SAFETY: all three outlive the call.
        unsafe { AXUIElementCopyAttributeValue(&self.0, &CFString::from_str(name), &mut value) };
        owned(value)
    }

    fn text(&self, name: &str) -> String {
        let text = self.get(name).and_then(|text| text.downcast().ok());
        text.map(|text: CFRetained<CFString>| text.to_string())
            .unwrap_or_default()
    }

    fn is(&self, name: &str) -> bool {
        let flag = self.get(name).and_then(|flag| flag.downcast().ok());
        flag.is_some_and(|flag: CFRetained<CFBoolean>| flag.as_bool())
    }

    fn number(&self, name: &str) -> Option<i64> {
        let number: CFRetained<CFNumber> = self.get(name)?.downcast().ok()?;
        number.as_i64()
    }

    fn children(&self) -> Vec<Self> {
        self.list("AXChildren")
    }

    fn list(&self, name: &str) -> Vec<Self> {
        let Some(list) = self.get(name) else {
            return Vec::new();
        };
        let Ok(list) = list.downcast::<CFArray>() else {
            return Vec::new();
        };
        // SAFETY: the system documents a list of elements.
        let list: CFRetained<CFArray<CFType>> = unsafe { CFRetained::cast_unchecked(list) };
        list.iter().map(Self).collect()
    }

    fn area(&self) -> Option<CGRect> {
        let (at, size) = (self.get("AXPosition")?, self.get("AXSize")?);
        let mut area = CGRect::default();
        // SAFETY: the numbers are those of a point and of a size, and both are written
        // where one of that kind is.
        unsafe {
            let origin: *mut CGPoint = &mut area.origin;
            let extent: *mut CGSize = &mut area.size;
            (AXValueGetValue(&at, 1, origin.cast()) != 0
                && AXValueGetValue(&size, 2, extent.cast()) != 0)
                .then_some(area)
        }
    }

    fn middle(&self) -> Place {
        let area = self.area().expect("a place on the screen");
        Place {
            x: area.origin.x + area.size.width / 2.0,
            y: area.origin.y + area.size.height / 2.0,
        }
    }
}

fn find_icon(stage: &Stage) -> Option<Element> {
    let extras = Element(Element::of(stage).get("AXExtrasMenuBar")?);
    extras.children().into_iter().next()
}

/// At first it is somewhere outside of the screen.
fn icon_of(stage: &Stage) -> Element {
    eventually("the icon", || {
        let area = find_icon(stage).and_then(|icon| icon.area());
        area.is_some_and(|area| area.origin.x > 0.0 && area.origin.y < 10.0)
    });
    sleep(Duration::from_millis(500));
    find_icon(stage).expect("the icon")
}

fn name_of(icon: &Element) -> String {
    format!("{} {}", icon.text("AXTitle"), icon.text("AXDescription"))
}

/// The rows of the menu, and none while it is closed.
fn open_rows(icon: &Element) -> Vec<Element> {
    let menu = icon.children().into_iter().next();
    let is_open = menu
        .as_ref()
        .and_then(Element::area)
        .is_some_and(|area| area.size.height > 1.0);
    if is_open && icon.is("AXSelected") {
        menu.map(|menu| menu.children()).unwrap_or_default()
    } else {
        Vec::new()
    }
}

fn open_menu(icon: &Element, button: Button) -> Vec<Element> {
    hand::click(icon.middle(), button, 1);
    wait_for_rows(icon)
}

fn wait_for_rows(icon: &Element) -> Vec<Element> {
    eventually("the menu", || !open_rows(icon).is_empty());
    open_rows(icon)
}

fn close_menu(icon: &Element) {
    tap(ESCAPE, CGEventFlags::empty());
    eventually("no menu", || open_rows(icon).is_empty());
    sleep(Duration::from_millis(300));
}

/// Where a hand would take its time.
fn press_at_once(at: Place, button: Button) {
    use objc2_core_graphics::{CGEventType as Kind, CGMouseButton};
    let (button, kinds) = match button {
        Button::Left => (
            CGMouseButton::Left,
            [Kind::LeftMouseDown, Kind::LeftMouseUp],
        ),
        Button::Right => (
            CGMouseButton::Right,
            [Kind::RightMouseDown, Kind::RightMouseUp],
        ),
    };
    let at = CGPoint { x: at.x, y: at.y };
    for kind in kinds {
        let event = CGEvent::new_mouse_event(None, kind, at, button);
        CGEvent::post(CGEventTapLocation::HIDEventTap, event.as_deref());
    }
}

fn tap(key: u16, flags: CGEventFlags) {
    for is_down in [true, false] {
        let event = CGEvent::new_keyboard_event(None, key, is_down).expect("an event");
        CGEvent::set_flags(Some(&event), flags);
        CGEvent::post(CGEventTapLocation::HIDEventTap, Some(&event));
        sleep(Duration::from_millis(50));
    }
    sleep(Duration::from_millis(200));
}

fn row<'a>(rows: &'a [Element], title: &str) -> &'a Element {
    rows.iter()
        .find(|row| row.text("AXTitle") == title)
        .unwrap_or_else(|| panic!("no {title}"))
}

fn icon_says_what_it_is() {
    let keys = rows("");
    let mut stage = open_with(&picture(2, "Myntra - one", &keys));
    let icon = icon_of(&stage);
    let area = icon.area().expect("a place");
    println!("  {:?} at {area:?}", name_of(&icon));
    assert!(name_of(&icon).contains("Myntra - one"));
    assert!(area.origin.y < 10.0 && area.size.height > 15.0);
    present(&mut stage, &picture(6, "Myntra - two", &keys));
    assert!(name_of(&icon).contains("Myntra - two"));
    assert_eq!(stage.ask("tray.place"), Ok(json!("present")));
}

fn menu_has_every_row() {
    let mut stage = open_with(&picture(2, "Myntra", &rows("⌃⌥V")));
    let icon = icon_of(&stage);
    for button in [Button::Left, Button::Right] {
        let rows = open_menu(&icon, button);
        let seen: Vec<_> = rows
            .iter()
            .map(|row| {
                let mark = row.text("AXMenuItemMarkChar");
                (row.text("AXTitle"), row.is("AXEnabled"), !mark.is_empty())
            })
            .collect();
        let expected = [
            ("Show a_b & c", true, false),
            ("Waiting", false, false),
            ("Disconnect", true, false),
            ("", false, false),
            ("Global", true, true),
            ("Direct", true, false),
            ("", false, false),
            ("More", true, false),
            ("Exit", true, false),
        ]
        .map(|(title, is_enabled, is_ticked)| (title.to_owned(), is_enabled, is_ticked));
        assert_eq!(seen, expected);
        let show = row(&rows, "Show a_b & c");
        assert_eq!(show.text("AXMenuItemCmdChar"), "V");
        // Shift, Option, Control and the absence of Command.
        assert_eq!(show.number("AXMenuItemCmdModifiers"), Some(2 | 4 | 8));
        close_menu(&icon);
    }
    let rows = open_menu(&icon, Button::Left);
    hand::click(row(&rows, "Direct").middle(), Button::Left, 1);
    expect_heard(&mut stage, &["route.china"]);
    let rows = open_menu(&icon, Button::Left);
    hand::point(row(&rows, "More").middle());
    sleep(Duration::from_secs(1));
    let below = row(&rows, "More").children().remove(0).children();
    hand::click(row(&below, "Deep").middle(), Button::Left, 1);
    expect_heard(&mut stage, &["deep"]);
    comes_back(&mut stage, || {
        let rows = open_menu(&icon, Button::Left);
        hand::click(row(&rows, "Show a_b & c").middle(), Button::Left, 1);
    });
    expect_heard(&mut stage, &["show"]);
}

/// The first time AppKit gets ready for it, and the times after that are the usual.
fn menu_is_quick() {
    let stage = open_with(&picture(2, "Myntra", &rows("")));
    let icon = icon_of(&stage);
    let at = icon.middle();
    hand::point(at);
    let times: Vec<_> = (0..6)
        .map(|_| {
            let clicked = Instant::now();
            press_at_once(at, Button::Left);
            while open_rows(&icon).is_empty() {
                assert!(clicked.elapsed() < Duration::from_secs(5), "no menu");
            }
            let took = clicked.elapsed();
            close_menu(&icon);
            took
        })
        .collect();
    println!("  {times:?} from the mouse to the menu");
    let usual = times[1..].iter().min().expect("five of them");
    assert!(*usual < Duration::from_millis(100));
}

fn old_menu_keeps_its_word() {
    let (before, after) = (rows(""), later_rows());
    let mut stage = open_with(&picture(2, "before", &before));
    let icon = icon_of(&stage);
    for (title, id, is_still_there) in CLICKS {
        present(&mut stage, &picture(2, "before", &before));
        let open = open_menu(&icon, Button::Left);
        present(&mut stage, &picture(6, "after", &after));
        assert_eq!(open_rows(&icon).len(), 9, "the menu went on as it was");
        hand::click(row(&open, title).middle(), Button::Left, 1);
        println!("  {title}");
        let expected = [id];
        expect_heard(&mut stage, &expected[..usize::from(is_still_there)]);
    }
    let rows = open_menu(&icon, Button::Left);
    assert_eq!(rows[1].text("AXTitle"), "Reconnect");
    close_menu(&icon);
}

fn numbers_move_nothing() {
    let mut stage = open_with(&picture(2, "Myntra", &rows("")));
    let icon = icon_of(&stage);
    let plain = icon.area().expect("a place").size.width;
    let mut set = |up: &str, down: &str| {
        let speed = json!({"up": up, "down": down});
        stage.ask(&format!("tray.speed {speed}")).expect("set");
        sleep(Duration::from_millis(1100));
    };
    set("0 B/s", "0 B/s");
    let first = icon.area().expect("a place");
    println!(
        "  {plain} wide without the numbers, {} with",
        first.size.width
    );
    assert!(first.size.width > plain + 20.0);
    for (up, down) in [("999 KB/s", "1.0 B/s"), ("88.8 MB/s", "111 GB/s")] {
        set(up, down);
        assert_eq!(icon.area(), Some(first), "{up} {down}");
    }
    let rows = open_menu(&icon, Button::Left);
    set("1.0 KB/s", "2.0 KB/s");
    set("3.0 KB/s", "4.0 KB/s");
    assert_eq!(open_rows(&icon).len(), rows.len());
    close_menu(&icon);
    stage.ask("tray.speed").expect("taken away");
    sleep(Duration::from_millis(1100));
    assert_eq!(icon.area().expect("a place").size.width, plain);
}

/// Control and F8 go to the icons of the menu bar, and the arrows from one to the next.
fn keyboard() {
    let mut stage = open_with(&picture(2, "Myntra", &rows("")));
    let icon = icon_of(&stage);
    tap(
        F8,
        CGEventFlags::MaskControl | CGEventFlags::MaskSecondaryFn,
    );
    sleep(Duration::from_secs(1));
    let is_there = [RIGHT, LEFT].iter().any(|&way| {
        (0..12).any(|_| {
            icon.is("AXSelected") || {
                tap(way, CGEventFlags::empty());
                false
            }
        })
    });
    assert!(is_there, "the arrows never came to the icon");
    if open_rows(&icon).is_empty() {
        tap(DOWN, CGEventFlags::empty());
    }
    let rows = wait_for_rows(&icon);
    while !row(&rows, "Exit").is("AXSelected") {
        tap(DOWN, CGEventFlags::empty());
    }
    tap(RETURN, CGEventFlags::empty());
    expect_heard(&mut stage, &["exit"]);
}

/// How long the threads behind the tray have run, and how many they are.
fn time_of_threads(pid: i32) -> (usize, u64) {
    const ALL: i32 = 6;
    const ONE: i32 = 5;
    let mut threads = [0u64; 256];
    let room = size_of_val(&threads) as i32;
    // SAFETY: the system writes no more than the size it is given.
    let written = unsafe { libc::proc_pidinfo(pid, ALL, 0, threads.as_mut_ptr().cast(), room) };
    assert!(written > 0);
    let times = threads[..written as usize / size_of::<u64>()]
        .iter()
        .filter_map(|&thread| {
            // SAFETY: numbers and letters, for which zero is a value.
            let mut told: libc::proc_threadinfo = unsafe { std::mem::zeroed() };
            let size = size_of_val(&told) as i32;
            // SAFETY: as above.
            let written =
                unsafe { libc::proc_pidinfo(pid, ONE, thread, (&raw mut told).cast(), size) };
            let name = told.pth_name.iter().take_while(|&&letter| letter != 0);
            let name: String = name.map(|&letter| letter as u8 as char).collect();
            (written == size && name == "myntra-native")
                .then_some(told.pth_user_time + told.pth_system_time)
        });
    times.fold((0, 0), |(count, sum), time| (count + 1, sum + time))
}

fn nothing_wakes_up() {
    let stage = open_with(&picture(2, "Myntra", &rows("")));
    icon_of(&stage);
    // A thread that has read a file stays around for 10 seconds.
    sleep(Duration::from_secs(12));
    let pid = i32::try_from(stage.pid()).expect("a process id");
    let before = time_of_threads(pid);
    println!("  {before:?}");
    assert!(before.0 > 0);
    sleep(Duration::from_secs(10));
    assert_eq!(time_of_threads(pid), before);
}

/// Command and the mouse move an icon past another. To the right there is the one of
/// the system for searching.
fn stays_in_its_place() {
    let shown = picture(2, "Myntra", &rows(""));
    let stage = open_with(&shown);
    let icon = icon_of(&stage);
    sleep(Duration::from_secs(1));
    let first = icon.middle();
    drag_with_command(first, 50.0);
    sleep(Duration::from_secs(1));
    let moved = icon.middle();
    drop(stage);
    sleep(Duration::from_secs(1));
    let stage = open_with(&shown);
    icon_of(&stage);
    sleep(Duration::from_secs(1));
    let back = icon_of(&stage).middle();
    println!(
        "  from {} to {}, and at {} when it was opened again",
        first.x, moved.x, back.x
    );
    assert!(moved.x > first.x + 10.0, "it did not move");
    assert!((back.x - moved.x).abs() < 2.0);
}

fn drag_with_command(from: Place, by: f64) {
    use objc2_core_graphics::{CGEventType as Kind, CGMouseButton};
    const COMMAND: u16 = 55;
    const STEPS: u8 = 25;
    let key = |is_down: bool| {
        let event = CGEvent::new_keyboard_event(None, COMMAND, is_down);
        CGEvent::post(CGEventTapLocation::HIDEventTap, event.as_deref());
        sleep(Duration::from_millis(300));
    };
    let mouse = |kind: Kind, x: f64| {
        let at = CGPoint { x, y: from.y };
        let event = CGEvent::new_mouse_event(None, kind, at, CGMouseButton::Left);
        CGEvent::set_flags(event.as_deref(), CGEventFlags::MaskCommand);
        CGEvent::post(CGEventTapLocation::HIDEventTap, event.as_deref());
        sleep(Duration::from_millis(40));
    };
    hand::point(from);
    key(true);
    mouse(Kind::LeftMouseDown, from.x);
    sleep(Duration::from_millis(500));
    for step in 1..=STEPS {
        let part = f64::from(step) / f64::from(STEPS);
        mouse(Kind::LeftMouseDragged, from.x + by * part);
    }
    sleep(Duration::from_millis(500));
    mouse(Kind::LeftMouseUp, from.x + by);
    key(false);
}
