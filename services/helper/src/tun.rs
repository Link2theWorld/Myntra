//! The name the TUN goes by, which every program can read, and whether the
//! adapter of that name is the Core's own.

use std::io;

pub(crate) use platform::{free_name, own_tun};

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

/// How Mynthe numbers the adapter it makes on Windows: by the name and the
/// computer alone, in `card_id` of its `crates/system/src/tun/plan.rs`. An
/// adapter that only shares the name has another number.
#[cfg(any(windows, test))]
fn adapter_id(name: &str, computer: &str) -> u128 {
    let text = format!("{}\0{}", name.to_lowercase(), computer.to_lowercase());
    let hash = |start: u64| {
        text.bytes().fold(start, |hash, byte| {
            (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3)
        })
    };
    let high = hash(0xcbf2_9ce4_8422_2325) & !0xf000 | 0x8000;
    let low = hash(0x8422_2325_cbf2_9ce4) & (u64::MAX >> 2) | 1 << 63;
    u128::from(high) << 64 | u128::from(low)
}

#[cfg(any(windows, test))]
fn adapter_id_text(id: u128) -> String {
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

#[cfg(any(target_os = "linux", test))]
fn holds_tun(fdinfo: &str, name: &str) -> bool {
    fdinfo
        .lines()
        .filter_map(|line| line.strip_prefix("iff:"))
        .any(|held| held.trim() == name)
}

#[cfg(windows)]
mod platform {
    use super::*;
    use std::ptr::null;
    use windows_sys::core::GUID;
    use windows_sys::Win32::Foundation::{
        CloseHandle, GetLastError, ERROR_FILE_NOT_FOUND, NO_ERROR,
    };
    use windows_sys::Win32::Globalization::GetSystemDefaultUILanguage;
    use windows_sys::Win32::NetworkManagement::IpHelper::{
        ConvertInterfaceAliasToLuid, ConvertInterfaceLuidToGuid,
    };
    use windows_sys::Win32::NetworkManagement::Ndis::NET_LUID_LH;
    use windows_sys::Win32::System::Threading::{OpenMutexW, SYNCHRONIZATION_SYNCHRONIZE};
    use winreg::{enums::*, RegKey};

    /// Adapters that are gone or unplugged keep their name here.
    const CONNECTIONS: &str =
        r"SYSTEM\CurrentControlSet\Control\Network\{4D36E972-E325-11CE-BFC1-08002BE10318}";

    fn wide(text: &str) -> Vec<u16> {
        text.encode_utf16().chain(std::iter::once(0)).collect()
    }

    fn own_id(name: &str) -> io::Result<u128> {
        let computer = std::env::var("COMPUTERNAME").map_err(io::Error::other)?;
        Ok(adapter_id(name, &computer))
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

    fn live(name: &str) -> Option<(NET_LUID_LH, u128)> {
        let mut luid = NET_LUID_LH { Value: 0 };
        let mut guid = GUID::from_u128(0);
        // SAFETY: the name is NUL terminated and both outputs are this frame's.
        unsafe {
            if ConvertInterfaceAliasToLuid(wide(name).as_ptr(), &mut luid) != NO_ERROR
                || ConvertInterfaceLuidToGuid(&luid, &mut guid) != NO_ERROR
            {
                return None;
            }
        }
        let id = u128::from(guid.data1) << 96
            | u128::from(guid.data2) << 80
            | u128::from(guid.data3) << 64
            | u128::from(u64::from_be_bytes(guid.data4));
        Some((luid, id))
    }

    /// Mynthe holds this for as long as its adapter may be there.
    fn in_use(id: u128) -> bool {
        let name = wide(&format!("Global\\{}", adapter_id_text(id)));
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

    pub(crate) fn free_name() -> io::Result<String> {
        let registered = registered()?;
        // SAFETY: the call takes nothing and cannot fail.
        let language = unsafe { GetSystemDefaultUILanguage() };
        let stem = wired_stem(registered.iter().map(|(_, name)| name.as_str()), language);
        first_free(&format!("{stem} "), 2, |name| {
            let own = own_id(name)?;
            let text = adapter_id_text(own);
            let lower = name.to_lowercase();
            Ok(registered
                .iter()
                .any(|(id, held)| held.to_lowercase() == lower && !id.eq_ignore_ascii_case(&text))
                || live(name).is_some_and(|(_, id)| id != own)
                || in_use(own))
        })
    }

    pub(crate) fn own_tun(name: &str, _core: u32) -> io::Result<u64> {
        if name.is_empty() || name.contains('\0') {
            return Err(not_ours("invalid TUN interface alias"));
        }
        let (luid, id) =
            live(name).ok_or_else(|| not_ours("no adapter has the TUN interface alias"))?;
        if id != own_id(name)? {
            return Err(not_ours("another adapter has the TUN interface alias"));
        }
        // SAFETY: the union's whole value is always set.
        Ok(unsafe { luid.Value })
    }

    #[cfg(test)]
    mod platform_tests {
        use super::*;

        #[test]
        fn a_free_name_belongs_to_no_adapter() {
            let name = free_name().unwrap();
            let (_, number) = name.rsplit_once(' ').unwrap();
            assert!(number.parse::<u32>().unwrap() >= 2, "{name}");
            assert!(live(&name).is_none());
            assert!(registered()
                .unwrap()
                .iter()
                .all(|(id, held)| *held != name || *id == adapter_id_text(own_id(&name).unwrap())));
        }

        #[test]
        fn no_adapter_of_this_computer_passes_for_the_cores() {
            for (_, name) in registered().unwrap() {
                let error = own_tun(&name, 0).unwrap_err();
                assert_eq!(error.kind(), io::ErrorKind::InvalidInput, "{name}");
            }
        }

        #[test]
        fn a_name_a_running_core_holds_is_in_use() {
            use windows_sys::Win32::System::Threading::CreateMutexW;

            let id = own_id("Myntra test adapter").unwrap();
            assert!(!in_use(id));
            let name = wide(&format!("Global\\{}", adapter_id_text(id)));
            // SAFETY: the name is NUL terminated, and the handle is closed once.
            unsafe {
                let mutex = CreateMutexW(null(), 0, name.as_ptr());
                assert_ne!(mutex, 0);
                assert!(in_use(id));
                CloseHandle(mutex);
            }
            assert!(!in_use(id));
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

    /// The numbers Mynthe 0.1.1 gives; plugins/rust_api knows them as well.
    #[test]
    fn an_adapter_is_numbered_as_mynthe_numbers_it() {
        for (name, computer, id) in [
            (
                "Ethernet 2",
                "PC-1",
                "{06D9320F-97B7-8D0F-88B1-D373AEED2DCC}",
            ),
            (
                "以太网 2",
                "DESKTOP-ABC",
                "{10316AD5-55CD-8D88-814A-7C8FA540AA63}",
            ),
        ] {
            assert_eq!(adapter_id_text(adapter_id(name, computer)), id);
            assert_eq!(
                adapter_id(&name.to_uppercase(), &computer.to_lowercase()),
                adapter_id(name, computer)
            );
        }
        assert_ne!(adapter_id("Ethernet 2", "a"), adapter_id("Ethernet 3", "a"));
        assert_ne!(adapter_id("Ethernet 2", "a"), adapter_id("Ethernet 2", "b"));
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
