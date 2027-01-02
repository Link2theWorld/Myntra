use std::ptr::{null, null_mut};
use std::thread::sleep;
use std::time::{Duration, Instant};

use serde_json::json;
use windows_sys::Win32::Foundation::{CloseHandle, HWND, LPARAM, LocalFree, POINT, RECT};
use windows_sys::Win32::Graphics::Gdi::{GetDC, GetPixel, ReleaseDC};
use windows_sys::Win32::System::Registry::{
    HKEY, HKEY_CURRENT_USER, KEY_READ, REG_DWORD, RRF_RT_REG_DWORD, RRF_RT_REG_SZ, RegCloseKey,
    RegEnumKeyExW, RegGetValueW, RegOpenKeyExW, RegSetKeyValueW,
};
use windows_sys::Win32::System::Threading::{
    GetThreadDescription, OpenProcess, OpenThread, PROCESS_SUSPEND_RESUME, PROCESS_TERMINATE,
    THREAD_QUERY_LIMITED_INFORMATION, TerminateProcess,
};
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
    INPUT, INPUT_KEYBOARD, INPUT_MOUSE, KEYEVENTF_KEYUP, MOUSEEVENTF_RIGHTDOWN,
    MOUSEEVENTF_RIGHTUP, SendInput, VK_APPS, VK_ESCAPE, VK_LWIN, VK_RETURN, VK_RIGHT,
};
use windows_sys::Win32::UI::Shell::{
    NIM_DELETE, NOTIFYICONDATAW, NOTIFYICONIDENTIFIER, Shell_NotifyIconGetRect, Shell_NotifyIconW,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    FindWindowExW, GetMenuItemCount, GetMenuItemRect, GetMenuState, GetMenuStringW,
    GetWindowThreadProcessId, HMENU, HWND_BROADCAST, IsWindowVisible, MF_BYPOSITION, MF_CHECKED,
    MF_GRAYED, MF_SEPARATOR, MN_GETHMENU, PBT_APMRESUMEAUTOMATIC, PostMessageW, SMTO_ABORTIFHUNG,
    SendMessageTimeoutW, SendMessageW, WM_APP, WM_CANCELMODE, WM_CONTEXTMENU, WM_POWERBROADCAST,
    WM_SETTINGCHANGE,
};

use super::*;
use crate::Check;
use crate::hand::{self, Button, Place};
use crate::look::windows_of;
use crate::stage::eventually;

pub const CHECKS: &[Check] = &[
    ("the icon says what it is", icon_has_its_text),
    ("a click shows the window, a double one too", clicks),
    ("the menu has every row", menu_has_every_row),
    (
        "a menu that is open means what it shows",
        old_menu_keeps_its_word,
    ),
    ("the menu opens while the interface is busy", busy_interface),
    ("the keyboard reaches it", keyboard),
    ("the menu is dark where apps are", dark_menu),
    ("it is back when Explorer is", explorer_starts_again),
    ("it is back after a sleep", wakes_up),
    ("nobody waits for Explorer", explorer_hangs),
    ("with nothing to do nothing wakes up", nothing_wakes_up),
    ("nothing is left behind", leaves_nothing),
];

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

fn window_of_tray(stage: &Stage) -> Option<HWND> {
    let class = wide("MyntraNativeTray");
    let mut window = null_mut();
    loop {
        // SAFETY: the name is nul-terminated, and a window that is gone ends the search.
        let owner = unsafe {
            window = FindWindowExW(null_mut(), window, class.as_ptr(), null());
            let mut owner = 0;
            GetWindowThreadProcessId(window, &mut owner);
            owner
        };
        if window.is_null() {
            return None;
        }
        if owner == stage.pid() {
            return Some(window);
        }
    }
}

/// From Explorer, and nothing when it knows of no such icon.
fn icon_of(stage: &Stage) -> Option<Place> {
    let icon = NOTIFYICONIDENTIFIER {
        cbSize: size_of::<NOTIFYICONIDENTIFIER>() as u32,
        hWnd: window_of_tray(stage)?,
        uID: 1,
        ..Default::default()
    };
    let mut area = RECT::default();
    // SAFETY: both outlive the call, and the first says its own size.
    let status = unsafe { Shell_NotifyIconGetRect(&icon, &mut area) };
    (status == 0).then_some(middle(&area))
}

