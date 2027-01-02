//! The strip at the top that the interface draws and macOS moves the window by.

use std::cell::{Cell, OnceCell};
use std::ptr::{NonNull, null_mut};

use block2::RcBlock;
use objc2::rc::Retained;
use objc2::runtime::AnyObject;
use objc2_app_kit::{NSEvent, NSEventMask, NSEventType, NSWindowButton};
use objc2_foundation::{NSPointInRect, NSUserDefaults, ns_string};

use crate::window::rules::{Point, Spot};

use super::Native;

/// What a double click on a title bar does, by the settings of the Mac.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Double {
    Zoom,
    Minimize,
    Nothing,
}

impl Double {
    /// `old` is the setting from before there was a choice.
    fn read(action: Option<&str>, old: bool) -> Self {
        match action {
            Some("Minimize") => Self::Minimize,
            Some("None") => Self::Nothing,
            None if old => Self::Minimize,
            _ => Self::Zoom,
        }
    }

    fn now() -> Self {
        let defaults = NSUserDefaults::standardUserDefaults();
        let action = defaults.stringForKey(ns_string!("AppleActionOnDoubleClick"));
        let old = defaults.boolForKey(ns_string!("AppleMiniaturizeOnDoubleClick"));
        Self::read(action.map(|action| action.to_string()).as_deref(), old)
    }
}

pub struct Presses {
    monitor: OnceCell<Option<Retained<AnyObject>>>,
    /// The interface draws the title bar.
    is_own: Cell<bool>,
    /// The press went to macOS, so what follows it does too.
    takes_release: Cell<bool>,
    holds_still: Cell<bool>,
}

impl Presses {
    pub fn new() -> Self {
        Self {
            monitor: OnceCell::new(),
            is_own: Cell::new(false),
            takes_release: Cell::new(false),
            holds_still: Cell::new(false),
        }
    }

    pub fn set_own(&self, is_own: bool) {
        self.is_own.set(is_own);
        self.monitor.get_or_init(listen);
    }
}

fn listen() -> Option<Retained<AnyObject>> {
    let hear = RcBlock::new(|event: NonNull<NSEvent>| -> *mut NSEvent {
        // SAFETY: macOS passes an event that lives as long as the call.
        let press = unsafe { event.as_ref() };
        let is_taken = crate::window::with(|window| window.system.press(press));
        if is_taken == Some(true) {
            null_mut()
        } else {
            event.as_ptr()
        }
    });
    let mask = NSEventMask::LeftMouseDown | NSEventMask::LeftMouseUp;
    // SAFETY: the block returns the event it got, or null to keep it.
    unsafe { NSEvent::addLocalMonitorForEventsMatchingMask_handler(mask, &hear) }
}

impl Native {
    fn press(&self, event: &NSEvent) -> bool {
        let presses = &self.presses;
        if event.r#type() == NSEventType::LeftMouseUp {
            if presses.holds_still.take() {
                self.window.setMovable(true);
            }
            return presses.takes_release.take();
        }
        presses.takes_release.set(false);
        let is_here = event
            .window(self.main_thread)
            .is_some_and(|window| *window == *self.window);
        if !is_here || !presses.is_own.get() || self.is_full_screen() || self.is_on_a_light(event) {
            return false;
        }
        let place = event.locationInWindow();
        let at = Point {
            x: place.x,
            y: self.window.frame().size.height - place.y,
        };
        if crate::window::spot(at) != Spot::Bar {
            // macOS would also move the window by what is under its own title bar.
            presses.holds_still.set(true);
            self.window.setMovable(false);
            return false;
        }
        presses.takes_release.set(true);
        if event.clickCount() % 2 == 0 {
            match Double::now() {
                Double::Zoom => toggle_maximized(),
                Double::Minimize => self.window.performMiniaturize(None),
                Double::Nothing => {}
            }
            return true;
        }
        if !self.window.isKeyWindow() {
            self.window.makeKeyAndOrderFront(None);
        }
        self.window.performWindowDragWithEvent(event);
        true
    }

    /// Red, yellow or green.
    fn is_on_a_light(&self, event: &NSEvent) -> bool {
        [
            NSWindowButton::CloseButton,
            NSWindowButton::MiniaturizeButton,
            NSWindowButton::ZoomButton,
        ]
        .into_iter()
        .filter_map(|button| self.window.standardWindowButton(button))
        .any(|button| {
            let place = button.convertRect_toView(button.bounds(), None);
            !button.isHidden() && NSPointInRect(event.locationInWindow(), place)
        })
    }
}

fn toggle_maximized() {
    crate::window::tell(|window| {
        let _ = window.toggle_maximized();
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_double_click_does_what_the_settings_say() {
        assert_eq!(Double::read(Some("Maximize"), true), Double::Zoom);
        assert_eq!(Double::read(Some("Fill"), false), Double::Zoom);
        assert_eq!(Double::read(Some("Minimize"), false), Double::Minimize);
        assert_eq!(Double::read(Some("None"), true), Double::Nothing);
        assert_eq!(Double::read(None, true), Double::Minimize);
        assert_eq!(Double::read(None, false), Double::Zoom);
    }
}
