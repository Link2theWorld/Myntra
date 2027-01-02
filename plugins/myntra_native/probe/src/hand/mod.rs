//! A real mouse, moved and pressed as a hand does it: a system that has not noticed
//! yet where the mouse is, or that it is held, misses what comes too fast. The places
//! are those of `look`.

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "macos")]
mod macos;
#[cfg(windows)]
mod windows;

use std::thread::sleep;
use std::time::Duration;

#[cfg(target_os = "linux")]
use linux as system;
#[cfg(target_os = "macos")]
use macos as system;
#[cfg(windows)]
use windows as system;

#[derive(Clone, Copy, PartialEq)]
pub enum Button {
    Left,
    Right,
}

#[derive(Clone, Copy)]
pub struct Place {
    pub x: f64,
    pub y: f64,
}

/// Puts the windows of a program above the others, which would get the mouse instead,
/// and waits: Windows loses the first press on a window that has only just come.
pub fn raise(pid: u32) {
    system::raise(pid);
    pause(2000);
}

pub fn point(at: Place) {
    system::point(at, None);
    pause(200);
}

/// Twice within the time of a double click when `times` is 2.
pub fn click(at: Place, button: Button, times: u8) {
    point(at);
    for nth in 1..=times {
        system::press(at, button, nth, true);
        pause(40);
        system::press(at, button, nth, false);
        pause(80);
    }
    pause(500);
}

pub fn drag(from: Place, to: Place) {
    const STEPS: u8 = 20;
    point(from);
    system::press(from, Button::Left, 1, true);
    pause(700);
    for step in 1..=STEPS {
        let part = f64::from(step) / f64::from(STEPS);
        let at = Place {
            x: from.x + (to.x - from.x) * part,
            y: from.y + (to.y - from.y) * part,
        };
        system::point(at, Some(Button::Left));
        pause(50);
    }
    pause(300);
    system::press(to, Button::Left, 1, false);
    pause(500);
}

fn pause(milliseconds: u64) {
    sleep(Duration::from_millis(milliseconds));
}
