//! One row for each key that can be part of a hotkey, and what each system calls it.
//! The places come from the tables that the makers publish: "Scan codes" in the
//! Windows documentation, `HIToolbox/Events.h`, and `linux/input-event-codes.h`.

const KEYBOARD: u32 = 0x0007_0000;
const CONSUMER: u32 = 0x000c_0000;

/// Each system reads its own column.
#[allow(dead_code)]
#[derive(Debug, PartialEq, Eq)]
pub struct Key {
    pub name: &'static str,
    pub usb: u32,
    pub mac: Option<u8>,
    /// Set 1, with `0xe0` in front of the ones that came later.
    pub scan: u16,
    pub linux: u8,
}

/// A Mac sends the music keys to whoever plays, and asks for the permission to control
/// the computer before it lets anybody else have them.
#[rustfmt::skip]
pub const KEYS: &[Key] = &[
    key("KeyA", KEYBOARD | 0x04, Some(0x00), 0x1e, 30),
    key("KeyB", KEYBOARD | 0x05, Some(0x0b), 0x30, 48),
    key("KeyC", KEYBOARD | 0x06, Some(0x08), 0x2e, 46),
    key("KeyD", KEYBOARD | 0x07, Some(0x02), 0x20, 32),
    key("KeyE", KEYBOARD | 0x08, Some(0x0e), 0x12, 18),
    key("KeyF", KEYBOARD | 0x09, Some(0x03), 0x21, 33),
    key("KeyG", KEYBOARD | 0x0a, Some(0x05), 0x22, 34),
    key("KeyH", KEYBOARD | 0x0b, Some(0x04), 0x23, 35),
    key("KeyI", KEYBOARD | 0x0c, Some(0x22), 0x17, 23),
    key("KeyJ", KEYBOARD | 0x0d, Some(0x26), 0x24, 36),
    key("KeyK", KEYBOARD | 0x0e, Some(0x28), 0x25, 37),
    key("KeyL", KEYBOARD | 0x0f, Some(0x25), 0x26, 38),
    key("KeyM", KEYBOARD | 0x10, Some(0x2e), 0x32, 50),
    key("KeyN", KEYBOARD | 0x11, Some(0x2d), 0x31, 49),
    key("KeyO", KEYBOARD | 0x12, Some(0x1f), 0x18, 24),
    key("KeyP", KEYBOARD | 0x13, Some(0x23), 0x19, 25),
    key("KeyQ", KEYBOARD | 0x14, Some(0x0c), 0x10, 16),
    key("KeyR", KEYBOARD | 0x15, Some(0x0f), 0x13, 19),
    key("KeyS", KEYBOARD | 0x16, Some(0x01), 0x1f, 31),
    key("KeyT", KEYBOARD | 0x17, Some(0x11), 0x14, 20),
    key("KeyU", KEYBOARD | 0x18, Some(0x20), 0x16, 22),
    key("KeyV", KEYBOARD | 0x19, Some(0x09), 0x2f, 47),
    key("KeyW", KEYBOARD | 0x1a, Some(0x0d), 0x11, 17),
    key("KeyX", KEYBOARD | 0x1b, Some(0x07), 0x2d, 45),
    key("KeyY", KEYBOARD | 0x1c, Some(0x10), 0x15, 21),
    key("KeyZ", KEYBOARD | 0x1d, Some(0x06), 0x2c, 44),
    key("Digit1", KEYBOARD | 0x1e, Some(0x12), 0x02, 2),
    key("Digit2", KEYBOARD | 0x1f, Some(0x13), 0x03, 3),
    key("Digit3", KEYBOARD | 0x20, Some(0x14), 0x04, 4),
    key("Digit4", KEYBOARD | 0x21, Some(0x15), 0x05, 5),
    key("Digit5", KEYBOARD | 0x22, Some(0x17), 0x06, 6),
    key("Digit6", KEYBOARD | 0x23, Some(0x16), 0x07, 7),
    key("Digit7", KEYBOARD | 0x24, Some(0x1a), 0x08, 8),
    key("Digit8", KEYBOARD | 0x25, Some(0x1c), 0x09, 9),
    key("Digit9", KEYBOARD | 0x26, Some(0x19), 0x0a, 10),
    key("Digit0", KEYBOARD | 0x27, Some(0x1d), 0x0b, 11),
    key("Enter", KEYBOARD | 0x28, Some(0x24), 0x1c, 28),
    key("Escape", KEYBOARD | 0x29, Some(0x35), 0x01, 1),
    key("Backspace", KEYBOARD | 0x2a, Some(0x33), 0x0e, 14),
    key("Tab", KEYBOARD | 0x2b, Some(0x30), 0x0f, 15),
    key("Space", KEYBOARD | 0x2c, Some(0x31), 0x39, 57),
    key("Minus", KEYBOARD | 0x2d, Some(0x1b), 0x0c, 12),
    key("Equal", KEYBOARD | 0x2e, Some(0x18), 0x0d, 13),
    key("BracketLeft", KEYBOARD | 0x2f, Some(0x21), 0x1a, 26),
    key("BracketRight", KEYBOARD | 0x30, Some(0x1e), 0x1b, 27),
    key("Backslash", KEYBOARD | 0x31, Some(0x2a), 0x2b, 43),
    key("Semicolon", KEYBOARD | 0x33, Some(0x29), 0x27, 39),
    key("Quote", KEYBOARD | 0x34, Some(0x27), 0x28, 40),
    key("Backquote", KEYBOARD | 0x35, Some(0x32), 0x29, 41),
    key("Comma", KEYBOARD | 0x36, Some(0x2b), 0x33, 51),
    key("Period", KEYBOARD | 0x37, Some(0x2f), 0x34, 52),
    key("Slash", KEYBOARD | 0x38, Some(0x2c), 0x35, 53),
    key("CapsLock", KEYBOARD | 0x39, None, 0x3a, 58),
    key("F1", KEYBOARD | 0x3a, Some(0x7a), 0x3b, 59),
    key("F2", KEYBOARD | 0x3b, Some(0x78), 0x3c, 60),
    key("F3", KEYBOARD | 0x3c, Some(0x63), 0x3d, 61),
    key("F4", KEYBOARD | 0x3d, Some(0x76), 0x3e, 62),
    key("F5", KEYBOARD | 0x3e, Some(0x60), 0x3f, 63),
    key("F6", KEYBOARD | 0x3f, Some(0x61), 0x40, 64),
    key("F7", KEYBOARD | 0x40, Some(0x62), 0x41, 65),
    key("F8", KEYBOARD | 0x41, Some(0x64), 0x42, 66),
    key("F9", KEYBOARD | 0x42, Some(0x65), 0x43, 67),
    key("F10", KEYBOARD | 0x43, Some(0x6d), 0x44, 68),
    key("F11", KEYBOARD | 0x44, Some(0x67), 0x57, 87),
    key("F12", KEYBOARD | 0x45, Some(0x6f), 0x58, 88),
    key("PrintScreen", KEYBOARD | 0x46, None, 0xe037, 99),
    key("ScrollLock", KEYBOARD | 0x47, None, 0x46, 70),
    key("Pause", KEYBOARD | 0x48, None, 0x45, 119),
    key("Insert", KEYBOARD | 0x49, Some(0x72), 0xe052, 110),
    key("Home", KEYBOARD | 0x4a, Some(0x73), 0xe047, 102),
    key("PageUp", KEYBOARD | 0x4b, Some(0x74), 0xe049, 104),
    key("Delete", KEYBOARD | 0x4c, Some(0x75), 0xe053, 111),
    key("End", KEYBOARD | 0x4d, Some(0x77), 0xe04f, 107),
    key("PageDown", KEYBOARD | 0x4e, Some(0x79), 0xe051, 109),
    key("ArrowRight", KEYBOARD | 0x4f, Some(0x7c), 0xe04d, 106),
    key("ArrowLeft", KEYBOARD | 0x50, Some(0x7b), 0xe04b, 105),
    key("ArrowDown", KEYBOARD | 0x51, Some(0x7d), 0xe050, 108),
    key("ArrowUp", KEYBOARD | 0x52, Some(0x7e), 0xe048, 103),
    key("NumLock", KEYBOARD | 0x53, Some(0x47), 0xe045, 69),
    key("NumpadDivide", KEYBOARD | 0x54, Some(0x4b), 0xe035, 98),
    key("NumpadMultiply", KEYBOARD | 0x55, Some(0x43), 0x37, 55),
    key("NumpadSubtract", KEYBOARD | 0x56, Some(0x4e), 0x4a, 74),
    key("NumpadAdd", KEYBOARD | 0x57, Some(0x45), 0x4e, 78),
    key("NumpadEnter", KEYBOARD | 0x58, Some(0x4c), 0xe01c, 96),
    key("Numpad1", KEYBOARD | 0x59, Some(0x53), 0x4f, 79),
    key("Numpad2", KEYBOARD | 0x5a, Some(0x54), 0x50, 80),
    key("Numpad3", KEYBOARD | 0x5b, Some(0x55), 0x51, 81),
    key("Numpad4", KEYBOARD | 0x5c, Some(0x56), 0x4b, 75),
    key("Numpad5", KEYBOARD | 0x5d, Some(0x57), 0x4c, 76),
    key("Numpad6", KEYBOARD | 0x5e, Some(0x58), 0x4d, 77),
    key("Numpad7", KEYBOARD | 0x5f, Some(0x59), 0x47, 71),
    key("Numpad8", KEYBOARD | 0x60, Some(0x5b), 0x48, 72),
    key("Numpad9", KEYBOARD | 0x61, Some(0x5c), 0x49, 73),
    key("Numpad0", KEYBOARD | 0x62, Some(0x52), 0x52, 82),
    key("NumpadDecimal", KEYBOARD | 0x63, Some(0x41), 0x53, 83),
    key("IntlBackslash", KEYBOARD | 0x64, Some(0x0a), 0x56, 86),
    key("ContextMenu", KEYBOARD | 0x65, Some(0x6e), 0xe05d, 127),
    key("NumpadEqual", KEYBOARD | 0x67, Some(0x51), 0x59, 117),
    key("F13", KEYBOARD | 0x68, Some(0x69), 0x64, 183),
    key("F14", KEYBOARD | 0x69, Some(0x6b), 0x65, 184),
    key("F15", KEYBOARD | 0x6a, Some(0x71), 0x66, 185),
    key("F16", KEYBOARD | 0x6b, Some(0x6a), 0x67, 186),
    key("F17", KEYBOARD | 0x6c, Some(0x40), 0x68, 187),
    key("F18", KEYBOARD | 0x6d, Some(0x4f), 0x69, 188),
    key("F19", KEYBOARD | 0x6e, Some(0x50), 0x6a, 189),
    key("F20", KEYBOARD | 0x6f, Some(0x5a), 0x6b, 190),
    key("F21", KEYBOARD | 0x70, None, 0x6c, 191),
    key("F22", KEYBOARD | 0x71, None, 0x6d, 192),
    key("F23", KEYBOARD | 0x72, None, 0x6e, 193),
    key("F24", KEYBOARD | 0x73, None, 0x76, 194),
    key("AudioVolumeMute", KEYBOARD | 0x7f, Some(0x4a), 0xe020, 113),
    key("AudioVolumeUp", KEYBOARD | 0x80, Some(0x48), 0xe030, 115),
    key("AudioVolumeDown", KEYBOARD | 0x81, Some(0x49), 0xe02e, 114),
    key("NumpadComma", KEYBOARD | 0x85, Some(0x5f), 0x7e, 121),
    key("IntlRo", KEYBOARD | 0x87, Some(0x5e), 0x73, 89),
    key("IntlYen", KEYBOARD | 0x89, Some(0x5d), 0x7d, 124),
    key("MediaTrackNext", CONSUMER | 0xb5, None, 0xe019, 163),
    key("MediaTrackPrevious", CONSUMER | 0xb6, None, 0xe010, 165),
    key("MediaStop", CONSUMER | 0xb7, None, 0xe024, 166),
    key("MediaPlayPause", CONSUMER | 0xcd, None, 0xe022, 164),
];