fn middle(area: &RECT) -> Place {
    Place {
        x: f64::from(area.left + area.right) / 2.0,
        y: f64::from(area.top + area.bottom) / 2.0,
    }
}

/// Windows puts a new icon behind the little arrow until the user takes it out. Newer
/// versions remember that for the program, and older ones can show all.
fn take_out(stage: &Stage) {
    let path = r"Control Panel\NotifyIconSettings";
    let all = (
        r"Software\Microsoft\Windows\CurrentVersion\Explorer",
        "EnableAutoTray",
    );
    if keys_below(path).is_empty() && number_value(all.0, all.1) != Some(0) {
        set_number(all.0, all.1, 0);
        restart_explorer();
    }
    eventually("the icon", || icon_of(stage).is_some());
    let mut promoted = false;
    for _ in 0..30 {
        for name in keys_below(path) {
            let entry = format!(r"{path}\{name}");
            let program = text_value(&entry, "ExecutablePath").unwrap_or_default();
            if program.ends_with("myntra_stage.exe") {
                set_number(&entry, "IsPromoted", 1);
                promoted = true;
            }
        }
        if promoted || keys_below(path).is_empty() {
            break;
        }
        sleep(Duration::from_millis(100));
    }
    sleep(Duration::from_secs(if promoted { 4 } else { 1 }));
}

fn keys_below(path: &str) -> Vec<String> {
    let path = wide(path);
    let mut key: HKEY = null_mut();
    let mut names = Vec::new();
    // SAFETY: the buffers outlive the calls, and the length is that of the buffer.
    unsafe {
        if RegOpenKeyExW(HKEY_CURRENT_USER, path.as_ptr(), 0, KEY_READ, &mut key) != 0 {
            return names;
        }
        loop {
            let mut name = [0u16; 256];
            let mut length = name.len() as u32;
            let (none, class) = (null_mut(), null_mut());
            let nth = names.len() as u32;
            let status = RegEnumKeyExW(
                key,
                nth,
                name.as_mut_ptr(),
                &mut length,
                null(),
                none,
                class,
                null_mut(),
            );
            if status != 0 {
                break;
            }
            names.push(String::from_utf16_lossy(&name[..length as usize]));
        }
        RegCloseKey(key);
    }
    names
}

fn text_value(path: &str, name: &str) -> Option<String> {
    let (path, name) = (wide(path), wide(name));
    let mut text = [0u16; 512];
    let mut size = size_of_val(&text) as u32;
    // SAFETY: the buffer outlives the call, and its size is the one given.
    let status = unsafe {
        let into = text.as_mut_ptr().cast();
        let kind = RRF_RT_REG_SZ;
        RegGetValueW(
            HKEY_CURRENT_USER,
            path.as_ptr(),
            name.as_ptr(),
            kind,
            null_mut(),
            into,
            &mut size,
        )
    };
    let end = text.iter().position(|&unit| unit == 0)?;
    (status == 0).then(|| String::from_utf16_lossy(&text[..end]))
}

fn number_value(path: &str, name: &str) -> Option<u32> {
    let (path, name) = (wide(path), wide(name));
    let mut number = 0u32;
    let mut size = size_of::<u32>() as u32;
    // SAFETY: as above.
    let status = unsafe {
        let into = (&raw mut number).cast();
        let kind = RRF_RT_REG_DWORD;
        RegGetValueW(
            HKEY_CURRENT_USER,
            path.as_ptr(),
            name.as_ptr(),
            kind,
            null_mut(),
            into,
            &mut size,
        )
    };
    (status == 0).then_some(number)
}

fn set_number(path: &str, name: &str, number: u32) {
    let (path, name) = (wide(path), wide(name));
    // SAFETY: the number outlives the call, and its size is the one given.
    let status = unsafe {
        let from = (&raw const number).cast();
        RegSetKeyValueW(
            HKEY_CURRENT_USER,
            path.as_ptr(),
            name.as_ptr(),
            REG_DWORD,
            from,
            4,
        )
    };
    assert_eq!(status, 0);
}

