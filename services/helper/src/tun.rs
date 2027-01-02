//! The name the TUN goes by, which every program can read, and whether the
//! adapter of that name is the Core's own.

use std::io;

#[cfg(all(windows, feature = "windows-service", concord_edition, test))]
pub(crate) use platform::platform_tests::held;
#[cfg(windows)]
pub(crate) use platform::{describe_adapter, is_own};
#[cfg(all(windows, feature = "windows-service", concord_edition))]
pub(crate) use platform::{draw_adapter, with_free_lock};
pub(crate) use platform::{free_name, own_adapter_id, own_tun};

fn not_ours(message: &str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidInput, message)
}

#[cfg(any(windows, target_os = "linux", test))]
fn first_free(
    stem: &str,
    from: u32,
    mut taken: impl FnMut(&str) -> io::Result<bool>,
) -> io::Result<String> {
    for number in from..from + 1000 {
        let name = format!("{stem}{number}");
        if !taken(&name)? {
            return Ok(name);
        }
    }
    Err(io::Error::other(format!("no free {stem} name is left")))
}

/// What Windows calls a wired adapter, by primary language.
#[cfg(any(windows, test))]
const WIRED: [(u16, &str); 4] = [
    (0x04, "以太网"),
    (0x11, "イーサネット"),
    (0x12, "이더넷"),
    (0x09, "Ethernet"),
];
#[cfg(any(windows, test))]
const TRADITIONAL_WIRED: (&[u16], &str) = (&[0x0404, 0x0c04, 0x1404], "乙太網路");

/// The adapters already there tell best, as the language can change later.
#[cfg(any(windows, test))]
fn wired_stem<'a>(names: impl Iterator<Item = &'a str>, language: u16) -> &'static str {
    let known = || {
        WIRED
            .iter()
            .map(|(_, stem)| *stem)
            .chain([TRADITIONAL_WIRED.1])
    };
    for name in names {
        let stem = name
            .trim_end_matches(|digit: char| digit.is_ascii_digit())
            .trim_end();
        if let Some(found) = known().find(|known| *known == stem) {
            return found;
        }
    }
    if TRADITIONAL_WIRED.0.contains(&language) {
        return TRADITIONAL_WIRED.1;
    }
    WIRED
        .iter()
        .find(|(primary, _)| *primary == language & 0x3ff)
        .map_or("Ethernet", |(_, stem)| *stem)
}

/// What the Core numbers its adapter on Windows and the lock it holds as long as
/// that is there. There is no `Debug`, so that neither gets into a log.
#[cfg(any(windows, test))]
#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) struct Adapter {
    id: u128,
    lock: u128,
}

#[cfg(any(windows, test))]
impl Adapter {
    fn from_random(bytes: [u8; 32]) -> Self {
        let guid = |bytes: &[u8]| {
            let random = bytes
                .iter()
                .fold(0, |bits, byte| bits << 8 | u128::from(*byte));
            random & !(0xf000 << 64 | 0xc << 60) | 0x4000 << 64 | 0x8 << 60
        };
        Self {
            id: guid(&bytes[..16]),
            lock: guid(&bytes[16..]),
        }
    }
}

#[cfg(any(all(windows, feature = "windows-service", concord_edition), test))]
impl Adapter {
    pub(crate) fn record(&self) -> String {
        format!("{}\n{}\n", guid_text(self.id), guid_text(self.lock))
    }

    /// Takes only what [`Self::record`] writes.
    pub(crate) fn parse(record: &str) -> Option<Self> {
        let number = |text: &str| {
            let digits: String = text.chars().filter(char::is_ascii_hexdigit).collect();
            u128::from_str_radix(&digits, 16).ok()
        };
        let (id, lock) = record.split_once('\n')?;
        let adapter = Self {
            id: number(id)?,
            lock: number(lock)?,
        };
        let random = |id: u128| id >> 76 & 0xf == 4 && id >> 62 & 0b11 == 0b10;
        (adapter.record() == record
            && adapter.id != adapter.lock
            && random(adapter.id)
            && random(adapter.lock))
        .then_some(adapter)
    }
}

#[cfg(any(windows, test))]
fn guid_text(id: u128) -> String {
    let part = |shift: u32, bits: u32| (id >> shift) & ((1 << bits) - 1);
    format!(
        "{{{:08X}-{:04X}-{:04X}-{:04X}-{:012X}}}",
        part(96, 32),
        part(80, 16),
        part(64, 16),
        part(48, 16),
        part(0, 48)
    )
}

