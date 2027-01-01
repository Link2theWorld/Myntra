use std::thread::sleep;
use std::time::Duration;

use x11rb::connection::{Connection, RequestConnection};
use x11rb::errors::ReplyError;
use x11rb::protocol::xproto::{
    BUTTON_PRESS_EVENT, BUTTON_RELEASE_EVENT, ConnectionExt as _, MOTION_NOTIFY_EVENT,
};
use x11rb::protocol::xtest::ConnectionExt as _;

use super::{Button, Place};
use crate::look::{Desktop, evaluate_in_gnome};

/// Of X11 and of GNOME.
fn number(button: Button) -> u8 {
    match button {
        Button::Left => 1,
        Button::Right => 3,
    }
}

/// A new window is on top on every one of these desktops.
pub fn raise(_pid: u32) {}

pub fn point(at: Place, _held: Option<Button>) {
    if Desktop::of_wayland() != Some(Desktop::Gnome) {
        return on_x11(MOTION_NOTIFY_EVENT, 0, at);
    }
    let motion = format!("notify_absolute_motion(now, {}, {})", at.x, at.y);
    if in_gnome(&motion) {
        // The first press of a mouse that has only just come is lost.
        sleep(Duration::from_secs(1));
        in_gnome(&motion);
    }
}

pub fn press(at: Place, button: Button, _nth: u8, is_down: bool) {
    let button = number(button);
    if Desktop::of_wayland() == Some(Desktop::Gnome) {
        in_gnome(&format!(
            "notify_button(now, {button}, {})",
            u8::from(is_down)
        ));
    } else {
        let what = if is_down {
            BUTTON_PRESS_EVENT
        } else {
            BUTTON_RELEASE_EVENT
        };
        on_x11(what, button, at);
    }
}

/// GNOME lets nobody else move the mouse, so the mouse is one of its own. Whether it
/// was made for this.
fn in_gnome(what: &str) -> bool {
    let is_new = evaluate_in_gnome(&format!(
        "{{
            const {{Clutter, GLib}} = imports.gi;
            const seat = () => (global.stage.get_context
                ? global.stage.get_context().get_backend()
                : Clutter.get_default_backend()).get_default_seat();
            const isNew = !globalThis.probeMouse;
            globalThis.probeMouse ??= seat().create_virtual_device(
                Clutter.InputDeviceType.POINTER_DEVICE);
            const now = GLib.get_monotonic_time();
            globalThis.probeMouse.{what};
            isNew;
        }}"
    ));
    is_new.expect("a mouse in GNOME") == "true"
}

/// KDE is a window of an X11 screen, in its corner, so its mouse is the one of that.
fn on_x11(what: u8, button: u8, at: Place) {
    let kde = Desktop::of_wayland() == Some(Desktop::Kde);
    let screen = kde.then(|| std::env::var("DESKTOP_X11").expect("the screen KDE is on"));
    let (connection, number) = x11rb::connect(screen.as_deref()).expect("the X11 screen");
    let root = connection.setup().roots[number].root;
    let send = || -> Result<(), ReplyError> {
        connection
            .xtest_fake_input(what, button, 0, root, at.x as i16, at.y as i16, 0)?
            .check()?;
        connection.get_input_focus()?.reply()?;
        Ok(())
    };
    assert!(
        connection
            .extension_information(x11rb::protocol::xtest::X11_EXTENSION_NAME)
            .is_ok_and(|known| known.is_some()),
        "this screen has no XTEST"
    );
    send().expect("the mouse moves");
}
