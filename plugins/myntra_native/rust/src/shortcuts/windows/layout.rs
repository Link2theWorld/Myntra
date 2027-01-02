//! Windows knows a hotkey by what the key types, and that is different on another
//! keyboard layout. We keep the place, and ask the layout in use what is there.

use std::ptr::null_mut;

use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
    GetKeyboardLayout, GetKeyboardLayoutList, HKL, INPUT, INPUT_0, INPUT_KEYBOARD, KEYBDINPUT,
    KEYEVENTF_KEYUP, MAPVK_VK_TO_VSC, MAPVK_VSC_TO_VK_EX, MapVirtualKeyExW, SendInput, ToUnicodeEx,
    VK_CANCEL, VK_DECIMAL, VK_NUMLOCK, VK_NUMPAD0, VK_NUMPAD1, VK_PAUSE,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{GetForegroundWindow, GetWindowThreadProcessId};

use super::super::keys::{KEYS, Key};
use super::super::rules::{Modifiers, label};
use crate::api::shortcuts::KeyLabel;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Layout(usize);

impl Layout {
    /// The one of the window in front, as the user may have one for each program.
    /// `None` when there is no window in front, or it does not say.
    pub fn in_front() -> Option<Self> {
        // SAFETY: plain questions; a window that is gone belongs to no thread.
        unsafe {
            match GetWindowThreadProcessId(GetForegroundWindow(), null_mut()) {
                0 => None,
                thread => Self::known(GetKeyboardLayout(thread)),
            }
        }
    }

    pub fn usual() -> Self {
        // SAFETY: has no preconditions.
        Self(unsafe { GetKeyboardLayout(0) } as usize)
    }

    fn known(layout: HKL) -> Option<Self> {
        (!layout.is_null()).then_some(Self(layout as usize))
    }

    pub fn loaded() -> Vec<Self> {
        let mut all = [null_mut(); 64];
        // SAFETY: the room is as large as we say.
        let count = unsafe { GetKeyboardLayoutList(all.len() as i32, all.as_mut_ptr()) };
        let count = usize::try_from(count).unwrap_or_default().min(all.len());
        all.into_iter()
            .take(count)
            .filter_map(Self::known)
            .collect()
    }

    /// 0 where there is no such key.
    pub fn virtual_key(self, key: &Key, modifiers: Modifiers) -> u32 {
        match fixed(key, modifiers) {
            Some(fixed) => fixed.into(),
            // It is told apart from the 5 only while Num Lock is off.
            None if key.name == "NumpadEqual" => 0,
            None => self.map(key.scan.into(), MAPVK_VSC_TO_VK_EX),
        }
    }

    fn map(self, what: u32, how: u32) -> u32 {
        // SAFETY: plain numbers; a layout that is no longer loaded gives 0.
        unsafe { MapVirtualKeyExW(what, how, self.0 as HKL) }
    }

    fn label(self, key: &Key) -> Option<String> {
        const LEAVE_THE_KEYBOARD_ALONE: u32 = 1 << 2;
        let virtual_key = self.virtual_key(key, Modifiers::default());
        let (nothing_held, mut text) = ([0; 256], [0; 8]);
        // SAFETY: the state has a place for each key, and the room is as large as we say.
        let length = unsafe {
            ToUnicodeEx(
                virtual_key,
                key.scan.into(),
                nothing_held.as_ptr(),
                text.as_mut_ptr(),
                text.len() as i32,
                LEAVE_THE_KEYBOARD_ALONE,
                self.0 as HKL,
            )
        };
        // Below zero it waits for a letter to sit on, and is there all the same.
        let length = usize::try_from(length.unsigned_abs()).ok()?;
        label(&String::from_utf16_lossy(text.get(..length)?))
    }

    pub fn labels(self) -> Vec<KeyLabel> {
        KEYS.iter()
            .filter(|key| key.is_lettered())
            .filter_map(|key| {
                Some(KeyLabel {
                    usb_key: key.usb,
                    label: self.label(key)?,
                })
            })
            .collect()
    }
}

/// The digits are what they are with Num Lock on. The last two have been something else
/// with Control since the first keyboards.
fn fixed(key: &Key, modifiers: Modifiers) -> Option<u16> {
    Some(match key.name {
        "Numpad0" => VK_NUMPAD0,
        "NumpadDecimal" => VK_DECIMAL,
        "NumLock" if modifiers.control && !modifiers.alt => VK_PAUSE,
        "NumLock" => VK_NUMLOCK,
        "Pause" if modifiers.control => VK_CANCEL,
        "Pause" => VK_PAUSE,
        name => {
            let digit: u16 = name.strip_prefix("Numpad")?.parse().ok()?;
            VK_NUMPAD1 + digit - 1
        }
    })
}

pub fn type_key(layout: Layout, virtual_key: u32) {
    let key = |flags| INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: virtual_key as u16,
                wScan: layout.map(virtual_key, MAPVK_VK_TO_VSC) as u16,
                dwFlags: flags,
                time: 0,
                dwExtraInfo: 0,
            },
        },
    };
    let inputs = [key(0), key(KEYEVENTF_KEYUP)];
    // SAFETY: two inputs, and the size of one.
    unsafe { SendInput(2, inputs.as_ptr(), size_of::<INPUT>() as i32) };
}