/// The records of adapters that are gone count too.
#[cfg(any(windows, test))]
fn another_has(name: &str, own: u128, registered: &[(String, String)]) -> bool {
    let name = name.to_lowercase();
    registered
        .iter()
        .any(|(id, held)| held.to_lowercase() == name && !id.eq_ignore_ascii_case(&guid_text(own)))
}

#[cfg(any(target_os = "linux", test))]
fn holds_tun(fdinfo: &str, name: &str) -> bool {
    fdinfo
        .lines()
        .filter_map(|line| line.strip_prefix("iff:"))
        .any(|held| held.trim() == name)
}

#[cfg(not(windows))]
fn unnumbered() -> io::Result<String> {
    Err(io::Error::new(
        io::ErrorKind::Unsupported,
        "only Windows numbers its adapters",
    ))
}

#[cfg(windows)]
mod platform {
    use super::*;
    use std::process::Command;
    use std::ptr::null_mut;
    use std::sync::{Mutex, MutexGuard, PoisonError};
    use windows_sys::core::GUID;
    use windows_sys::Win32::Foundation::{
        CloseHandle, GetLastError, ERROR_FILE_NOT_FOUND, NO_ERROR,
    };
    use windows_sys::Win32::Globalization::GetSystemDefaultUILanguage;
    use windows_sys::Win32::NetworkManagement::IpHelper::{
        ConvertInterfaceAliasToLuid, ConvertInterfaceLuidToGuid,
    };
    use windows_sys::Win32::NetworkManagement::Ndis::NET_LUID_LH;
    use windows_sys::Win32::Security::Cryptography::{
        BCryptGenRandom, BCRYPT_USE_SYSTEM_PREFERRED_RNG,
    };
    use windows_sys::Win32::System::Threading::{OpenMutexW, SYNCHRONIZATION_SYNCHRONIZE};
    use winreg::{enums::*, RegKey};

    /// Adapters that are gone or unplugged keep their name here.
    const CONNECTIONS: &str =
        r"SYSTEM\CurrentControlSet\Control\Network\{4D36E972-E325-11CE-BFC1-08002BE10318}";

    fn wide(text: &str) -> Vec<u16> {
        text.encode_utf16().chain(std::iter::once(0)).collect()
    }

    /// Wintun puts `Tunnel` after it.
    const ABOUT: &str = "Network";

    pub(crate) fn draw_adapter() -> io::Result<Adapter> {
        let mut bytes = [0; 32];
        // SAFETY: the system writes no more than the length given.
        let status = unsafe {
            BCryptGenRandom(
                null_mut(),
                bytes.as_mut_ptr(),
                bytes.len() as u32,
                BCRYPT_USE_SYSTEM_PREFERRED_RNG,
            )
        };
        if status != 0 {
            return Err(io::Error::other("the system gives no random numbers"));
        }
        Ok(Adapter::from_random(bytes))
    }

    /// What the record cannot keep serves as long as this process lasts, which
    /// no Core of it outlives.
    static OWN: Mutex<Option<Adapter>> = Mutex::new(None);

    fn lock_own() -> MutexGuard<'static, Option<Adapter>> {
        OWN.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn own() -> io::Result<Adapter> {
        let mut own = lock_own();
        if let Some(own) = *own {
            return Ok(own);
        }
        Ok(*own.insert(kept_or_drawn()?))
    }

    fn kept_or_drawn() -> io::Result<Adapter> {
        #[cfg(all(feature = "windows-service", concord_edition))]
        match crate::service::adapter::kept() {
            Ok(adapter) => return Ok(adapter),
            Err(error) => crate::service::hub::log_message(format!(
                "Helper cannot keep a record of the TUN: {error:#}"
            )),
        }
        draw_adapter()
    }

    fn keep(_own: Adapter) {
        #[cfg(all(feature = "windows-service", concord_edition))]
        if let Err(error) = crate::service::adapter::keep(_own) {
            crate::service::hub::log_message(format!(
                "Helper cannot keep a record of the TUN: {error:#}"
            ));
        }
    }

    pub(crate) fn own_adapter_id() -> io::Result<String> {
        own().map(|own| guid_text(own.id))
    }