/// What a screen reader finds in the taskbar. Before Windows 11 the icons are not in
/// the newer of the two interfaces for it.
fn names_in_the_taskbar() -> String {
    let script = r#"
        Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
        $root = [Windows.Automation.AutomationElement]::RootElement
        $all = [Windows.Automation.Condition]::TrueCondition
        $root.FindAll('Children', $all) | Where-Object { $_.Current.ClassName -like '*TrayWnd*' -or
            $_.Current.ClassName -like '*Overflow*' } | ForEach-Object {
            $_.FindAll('Descendants', $all) | ForEach-Object { $_.Current.Name } }
        [Icons]::Names(0)"#;
    powershell(&format!("{ICONS}{script}"))
}

fn focused_name() -> String {
    let script = "
        Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
        [Windows.Automation.AutomationElement]::FocusedElement.Current.Name
        [Icons]::Names(4)";
    powershell(&format!("{ICONS}{script}"))
}

/// The names of the icons that have all these states. 4 is the focus.
const ICONS: &str = r#"
    Add-Type -ReferencedAssemblies Accessibility -TypeDefinition @'
    using System;
    using System.Collections.Generic;
    using System.Runtime.InteropServices;
    using Accessibility;
    public static class Icons {
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string kind, string name);
        [DllImport("oleacc.dll", PreserveSig = false)]
        static extern void AccessibleObjectFromWindow(IntPtr window, uint part, ref Guid kind,
            [MarshalAs(UnmanagedType.Interface)] out IAccessible found);
        public static List<string> Names(int states) {
            var names = new List<string>();
            var window = IntPtr.Zero;
            foreach (var kind in new[] { "Shell_TrayWnd", "TrayNotifyWnd", "SysPager", "ToolbarWindow32" }) {
                window = FindWindowEx(window, IntPtr.Zero, kind, null);
                if (window == IntPtr.Zero) return names;
            }
            var wanted = typeof(IAccessible).GUID;
            IAccessible bar;
            AccessibleObjectFromWindow(window, 0xfffffffc, ref wanted, out bar);
            for (int nth = 1; nth <= bar.accChildCount; nth++)
                if (((int)bar.get_accState(nth) & states) == states) names.Add(bar.get_accName(nth));
            return names;
        }
    }
'@
"#;

fn powershell(script: &str) -> String {
    let output = std::process::Command::new("powershell")
        .args(["-NoProfile", "-NonInteractive", "-Command", script])
        .output()
        .expect("powershell");
    String::from_utf8_lossy(&output.stdout).into_owned()
}

struct Menu {
    window: HWND,
    menu: HMENU,
}

#[derive(Debug, PartialEq)]
struct Row {
    text: String,
    enabled: bool,
    ticked: bool,
    line: bool,
}

/// The one on the screen, whoever's it is.
fn open_menu() -> Option<Menu> {
    let class = wide("#32768");
    // SAFETY: the name is nul-terminated, and a window that is gone answers 0.
    unsafe {
        let window = FindWindowExW(null_mut(), null_mut(), class.as_ptr(), null());
        if window.is_null() || IsWindowVisible(window) == 0 {
            return None;
        }
        let menu = SendMessageW(window, MN_GETHMENU, 0, 0) as HMENU;
        (!menu.is_null()).then_some(Menu { window, menu })
    }
}

impl Menu {
    fn rows(&self) -> Vec<Row> {
        // SAFETY: a menu that is gone makes the calls fail, nothing worse, and the
        // length is that of the buffer.
        unsafe {
            (0..GetMenuItemCount(self.menu))
                .map(|nth| {
                    let nth = nth as u32;
                    let mut text = [0u16; 128];
                    let room = text.len() as i32;
                    let length =
                        GetMenuStringW(self.menu, nth, text.as_mut_ptr(), room, MF_BYPOSITION);
                    let state = GetMenuState(self.menu, nth, MF_BYPOSITION);
                    Row {
                        text: String::from_utf16_lossy(&text[..length as usize]),
                        enabled: state & MF_GRAYED == 0,
                        ticked: state & MF_CHECKED != 0,
                        line: state & MF_SEPARATOR != 0 && length == 0,
                    }
                })
                .collect()
        }
    }

    fn area_of(&self, text: &str) -> RECT {
        let nth = self
            .rows()
            .iter()
            .position(|row| row.text.split('\t').next() == Some(text))
            .unwrap_or_else(|| panic!("no {text} in {:?}", self.rows()));
        let mut area = RECT::default();
        // SAFETY: the rectangle outlives the call.
        let is_known = unsafe { GetMenuItemRect(self.window, self.menu, nth as u32, &mut area) };
        assert_ne!(is_known, 0);
        area
    }
}

