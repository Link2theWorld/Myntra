use std::ffi::CStr;
use std::ptr::null_mut;

use windows_sys::Win32::System::LibraryLoader::{
    GetProcAddress, LOAD_LIBRARY_SEARCH_SYSTEM32, LoadLibraryExW,
};

use crate::base::Failure;
use crate::base::win::wide;

/// Loaded when it is first needed. Most people never switch the proxy on, and the
/// watcher is to stay small. It stays loaded, so the function may be kept.
///
/// The type has to be that of the function.
pub fn function<F: Copy>(library: &str, name: &CStr) -> Result<F, Failure> {
    const { assert!(size_of::<F>() == size_of::<usize>()) };
    let library = wide(library);
    // SAFETY: the name ends in a nul, and only the folder of the system is searched.
    let library =
        unsafe { LoadLibraryExW(library.as_ptr(), null_mut(), LOAD_LIBRARY_SEARCH_SYSTEM32) };
    if library.is_null() {
        return Err(Failure::last_os("proxy.library"));
    }
    // SAFETY: the library was just loaded, and the name ends in a nul.
    match unsafe { GetProcAddress(library, name.as_ptr().cast()) } {
        // SAFETY: both are the address of a function, which the caller names the type of.
        Some(function) => Ok(unsafe { std::mem::transmute_copy(&function) }),
        None => Err(Failure::last_os("proxy.library")),
    }
}
