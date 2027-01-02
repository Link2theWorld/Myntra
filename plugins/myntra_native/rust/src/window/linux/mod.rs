mod bar;
mod ffi;
mod hear;
mod screen;

use std::cell::Cell;
use std::ffi::{CString, c_void};
use std::ptr::null_mut;
use std::time::{Duration, Instant};

use gdk_sys::{
    GDK_CURRENT_TIME, GDK_PROPERTY_CHANGE_MASK, GDK_WINDOW_STATE_FOCUSED,
    GDK_WINDOW_STATE_FULLSCREEN, GDK_WINDOW_STATE_ICONIFIED, GDK_WINDOW_STATE_MAXIMIZED,
    GDK_WINDOW_STATE_TILED, GdkDisplay, GdkRGBA, GdkRectangle, GdkScreen, GdkWindow,
    GdkWindowState,
};
use gtk_sys::{
    GTK_STYLE_PROVIDER_PRIORITY_APPLICATION, GtkAllocation, GtkCssProvider, GtkHeaderBar,
    GtkWidget, GtkWindow,
};

use crate::api::window::{QuitReason, WindowLook};
use crate::base::main_thread::When;
use crate::base::{Failure, FailureKind};

use super::rules::{Display, Frame, Point, SMALLEST};
use super::system::{Dress, Glance, System};

const NAME: &std::ffi::CStr = c"myntra-window";

/// A window manager may move a window once more after it has shown it, and what it is
/// asked for is not what comes of it. So it is looked at this long after, each time
/// told again when it is not where it belongs, and then left alone.
const CORRECTIONS: [Duration; 3] = [
    Duration::from_millis(50),
    Duration::from_millis(150),
    Duration::from_millis(400),
];

/// What takes the size of the window out of its own hands.
const SIZED_BY_DESKTOP: GdkWindowState =
    GDK_WINDOW_STATE_MAXIMIZED | GDK_WINDOW_STATE_FULLSCREEN | GDK_WINDOW_STATE_TILED;

/// A window gets the keyboard within this time after it came up, or not at all.
const ARRIVING: Duration = Duration::from_millis(500);

/// Wayland never says that a window is minimized, only that it lost the keyboard.
const MINIMIZING: Duration = Duration::from_millis(500);

/// What a click or a key was worth is used up, or too old to mean this window.
const ACTIVATION_LASTS: Duration = Duration::from_secs(5);

pub fn when() -> When {
    When::Settled
}

/// The interface ends the program by itself.
pub fn answered(_reason: QuitReason, _leave: bool) {}

/// Both pointers stay good for as long as the program runs: `attach` takes a reference
/// of its own to each. They are only used on the main thread.
pub struct Native {
    window: *mut GtkWindow,
    view: *mut GtkWidget,
    style: *mut GtkCssProvider,
    is_wayland: bool,
    title: Cell<Option<CString>>,
    /// Where it belongs while it is hidden, or not there yet.
    wanted: Cell<Frame>,
    /// What was last asked for, which is not what comes of it where the system adds a
    /// shadow or a border.
    asked: Cell<Frame>,
    /// Count the times it was put somewhere, and the times that is over.
    settling: Cell<u32>,
    settled: Cell<u32>,
    was_maximized: Cell<bool>,
    was_sized_by_desktop: Cell<bool>,
    came_up_at: Cell<Option<Instant>>,
    /// It was told to show and has not been drawn yet, which on Wayland waits for the
    /// first word of the desktop.
    is_coming: Cell<bool>,
    /// What X11 says of it, because GTK does not tell for a window that can be seen.
    is_above: Cell<bool>,
    minimizes_when_mapped: Cell<bool>,
    minimized_at: Cell<Option<Instant>>,
    seems_minimized: Cell<bool>,
    activation_came_at: Cell<Option<Instant>>,
}

