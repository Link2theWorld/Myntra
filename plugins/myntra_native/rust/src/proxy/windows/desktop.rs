//! Starting programs, asking the user, and being the user.

use std::os::windows::io::{AsRawHandle, FromRawHandle, OwnedHandle};
use std::path::Path;
use std::ptr::{null, null_mut};

use windows_sys::Win32::Foundation::{
    ERROR_ACCESS_DENIED, HANDLE, HMODULE, HWND, INVALID_HANDLE_VALUE,
};
use windows_sys::Win32::Globalization::{GetUserPreferredUILanguages, MUI_LANGUAGE_NAME};
use windows_sys::Win32::Security::{
    AdjustTokenPrivileges, DuplicateTokenEx, EqualSid, GetTokenInformation, LookupPrivilegeValueW,
    SE_DEBUG_NAME, SE_PRIVILEGE_ENABLED, SecurityImpersonation, TOKEN_ADJUST_PRIVILEGES,
    TOKEN_ALL_ACCESS, TOKEN_DUPLICATE, TOKEN_PRIVILEGES, TOKEN_QUERY, TOKEN_USER, TokenPrimary,
    TokenUser,
};
use windows_sys::Win32::System::Threading::{
    CREATE_BREAKAWAY_FROM_JOB, CREATE_NEW_PROCESS_GROUP, CREATE_UNICODE_ENVIRONMENT,
    CreateProcessW, CreateProcessWithTokenW, GetCurrentProcess, GetExitCodeProcess,
    LOGON_WITH_PROFILE, OpenProcess, OpenProcessToken, PROCESS_INFORMATION,
    PROCESS_QUERY_LIMITED_INFORMATION, STARTUPINFOW, WaitForSingleObject,
};
use windows_sys::Win32::UI::Controls::{
    TASKDIALOG_BUTTON, TASKDIALOGCONFIG, TASKDIALOGCONFIG_0, TD_WARNING_ICON, TDN_CREATED,
};
use windows_sys::Win32::UI::Shell::FOLDERID_System;
use windows_sys::Win32::UI::WindowsAndMessaging::{
    GetShellWindow, GetWindowThreadProcessId, HWND_TOPMOST, SWP_NOMOVE, SWP_NOSIZE, SetWindowPos,
};

use super::library::function;
use crate::base::Failure;
use crate::base::win::{known_folder, text_in, wide};
use crate::proxy::process::Process;
use crate::proxy::words::{Answer, Words};

/// This program once more, without any of our handles. A pipe or a socket that went along
/// would stay open after Myntra is gone, and the Core would take it for alive.
pub fn open_again(arguments: &[&str]) -> Result<Process, Failure> {
    let program = program()?;
    let plain = CREATE_NEW_PROCESS_GROUP;
    match create(&program, arguments, plain | CREATE_BREAKAWAY_FROM_JOB) {
        Err(failure) if failure.os_code == Some(ERROR_ACCESS_DENIED as i32) => {
            create(&program, arguments, plain)
        }
        started => started,
    }
}

fn create(program: &Path, arguments: &[&str], flags: u32) -> Result<Process, Failure> {
    let path = wide(program);
    let mut line = command_line(program, arguments);
    let folder = program.parent().map(wide);
    let startup = STARTUPINFOW {
        cb: size_of::<STARTUPINFOW>() as u32,
        ..Default::default()
    };
    let mut started = PROCESS_INFORMATION::default();
    // SAFETY: every string ends in a nul, and everything outlives the call.
    let is_started = unsafe {
        CreateProcessW(
            path.as_ptr(),
            line.as_mut_ptr(),
            null(),
            null(),
            0,
            flags,
            null(),
            folder.as_ref().map_or(null(), |folder| folder.as_ptr()),
            &startup,
            &mut started,
        )
    };
    if is_started == 0 {
        return Err(Failure::last_os("proxy.start"));
    }
    let (_process, _thread) = own(&started);
    Process::running(started.dwProcessId).ok_or_else(|| Failure::closed("proxy.start"))
}

