//! Dark menus come from two functions of `uxtheme.dll` that have a number and no name.
//! Where they are missing, the menu is light.

use std::sync::OnceLock;

use windows_sys::Win32::System::LibraryLoader::{
    GetProcAddress, LOAD_LIBRARY_SEARCH_SYSTEM32, LoadLibraryExW,
};

use crate::base::os_version::{OsVersion, current};
use crate::base::win;

type SetPreferredAppMode = unsafe extern "system" fn(i32) -> i32;
type FlushMenuThemes = unsafe extern "system" fn();

const SET_PREFERRED_APP_MODE: usize = 135;
const FLUSH_MENU_THEMES: usize = 136;
/// Dark where the user wants apps dark.
const ALLOW_DARK: i32 = 1;
/// Before it, 135 was something else.
const WINDOWS_1903: OsVersion = OsVersion::new(10, 0, 18362);

/// Again after each change of the system's colors, which the menus remember.
pub fn follow_the_system() {
    static FUNCTIONS: OnceLock<Option<(SetPreferredAppMode, FlushMenuThemes)>> = OnceLock::new();
    if let Some((set_mode, flush)) = FUNCTIONS.get_or_init(find) {
        // SAFETY: the two numbers have meant this in every version since 1903.
        unsafe {
            set_mode(ALLOW_DARK);
            flush();
        }
    }
}

fn find() -> Option<(SetPreferredAppMode, FlushMenuThemes)> {
    if current() < WINDOWS_1903 {
        return None;
    }
    let name = win::wide("uxtheme.dll");
    // SAFETY: the name is nul-terminated; the library stays loaded for good; a number
    // below 65536 in place of a name asks for the function with that number; and the
    // types are those of the functions behind the two.
    unsafe {
        let library = LoadLibraryExW(
            name.as_ptr(),
            std::ptr::null_mut(),
            LOAD_LIBRARY_SEARCH_SYSTEM32,
        );
        if library.is_null() {
            return None;
        }
        let set_mode = GetProcAddress(library, SET_PREFERRED_APP_MODE as *const u8)?;
        let flush = GetProcAddress(library, FLUSH_MENU_THEMES as *const u8)?;
        Some((
            std::mem::transmute::<unsafe extern "system" fn() -> isize, SetPreferredAppMode>(
                set_mode,
            ),
            std::mem::transmute::<unsafe extern "system" fn() -> isize, FlushMenuThemes>(flush),
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn both_are_there_on_any_windows_we_test_on() {
        assert!(find().is_some());
        follow_the_system();
    }
}
