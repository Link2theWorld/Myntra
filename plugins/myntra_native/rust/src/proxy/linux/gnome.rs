//! Settings kept by GSettings, for GNOME and MATE.

use std::ffi::{CStr, CString};
use std::ptr::{null, null_mut};

use gio_sys::{
    GSettings, g_settings_apply, g_settings_backend_get_default, g_settings_delay,
    g_settings_get_child, g_settings_get_user_value, g_settings_is_writable, g_settings_new_full,
    g_settings_reset, g_settings_schema_has_key, g_settings_schema_source_get_default,
    g_settings_schema_source_lookup, g_settings_schema_unref, g_settings_set_value,
    g_settings_sync,
};
use glib_sys::{
    GFALSE, GTRUE, GVariant, g_free, g_variant_get_int32, g_variant_get_string, g_variant_get_strv,
    g_variant_is_of_type, g_variant_new_int32, g_variant_new_string, g_variant_new_strv,
    g_variant_unref,
};
use gobject_sys::{GObject, g_object_unref, g_type_name_from_instance};
use serde_json::{Value, json};

use super::managed;
use crate::base::{Failure, FailureKind};
use crate::proxy::layout::piece::{GNOME_BYPASS, GNOME_MODE, GNOME_PROXIES, GNOME_SCRIPT};
use crate::proxy::system::Settings;

/// Asking for settings that are not installed ends the whole program, so everything
/// that is going to be used is looked up first.
pub fn is_there(id: &str) -> bool {
    has_keys(id, &[GNOME_MODE, GNOME_BYPASS, GNOME_SCRIPT])
        && GNOME_PROXIES
            .iter()
            .all(|name| has_keys(&format!("{id}.{name}"), &["host", "port"]))
}

fn has_keys(id: &str, keys: &[&str]) -> bool {
    let id = c_string(id);
    // SAFETY: the source lives for as long as the program, the names end in a nul, and
    // the schema is let go of once.
    unsafe {
        let source = g_settings_schema_source_get_default();
        if source.is_null() {
            return false;
        }
        let schema = g_settings_schema_source_lookup(source, id.as_ptr(), GTRUE);
        if schema.is_null() {
            return false;
        }
        let has_all = keys.iter().all(|key| {
            let key = c_string(key);
            g_settings_schema_has_key(schema, key.as_ptr()) != GFALSE
        });
        g_settings_schema_unref(schema);
        has_all
    }
}

pub fn read(id: &str) -> Result<Settings, Failure> {
    let all = Group::open(id)?;
    let mut settings = Settings::new();
    for name in GNOME_PROXIES {
        let proxy = all.child(name);
        let value = json!({"host": proxy.get("host"), "port": proxy.get("port")});
        settings.insert(name.to_owned(), value);
    }
    for name in [GNOME_BYPASS, GNOME_SCRIPT, GNOME_MODE] {
        settings.insert(name.to_owned(), all.get(name));
    }
    Ok(settings)
}

/// All of it reaches the disk and the other programs at once.
pub fn write(id: &str, now: &Settings, then: &Settings) -> Result<(), Failure> {
    let nothing = Value::Null;
    let all = Group::open(id)?;
    // SAFETY: the object is alive. What is opened from it later waits along with it.
    unsafe { g_settings_delay(all.0) };
    let proxies = GNOME_PROXIES.map(|name| (name, all.child(name)));
    let mut changes = Vec::new();
    for (name, value) in then {
        let before = now.get(name).unwrap_or(&nothing);
        match proxies.iter().find(|(proxy, _)| proxy == name) {
            Some((_, proxy)) => {
                for key in ["host", "port"] {
                    if value[key] != before[key] {
                        changes.push((proxy, key, &value[key]));
                    }
                }
            }
            None if value != before => changes.push((&all, name.as_str(), value)),
            None => {}
        }
    }
    if changes
        .iter()
        .any(|(group, key, _)| !group.is_writable(key))
    {
        return Err(managed());
    }
    for (group, key, value) in changes {
        group.set(key, value)?;
    }
    // SAFETY: the object is alive.
    unsafe {
        g_settings_apply(all.0);
        g_settings_sync();
    }
    Ok(())
}

/// One schema of settings.
struct Group(*mut GSettings);

