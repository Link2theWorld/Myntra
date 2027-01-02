//! What the window does when it is asked, the same on every system. Nothing here
//! holds a borrow while the system is called, because that calls back at once.

use std::cell::Cell;
use std::time::{Duration, Instant};

use crate::api::window::{
    DisplayInfo, Placement, WindowLook, WindowOpening, WindowSetup, WindowState,
};
use crate::base::{Failure, FailureKind};

use super::rules::{DEFAULT_SIZE, Dark, Darkness, FAILURE_SIZE, Frame, Wish, place};
use super::system::{Around, Dress, Glance, News, System};

/// A move or a resize is over when nothing came for this long.
pub const REST: Duration = Duration::from_millis(200);

/// A window asked to the front counts as being there until the system had this long
/// to put it there.
pub const RAISING: Duration = Duration::from_millis(500);

/// The frame the user left, which the system may change behind a hidden window.
#[derive(Clone, Copy, Debug, PartialEq)]
struct Kept {
    frame: Frame,
    units: f64,
}

pub struct Controller<S, A> {
    pub system: S,
    around: A,
    is_open: Cell<bool>,
    is_failure_page: Cell<bool>,
    kept: Cell<Option<Kept>>,
    told_placement: Cell<Option<Placement>>,
    /// It was left maximized, and has not been shown yet.
    opens_maximized: Cell<bool>,
    /// Somebody wanted to see it before there was anything to see.
    was_called: Cell<bool>,
    raised_at: Cell<Option<Instant>>,
    darkness: Cell<Darkness>,
    told: Cell<Option<WindowState>>,
    revision: Cell<u32>,
    moved_at: Cell<Option<Instant>>,
}

impl<S: System, A: Around> Controller<S, A> {
    pub fn new(system: S, around: A) -> Self {
        Self {
            system,
            around,
            is_open: Cell::new(false),
            is_failure_page: Cell::new(false),
            kept: Cell::new(None),
            told_placement: Cell::new(None),
            opens_maximized: Cell::new(false),
            was_called: Cell::new(false),
            raised_at: Cell::new(None),
            darkness: Cell::new(Darkness::default()),
            told: Cell::new(None),
            revision: Cell::new(0),
            moved_at: Cell::new(None),
        }
    }

    /// Before anybody can see it, so that it never shows with the wrong title bar.
    pub fn dress(&self) {
        self.system.dress(Dress::Own);
    }

    pub fn open(&self, setup: &WindowSetup) -> Result<WindowOpening, Failure> {
        let was_open = self.is_open.replace(true);
        self.is_failure_page.set(setup.failure_page);
        self.system.set_title(&setup.title);
        self.system.set_look(setup.look);
        self.system.dress(if setup.failure_page {
            Dress::System
        } else {
            Dress::Own
        });
        let now = self.glance();
        if !was_open || (setup.failure_page && !now.visible) {
            self.settle_in(setup, &now);
        }
        if !was_open {
            self.system.watch_screen();
            self.around.tell(News::Ready);
        }
        if setup.failure_page && !now.visible {
            self.show()?;
        } else if self.was_called.take() {
            self.bring_to_front();
        }
        self.tell_state();
        let state = self.told.get().ok_or_else(not_open)?;
        Ok(WindowOpening {
            state,
            can_position: self.system.can_position(),
            can_pin: self.system.can_pin(),
        })
    }

    fn settle_in(&self, setup: &WindowSetup, now: &Glance) {
        let saved = setup.placement.filter(|_| !setup.failure_page);
        let wish = saved
            .and_then(|placement| Wish::saved(&placement, now.units, S::SAVES_SCALE))
            .unwrap_or(Wish::first(if setup.failure_page {
                FAILURE_SIZE
            } else {
                DEFAULT_SIZE
            }));
        self.opens_maximized
            .set(saved.is_some_and(|placement| placement.maximized));
        self.put(&wish);
    }

    fn put(&self, wish: &Wish) {
        let pointer = self.system.pointer();
        let displays = self.system.displays();
        if let Some(frame) = place(wish, &displays, pointer, S::TITLE) {
            self.system.place(frame);
            let now = self.system.glance();
            self.kept.set(Some(Kept {
                frame,
                units: now.units,
            }));
        }
    }

    #[cfg(not(target_os = "linux"))]
    pub fn is_failure_page(&self) -> bool {
        self.is_failure_page.get()
    }