    /// For a launch, when no Core of ours is left to hold it. Any program can read
    /// the name from a Core before and take it, which would stop every later one.
    pub(crate) fn with_free_lock(own: Adapter, keep: impl FnOnce(Adapter)) -> io::Result<Adapter> {
        if !is_held(own.lock) {
            return Ok(own);
        }
        crate::service::hub::log_message(
            "Helper replaces the lock of the TUN, which another program holds".to_string(),
        );
        let lock = draw_adapter()?.lock;
        let own = Adapter { lock, ..own };
        keep(own);
        Ok(own)
    }

    pub(crate) fn describe_adapter(command: &mut Command) -> io::Result<()> {
        let own = with_free_lock(own()?, keep)?;
        *lock_own() = Some(own);
        command
            .env("MYNTHE_CARD_ID", guid_text(own.id))
            .env("MYNTHE_CARD_LOCK", guid_text(own.lock))
            .env("MYNTHE_CARD_ABOUT", ABOUT);
        Ok(())
    }

    fn registered() -> io::Result<Vec<(String, String)>> {
        let connections = RegKey::predef(HKEY_LOCAL_MACHINE)
            .open_subkey_with_flags(CONNECTIONS, KEY_READ | KEY_WOW64_64KEY)?;
        Ok(connections
            .enum_keys()
            .filter_map(Result::ok)
            .filter_map(|id| {
                let name = connections
                    .open_subkey(format!(r"{id}\Connection"))
                    .and_then(|connection| connection.get_value("Name"))
                    .ok()?;
                Some((id, name))
            })
            .collect())
    }

    fn number_of(luid: NET_LUID_LH) -> Option<u128> {
        let mut guid = GUID::from_u128(0);
        // SAFETY: both are this frame's.
        if unsafe { ConvertInterfaceLuidToGuid(&luid, &mut guid) } != NO_ERROR {
            return None;
        }
        Some(
            u128::from(guid.data1) << 96
                | u128::from(guid.data2) << 80
                | u128::from(guid.data3) << 64
                | u128::from(u64::from_be_bytes(guid.data4)),
        )
    }

    fn live(name: &str) -> Option<(NET_LUID_LH, u128)> {
        let mut luid = NET_LUID_LH { Value: 0 };
        // SAFETY: the name is NUL terminated and the output is this frame's.
        if unsafe { ConvertInterfaceAliasToLuid(wide(name).as_ptr(), &mut luid) } != NO_ERROR {
            return None;
        }
        Some((luid, number_of(luid)?))
    }

    fn lock_name(lock: u128) -> Vec<u16> {
        wide(&format!("Global\\{}", guid_text(lock)))
    }

    /// Whether a Core holds the lock, as it does while its adapter may be there.
    fn is_held(lock: u128) -> bool {
        let name = lock_name(lock);
        // SAFETY: the name is NUL terminated, and the handle is closed at once.
        unsafe {
            let mutex = OpenMutexW(SYNCHRONIZATION_SYNCHRONIZE, 0, name.as_ptr());
            if mutex == 0 {
                return GetLastError() != ERROR_FILE_NOT_FOUND;
            }
            CloseHandle(mutex);
            true
        }
    }

    /// A name the adapter had before is its own, so that one is free.
    pub(crate) fn free_name() -> io::Result<String> {
        let own = own()?;
        let registered = registered()?;
        // SAFETY: the call takes nothing and cannot fail.
        let language = unsafe { GetSystemDefaultUILanguage() };
        let stem = wired_stem(registered.iter().map(|(_, name)| name.as_str()), language);
        first_free(&format!("{stem} "), 2, |name| {
            Ok(another_has(name, own.id, &registered)
                || live(name).is_some_and(|(_, id)| id != own.id))
        })
    }

    pub(crate) fn own_tun(name: &str, _core: u32) -> io::Result<u64> {
        tun_of(own()?, name)
    }

    fn tun_of(own: Adapter, name: &str) -> io::Result<u64> {
        if name.is_empty() || name.contains('\0') {
            return Err(not_ours("invalid TUN interface alias"));
        }
        let (luid, id) =
            live(name).ok_or_else(|| not_ours("no adapter has the TUN interface alias"))?;
        if id != own.id {
            return Err(not_ours("another adapter has the TUN interface alias"));
        }
        if !is_held(own.lock) {
            return Err(not_ours("no Core holds the TUN interface"));
        }
        // SAFETY: the union's whole value is always set.
        Ok(unsafe { luid.Value })
    }

