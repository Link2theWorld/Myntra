use std::ffi::c_void;
use std::ptr::null_mut;
use std::thread::sleep;
use std::time::Duration;

use objc2_core_foundation::{CFArray, CFDictionary, CFRetained, CFString, CFType};
use objc2_core_graphics::{
    CGEvent, CGEventField, CGEventFlags, CGEventSource, CGEventSourceStateID, CGEventTapLocation,
};

use super::*;
use crate::Check;

pub const CHECKS: &[Check] = &[
    ("a press is heard in time", || pressed_in_time(V, S)),
    ("a key that is held counts once", || held_counts_once(V)),
    ("the window comes and goes with it", || turns_the_window(V)),
    ("nothing less and nothing more", || {
        nothing_less_and_nothing_more(V, S);
    }),
    ("caps lock makes no difference", caps_lock),
    ("the others stay while one changes", || others_stay(V, S, P)),
    ("the place counts on any layout", layouts),
    ("who else has it", others),
    ("the ones of the system", of_the_system),
    ("with option alone", option_alone),
    ("every key there is", every_key),
    ("with nothing to do nothing wakes up", || {
        sleeps_soundly(V, time_of_threads);
    }),
];

const V: Place = place(0x0007_0019, 0x09);
const S: Place = place(0x0007_0016, 0x01);
const P: Place = place(0x0007_0013, 0x23);
const Q: Place = place(0x0007_0014, 0x0c);
const Y: Place = place(0x0007_001c, 0x10);
const SEMICOLON: Place = place(0x0007_0033, 0x29);
const SPACE: Place = place(0x0007_002c, 0x31);
const DIGIT_3: Place = place(0x0007_0020, 0x14);

const fn place(usb: u32, code: u16) -> Place {
    Place { usb, code }
}

fn flags(modifiers: &[Modifier]) -> CGEventFlags {
    modifiers
        .iter()
        .fold(CGEventFlags::empty(), |flags, modifier| {
            flags
                | match modifier {
                    Control => CGEventFlags::MaskControl,
                    Alt => CGEventFlags::MaskAlternate,
                    Shift => CGEventFlags::MaskShift,
                    Modifier::Meta => CGEventFlags::MaskCommand,
                }
        })
}

fn send(code: u16, is_down: bool, flags: CGEventFlags, is_repeat: bool) {
    // Some keys bring flags of their own, and are not themselves without them. Another
    // source would still have those of the key before.
    let source = CGEventSource::new(CGEventSourceStateID::Private);
    let event = CGEvent::new_keyboard_event(source.as_deref(), code, is_down).expect("an event");
    let of_keys = CGEventFlags::MaskSecondaryFn | CGEventFlags::MaskNumericPad;
    let own = CGEvent::flags(Some(&event)) & of_keys;
    CGEvent::set_flags(Some(&event), own | flags);
    let field = CGEventField::KeyboardEventAutorepeat;
    CGEvent::set_integer_value_field(Some(&event), field, is_repeat.into());
    CGEvent::post(CGEventTapLocation::HIDEventTap, Some(&event));
}

pub fn modifier(modifier: Modifier, is_down: bool) {
    let code = match modifier {
        Control => 0x3b,
        Alt => 0x3a,
        Shift => 0x38,
        Modifier::Meta => 0x37,
    };
    let flags = if is_down {
        flags(&[modifier])
    } else {
        CGEventFlags::empty()
    };
    send(code, is_down, flags, false);
    sleep(Duration::from_millis(10));
}

pub fn key(key: Place, modifiers: &[Modifier], time: Duration) {
    key_with(key, flags(modifiers), time);
}

/// The system repeats only what comes from a real keyboard, so this does.
fn key_with(key: Place, flags: CGEventFlags, time: Duration) {
    send(key.code, true, flags, false);
    let mut left = time;
    while left > Duration::from_millis(400) {
        sleep(Duration::from_millis(50));
        left -= Duration::from_millis(50);
        send(key.code, true, flags, true);
    }
    sleep(left);
    send(key.code, false, flags, false);
}

fn caps_lock() {
    let mut stage = listening();
    apply(&mut stage, &[hotkey("view", V, USUAL)]);
    let with_caps = flags(USUAL) | CGEventFlags::MaskAlphaShift;
    key_with(V, with_caps, Duration::from_millis(50));
    assert_eq!(heard(&mut stage), ["view"]);
}

#[link(name = "Carbon", kind = "framework")]
unsafe extern "C" {
    static kTISPropertyInputSourceID: &'static CFString;
    fn TISCreateInputSourceList(which: *const c_void, with_all: u8) -> *mut CFArray;
    fn TISEnableInputSource(source: *const CFType) -> i32;
    fn TISSelectInputSource(source: *const CFType) -> i32;
    fn GetEventDispatcherTarget() -> *mut c_void;
    fn RegisterEventHotKey(
        key: u32,
        modifiers: u32,
        id: HotKeyId,
        target: *mut c_void,
        options: u32,
        registered: *mut *mut c_void,
    ) -> i32;
    fn UnregisterEventHotKey(registered: *mut c_void) -> i32;
}

#[repr(C)]
struct HotKeyId(u32, u32);