fn right_click(stage: &Stage) -> Menu {
    let icon = icon_of(stage).expect("the icon");
    hand::click(icon, Button::Right, 1);
    eventually("the menu", || open_menu().is_some());
    open_menu().expect("the menu")
}

/// At once, where a hand would take its time.
fn right_button() {
    for what in [MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP] {
        let mut input = INPUT {
            r#type: INPUT_MOUSE,
            ..Default::default()
        };
        input.Anonymous.mi.dwFlags = what;
        // SAFETY: one input, and its size.
        let sent = unsafe { SendInput(1, &input, size_of::<INPUT>() as i32) };
        assert_eq!(sent, 1);
    }
}

fn key(code: u16, is_down: bool) {
    let mut input = INPUT {
        r#type: INPUT_KEYBOARD,
        ..Default::default()
    };
    input.Anonymous.ki.wVk = code;
    input.Anonymous.ki.dwFlags = if is_down { 0 } else { KEYEVENTF_KEYUP };
    // SAFETY: one input, and its size.
    let sent = unsafe { SendInput(1, &input, size_of::<INPUT>() as i32) };
    assert_eq!(sent, 1);
    sleep(Duration::from_millis(50));
}

fn tap(codes: &[u16]) {
    codes.iter().for_each(|&code| key(code, true));
    codes.iter().rev().for_each(|&code| key(code, false));
    sleep(Duration::from_millis(300));
}

fn close_menu() {
    tap(&[VK_ESCAPE]);
    eventually("no menu", || open_menu().is_none());
}

fn icon_has_its_text() {
    let keys = rows("Ctrl+Alt+V");
    let mut stage = open_with(&picture(3, "Myntra Stage - one", &keys));
    take_out(&stage);
    let names = names_in_the_taskbar();
    assert!(names.contains("Myntra Stage - one"), "{names}");
    present(&mut stage, &picture(6, &"网".repeat(200), &keys));
    sleep(Duration::from_millis(500));
    let names = names_in_the_taskbar();
    let longest = names
        .split(|letter| letter != '网')
        .map(|part| part.chars().count());
    assert_eq!(longest.max(), Some(127), "{names}");
}

fn clicks() {
    let mut stage = open_with(&picture(2, "Myntra Stage", &rows("")));
    take_out(&stage);
    let icon = icon_of(&stage).expect("the icon");
    hand::click(icon, Button::Left, 1);
    expect_heard(&mut stage, &["a click"]);
    sleep(Duration::from_secs(1));
    hand::click(icon, Button::Left, 2);
    expect_heard(&mut stage, &["a click"]);
}

fn menu_has_every_row() {
    let mut stage = open_with(&picture(2, "Myntra Stage", &rows("Ctrl+Alt+V")));
    take_out(&stage);
    let menu = right_click(&stage);
    let row = |text: &str| Row {
        text: text.to_owned(),
        enabled: true,
        ticked: false,
        line: false,
    };
    let line = || Row {
        line: true,
        enabled: true,
        ..row("")
    };
    let found = menu.rows();
    println!("  {found:?}");
    let expected = [
        row("Show a_b && c\tCtrl+Alt+V"),
        Row {
            enabled: false,
            ..row("Waiting")
        },
        row("Disconnect"),
        line(),
        Row {
            ticked: true,
            ..row("Global")
        },
        row("Direct"),
        line(),
        row("More"),
        row("Exit"),
    ];
    for (found, expected) in found.iter().zip(&expected) {
        if expected.line {
            assert!(found.line);
        } else {
            assert_eq!(found, expected);
        }
    }
    assert_eq!(found.len(), expected.len());
    let screen = windows_of(stage.pid());
    println!("  {screen:?}");
    hand::click(middle(&menu.area_of("Waiting")), Button::Left, 1);
    assert!(open_menu().is_some());
    hand::click(middle(&menu.area_of("Direct")), Button::Left, 1);
    expect_heard(&mut stage, &["route.china"]);
    right_click(&stage);
    close_menu();
    expect_heard(&mut stage, &[]);
}

