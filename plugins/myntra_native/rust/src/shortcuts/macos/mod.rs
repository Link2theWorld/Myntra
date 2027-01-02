//! Carbon hotkeys, which need no permission. Carbon lets only the main thread near
//! them, so that is where the board is.

mod carbon;
mod layout;

use std::cell::RefCell;
use std::collections::HashMap;
use std::ffi::c_void;
use std::ptr::null_mut;

use objc2_core_foundation::{
    CFArray, CFBoolean, CFDictionary, CFNumber, CFRetained, CFString, CFType,
};

use super::keys::Key;
use super::pressed;
use super::rules::{Board, Modifiers, Refusal, System};
use crate::api::shortcuts::{KeyLabel, Shortcut, ShortcutProblem, ShortcutResult};
use crate::base::main_thread::{When, call};
use crate::base::{Failure, FailureKind};

const SIGNATURE: u32 = carbon::code(*b"MyNK");

/// Without one of them a hotkey would be in the way of typing, and newer systems do not
/// let a program have it.
const ENOUGH: u32 = carbon::COMMAND | carbon::CONTROL | carbon::OPTION;

thread_local! {
    static BOARD: RefCell<Option<Board<Carbon>>> = const { RefCell::new(None) };
}

pub async fn apply(wanted: Vec<Shortcut>) -> Result<Vec<ShortcutResult>, Failure> {
    call(When::Promptly, move || {
        BOARD.with_borrow_mut(|board| match board {
            None if wanted.is_empty() => Ok(Vec::new()),
            _ => Ok(open(board)?.apply(wanted)),
        })
    })
    .await
}

pub async fn check(candidate: Shortcut) -> Result<Option<ShortcutProblem>, Failure> {
    call(When::Promptly, move || {
        BOARD.with_borrow_mut(|board| {
            let board = open(board)?;
            board.system.of_the_system = None;
            Ok(board.check(&candidate))
        })
    })
    .await
}

pub async fn key_labels() -> Result<Vec<KeyLabel>, Failure> {
    call(When::Promptly, || Ok(layout::labels())).await
}

fn open(board: &mut Option<Board<Carbon>>) -> Result<&mut Board<Carbon>, Failure> {
    if board.is_none() {
        listen()?;
    }
    Ok(board.get_or_insert_with(|| Board::new(Carbon::default())))
}

fn listen() -> Result<(), Failure> {
    let pressed = carbon::EventType {
        class: carbon::KEYBOARD_EVENT,
        kind: carbon::HOT_KEY_PRESSED,
    };
    // SAFETY: on the main thread, as the board is. The type outlives the call, and the
    // handler is a function that stays and gets no data.
    let status = unsafe {
        carbon::InstallEventHandler(
            carbon::GetEventDispatcherTarget(),
            handle,
            1,
            &pressed,
            null_mut(),
            null_mut(),
        )
    };
    done(status, "shortcuts.handler")
}

fn done(status: carbon::Status, code: &'static str) -> Result<(), Failure> {
    match status {
        0 => Ok(()),
        status => Err(Failure::new(FailureKind::Other, code).with_os_code(status)),
    }
}

unsafe extern "C" fn handle(
    _next: *mut c_void,
    event: *mut c_void,
    _data: *mut c_void,
) -> carbon::Status {
    let mut id = carbon::HotKeyId::default();
    // SAFETY: the system calls this with an event that is good until we return, and the
    // room for the id is as large as we say.
    let status = unsafe {
        carbon::GetEventParameter(
            event,
            carbon::DIRECT_OBJECT,
            carbon::HOT_KEY_ID,
            null_mut(),
            size_of::<carbon::HotKeyId>(),
            null_mut(),
            (&raw mut id).cast(),
        )
    };
    if status != 0 || id.signature != SIGNATURE {
        return carbon::NOT_HANDLED;
    }
    let press = BOARD.with(|board| {
        let board = board.try_borrow().ok()?;
        board.as_ref()?.press(id.number)
    });
    if let Some(press) = press {
        pressed(press);
    }
    0
}

