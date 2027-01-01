use objc2_app_kit::{NSApplicationActivationOptions, NSRunningApplication};
use objc2_core_foundation::CGPoint;
use objc2_core_graphics::{CGEvent, CGEventField, CGEventTapLocation, CGEventType, CGMouseButton};

use super::{Button, Place};

pub fn raise(pid: u32) {
    let pid = i32::try_from(pid).expect("a process id");
    if let Some(program) = NSRunningApplication::runningApplicationWithProcessIdentifier(pid) {
        program.activateWithOptions(NSApplicationActivationOptions::ActivateAllWindows);
    }
}

pub fn point(at: Place, held: Option<Button>) {
    let kind = match held {
        None => CGEventType::MouseMoved,
        Some(Button::Left) => CGEventType::LeftMouseDragged,
        Some(Button::Right) => CGEventType::RightMouseDragged,
    };
    send(kind, at, held.unwrap_or(Button::Left), 0);
}

pub fn press(at: Place, button: Button, nth: u8, is_down: bool) {
    let kind = match (button, is_down) {
        (Button::Left, true) => CGEventType::LeftMouseDown,
        (Button::Left, false) => CGEventType::LeftMouseUp,
        (Button::Right, true) => CGEventType::RightMouseDown,
        (Button::Right, false) => CGEventType::RightMouseUp,
    };
    send(kind, at, button, nth);
}

fn send(kind: CGEventType, at: Place, button: Button, nth: u8) {
    let button = match button {
        Button::Left => CGMouseButton::Left,
        Button::Right => CGMouseButton::Right,
    };
    let place = CGPoint { x: at.x, y: at.y };
    let event = CGEvent::new_mouse_event(None, kind, place, button).expect("an event");
    let field = CGEventField::MouseEventClickState;
    CGEvent::set_integer_value_field(Some(&event), field, nth.into());
    CGEvent::post(CGEventTapLocation::HIDEventTap, Some(&event));
}