impl Native {
    pub fn attach(window: *mut c_void, view: *mut c_void) -> Result<Self, Failure> {
        let invalid = |what| Failure::new(FailureKind::Invalid, "window.attach").with_detail(what);
        let window = window.cast::<GtkWindow>();
        let view = view.cast::<GtkWidget>();
        if window.is_null() || view.is_null() {
            return Err(invalid("nothing to attach to"));
        }
        // SAFETY: the runner passes its window and the view in it.
        unsafe {
            if gtk_sys::gtk_window_get_titlebar(window).is_null() {
                // Only possible before the window is realized, which the view needs.
                return Err(invalid("no title bar of its own"));
            }
            gobject_sys::g_object_ref(window.cast());
            gobject_sys::g_object_ref(view.cast());
            gtk_sys::gtk_widget_set_name(window.cast(), NAME.as_ptr());
            gtk_sys::gtk_widget_add_events(window.cast(), GDK_PROPERTY_CHANGE_MASK as i32);
            let (width, height) = (SMALLEST.width as i32, SMALLEST.height as i32);
            gtk_sys::gtk_widget_set_size_request(view, width, height);
            let style = gtk_sys::gtk_css_provider_new();
            gtk_sys::gtk_style_context_add_provider_for_screen(
                gtk_sys::gtk_window_get_screen(window),
                style.cast(),
                GTK_STYLE_PROVIDER_PRIORITY_APPLICATION as u32,
            );
            let native = Self {
                window,
                view,
                style,
                is_wayland: ffi::is_wayland(gtk_sys::gtk_widget_get_display(window.cast())),
                title: Cell::new(None),
                wanted: Cell::new(Frame::default()),
                asked: Cell::new(Frame::default()),
                settling: Cell::new(0),
                settled: Cell::new(0),
                was_maximized: Cell::new(false),
                was_sized_by_desktop: Cell::new(false),
                came_up_at: Cell::new(None),
                is_coming: Cell::new(false),
                is_above: Cell::new(false),
                minimizes_when_mapped: Cell::new(false),
                minimized_at: Cell::new(None),
                seems_minimized: Cell::new(false),
                activation_came_at: Cell::new(None),
            };
            hear::listen(&native);
            bar::listen(&native);
            Ok(native)
        }
    }

    fn display(&self) -> *mut GdkDisplay {
        // SAFETY: see `Native`.
        unsafe { gtk_sys::gtk_widget_get_display(self.window.cast()) }
    }

    fn screen(&self) -> *mut GdkScreen {
        // SAFETY: see `Native`.
        unsafe { gtk_sys::gtk_window_get_screen(self.window) }
    }

    /// Null until the window is realized.
    fn surface(&self) -> *mut GdkWindow {
        // SAFETY: see `Native`.
        unsafe { gtk_sys::gtk_widget_get_window(self.window.cast()) }
    }

    fn is_shown(&self) -> bool {
        // SAFETY: see `Native`.
        unsafe { gtk_sys::gtk_widget_get_visible(self.window.cast()) != 0 }
    }

    fn state(&self) -> GdkWindowState {
        let surface = self.surface();
        if surface.is_null() {
            return 0;
        }
        // SAFETY: not null, and it lives as long as the window is realized.
        unsafe { gdk_sys::gdk_window_get_state(surface) }
    }

    fn has_keyboard(&self) -> bool {
        if self.is_wayland {
            // GDK says so from the start, before anybody has given it the keyboard.
            !self.is_coming.get() && self.state() & GDK_WINDOW_STATE_FOCUSED != 0
        } else {
            // Not every window manager says so in the state of the window.
            // SAFETY: see `Native`.
            unsafe { gtk_sys::gtk_window_is_active(self.window) != 0 }
        }
    }

    /// Where the view begins in the window, past its shadow.
    fn inset(&self) -> (i32, i32) {
        let (mut x, mut y) = (0, 0);
        // SAFETY: see `Native`; both numbers outlive the call.
        unsafe {
            gtk_sys::gtk_widget_translate_coordinates(
                self.view,
                self.window.cast(),
                0,
                0,
                &mut x,
                &mut y,
            )
        };
        (x, y)
    }