fn old_menu_keeps_its_word() {
    let (before, after) = (rows("Ctrl+Alt+V"), later_rows());
    let mut stage = open_with(&picture(2, "before", &before));
    take_out(&stage);
    for (text, id, is_still_there) in CLICKS {
        present(&mut stage, &picture(2, "before", &before));
        let menu = right_click(&stage);
        present(&mut stage, &picture(6, "after", &after));
        let shown = text.replace('&', "&&");
        hand::click(middle(&menu.area_of(&shown)), Button::Left, 1);
        println!("  {text}");
        let expected = [id];
        expect_heard(&mut stage, &expected[..usize::from(is_still_there)]);
    }
}

/// From what Explorer sends for a click to the menu. What Explorer needs to send it
/// is not in there.
fn time_of_ours(stage: &Stage, icon: Place) -> Duration {
    const FROM_ICON: u32 = WM_APP + 1;
    let window = window_of_tray(stage).expect("the window");
    let at = icon.x as usize | (icon.y as usize) << 16;
    let sent = Instant::now();
    // SAFETY: no pointers in there.
    unsafe { PostMessageW(window, FROM_ICON, at, (WM_CONTEXTMENU | 1 << 16) as LPARAM) };
    while open_menu().is_none() {
        assert!(sent.elapsed() < Duration::from_secs(3), "no menu");
    }
    let took = sent.elapsed();
    sleep(Duration::from_millis(300));
    // SAFETY: as above.
    unsafe { PostMessageW(window, WM_CANCELMODE, 0, 0) };
    eventually("no menu", || open_menu().is_none());
    took
}

