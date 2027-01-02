use std::ffi::c_void;
use std::ptr::null_mut;
use std::thread::sleep;
use std::time::Duration;

use windows_sys::Win32::Foundation::{CloseHandle, HWND, LPARAM, LocalFree};
use windows_sys::Win32::System::Threading::{
    GetThreadDescription, OpenThread, THREAD_QUERY_LIMITED_INFORMATION,
};
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
    HKL, INPUT, INPUT_KEYBOARD, KEYEVENTF_EXTENDEDKEY, KEYEVENTF_KEYUP, KEYEVENTF_SCANCODE,
    LoadKeyboardLayoutW, MOD_ALT, MOD_CONTROL, RegisterHotKey, SendInput, UnregisterHotKey,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    EnumWindows, GetWindowThreadProcessId, IsWindowVisible, PostMessageW, SetForegroundWindow,
    WM_INPUTLANGCHANGEREQUEST,
};
use windows_sys::core::BOOL;

use super::*;
use crate::hand;
use crate::{Check, stage::eventually};

pub const CHECKS: &[Check] = &[
    ("a press is heard in time", || pressed_in_time(V, S)),
    ("a key that is held counts once", || held_counts_once(V)),
    ("nothing less and nothing more", || {
        nothing_less_and_nothing_more(V, S);
    }),
    ("the locks make no difference", locks),
    ("the others stay while one changes", || others_stay(V, S, P)),
    ("the place counts on any layout", layouts),
    ("who else has it", others),
    ("the ones of the system", of_the_system),
    ("shift and the number pad", number_pad),
    ("every key there is", every_key),
    ("with nothing to do nothing wakes up", || {
        sleeps_soundly(V, cycles_of);
    }),
];

const V: Place = place(0x0007_0019, 0x2f);
const S: Place = place(0x0007_0016, 0x1f);
const P: Place = place(0x0007_0013, 0x19);
const Q: Place = place(0x0007_0014, 0x10);
const A: Place = place(0x0007_0004, 0x1e);
const Y: Place = place(0x0007_001c, 0x15);
const SEMICOLON: Place = place(0x0007_0033, 0x27);
const F12: Place = place(0x0007_0045, 0x58);
const L: Place = place(0x0007_000f, 0x26);
const E: Place = place(0x0007_0008, 0x12);
const NUMPAD_7: Place = place(0x0007_005f, 0x47);
const CAPS_LOCK: Place = place(0x0007_0039, 0x3a);
/// The keyboard itself sends another code than the one that programs are shown.
const NUM_LOCK: Place = place(0x0007_0053, 0x45);

const PAUSE: u32 = 0x0007_0048;

const fn place(usb: u32, code: u16) -> Place {
    Place { usb, code }
}

fn send(code: u16, is_down: bool) {
    let mut input = INPUT {
        r#type: INPUT_KEYBOARD,
        ..Default::default()
    };
    let mut flags = KEYEVENTF_SCANCODE;
    if code & 0xe000 != 0 {
        flags |= KEYEVENTF_EXTENDEDKEY;
    }
    if !is_down {
        flags |= KEYEVENTF_KEYUP;
    }
    input.Anonymous.ki.wScan = code & 0xff;
    input.Anonymous.ki.dwFlags = flags;
    // SAFETY: one input, and its size.
    let sent = unsafe { SendInput(1, &input, size_of::<INPUT>() as i32) };
    assert_eq!(sent, 1, "the system took the keyboard away");
}

pub fn modifier(modifier: Modifier, is_down: bool) {
    send(
        match modifier {
            Control => 0x1d,
            Alt => 0x38,
            Shift => 0x2a,
            Modifier::Meta => 0xe05b,
        },
        is_down,
    );
    sleep(Duration::from_millis(5));
}

/// Nobody repeats what does not come from a real keyboard, so this does.
pub fn key(key: Place, modifiers: &[Modifier], time: Duration) {
    let code = match key.usb {
        PAUSE if modifiers.contains(&Control) => 0xe046,
        usb if usb == NUM_LOCK.usb => NUM_LOCK.code,
        _ => key.code,
    };
    send(code, true);
    let mut left = time;
    while left > Duration::from_millis(400) {
        sleep(Duration::from_millis(50));
        left -= Duration::from_millis(50);
        send(code, true);
    }
    sleep(left);
    send(code, false);
}

