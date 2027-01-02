use std::ptr::{null, null_mut};
use std::sync::mpsc::channel;
use std::thread::{JoinHandle, sleep};
use std::time::{Duration, Instant};

use serde_json::json;
use windows_sys::Win32::Foundation::{HWND, LPARAM, POINT, RECT, WPARAM};
use windows_sys::Win32::Graphics::Dwm::{DWMWA_EXTENDED_FRAME_BOUNDS, DwmGetWindowAttribute};
use windows_sys::Win32::Graphics::Gdi::{ClientToScreen, GetDC, GetPixel, ReleaseDC};
use windows_sys::Win32::System::RemoteDesktop::WTSGetActiveConsoleSessionId;
use windows_sys::Win32::System::Threading::GetCurrentThreadId;
use windows_sys::Win32::UI::HiDpi::{
    AreDpiAwarenessContextsEqual, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2,
    GetWindowDpiAwarenessContext,
};
use windows_sys::Win32::UI::Shell::{
    ABM_GETSTATE, ABM_SETSTATE, ABS_AUTOHIDE, APPBARDATA, SHAppBarMessage,
};
use windows_sys::Win32::UI::WindowsAndMessaging::*;
use windows_sys::core::BOOL;
use windows_sys::w;

use super::{SPOT, bounds, open, placement, seen, shown, snapshot, until};
use crate::hand::{self, Button, Place};
use crate::look::{Seen, windows_of};
use crate::stage::eventually;

/// The handle is a little outside of what can be seen.
pub fn grip() -> f64 {
    -4.0
}
pub const SHOWING: Duration = Duration::from_millis(100);
pub const DOUBLE_CLICK_MAXIMIZES: bool = true;

/// A window is asked from another program here, and gets this long to answer.
const PATIENCE: u32 = 10_000;

unsafe extern "system" fn collect(window: HWND, found: LPARAM) -> BOOL {
    // SAFETY: the list that `window_of` passed on.
    unsafe { (*(found as *mut Vec<HWND>)).push(window) };
    1
}

/// Also while it is hidden.
fn window_of(pid: u32) -> HWND {
    let mut found: Vec<HWND> = Vec::new();
    // SAFETY: `found` outlives the call, which is the only time `collect` runs.
    unsafe { EnumWindows(Some(collect), (&raw mut found) as LPARAM) };
    found
        .into_iter()
        .find(|&window| {
            let mut owner = 0;
            let mut class = [0u16; 64];
            // SAFETY: a window that is gone makes the calls fail, nothing worse.
            let length = unsafe {
                GetWindowThreadProcessId(window, &mut owner);
                GetClassNameW(window, class.as_mut_ptr(), class.len() as i32)
            };
            let class = String::from_utf16_lossy(&class[..length.max(0) as usize]);
            owner == pid && class == "FLUTTER_RUNNER_WIN32_WINDOW"
        })
        .expect("the window of the stage")
}