impl Group {
    fn open(id: &str) -> Result<Self, Failure> {
        // SAFETY: both are objects of the library, and each is let go of once.
        unsafe {
            let store = g_settings_backend_get_default();
            let kind = CStr::from_ptr(g_type_name_from_instance(store.cast()));
            let forgets = kind == c"GMemorySettingsBackend";
            g_object_unref(store.cast::<GObject>());
            if forgets {
                // Whatever is written ends with this process, and nobody else sees it.
                return Err(Failure::unsupported("proxy.no-dconf"));
            }
        }
        let missing = || Failure::unsupported("proxy.desktop");
        let id = c_string(id);
        // SAFETY: the schema is there, which was looked up, and the settings keep it.
        unsafe {
            let source = g_settings_schema_source_get_default();
            if source.is_null() {
                return Err(missing());
            }
            let schema = g_settings_schema_source_lookup(source, id.as_ptr(), GTRUE);
            if schema.is_null() {
                return Err(missing());
            }
            let settings = g_settings_new_full(schema, null_mut(), null());
            g_settings_schema_unref(schema);
            Ok(Self(settings))
        }
    }

    fn child(&self, name: &str) -> Self {
        let name = c_string(name);
        // SAFETY: the object is alive, and `is_there` has seen the child.
        Self(unsafe { g_settings_get_child(self.0, name.as_ptr()) })
    }

    /// Null for what the user has never set.
    fn get(&self, key: &str) -> Value {
        let key = c_string(key);
        // SAFETY: the object is alive, and `is_there` has seen the key. The value is
        // ours to let go of.
        unsafe {
            let value = g_settings_get_user_value(self.0, key.as_ptr());
            if value.is_null() {
                return Value::Null;
            }
            let read = plain(value);
            g_variant_unref(value);
            read
        }
    }

    fn is_writable(&self, key: &str) -> bool {
        let key = c_string(key);
        // SAFETY: the object is alive, and the name ends in a nul.
        unsafe { g_settings_is_writable(self.0, key.as_ptr()) != GFALSE }
    }

    fn set(&self, key: &str, value: &Value) -> Result<(), Failure> {
        let name = c_string(key);
        // SAFETY: the object is alive, `is_there` has seen the key, and the settings
        // take the new value over.
        let is_set = unsafe {
            match value {
                Value::Null => {
                    g_settings_reset(self.0, name.as_ptr());
                    GTRUE
                }
                _ => g_settings_set_value(self.0, name.as_ptr(), variant(value)),
            }
        };
        if is_set == GFALSE {
            return Err(Failure::new(FailureKind::Other, "proxy.gsettings"));
        }
        Ok(())
    }
}

impl Drop for Group {
    fn drop(&mut self) {
        // SAFETY: ours, and let go of once.
        unsafe { g_object_unref(self.0.cast()) };
    }
}

/// # Safety
///
/// `value` is alive.
unsafe fn plain(value: *mut GVariant) -> Value {
    // SAFETY: as the caller promises. Every getter is only called for its own type, the
    // strings belong to the value, and the array of them is ours.
    unsafe {
        let is = |kind: &CStr| g_variant_is_of_type(value, kind.as_ptr().cast()) != GFALSE;
        let text = |text| json!(CStr::from_ptr(text).to_string_lossy());
        if is(c"s") {
            text(g_variant_get_string(value, null_mut()))
        } else if is(c"i") {
            json!(g_variant_get_int32(value))
        } else if is(c"as") {
            let mut count = 0;
            let texts = g_variant_get_strv(value, &mut count);
            let list = (0..count).map(|at| text(*texts.add(at))).collect();
            g_free(texts.cast_mut().cast());
            list
        } else {
            Value::Null
        }
    }
}

/// Only ever a text, a port or a list of texts.
fn variant(value: &Value) -> *mut GVariant {
    let text = |value: &Value| c_string(value.as_str().unwrap_or_default());
    // SAFETY: the texts are copied, and their number is that of the list.
    unsafe {
        match value {
            Value::Number(number) => {
                let number = number
                    .as_i64()
                    .and_then(|number| i32::try_from(number).ok());
                g_variant_new_int32(number.unwrap_or_default())
            }
            Value::Array(list) => {
                let texts: Vec<_> = list.iter().map(text).collect();
                let pointers: Vec<_> = texts.iter().map(|text| text.as_ptr()).collect();
                g_variant_new_strv(pointers.as_ptr(), pointers.len() as isize)
            }
            _ => g_variant_new_string(text(value).as_ptr()),
        }
    }
}

/// None of our names has a nul in it. A value of the user that did would end there.
fn c_string(text: &str) -> CString {
    CString::new(text.split('\0').next().unwrap_or_default()).unwrap_or_default()
}