fn locks() {
    let mut stage = listening();
    apply(&mut stage, &[hotkey("view", V, USUAL)]);
    hand::raise(stage.pid());
    for lock in [CAPS_LOCK, NUM_LOCK] {
        press(lock, &[]);
        press(V, USUAL);
        assert_eq!(heard(&mut stage), ["view"]);
        press(lock, &[]);
    }
}

struct Search {
    pid: u32,
    found: HWND,
}

fn window_of(pid: u32) -> HWND {
    unsafe extern "system" fn look(window: HWND, search: LPARAM) -> BOOL {
        let mut owner = 0;
        // SAFETY: the number is the address of the search, which outlives this.
        unsafe {
            let search = &mut *(search as *mut Search);
            GetWindowThreadProcessId(window, &mut owner);
            if owner == search.pid && IsWindowVisible(window) != 0 {
                search.found = window;
            }
        }
        1
    }
    let mut search = Search {
        pid,
        found: null_mut(),
    };
    // SAFETY: the search outlives the call.
    unsafe { EnumWindows(Some(look), &raw mut search as LPARAM) };
    search.found
}

pub fn load(name: &str) -> HKL {
    let name: Vec<u16> = name.encode_utf16().chain([0]).collect();
    // SAFETY: nul-terminated, and it outlives the call.
    let layout = unsafe { LoadKeyboardLayoutW(name.as_ptr(), 0) };
    assert!(!layout.is_null());
    layout
}

pub fn switch(stage: &Stage, layout: HKL) {
    let window = window_of(stage.pid());
    // SAFETY: a window that is gone makes the calls fail, nothing worse.
    unsafe {
        SetForegroundWindow(window);
        PostMessageW(window, WM_INPUTLANGCHANGEREQUEST, 0, layout as LPARAM);
    }
    sleep(Duration::from_millis(700));
}

/// What is printed on them is from the pictures of the layouts that Microsoft shows.
fn layouts() {
    let all: [(&str, HKL, [&str; 3]); 3] = [
        ("French", load("0000040c"), ["A", "Y", "M"]),
        ("German", load("00000407"), ["Q", "Z", "Ö"]),
        ("US", load("00000409"), ["Q", "Y", ";"]),
    ];
    let mut stage = listening();
    eventually("a window", || !window_of(stage.pid()).is_null());
    hand::raise(stage.pid());
    let wanted = [
        hotkey("q", Q, USUAL),
        hotkey("y", Y, USUAL),
        hotkey("semicolon", SEMICOLON, USUAL),
    ];
    apply(&mut stage, &wanted);
    for (name, layout, labels) in all {
        switch(&stage, layout);
        for (place, id) in [(SEMICOLON, "semicolon"), (Y, "y"), (Q, "q")] {
            press(place, USUAL);
            assert_eq!(heard(&mut stage), [id], "{id} in {name}");
        }
        assert_eq!(
            [Q, Y, SEMICOLON].map(|place| label(&mut stage, place)),
            labels
        );
    }
    // What is a Q to the French is where the letter A is otherwise, and not ours.
    switch(&stage, all[0].1);
    typed(&mut stage);
    press(A, USUAL);
    assert_eq!(heard(&mut stage), [""; 0]);
    assert_eq!(
        typed(&mut stage),
        json!(["Q"]),
        "it was kept from the window"
    );
    press(Q, USUAL);
    press(A, USUAL);
    press(Q, USUAL);
    assert_eq!(heard(&mut stage), ["q", "q"]);
    assert_eq!(typed(&mut stage), json!(["Q"]));
}

fn typed(stage: &mut Stage) -> Value {
    let typed = stage.ask("shortcuts.typed");
    typed.expect("the keys that came to the window")
}

fn others() {
    let mut stage = listening();
    let wanted = hotkey("view", V, USUAL);
    // SAFETY: plain numbers, for the queue of this thread.
    unsafe {
        assert_ne!(
            RegisterHotKey(null_mut(), 1, MOD_CONTROL | MOD_ALT, 0x56),
            0
        )
    };
    assert_eq!(check(&mut stage, &wanted), "takenByApp");
    let both = [wanted.clone(), hotkey("start", S, USUAL)];
    let results = apply(&mut stage, &both);
    assert_eq!(problems(&results), [Some("takenByApp"), None]);
    assert_eq!(results[0]["osCode"], 1409);
    press(S, USUAL);
    assert_eq!(heard(&mut stage), ["start"]);
    // SAFETY: as above.
    unsafe { UnregisterHotKey(null_mut(), 1) };
    assert_eq!(check(&mut stage, &wanted), Value::Null);
    assert_eq!(problems(&apply(&mut stage, &both)), [None, None]);
    press(V, USUAL);
    assert_eq!(heard(&mut stage), ["view"]);
    // SAFETY: as above.
    unsafe {
        assert_eq!(
            RegisterHotKey(null_mut(), 1, MOD_CONTROL | MOD_ALT, 0x56),
            0
        )
    };
}

