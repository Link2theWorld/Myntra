//! The connections of WinINet: the local network, and each dial-up or VPN connection.
//! A program of the system that runs as a service does not look at any of them.

mod desktop;
mod library;

use std::os::windows::io::{AsRawHandle, FromRawHandle, OwnedHandle};
use std::ptr::{null, null_mut};
use std::thread::{self, JoinHandle};

use serde_json::{Value, json};
use windows_sys::Win32::Foundation::{GlobalFree, HANDLE, WAIT_OBJECT_0};
use windows_sys::Win32::Globalization::{CP_ACP, WC_NO_BEST_FIT_CHARS, WideCharToMultiByte};
use windows_sys::Win32::NetworkManagement::Rras::{ERROR_BUFFER_TOO_SMALL, RASENTRYNAMEW};
use windows_sys::Win32::Networking::WinInet::{
    INTERNET_OPTION_PER_CONNECTION_OPTION, INTERNET_OPTION_REFRESH,
    INTERNET_OPTION_SETTINGS_CHANGED, INTERNET_PER_CONN_AUTOCONFIG_URL, INTERNET_PER_CONN_FLAGS,
    INTERNET_PER_CONN_FLAGS_UI, INTERNET_PER_CONN_OPTION_LISTW, INTERNET_PER_CONN_OPTIONW,
    INTERNET_PER_CONN_PROXY_BYPASS, INTERNET_PER_CONN_PROXY_SERVER, PROXY_TYPE_AUTO_DETECT,
    PROXY_TYPE_AUTO_PROXY_URL, PROXY_TYPE_DIRECT, PROXY_TYPE_PROXY,
};
use windows_sys::Win32::System::Registry::{
    HKEY, HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE, KEY_NOTIFY, REG_NOTIFY_CHANGE_LAST_SET,
    RegCloseKey, RegNotifyChangeKeyValue, RegOpenKeyExW,
};
use windows_sys::Win32::System::Threading::{
    CreateEventW, INFINITE, SetEvent, WaitForMultipleObjects,
};

use windows_sys::Win32::UI::WindowsAndMessaging::{
    ENDSESSION_CLOSEAPP, GetSystemMetrics, SM_SHUTTINGDOWN, WM_ENDSESSION,
};

pub use desktop::{ask, desktop_user, language, open_again, whose_desktop_is_it};
use library::function;

use super::Farewell;
use super::layout::Layout;
use super::layout::piece::{BYPASS, DISCOVERY, PROXY, SCRIPT};
use super::system::{Place, Settings, System};
use crate::base::message_thread::{self, Subscription};
use crate::base::win::{RegKey, text_at, text_in, wide};
use crate::base::{Failure, FailureKind};

const SETTINGS: &str = r"Software\Microsoft\Windows\CurrentVersion\Internet Settings";
const POLICIES: &str = r"SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\Internet Settings";
const LAN: &str = "lan";

type QueryOption = unsafe extern "system" fn(HANDLE, u32, *mut core::ffi::c_void, *mut u32) -> i32;
type SetOption = unsafe extern "system" fn(HANDLE, u32, *const core::ffi::c_void, u32) -> i32;
type EnumEntries = unsafe extern "system" fn(
    *const u16,
    *const u16,
    *mut RASENTRYNAMEW,
    *mut u32,
    *mut u32,
) -> u32;

#[derive(Default)]
pub struct Here;

impl System for Here {
    fn places(&mut self) -> Result<Vec<Place>, Failure> {
        let place = |id: String, name: String| Place {
            id,
            name,
            layout: Layout::Windows,
            is_unsure: false,
            is_copy: false,
        };
        let lan = place(LAN.to_owned(), "LAN".to_owned());
        let others = match connections() {
            Ok(names) => names,
            Err(failure) => {
                log::warn!("only the local network is known: {failure}");
                Vec::new()
            }
        };
        let (others, unknown): (Vec<_>, Vec<_>) = others
            .into_iter()
            .partition(|name| is_known_to_wininet(name));
        if !unknown.is_empty() {
            log::warn!(
                "{} connections have a name Windows cannot set",
                unknown.len()
            );
        }
        let others = others
            .into_iter()
            .map(|name| place(format!("ras:{name}"), name));
        Ok([lan].into_iter().chain(others).collect())
    }

    fn read(&mut self, place: &Place) -> Result<Option<Settings>, Failure> {
        let connection = connection_of(place);
        if let Some(name) = connection
            && !connections()?.iter().any(|known| known == name)
        {
            return Ok(None);
        }
        read(connection).map(Some)
    }

