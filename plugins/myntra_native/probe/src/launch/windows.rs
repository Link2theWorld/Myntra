use std::ffi::OsString;
use std::os::windows::ffi::OsStringExt;
use std::os::windows::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::ptr::{null, null_mut};
use std::sync::mpsc::channel;
use std::thread::{self, sleep};
use std::time::{Duration, Instant};

use windows_sys::Win32::Foundation::{CloseHandle, LocalFree};
use windows_sys::Win32::Security::{
    CreateRestrictedToken, CreateWellKnownSid, LUA_TOKEN, SID_AND_ATTRIBUTES, SetTokenInformation,
    TOKEN_ALL_ACCESS, TOKEN_MANDATORY_LABEL, TokenIntegrityLevel, WinMediumLabelSid,
};
use windows_sys::Win32::System::Registry::{HKEY_CURRENT_USER, RRF_RT_REG_SZ, RegGetValueW};
use windows_sys::Win32::System::SystemServices::SE_GROUP_INTEGRITY;
use windows_sys::Win32::System::Threading::{
    CreateProcessAsUserW, GetCurrentProcess, GetCurrentThreadId, OpenProcessToken,
    PROCESS_INFORMATION, STARTUPINFOW,
};
use windows_sys::Win32::UI::Shell::CommandLineToArgvW;
use windows_sys::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DispatchMessageW, GetForegroundWindow, GetMessageW, GetWindowThreadProcessId,
    MSG, PostThreadMessageW, WM_QUIT, WS_EX_TOPMOST, WS_POPUP, WS_VISIBLE,
};
use windows_sys::w;

use super::{add, copy_of, ended, next_link, output_of, scratch, start_again};
use crate::hand::{self, Button, Place};
use crate::look::windows_of;
use crate::stage::{Stage, command, eventually};

const NAME: &str = "Myntra Stage";
const RUN: &str = r"Software\Microsoft\Windows\CurrentVersion\Run";
/// In milliseconds.
pub const QUICK: u128 = 300;

pub fn first(links: &[&str]) -> Command {
    command(links)
}

pub fn again(link: Option<&str>) -> Command {
    command(link.as_slice())
}

pub fn pid(stage: &Stage) -> u32 {
    stage.pid()
}

fn program() -> PathBuf {
    std::env::var_os("STAGE_APP").expect("STAGE_APP").into()
}

/// Half of a pair, which no text has.
pub fn garbled() -> Option<Command> {
    let mut command = command(&[]);
    let units: Vec<_> = "myntra-stage://add?secret="
        .encode_utf16()
        .chain([0xd800, 0x61])
        .collect();
    command.arg(OsString::from_wide(&units));
    Some(command)
}

fn owner_of_the_front() -> u32 {
    let mut owner = 0;
    // SAFETY: no window in front makes the call fail, nothing worse.
    unsafe { GetWindowThreadProcessId(GetForegroundWindow(), &mut owner) };
    owner
}

/// Somebody at the keyboard has just used this program when it starts Myntra again, as
/// it is with the Explorer. Then, and only then, Windows lets a window come up in front.
pub fn with_the_keyboard<T>(work: impl FnOnce() -> T) -> T {
    let (sender, made) = channel();
    let pumping = thread::spawn(move || {
        // SAFETY: a class that Windows brings along, and a loop for what comes to it.
        unsafe {
            CreateWindowExW(
                WS_EX_TOPMOST,
                w!("EDIT"),
                w!("somebody"),
                WS_POPUP | WS_VISIBLE,
                40,
                40,
                300,
                200,
                null_mut(),
                null_mut(),
                null_mut(),
                null(),
            );
            let _ = sender.send(GetCurrentThreadId());
            let mut message = MSG::default();
            while GetMessageW(&mut message, null_mut(), 0, 0) > 0 {
                DispatchMessageW(&message);
            }
        }
    });
    let thread = made.recv().expect("a window");
    sleep(Duration::from_millis(500));
    hand::click(Place { x: 200.0, y: 150.0 }, Button::Left, 1);
    eventually("the keyboard", || {
        owner_of_the_front() == std::process::id()
    });
    let result = work();
    // SAFETY: the thread is our own.
    unsafe { PostThreadMessageW(thread, WM_QUIT, 0, 0) };
    let _ = pumping.join();
    result
}

pub fn assert_in_front(pid: u32) {
    eventually("the window in front", || owner_of_the_front() == pid);
}

fn powershell(script: &str) -> String {
    let mut command = Command::new("powershell");
    command.args(["-NoProfile", "-Command", script]);
    output_of(command)
}

pub struct FileManager;

pub fn file_manager() -> FileManager {
    FileManager
}