fn ask(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> Option<usize> {
    let mut answer = 0;
    // SAFETY: plain numbers, and the answer outlives the call.
    let came = unsafe {
        SendMessageTimeoutW(
            window,
            message,
            wparam,
            lparam,
            SMTO_NORMAL,
            PATIENCE,
            &mut answer,
        )
    };
    (came != 0).then_some(answer)
}

fn front() -> HWND {
    // SAFETY: has no preconditions.
    unsafe { GetForegroundWindow() }
}

/// The runner with Windows 11 on ARM never gives the keyboard to anybody.
pub fn is_in_front(pid: u32) -> Option<bool> {
    (!cfg!(target_arch = "aarch64")).then(|| front() == window_of(pid))
}

pub fn is_on_top(pid: u32) -> Option<bool> {
    // SAFETY: a window that is gone makes the call fail, nothing worse.
    let style = unsafe { GetWindowLongW(window_of(pid), GWL_EXSTYLE) };
    Some(style as u32 & WS_EX_TOPMOST != 0)
}

/// A window of our own with the keyboard, which a press of the mouse gives it.
pub struct Cover {
    window: isize,
    thread: u32,
    pumping: Option<JoinHandle<()>>,
}

pub fn cover(over: [f64; 4]) -> Option<Cover> {
    if cfg!(target_arch = "aarch64") {
        return None;
    }
    let [left, top, width, height] = over.map(|length| length as i32);
    let (sender, made) = channel();
    let pumping = std::thread::spawn(move || {
        // SAFETY: a class that Windows brings along, and a loop for what comes to it.
        unsafe {
            let window = CreateWindowExW(
                WS_EX_TOPMOST,
                w!("EDIT"),
                w!("cover"),
                WS_POPUP | WS_VISIBLE,
                left,
                top,
                width,
                height,
                null_mut(),
                null_mut(),
                null_mut(),
                null(),
            );
            let _ = sender.send((window as isize, GetCurrentThreadId()));
            let mut message = MSG::default();
            while GetMessageW(&mut message, null_mut(), 0, 0) > 0 {
                DispatchMessageW(&message);
            }
            DestroyWindow(window);
        }
    });
    let (window, thread) = made.recv().expect("a window");
    sleep(Duration::from_secs(1));
    let middle = Place {
        x: over[0] + over[2] / 2.0,
        y: over[1] + over[3] / 2.0,
    };
    hand::click(middle, Button::Left, 1);
    eventually("the cover in front", || front() as isize == window);
    Some(Cover {
        window,
        thread,
        pumping: Some(pumping),
    })
}

impl Drop for Cover {
    fn drop(&mut self) {
        // SAFETY: the thread is our own.
        unsafe { PostThreadMessageW(self.thread, WM_QUIT, 0, 0) };
        if let Some(pumping) = self.pumping.take() {
            let _ = pumping.join();
        }
    }
}

/// What a hotkey or the click on a tray brings along, and an order from here does not:
/// the leave to come to the front.
pub fn hand_over(pid: u32) {
    // SAFETY: a plain number.
    let code = unsafe { AllowSetForegroundWindow(pid) };
    assert_ne!(code, 0, "this program has nothing to hand over");
}

const LOCKED: usize = 7;
const UNLOCKED: usize = 8;

pub struct Lock(u32);

/// With the message Windows sends when it locks.
fn say(pid: u32, what: usize) {
    // SAFETY: has no preconditions.
    let session = unsafe { WTSGetActiveConsoleSessionId() };
    ask(
        window_of(pid),
        WM_WTSSESSION_CHANGE,
        what,
        session as LPARAM,
    );
}

pub fn lock(pid: u32) -> Option<Lock> {
    say(pid, LOCKED);
    Some(Lock(pid))
}

impl Drop for Lock {
    fn drop(&mut self) {
        say(self.0, UNLOCKED);
    }
}

pub fn color_at(at: Place) -> Option<[u8; 3]> {
    // SAFETY: null is the whole screen, and its context goes back.
    let color = unsafe {
        let context = GetDC(null_mut());
        let color = GetPixel(context, at.x as i32, at.y as i32);
        ReleaseDC(null_mut(), context);
        color
    };
    let [red, green, blue, _] = color.to_le_bytes();
    Some([red, green, blue])
}

pub fn close(_window: &Seen, pid: u32) {
    // SAFETY: a plain message.
    unsafe { PostMessageW(window_of(pid), WM_SYSCOMMAND, SC_CLOSE as WPARAM, 0) };
}

/// What can be seen of it, without the handles around it.
fn visible_frame(window: HWND) -> RECT {
    let mut area = RECT::default();
    // SAFETY: the structure and its size.
    unsafe {
        DwmGetWindowAttribute(
            window,
            DWMWA_EXTENDED_FRAME_BOUNDS as u32,
            (&raw mut area).cast(),
            size_of::<RECT>() as u32,
        )
    };
    area
}

fn picture_of(window: HWND) -> RECT {
    let mut area = RECT::default();
    let mut corner = POINT::default();
    // SAFETY: both structures outlive the calls.
    unsafe {
        GetClientRect(window, &mut area);
        ClientToScreen(window, &mut corner);
    }
    RECT {
        left: corner.x,
        top: corner.y,
        right: corner.x + area.right,
        bottom: corner.y + area.bottom,
    }
}

fn screen() -> (RECT, RECT) {
    let mut work = RECT::default();
    // SAFETY: the structure outlives the call.
    let whole = unsafe {
        SystemParametersInfoW(SPI_GETWORKAREA, 0, (&raw mut work).cast(), 0);
        RECT {
            left: 0,
            top: 0,
            right: GetSystemMetrics(SM_CXSCREEN),
            bottom: GetSystemMetrics(SM_CYSCREEN),
        }
    };
    (whole, work)
}

fn say_of(area: &RECT) -> String {
    let RECT {
        left,
        top,
        right,
        bottom,
    } = area;
    format!("{left},{top} to {right},{bottom}")
}

pub fn leaves_a_game_alone() {
    let mut stage = shown(&placement(SPOT));
    stage.ask("window.hide").expect("hide");
    let (whole, _) = screen();
    let all = [0.0, 0.0, whole.right.into(), whole.bottom.into()];
    let Some(game) = cover(all) else {
        println!("  nobody can have the keyboard here");
        return;
    };
    // Windows would let it, so nothing but the window itself is in the way.
    hand_over(stage.pid());
    for _ in 0..20 {
        stage.ask("window.wantFocus").expect("the focus");
        sleep(Duration::from_millis(50));
        assert_eq!(front() as isize, game.window, "the game lost the keyboard");
    }
    // The same order as soon as it is there brings it up as ever.
    drop(game);
    stage.ask("window.show").expect("show");
    until(&mut stage, "focused", |now| now["focused"] == true);
}

fn taskbar(state: Option<u32>) -> u32 {
    let mut bar = APPBARDATA {
        cbSize: size_of::<APPBARDATA>() as u32,
        ..Default::default()
    };
    // SAFETY: the structure says its own size and outlives the calls.
    unsafe {
        bar.hWnd = FindWindowW(w!("Shell_TrayWnd"), null());
        if let Some(state) = state {
            bar.lParam = state as LPARAM;
            SHAppBarMessage(ABM_SETSTATE, &mut bar);
        }
        SHAppBarMessage(ABM_GETSTATE, &mut bar) as u32
    }
}

pub fn leaves_the_taskbar() {
    let mut stage = shown(&placement(SPOT));
    let window = window_of(stage.pid());
    let mut maximized = || {
        stage.ask("window.toggleMaximized").expect("maximize");
        sleep(Duration::from_secs(1));
        let areas = (visible_frame(window), picture_of(window));
        stage.ask("window.toggleMaximized").expect("restore");
        sleep(Duration::from_secs(1));
        areas
    };
    let (_, work) = screen();
    let (frame, picture) = maximized();
    println!(
        "  free is {}, the frame {}, the picture {}",
        say_of(&work),
        say_of(&frame),
        say_of(&picture)
    );
    let corners = |area: &RECT| [area.left, area.top, area.right, area.bottom];
    assert_eq!(corners(&picture), corners(&work));

    let before = taskbar(None);
    let hidden = taskbar(Some(ABS_AUTOHIDE));
    if hidden & ABS_AUTOHIDE == 0 {
        println!("  the taskbar does not hide here");
        return;
    }
    sleep(Duration::from_secs(3));
    let (whole, work) = screen();
    let (_, picture) = maximized();
    println!(
        "  hidden taskbar: free is {}, the picture {}",
        say_of(&work),
        say_of(&picture)
    );
    taskbar(Some(before));
    sleep(Duration::from_secs(2));
    assert!(
        picture.bottom < whole.bottom,
        "nothing is left to reach it by"
    );
    assert!(picture.bottom >= whole.bottom - 4);
}

pub fn parts_of_the_frame() {
    let mut stage = shown(&placement(SPOT));
    let bar = json!({
        "holes": [[0.0, 0.0, 60.0, 40.0]],
        "maximizeButton": [200.0, 0.0, 46.0, 40.0],
    });
    stage
        .ask(&format!("window.titleBar {bar}"))
        .expect("the bar");
    let window = window_of(stage.pid());
    let picture = picture_of(window);
    let part = |x: i32, y: i32| {
        let (x, y) = (picture.left + x, picture.top + y);
        let at = (y as u16 as LPARAM) << 16 | x as u16 as LPARAM;
        ask(window, WM_NCHITTEST, 0, at).map(|part| part as u32)
    };
    let width = picture.right - picture.left;
    let height = picture.bottom - picture.top;
    let expected = [
        ("the bar", part(130, 20), HTCAPTION),
        ("a hole", part(20, 20), HTCLIENT),
        ("a hole at the edge", part(20, 1), HTCLIENT),
        ("the button", part(220, 20), HTMAXBUTTON),
        ("the button at the edge", part(220, 1), HTMAXBUTTON),
        ("the top", part(130, 2), HTTOP),
        ("the right corner", part(width - 2, 2), HTTOPRIGHT),
        ("the picture", part(130, 200), HTCLIENT),
        ("the left edge", part(-3, 200), HTLEFT),
        ("the right edge", part(width + 2, 200), HTRIGHT),
        ("the bottom", part(130, height + 2), HTBOTTOM),
    ];
    for (name, came, wanted) in expected {
        assert_eq!(came, Some(wanted), "{name}");
    }

    // The mouse stays over the button: Windows 11 offers its layouts, and a press
    // maximizes.
    let button = Place {
        x: f64::from(picture.left + 223),
        y: f64::from(picture.top + 20),
    };
    let before = windows_on_screen();
    hand::point(button);
    sleep(Duration::from_secs(2));
    let new: Vec<_> = windows_on_screen()
        .into_iter()
        .filter(|name| !before.contains(name))
        .collect();
    println!("  came up over the button: {new:?}");
    hand::click(button, Button::Left, 1);
    until(&mut stage, "maximized", |now| now["maximized"] == true);
}

fn windows_on_screen() -> Vec<String> {
    let mut found: Vec<HWND> = Vec::new();
    // SAFETY: as in `window_of`.
    unsafe { EnumWindows(Some(collect), (&raw mut found) as LPARAM) };
    found
        .into_iter()
        // SAFETY: a window that is gone makes the call fail, nothing worse.
        .filter(|&window| unsafe { IsWindowVisible(window) } != 0)
        .map(|window| {
            let mut class = [0u16; 64];
            // SAFETY: as above.
            let length = unsafe { GetClassNameW(window, class.as_mut_ptr(), 64) };
            String::from_utf16_lossy(&class[..length.max(0) as usize])
        })
        .collect()
}

pub fn top_edge() {
    let mut stage = shown(&placement(SPOT));
    let before = bounds(&snapshot(&mut stage));
    let window = seen(&stage);
    let from = Place {
        x: window.left + window.width / 2.0,
        y: window.top + 3.0,
    };
    hand::drag(
        from,
        Place {
            x: from.x,
            y: from.y - 50.0,
        },
    );
    let after = bounds(&snapshot(&mut stage));
    println!("  {before:?} to {after:?}");
    assert!((after[3] - before[3] - 50.0).abs() <= 5.0);
    assert!((after[1] + after[3] - before[1] - before[3]).abs() <= 1.0);
}

fn has_menu() -> bool {
    windows_on_screen().iter().any(|class| class == "#32768")
}

pub fn window_menu() {
    let mut stage = shown(&placement(SPOT));
    let bar = super::middle_of_the_bar(&seen(&stage));
    hand::click(bar, Button::Right, 1);
    eventually("the menu", has_menu);
    // SAFETY: the menu is closed by the thread it belongs to.
    unsafe { PostMessageW(window_of(stage.pid()), WM_CANCELMODE, 0, 0) };
    eventually("no menu", || !has_menu());
    // Alt and space, as it reaches the picture that has the keyboard.
    let window = window_of(stage.pid());
    // SAFETY: plain messages to a window of our own stage.
    unsafe {
        let view = GetWindow(window, GW_CHILD);
        PostMessageW(view, WM_SYSKEYDOWN, 0x20, 0x2039_0001);
    }
    eventually("the menu by keyboard", has_menu);
    // SAFETY: as above.
    unsafe { PostMessageW(window, WM_CANCELMODE, 0, 0) };
    eventually("no menu", || !has_menu());
    assert_eq!(snapshot(&mut stage)["visible"], true);
}

pub fn hidden_change() {
    let mut stage = shown(&placement(SPOT));
    let before = seen(&stage);
    stage.ask("window.hide").expect("hide");
    let flags = SWP_NOZORDER | SWP_NOACTIVATE;
    // SAFETY: plain numbers.
    unsafe { SetWindowPos(window_of(stage.pid()), null_mut(), 5, 5, 900, 450, flags) };
    sleep(Duration::from_millis(700));
    stage.ask("window.show").expect("show");
    sleep(Duration::from_millis(700));
    assert_eq!(seen(&stage), before);
    let saved = stage.ask("window.placement").expect("the place");
    assert_eq!(saved["width"], SPOT[2], "{saved}");
}

const CLOSES_APP: LPARAM = ENDSESSION_CLOSEAPP as LPARAM;

pub fn shutdown() {
    let mut stage = shown(&placement(SPOT));
    let window = window_of(stage.pid());
    stage
        .ask(r#"window.listen {"leave":true,"after":600}"#)
        .expect("listen");
    assert_eq!(ask(window, WM_QUERYENDSESSION, 0, 0), Some(1));
    let asked = stage.event("window.quitAsked", Duration::from_secs(3));
    assert_eq!(asked["reason"], "session");
    // Called off, and everything is as it was.
    ask(window, WM_ENDSESSION, 0, 0);
    sleep(Duration::from_secs(1));
    assert_eq!(snapshot(&mut stage)["visible"], true);

    assert_eq!(ask(window, WM_QUERYENDSESSION, 0, 0), Some(1));
    let start = Instant::now();
    ask(window, WM_ENDSESSION, 1, 0);
    let waited = start.elapsed();
    println!(
        "  Windows waited {} ms for the settings",
        waited.as_millis()
    );
    assert!((300..1500).contains(&waited.as_millis()));
    stage.event("window.answered", Duration::from_secs(1));
    stage.event("window.answered", Duration::from_secs(1));
    // There is only one at a time.
    drop(stage);

    // An interface that hangs does not hold it up for longer than this.
    let mut stage = shown(&placement(SPOT));
    let window = window_of(stage.pid());
    stage.ask("window.listen").expect("listen");
    ask(window, WM_QUERYENDSESSION, 0, 0);
    let start = Instant::now();
    ask(window, WM_ENDSESSION, 1, 0);
    let waited = start.elapsed().as_millis();
    println!("  and {waited} ms for an answer that never came");
    assert!((1800..3000).contains(&waited));
}

#[link(name = "rstrtmgr")]
unsafe extern "system" {
    fn RmStartSession(session: *mut u32, flags: u32, key: *mut u16) -> u32;
    fn RmRegisterResources(
        session: u32,
        files: u32,
        names: *const *const u16,
        programs: u32,
        program_list: *const core::ffi::c_void,
        services: u32,
        service_list: *const *const u16,
    ) -> u32;
    fn RmShutdown(session: u32, flags: u32, tell: *const core::ffi::c_void) -> u32;
    fn RmEndSession(session: u32) -> u32;
}

/// With the part of Windows that installers use for it.
pub fn installer() {
    let mut stage = shown(&placement(SPOT));
    stage
        .ask(r#"window.listen {"leave":true,"after":500}"#)
        .expect("listen");
    let program = std::env::var("STAGE_APP")
        .expect("the stage")
        .replace('/', "\\");
    let program: Vec<u16> = program.encode_utf16().chain([0]).collect();
    let mut session = 0;
    let mut key = [0u16; 33];
    let start = Instant::now();
    // SAFETY: the key has the length Windows asks for, and the list one name.
    let codes = unsafe {
        let started = RmStartSession(&mut session, 0, key.as_mut_ptr());
        let names = [program.as_ptr()];
        let known = RmRegisterResources(session, 1, names.as_ptr(), 0, null(), 0, null());
        (started, known)
    };
    assert_eq!(codes, (0, 0));
    let asking = std::thread::spawn(move || {
        // SAFETY: the session from above, and nobody to tell how far it is.
        let code = unsafe { RmShutdown(session, 0, null()) };
        (code, Instant::now())
    });
    let asked = stage.event("window.quitAsked", Duration::from_secs(20));
    assert_eq!(asked["reason"], "installer");
    stage.event("window.answered", Duration::from_secs(5));
    // The app ends the program itself, after it has put everything away.
    stage.tell("quit");
    let has_left = stage.has_left(Duration::from_secs(25));
    let (code, end) = asking.join().expect("the answer of Windows");
    // SAFETY: as above.
    unsafe { RmEndSession(session) };
    println!("  {code} after {} ms", (end - start).as_millis());
    assert!(has_left);
    assert_eq!(code, 0);
    let closed = stage.heard("window.closeAsked");
    assert!(!closed, "the message of the installer passed for the user");

    // One that only asks the same way and is then called off.
    let mut stage = shown(&placement(SPOT));
    stage.ask("window.listen").expect("listen");
    let window = window_of(stage.pid());
    assert_eq!(ask(window, WM_QUERYENDSESSION, 0, CLOSES_APP), Some(1));
    ask(window, WM_ENDSESSION, 0, CLOSES_APP);
    sleep(Duration::from_millis(500));
    close(&seen(&stage), stage.pid());
    stage.event("window.closeAsked", Duration::from_secs(3));
}

pub fn runner() {
    let stage = open(&json!({}));
    sleep(Duration::from_secs(1));
    assert!(
        windows_of(stage.pid()).is_empty(),
        "the window shows itself"
    );
    let window = window_of(stage.pid());
    // SAFETY: a window that is gone makes the calls fail, nothing worse.
    let is_sharp = unsafe {
        AreDpiAwarenessContextsEqual(
            GetWindowDpiAwarenessContext(window),
            DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2,
        )
    };
    assert_ne!(is_sharp, 0, "the manifest is not there");
    ask(window, WM_FONTCHANGE, 0, 0).expect("new fonts are read");
    let mut stage = stage;
    snapshot(&mut stage);
}