    /// What the user calls the window, without the shadow around it.
    fn actual(&self) -> Option<Frame> {
        let surface = self.surface();
        if surface.is_null() {
            return None;
        }
        let (mut left, mut top) = (0, 0);
        let mut size = GtkAllocation {
            x: 0,
            y: 0,
            width: 0,
            height: 0,
        };
        // SAFETY: see `Native`; the surface is not null, and the rest outlives the calls.
        unsafe {
            if !self.is_wayland {
                gdk_sys::gdk_window_get_origin(surface, &mut left, &mut top);
            }
            gtk_sys::gtk_widget_get_allocation(self.view, &mut size);
        }
        let inset = if self.is_wayland {
            (0, 0)
        } else {
            self.inset()
        };
        Some(Frame::new(
            (left + inset.0).into(),
            (top + inset.1).into(),
            size.width.into(),
            size.height.into(),
        ))
    }

    fn ask_for(&self, frame: Frame) {
        self.asked.set(frame);
        let round = |length: f64| length.round() as i32;
        let (width, height) = (round(frame.width).max(1), round(frame.height).max(1));
        // SAFETY: see `Native`.
        unsafe {
            // A window that is hidden takes the size from here when it is shown, and
            // one that is not from the next call.
            gtk_sys::gtk_window_set_default_size(self.window, width, height);
            gtk_sys::gtk_window_resize(self.window, width, height);
            if !self.is_wayland {
                gtk_sys::gtk_window_move(self.window, round(frame.left), round(frame.top));
            }
        }
    }

    fn is_settling(&self) -> bool {
        self.settling.get() != self.settled.get()
    }

    fn settle(&self) {
        let number = self.settling.get().wrapping_add(1);
        self.settling.set(number);
        for (index, wait) in CORRECTIONS.into_iter().enumerate() {
            let is_last = index + 1 == CORRECTIONS.len();
            super::later(wait, move || {
                super::with(|window| {
                    window.system.correct(number, is_last);
                    window.look_again();
                });
            });
        }
    }

    /// Asks again when the window is somewhere else than it was put. On Wayland it gets
    /// the size it asks for, or has a reason not to.
    fn correct(&self, number: u32, is_last: bool) {
        if number != self.settling.get() || !self.is_settling() {
            return;
        }
        if is_last {
            self.let_it_be();
        }
        let is_plain = self.is_shown() && self.state() & SIZED_BY_DESKTOP == 0;
        let Some(actual) = self.actual().filter(|_| is_plain && !self.is_wayland) else {
            return;
        };
        let (wanted, asked) = (self.wanted.get(), self.asked.get());
        if actual.is_near(&wanted) {
            return;
        }
        log::debug!("the window is at {actual:?} and not at {wanted:?}");
        self.ask_for(Frame::new(
            asked_again(asked.left, wanted.left, actual.left),
            asked_again(asked.top, wanted.top, actual.top),
            asked_again(asked.width, wanted.width, actual.width),
            asked_again(asked.height, wanted.height, actual.height),
        ));
    }

    /// The user has it now.
    fn let_it_be(&self) {
        self.settled.set(self.settling.get());
    }

    fn is_maximized(&self) -> bool {
        // SAFETY: see `Native`.
        unsafe { gtk_sys::gtk_window_is_maximized(self.window) != 0 }
    }

    /// The window is there, for the first time or again.
    fn mapped(&self) {
        if self.minimizes_when_mapped.take() {
            let _ = self.minimize();
            self.seems_minimized.set(self.is_wayland);
        }
        if self.is_wayland {
            // It is on a new surface, which Flutter only takes when it is given a size.
            // SAFETY: see `Native`.
            unsafe { ffi::allocate_again(self.view) };
        }
    }

    /// True for the first picture since it was told to show.
    fn drawn(&self) -> bool {
        self.is_coming.take()
    }

    /// The window manager has changed something, or has the window for the first time.
    fn read_above(&self) {
        // SAFETY: see `Native`; the surface is null or there.
        self.is_above
            .set(!self.is_wayland && unsafe { ffi::is_above(self.surface()) });
    }

