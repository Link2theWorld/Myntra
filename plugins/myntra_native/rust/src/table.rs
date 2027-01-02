//! What the program around the interface calls, in C, mostly before there is any
//! Dart. `include/myntra_native.h` says the same for its side.

use std::ffi::{CStr, c_char, c_void};
use std::panic::{AssertUnwindSafe, catch_unwind};

use crate::base::{edition, journal, main_thread};
use crate::wiring::{Signal, raise};
use crate::{launch, proxy, window};

pub const VERSION: u32 = 1;

const GO_ON: i32 = -1;
const CLEAR_STALE_PROXY: &str = "--clear-stale-proxy";
const WATCH_SYSTEM_PROXY: &str = "--watch-system-proxy";
#[cfg(windows)]
const CLEAN_UP: &str = "--clean-up";
/// A check of the package, which another running Myntra may not stop.
const CHECK_LOOPBACK: &str = "--check-loopback";

#[repr(C)]
pub struct Table {
    pub version: u32,
    pub size: u32,
    pub early: extern "C" fn() -> i32,
    pub app_will_launch: extern "C" fn(),
    pub claim: extern "C" fn() -> i32,
    pub deliver: unsafe extern "C" fn(*const *const c_char, i32, *const c_char),
    pub attach_window: extern "C" fn(*mut c_void, *mut c_void) -> i32,
    pub reopen: extern "C" fn(),
    pub quit_asked: extern "C" fn(i32) -> i32,
}

static TABLE: Table = Table {
    version: VERSION,
    size: size_of::<Table>() as u32,
    early,
    app_will_launch,
    claim,
    deliver,
    attach_window,
    reopen,
    quit_asked,
};

/// Null when the program and this library are not from the same version or edition,
/// which means the installation is not whole.
///
/// # Safety
///
/// `edition` is null or a nul-terminated string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn myntra_native_table(version: u32, edition: *const c_char) -> *const Table {
    // SAFETY: as the caller promises.
    let edition = unsafe { text(edition) };
    let chosen = edition.is_some_and(|name| guarded(false, || edition::choose(&name).is_ok()));
    if version == VERSION && chosen {
        &TABLE
    } else {
        std::ptr::null()
    }
}

extern "C" fn early() -> i32 {
    guarded(GO_ON, || {
        journal::install();
        match first_argument().and_then(|first| early_task(&first)) {
            Some(task) => task(),
            None => {
                if let Err(failure) = main_thread::claim() {
                    log::error!("the main thread is out of reach: {failure}");
                }
                GO_ON
            }
        }
    })
}

/// The only one that may ask for anything but the interface. Anybody can have a link
/// opened, and a quotation mark in it makes arguments out of the rest of it on Windows.
fn first_argument() -> Option<String> {
    let first = std::env::args_os().nth(1)?;
    Some(first.to_string_lossy().into_owned())
}

/// These run in place of the interface, and their result is the exit code.
fn early_task(first: &str) -> Option<fn() -> i32> {
    match first {
        CLEAR_STALE_PROXY => Some(proxy::clear_stale),
        WATCH_SYSTEM_PROXY => Some(proxy::watch),
        #[cfg(windows)]
        CLEAN_UP => Some(clean_up),
        _ => None,
    }
}

#[cfg(windows)]
fn clean_up() -> i32 {
    proxy::clear_stale() | launch::forget()
}

extern "C" fn app_will_launch() {
    guarded((), launch::app_will_launch);
}

extern "C" fn claim() -> i32 {
    guarded(0, || {
        let is_check = first_argument().is_some_and(|first| first == CHECK_LOOPBACK);
        i32::from(!is_check && launch::claim())
    })
}

