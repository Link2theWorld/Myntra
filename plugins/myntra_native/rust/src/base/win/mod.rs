//! Small pieces of Windows that several blocks use.

mod adapters;
mod listeners;
mod registry;
mod services;

use std::ffi::OsString;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};
use std::os::windows::ffi::{OsStrExt, OsStringExt};
use std::path::PathBuf;
use std::ptr::{null, null_mut};

use windows_sys::Win32::Foundation::{ERROR_CLASS_ALREADY_EXISTS, GetLastError, HWND};
use windows_sys::Win32::Networking::WinSock::{
    ADDRESS_FAMILY, AF_INET, AF_INET6, SOCKADDR_IN, SOCKADDR_IN6, SOCKET_ADDRESS,
};
use windows_sys::Win32::System::Com::CoTaskMemFree;
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::UI::Shell::{KF_FLAG_DEFAULT, SHGetKnownFolderPath};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, RegisterClassExW, WNDCLASSEXW, WNDPROC, WS_OVERLAPPED,
};
use windows_sys::core::GUID;

use super::Failure;

pub use adapters::Adapters;
pub use listeners::{TcpListener, tcp_listeners};
pub use registry::RegKey;
pub use services::{service_process_id, service_status};

/// Ends in the nul that the wide functions look for.
pub fn wide(text: impl AsRef<std::ffi::OsStr>) -> Vec<u16> {
    text.as_ref().encode_wide().chain([0]).collect()
}

/// The text up to the nul, or all of it.
pub fn text_in(units: &[u16]) -> String {
    let end = units
        .iter()
        .position(|&unit| unit == 0)
        .unwrap_or(units.len());
    String::from_utf16_lossy(&units[..end])
}

/// Empty for a null pointer.
///
/// # Safety
///
/// `text` is null or a nul-terminated string.
pub unsafe fn text_at(text: *const u16) -> String {
    // SAFETY: as the caller promises.
    String::from_utf16_lossy(unsafe { units_at(text) })
}

/// # Safety
///
/// As for [`text_at`], and the string has to outlive `'a`.
unsafe fn units_at<'a>(text: *const u16) -> &'a [u16] {
    if text.is_null() {
        return &[];
    }
    // SAFETY: reads no further than the nul.
    let length = (0..)
        .take_while(|&at| unsafe { *text.add(at) } != 0)
        .count();
    // SAFETY: that many units were just read.
    unsafe { std::slice::from_raw_parts(text, length) }
}

/// The address in what the system calls a socket address, without the port.
///
/// # Safety
///
/// It points to as many bytes as it says.
pub unsafe fn socket_address(address: &SOCKET_ADDRESS) -> Option<IpAddr> {
    let length = usize::try_from(address.iSockaddrLength).unwrap_or_default();
    if address.lpSockaddr.is_null() || length < size_of::<ADDRESS_FAMILY>() {
        return None;
    }
    // SAFETY: every kind begins with the family, and it is that long.
    let family = unsafe { address.lpSockaddr.cast::<ADDRESS_FAMILY>().read_unaligned() };
    match family {
        AF_INET if length >= size_of::<SOCKADDR_IN>() => {
            // SAFETY: the family and the length say it is one; any bits are valid.
            let address = unsafe { address.lpSockaddr.cast::<SOCKADDR_IN>().read_unaligned() };
            // SAFETY: every view of the union covers the same four bytes.
            let bytes = unsafe { address.sin_addr.S_un.S_addr }.to_ne_bytes();
            Some(Ipv4Addr::from(bytes).into())
        }
        AF_INET6 if length >= size_of::<SOCKADDR_IN6>() => {
            // SAFETY: as above.
            let address = unsafe { address.lpSockaddr.cast::<SOCKADDR_IN6>().read_unaligned() };
            // SAFETY: every view of the union covers the same sixteen bytes.
            Some(Ipv6Addr::from(unsafe { address.sin6_addr.u.Byte }).into())
        }
        _ => None,
    }
}

