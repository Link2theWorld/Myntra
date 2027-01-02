mod second;

use std::path::{Path, PathBuf};
use std::ptr::{null, null_mut};

use windows_sys::Win32::Foundation::ERROR_FILE_NOT_FOUND;
use windows_sys::Win32::System::Com::{
    COINIT_APARTMENTTHREADED, COINIT_DISABLE_OLE1DDE, CoInitializeEx, CoUninitialize,
};
use windows_sys::Win32::System::Registry::{
    HKEY, HKEY_CLASSES_ROOT, HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE, KEY_ALL_ACCESS, KEY_READ,
    KEY_SET_VALUE, RRF_NOEXPAND, RRF_RT_ANY,
};
use windows_sys::Win32::UI::Shell::{
    ILFree, SHOpenFolderAndSelectItems, SHParseDisplayName, ShellExecuteW,
};
use windows_sys::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;

use super::autostart::Entry;
use super::command::{self, Claim};
use crate::base::win::{RegKey, wide};
use crate::base::{Failure, FailureKind, background, edition};

pub use second::hands_over;

const RUN: &str = r"Software\Microsoft\Windows\CurrentVersion\Run";
/// Where the task manager and the settings say what the user has turned off.
const APPROVED: &str = r"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
const CLASSES: &str = r"Software\Classes";
const CHOICES: &str = r"Software\Microsoft\Windows\Shell\Associations\UrlAssociations";
const SETTINGS: &str = "ms-settings:startupapps";

/// The first byte is odd once the user has turned it off.
const APPROVED_ON: [u8; 12] = [2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];

fn failed(code: &'static str, status: u32) -> Failure {
    let error = std::io::Error::from_raw_os_error(status.cast_signed());
    Failure::from_io(code, &error)
}

fn program() -> Result<PathBuf, Failure> {
    std::env::current_exe().map_err(|error| Failure::from_io("launch.no-program", &error))
}

/// A key that is not there is no failure.
fn open(root: HKEY, path: &str) -> Result<Option<RegKey>, Failure> {
    match RegKey::try_open(root, path, KEY_READ) {
        Ok(key) => Ok(Some(key)),
        Err(ERROR_FILE_NOT_FOUND) => Ok(None),
        Err(status) => Err(failed("launch.registry", status)),
    }
}

pub fn entry() -> Result<Entry, Failure> {
    let name = edition::chosen()?.display_name;
    let Some(run) = open(HKEY_CURRENT_USER, RUN)? else {
        return Ok(Entry::Absent);
    };
    match run.value(name, RRF_RT_ANY | RRF_NOEXPAND) {
        Err(ERROR_FILE_NOT_FOUND) => return Ok(Entry::Absent),
        Err(status) => return Err(failed("launch.registry", status)),
        Ok(_) => {}
    }
    let is_off = open(HKEY_CURRENT_USER, APPROVED)?
        .and_then(|approved| approved.binary(name))
        .and_then(|state| state.first().copied())
        .is_some_and(|first| first % 2 == 1);
    let wanted = command::at_login(&program()?);
    Ok(if is_off {
        Entry::TurnedOff
    } else if run.string(name) == Some(wanted) {
        Entry::Current
    } else {
        Entry::Outdated
    })
}

pub fn write_entry(enabled: bool) -> Result<(), Failure> {
    let name = edition::chosen()?.display_name;
    let failed = |status| failed("launch.autostart", status);
    if enabled {
        let run = RegKey::create(HKEY_CURRENT_USER, RUN, KEY_SET_VALUE).map_err(failed)?;
        let approved =
            RegKey::create(HKEY_CURRENT_USER, APPROVED, KEY_SET_VALUE).map_err(failed)?;
        run.write_string(name, &command::at_login(&program()?))
            .map_err(failed)?;
        return approved.write_binary(name, &APPROVED_ON).map_err(failed);
    }
    for path in [RUN, APPROVED] {
        match RegKey::try_open(HKEY_CURRENT_USER, path, KEY_SET_VALUE) {
            Ok(key) => key.delete_value(name).map_err(failed)?,
            Err(ERROR_FILE_NOT_FOUND) => {}
            Err(status) => return Err(failed(status)),
        }
    }
    Ok(())
}

pub fn forget() -> Result<(), Failure> {
    let edition = edition::chosen()?;
    let program = program()?;
    let is_ours = |command: &str| command::starts(command, &program);
    let run = open(HKEY_CURRENT_USER, RUN)?;
    let entry = match run.and_then(|run| run.string(edition.display_name)) {
        Some(command) if is_ours(&command) => write_entry(false),
        _ => Ok(()),
    };
    let schemes = edition.schemes.iter().map(|scheme| {
        let class = format!(r"{CLASSES}\{scheme}");
        match written_command(HKEY_CURRENT_USER, &class) {
            Some(command) if is_ours(&command) => {
                RegKey::try_open(HKEY_CURRENT_USER, CLASSES, KEY_ALL_ACCESS)
                    .and_then(|classes| classes.delete_tree(scheme))
                    .map_err(|status| failed("launch.scheme", status))
            }
            _ => Ok(()),
        }
    });
    schemes.fold(entry, Result::and)
}