/// # Safety
///
/// `arguments` points to `count` nul-terminated strings, and `activation` is null or
/// one more.
unsafe extern "C" fn deliver(
    arguments: *const *const c_char,
    count: i32,
    activation: *const c_char,
) {
    let count = usize::try_from(count).unwrap_or_default();
    let arguments = if arguments.is_null() {
        Vec::new()
    } else {
        (0..count)
            // SAFETY: as the caller promises.
            .filter_map(|index| unsafe { text(*arguments.add(index)) })
            .collect()
    };
    // SAFETY: as the caller promises.
    let activation = unsafe { text(activation) };
    guarded((), || launch::deliver(arguments, activation));
}

extern "C" fn attach_window(native_window: *mut c_void, view: *mut c_void) -> i32 {
    guarded(0, || match window::attach(native_window, view) {
        Ok(()) => 1,
        Err(failure) => {
            log::error!("the window cannot be taken over: {failure}");
            0
        }
    })
}

extern "C" fn reopen() {
    guarded((), || raise(Signal::StartedAgain));
}

extern "C" fn quit_asked(reason: i32) -> i32 {
    guarded(0, || i32::from(window::quit_asked(reason)))
}

/// A panic may not go out into C.
fn guarded<T>(instead: T, work: impl FnOnce() -> T) -> T {
    catch_unwind(AssertUnwindSafe(work)).unwrap_or_else(|_| {
        log::error!("a call from the program panicked");
        instead
    })
}

/// # Safety
///
/// `text` is null or a nul-terminated string.
unsafe fn text(text: *const c_char) -> Option<String> {
    if text.is_null() {
        return None;
    }
    // SAFETY: as the caller promises.
    let text = unsafe { CStr::from_ptr(text) };
    Some(text.to_string_lossy().into_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_same_version_and_a_known_edition_get_the_table() {
        let table = |version, edition: &CStr| {
            // SAFETY: a literal is nul-terminated.
            unsafe { myntra_native_table(version, edition.as_ptr()) }
        };
        assert!(!table(VERSION, c"stage").is_null());
        assert!(table(VERSION + 1, c"stage").is_null());
        assert!(table(VERSION, c"other").is_null());
        assert!(table(VERSION, c"concord").is_null());
        // SAFETY: null is allowed.
        assert!(unsafe { myntra_native_table(VERSION, std::ptr::null()) }.is_null());
    }

    #[test]
    fn the_arguments_that_run_without_the_interface_are_known() {
        assert!(early_task(CLEAR_STALE_PROXY).is_some());
        assert!(early_task(WATCH_SYSTEM_PROXY).is_some());
        assert_eq!(early_task("--clean-up").is_some(), cfg!(windows));
        for other in ["", CHECK_LOOPBACK, "myntra-concord://pair"] {
            assert!(early_task(other).is_none(), "{other}");
        }
        assert!(early_task(&format!("a://b {CLEAR_STALE_PROXY}")).is_none());
    }

    #[test]
    fn the_header_lists_the_same_functions_in_the_same_order() {
        let fields = |source: &str, start: &str, name: fn(&str) -> Option<&str>| {
            source
                .lines()
                .skip_while(|line| !line.starts_with(start))
                .skip(1)
                .take_while(|line| !line.starts_with('}'))
                .filter_map(|line| name(line).map(str::to_owned))
                .collect::<Vec<_>>()
        };
        let here = fields(include_str!("table.rs"), "pub struct Table", |line| {
            line.trim().strip_prefix("pub ")?.split(':').next()
        });
        let header = include_str!("../../include/myntra_native.h");
        let there = fields(header, "typedef struct MyntraNativeTable", |line| {
            let line = line.trim();
            match line.split_once("(*") {
                Some((_, rest)) => rest.split(')').next(),
                None => line.strip_prefix("uint32_t ")?.strip_suffix(';'),
            }
        });
        assert_eq!(here.len(), 9);
        assert_eq!(here, there);
        assert!(header.contains(&format!("#define MYNTRA_NATIVE_VERSION {VERSION}u")));
    }

    #[test]
    fn a_panic_stays_inside() {
        assert_eq!(guarded(3, || panic!("no luck")), 3);
    }
}