    fn write(&mut self, place: &Place, _: &Settings, then: &Settings) -> Result<(), Failure> {
        let policies = RegKey::open(HKEY_LOCAL_MACHINE, POLICIES);
        if policies.and_then(|key| key.dword("ProxySettingsPerUser")) == Some(0) {
            return Err(Failure::new(FailureKind::ManagedByAdmin, "proxy.managed"));
        }
        write(connection_of(place), then)
    }

    fn finish(&mut self) -> Result<(), Failure> {
        let set: SetOption = function("wininet.dll", c"InternetSetOptionW")?;
        for option in [INTERNET_OPTION_SETTINGS_CHANGED, INTERNET_OPTION_REFRESH] {
            // SAFETY: these two take nothing.
            if unsafe { set(null_mut(), option, null(), 0) } == 0 {
                return Err(Failure::last_os("proxy.wininet"));
            }
        }
        Ok(())
    }
}

fn connection_of(place: &Place) -> Option<&str> {
    place.id.strip_prefix("ras:")
}

fn read(connection: Option<&str>) -> Result<Settings, Failure> {
    let mut options = [
        INTERNET_PER_CONN_FLAGS_UI,
        INTERNET_PER_CONN_PROXY_SERVER,
        INTERNET_PER_CONN_PROXY_BYPASS,
        INTERNET_PER_CONN_AUTOCONFIG_URL,
    ]
    .map(|option| INTERNET_PER_CONN_OPTIONW {
        dwOption: option,
        ..Default::default()
    });
    if let Err(failure) = query(connection, &mut options) {
        // Older ones do not know what the settings page shows.
        log::debug!("the first way of reading the flags failed: {failure}");
        options[0].dwOption = INTERNET_PER_CONN_FLAGS;
        query(connection, &mut options)?;
    }
    // SAFETY: the first is a number.
    let flags = unsafe { options[0].Value.dwValue };
    let [server, bypass, script] = [1, 2, 3].map(|at| {
        // SAFETY: the others are strings or null, and ours to free.
        unsafe {
            let text = options[at].Value.pszValue;
            let copy = text_at(text);
            GlobalFree(text.cast());
            copy
        }
    });
    let is = |flag: u32| flags & flag != 0;
    Ok(Settings::from([
        (
            PROXY.to_owned(),
            json!({"on": is(PROXY_TYPE_PROXY), "server": server}),
        ),
        (
            SCRIPT.to_owned(),
            json!({"on": is(PROXY_TYPE_AUTO_PROXY_URL), "url": script}),
        ),
        (DISCOVERY.to_owned(), json!(is(PROXY_TYPE_AUTO_DETECT))),
        (BYPASS.to_owned(), json!(bypass)),
    ]))
}

fn query(
    connection: Option<&str>,
    options: &mut [INTERNET_PER_CONN_OPTIONW],
) -> Result<(), Failure> {
    let query: QueryOption = function("wininet.dll", c"InternetQueryOptionW")?;
    let mut connection = connection.map(wide);
    let mut list = list_of(connection.as_deref_mut(), options);
    let mut size = list.dwSize;
    // SAFETY: the list, the name and the options outlive the call.
    let is_told = unsafe {
        query(
            null_mut(),
            INTERNET_OPTION_PER_CONNECTION_OPTION,
            (&raw mut list).cast(),
            &mut size,
        )
    };
    if is_told == 0 {
        return Err(Failure::last_os("proxy.wininet"));
    }
    Ok(())
}

fn write(connection: Option<&str>, then: &Settings) -> Result<(), Failure> {
    let set: SetOption = function("wininet.dll", c"InternetSetOptionW")?;
    let at = |name: &str| then.get(name).unwrap_or(&Value::Null);
    let text = |value: &Value| wide(value.as_str().unwrap_or_default());
    let mut flags = PROXY_TYPE_DIRECT;
    for (is_on, flag) in [
        (&at(PROXY)["on"], PROXY_TYPE_PROXY),
        (&at(SCRIPT)["on"], PROXY_TYPE_AUTO_PROXY_URL),
        (at(DISCOVERY), PROXY_TYPE_AUTO_DETECT),
    ] {
        if *is_on == json!(true) {
            flags |= flag;
        }
    }
    let mut server = text(&at(PROXY)["server"]);
    let mut bypass = text(at(BYPASS));
    let mut script = text(&at(SCRIPT)["url"]);
    let mut options = [INTERNET_PER_CONN_OPTIONW::default(); 4];
    options[0].dwOption = INTERNET_PER_CONN_FLAGS;
    options[0].Value.dwValue = flags;
    let texts = [
        (INTERNET_PER_CONN_PROXY_SERVER, &mut server),
        (INTERNET_PER_CONN_PROXY_BYPASS, &mut bypass),
        (INTERNET_PER_CONN_AUTOCONFIG_URL, &mut script),
    ];
    for (option, (name, text)) in options[1..].iter_mut().zip(texts) {
        option.dwOption = name;
        option.Value.pszValue = text.as_mut_ptr();
    }
    let mut connection = connection.map(wide);
    let list = list_of(connection.as_deref_mut(), &mut options);
    // SAFETY: the list and everything it points to outlive the call, and every string
    // ends in a nul.
    let is_set = unsafe {
        set(
            null_mut(),
            INTERNET_OPTION_PER_CONNECTION_OPTION,
            (&raw const list).cast(),
            list.dwSize,
        )
    };
    if is_set == 0 {
        return Err(Failure::last_os("proxy.wininet"));
    }
    Ok(())
}

