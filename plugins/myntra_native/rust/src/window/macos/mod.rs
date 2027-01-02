mod dock;
mod title;
mod watcher;

use std::cell::Cell;
use std::ffi::c_void;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use objc2::rc::Retained;
use objc2::runtime::{AnyObject, ProtocolObject};
use objc2::{MainThreadMarker, msg_send, sel};
use objc2_app_kit::{
    NSAppearance, NSAppearanceCustomization, NSAppearanceNameAqua, NSAppearanceNameDarkAqua,
    NSApplication, NSApplicationActivationPolicy, NSColor, NSEvent, NSScreen, NSView, NSWindow,
    NSWindowCollectionBehavior, NSWindowStyleMask, NSWindowTabbingMode, NSWindowTitleVisibility,
};
use objc2_foundation::{NSObjectProtocol, NSPoint, NSRect, NSSize, NSString};

use crate::api::window::{QuitReason, WindowLook};
use crate::base::main_thread::When;
use crate::base::{Failure, FailureKind};

use super::controller::RAISING;
use super::rules::{Display, Frame, Point, SMALLEST};
use super::system::{Dress, Glance, System};
use dock::DockIcon;
use watcher::Watcher;

/// macOS keeps to itself between "later" and the answer, in a mode where only what
/// runs promptly gets a turn.
static WAITS_FOR_THE_ANSWER: AtomicBool = AtomicBool::new(false);

pub fn when() -> When {
    if WAITS_FOR_THE_ANSWER.load(Ordering::SeqCst) {
        When::Promptly
    } else {
        When::Settled
    }
}

pub fn waits_for_the_answer(waits: bool) {
    WAITS_FOR_THE_ANSWER.store(waits, Ordering::SeqCst);
}

pub fn answered(reason: QuitReason, leave: bool) {
    let is_from_macos = matches!(reason, QuitReason::User | QuitReason::Session);
    if !is_from_macos || !WAITS_FOR_THE_ANSWER.load(Ordering::SeqCst) {
        return;
    }
    super::tell(move |window| {
        waits_for_the_answer(false);
        let app = NSApplication::sharedApplication(window.system.main_thread);
        app.replyToApplicationShouldTerminate(leave);
    });
}

/// By the four letters of `kAEQuitReason`. Everything else is somebody at the keyboard.
pub fn reason(quit: i32) -> QuitReason {
    match &quit.to_be_bytes() {
        b"logo" | b"rlgo" | b"rrst" | b"rest" | b"rsdn" | b"shut" => QuitReason::Session,
        _ => QuitReason::User,
    }
}

pub struct Native {
    main_thread: MainThreadMarker,
    window: Retained<NSWindow>,
    view: Retained<NSView>,
    watcher: Retained<Watcher>,
    presses: title::Presses,
    dock: Cell<DockIcon>,
    /// Counts the times the window was asked to the front or away again, so that a
    /// late activation does not bring back what was hidden since.
    turn: Cell<u32>,
    is_coming: Cell<bool>,
    /// The app was told to hide, which macOS does a little later. A window shown until
    /// then would go with it.
    app_hides: Cell<bool>,
    wants_keyboard: Cell<bool>,
    was_maximized: Cell<bool>,
    hides_after_full_screen: Cell<bool>,
}

impl Native {
    pub fn attach(window: *mut c_void, view: *mut c_void) -> Result<Self, Failure> {
        let invalid = || Failure::new(FailureKind::Invalid, "window.attach");
        let main_thread = MainThreadMarker::new().ok_or_else(invalid)?;
        // SAFETY: the runner passes its window and the view in it, or null.
        let (window, view) = unsafe {
            (
                Retained::retain(window.cast::<NSWindow>()).ok_or_else(invalid)?,
                Retained::retain(view.cast::<NSView>()).ok_or_else(invalid)?,
            )
        };
        window.setRestorable(false);
        window.setTabbingMode(NSWindowTabbingMode::Disallowed);
        // SAFETY: this only means that closing it does not free what is still held here.
        unsafe { window.setReleasedWhenClosed(false) };
        window.setContentMinSize(NSSize::new(SMALLEST.width, SMALLEST.height));
        let watcher = Watcher::new(main_thread);
        window.setDelegate(Some(ProtocolObject::from_ref(&*watcher)));
        watcher.follow_the_app();
        Ok(Self {
            main_thread,
            window,
            view,
            watcher,
            presses: title::Presses::new(),
            dock: Cell::default(),
            turn: Cell::new(0),
            is_coming: Cell::new(false),
            app_hides: Cell::new(false),
            wants_keyboard: Cell::new(false),
            was_maximized: Cell::new(false),
            hides_after_full_screen: Cell::new(false),
        })
    }

