use std::cell::Cell;
use std::ffi::c_void;

use glib_sys::{G_PRIORITY_DEFAULT, GFALSE, gboolean};

use super::{When, Work};
use crate::base::Failure;

const NESTED_RETRY_MS: u32 = 15;

struct Task {
    when: When,
    work: Cell<Option<Work>>,
}

pub(super) fn prepare() -> Result<(), Failure> {
    Ok(())
}

pub(super) fn post(when: When, work: Work) -> Result<(), Failure> {
    let task = Box::new(Task {
        when,
        work: Cell::new(Some(work)),
    });
    // SAFETY: GLib gives the pointer to `run` once and then to `release`, both on the
    // thread of the default context, and never touches it after that.
    unsafe {
        glib_sys::g_idle_add_full(
            G_PRIORITY_DEFAULT,
            Some(run),
            Box::into_raw(task).cast(),
            Some(release),
        );
    }
    Ok(())
}

unsafe extern "C" fn run(data: *mut c_void) -> gboolean {
    // SAFETY: the `Task` that `post` handed over, which `release` has not freed yet.
    let task = unsafe { &*data.cast::<Task>() };
    let Some(work) = task.work.take() else {
        return GFALSE;
    };
    // SAFETY: has no preconditions.
    let nested = unsafe { glib_sys::g_main_depth() } > 1;
    if nested && task.when == When::Settled {
        let again = Box::new(Task {
            when: task.when,
            work: Cell::new(Some(work)),
        });
        // SAFETY: as in `post`.
        unsafe {
            glib_sys::g_timeout_add_full(
                G_PRIORITY_DEFAULT,
                NESTED_RETRY_MS,
                Some(run),
                Box::into_raw(again).cast(),
                Some(release),
            );
        }
    } else {
        super::guarded(work);
    }
    GFALSE
}

unsafe extern "C" fn release(data: *mut c_void) {
    // SAFETY: made by `Box::into_raw`, and GLib calls this once, last.
    drop(unsafe { Box::from_raw(data.cast::<Task>()) });
}