    pub(crate) fn is_own(luid: u64) -> bool {
        own().is_ok_and(|own| number_of(NET_LUID_LH { Value: luid }) == Some(own.id))
    }

    #[cfg(test)]
    pub(crate) mod platform_tests {
        use super::*;
        use std::ptr::null;
        use windows_sys::Win32::System::Threading::{CreateEventW, CreateMutexW};

        /// A Core told of `OWN` while a test holds its lock gets another lock.
        static USES_OWN_LOCK: Mutex<()> = Mutex::new(());

        pub(crate) fn held<T>(adapter: Adapter, meanwhile: impl FnOnce() -> T) -> T {
            let name = lock_name(adapter.lock);
            // SAFETY: the name is NUL terminated, and the handle is closed once.
            unsafe {
                let mutex = CreateMutexW(null(), 0, name.as_ptr());
                assert_ne!(mutex, 0);
                let result = meanwhile();
                CloseHandle(mutex);
                result
            }
        }

        fn adapters() -> Vec<(String, u64, u128)> {
            let found: Vec<_> = registered()
                .unwrap()
                .into_iter()
                .filter_map(|(_, name)| {
                    let (luid, id) = live(&name)?;
                    // SAFETY: the union's whole value is always set.
                    Some((name, unsafe { luid.Value }, id))
                })
                .collect();
            assert!(!found.is_empty(), "this computer has no adapter");
            found
        }

        #[test]
        fn every_draw_is_new() {
            let (one, other) = (draw_adapter().unwrap(), draw_adapter().unwrap());
            assert!(one.id != other.id && one.lock != other.lock && one.id != one.lock);
            assert!(Adapter::parse(&one.record()) == Some(one));
        }

        #[test]
        fn a_free_name_belongs_to_no_adapter() {
            let name = free_name().unwrap();
            let (_, number) = name.rsplit_once(' ').unwrap();
            assert!(number.parse::<u32>().unwrap() >= 2, "{name}");
            assert!(live(&name).is_none());
            assert!(!another_has(
                &name,
                own().unwrap().id,
                &registered().unwrap()
            ));
        }

        #[test]
        fn no_adapter_of_this_computer_passes_for_the_cores() {
            let _alone = USES_OWN_LOCK.lock();
            let own = own().unwrap();
            held(own, || {
                for (name, luid, _) in adapters() {
                    let error = own_tun(&name, 0).unwrap_err();
                    assert_eq!(error.kind(), io::ErrorKind::InvalidInput, "{name}");
                    let told = format!("{error} {error:?}").to_uppercase();
                    assert!(!told.contains(&guid_text(own.id)));
                    assert!(!told.contains(&guid_text(own.lock)));
                    assert!(!is_own(luid), "{name}");
                }
            });
        }

        #[test]
        fn lets_out_the_numbered_adapter_while_a_core_holds_it() {
            for (name, luid, id) in adapters() {
                let own = Adapter {
                    id,
                    ..draw_adapter().unwrap()
                };
                assert!(!is_held(own.lock));
                assert!(tun_of(own, &name).is_err(), "{name} without a Core");
                held(own, || {
                    assert!(is_held(own.lock));
                    assert_eq!(tun_of(own, &name).unwrap(), luid, "{name}");
                    let other = Adapter { id: id ^ 1, ..own };
                    assert!(tun_of(other, &name).is_err(), "{name} by another number");
                });
                assert!(!is_held(own.lock));
                assert!(tun_of(own, &name).is_err(), "{name} after its Core");
            }
        }

        #[test]
        fn a_lock_another_program_holds_is_replaced() {
            let own = draw_adapter().unwrap();
            let launch = |own| {
                let mut kept = None;
                let told = with_free_lock(own, |own| kept = Some(own)).unwrap();
                (told, kept)
            };
            assert!(launch(own) == (own, None));
            let (next, kept) = held(own, || launch(own));
            assert!(kept == Some(next));
            assert!(next.id == own.id && next.lock != own.lock);
            assert!(Adapter::parse(&next.record()) == Some(next));
            assert!(launch(next) == (next, None));
        }