    fn glance(&self) -> Glance {
        let now = self.system.glance();
        Glance {
            maximized: now.maximized || self.opens_maximized.get(),
            ..now
        }
    }

    fn opened(&self) -> Result<Glance, Failure> {
        if self.is_open.get() {
            Ok(self.glance())
        } else {
            Err(not_open())
        }
    }

    pub fn show(&self) -> Result<(), Failure> {
        let now = self.opened()?;
        if !now.visible && !self.is_raising() {
            self.put_back(&now);
        }
        self.raised_at.set(Some(self.around.now()));
        let raised = self.system.raise(self.opens_maximized.take());
        // Once more from here on: a slow system would have used up the time by itself,
        // and the next toggle would show the window again in place of hiding it.
        self.raised_at
            .set(raised.is_ok().then(|| self.around.now()));
        self.look_again();
        raised
    }

    /// The size and place the user left, when something else came of them since.
    fn put_back(&self, now: &Glance) {
        if let Some(kept) = self.kept.get()
            && !now.maximized
            && (S::FORGETS_WHEN_HIDDEN || !now.frame.is_near(&kept.frame))
        {
            self.put(&Wish::of(&kept.frame, kept.units));
        }
    }

    /// As [`Controller::show`], for who cannot be told that it did not work.
    pub fn bring_to_front(&self) {
        if !self.is_open.get() {
            self.was_called.set(true);
        } else if let Err(failure) = self.show() {
            log::warn!("the window does not come to the front: {failure}");
        }
    }

    pub fn hide(&self) -> Result<(), Failure> {
        let now = self.opened()?;
        // One that starts hidden stays that way, and has time to wait for a tray.
        if now.visible && self.around.hides_by_minimizing() {
            return self.minimize();
        }
        if now.visible {
            self.keep(&now);
            self.tell_placement(true);
        }
        self.raised_at.set(None);
        let hidden = self.system.conceal();
        self.look_again();
        hidden
    }

    pub fn toggle(&self) -> Result<(), Failure> {
        let now = self.opened()?;
        let is_in_front = now.visible && !now.minimized && now.focused;
        if is_in_front || self.is_raising() {
            self.hide()
        } else {
            self.show()
        }
    }

    pub fn minimize(&self) -> Result<(), Failure> {
        let now = self.opened()?;
        self.keep(&now);
        self.raised_at.set(None);
        let done = if now.visible {
            self.system.minimize()
        } else {
            self.system.surface()
        };
        self.look_again();
        done
    }

    /// Nothing is left to bring a hidden window back with.
    pub fn surface(&self) {
        let is_lost = self.opened().is_ok_and(|now| !now.visible);
        if !is_lost || self.is_raising() {
            return;
        }
        if let Err(failure) = self.system.surface() {
            log::warn!("the hidden window cannot be minimized: {failure}");
        }
        self.look_again();
    }

    pub fn toggle_maximized(&self) -> Result<(), Failure> {
        let now = self.opened()?;
        if !now.visible {
            self.opens_maximized.set(!now.maximized);
            self.tell_state();
            return Ok(());
        }
        self.keep(&now);
        let done = match self.kept.get() {
            Some(kept) if now.maximized => self.system.restore(kept.frame),
            _ => self.system.maximize(),
        };
        self.look_again();
        done
    }

    pub fn leave_full_screen(&self) -> Result<(), Failure> {
        if self.opened()?.full_screen {
            self.system.leave_full_screen()?;
            self.look_again();
        }
        Ok(())
    }

    pub fn set_pinned(&self, pinned: bool) -> Result<bool, Failure> {
        let now = self.opened()?;
        if now.pinned != pinned && self.system.can_pin() {
            self.system.set_pinned(pinned)?;
            self.look_again();
        }
        Ok(self.glance().pinned)
    }

    pub fn is_pinned(&self) -> bool {
        self.glance().pinned
    }

    pub fn set_look(&self, look: WindowLook) {
        self.system.set_look(look);
    }

    pub fn placement_now(&self) -> Result<Option<Placement>, Failure> {
        let now = self.opened()?;
        self.keep(&now);
        Ok(self.placement())
    }

    pub fn displays(&self) -> Vec<DisplayInfo> {
        let units = self.system.glance().units;
        self.system
            .displays()
            .iter()
            .map(|display| DisplayInfo {
                area: display.area.to_area(units),
                work_area: display.work_area.to_area(units),
                scale: display.scale,
                primary: display.is_main,
            })
            .collect()
    }