    fn app(&self) -> Retained<NSApplication> {
        NSApplication::sharedApplication(self.main_thread)
    }

    fn is_full_screen(&self) -> bool {
        self.window
            .styleMask()
            .contains(NSWindowStyleMask::FullScreen)
    }

    /// macOS counts from the bottom of the main display, which is the first one.
    fn floor(&self) -> f64 {
        NSScreen::screens(self.main_thread)
            .firstObject()
            .map_or(0.0, |main| main.frame().size.height)
    }

    fn native_frame(&self, frame: Frame) -> NSRect {
        NSRect::new(
            NSPoint::new(frame.left, self.floor() - frame.top - frame.height),
            NSSize::new(frame.width, frame.height),
        )
    }

    fn frame(&self) -> Frame {
        flipped(self.window.frame(), self.floor())
    }

    /// What macOS calls zoomed, and what "Fill" and a hidden window that was left
    /// maximized come to.
    fn is_maximized(&self, frame: &Frame) -> bool {
        self.window.isZoomed()
            || self
                .displays()
                .iter()
                .any(|display| display.work_area.is_near(frame))
    }

    fn next_turn(&self, is_coming: bool) -> u32 {
        let turn = self.turn.get().wrapping_add(1);
        self.turn.set(turn);
        self.is_coming.set(is_coming);
        turn
    }

    fn come(&self, turn: u32) {
        let app = self.app();
        if app.isHidden() {
            app.unhideWithoutActivation();
        }
        if self.window.isMiniaturized() {
            self.window.deminiaturize(None);
        }
        if app.isActive() {
            self.arrive(turn);
            return;
        }
        self.wants_keyboard.set(true);
        // What replaces it is not there before macOS 14, and asks the other app first.
        #[allow(deprecated)]
        app.activateIgnoringOtherApps(true);
        if self.window.isVisible() || self.window.isOnActiveSpace() {
            self.arrive(turn);
        } else {
            // A window shown before the app is active pulls the user over to the
            // space it was last in.
            self.arrive_later(turn);
        }
    }

    fn arrive_later(&self, turn: u32) {
        super::later(RAISING, move || {
            super::with(|window| {
                window.system.arrive(turn);
                window.look_again();
            });
        });
    }

    /// The app is active, or macOS had its time to make it so.
    fn arrive(&self, turn: u32) {
        if !self.is_coming.get() || self.turn.get() != turn {
            return;
        }
        self.is_coming.set(false);
        self.app_hides.set(false);
        let app = self.app();
        if app.isHidden() {
            app.unhideWithoutActivation();
        }
        let behavior = self.window.collectionBehavior();
        if !self.is_full_screen() {
            let here = behavior | NSWindowCollectionBehavior::MoveToActiveSpace;
            self.window.setCollectionBehavior(here);
        }
        self.window.makeKeyAndOrderFront(None);
        if !app.isActive() {
            self.window.orderFrontRegardless();
        }
        self.window.setCollectionBehavior(behavior);
    }

    /// The app has become the active one.
    fn activated(&self) {
        let was_asked_for = self.wants_keyboard.take();
        if self.is_coming.get() {
            self.arrive(self.turn.get());
        } else if was_asked_for && !self.window.isVisible() && !self.window.isMiniaturized() {
            // The window was hidden again in the meantime.
            self.hide_app();
        }
    }

    fn app_hidden(&self) {
        self.app_hides.set(false);
        if self.is_coming.get() {
            self.come(self.turn.get());
        }
    }