fn list_of(
    connection: Option<&mut [u16]>,
    options: &mut [INTERNET_PER_CONN_OPTIONW],
) -> INTERNET_PER_CONN_OPTION_LISTW {
    INTERNET_PER_CONN_OPTION_LISTW {
        dwSize: size_of::<INTERNET_PER_CONN_OPTION_LISTW>() as u32,
        pszConnection: connection.map_or(null_mut(), |name| name.as_mut_ptr()),
        dwOptionCount: options.len() as u32,
        dwOptionError: 0,
        pOptions: options.as_mut_ptr(),
    }
}

/// WinINet turns the name into the language of the computer, with question marks for
/// what is not in it, and then writes settings for a connection that nobody has.
fn is_known_to_wininet(name: &str) -> bool {
    let name: Vec<u16> = name.encode_utf16().collect();
    let mut is_changed = 0;
    // SAFETY: the name says its length, and no room is given, so none is written to.
    let length = unsafe {
        WideCharToMultiByte(
            CP_ACP,
            WC_NO_BEST_FIT_CHARS,
            name.as_ptr(),
            name.len() as i32,
            null_mut(),
            0,
            null(),
            &mut is_changed,
        )
    };
    length > 0 && is_changed == 0
}

/// Of this user and of everybody.
fn connections() -> Result<Vec<String>, Failure> {
    let list: EnumEntries = function("rasapi32.dll", c"RasEnumEntriesW")?;
    let mut entries = vec![RASENTRYNAMEW::default(); 1];
    for _ in 0..4 {
        entries[0].dwSize = size_of::<RASENTRYNAMEW>() as u32;
        let mut size = (entries.len() * size_of::<RASENTRYNAMEW>()) as u32;
        let mut count = 0;
        // SAFETY: `size` is the size of the entries, and the first says how long one is.
        let status = unsafe { list(null(), null(), entries.as_mut_ptr(), &mut size, &mut count) };
        match status {
            0 => {
                let mut names: Vec<String> = entries
                    .iter()
                    .take(count as usize)
                    .map(|entry| text_in(&entry.szEntryName))
                    .collect();
                names.sort();
                names.dedup();
                return Ok(names);
            }
            ERROR_BUFFER_TOO_SMALL => {
                let needed = size as usize / size_of::<RASENTRYNAMEW>() + 1;
                entries.resize(needed.max(entries.len() + 1), RASENTRYNAMEW::default());
            }
            _ => {
                return Err(Failure::new(FailureKind::Other, "proxy.connections")
                    .with_os_code(status as i32));
            }
        }
    }
    Err(Failure::new(FailureKind::Busy, "proxy.connections"))
}

/// Says when somebody writes proxy settings, until it is dropped.
pub struct Changes {
    stop: OwnedHandle,
    thread: Option<JoinHandle<()>>,
}

impl Changes {
    pub fn listen(notify: impl Fn() + Send + Sync + 'static) -> Result<Self, Failure> {
        let stop = event()?;
        let stopped = stop
            .try_clone()
            .map_err(|error| Failure::from_io("proxy.listen", &error))?;
        let connections = format!(r"{SETTINGS}\Connections");
        let keys = [Watched::open(SETTINGS)?, Watched::open(&connections)?];
        let thread = thread::Builder::new()
            .name("myntra-proxy-changes".to_owned())
            .spawn(move || {
                let events = [&stopped, &keys[0].event, &keys[1].event];
                let handles = events.map(|event| event.as_raw_handle());
                loop {
                    if let Some(key) = keys.iter().find(|key| !key.arm()) {
                        log::error!("{} is not watched any more", key.name);
                        return;
                    }
                    // SAFETY: the handles stay open for as long as `keys` lives.
                    let which = unsafe { WaitForMultipleObjects(3, handles.as_ptr(), 0, INFINITE) };
                    if which == WAIT_OBJECT_0 || which > WAIT_OBJECT_0 + 2 {
                        return;
                    }
                    notify();
                }
            })
            .map_err(|error| Failure::from_io("proxy.listen", &error))?;
        Ok(Self {
            stop,
            thread: Some(thread),
        })
    }
}