fn use_layout(name: &str) {
    let id = CFString::from_str(&format!("com.apple.keylayout.{name}"));
    // SAFETY: on the main thread, as HIToolbox wants it. The list is ours to release,
    // and the source lives as long as the list.
    unsafe {
        let which: CFRetained<CFDictionary<CFString, CFString>> =
            CFDictionary::from_slices(&[kTISPropertyInputSourceID], &[&*id]);
        let found = TISCreateInputSourceList(CFRetained::as_ptr(&which).as_ptr().cast(), 1);
        let found = CFRetained::from_raw(std::ptr::NonNull::new(found).expect("a list"));
        let found: CFRetained<CFArray<CFType>> = CFRetained::cast_unchecked(found);
        let source = found.get(0).expect("the layout");
        let source = CFRetained::as_ptr(&source).as_ptr();
        TISEnableInputSource(source);
        assert_eq!(TISSelectInputSource(source), 0);
    }
    sleep(Duration::from_secs(1));
}

/// What is printed on them is from the pictures of the layouts that Apple shows.
fn layouts() {
    let mut stage = listening();
    let wanted = [
        hotkey("q", Q, USUAL),
        hotkey("y", Y, USUAL),
        hotkey("semicolon", SEMICOLON, USUAL),
    ];
    apply(&mut stage, &wanted);
    for (name, labels) in [
        ("French", ["A", "Y", "M"]),
        ("German", ["Q", "Z", "Ö"]),
        ("US", ["Q", "Y", ";"]),
    ] {
        use_layout(name);
        assert_eq!(
            [Q, Y, SEMICOLON].map(|place| label(&mut stage, place)),
            labels
        );
        for (place, id) in [(Q, "q"), (Y, "y"), (SEMICOLON, "semicolon")] {
            press(place, USUAL);
            assert_eq!(heard(&mut stage), [id], "on {name}");
        }
    }
}

/// A hotkey of this program, which to the stage is another one.
struct Holder(*mut c_void);

impl Holder {
    fn take(place: Place, options: u32) -> Self {
        const CONTROL_AND_OPTION: u32 = 1 << 12 | 1 << 11;
        let mut registered = null_mut();
        // SAFETY: on the main thread, and the place for the answer outlives the call.
        let status = unsafe {
            RegisterEventHotKey(
                place.code.into(),
                CONTROL_AND_OPTION,
                HotKeyId(1, 1),
                GetEventDispatcherTarget(),
                options,
                &mut registered,
            )
        };
        assert_eq!(status, 0);
        Self(registered)
    }
}

impl Drop for Holder {
    fn drop(&mut self) {
        // SAFETY: as above, and it is given back once.
        unsafe { UnregisterEventHotKey(self.0) };
    }
}

const SHARED: u32 = 0;
const EXCLUSIVE: u32 = 1;

fn others() {
    let mut stage = listening();
    let wanted = [hotkey("view", V, USUAL)];
    let holder = Holder::take(V, EXCLUSIVE);
    assert_eq!(check(&mut stage, &wanted[0]), "takenByApp");
    assert_eq!(problems(&apply(&mut stage, &wanted)), [Some("takenByApp")]);
    drop(holder);
    assert_eq!(check(&mut stage, &wanted[0]), Value::Null);
    let _holder = Holder::take(V, SHARED);
    assert_eq!(check(&mut stage, &wanted[0]), Value::Null);
    assert_eq!(problems(&apply(&mut stage, &wanted)), [None]);
    press(V, USUAL);
    assert_eq!(heard(&mut stage), ["view"]);
}

fn of_the_system() {
    let mut stage = listening();
    let meta = Modifier::Meta;
    for (place, modifiers, is_taken) in [
        (SPACE, &[meta][..], true),
        (DIGIT_3, &[meta, Shift], true),
        (DIGIT_3, &[meta, Shift, Alt], false),
        (V, USUAL, false),
    ] {
        let found = check(&mut stage, &hotkey("view", place, modifiers));
        let expected = if is_taken {
            json!("takenBySystem")
        } else {
            Value::Null
        };
        assert_eq!(found, expected, "{place:?} with {modifiers:?}");
        let results = apply(&mut stage, &[hotkey("view", place, modifiers)]);
        assert_eq!(results[0]["problem"], expected);
    }
}

/// The first version of macOS 15 would not let anybody have these.
fn option_alone() {
    let mut stage = listening();
    for modifiers in [&[Alt][..], &[Alt, Shift]] {
        let results = apply(&mut stage, &[hotkey("view", V, modifiers)]);
        assert_eq!(problems(&results), [None]);
        press(V, modifiers);
        assert_eq!(heard(&mut stage), ["view"]);
    }
    let results = apply(&mut stage, &[hotkey("view", V, &[Shift])]);
    assert_eq!(problems(&results), [Some("needsModifier")]);
}

fn every_key() {
    every_key::try_all("kMacOsToPhysicalKey", 100, &[]);
}

fn time_of_threads(pid: u32) -> Vec<(String, u64)> {
    const ALL: i32 = 6;
    const ONE: i32 = 5;
    let pid = i32::try_from(pid).expect("a process id");
    let mut threads = [0u64; 256];
    let room = size_of_val(&threads) as i32;
    // SAFETY: the system writes no more than the size it is given.
    let written = unsafe { libc::proc_pidinfo(pid, ALL, 0, threads.as_mut_ptr().cast(), room) };
    let count = usize::try_from(written).expect("the threads") / size_of::<u64>();
    threads[..count]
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
            (written == size && name.starts_with("myntra-"))
                .then_some((name, told.pth_user_time + told.pth_system_time))
        })
        .collect()
}