#[derive(Default)]
struct Carbon {
    registered: HashMap<u32, *mut c_void>,
    /// As it was when we last looked. That takes some milliseconds, so we only look again
    /// when the user chooses a hotkey, and before we say that it has one of ours.
    of_the_system: Option<Vec<Code>>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct Code {
    key: u32,
    modifiers: u32,
}

impl Carbon {
    fn take(&mut self, number: u32, code: Code, options: u32) -> Result<(), Refusal> {
        let id = carbon::HotKeyId {
            signature: SIGNATURE,
            number,
        };
        let mut registered = null_mut();
        // SAFETY: on the main thread, as the board is, and the place for the answer
        // outlives the call.
        let status = unsafe {
            carbon::RegisterEventHotKey(
                code.key,
                code.modifiers,
                id,
                carbon::GetEventDispatcherTarget(),
                options,
                &mut registered,
            )
        };
        if status == 0 {
            self.registered.insert(number, registered);
            return Ok(());
        }
        Err(Refusal {
            problem: match status {
                carbon::HOT_KEY_EXISTS => ShortcutProblem::TakenByApp,
                carbon::INTERNAL if code.modifiers & ENOUGH == 0 => ShortcutProblem::NeedsModifier,
                _ => ShortcutProblem::Other,
            },
            os_code: Some(status),
        })
    }
}

impl System for Carbon {
    type Code = Code;

    fn code(&self, key: &Key, modifiers: Modifiers) -> Option<Code> {
        Some(Code {
            key: key.mac?.into(),
            modifiers: mask(modifiers),
        })
    }

    /// Two programs can have the same one and both hear of it, except when one of them
    /// wants it for itself. Carbon only says so to who wants the same, and all that the
    /// system has it gives away without a word.
    fn register(&mut self, number: u32, code: Code) -> Result<(), Refusal> {
        let last = self.of_the_system.take_if(|last| !last.contains(&code));
        let of_the_system = self
            .of_the_system
            .insert(last.unwrap_or_else(of_the_system));
        if of_the_system.contains(&code) {
            return Err(ShortcutProblem::TakenBySystem.into());
        }
        self.take(number, code, carbon::EXCLUSIVE)?;
        self.unregister(number).map_err(|failure| Refusal {
            problem: ShortcutProblem::Other,
            os_code: failure.os_code,
        })?;
        self.take(number, code, 0)
    }

    fn unregister(&mut self, number: u32) -> Result<(), Failure> {
        let Some(&registered) = self.registered.get(&number) else {
            return Ok(());
        };
        // SAFETY: on the main thread, as the board is, and it was registered and not
        // given back since.
        let status = unsafe { carbon::UnregisterEventHotKey(registered) };
        done(status, "shortcuts.unregister")?;
        self.registered.remove(&number);
        Ok(())
    }

    fn objection(&self, _: &Key, _: Modifiers) -> Option<ShortcutProblem> {
        None
    }
}

fn mask(modifiers: Modifiers) -> u32 {
    [
        (modifiers.control, carbon::CONTROL),
        (modifiers.alt, carbon::OPTION),
        (modifiers.shift, carbon::SHIFT),
        (modifiers.meta, carbon::COMMAND),
    ]
    .into_iter()
    .filter(|(is_held, _)| *is_held)
    .fold(0, |mask, (_, modifier)| mask | modifier)
}

fn of_the_system() -> Vec<Code> {
    let mut all = std::ptr::null();
    // SAFETY: on the main thread, as the board is. What comes back is ours to release.
    let all = unsafe {
        if carbon::CopySymbolicHotKeys(&mut all) != 0 {
            return Vec::new();
        }
        std::ptr::NonNull::new(all.cast_mut()).map(|all| CFRetained::from_raw(all))
    };
    let Some(all) = all else {
        return Vec::new();
    };
    // SAFETY: the header promises dictionaries with names for keys.
    let all: CFRetained<CFArray<CFDictionary<CFString, CFType>>> =
        unsafe { CFRetained::cast_unchecked(all) };
    all.iter()
        .filter_map(|hotkey| switched_on(&hotkey))
        .collect()
}

fn switched_on(hotkey: &CFDictionary<CFString, CFType>) -> Option<Code> {
    let value = |name: &'static str| hotkey.get(&CFString::from_static_str(name));
    let number = |name| -> Option<u32> {
        let number = value(name)?;
        number.downcast_ref::<CFNumber>()?.as_i64()?.try_into().ok()
    };
    let is_on = value("kHISymbolicHotKeyEnabled")?;
    is_on.downcast_ref::<CFBoolean>()?.as_bool().then_some(())?;
    let all = carbon::COMMAND | carbon::SHIFT | carbon::OPTION | carbon::CONTROL;
    Some(Code {
        key: number("kHISymbolicHotKeyCode")?,
        modifiers: number("kHISymbolicHotKeyModifiers")? & all,
    })
}