    /// The close button, the taskbar or the keyboard. The window stays as it is.
    pub fn close_asked(&self) {
        if self.is_failure_page.get() || !self.is_open.get() {
            self.end();
        } else {
            self.around.tell(News::CloseAsked);
        }
    }

    pub fn end(&self) {
        self.system.end();
    }

    /// Before the interface is asked to leave.
    pub fn before_quitting(&self) {
        if let Ok(now) = self.opened() {
            self.keep(&now);
            self.tell_placement(true);
        }
    }

    pub fn darken(&self, cause: Dark, is_so: bool) {
        self.darkness.set(self.darkness.get().with(cause, is_so));
        self.tell_state();
    }

    /// For every change the system reports. A window on the move is only told once it
    /// rests, everything else at once.
    pub fn look_again(&self) {
        let Ok(now) = self.opened() else {
            return;
        };
        if now.focused {
            self.raised_at.set(None);
        }
        let state = self.state(&now);
        let Some(told) = self.told.get() else {
            return;
        };
        if state.minimized && !told.minimized {
            self.tell_placement(true);
        }
        let is_other = WindowState {
            bounds: told.bounds,
            revision: told.revision,
            ..state
        } != told;
        if is_other {
            self.tell(state);
        }
        if state.bounds != told.bounds || state.maximized != told.maximized {
            self.is_moving();
        }
    }

    fn is_moving(&self) {
        if self.system.is_held() {
            return;
        }
        if self.moved_at.replace(Some(self.around.now())).is_none() {
            self.around.rest();
        }
    }

    /// The system knows by itself that the user has let go.
    #[cfg(any(windows, test))]
    pub fn let_go(&self) {
        self.moved_at.set(None);
        self.settle();
    }

    /// Returns how much longer to wait when it has moved since.
    pub fn rested(&self) -> Option<Duration> {
        let moved_at = self.moved_at.get()?;
        let left = REST.saturating_sub(self.around.now().duration_since(moved_at));
        if left.is_zero() {
            self.moved_at.set(None);
            self.settle();
            None
        } else {
            Some(left)
        }
    }

    fn settle(&self) {
        if let Ok(now) = self.opened() {
            self.keep(&now);
            self.tell_state();
            if now.visible && !now.minimized && !now.full_screen {
                self.tell_placement(false);
            }
        }
    }

    fn keep(&self, now: &Glance) {
        if now.is_plain() {
            self.kept.set(Some(Kept {
                frame: now.frame,
                units: now.units,
            }));
        }
    }

    fn is_raising(&self) -> bool {
        self.raised_at
            .get()
            .is_some_and(|at| self.around.now().duration_since(at) < RAISING)
    }

    fn placement(&self) -> Option<Placement> {
        let kept = self.kept.get()?;
        let area = kept.frame.to_area(kept.units);
        let can_position = self.system.can_position();
        Some(Placement {
            left: can_position.then_some(area.left),
            top: can_position.then_some(area.top),
            width: area.width,
            height: area.height,
            scale: (S::SAVES_SCALE).then_some(kept.units),
            maximized: self.glance().maximized,
        })
    }

    fn tell_placement(&self, even_the_same: bool) {
        let placement = self.placement();
        let is_new = self.told_placement.replace(placement) != placement;
        if let Some(placement) = placement
            && (is_new || even_the_same)
        {
            self.around.tell(News::Placement(placement));
        }
    }

    fn tell_state(&self) {
        if let Ok(now) = self.opened() {
            let state = self.state(&now);
            let told = self.told.get();
            if told.is_none_or(|told| {
                told != WindowState {
                    revision: told.revision,
                    ..state
                }
            }) {
                self.tell(state);
            }
        }
    }

    fn tell(&self, state: WindowState) {
        let revision = self.revision.get().wrapping_add(1);
        self.revision.set(revision);
        let state = WindowState { revision, ..state };
        self.told.set(Some(state));
        self.around.tell(News::State(state));
    }

    fn state(&self, now: &Glance) -> WindowState {
        WindowState {
            revision: 0,
            visible: now.visible,
            focused: now.focused,
            minimized: now.minimized,
            maximized: now.maximized,
            full_screen: now.full_screen,
            pinned: now.pinned,
            screen_dark: self.darkness.get().is_dark(),
            bounds: now.frame.to_area(now.units),
            scale: now.scale,
        }
    }
}

fn not_open() -> Failure {
    Failure::new(FailureKind::NotReady, "window.not-open")
}

#[cfg(test)]
mod tests;