    /// The app that had the keyboard before gets it back.
    fn hide_app(&self) {
        let app = self.app();
        if app.isActive() && !app.isHidden() {
            self.app_hides.set(true);
            app.hide(None);
        }
    }

    fn left_full_screen(&self) {
        if self.hides_after_full_screen.take() {
            self.vanish();
        }
    }

    fn vanish(&self) {
        self.window.orderOut(None);
        self.hide_app();
        let mut dock = self.dock.get();
        let wait = dock.hide(Instant::now());
        self.dock.set(dock);
        drop_dock_icon_after(wait);
    }

    fn drop_dock_icon(&self) {
        let mut dock = self.dock.get();
        if dock.take_away(Instant::now()) {
            self.app()
                .setActivationPolicy(NSApplicationActivationPolicy::Accessory);
        }
        self.dock.set(dock);
    }
}

fn drop_dock_icon_after(wait: Duration) {
    if wait.is_zero() {
        super::tell(|window| window.system.drop_dock_icon());
    } else {
        super::later(wait, || {
            super::with(|window| window.system.drop_dock_icon());
        });
    }
}

fn flipped(rect: NSRect, floor: f64) -> Frame {
    Frame::new(
        rect.origin.x,
        floor - rect.origin.y - rect.size.height,
        rect.size.width,
        rect.size.height,
    )
}

fn color(argb: u32) -> Retained<NSColor> {
    let part = |shift: u32| f64::from((argb >> shift) & 0xff) / 255.0;
    NSColor::colorWithSRGBRed_green_blue_alpha(part(16), part(8), part(0), 1.0)
}

impl System for Native {
    const SAVES_SCALE: bool = false;
    const TITLE: f64 = 28.0;
    const FORGETS_WHEN_HIDDEN: bool = false;

    fn glance(&self) -> Glance {
        let app = self.app();
        let frame = self.frame();
        let minimized = self.window.isMiniaturized();
        let full_screen = self.is_full_screen();
        let visible = (self.window.isVisible() || minimized) && !app.isHidden();
        // What is free on the display changes with the Dock while the window is away.
        let maximized = if visible {
            !full_screen && self.is_maximized(&frame)
        } else {
            self.was_maximized.get()
        };
        Glance {
            visible,
            focused: self.window.isKeyWindow() && app.isActive(),
            minimized,
            maximized,
            full_screen,
            pinned: false,
            frame,
            units: 1.0,
            scale: self.window.backingScaleFactor(),
        }
    }

    fn displays(&self) -> Vec<Display> {
        let floor = self.floor();
        NSScreen::screens(self.main_thread)
            .iter()
            .enumerate()
            .map(|(index, screen)| Display {
                area: flipped(screen.frame(), floor),
                work_area: flipped(screen.visibleFrame(), floor),
                units: 1.0,
                scale: screen.backingScaleFactor(),
                is_main: index == 0,
            })
            .collect()
    }

    fn pointer(&self) -> Option<Point> {
        let at = NSEvent::mouseLocation();
        Some(Point {
            x: at.x,
            y: self.floor() - at.y,
        })
    }

    fn can_position(&self) -> bool {
        true
    }

    fn can_pin(&self) -> bool {
        false
    }

    fn dress(&self, dress: Dress) {
        let is_own = dress == Dress::Own;
        let mut style = self.window.styleMask();
        style.set(NSWindowStyleMask::FullSizeContentView, is_own);
        self.window.setStyleMask(style);
        self.window.setTitlebarAppearsTransparent(is_own);
        self.window.setTitleVisibility(if is_own {
            NSWindowTitleVisibility::Hidden
        } else {
            NSWindowTitleVisibility::Visible
        });
        self.presses.set_own(is_own);
    }

    fn set_title(&self, title: &str) {
        self.window.setTitle(&NSString::from_str(title));
    }