        #[test]
        fn whatever_has_the_name_of_the_lock_holds_it() {
            let (core, other) = (draw_adapter().unwrap(), draw_adapter().unwrap());
            // SAFETY: the names are NUL terminated, and each handle is closed once.
            unsafe {
                let opened = held(core, || {
                    OpenMutexW(
                        SYNCHRONIZATION_SYNCHRONIZE,
                        0,
                        lock_name(core.lock).as_ptr(),
                    )
                });
                assert_ne!(opened, 0);
                assert!(is_held(core.lock), "opened while the Core held it");
                CloseHandle(opened);
                assert!(!is_held(core.lock));

                let event = CreateEventW(null(), 0, 0, lock_name(other.lock).as_ptr());
                assert_ne!(event, 0);
                assert!(is_held(other.lock), "an event of its name");
                CloseHandle(event);
                assert!(!is_held(other.lock));
            }
        }

        fn told_to_a_core() -> [String; 3] {
            let mut command = Command::new("cmd");
            describe_adapter(&mut command).unwrap();
            ["MYNTHE_CARD_ID", "MYNTHE_CARD_LOCK", "MYNTHE_CARD_ABOUT"].map(|key| {
                let value = command.get_envs().find(|(name, _)| *name == key);
                value.unwrap().1.unwrap().to_str().unwrap().to_string()
            })
        }

        #[test]
        fn a_core_is_told_what_the_block_goes_by() {
            let _alone = USES_OWN_LOCK.lock();
            let first = own().unwrap();
            let [id, lock, about] = told_to_a_core();
            assert!(id == own_adapter_id().unwrap() && id == guid_text(first.id));
            assert!(lock == guid_text(first.lock));
            for name in ["myntra", "mynthe", "concord", "wintun", "vpn", "proxy"] {
                assert!(!about.to_lowercase().contains(name), "{about}");
            }

            let [same, other, _] = held(first, told_to_a_core);
            assert!(same == id && other != lock);
            assert!(own().unwrap().id == first.id);
            assert!(other == guid_text(own().unwrap().lock));
            assert!(told_to_a_core() == [id, other, about]);
        }
    }
}

#[cfg(target_os = "linux")]
mod platform {
    use super::*;
    use std::ffi::CString;
    use std::fs;

    fn index(name: &str) -> io::Result<Option<u32>> {
        let name = CString::new(name).map_err(io::Error::other)?;
        // SAFETY: the name is NUL terminated.
        let index = unsafe { libc::if_nametoindex(name.as_ptr()) };
        Ok((index != 0).then_some(index))
    }

    pub(crate) fn free_name() -> io::Result<String> {
        first_free("tun", 0, |name| Ok(index(name)?.is_some()))
    }

    pub(crate) fn own_adapter_id() -> io::Result<String> {
        unnumbered()
    }

    /// The index of the Core's interface, which no later one of the name has.
    pub(crate) fn own_tun(name: &str, core: u32) -> io::Result<u32> {
        let index = index(name)?.ok_or_else(|| not_ours("no interface has the TUN name"))?;
        let held = fs::read_dir(format!("/proc/{core}/fdinfo"))?
            .filter_map(Result::ok)
            .filter_map(|entry| fs::read_to_string(entry.path()).ok())
            .any(|fdinfo| holds_tun(&fdinfo, name));
        held.then_some(index)
            .ok_or_else(|| not_ours("another program has the TUN interface"))
    }

    #[cfg(test)]
    mod platform_tests {
        use super::*;

        #[test]
        fn an_interface_this_process_does_not_hold_is_not_its_own() {
            assert!(index("lo").unwrap().is_some());
            let error = own_tun("lo", std::process::id()).unwrap_err();
            assert_eq!(error.kind(), io::ErrorKind::InvalidInput);
            assert!(index(&free_name().unwrap()).unwrap().is_none());
        }
    }
}

#[cfg(target_os = "macos")]
mod platform {
    use super::*;

    const UTUN_CONTROL: &str = "com.apple.net.utun_control";
    const SOCKET: u32 = 2;
    const SOCKET_INFO: libc::c_int = 3;
    const KERNEL_CONTROL: i32 = 6;

    /// `struct socket_fdinfo` in xnu's `sys/proc_info.h`, as far as the kernel
    /// control it names.
    #[repr(C)]
    struct SocketInfo {
        head: [u32; 64],
        kind: i32,
        reserved: u32,
        control: [u32; 5],
        unit: u32,
        name: [u8; 96],
        rest: [u8; 408],
    }

