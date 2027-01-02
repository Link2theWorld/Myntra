use std::ffi::c_void;
use std::ptr::{null, null_mut};

use windows_sys::Win32::Foundation::{
    CloseHandle, ERROR_SUCCESS, HANDLE, INVALID_HANDLE_VALUE, WIN32_ERROR,
};
use windows_sys::Win32::NetworkManagement::IpHelper::{
    CancelMibChangeNotify2, MIB_IPFORWARD_ROW2, MIB_IPINTERFACE_ROW, MIB_NOTIFICATION_TYPE,
    MIB_UNICASTIPADDRESS_ROW, NotifyIpInterfaceChange, NotifyRouteChange2,
    NotifyUnicastIpAddressChange,
};
use windows_sys::Win32::Networking::WinSock::AF_UNSPEC;
use windows_sys::Win32::System::Registry::{
    HKEY, HKEY_LOCAL_MACHINE, KEY_NOTIFY, REG_NOTIFY_CHANGE_LAST_SET, REG_NOTIFY_CHANGE_NAME,
    REG_NOTIFY_THREAD_AGNOSTIC, RegCloseKey, RegNotifyChangeKeyValue, RegOpenKeyExW,
};
use windows_sys::Win32::System::Threading::{
    CreateEventW, INFINITE, RegisterWaitForSingleObject, UnregisterWaitEx, WT_EXECUTEDEFAULT,
};

use crate::base::{Failure, FailureKind, win};
use crate::network::watch::Bell;

const CARDS: [&str; 2] = [
    r"SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces",
    r"SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces",
];

/// Everything the system calls back on, until this is dropped. In the order of the
/// fields, the bell goes last, when nobody can ring it any more.
pub struct Ears {
    notifications: Vec<HANDLE>,
    _settings: Vec<Settings>,
    bell: Box<Bell>,
}

// SAFETY: the handles belong to the process and not to a thread.
unsafe impl Send for Ears {}

impl Ears {
    pub fn open(bell: &Bell) -> Result<Self, Failure> {
        let mut ears = Self {
            notifications: Vec::new(),
            _settings: Vec::new(),
            bell: Box::new(bell.clone()),
        };
        ears.notify("network.cards", |bell, handle| {
            // SAFETY: the bell outlives the notification, which ends in `drop`.
            unsafe { NotifyIpInterfaceChange(AF_UNSPEC, Some(card_changed), bell, 0, handle) }
        })?;
        ears.notify("network.addresses", |bell, handle| {
            // SAFETY: as above.
            unsafe {
                NotifyUnicastIpAddressChange(AF_UNSPEC, Some(address_changed), bell, 0, handle)
            }
        })?;
        ears.notify("network.routes", |bell, handle| {
            // SAFETY: as above.
            unsafe { NotifyRouteChange2(AF_UNSPEC, Some(route_changed), bell, 0, handle) }
        })?;
        for path in CARDS {
            match Settings::watch(path, bell) {
                Ok(settings) => ears._settings.push(settings),
                // The servers are still compared each time that something else moves.
                Err(failure) => log::warn!("the servers for names are not watched: {failure}"),
            }
        }
        Ok(ears)
    }

    fn notify(
        &mut self,
        code: &'static str,
        ask: impl FnOnce(*const c_void, *mut HANDLE) -> WIN32_ERROR,
    ) -> Result<(), Failure> {
        let mut handle = null_mut();
        let status = ask((&raw const *self.bell).cast(), &mut handle);
        check(code, status)?;
        self.notifications.push(handle);
        Ok(())
    }
}

impl Drop for Ears {
    fn drop(&mut self) {
        for &handle in &self.notifications {
            // SAFETY: it was opened by this, and this is not a call from the system, for
            // which it would wait.
            unsafe { CancelMibChangeNotify2(handle) };
        }
    }
}

