//! `RegisterHotKey`, on the one thread that hears the messages of Windows.

mod layout;

use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use windows_sys::Win32::Foundation::{
    ERROR_HOTKEY_ALREADY_REGISTERED, ERROR_HOTKEY_NOT_REGISTERED, GetLastError, HWND,
};
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
    MOD_ALT, MOD_CONTROL, MOD_NOREPEAT, MOD_SHIFT, MOD_WIN, RegisterHotKey, UnregisterHotKey,
};
use windows_sys::Win32::UI::WindowsAndMessaging::WM_HOTKEY;

use super::keys::Key;
use super::pressed;
use super::rules::{Board, Modifiers, Refusal, System};
use crate::api::common::{Failure, Runs};
use crate::api::shortcuts::{KeyLabel, Shortcut, ShortcutProblem, ShortcutResult};
use crate::base::message_thread::{Message, Subscription, call, listen};

use layout::Layout;

static DESK: Mutex<Option<Desk>> = Mutex::new(None);

fn desk() -> MutexGuard<'static, Option<Desk>> {
    DESK.lock().unwrap_or_else(PoisonError::into_inner)
}

struct Desk {
    board: Board<Hotkeys>,
    passed_on: Option<(Code, Instant)>,
    _presses: Subscription,
}

pub async fn apply(wanted: Vec<Shortcut>) -> Result<Vec<ShortcutResult>, Failure> {
    if wanted.is_empty() && desk().is_none() {
        return Ok(Vec::new());
    }
    call(move |window| {
        let mut desk = desk();
        let desk = open(&mut desk, window)?;
        desk.board.system.look_at_layout();
        let results = desk.board.apply(wanted);
        desk.send_scouts();
        Ok(results)
    })
    .await
}

pub async fn check(candidate: Shortcut) -> Result<Option<ShortcutProblem>, Failure> {
    call(move |window| {
        let mut desk = desk();
        let desk = open(&mut desk, window)?;
        desk.board.system.look_at_layout();
        let problem = desk.board.check(&candidate);
        desk.send_scouts();
        Ok(problem)
    })
    .await
}

pub async fn key_labels() -> Result<Vec<KeyLabel>, Failure> {
    Ok(Layout::in_front().unwrap_or_else(Layout::usual).labels())
}

fn open(desk: &mut Option<Desk>, window: HWND) -> Result<&mut Desk, Failure> {
    if desk.is_none() {
        *desk = Some(Desk {
            _presses: listen(&[WM_HOTKEY], on_press)?,
            passed_on: None,
            board: Board::new(Hotkeys {
                window: window as usize,
                layout: Layout::usual(),
                scouts: Vec::new(),
                last_scout: FIRST_SCOUT,
            }),
        });
    }
    desk.as_mut()
        .ok_or_else(|| Failure::closed("shortcuts.gone"))
}

fn on_press(message: &Message) -> Option<isize> {
    let number = u32::try_from(message.wparam).ok()?;
    let press = desk().as_mut()?.press(number);
    if let Some(press) = press {
        pressed(press);
    }
    Some(0)
}

/// Nothing tells a program in the background that the user has gone to another layout,
/// and there the key of a hotkey types something else. So that we hear of it with the
/// next press, we also register what the key is on the other layouts. Those are the
/// scouts, and hardly anybody has any: most keys are the same on every layout.
impl Desk {
    fn press(&mut self, number: u32) -> Option<(String, Runs)> {
        let board = &self.board;
        let code = board.code_of(number).or(board.system.scout(number))?;
        if self.board.system.look_at_layout() {
            self.board.settle();
            self.send_scouts();
        }
        let press = self.board.press_of(code);
        if press.is_none() {
            self.pass_on(code);
        }
        press
    }

    fn send_scouts(&mut self) {
        let wanted: Vec<_> = self.board.wanted().collect();
        let in_use = self.board.system.layout;
        let usual: Vec<_> = wanted
            .iter()
            .filter_map(|(key, modifiers)| code(in_use, key, *modifiers))
            .collect();
        let mut others = Vec::new();
        for layout in Layout::loaded() {
            for (key, modifiers) in &wanted {
                let other = code(layout, key, *modifiers);
                others.extend(other.filter(|other| !usual.contains(other)));
            }
        }
        self.board.system.keep_scouts(&others);
    }

    /// The key belongs to somebody else on this layout, and we have caught it.
    fn pass_on(&mut self, code: Code) {
        const OUR_OWN: Duration = Duration::from_millis(50);
        let before = self.passed_on.replace((code, Instant::now()));
        if before.is_some_and(|(last, at)| last == code && at.elapsed() < OUR_OWN) {
            return;
        }
        self.board.system.call_back(code);
        layout::type_key(self.board.system.layout, code.virtual_key);
        self.send_scouts();
    }
}

