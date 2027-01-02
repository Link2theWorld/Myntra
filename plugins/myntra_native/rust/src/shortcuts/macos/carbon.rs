//! The part of `HIToolbox` and `UnicodeUtilities` that has no crate we could use. None
//! of it may be called from another thread than the main one.

use std::ffi::c_void;

use objc2_core_foundation::{CFArray, CFString};

pub type Status = i32;

pub const fn code(letters: [u8; 4]) -> u32 {
    u32::from_be_bytes(letters)
}

pub const KEYBOARD_EVENT: u32 = code(*b"keyb");
pub const HOT_KEY_PRESSED: u32 = 5;
pub const DIRECT_OBJECT: u32 = code(*b"----");
pub const HOT_KEY_ID: u32 = code(*b"hkid");
pub const INTERNAL: Status = -9868;
pub const NOT_HANDLED: Status = -9874;
pub const HOT_KEY_EXISTS: Status = -9878;
pub const EXCLUSIVE: u32 = 1;

pub const COMMAND: u32 = 1 << 8;
pub const SHIFT: u32 = 1 << 9;
pub const OPTION: u32 = 1 << 11;
pub const CONTROL: u32 = 1 << 12;

#[repr(C)]
pub struct EventType {
    pub class: u32,
    pub kind: u32,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct HotKeyId {
    pub signature: u32,
    pub number: u32,
}

pub type Handler = unsafe extern "C" fn(*mut c_void, *mut c_void, *mut c_void) -> Status;

#[link(name = "Carbon", kind = "framework")]
unsafe extern "C" {
    pub fn GetEventDispatcherTarget() -> *mut c_void;
    pub fn InstallEventHandler(
        target: *mut c_void,
        handler: Handler,
        count: usize,
        types: *const EventType,
        data: *mut c_void,
        installed: *mut *mut c_void,
    ) -> Status;
    pub fn GetEventParameter(
        event: *mut c_void,
        name: u32,
        wanted: u32,
        found: *mut u32,
        room: usize,
        size: *mut usize,
        value: *mut c_void,
    ) -> Status;
    pub fn RegisterEventHotKey(
        key: u32,
        modifiers: u32,
        id: HotKeyId,
        target: *mut c_void,
        options: u32,
        registered: *mut *mut c_void,
    ) -> Status;
    pub fn UnregisterEventHotKey(registered: *mut c_void) -> Status;
    pub fn CopySymbolicHotKeys(all: *mut *const CFArray) -> Status;

    pub static kTISPropertyUnicodeKeyLayoutData: &'static CFString;
    pub fn TISCopyCurrentKeyboardLayoutInputSource() -> *const c_void;
    pub fn TISCopyCurrentASCIICapableKeyboardLayoutInputSource() -> *const c_void;
    pub fn TISGetInputSourceProperty(source: *const c_void, name: &CFString) -> *const c_void;
    pub fn LMGetKbdType() -> u8;
}

pub const ACTION_DISPLAY: u16 = 3;
pub const NO_DEAD_KEYS: u32 = 1;

#[link(name = "CoreServices", kind = "framework")]
unsafe extern "C" {
    pub fn UCKeyTranslate(
        layout: *const c_void,
        key: u16,
        action: u16,
        modifiers: u32,
        keyboard: u32,
        options: u32,
        dead_keys: *mut u32,
        room: usize,
        length: *mut usize,
        text: *mut u16,
    ) -> Status;
}