/// The documentation keeps F12 for debuggers and the Windows key for the system.
fn of_the_system() {
    let mut stage = listening();
    let meta = Modifier::Meta;
    for (place, modifiers, problem) in [
        (L, &[meta][..], json!("takenBySystem")),
        (E, &[meta], json!("takenBySystem")),
        (F12, USUAL, json!("keyNotUsable")),
        (NUMPAD_7, &[Control, Shift], json!("keyNotUsable")),
        (NUMPAD_7, USUAL, Value::Null),
        (V, USUAL, Value::Null),
    ] {
        let found = check(&mut stage, &hotkey("view", place, modifiers));
        assert_eq!(found, problem, "{place:?} with {modifiers:?}");
    }
    let results = apply(&mut stage, &[hotkey("view", E, &[meta])]);
    assert_eq!(problems(&results), [Some("takenBySystem")]);
}

/// With Num Lock off it is another key to Windows, and Shift never arrives with it.
fn number_pad() {
    let mut stage = listening();
    for (modifiers, expected) in [(USUAL, &["view"][..]), (&[Control, Shift], &[])] {
        apply(&mut stage, &[hotkey("view", NUMPAD_7, modifiers)]);
        press(NUMPAD_7, modifiers);
        assert_eq!(heard(&mut stage), [""; 0]);
        press(NUM_LOCK, &[]);
        press(NUMPAD_7, modifiers);
        assert_eq!(heard(&mut stage), expected);
        press(NUM_LOCK, &[]);
    }
}

fn every_key() {
    press(NUM_LOCK, &[]);
    every_key::try_all("kWindowsToPhysicalKey", 114, &["tab", "delete"]);
    press(NUM_LOCK, &[]);
}

#[repr(C)]
#[derive(Default)]
struct Thread {
    size: u32,
    usage: u32,
    number: u32,
    owner: u32,
    base_priority: i32,
    delta_priority: i32,
    flags: u32,
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn CreateToolhelp32Snapshot(what: u32, process: u32) -> *mut c_void;
    fn Thread32First(list: *mut c_void, into: *mut Thread) -> BOOL;
    fn Thread32Next(list: *mut c_void, into: *mut Thread) -> BOOL;
    fn QueryThreadCycleTime(thread: *mut c_void, into: *mut u64) -> BOOL;
}

/// What our threads have used of a processor, by their names.
fn cycles_of(pid: u32) -> Vec<(String, u64)> {
    const THREADS: u32 = 4;
    let mut found = Vec::new();
    let mut thread = Thread {
        size: size_of::<Thread>() as u32,
        ..Default::default()
    };
    // SAFETY: all that is written to outlives the calls and says its size, the handles
    // are checked and closed, and the name is given back.
    unsafe {
        let list = CreateToolhelp32Snapshot(THREADS, 0);
        let mut is_there = Thread32First(list, &mut thread);
        while is_there != 0 {
            let handle = if thread.owner == pid {
                OpenThread(THREAD_QUERY_LIMITED_INFORMATION, 0, thread.number)
            } else {
                null_mut()
            };
            if !handle.is_null() {
                let (mut cycles, mut name) = (0, null_mut());
                QueryThreadCycleTime(handle, &mut cycles);
                if GetThreadDescription(handle, &mut name) >= 0 {
                    let length = (0..).take_while(|&nth| *name.add(nth) != 0).count();
                    let text = String::from_utf16_lossy(std::slice::from_raw_parts(name, length));
                    LocalFree(name.cast());
                    if text.starts_with("myntra-") {
                        found.push((text, cycles));
                    }
                }
                CloseHandle(handle);
            }
            is_there = Thread32Next(list, &mut thread);
        }
        CloseHandle(list);
    }
    found
}