pub async fn open_autostart_settings() -> Result<(), Failure> {
    background::blocking(|| {
        in_apartment(|| {
            let target = wide(SETTINGS);
            // SAFETY: the address is nul-terminated and outlives the call, and every other
            // pointer may be null.
            let result = unsafe {
                ShellExecuteW(
                    null_mut(),
                    null(),
                    target.as_ptr(),
                    null(),
                    null(),
                    SW_SHOWNORMAL,
                )
            };
            // Up to 32 it is the number of an error and no handle.
            match result as isize {
                33.. => Ok(()),
                code => Err(Failure::new(FailureKind::Other, "launch.settings")
                    .with_os_code(i32::try_from(code).unwrap_or_default())),
            }
        })
    })
    .await
}

/// The command that a link starts, whoever in the computer has said so: the choice of
/// the user goes before what the programs wrote.
fn command_of(scheme: &str) -> Option<String> {
    let chosen = RegKey::open(
        HKEY_CURRENT_USER,
        &format!(r"{CHOICES}\{scheme}\UserChoice"),
    )
    .and_then(|choice| choice.string("ProgId"));
    let class = chosen.as_deref().unwrap_or(scheme);
    written_command(HKEY_CLASSES_ROOT, class)
}

fn written_command(root: HKEY, class: &str) -> Option<String> {
    RegKey::open(root, &format!(r"{class}\shell\open\command"))?.string("")
}

pub fn register_schemes() -> Result<Vec<String>, Failure> {
    let edition = edition::chosen()?;
    let program = program()?;
    let mut ours = Vec::new();
    for &scheme in edition.schemes {
        let now = command_of(scheme);
        let claim = command::claim(now.as_deref(), &program, Path::exists);
        if claim == Claim::Write
            && let Err(failure) = write_scheme(scheme, edition.display_name, &program)
        {
            log::warn!("{scheme} was not claimed: {failure}");
        }
        let now = command_of(scheme).as_deref().and_then(command::program);
        if now.is_some_and(|now| command::is_same_program(&now, &program)) {
            ours.push(scheme.to_owned());
        }
    }
    Ok(ours)
}

fn write_scheme(scheme: &str, name: &str, program: &Path) -> Result<(), Failure> {
    let failed = |status| failed("launch.scheme", status);
    let create = |path: &str| {
        let path = format!(r"{CLASSES}\{path}");
        RegKey::create(HKEY_CURRENT_USER, &path, KEY_SET_VALUE).map_err(failed)
    };
    let class = create(scheme)?;
    class
        .write_string("", &format!("URL:{name}"))
        .and_then(|()| class.write_string("URL Protocol", ""))
        .map_err(failed)?;
    create(&format!(r"{scheme}\shell\open\command"))?
        .write_string("", &command::for_links(program))
        .map_err(failed)
}

pub async fn reveal(path: String) -> Result<(), Failure> {
    background::blocking(move || in_apartment(|| select(&path))).await
}

fn select(path: &str) -> Result<(), Failure> {
    let path = wide(path.replace('/', r"\"));
    let mut item = null_mut();
    // SAFETY: the path is nul-terminated, and what may not be null is not.
    let status = unsafe { SHParseDisplayName(path.as_ptr(), null_mut(), &mut item, 0, null_mut()) };
    if status < 0 || item.is_null() {
        return Err(Failure::new(FailureKind::Other, "launch.reveal").with_os_code(status));
    }
    // SAFETY: an item of its own means its folder opens with it selected, and the item is
    // freed once, by the function for it.
    let status = unsafe {
        let status = SHOpenFolderAndSelectItems(item, 0, null(), 0);
        ILFree(item);
        status
    };
    if status < 0 {
        return Err(Failure::new(FailureKind::Other, "launch.reveal").with_os_code(status));
    }
    Ok(())
}

/// The shell wants COM on the thread that asks it for something.
fn in_apartment<T>(work: impl FnOnce() -> Result<T, Failure>) -> Result<T, Failure> {
    let kind = (COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE) as u32;
    // SAFETY: undone below on the same thread, and only when it worked.
    let status = unsafe { CoInitializeEx(null(), kind) };
    let result = work();
    if status >= 0 {
        // SAFETY: as above.
        unsafe { CoUninitialize() };
    }
    result
}

pub fn machine_dword(key: &str, value: &str) -> Option<u32> {
    RegKey::open(HKEY_LOCAL_MACHINE, key)?.dword(value)
}