    fn state_changed(&self) {
        let is_sized = self.state() & SIZED_BY_DESKTOP != 0;
        let has_its_size_back = self.was_sized_by_desktop.replace(is_sized) && !is_sized;
        if has_its_size_back && self.is_wayland && self.is_shown() {
            // Nobody else there knows the size a window had that came up maximized.
            self.ask_for(self.wanted.get());
            self.settle();
        }
        if self.has_keyboard() {
            self.seems_minimized.set(false);
        } else if let Some(at) = self.minimized_at.take() {
            self.seems_minimized.set(at.elapsed() < MINIMIZING);
        }
    }

    pub fn use_activation(&self, token: &str) {
        let Ok(token) = CString::new(token) else {
            return;
        };
        self.activation_came_at.set(Some(Instant::now()));
        // SAFETY: see `Native`; the display is of the kind the call is for, and the text
        // outlives both calls.
        unsafe {
            if self.is_wayland {
                gdk_wayland_sys::gdk_wayland_display_set_startup_notification_id(
                    self.display().cast(),
                    token.as_ptr(),
                );
            } else {
                gtk_sys::gtk_window_set_startup_id(self.window, token.as_ptr());
            }
        }
    }

    fn appear(&self) {
        self.came_up_at.set(Some(Instant::now()));
        self.is_coming.set(true);
        self.ask_for(self.wanted.get());
        self.settle();
        // SAFETY: see `Native`.
        unsafe {
            if self.was_maximized.take() {
                gtk_sys::gtk_window_maximize(self.window);
            }
            gtk_sys::gtk_widget_show(self.window.cast());
        }
    }

    fn disappear(&self) {
        // SAFETY: see `Native`.
        unsafe { gtk_sys::gtk_widget_hide(self.window.cast()) };
    }
}

/// By as much more as a border or a shadow took away. A gap that is wider comes from
/// somebody else, or from an answer that is not there yet.
fn asked_again(asked: f64, wanted: f64, actual: f64) -> f64 {
    const WIDEST_BORDER: f64 = 64.0;
    let gap = wanted - actual;
    if gap.abs() <= WIDEST_BORDER {
        asked + gap
    } else {
        wanted
    }
}

fn of_rectangle(area: &GdkRectangle) -> Frame {
    Frame::new(
        area.x.into(),
        area.y.into(),
        area.width.into(),
        area.height.into(),
    )
}

impl System for Native {
    const SAVES_SCALE: bool = false;
    const TITLE: f64 = 32.0;
    const FORGETS_WHEN_HIDDEN: bool = true;

    fn glance(&self) -> Glance {
        let state = self.state();
        let visible = self.is_shown();
        let minimized =
            visible && (state & GDK_WINDOW_STATE_ICONIFIED != 0 || self.seems_minimized.get());
        let full_screen = state & GDK_WINDOW_STATE_FULLSCREEN != 0;
        let maximized = if visible {
            self.is_maximized()
        } else {
            self.was_maximized.get()
        };
        let is_there = visible && !minimized && !self.is_settling();
        let actual = self.actual().filter(|_| is_there);
        if let Some(actual) = actual
            && !maximized
            && !full_screen
        {
            self.wanted.set(actual);
        }
        // SAFETY: see `Native`.
        let scale = unsafe { gtk_sys::gtk_widget_get_scale_factor(self.window.cast()) };
        Glance {
            visible,
            focused: visible && !minimized && self.has_keyboard(),
            minimized,
            maximized,
            full_screen,
            pinned: self.is_above.get(),
            frame: actual.unwrap_or(self.wanted.get()),
            units: 1.0,
            scale: scale.into(),
        }
    }