/// Behind all the numbers of the board.
const FIRST_SCOUT: u32 = 0x8000;
const LAST_SCOUT: u32 = 0xbfff;

struct Hotkeys {
    window: usize,
    layout: Layout,
    scouts: Vec<(u32, Code)>,
    last_scout: u32,
}

impl Hotkeys {
    fn look_at_layout(&mut self) -> bool {
        let now = Layout::in_front().unwrap_or(self.layout);
        std::mem::replace(&mut self.layout, now) != now
    }

    fn scout(&self, number: u32) -> Option<Code> {
        let found = self.scouts.iter().find(|scout| scout.0 == number);
        found.map(|(_, code)| *code)
    }

    fn call_back(&mut self, code: Code) {
        if let Some(nth) = self.scouts.iter().position(|scout| scout.1 == code) {
            let (number, _) = self.scouts.swap_remove(nth);
            if let Err(failure) = self.let_go(number) {
                log::warn!("a key for another layout is still registered: {failure}");
            }
        }
    }

    /// One that somebody else has is none of our business until that layout is in use.
    fn keep_scouts(&mut self, wanted: &[Code]) {
        let over: Vec<_> = self.scouts.iter().map(|(_, code)| *code).collect();
        for code in over.into_iter().filter(|code| !wanted.contains(code)) {
            self.call_back(code);
        }
        for code in wanted {
            if self.scouts.iter().all(|(_, scout)| scout != code) {
                self.last_scout = match self.last_scout {
                    LAST_SCOUT => FIRST_SCOUT,
                    last => last + 1,
                };
                let number = self.last_scout;
                if self.take(number, *code).is_ok() {
                    self.scouts.push((number, *code));
                }
            }
        }
    }

    fn take(&self, number: u32, code: Code) -> Result<(), u32> {
        let (window, modifiers) = (self.window as HWND, code.modifiers | MOD_NOREPEAT);
        // SAFETY: plain numbers, and our own window, on its thread.
        match unsafe { RegisterHotKey(window, number as i32, modifiers, code.virtual_key) } {
            // SAFETY: has no preconditions.
            0 => Err(unsafe { GetLastError() }),
            _ => Ok(()),
        }
    }

    fn let_go(&self, number: u32) -> Result<(), Failure> {
        // SAFETY: as above.
        if unsafe { UnregisterHotKey(self.window as HWND, number as i32) } != 0 {
            return Ok(());
        }
        let failure = Failure::last_os("shortcuts.unregister");
        if failure.os_code == Some(ERROR_HOTKEY_NOT_REGISTERED as i32) {
            return Ok(());
        }
        Err(failure)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct Code {
    virtual_key: u32,
    modifiers: u32,
}

fn code(layout: Layout, key: &Key, modifiers: Modifiers) -> Option<Code> {
    let virtual_key = layout.virtual_key(key, modifiers);
    (virtual_key != 0).then_some(Code {
        virtual_key,
        modifiers: mask(modifiers),
    })
}

impl System for Hotkeys {
    type Code = Code;

    fn code(&self, key: &Key, modifiers: Modifiers) -> Option<Code> {
        code(self.layout, key, modifiers)
    }

    fn register(&mut self, number: u32, code: Code) -> Result<(), Refusal> {
        self.call_back(code);
        self.take(number, code).map_err(|error| Refusal {
            problem: match error {
                // The documentation keeps the Windows key for the system.
                ERROR_HOTKEY_ALREADY_REGISTERED if code.modifiers & MOD_WIN != 0 => {
                    ShortcutProblem::TakenBySystem
                }
                ERROR_HOTKEY_ALREADY_REGISTERED => ShortcutProblem::TakenByApp,
                _ => ShortcutProblem::Other,
            },
            os_code: Some(error as i32),
        })
    }

    fn unregister(&mut self, number: u32) -> Result<(), Failure> {
        self.let_go(number)
    }

    fn objection(&self, key: &Key, modifiers: Modifiers) -> Option<ShortcutProblem> {
        let is_lost = modifiers.shift && layout::loses_shift(key);
        (key.name == "F12" || is_lost).then_some(ShortcutProblem::KeyNotUsable)
    }
}

fn mask(modifiers: Modifiers) -> u32 {
    [
        (modifiers.control, MOD_CONTROL),
        (modifiers.alt, MOD_ALT),
        (modifiers.shift, MOD_SHIFT),
        (modifiers.meta, MOD_WIN),
    ]
    .into_iter()
    .filter(|(is_held, _)| *is_held)
    .fold(0, |mask, (_, modifier)| mask | modifier)
}