    fn set_look(&self, look: WindowLook) {
        // SAFETY: constants of the system.
        let name = unsafe {
            if look.dark {
                NSAppearanceNameDarkAqua
            } else {
                NSAppearanceNameAqua
            }
        };
        self.window
            .setAppearance(NSAppearance::appearanceNamed(name).as_deref());
        let color = color(look.background);
        self.window.setOpaque(true);
        self.window.setBackgroundColor(Some(&color));
        // The controller of a view comes right after it, and Flutter's paints behind
        // the picture in a colour of its own, black at first.
        let setter = sel!(setBackgroundColor:);
        // SAFETY: the view and its controller live as long as the window.
        if let Some(controller) = unsafe { self.view.nextResponder() }
            && controller.respondsToSelector(setter)
        {
            // SAFETY: it takes a colour, by its name and by what it just said.
            let _: () = unsafe { msg_send![&*controller, setBackgroundColor: &*color] };
        }
    }

    fn place(&self, frame: Frame) {
        self.window
            .setFrame_display(self.native_frame(frame), false);
    }

    fn raise(&self, maximized: bool) -> Result<(), Failure> {
        self.hides_after_full_screen.set(false);
        if maximized || self.was_maximized.take() {
            let frame = self.frame();
            let middle = Point {
                x: frame.left + frame.width / 2.0,
                y: frame.top + frame.height / 2.0,
            };
            let displays = self.displays();
            let on = displays
                .iter()
                .find(|display| display.area.contains(middle));
            if let Some(display) = on.or(displays.first()) {
                self.place(display.work_area);
            }
        }
        let app = self.app();
        let mut dock = self.dock.get();
        dock.show(Instant::now());
        self.dock.set(dock);
        if app.activationPolicy() != NSApplicationActivationPolicy::Regular {
            app.setActivationPolicy(NSApplicationActivationPolicy::Regular);
        }
        let turn = self.next_turn(true);
        if self.app_hides.get() {
            // It comes once the app is hidden, or when that does not happen.
            self.arrive_later(turn);
        } else {
            self.come(turn);
        }
        Ok(())
    }

    fn conceal(&self) -> Result<(), Failure> {
        self.next_turn(false);
        if self.window.isVisible() {
            let is_maximized = !self.is_full_screen() && self.is_maximized(&self.frame());
            self.was_maximized.set(is_maximized);
        }
        if self.is_full_screen() {
            // Hidden right away it would leave an empty black space behind.
            self.hides_after_full_screen.set(true);
            self.window.toggleFullScreen(None);
        } else {
            self.vanish();
        }
        Ok(())
    }

    fn minimize(&self) -> Result<(), Failure> {
        self.next_turn(false);
        self.window.miniaturize(None);
        Ok(())
    }

    fn surface(&self) -> Result<(), Failure> {
        self.minimize()
    }

    fn maximize(&self) -> Result<(), Failure> {
        if !self.window.isZoomed() {
            self.window.zoom(None);
        }
        Ok(())
    }

    fn restore(&self, frame: Frame) -> Result<(), Failure> {
        self.window
            .setFrame_display_animate(self.native_frame(frame), true, true);
        Ok(())
    }

    fn leave_full_screen(&self) -> Result<(), Failure> {
        self.window.toggleFullScreen(None);
        Ok(())
    }

    fn set_pinned(&self, _pinned: bool) -> Result<(), Failure> {
        Err(Failure::unsupported("window.pin"))
    }

    fn watch_screen(&self) {
        self.watcher.follow_the_screen();
    }

    fn end(&self) {
        self.app().terminate(None::<&AnyObject>);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_end_of_the_session_is_not_the_user() {
        let code = |letters: &[u8; 4]| i32::from_be_bytes(*letters);
        for letters in [b"logo", b"rlgo", b"rrst", b"rest", b"rsdn", b"shut"] {
            assert_eq!(reason(code(letters)), QuitReason::Session);
        }
        assert_eq!(reason(0), QuitReason::User);
        assert_eq!(reason(code(b"quia")), QuitReason::User);
    }

    #[test]
    fn a_frame_counts_from_the_top_and_back_again() {
        let rect = NSRect::new(NSPoint::new(-200.0, 950.0), NSSize::new(500.0, 400.0));
        let frame = flipped(rect, 900.0);
        assert_eq!(frame, Frame::new(-200.0, -450.0, 500.0, 400.0));
        assert_eq!(900.0 - frame.top - frame.height, rect.origin.y);
    }
}