/// Whether Windows takes Shift away again before anybody hears of the key.
pub fn loses_shift(key: &Key) -> bool {
    key.name == "NumpadDecimal"
        || fixed(key, Modifiers::default())
            .is_some_and(|key| (VK_NUMPAD0..VK_NUMPAD0 + 10).contains(&key))
}

#[cfg(test)]
mod tests {
    use windows_sys::Win32::UI::Input::KeyboardAndMouse::{KLF_NOTELLSHELL, LoadKeyboardLayoutW};

    use super::*;
    use crate::base::win::wide;

    fn load(name: &str) -> Layout {
        let name = wide(name);
        // SAFETY: the name is nul-terminated and outlives the call. It is loaded for
        // this process, and nobody is switched to it.
        let layout = unsafe { LoadKeyboardLayoutW(name.as_ptr(), KLF_NOTELLSHELL) };
        Layout::known(layout).expect("a layout that comes with Windows")
    }

    fn of(layout: Layout, name: &str) -> (u32, Option<String>) {
        let key = KEYS.iter().find(|key| key.name == name).unwrap();
        (
            layout.virtual_key(key, Modifiers::default()),
            layout.label(key),
        )
    }

    /// Against `winuser.h`, and the pictures of the layouts that Microsoft publishes.
    #[test]
    fn a_place_is_another_key_on_another_layout() {
        let some = |sign: &str| Some(sign.to_owned());
        let american = load("00000409");
        assert_eq!(of(american, "KeyQ"), (0x51, some("Q")));
        assert_eq!(of(american, "Semicolon"), (0xba, some(";")));
        let french = load("0000040c");
        assert_eq!(of(french, "KeyQ"), (0x41, some("A")));
        assert_eq!(of(french, "KeyZ"), (0x57, some("W")));
        assert_eq!(of(french, "BracketLeft"), (0xdd, some("^")));
        let german = load("00000407");
        assert_eq!(of(german, "KeyZ"), (0x59, some("Y")));
        assert_eq!(of(german, "KeyY"), (0x5a, some("Z")));
        assert_eq!(of(german, "Semicolon"), (0xc0, some("Ö")));
        let russian = load("00000419");
        assert_eq!(of(russian, "KeyS"), (0x53, some("Ы")));
    }

    /// The virtual keys of `winuser.h`.
    #[test]
    fn the_other_keys_are_where_they_always_are() {
        let american = load("00000409");
        for (name, expected) in [
            ("Enter", 0x0d),
            ("Escape", 0x1b),
            ("Backspace", 0x08),
            ("Tab", 0x09),
            ("Space", 0x20),
            ("CapsLock", 0x14),
            ("PrintScreen", 0x2c),
            ("ScrollLock", 0x91),
            ("Pause", 0x13),
            ("Insert", 0x2d),
            ("Home", 0x24),
            ("PageUp", 0x21),
            ("Delete", 0x2e),
            ("End", 0x23),
            ("PageDown", 0x22),
            ("ArrowRight", 0x27),
            ("ArrowLeft", 0x25),
            ("ArrowDown", 0x28),
            ("ArrowUp", 0x26),
            ("NumpadDivide", 0x6f),
            ("NumpadMultiply", 0x6a),
            ("NumpadSubtract", 0x6d),
            ("NumpadAdd", 0x6b),
            ("NumpadEnter", 0x0d),
            ("NumpadDecimal", 0x6e),
            ("ContextMenu", 0x5d),
            ("AudioVolumeMute", 0xad),
            ("AudioVolumeDown", 0xae),
            ("AudioVolumeUp", 0xaf),
            ("MediaTrackNext", 0xb0),
            ("MediaTrackPrevious", 0xb1),
            ("MediaStop", 0xb2),
            ("MediaPlayPause", 0xb3),
        ] {
            assert_eq!(of(american, name).0, expected, "{name}");
        }
        for nth in 1..=24 {
            assert_eq!(of(american, &format!("F{nth}")).0, 0x6f + nth, "F{nth}");
        }
        for digit in 0..=9 {
            assert_eq!(of(american, &format!("Digit{digit}")).0, 0x30 + digit);
            assert_eq!(of(american, &format!("Numpad{digit}")).0, 0x60 + digit);
        }
        for letter in 'A'..='Z' {
            let found = of(american, &format!("Key{letter}"));
            assert_eq!(found, (letter.into(), Some(letter.to_string())));
        }
        let control = Modifiers {
            control: true,
            ..Default::default()
        };
        let both = Modifiers {
            alt: true,
            ..control
        };
        for (name, modifiers, expected) in [
            ("Pause", control, 0x03),
            ("Pause", both, 0x03),
            ("NumLock", control, 0x13),
            ("NumLock", both, 0x90),
            ("KeyA", both, 0x41),
            ("NumpadEqual", both, 0),
        ] {
            let key = KEYS.iter().find(|key| key.name == name).unwrap();
            assert_eq!(american.virtual_key(key, modifiers), expected, "{name}");
        }
    }

    #[test]
    fn shift_does_not_go_with_the_digits_of_the_number_pad() {
        let lose: Vec<_> = KEYS.iter().filter(|key| loses_shift(key)).collect();
        assert_eq!(lose.len(), 11);
    }
}