fn own(started: &PROCESS_INFORMATION) -> (OwnedHandle, OwnedHandle) {
    // SAFETY: a start that succeeds gives two handles that are ours to close.
    unsafe {
        (
            OwnedHandle::from_raw_handle(started.hProcess),
            OwnedHandle::from_raw_handle(started.hThread),
        )
    }
}

/// None of our arguments has a space or a quote in it.
fn command_line(program: &Path, arguments: &[&str]) -> Vec<u16> {
    let mut line = std::ffi::OsString::from("\"");
    line.push(program);
    line.push("\"");
    for argument in arguments {
        line.push(" ");
        line.push(argument);
    }
    wide(line)
}

fn program() -> Result<std::path::PathBuf, Failure> {
    std::env::current_exe().map_err(|error| Failure::from_io("proxy.open", &error))
}

/// Whoever has the desktop that this runs on, when it runs as somebody else.
pub fn whose_desktop_is_it() -> Result<Option<DesktopUser>, Failure> {
    Ok(match desktop_user()? {
        Some(user) if !user.is_me()? => Some(user),
        _ => None,
    })
}

pub fn desktop_user() -> Result<Option<DesktopUser>, Failure> {
    let mut pid = 0;
    // SAFETY: a null window gives zero, and the number outlives the call.
    unsafe { GetWindowThreadProcessId(GetShellWindow(), &mut pid) };
    if pid == 0 {
        return Ok(None);
    }
    // SAFETY: gives a new handle, or null.
    let open = || unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid) };
    let mut shell = open();
    if shell.is_null() {
        look_at_everybody()?;
        shell = open();
    }
    if shell.is_null() {
        return Err(Failure::last_os("proxy.desktop-user"));
    }
    // SAFETY: not null, and nobody else owns it.
    let shell = unsafe { OwnedHandle::from_raw_handle(shell) };
    let theirs = token(shell.as_raw_handle(), TOKEN_QUERY | TOKEN_DUPLICATE)?;
    Ok(Some(DesktopUser(theirs)))
}

pub struct DesktopUser(OwnedHandle);

impl DesktopUser {
    fn is_me(&self) -> Result<bool, Failure> {
        // SAFETY: gives a handle that need not be closed.
        let ours = token(unsafe { GetCurrentProcess() }, TOKEN_QUERY)?;
        is_same_user(&self.0, &ours)
    }

    /// Runs this program once more as that user, and gives its exit code.
    pub fn run(&self, arguments: &[&str]) -> Result<i32, Failure> {
        let mut primary = null_mut();
        // SAFETY: the token is open, and the new one outlives the call.
        let is_copied = unsafe {
            DuplicateTokenEx(
                self.0.as_raw_handle(),
                TOKEN_ALL_ACCESS,
                null(),
                SecurityImpersonation,
                TokenPrimary,
                &mut primary,
            )
        };
        if is_copied == 0 {
            return Err(Failure::last_os("proxy.desktop-user"));
        }
        // SAFETY: a new handle that nobody else owns.
        let primary = unsafe { OwnedHandle::from_raw_handle(primary) };
        let program = program()?;
        let path = wide(&program);
        let mut line = command_line(&program, arguments);
        let startup = STARTUPINFOW {
            cb: size_of::<STARTUPINFOW>() as u32,
            ..Default::default()
        };
        let mut started = PROCESS_INFORMATION::default();
        // SAFETY: every string ends in a nul, and everything outlives the call.
        let is_started = unsafe {
            CreateProcessWithTokenW(
                primary.as_raw_handle(),
                LOGON_WITH_PROFILE,
                path.as_ptr(),
                line.as_mut_ptr(),
                CREATE_UNICODE_ENVIRONMENT,
                null(),
                null(),
                &startup,
                &mut started,
            )
        };
        if is_started == 0 {
            return Err(Failure::last_os("proxy.desktop-user"));
        }
        let (process, _thread) = own(&started);
        let mut code = 1;
        // SAFETY: the handle is open, and the number outlives the call.
        unsafe {
            WaitForSingleObject(process.as_raw_handle(), 30_000);
            GetExitCodeProcess(process.as_raw_handle(), &mut code);
        }
        Ok(code as i32)
    }
}