const fn key(name: &'static str, usb: u32, mac: Option<u8>, scan: u16, linux: u8) -> Key {
    Key {
        name,
        usb,
        mac,
        scan,
        linux,
    }
}

pub fn find(usb: u32) -> Option<&'static Key> {
    KEYS.iter().find(|key| key.usb == usb)
}

impl Key {
    /// Whether another layout puts something else on it. The digits are typed with
    /// Shift on some, and are still what everybody calls those keys.
    pub fn is_lettered(&self) -> bool {
        self.name.starts_with("Key")
            || self.name.starts_with("Intl")
            || matches!(self.usb ^ KEYBOARD, 0x2d..=0x38)
    }
}

#[cfg(test)]
mod tests {
    use std::collections::HashSet;

    use super::*;

    #[test]
    fn no_place_is_there_twice_on_any_system() {
        fn are_different<T: Eq + std::hash::Hash>(all: impl Iterator<Item = T>) -> bool {
            let mut seen = HashSet::new();
            all.into_iter().all(|one| seen.insert(one))
        }
        assert!(are_different(KEYS.iter().map(|key| key.usb)));
        assert!(are_different(KEYS.iter().map(|key| key.name)));
        assert!(are_different(KEYS.iter().filter_map(|key| key.mac)));
        assert!(are_different(KEYS.iter().map(|key| key.scan)));
        assert!(are_different(KEYS.iter().map(|key| key.linux)));
    }

    #[test]
    fn a_modifier_is_no_key() {
        for usb in 0xe0..=0xe7 {
            assert_eq!(find(KEYBOARD | usb), None);
        }
        assert_eq!(find(KEYBOARD | 0x19).map(|key| key.name), Some("KeyV"));
    }

    #[test]
    fn letters_and_signs_move_with_the_layout() {
        let lettered: Vec<_> = KEYS
            .iter()
            .filter(|key| key.is_lettered())
            .map(|key| key.name)
            .collect();
        assert_eq!(lettered.len(), 26 + 11 + 3);
        assert!(!lettered.contains(&"Digit1"));
        assert!(!lettered.contains(&"Space"));
    }
}