impl Drop for Changes {
    fn drop(&mut self) {
        // SAFETY: the handle is open.
        unsafe { SetEvent(self.stop.as_raw_handle()) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

/// Hears that the session ends, which is all the warning there is. Whoever does not hang
/// on then is ended at once.
pub struct Ending(#[expect(dead_code, reason = "dropping it stops the messages")] Subscription);

impl Ending {
    pub fn listen(leave: impl Fn(Farewell) + Send + Sync + 'static) -> Result<Self, Failure> {
        let subscription = message_thread::listen(&[WM_ENDSESSION], move |message| {
            if message.wparam != 0 {
                let is_update = message.lparam & ENDSESSION_CLOSEAPP as isize != 0;
                leave(if is_update {
                    Farewell::Update
                } else {
                    Farewell::Session
                });
            }
            None
        })?;
        Ok(Self(subscription))
    }
}

pub fn is_session_over() -> bool {
    // SAFETY: has no preconditions.
    unsafe { GetSystemMetrics(SM_SHUTTINGDOWN) != 0 }
}

struct Watched {
    name: String,
    key: HKEY,
    event: OwnedHandle,
}

// SAFETY: a key handle belongs to the process, not to the thread that opened it.
unsafe impl Send for Watched {}

impl Watched {
    fn open(path: &str) -> Result<Self, Failure> {
        let event = event()?;
        let mut key = null_mut();
        let name = wide(path);
        // SAFETY: the path ends in a nul, and both outlive the call.
        let status =
            unsafe { RegOpenKeyExW(HKEY_CURRENT_USER, name.as_ptr(), 0, KEY_NOTIFY, &mut key) };
        if status != 0 {
            return Err(
                Failure::new(FailureKind::Other, "proxy.listen").with_os_code(status as i32)
            );
        }
        Ok(Self {
            name: path.to_owned(),
            key,
            event,
        })
    }

    /// Asked once it tells once. Asked again while it still has to tell, it stays so.
    fn arm(&self) -> bool {
        // SAFETY: both handles are open, and the event outlives the key.
        let status = unsafe {
            RegNotifyChangeKeyValue(
                self.key,
                0,
                REG_NOTIFY_CHANGE_LAST_SET,
                self.event.as_raw_handle(),
                1,
            )
        };
        status == 0
    }
}

impl Drop for Watched {
    fn drop(&mut self) {
        // SAFETY: open, and closed only here.
        unsafe { RegCloseKey(self.key) };
    }
}

/// Resets itself once somebody has waited for it.
fn event() -> Result<OwnedHandle, Failure> {
    // SAFETY: gives a new handle, or null.
    let event = unsafe { CreateEventW(null(), 0, 0, null()) };
    if event.is_null() {
        return Err(Failure::last_os("proxy.listen"));
    }
    // SAFETY: not null, and nobody else owns it.
    Ok(unsafe { OwnedHandle::from_raw_handle(event) })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::proxy::layout::tests::untouched;

    #[test]
    fn the_connections_of_this_computer_can_be_read() {
        let mut system = Here;
        let places = system.places().unwrap();
        assert_eq!(places[0].id, LAN);
        for place in &places {
            let settings = system.read(place).unwrap().unwrap();
            assert_eq!(
                settings.keys().collect::<Vec<_>>(),
                untouched(Layout::Windows).keys().collect::<Vec<_>>()
            );
        }
        let gone = Place {
            id: "ras:no such connection".to_owned(),
            ..places[0].clone()
        };
        assert_eq!(system.read(&gone), Ok(None));
    }

    #[test]
    fn a_name_that_would_come_out_differently_is_left_alone() {
        assert!(is_known_to_wininet("Office VPN 2"));
        assert!(!is_known_to_wininet("\u{1f310} VPN"));
    }

    #[test]
    fn listening_ends_when_it_is_dropped() {
        let begun = std::time::Instant::now();
        drop(Changes::listen(|| {}).unwrap());
        assert!(begun.elapsed() < std::time::Duration::from_secs(2));
    }
}