/// An administrator may do that, and has to ask for it first.
fn look_at_everybody() -> Result<(), Failure> {
    // SAFETY: gives a handle that need not be closed.
    let ours = token(unsafe { GetCurrentProcess() }, TOKEN_ADJUST_PRIVILEGES)?;
    let mut wanted = TOKEN_PRIVILEGES {
        PrivilegeCount: 1,
        ..Default::default()
    };
    wanted.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
    // SAFETY: the name ends in a nul, the token is open, and the rest outlives the calls.
    let is_asked = unsafe {
        LookupPrivilegeValueW(null(), SE_DEBUG_NAME, &mut wanted.Privileges[0].Luid) != 0
            && AdjustTokenPrivileges(ours.as_raw_handle(), 0, &wanted, 0, null_mut(), null_mut())
                != 0
    };
    if is_asked {
        Ok(())
    } else {
        Err(Failure::last_os("proxy.desktop-user"))
    }
}

fn token(process: HANDLE, access: u32) -> Result<OwnedHandle, Failure> {
    let mut token = null_mut();
    // SAFETY: the process is open, and the token outlives the call.
    if unsafe { OpenProcessToken(process, access, &mut token) } == 0 {
        return Err(Failure::last_os("proxy.desktop-user"));
    }
    // SAFETY: a new handle that nobody else owns.
    Ok(unsafe { OwnedHandle::from_raw_handle(token) })
}

fn is_same_user(one: &OwnedHandle, other: &OwnedHandle) -> Result<bool, Failure> {
    let user = |token: &OwnedHandle| {
        // Room for the longest identifier there is, aligned for the pointer in front. On
        // the heap, because that pointer leads back into it.
        let mut memory = vec![0_u64; 16];
        let mut size = 0;
        // SAFETY: the size is that of the memory.
        let is_told = unsafe {
            GetTokenInformation(
                token.as_raw_handle(),
                TokenUser,
                memory.as_mut_ptr().cast(),
                size_of_val(&*memory) as u32,
                &mut size,
            )
        };
        if is_told == 0 {
            return Err(Failure::last_os("proxy.desktop-user"));
        }
        Ok(memory)
    };
    let (one, other) = (user(one)?, user(other)?);
    // SAFETY: each was filled with that, and has not moved since.
    Ok(unsafe {
        let one = &*one.as_ptr().cast::<TOKEN_USER>();
        let other = &*other.as_ptr().cast::<TOKEN_USER>();
        EqualSid(one.User.Sid, other.User.Sid) != 0
    })
}

type TaskDialogIndirect =
    unsafe extern "system" fn(*const TASKDIALOGCONFIG, *mut i32, *mut i32, *mut i32) -> i32;

pub fn ask(title: &str, words: &Words) -> Option<Answer> {
    const AGAIN: i32 = 101;
    const ONLINE: i32 = 102;
    let found: Result<(Styles, TaskDialogIndirect), _> = Styles::activate()
        .and_then(|styles| Ok((styles, function("comctl32.dll", c"TaskDialogIndirect")?)));
    let (_styles, show) = found
        .inspect_err(|failure| log::error!("the dialog cannot be shown: {failure}"))
        .ok()?;
    let [title, text, again, online] = [title, words.text, words.again, words.online].map(wide);
    let button = |id: i32, text: &[u16]| TASKDIALOG_BUTTON {
        nButtonID: id,
        pszButtonText: text.as_ptr(),
    };
    let buttons = [button(AGAIN, &again), button(ONLINE, &online)];
    let config = TASKDIALOGCONFIG {
        cbSize: size_of::<TASKDIALOGCONFIG>() as u32,
        pszWindowTitle: title.as_ptr(),
        Anonymous1: TASKDIALOGCONFIG_0 {
            pszMainIcon: TD_WARNING_ICON,
        },
        pszContent: text.as_ptr(),
        cButtons: buttons.len() as u32,
        pButtons: buttons.as_ptr(),
        nDefaultButton: AGAIN,
        pfCallback: Some(come_to_the_front),
        ..Default::default()
    };
    let mut pressed = 0;
    // SAFETY: the strings end in a nul, and like the buttons they outlive the call.
    let status = unsafe { show(&config, &mut pressed, null_mut(), null_mut()) };
    match pressed {
        AGAIN if status >= 0 => Some(Answer::OpenAgain),
        ONLINE if status >= 0 => Some(Answer::GoOnline),
        _ => None,
    }
}