    fn kernel_controls(pid: u32) -> io::Result<Vec<(String, u32)>> {
        let pid = libc::c_int::try_from(pid).map_err(io::Error::other)?;
        let mut descriptors = vec![[0u32; 2]; 4096];
        let size = std::mem::size_of_val(&descriptors[..]) as libc::c_int;
        // SAFETY: the kernel writes at most the size given.
        let written = unsafe {
            libc::proc_pidinfo(
                pid,
                libc::PROC_PIDLISTFDS,
                0,
                descriptors.as_mut_ptr().cast(),
                size,
            )
        };
        if written <= 0 {
            return Err(io::Error::last_os_error());
        }
        descriptors.truncate(written as usize / std::mem::size_of::<[u32; 2]>());
        Ok(descriptors
            .into_iter()
            .filter(|[_, kind]| *kind == SOCKET)
            .filter_map(|[descriptor, _]| {
                // SAFETY: every field is a number, for which zero is valid, and
                // the kernel writes at most the size given.
                let (info, written) = unsafe {
                    let mut info: SocketInfo = std::mem::zeroed();
                    let size = std::mem::size_of::<SocketInfo>() as libc::c_int;
                    let written = libc::proc_pidfdinfo(
                        pid,
                        descriptor as libc::c_int,
                        SOCKET_INFO,
                        (&mut info as *mut SocketInfo).cast(),
                        size,
                    );
                    (info, written == size)
                };
                if !written || info.kind != KERNEL_CONTROL {
                    return None;
                }
                let name = info.name.split(|byte| *byte == 0).next()?;
                Some((String::from_utf8_lossy(name).into_owned(), info.unit))
            })
            .collect())
    }

    pub(crate) fn free_name() -> io::Result<String> {
        Err(io::Error::new(
            io::ErrorKind::Unsupported,
            "the app names the TUN on macOS",
        ))
    }

    pub(crate) fn own_adapter_id() -> io::Result<String> {
        unnumbered()
    }

    pub(crate) fn own_tun(name: &str, core: u32) -> io::Result<()> {
        let unit = name
            .strip_prefix("utun")
            .and_then(|number| number.parse::<u32>().ok())
            .and_then(|number| number.checked_add(1))
            .ok_or_else(|| not_ours("the TUN is not a utun"))?;
        kernel_controls(core)?
            .iter()
            .any(|(control, held)| control == UTUN_CONTROL && *held == unit)
            .then_some(())
            .ok_or_else(|| not_ours("another program has the TUN interface"))
    }

    #[cfg(test)]
    mod platform_tests {
        use super::*;