    fn displays(&self) -> Vec<Display> {
        let display = self.display();
        // SAFETY: the display lives as long as the program, and each monitor as long as
        // this turn of the main loop.
        unsafe {
            (0..gdk_sys::gdk_display_get_n_monitors(display))
                .map(|index| gdk_sys::gdk_display_get_monitor(display, index))
                .filter(|monitor| !monitor.is_null())
                .enumerate()
                .map(|(index, monitor)| {
                    let mut area = GdkRectangle {
                        x: 0,
                        y: 0,
                        width: 0,
                        height: 0,
                    };
                    let mut work_area = area;
                    gdk_sys::gdk_monitor_get_geometry(monitor, &mut area);
                    gdk_sys::gdk_monitor_get_workarea(monitor, &mut work_area);
                    Display {
                        area: of_rectangle(&area),
                        work_area: of_rectangle(&work_area),
                        units: 1.0,
                        scale: gdk_sys::gdk_monitor_get_scale_factor(monitor).into(),
                        is_main: if self.is_wayland {
                            index == 0
                        } else {
                            gdk_sys::gdk_monitor_is_primary(monitor) != 0
                        },
                    }
                })
                .collect()
        }
    }

    fn pointer(&self) -> Option<Point> {
        if self.is_wayland {
            return None;
        }
        let (mut x, mut y) = (0, 0);
        // SAFETY: the display and its seat live as long as the program.
        unsafe {
            let seat = gdk_sys::gdk_display_get_default_seat(self.display());
            let pointer = gdk_sys::gdk_seat_get_pointer(seat);
            if pointer.is_null() {
                return None;
            }
            gdk_sys::gdk_device_get_position(pointer, null_mut(), &mut x, &mut y);
        }
        Some(Point {
            x: x.into(),
            y: y.into(),
        })
    }

    fn can_position(&self) -> bool {
        !self.is_wayland
    }

    fn can_pin(&self) -> bool {
        !self.is_wayland
    }

    fn dress(&self, dress: Dress) {
        // SAFETY: see `Native`; the window takes over the new title bar and lets go of
        // the old one.
        unsafe {
            let bar = match dress {
                Dress::Own => gtk_sys::gtk_fixed_new(),
                Dress::System => {
                    let bar = gtk_sys::gtk_header_bar_new();
                    gtk_sys::gtk_header_bar_set_show_close_button(bar.cast::<GtkHeaderBar>(), 1);
                    gtk_sys::gtk_widget_show(bar);
                    bar
                }
            };
            gtk_sys::gtk_window_set_titlebar(self.window, bar);
        }
    }

    fn set_title(&self, title: &str) {
        let Ok(title) = CString::new(title) else {
            return;
        };
        // SAFETY: see `Native`; the title outlives the call.
        unsafe { gtk_sys::gtk_window_set_title(self.window, title.as_ptr()) };
        self.title.set(Some(title));
    }

    fn set_look(&self, look: WindowLook) {
        let [_, red, green, blue] = look.background.to_be_bytes();
        let name = NAME.to_string_lossy();
        // The corners of the shadow are round and those of the picture are not.
        let style = format!(
            "#{name} {{ background-color: rgb({red}, {green}, {blue}); }}
             #{name} decoration {{ border-radius: 0; }}"
        );
        let part = |value: u8| f64::from(value) / 255.0;
        let color = GdkRGBA {
            red: part(red),
            green: part(green),
            blue: part(blue),
            alpha: 1.0,
        };
        // SAFETY: see `Native`; the text and the colour outlive the calls, and the
        // setting is a boolean.
        unsafe {
            gtk_sys::gtk_css_provider_load_from_data(
                self.style,
                style.as_ptr(),
                style.len() as isize,
                null_mut(),
            );
            gobject_sys::g_object_set(
                gtk_sys::gtk_settings_get_for_screen(self.screen()).cast(),
                c"gtk-application-prefer-dark-theme".as_ptr(),
                i32::from(look.dark),
                null_mut::<c_void>(),
            );
            ffi::set_view_background(self.view, &color);
        }
    }

