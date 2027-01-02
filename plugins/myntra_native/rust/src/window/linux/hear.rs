//! What GTK says about the window.

use std::ffi::c_void;
use std::mem::transmute;

use gdk_sys::{
    GDK_CONFIGURE, GDK_DELETE, GDK_FOCUS_CHANGE, GDK_MAP, GDK_PROPERTY_NOTIFY, GDK_WINDOW_STATE,
    GdkEvent, GdkRectangle,
};
use glib_sys::{GFALSE, GTRUE, gboolean};
use gtk_sys::GtkWidget;

use crate::window::with;

use super::{Native, ffi};

type OnEvent = unsafe extern "C" fn(*mut GtkWidget, *mut GdkEvent, *mut c_void) -> gboolean;
type OnEventAfter = unsafe extern "C" fn(*mut GtkWidget, *mut GdkEvent, *mut c_void);
type OnDraw = unsafe extern "C" fn(*mut GtkWidget, *mut c_void, *mut c_void) -> gboolean;
type OnSize = unsafe extern "C" fn(*mut GtkWidget, *mut GdkRectangle, *mut c_void);

pub fn listen(native: &Native) {
    // SAFETY: see `Native`; each handler has the arguments of its signal.
    unsafe {
        let first: unsafe extern "C" fn() = transmute(on_event as OnEvent);
        let after: unsafe extern "C" fn() = transmute(after_event as OnEventAfter);
        let drawn: unsafe extern "C" fn() = transmute(on_draw as OnDraw);
        let sized: unsafe extern "C" fn() = transmute(on_size as OnSize);
        ffi::connect(native.window.cast(), c"event", first, false);
        ffi::connect(native.window.cast(), c"event-after", after, false);
        ffi::connect(native.window.cast(), c"draw", drawn, false);
        ffi::connect(native.view.cast(), c"size-allocate", sized, true);
    }
}

/// Before anybody else, because Flutter answers a request to close by leaving.
unsafe extern "C" fn on_event(
    _window: *mut GtkWidget,
    event: *mut GdkEvent,
    _data: *mut c_void,
) -> gboolean {
    // SAFETY: GTK passes an event, and every event begins with its kind.
    if unsafe { (*event).type_ } != GDK_DELETE {
        return GFALSE;
    }
    with(|window| window.close_asked());
    GTRUE
}

/// Once GTK has taken note of it itself.
unsafe extern "C" fn after_event(
    _window: *mut GtkWidget,
    event: *mut GdkEvent,
    _data: *mut c_void,
) {
    // SAFETY: as above.
    let kind = unsafe { (*event).type_ };
    if !matches!(
        kind,
        GDK_CONFIGURE | GDK_FOCUS_CHANGE | GDK_MAP | GDK_PROPERTY_NOTIFY | GDK_WINDOW_STATE
    ) {
        return;
    }
    // SAFETY: an event of that kind has these fields.
    if kind == GDK_PROPERTY_NOTIFY && !ffi::is_state_of_window(unsafe { (*event).property.atom }) {
        return;
    }
    with(|window| {
        match kind {
            GDK_MAP => window.system.mapped(),
            GDK_PROPERTY_NOTIFY => window.system.read_above(),
            GDK_FOCUS_CHANGE | GDK_WINDOW_STATE => window.system.state_changed(),
            _ => {}
        }
        window.look_again();
    });
}

/// For every picture, and all but the first are none of our business.
unsafe extern "C" fn on_draw(
    _window: *mut GtkWidget,
    _canvas: *mut c_void,
    _data: *mut c_void,
) -> gboolean {
    with(|window| {
        if window.system.drawn() {
            window.look_again();
        }
    });
    GFALSE
}

unsafe extern "C" fn on_size(_view: *mut GtkWidget, _size: *mut GdkRectangle, _data: *mut c_void) {
    with(|window| window.look_again());
}