pub fn assert_selected(_manager: &FileManager, file: &Path) {
    let list = "(New-Object -ComObject Shell.Application).Windows() | \
        ForEach-Object { $_.Document.Folder.Self.Path; $_.Document.SelectedItems() | \
        ForEach-Object { $_.Path } }";
    // Windows Server selects nothing, whichever way it is asked. The runner with an ARM
    // processor has Windows 11.
    let wanted = if cfg!(target_arch = "aarch64") {
        Some(file)
    } else {
        println!("  this Windows only opens the folder");
        file.parent()
    };
    eventually("it is shown", || {
        powershell(list)
            .lines()
            .any(|line| Some(Path::new(line)) == wanted)
    });
}

pub fn close(_manager: FileManager) {
    let close = "(New-Object -ComObject Shell.Application).Windows() | \
        ForEach-Object { $_.Quit() }";
    powershell(close);
}

/// The command of the entry for the login.
fn entry() -> Option<String> {
    let wide = |text: &str| text.encode_utf16().chain([0]).collect::<Vec<u16>>();
    let (key, name) = (wide(RUN), wide(NAME));
    let mut content = [0u16; 1024];
    let mut length = size_of_val(&content) as u32;
    // SAFETY: both names are nul-terminated, and the length is that of the buffer.
    let status = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            key.as_ptr(),
            name.as_ptr(),
            RRF_RT_REG_SZ,
            null_mut(),
            content.as_mut_ptr().cast(),
            &mut length,
        )
    };
    let units = (length as usize / 2).saturating_sub(1);
    (status == 0).then(|| String::from_utf16_lossy(&content[..units]))
}

/// What Windows makes of a command line in the registry.
fn split(line: &str) -> Vec<String> {
    let line: Vec<u16> = line.encode_utf16().chain([0]).collect();
    let mut count = 0;
    // SAFETY: the line is nul-terminated. The answer has so many strings that end with
    // zero, and is freed once.
    unsafe {
        let words = CommandLineToArgvW(line.as_ptr(), &mut count);
        assert!(!words.is_null());
        let text = |at: i32| {
            let word = *words.offset(at as isize);
            let length = (0..).take_while(|&at| *word.add(at) != 0).count();
            String::from_utf16_lossy(std::slice::from_raw_parts(word, length))
        };
        let split = (0..count).map(text).collect();
        LocalFree(words.cast());
        split
    }
}