fn busy_interface() {
    let mut stage = open_with(&picture(2, "Myntra Stage", &rows("")));
    take_out(&stage);
    let icon = icon_of(&stage).expect("the icon");
    hand::point(icon);
    for is_busy in [false, true] {
        if is_busy {
            stage
                .ask(r#"tray.block {"milliseconds":5000}"#)
                .expect("blocked");
            sleep(Duration::from_millis(400));
        }
        let clicked = Instant::now();
        right_button();
        while open_menu().is_none() {
            assert!(clicked.elapsed() < Duration::from_secs(3), "no menu");
        }
        let took = clicked.elapsed();
        println!("  {took:?} from the mouse to the menu, busy: {is_busy}");
        assert!(took < Duration::from_millis(250));
        close_menu();
        let took = time_of_ours(&stage, icon);
        println!("  {took:?} of that are ours");
        assert!(took < Duration::from_millis(50));
    }
    hand::click(icon, Button::Left, 1);
    expect_heard(&mut stage, &["a click"]);
}

/// Win+B goes to the taskbar, and the arrows from one icon to the next.
fn keyboard() {
    let mut stage = open_with(&picture(2, "Myntra Keys", &rows("")));
    take_out(&stage);
    const VK_B: u16 = 0x42;
    tap(&[VK_LWIN, VK_B]);
    let is_there = (0..12).any(|_| {
        let name = focused_name();
        println!("  at {}", name.trim().replace("\r\n", ", "));
        name.contains("Myntra Keys") || {
            tap(&[VK_RIGHT]);
            false
        }
    });
    assert!(is_there, "the arrows never came to the icon");
    tap(&[VK_APPS]);
    eventually("the menu", || open_menu().is_some());
    let menu = open_menu().expect("the menu").area_of("Exit");
    let icon = icon_of(&stage).expect("the icon");
    println!("  the menu is at {}, the icon at {}", menu.left, icon.x);
    assert!((f64::from(menu.left) - icon.x).abs() < 300.0);
    close_menu();
    expect_heard(&mut stage, &[]);
    tap(&[VK_LWIN, VK_B]);
    (0..12).any(|_| {
        focused_name().contains("Myntra Keys") || {
            tap(&[VK_RIGHT]);
            false
        }
    });
    tap(&[VK_RETURN]);
    expect_heard(&mut stage, &["a click"]);
}

fn say_the_colors_changed() {
    let what = wide("ImmersiveColorSet");
    // SAFETY: the text outlives the call, which waits for everybody.
    unsafe {
        let (flags, patience) = (SMTO_ABORTIFHUNG, 2000);
        let text = what.as_ptr() as LPARAM;
        SendMessageTimeoutW(
            HWND_BROADCAST,
            WM_SETTINGCHANGE,
            0,
            text,
            flags,
            patience,
            null_mut(),
        );
    }
    sleep(Duration::from_secs(1));
}

fn color_at(at: POINT) -> u32 {
    // SAFETY: the screen's own context, given back at once.
    unsafe {
        let screen = GetDC(null_mut());
        let color = GetPixel(screen, at.x, at.y);
        ReleaseDC(null_mut(), screen);
        color
    }
}

fn dark_menu() {
    const COLORS: &str = r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
    const LIGHT: &str = "AppsUseLightTheme";
    let before = number_value(COLORS, LIGHT).unwrap_or(1);
    let stage = open_with(&picture(2, "Myntra Stage", &rows("")));
    take_out(&stage);
    let mut seen = Vec::new();
    for is_light in [1, 0, 1] {
        set_number(COLORS, LIGHT, is_light);
        say_the_colors_changed();
        let menu = right_click(&stage);
        let area = menu.area_of("Exit");
        let color = color_at(POINT {
            x: area.right - 12,
            y: area.top + 3,
        });
        println!("  light {is_light}: {color:06x}");
        seen.push(color & 0xff);
        close_menu();
    }
    set_number(COLORS, LIGHT, before);
    say_the_colors_changed();
    assert!(
        seen[0] > 0xc0 && seen[1] < 0x60 && seen[2] > 0xc0,
        "{seen:x?}"
    );
}

fn explorer() -> u32 {
    let class = wide("Shell_TrayWnd");
    let mut owner = 0;
    // SAFETY: the name is nul-terminated, and the number outlives the call.
    unsafe {
        let taskbar = FindWindowExW(null_mut(), null_mut(), class.as_ptr(), null());
        GetWindowThreadProcessId(taskbar, &mut owner);
    }
    owner
}

fn restart_explorer() {
    let first = explorer();
    // SAFETY: the handle is checked and closed. Windows opens another one when this
    // one says with its code that it has crashed.
    unsafe {
        let process = OpenProcess(PROCESS_TERMINATE, 0, first);
        assert_ne!(TerminateProcess(process, u32::MAX), 0);
        CloseHandle(process);
    }
    eventually("another Explorer", || ![0, first].contains(&explorer()));
}

fn explorer_starts_again() {
    let mut stage = open_with(&picture(2, "Myntra Returns", &rows("")));
    take_out(&stage);
    let count = || names_in_the_taskbar().matches("Myntra Returns").count();
    let before = count();
    assert!(before > 0);
    restart_explorer();
    let back = Instant::now();
    eventually("the icon again", || icon_of(&stage).is_some());
    println!("  the icon is back {:?} after the taskbar", back.elapsed());
    sleep(Duration::from_secs(5));
    assert_eq!(count(), before);
    hand::click(icon_of(&stage).expect("the icon"), Button::Left, 1);
    expect_heard(&mut stage, &["a click"]);
}

/// A sleep leaves nothing behind but the word that it is over, and now and then not
/// the icon.
fn wakes_up() {
    let stage = open_with(&picture(2, "Myntra Stage", &rows("")));
    take_out(&stage);
    let window = window_of_tray(&stage).expect("the window");
    let icon = NOTIFYICONDATAW {
        cbSize: size_of::<NOTIFYICONDATAW>() as u32,
        hWnd: window,
        uID: 1,
        ..Default::default()
    };
    // SAFETY: the icon outlives the call, and says its own size.
    assert_ne!(unsafe { Shell_NotifyIconW(NIM_DELETE, &icon) }, 0);
    eventually("no icon", || icon_of(&stage).is_none());
    // SAFETY: this message has no pointers.
    unsafe {
        SendMessageW(
            window,
            WM_POWERBROADCAST,
            PBT_APMRESUMEAUTOMATIC as usize,
            0,
        );
    }
    eventually("the icon again", || icon_of(&stage).is_some());
}

#[link(name = "ntdll")]
unsafe extern "system" {
    fn NtSuspendProcess(process: *mut core::ffi::c_void) -> i32;
    fn NtResumeProcess(process: *mut core::ffi::c_void) -> i32;
}

/// Explorer stands still for as long as this lives.
struct Stopped(*mut core::ffi::c_void);

impl Stopped {
    fn new() -> Self {
        // SAFETY: the handle is checked, and both take any process handle.
        unsafe {
            let process = OpenProcess(PROCESS_SUSPEND_RESUME, 0, explorer());
            assert!(!process.is_null());
            assert_eq!(NtSuspendProcess(process), 0);
            Self(process)
        }
    }
}

impl Drop for Stopped {
    fn drop(&mut self) {
        // SAFETY: as above.
        unsafe { NtResumeProcess(self.0) };
    }
}

fn explorer_hangs() {
    let keys = rows("");
    let mut stage = open_with(&picture(2, "before", &keys));
    take_out(&stage);
    let gap = |stage: &mut Stage| {
        let gap = stage.ask(r#"tray.gap {"milliseconds":3000}"#);
        gap.expect("the longest gap").as_u64().expect("a number")
    };
    let calm = gap(&mut stage);
    let stopped = Stopped::new();
    for nth in 0..5 {
        let picture = picture(2, &format!("after {nth}"), &keys);
        stage.ask(&format!("tray.push {picture}")).expect("pushed");
    }
    let hung = gap(&mut stage);
    println!("  the interface stood still for {hung} µs at most, {calm} with Explorer there");
    assert!(hung < calm.max(20_000) * 3, "{hung}");
    drop(stopped);
    let patience = Duration::from_secs(40);
    let pushed = stage.event("tray.pushed", patience);
    println!("  {pushed}");
    eventually("the last text", || {
        names_in_the_taskbar().contains("after 4")
    });

    let _stopped = Stopped::new();
    stage
        .ask(&format!("tray.push {}", picture(6, "never", &keys)))
        .expect("pushed");
    sleep(Duration::from_millis(200));
    let leaving = Instant::now();
    let is_gone = stage.ask("tray.dismiss").expect("an answer");
    println!("  leaving took {:?} and said {is_gone}", leaving.elapsed());
    assert_eq!(is_gone, json!(false));
    assert!(leaving.elapsed() < Duration::from_millis(1500));
}

#[repr(C)]
#[derive(Default)]
struct Thread {
    size: u32,
    uses: u32,
    number: u32,
    owner: u32,
    more: [u32; 3],
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn CreateToolhelp32Snapshot(what: u32, pid: u32) -> *mut core::ffi::c_void;
    fn Thread32First(list: *mut core::ffi::c_void, into: *mut Thread) -> i32;
    fn Thread32Next(list: *mut core::ffi::c_void, into: *mut Thread) -> i32;
    fn QueryThreadCycleTime(thread: *mut core::ffi::c_void, into: *mut u64) -> i32;
}

/// What the threads behind the tray have used of a processor, by their names.
fn cycles_of(pid: u32) -> Vec<(u32, String, u64)> {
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
                let mut cycles = 0;
                let mut name = null_mut();
                QueryThreadCycleTime(handle, &mut cycles);
                if GetThreadDescription(handle, &mut name) >= 0 {
                    let length = (0..).take_while(|&nth| *name.add(nth) != 0).count();
                    let name16 = std::slice::from_raw_parts(name, length);
                    let text = String::from_utf16_lossy(name16);
                    LocalFree(name.cast());
                    if text.starts_with("myntra-") {
                        found.push((thread.number, text, cycles));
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

fn nothing_wakes_up() {
    let stage = open_with(&picture(2, "Myntra Stage", &rows("")));
    // A thread that has read a file stays around for 10 seconds.
    sleep(Duration::from_secs(12));
    let all = cycles_of(stage.pid());
    assert!(all.iter().any(|(_, name, _)| name == "myntra-tray"));
    assert!(all.iter().any(|(_, name, _)| name == "myntra-native"));
    // Now and then somebody has a message for every window there is.
    let is_quiet = (0..4).any(|_| {
        let before = cycles_of(stage.pid());
        sleep(Duration::from_secs(10));
        let after = cycles_of(stage.pid());
        println!("  {before:?}, then {after:?}");
        after == before
    });
    assert!(is_quiet);
}

/// Explorer takes an icon without a program away only when the mouse comes by.
fn leaves_nothing() {
    let mut stage = open_with(&picture(2, "Myntra Leaving", &rows("")));
    take_out(&stage);
    assert!(names_in_the_taskbar().contains("Myntra Leaving"));
    assert_eq!(stage.ask("tray.dismiss"), Ok(json!(true)));
    let failure = stage.ask(&format!(
        "tray.present {}",
        picture(2, "Myntra Leaving", &rows(""))
    ));
    assert!(
        failure
            .expect_err("it was dismissed")
            .contains("tray.dismissed")
    );
    drop(stage);
    sleep(Duration::from_secs(1));
    assert!(!names_in_the_taskbar().contains("Myntra Leaving"));
}
