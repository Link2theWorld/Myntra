//! What the keys type, from GTK, which knows that of both kinds of desktop. It lives
//! on the main thread.

use std::ffi::CStr;
use std::ptr::null_mut;

use super::super::keys::{KEYS, Key};
use super::super::rules::label;
use crate::api::shortcuts::KeyLabel;
use crate::base::Failure;
use crate::base::main_thread::{When, call};

/// The kernel's numbers start at 0, those of X11 at 8, and Wayland kept the latter.
pub const OFFSET: u8 = 8;

/// `XK_dead_grave` and the twelve after it, which only wait for a letter to sit on.
const DEAD: u32 = 0xfe50;
const DEAD_SIGNS: [&str; 13] = [
    "`", "´", "^", "~", "¯", "˘", "˙", "¨", "˚", "˝", "ˇ", "¸", "˛",
];

pub async fn labels(group: i32) -> Result<Vec<KeyLabel>, Failure> {
    call(When::Promptly, move || {
        Ok(KEYS
            .iter()
            .filter(|key| key.is_lettered())
            .filter_map(|key| {
                Some(KeyLabel {
                    usb_key: key.usb,
                    label: sign_of(typed(key, group, 0)?)?,
                })
            })
            .collect())
    })
    .await
}

fn sign_of(typed: u32) -> Option<String> {
    if let Some(at) = typed.checked_sub(DEAD)
        && let Some(sign) = DEAD_SIGNS.get(at as usize)
    {
        return Some((*sign).to_owned());
    }
    // SAFETY: a table of numbers.
    let sign = char::from_u32(unsafe { gdk_sys::gdk_keyval_to_unicode(typed) })?;
    label(sign.encode_utf8(&mut [0; 4]))
}

pub async fn names(wanted: Vec<&'static Key>) -> Result<Vec<Option<String>>, Failure> {
    call(When::Promptly, move || {
        Ok(wanted
            .into_iter()
            .map(|key| {
                // The digits of the number pad come with Num Lock on.
                let level = i32::from(key.name.starts_with("Numpad"));
                let typed = typed(key, 0, level).or_else(|| typed(key, 0, 0))?;
                // SAFETY: the name is a constant of GDK, or null.
                unsafe {
                    let name = gdk_sys::gdk_keyval_name(typed);
                    (!name.is_null()).then(|| CStr::from_ptr(name).to_string_lossy().into_owned())
                }
            })
            .collect())
    })
    .await
}

/// `None` where the key does nothing, and in a program that has no window system.
fn typed(key: &Key, group: i32, level: i32) -> Option<u32> {
    let (mut keys, mut typed, mut count) = (null_mut(), null_mut(), 0);
    // SAFETY: on the main thread, as GDK wants it. It fills the three places or says
    // that it did not, and the two lists are ours to free.
    unsafe {
        let display = gdk_sys::gdk_display_get_default();
        if display.is_null() {
            return None;
        }
        let is_known = gdk_sys::gdk_keymap_get_entries_for_keycode(
            gdk_sys::gdk_keymap_get_for_display(display),
            (key.linux + OFFSET).into(),
            &mut keys,
            &mut typed,
            &mut count,
        );
        if is_known == 0 {
            return None;
        }
        let found = (0..usize::try_from(count).unwrap_or_default()).find_map(|at| {
            let place = &*keys.add(at);
            (place.group == group && place.level == level).then(|| *typed.add(at))
        });
        glib_sys::g_free(keys.cast());
        glib_sys::g_free(typed.cast());
        found.filter(|&typed| typed != 0)
    }
}