pub fn entry_works() {
    let copy = copy_of(&program());
    let mut stage = Stage::started(Command::new(&copy));
    assert_eq!(
        stage.ask(r#"launch.writeAutostart {"on":true}"#),
        Ok("on".into())
    );
    drop(stage);
    let command = entry().expect("the entry");
    println!("  {command}");
    assert!(command.contains("50%"));

    let words = split(&command);
    assert_eq!(Path::new(&words[0]), copy);
    let mut start = Command::new(&words[0]);
    start.args(&words[1..]);
    let mut stage = Stage::started(start);
    assert_eq!(stage.ask("launch.startedAtLogin"), Ok(true.into()));
    assert_eq!(stage.ask("launch.readAutostart"), Ok("on".into()));
    assert_eq!(
        stage.ask(r#"launch.writeAutostart {"on":false}"#),
        Ok("off".into())
    );
    assert_eq!(entry(), None);
}

/// How many of the stage there are.
fn running() -> usize {
    let mut list = Command::new("tasklist");
    list.args(["/nh", "/fi", "imagename eq myntra_stage.exe"]);
    output_of(list).matches("myntra_stage.exe").count()
}

pub fn system_opens_links() {
    let mut stage = Stage::started(Command::new(copy_of(&program())));
    stage.ask("launch.listen").expect("listen");
    let ours = Ok(serde_json::json!(["myntra-stage"]));
    assert_eq!(stage.ask("launch.registerSchemes"), ours);
    for number in 0..3 {
        let link = add(number);
        let mut open = Command::new("cmd");
        open.raw_arg(format!(r#"/d /c start "" "{link}""#));
        assert!(open.status().expect("cmd").success());
        assert_eq!(next_link(&mut stage, Duration::from_secs(10)), link);
    }
    eventually("only the first", || running() == 1);
    let mut forget = Command::new("reg");
    forget.args(["delete", r"HKCU\Software\Classes\myntra-stage", "/f"]);
    output_of(forget);
}

pub fn settings_open() {
    let end = |name: &str| {
        let mut kill = Command::new("taskkill");
        output_of({
            kill.args(["/f", "/im", name]);
            kill
        })
    };
    end("SystemSettings.exe");
    let mut stage = Stage::open(&[]);
    stage.ask("launch.openAutostartSettings").expect("open");
    eventually("the settings", || {
        let mut list = Command::new("tasklist");
        list.args(["/nh", "/fi", "imagename eq SystemSettings.exe"]);
        output_of(list).contains("SystemSettings.exe")
    });
    end("SystemSettings.exe");
}

pub fn copy_elsewhere() {
    let mut stage = Stage::open(&[]);
    stage.ask("launch.listen").expect("listen");
    let copy = copy_of(&program());
    let other = Command::new(copy).arg(add(1)).spawn().expect("the copy");
    assert_eq!(next_link(&mut stage, Duration::from_secs(10)), add(1));
    ended(other);
}

/// A program with the rights that everything has without an administrator.
fn with_fewer_rights(line: &str) {
    let mut line: Vec<u16> = line.encode_utf16().chain([0]).collect();
    let (mut own, mut less) = (null_mut(), null_mut());
    let mut medium = [0_u64; 16];
    let mut length = size_of_val(&medium) as u32;
    // SAFETY: every pointer is to something above that outlives its call, the sizes are
    // theirs, and whatever fails stops the check.
    unsafe {
        assert_ne!(
            OpenProcessToken(GetCurrentProcess(), TOKEN_ALL_ACCESS, &mut own),
            0
        );
        let is_made =
            CreateRestrictedToken(own, LUA_TOKEN, 0, null(), 0, null(), 0, null(), &mut less);
        assert_ne!(is_made, 0);
        let sid = medium.as_mut_ptr().cast();
        let is_made = CreateWellKnownSid(WinMediumLabelSid, null_mut(), sid, &mut length);
        assert_ne!(is_made, 0);
        let label = TOKEN_MANDATORY_LABEL {
            Label: SID_AND_ATTRIBUTES {
                Sid: sid,
                Attributes: SE_GROUP_INTEGRITY as u32,
            },
        };
        let is_set = SetTokenInformation(
            less,
            TokenIntegrityLevel,
            (&raw const label).cast(),
            size_of_val(&label) as u32,
        );
        assert_ne!(is_set, 0);
        let startup = STARTUPINFOW {
            cb: size_of::<STARTUPINFOW>() as u32,
            ..Default::default()
        };
        let mut started = PROCESS_INFORMATION::default();
        let is_started = CreateProcessAsUserW(
            less,
            null(),
            line.as_mut_ptr(),
            null(),
            null(),
            0,
            0,
            null(),
            null(),
            &startup,
            &mut started,
        );
        assert_ne!(is_started, 0, "{}", std::io::Error::last_os_error());
        for handle in [started.hThread, started.hProcess, less, own] {
            CloseHandle(handle);
        }
    }
}

/// The runner has the rights of an administrator, and so has the first one.
pub fn other_rights() {
    const HIGH: &str = "S-1-16-12288";
    const MEDIUM: &str = "S-1-16-8192";
    // There may be another one of the name in the path.
    let whoami = r"C:\Windows\System32\whoami.exe /groups";
    let mut own = Command::new("cmd");
    own.raw_arg(format!("/c {whoami}"));
    assert!(output_of(own).contains(HIGH));
    let groups = scratch("rights").join("groups.txt");
    with_fewer_rights(&format!("cmd /c {whoami} > {}", groups.display()));
    eventually("fewer rights", || {
        std::fs::read_to_string(&groups).is_ok_and(|groups| groups.contains(MEDIUM))
    });

    let mut stage = Stage::open(&[]);
    stage.ask("launch.listen").expect("listen");
    for number in 0..3 {
        with_fewer_rights(&format!(r#""{}" {}"#, program().display(), add(number)));
        assert_eq!(next_link(&mut stage, Duration::from_secs(15)), add(number));
    }
    eventually("only the first", || running() == 1);
}

/// The interface has stopped listening and puts everything back. Whoever wants Myntra
/// now wants a new one.
pub fn waits_for_the_end() {
    let mut first = Stage::open(&[]);
    first.ask("launch.listen").expect("listen");
    first.ask("launch.stop").expect("stop");
    let begin = Instant::now();
    let next = thread::spawn(|| Stage::open(&[&add(1)]));
    sleep(Duration::from_secs(2));
    assert_eq!(windows_of_others(first.pid()), 0);
    first.tell("quit");
    assert!(first.has_left(Duration::from_secs(5)));
    let left = begin.elapsed();
    let mut next = next.join().expect("the next one");
    println!("  there {} ms later", (begin.elapsed() - left).as_millis());
    next.ask("launch.listen").expect("listen");
    assert_eq!(next_link(&mut next, Duration::from_secs(1)), add(1));
    // And it has the place of the first now.
    ended(start_again(Some(&add(2))));
    assert_eq!(next_link(&mut next, Duration::from_secs(5)), add(2));
}

/// Windows of a stage that is not this one.
fn windows_of_others(own: u32) -> usize {
    let mut list = Command::new("tasklist");
    list.args(["/nh", "/fo", "csv", "/fi", "imagename eq myntra_stage.exe"]);
    output_of(list)
        .lines()
        .filter_map(|line| line.split("\",\"").nth(1)?.parse().ok())
        .filter(|&pid: &u32| pid != own)
        .map(|pid| windows_of(pid).len())
        .sum()
}
