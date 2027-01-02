//! The title bar that the interface draws: GTK sees a press before Flutter does, and
//! takes the ones that belong to the window.

use std::ffi::c_void;
use std::mem::transmute;

use gdk_sys::{GDK_BUTTON_PRIMARY, GDK_BUTTON_SECONDARY, GdkEvent};
use gtk_sys::{
    GTK_EVENT_SEQUENCE_CLAIMED, GTK_EVENT_SEQUENCE_DENIED, GTK_PHASE_CAPTURE, GtkGesture,
    GtkGestureDrag, GtkGestureSingle,
};

use crate::window::rules::{Point, Spot};
use crate::window::with;

use super::{Native, ffi};

type OnPress = unsafe extern "C" fn(*mut GtkGesture, i32, f64, f64, *mut c_void);
type OnDrag = unsafe extern "C" fn(*mut GtkGesture, f64, f64, *mut c_void);

pub fn listen(native: &Native) {
    // SAFETY: see `Native`; each gesture is kept for as long as the program runs, and
    // each handler has the arguments of its signal.
    unsafe {
        let window = native.window.cast();
        let press = gtk_sys::gtk_gesture_multi_press_new(window);
        let drag = gtk_sys::gtk_gesture_drag_new(window);
        let menu = gtk_sys::gtk_gesture_multi_press_new(window);
        gtk_sys::gtk_gesture_single_set_button(menu.cast(), GDK_BUTTON_SECONDARY as u32);
        for gesture in [press, drag, menu] {
            let phase = GTK_PHASE_CAPTURE;
            gtk_sys::gtk_event_controller_set_propagation_phase(gesture.cast(), phase);
        }
        gtk_sys::gtk_gesture_group(press, drag);
        let pressed: unsafe extern "C" fn() = transmute(on_press as OnPress);
        let dragged: unsafe extern "C" fn() = transmute(on_drag as OnDrag);
        let asked: unsafe extern "C" fn() = transmute(on_menu as OnPress);
        ffi::connect(press.cast(), c"pressed", pressed, false);
        ffi::connect(drag.cast(), c"drag-update", dragged, false);
        ffi::connect(menu.cast(), c"pressed", asked, false);
    }
}

impl Native {
    fn is_bar(&self, x: f64, y: f64) -> bool {
        let inset = self.inset();
        let at = Point {
            x: x - f64::from(inset.0),
            y: y - f64::from(inset.1),
        };
        at.x >= 0.0 && crate::window::spot(at) != Spot::Content
    }

    fn is_bar_to_grab(&self, x: f64, y: f64) -> bool {
        let inset = self.inset();
        let at = Point {
            x: x - f64::from(inset.0),
            y: y - f64::from(inset.1),
        };
        // The button to maximize is the interface's own here.
        at.x >= 0.0 && crate::window::spot(at) == Spot::Bar
    }
}

/// # Safety
///
/// `gesture` is a gesture for one pointer that is under way.
unsafe fn last_event(gesture: *mut GtkGesture) -> *const GdkEvent {
    // SAFETY: as the caller promises.
    unsafe {
        let sequence =
            gtk_sys::gtk_gesture_single_get_current_sequence(gesture.cast::<GtkGestureSingle>());
        gtk_sys::gtk_gesture_get_last_event(gesture, sequence)
    }
}

unsafe extern "C" fn on_press(
    gesture: *mut GtkGesture,
    count: i32,
    x: f64,
    y: f64,
    _data: *mut c_void,
) {
    let is_bar = with(|window| window.system.is_bar_to_grab(x, y)) == Some(true);
    let state = if is_bar {
        GTK_EVENT_SEQUENCE_CLAIMED
    } else {
        GTK_EVENT_SEQUENCE_DENIED
    };
    // SAFETY: the gesture that called.
    unsafe { gtk_sys::gtk_gesture_set_state(gesture, state) };
    if is_bar && count % 2 == 0 {
        crate::window::tell(|window| {
            let _ = window.toggle_maximized();
        });
    }
}

/// The window goes along from where the press was: by the time the pointer has moved
/// enough to mean it, it is somewhere else.
unsafe extern "C" fn on_drag(gesture: *mut GtkGesture, by_x: f64, by_y: f64, _data: *mut c_void) {
    let (mut x, mut y) = (0.0, 0.0);
    // SAFETY: the gesture that called, and both numbers outlive the call.
    unsafe {
        gtk_sys::gtk_gesture_drag_get_start_point(gesture.cast::<GtkGestureDrag>(), &mut x, &mut y)
    };
    with(|window| {
        let native = &window.system;
        // SAFETY: see `Native`; the gesture is the one that called, and its event is
        // only read.
        unsafe {
            let window = native.window;
            let (far_x, far_y) = (by_x.round() as i32, by_y.round() as i32);
            if !native.is_bar_to_grab(x, y)
                || gtk_sys::gtk_drag_check_threshold(window.cast(), 0, 0, far_x, far_y) == 0
            {
                return;
            }
            let event = last_event(gesture);
            if event.is_null() {
                return;
            }
            let (mut root_x, mut root_y) = (0.0, 0.0);
            gdk_sys::gdk_event_get_root_coords(event, &mut root_x, &mut root_y);
            native.let_it_be();
            gtk_sys::gtk_gesture_set_state(gesture, GTK_EVENT_SEQUENCE_CLAIMED);
            gdk_sys::gdk_window_begin_move_drag_for_device(
                native.surface(),
                gdk_sys::gdk_event_get_device(event),
                GDK_BUTTON_PRIMARY,
                (root_x - by_x).round() as i32,
                (root_y - by_y).round() as i32,
                gdk_sys::gdk_event_get_time(event),
            );
            gtk_sys::gtk_event_controller_reset(gesture.cast());
        }
    });
}

unsafe extern "C" fn on_menu(
    gesture: *mut GtkGesture,
    _count: i32,
    x: f64,
    y: f64,
    _data: *mut c_void,
) {
    with(|window| {
        let native = &window.system;
        // SAFETY: as in `on_drag`; the copy of the event is ours, and is freed.
        unsafe {
            if !native.is_bar(x, y) {
                gtk_sys::gtk_gesture_set_state(gesture, GTK_EVENT_SEQUENCE_DENIED);
                return;
            }
            gtk_sys::gtk_gesture_set_state(gesture, GTK_EVENT_SEQUENCE_CLAIMED);
            let event = gdk_sys::gdk_event_copy(last_event(gesture));
            if !event.is_null() {
                gdk_sys::gdk_window_show_window_menu(native.surface(), event);
                gdk_sys::gdk_event_free(event);
            }
        }
    });
}