/// Nobody has clicked on anything of this process, so the system would put it behind.
unsafe extern "system" fn come_to_the_front(
    window: HWND,
    message: u32,
    _: usize,
    _: isize,
    _: isize,
) -> i32 {
    if message == TDN_CREATED as u32 {
        // SAFETY: the window of the dialog, which has just been made.
        unsafe {
            SetWindowPos(window, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
        }
    }
    0
}

/// The dialog is only in the newer one of two libraries of the same name. A program has
/// to ask for that, and shell32 carries a request that anybody may use.
struct Styles {
    cookie: usize,
}

#[repr(C)]
struct ActivationContext {
    size: u32,
    flags: u32,
    source: *const u16,
    architecture: u16,
    language: u16,
    folder: *const u16,
    resource: *const u16,
    application: *const u16,
    module: HMODULE,
}

impl Styles {
    fn activate() -> Result<Self, Failure> {
        const FOLDER_IS_VALID: u32 = 4;
        const RESOURCE_IS_VALID: u32 = 8;
        const REQUEST: *const u16 = std::ptr::without_provenance(124);
        let create: unsafe extern "system" fn(*const ActivationContext) -> HANDLE =
            function("kernel32.dll", c"CreateActCtxW")?;
        let activate: unsafe extern "system" fn(HANDLE, *mut usize) -> i32 =
            function("kernel32.dll", c"ActivateActCtx")?;
        let folder = known_folder(&FOLDERID_System)?;
        let source = wide(folder.join("shell32.dll"));
        let folder = wide(folder);
        let wish = ActivationContext {
            size: size_of::<ActivationContext>() as u32,
            flags: FOLDER_IS_VALID | RESOURCE_IS_VALID,
            source: source.as_ptr(),
            architecture: 0,
            language: 0,
            folder: folder.as_ptr(),
            resource: REQUEST,
            application: null(),
            module: null_mut(),
        };
        // SAFETY: the structure and the strings in it outlive the call.
        let context = unsafe { create(&wish) };
        if context == INVALID_HANDLE_VALUE {
            return Err(Failure::last_os("proxy.styles"));
        }
        let mut cookie = 0;
        // SAFETY: the context was just made, and is never released.
        if unsafe { activate(context, &mut cookie) } == 0 {
            return Err(Failure::last_os("proxy.styles"));
        }
        Ok(Self { cookie })
    }
}

impl Drop for Styles {
    fn drop(&mut self) {
        let deactivate: Result<unsafe extern "system" fn(u32, usize) -> i32, _> =
            function("kernel32.dll", c"DeactivateActCtx");
        if let Ok(deactivate) = deactivate {
            // SAFETY: the cookie is from this thread, and used once.
            unsafe { deactivate(0, self.cookie) };
        }
    }
}

/// What the user prefers to see, `zh-Hans-CN` for one.
pub fn language() -> String {
    let mut text = [0_u16; 256];
    let (mut count, mut size) = (0, text.len() as u32);
    // SAFETY: the size is that of the text.
    let is_told = unsafe {
        GetUserPreferredUILanguages(MUI_LANGUAGE_NAME, &mut count, text.as_mut_ptr(), &mut size)
    };
    if is_told == 0 {
        return String::new();
    }
    text_in(&text)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_program_is_started_by_its_whole_path() {
        let line = command_line(Path::new(r"C:\Program Files\M\M.exe"), &["--a", "1:2"]);
        assert_eq!(text_in(&line), r#""C:\Program Files\M\M.exe" --a 1:2"#);
    }

    #[test]
    fn the_language_and_the_desktop_are_known() {
        assert!(!language().is_empty());
        assert!(whose_desktop_is_it().unwrap().is_none());
    }

    #[test]
    fn the_dialog_can_be_found() {
        let _styles = Styles::activate().unwrap();
        function::<TaskDialogIndirect>("comctl32.dll", c"TaskDialogIndirect").unwrap();
    }
}
