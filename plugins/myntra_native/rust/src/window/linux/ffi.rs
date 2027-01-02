//! What GTK, GDK and Flutter have and no crate declares, and small things around them.

use std::ffi::{CStr, c_char, c_void};
use std::mem::transmute;
use std::ptr::null_mut;

use gdk_sys::{GDK_PROPERTY_CHANGE_MASK, GdkDisplay, GdkRGBA, GdkWindow};
use glib_sys::GList;
use gobject_sys::GObject;
use gtk_sys::GtkWidget;

/// # Safety
///
/// `display` is a display.
pub unsafe fn is_wayland(display: *mut GdkDisplay) -> bool {
    // SAFETY: as the caller promises; the name of a type is a constant.
    unsafe {
        let name = gobject_sys::g_type_name_from_instance(display.cast());
        !name.is_null() && CStr::from_ptr(name) == c"GdkWaylandDisplay"
    }
}

/// A function of a library that the program has loaded, if it has it.
fn find(name: &CStr) -> *mut c_void {
    // SAFETY: the name is nul-terminated.
    unsafe { libc::dlsym(libc::RTLD_DEFAULT, name.as_ptr()) }
}

/// The time X11 puts on an event that would happen now.
///
/// # Safety
///
/// `surface` is null or a window of GDK, and `display` the one it is on.
pub unsafe fn server_time(display: *mut GdkDisplay, surface: *mut GdkWindow) -> Option<u32> {
    // SAFETY: as the caller promises.
    if surface.is_null() || unsafe { is_wayland(display) } {
        return None;
    }
    let function = find(c"gdk_x11_get_server_time");
    if function.is_null() {
        return None;
    }
    // SAFETY: the function GTK documents under this name. It waits for an event that
    // the window only gets when it has asked for it, which it does first.
    unsafe {
        let events = gdk_sys::gdk_window_get_events(surface);
        gdk_sys::gdk_window_set_events(surface, events | GDK_PROPERTY_CHANGE_MASK);
        let server_time: unsafe extern "C" fn(*mut GdkWindow) -> u32 = transmute(function);
        Some(server_time(surface))
    }
}

/// What the view of Flutter paints behind the picture, black at first.
///
/// # Safety
///
/// `view` is the view of Flutter when the program has one.
pub unsafe fn set_view_background(view: *mut GtkWidget, color: &GdkRGBA) {
    let function = find(c"fl_view_set_background_color");
    if !function.is_null() {
        // SAFETY: the function Flutter documents under this name; the colour outlives
        // the call.
        unsafe {
            let set: unsafe extern "C" fn(*mut GtkWidget, *const GdkRGBA) = transmute(function);
            set(view, color);
        }
    }
}

/// Gives every widget in there that holds no other its size once more, even when it is
/// the size it has.
///
/// # Safety
///
/// `widget` is a widget, on the main thread.
pub unsafe fn allocate_again(widget: *mut GtkWidget) {
    // SAFETY: as the caller promises; the list is ours, and what is in it lives as long
    // as the widget that holds it.
    unsafe {
        let container = gtk_sys::gtk_container_get_type();
        let children = if gobject_sys::g_type_check_instance_is_a(widget.cast(), container) != 0 {
            gtk_sys::gtk_container_get_children(widget.cast())
        } else {
            null_mut()
        };
        if children.is_null() {
            gtk_sys::gtk_widget_queue_resize(widget);
            return;
        }
        let mut child: *mut GList = children;
        while !child.is_null() {
            allocate_again((*child).data.cast());
            child = (*child).next;
        }
        glib_sys::g_list_free(children);
    }
}

/// # Safety
///
/// `object` lives as long as the program, and `handler` is what GTK documents for the
/// signal, without what goes along with it.
pub unsafe fn connect(
    object: *mut c_void,
    signal: &CStr,
    handler: unsafe extern "C" fn(),
    is_after: bool,
) {
    let flags = if is_after {
        gobject_sys::G_CONNECT_AFTER
    } else {
        0
    };
    // SAFETY: as the caller promises.
    unsafe {
        gobject_sys::g_signal_connect_data(
            object.cast::<GObject>(),
            signal.as_ptr().cast::<c_char>(),
            Some(handler),
            null_mut(),
            None,
            flags,
        )
    };
}
