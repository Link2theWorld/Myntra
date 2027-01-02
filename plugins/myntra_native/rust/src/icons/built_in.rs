//! The icons that GTK brings with it, and falls back on for every theme. They are in the
//! library and in no file. It has to be initialized, which it is before we are loaded.

use std::ffi::{CStr, CString};
use std::ptr::null_mut;
use std::slice;

use gio_sys::{
    G_RESOURCE_LOOKUP_FLAGS_NONE, g_resources_enumerate_children, g_resources_get_info,
    g_resources_lookup_data,
};
use glib_sys::{g_bytes_get_data, g_bytes_unref, g_strfreev};

const FOLDER: &str = "/org/gtk/libgtk/icons/";

/// The nearest size that is large enough, or else the largest.
pub fn find(icon: &str, pixels: u32) -> Option<CString> {
    let mut sizes: Vec<_> = children(FOLDER)
        .into_iter()
        .filter_map(|folder| {
            let size: u32 = folder.split('x').next()?.parse().ok()?;
            Some(((size < pixels, size.abs_diff(pixels)), folder))
        })
        .collect();
    sizes.sort();
    sizes.into_iter().find_map(|(_, size)| {
        let folder = format!("{FOLDER}{size}");
        children(&folder).iter().find_map(|kind| {
            let path = CString::new(format!("{folder}{kind}{icon}.png")).ok()?;
            is_there(&path).then_some(path)
        })
    })
}

pub fn read(path: &CStr) -> Option<Vec<u8>> {
    // SAFETY: the path outlives the call, and nobody has to hear about an error. What
    // comes back is as long as it says, and is let go of after it was copied.
    unsafe {
        let bytes =
            g_resources_lookup_data(path.as_ptr(), G_RESOURCE_LOOKUP_FLAGS_NONE, null_mut());
        if bytes.is_null() {
            return None;
        }
        let mut length = 0;
        let data = g_bytes_get_data(bytes, &mut length).cast::<u8>();
        let copy = (!data.is_null()).then(|| slice::from_raw_parts(data, length).to_vec());
        g_bytes_unref(bytes);
        copy
    }
}

/// Folders end in a slash.
fn children(folder: &str) -> Vec<String> {
    let Ok(folder) = CString::new(folder) else {
        return Vec::new();
    };
    let mut names = Vec::new();
    // SAFETY: the path outlives the call. What comes back is a list of strings with a
    // null at its end, which is ours to free.
    unsafe {
        let list = g_resources_enumerate_children(
            folder.as_ptr(),
            G_RESOURCE_LOOKUP_FLAGS_NONE,
            null_mut(),
        );
        let mut next = list;
        while !next.is_null() && !(*next).is_null() {
            names.push(CStr::from_ptr(*next).to_string_lossy().into_owned());
            next = next.add(1);
        }
        g_strfreev(list);
    }
    names
}

fn is_there(path: &CStr) -> bool {
    // SAFETY: the path outlives the call, and nothing else is asked for.
    unsafe {
        g_resources_get_info(
            path.as_ptr(),
            G_RESOURCE_LOOKUP_FLAGS_NONE,
            null_mut(),
            null_mut(),
            null_mut(),
        ) != 0
    }
}