fn check(code: &'static str, status: WIN32_ERROR) -> Result<(), Failure> {
    if status == ERROR_SUCCESS {
        Ok(())
    } else {
        Err(Failure::new(FailureKind::Other, code).with_os_code(status as i32))
    }
}

unsafe extern "system" fn card_changed(
    bell: *const c_void,
    _: *const MIB_IPINTERFACE_ROW,
    _: MIB_NOTIFICATION_TYPE,
) {
    ring(bell);
}

unsafe extern "system" fn address_changed(
    bell: *const c_void,
    _: *const MIB_UNICASTIPADDRESS_ROW,
    _: MIB_NOTIFICATION_TYPE,
) {
    ring(bell);
}

unsafe extern "system" fn route_changed(
    bell: *const c_void,
    _: *const MIB_IPFORWARD_ROW2,
    _: MIB_NOTIFICATION_TYPE,
) {
    ring(bell);
}

fn ring(bell: *const c_void) {
    // SAFETY: it is what `Ears` gave to the system, and outlives the notification.
    unsafe { &*bell.cast::<Bell>() }.ring();
}

struct Settings {
    wait: HANDLE,
    _key: Box<Key>,
}

/// What the system hands to the threads that it calls back on.
struct Key {
    key: HKEY,
    changed: HANDLE,
    bell: Bell,
}

impl Settings {
    fn watch(path: &str, bell: &Bell) -> Result<Self, Failure> {
        let path = win::wide(path);
        let mut key = null_mut();
        // SAFETY: the path is nul-terminated, and both outlive the call.
        let status =
            unsafe { RegOpenKeyExW(HKEY_LOCAL_MACHINE, path.as_ptr(), 0, KEY_NOTIFY, &mut key) };
        check("network.servers", status)?;
        // SAFETY: an event without a name and with the usual rights.
        let changed = unsafe { CreateEventW(null(), 0, 0, null()) };
        let key = Box::new(Key {
            key,
            changed,
            bell: bell.clone(),
        });
        check("network.servers", key.listen())?;
        let mut wait = null_mut();
        // SAFETY: the key outlives the wait, which ends in `drop`.
        let is_waiting = unsafe {
            RegisterWaitForSingleObject(
                &mut wait,
                key.changed,
                Some(settings_changed),
                (&raw const *key).cast(),
                INFINITE,
                WT_EXECUTEDEFAULT,
            )
        };
        if is_waiting == 0 {
            return Err(Failure::last_os("network.servers"));
        }
        Ok(Self { wait, _key: key })
    }
}

impl Drop for Settings {
    fn drop(&mut self) {
        // SAFETY: this waits for the last call, after which nobody uses the key.
        unsafe { UnregisterWaitEx(self.wait, INVALID_HANDLE_VALUE) };
    }
}

impl Key {
    /// Once. After that it has to be asked again.
    fn listen(&self) -> WIN32_ERROR {
        // SAFETY: both handles are open for as long as this is.
        unsafe {
            RegNotifyChangeKeyValue(
                self.key,
                1,
                REG_NOTIFY_CHANGE_NAME | REG_NOTIFY_CHANGE_LAST_SET | REG_NOTIFY_THREAD_AGNOSTIC,
                self.changed,
                1,
            )
        }
    }
}

impl Drop for Key {
    fn drop(&mut self) {
        // SAFETY: opened by this, and closed nowhere else. One that could not be opened
        // is null, which the call refuses.
        unsafe {
            RegCloseKey(self.key);
            CloseHandle(self.changed);
        }
    }
}

unsafe extern "system" fn settings_changed(key: *mut c_void, _: u8) {
    // SAFETY: it is what `Settings` gave to the system, and outlives the wait.
    let key = unsafe { &*key.cast_const().cast::<Key>() };
    // Before anybody looks, so that a change in the meantime is told as well.
    match check("network.servers", key.listen()) {
        Ok(()) => key.bell.ring(),
        Err(failure) => key.bell.deaf(failure),
    }
}
