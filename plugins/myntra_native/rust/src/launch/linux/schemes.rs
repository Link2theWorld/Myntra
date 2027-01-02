//! Who opens the links. A package brings a desktop file for that along; only an
//! AppImage has to leave one with the user.

use std::ffi::{CStr, CString};
use std::path::PathBuf;

use super::{outside, program_path, read, remove, write};
use crate::base::edition::{self, Edition};
use crate::base::program::program;
use crate::base::{Failure, FailureKind};
use crate::launch::desktop_file;

const CODE: &str = "launch.scheme";

pub fn register_schemes() -> Result<Vec<String>, Failure> {
    let edition = edition::chosen()?;
    let own_file = edition::xdg_dir("XDG_DATA_HOME", ".local/share")?
        .join("applications")
        .join(edition.linux_link_file);
    if !program()?.is_app_image {
        if is_packaged(edition) {
            remove(&own_file, CODE)?;
        }
        let name = format!("{}.desktop", edition.linux_app);
        return Ok(opened_by(edition, &name));
    }
    let wanted = desktop_file::for_links(edition, program_path()?);
    let mut is_written = read(&own_file, CODE)?.as_deref() == Some(wanted.as_str());
    let mut ours = Vec::new();
    for &scheme in edition.schemes {
        match handler(scheme) {
            Some(name) if name != edition.linux_link_file => continue,
            Some(_) if is_written => {}
            _ => {
                if !is_written {
                    write(&own_file, &wanted, CODE)?;
                    is_written = true;
                }
                if let Err(failure) = claim(edition.linux_link_file, scheme) {
                    log::warn!("{scheme} was not claimed: {failure}");
                    continue;
                }
            }
        }
        ours.push(scheme.to_owned());
    }
    Ok(ours)
}

fn opened_by(edition: &Edition, name: &str) -> Vec<String> {
    edition
        .schemes
        .iter()
        .filter(|scheme| handler(scheme).as_deref() == Some(name))
        .map(|&scheme| scheme.to_owned())
        .collect()
}

fn is_packaged(edition: &Edition) -> bool {
    let folders = std::env::var_os("XDG_DATA_DIRS")
        .filter(|folders| !folders.is_empty())
        .unwrap_or_else(|| "/usr/local/share:/usr/share".into());
    std::env::split_paths(&folders)
        .filter(|folder| folder.is_absolute())
        .map(|folder: PathBuf| folder.join("applications"))
        .any(|folder| {
            folder
                .join(format!("{}.desktop", edition.linux_app))
                .is_file()
        })
}

/// The desktop file that opens such links now. One whose program is gone does not
/// count, which GLib sees to.
fn handler(scheme: &str) -> Option<String> {
    let scheme = CString::new(scheme).ok()?;
    // SAFETY: the name is nul-terminated. What comes back is null or ours to let go of,
    // and the name in it lives as long.
    unsafe {
        let app = gio_sys::g_app_info_get_default_for_uri_scheme(scheme.as_ptr());
        if app.is_null() {
            return None;
        }
        let name = gio_sys::g_app_info_get_id(app);
        let name = (!name.is_null()).then(|| CStr::from_ptr(name).to_string_lossy().into_owned());
        gobject_sys::g_object_unref(app.cast());
        name
    }
}

fn claim(file: &str, scheme: &str) -> Result<(), Failure> {
    let status = outside("xdg-mime")
        .args(["default", file, &desktop_file::mime_type(scheme)])
        .status()
        .map_err(|error| Failure::from_io("launch.xdg-mime", &error))?;
    if status.success() {
        Ok(())
    } else {
        Err(Failure::new(FailureKind::Other, "launch.xdg-mime")
            .with_os_code(status.code().unwrap_or_default()))
    }
}