        #[test]
        fn reads_the_kernel_controls_a_process_is_connected_to() {
            assert_eq!(std::mem::size_of::<SocketInfo>(), 792);
            // SAFETY: the structures are zeroed, filled as the calls ask, and
            // outlive them; the socket is closed once.
            let (unit, controls) = unsafe {
                let socket = libc::socket(libc::PF_SYSTEM, libc::SOCK_DGRAM, 2);
                assert!(socket >= 0);
                let mut info: libc::ctl_info = std::mem::zeroed();
                for (to, from) in info.ctl_name.iter_mut().zip(b"com.apple.netsrc") {
                    *to = *from as libc::c_char;
                }
                assert_eq!(libc::ioctl(socket, libc::CTLIOCGINFO, &mut info), 0);
                let mut address: libc::sockaddr_ctl = std::mem::zeroed();
                address.sc_len = std::mem::size_of_val(&address) as u8;
                address.sc_family = libc::AF_SYSTEM as u8;
                address.ss_sysaddr = 2;
                address.sc_id = info.ctl_id;
                let mut length = std::mem::size_of_val(&address) as libc::socklen_t;
                let pointer: *mut libc::sockaddr = (&mut address as *mut libc::sockaddr_ctl).cast();
                assert_eq!(libc::connect(socket, pointer, length), 0);
                assert_eq!(libc::getpeername(socket, pointer, &mut length), 0);
                let controls = kernel_controls(std::process::id()).unwrap();
                libc::close(socket);
                (address.sc_unit, controls)
            };
            assert!(
                controls.contains(&("com.apple.netsrc".into(), unit)),
                "{unit}: {controls:?}"
            );
            let error = own_tun("utun0", std::process::id()).unwrap_err();
            assert_eq!(error.kind(), io::ErrorKind::InvalidInput);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_first_number_nobody_has_is_taken() {
        let used = ["tun0", "tun1", "tun3"];
        let free = first_free("tun", 0, |name| Ok(used.contains(&name))).unwrap();
        assert_eq!(free, "tun2");
        assert!(first_free("tun", 0, |_| Ok(true)).is_err());
        assert!(first_free("tun", 0, |_| Err(io::Error::other("unknown"))).is_err());
    }

    #[test]
    fn the_windows_name_follows_the_adapters_then_the_language() {
        let english = 0x0409;
        let chinese = 0x0804;
        assert_eq!(
            wired_stem(["WLAN", "以太网"].into_iter(), english),
            "以太网"
        );
        assert_eq!(wired_stem(["以太网 12"].into_iter(), english), "以太网");
        assert_eq!(wired_stem(["Ethernet0"].into_iter(), chinese), "Ethernet");
        assert_eq!(
            wired_stem(["vEthernet (WSL)", "Ethernet LAN"].into_iter(), chinese),
            "以太网"
        );
        for (language, stem) in [
            (english, "Ethernet"),
            (chinese, "以太网"),
            (0x0404, "乙太網路"),
            (0x0c04, "乙太網路"),
            (0x0411, "イーサネット"),
            (0x0412, "이더넷"),
            (0x0419, "Ethernet"),
            (0x040c, "Ethernet"),
            (0x0c0a, "Ethernet"),
        ] {
            assert_eq!(wired_stem([].into_iter(), language), stem, "{language:#x}");
        }
    }

    const RECORD: &str = "{01020304-0506-4708-890A-0B0C0D0E0F10}\n\
                          {F1F2F3F4-F5F6-47F8-B9FA-FBFCFDFEFF00}\n";

    #[test]
    fn a_drawn_number_looks_like_any_other() {
        let mut bytes = [0u8; 32];
        for (at, byte) in bytes.iter_mut().enumerate() {
            *byte = (at as u8 % 16 + 1).wrapping_add(if at < 16 { 0 } else { 0xf0 });
        }
        assert_eq!(Adapter::from_random(bytes).record(), RECORD);
    }

    #[test]
    fn only_a_whole_record_is_read() {
        let adapter = Adapter::parse(RECORD).unwrap();
        assert_eq!(adapter.record(), RECORD);
        let (id, _) = RECORD.split_once('\n').unwrap();
        for broken in [
            "",
            "\n",
            id,
            &RECORD[..RECORD.len() - 1],
            &format!("{RECORD}\n"),
            &format!("{id}\n{id}\n"),
            &RECORD.to_lowercase(),
            &RECORD.replace('\n', "\r\n"),
            &RECORD.replace('{', ""),
            &RECORD.replace("-4708-", "-8708-"),
            &RECORD.replace("-890A-", "-090A-"),
            &RECORD.replace("0B0C", "0G0C"),
            &"0".repeat(4096),
        ] {
            assert!(Adapter::parse(broken).is_none(), "{broken:?}");
        }
    }

    #[test]
    fn a_name_the_adapter_had_before_is_still_its_own() {
        let own = Adapter::parse(RECORD).unwrap().id;
        let held = |id: &str, name: &str| vec![(id.to_string(), name.to_string())];
        let other = "{5A7E9F10-0000-4000-8000-000000000000}";
        assert!(another_has("Ethernet 2", own, &held(other, "ethernet 2")));
        assert!(!another_has("Ethernet 3", own, &held(other, "Ethernet 2")));
        for id in [guid_text(own), guid_text(own).to_lowercase()] {
            let mut registered = held(&id, "Ethernet 2");
            assert!(!another_has("Ethernet 2", own, &registered));
            registered.extend(held(other, "Ethernet 2"));
            assert!(another_has("Ethernet 2", own, &registered));
        }
    }

    #[test]
    fn only_the_descriptor_of_the_named_tun_counts() {
        let fdinfo = "pos:\t0\nflags:\t0104002\nmnt_id:\t28\nino:\t96\niff:\ttun1\n";
        assert!(holds_tun(fdinfo, "tun1"));
        assert!(!holds_tun(fdinfo, "tun"));
        assert!(!holds_tun(fdinfo, "tun10"));
        assert!(!holds_tun("pos:\t0\nflags:\t02\n", "tun1"));
    }
}