    fn place(&self, frame: Frame) {
        // A window on Wayland does not know where it is.
        let corner = if self.is_wayland {
            (0.0, 0.0)
        } else {
            (frame.left, frame.top)
        };
        let frame = Frame::new(corner.0, corner.1, frame.width, frame.height);
        self.wanted.set(frame);
        self.ask_for(frame);
        if self.is_shown() {
            self.settle();
        }
    }

    fn raise(&self, maximized: bool) -> Result<(), Failure> {
        if maximized {
            self.was_maximized.set(true);
        }
        let has_activation = self
            .activation_came_at
            .take()
            .is_some_and(|at| at.elapsed() < ACTIVATION_LASTS);
        if self.is_shown() {
            let has_arrived = self
                .came_up_at
                .get()
                .is_none_or(|at| at.elapsed() > ARRIVING);
            let is_lost = self.seems_minimized.take()
                || (self.is_wayland && has_arrived && !has_activation && !self.has_keyboard());
            if is_lost && self.is_wayland {
                // Nobody brings a window to the front there without the leave of the
                // desktop, but a new one comes up in front.
                self.was_maximized.set(self.is_maximized());
                self.disappear();
                self.appear();
            }
        } else {
            self.minimizes_when_mapped.set(false);
            self.appear();
        }
        // SAFETY: see `Native`.
        unsafe {
            gtk_sys::gtk_window_deiconify(self.window);
            // A click on the tray comes over the bus, without the time of an event that
            // X11 wants to see first.
            let time =
                ffi::server_time(self.display(), self.surface()).unwrap_or(GDK_CURRENT_TIME as u32);
            gtk_sys::gtk_window_present_with_time(self.window, time);
        }
        Ok(())
    }

    fn conceal(&self) -> Result<(), Failure> {
        if self.is_shown() {
            self.was_maximized.set(self.is_maximized());
        }
        self.seems_minimized.set(false);
        self.disappear();
        Ok(())
    }

    fn minimize(&self) -> Result<(), Failure> {
        if self.is_wayland {
            self.minimized_at.set(Some(Instant::now()));
            self.seems_minimized.set(!self.has_keyboard());
        }
        // SAFETY: see `Native`.
        unsafe { gtk_sys::gtk_window_iconify(self.window) };
        Ok(())
    }

    fn surface(&self) -> Result<(), Failure> {
        self.minimizes_when_mapped.set(true);
        self.appear();
        Ok(())
    }

    fn maximize(&self) -> Result<(), Failure> {
        // SAFETY: see `Native`.
        unsafe { gtk_sys::gtk_window_maximize(self.window) };
        Ok(())
    }

    fn restore(&self, _frame: Frame) -> Result<(), Failure> {
        // SAFETY: see `Native`.
        unsafe { gtk_sys::gtk_window_unmaximize(self.window) };
        Ok(())
    }

    fn leave_full_screen(&self) -> Result<(), Failure> {
        // SAFETY: see `Native`.
        unsafe { gtk_sys::gtk_window_unfullscreen(self.window) };
        Ok(())
    }

    fn set_pinned(&self, pinned: bool) -> Result<(), Failure> {
        // SAFETY: see `Native`.
        unsafe { gtk_sys::gtk_window_set_keep_above(self.window, pinned.into()) };
        Ok(())
    }

    fn watch_screen(&self) {
        screen::watch();
    }

    fn end(&self) {
        // SAFETY: see `Native`.
        unsafe {
            let application = gtk_sys::gtk_window_get_application(self.window);
            if !application.is_null() {
                gio_sys::g_application_quit(application.cast());
                return;
            }
        }
        std::process::exit(0);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A window manager that takes five pixels for a border, and answers late.
    #[test]
    fn asking_again_ends_where_the_window_belongs() {
        for start in [145.0, 5.0, -3000.0, 140.0] {
            let (wanted, mut asked, mut actual) = (140.0, 140.0, start);
            for _ in CORRECTIONS {
                asked = asked_again(asked, wanted, actual);
                actual = asked + 5.0;
            }
            assert_eq!(actual, wanted, "from {start}");
        }
    }
}
