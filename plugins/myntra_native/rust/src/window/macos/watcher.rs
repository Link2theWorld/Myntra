//! Hears what macOS says about the window, the app and the screen.

use objc2::rc::Retained;
use objc2::runtime::{NSObject, NSObjectProtocol, Sel};
use objc2::{MainThreadMarker, MainThreadOnly, define_class, msg_send, sel};
use objc2_app_kit::{
    NSApplicationDidBecomeActiveNotification, NSApplicationDidChangeScreenParametersNotification,
    NSApplicationDidHideNotification, NSApplicationDidResignActiveNotification,
    NSApplicationDidUnhideNotification, NSWindow, NSWindowDelegate, NSWorkspace,
    NSWorkspaceScreensDidSleepNotification, NSWorkspaceScreensDidWakeNotification,
    NSWorkspaceSessionDidBecomeActiveNotification, NSWorkspaceSessionDidResignActiveNotification,
};
use objc2_foundation::{
    NSDistributedNotificationCenter, NSNotification, NSNotificationCenter, NSNotificationName,
    NSNotificationSuspensionBehavior, NSRect, ns_string,
};

use crate::window::rules::Dark;
use crate::window::with;

define_class!(
    // SAFETY: `NSObject` asks nothing of its subclasses, and this one is never dropped
    // by hand.
    #[unsafe(super(NSObject))]
    #[thread_kind = MainThreadOnly]
    #[name = "MyntraWindowWatcher"]
    pub struct Watcher;

    // SAFETY: nothing is overridden.
    unsafe impl NSObjectProtocol for Watcher {}

    // SAFETY: every method has the signature the protocol gives it.
    unsafe impl NSWindowDelegate for Watcher {
        #[unsafe(method(windowShouldClose:))]
        fn close_asked(&self, _window: &NSWindow) -> bool {
            with(|window| window.close_asked());
            false
        }

        #[unsafe(method(windowWillUseStandardFrame:defaultFrame:))]
        fn zoomed_frame(&self, window: &NSWindow, usual: NSRect) -> NSRect {
            window.screen().map_or(usual, |screen| screen.visibleFrame())
        }

        #[unsafe(method(windowDidMove:))]
        fn moved(&self, _notification: &NSNotification) {
            changed();
        }

        #[unsafe(method(windowDidResize:))]
        fn resized(&self, _notification: &NSNotification) {
            changed();
        }

        #[unsafe(method(windowDidBecomeKey:))]
        fn got_keyboard(&self, _notification: &NSNotification) {
            changed();
        }

        #[unsafe(method(windowDidResignKey:))]
        fn lost_keyboard(&self, _notification: &NSNotification) {
            changed();
        }

        #[unsafe(method(windowDidMiniaturize:))]
        fn minimized(&self, _notification: &NSNotification) {
            changed();
        }

        #[unsafe(method(windowDidDeminiaturize:))]
        fn came_back(&self, _notification: &NSNotification) {
            changed();
        }

        #[unsafe(method(windowDidChangeBackingProperties:))]
        fn scale_changed(&self, _notification: &NSNotification) {
            changed();
        }

        #[unsafe(method(windowDidEnterFullScreen:))]
        fn entered_full_screen(&self, _notification: &NSNotification) {
            changed();
        }

        #[unsafe(method(windowDidExitFullScreen:))]
        fn left_full_screen(&self, _notification: &NSNotification) {
            with(|window| {
                window.system.left_full_screen();
                window.look_again();
            });
        }
    }

    impl Watcher {
        #[unsafe(method(appChanged:))]
        fn app_changed(&self, _notification: &NSNotification) {
            changed();
        }

        #[unsafe(method(appActivated:))]
        fn app_activated(&self, _notification: &NSNotification) {
            with(|window| {
                window.system.activated();
                window.look_again();
            });
        }

        #[unsafe(method(appHidden:))]
        fn app_hidden(&self, _notification: &NSNotification) {
            with(|window| {
                window.system.app_hidden();
                window.look_again();
            });
        }

        #[unsafe(method(screensSlept:))]
        fn screens_slept(&self, _notification: &NSNotification) {
            darken(Dark::Asleep, true);
        }

        #[unsafe(method(screensWoke:))]
        fn screens_woke(&self, _notification: &NSNotification) {
            darken(Dark::Asleep, false);
        }

        #[unsafe(method(userLeft:))]
        fn user_left(&self, _notification: &NSNotification) {
            darken(Dark::OtherUser, true);
        }

        #[unsafe(method(userCameBack:))]
        fn user_came_back(&self, _notification: &NSNotification) {
            darken(Dark::OtherUser, false);
        }

        #[unsafe(method(screenLocked:))]
        fn screen_locked(&self, _notification: &NSNotification) {
            darken(Dark::Locked, true);
        }

        #[unsafe(method(screenUnlocked:))]
        fn screen_unlocked(&self, _notification: &NSNotification) {
            darken(Dark::Locked, false);
        }
    }
);

fn changed() {
    with(|window| window.look_again());
}

fn darken(cause: Dark, is_so: bool) {
    with(|window| window.darken(cause, is_so));
}

impl Watcher {
    pub fn new(main_thread: MainThreadMarker) -> Retained<Self> {
        let this = Self::alloc(main_thread).set_ivars(());
        // SAFETY: `init` of `NSObject`.
        unsafe { msg_send![super(this), init] }
    }

    pub fn follow_the_app(&self) {
        let center = NSNotificationCenter::defaultCenter();
        // SAFETY: constants of the system.
        let (activated, hidden, others) = unsafe {
            (
                NSApplicationDidBecomeActiveNotification,
                NSApplicationDidHideNotification,
                [
                    NSApplicationDidResignActiveNotification,
                    NSApplicationDidUnhideNotification,
                    NSApplicationDidChangeScreenParametersNotification,
                ],
            )
        };
        self.hear(&center, activated, sel!(appActivated:));
        self.hear(&center, hidden, sel!(appHidden:));
        for other in others {
            self.hear(&center, other, sel!(appChanged:));
        }
    }

    pub fn follow_the_screen(&self) {
        let center = NSWorkspace::sharedWorkspace().notificationCenter();
        // SAFETY: constants of the system.
        let pairs = unsafe {
            [
                (NSWorkspaceScreensDidSleepNotification, sel!(screensSlept:)),
                (NSWorkspaceScreensDidWakeNotification, sel!(screensWoke:)),
                (
                    NSWorkspaceSessionDidResignActiveNotification,
                    sel!(userLeft:),
                ),
                (
                    NSWorkspaceSessionDidBecomeActiveNotification,
                    sel!(userCameBack:),
                ),
            ]
        };
        for (name, selector) in pairs {
            self.hear(&center, name, selector);
        }
        let everywhere = NSDistributedNotificationCenter::defaultCenter();
        for (name, selector) in [
            (ns_string!("com.apple.screenIsLocked"), sel!(screenLocked:)),
            (
                ns_string!("com.apple.screenIsUnlocked"),
                sel!(screenUnlocked:),
            ),
        ] {
            // SAFETY: the selector is one of this class, and takes a notification. An
            // app in the background only hears it at once when it asks for that.
            unsafe {
                everywhere.addObserver_selector_name_object_suspensionBehavior(
                    self,
                    selector,
                    Some(name),
                    None,
                    NSNotificationSuspensionBehavior::DeliverImmediately,
                );
            }
        }
    }

    fn hear(&self, center: &NSNotificationCenter, name: &NSNotificationName, selector: Sel) {
        // SAFETY: the selector is one of this class, and takes a notification.
        unsafe { center.addObserver_selector_name_object(self, selector, Some(name), None) };
    }
}