/// A hidden window. Without a parent it hears what is broadcast; below
/// `HWND_MESSAGE` it hears only what is sent to it.
pub fn create_window(class: &str, parent: HWND, procedure: WNDPROC) -> Result<HWND, Failure> {
    let class = wide(class);
    // SAFETY: null asks for the program itself, which is never unloaded.
    let program = unsafe { GetModuleHandleW(null()) };
    let description = WNDCLASSEXW {
        cbSize: size_of::<WNDCLASSEXW>() as u32,
        lpfnWndProc: procedure,
        hInstance: program,
        lpszClassName: class.as_ptr(),
        ..Default::default()
    };
    // SAFETY: the description and the name it points to outlive the call.
    if unsafe { RegisterClassExW(&description) } == 0 {
        // SAFETY: has no preconditions.
        let error = unsafe { GetLastError() };
        if error != ERROR_CLASS_ALREADY_EXISTS {
            return Err(Failure::last_os("window.class"));
        }
    }
    // SAFETY: the class is registered, and the strings outlive the call.
    let window = unsafe {
        CreateWindowExW(
            0,
            class.as_ptr(),
            null(),
            WS_OVERLAPPED,
            0,
            0,
            0,
            0,
            parent,
            null_mut(),
            program,
            null(),
        )
    };
    if window.is_null() {
        Err(Failure::last_os("window.create"))
    } else {
        Ok(window)
    }
}

pub fn known_folder(id: &GUID) -> Result<PathBuf, Failure> {
    let mut path = null_mut();
    // SAFETY: both pointers outlive the call, and no token means the current user.
    let status = unsafe { SHGetKnownFolderPath(id, KF_FLAG_DEFAULT as u32, null_mut(), &mut path) };
    let found = (status >= 0 && !path.is_null()).then(|| {
        // SAFETY: a call that succeeds gives a nul-terminated string.
        let length = (0..)
            .take_while(|&at| unsafe { *path.add(at) } != 0)
            .count();
        // SAFETY: that many units were just read.
        PathBuf::from(OsString::from_wide(unsafe {
            std::slice::from_raw_parts(path, length)
        }))
    });
    // SAFETY: the function's own memory, which has to be freed even when it fails.
    unsafe { CoTaskMemFree(path.cast()) };
    found.ok_or_else(|| {
        Failure::new(super::FailureKind::Other, "start.no-folder").with_os_code(status)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wide_text_ends_in_one_nul() {
        assert_eq!(wide("a文"), [0x61, 0x6587, 0]);
        assert_eq!(wide(""), [0]);
    }

    #[test]
    fn text_ends_at_the_nul() {
        assert_eq!(text_in(&[0x61, 0x6587, 0, 0x62]), "a文");
        assert_eq!(text_in(&[0x61]), "a");
        // SAFETY: null is allowed, and `wide` ends in a nul.
        unsafe {
            assert_eq!(text_at(std::ptr::null()), "");
            assert_eq!(text_at(wide("文a").as_ptr()), "文a");
        }
    }

    #[test]
    fn a_socket_address_too_short_for_its_family_is_none() {
        let mut ipv4 = SOCKADDR_IN {
            sin_family: AF_INET,
            ..Default::default()
        };
        ipv4.sin_addr.S_un.S_addr = u32::from_ne_bytes([192, 168, 1, 2]);
        let read = |length: usize| {
            let address = SOCKET_ADDRESS {
                lpSockaddr: (&raw const ipv4).cast_mut().cast(),
                iSockaddrLength: length as i32,
            };
            // SAFETY: it is at least that long.
            unsafe { socket_address(&address) }
        };
        assert_eq!(
            read(size_of::<SOCKADDR_IN>()).unwrap().to_string(),
            "192.168.1.2"
        );
        assert_eq!(read(4), None);
        assert_eq!(read(0), None);
    }
}
