//! Grabs of single keys on the root window. One thread waits for them, and sleeps
//! until the server has something to say.

use std::collections::HashMap;
use std::ops::RangeInclusive;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::thread;

use x11rb::connection::{Connection, RequestConnection, SequenceNumber};
use x11rb::errors::{ConnectionError, ReplyError};
use x11rb::protocol::xkb::{
    self, BoolCtrl, ConnectionExt as _, EventType, MapPart, PerClientFlag, SelectEventsAux,
};
use x11rb::protocol::xproto::{ConnectionExt as _, GrabMode, ModMask, Window};
use x11rb::protocol::{ErrorKind, Event};
use x11rb::rust_connection::RustConnection;

use super::super::keys::Key;
use super::super::pressed;
use super::super::rules::{Board, Modifiers, Refusal, System};
use super::layout::OFFSET;
use super::refused;
use crate::api::shortcuts::{Shortcut, ShortcutProblem, ShortcutResult};
use crate::base::Failure;

const NUM_LOCK: &[u32] = &[0xff7f];
const ALT: &[u32] = &[0xffe9, 0xffea, 0xffe7, 0xffe8];
const SUPER: &[u32] = &[0xffeb, 0xffec];
/// The server switches the screen with them and tells nobody, with Control and Alt but
/// not with Shift.
const OF_THE_SERVER: [RangeInclusive<u32>; 2] =
    [0x1008_fe01..=0x1008_fe0c, 0x1008_fe22..=0x1008_fe23];
const KEYBOARD: u16 = 0x100;

static BOARD: Mutex<Option<Board<Grabs>>> = Mutex::new(None);

fn board() -> MutexGuard<'static, Option<Board<Grabs>>> {
    BOARD.lock().unwrap_or_else(PoisonError::into_inner)
}

pub fn apply(wanted: Vec<Shortcut>) -> Vec<ShortcutResult> {
    let mut board = board();
    if wanted.is_empty() && board.is_none() {
        return Vec::new();
    }
    match open(&mut board) {
        Ok(board) => board.apply(wanted),
        Err(reason) => {
            log::warn!("no hotkeys on this screen: {reason}");
            refused(&wanted, ShortcutProblem::DesktopUnsupported)
        }
    }
}

pub fn check(candidate: &Shortcut) -> Option<ShortcutProblem> {
    match open(&mut board()) {
        Ok(board) => board.check(candidate),
        Err(_) => Some(ShortcutProblem::DesktopUnsupported),
    }
}

/// Which of the user's layouts is in use, and the first when nobody knows.
pub fn group() -> i32 {
    let group = |connection: &RustConnection| {
        let state = connection.xkb_get_state(KEYBOARD).ok()?.reply().ok()?;
        Some(u8::from(state.group).into())
    };
    let known = board()
        .as_ref()
        .map(|board| board.system.connection.clone());
    match known {
        Some(connection) => group(&connection),
        None => connect()
            .ok()
            .and_then(|(connection, _)| group(&connection)),
    }
    .unwrap_or_default()
}

fn open(board: &mut Option<Board<Grabs>>) -> Result<&mut Board<Grabs>, String> {
    if board.is_none() {
        let (connection, root) = connect()?;
        let connection = Arc::new(connection);
        let roles = Roles::read(&connection).map_err(|error| error.to_string())?;
        let heard = connection.clone();
        thread::Builder::new()
            .name("myntra-hotkeys".to_owned())
            .spawn(move || {
                let reason = hear(&heard);
                log::warn!("the X11 screen is gone: {reason:?}");
                self::board().take_if(|board| Arc::ptr_eq(&board.system.connection, &heard));
            })
            .map_err(|error| error.to_string())?;
        *board = Some(Board::new(Grabs {
            connection,
            root,
            roles,
            taken: HashMap::new(),
        }));
    }
    board.as_mut().ok_or_else(|| "closed".to_owned())
}

/// With the extension that can tell a key that is held from one that is pressed again.
fn connect() -> Result<(RustConnection, Window), String> {
    let (connection, screen) = x11rb::connect(None).map_err(|error| error.to_string())?;
    let root = connection
        .setup()
        .roots
        .get(screen)
        .ok_or("there is no such screen")?
        .root;
    prepare(&connection)
        .map_err(|error| error.to_string())
        .and_then(|has_all| has_all.then_some(()).ok_or("it has no XKB".to_owned()))?;
    Ok((connection, root))
}

fn prepare(connection: &RustConnection) -> Result<bool, ReplyError> {
    if connection
        .extension_information(xkb::X11_EXTENSION_NAME)?
        .is_none()
    {
        return Ok(false);
    }
    let is_there = connection.xkb_use_extension(1, 0)?.reply()?.supported;
    let once = PerClientFlag::DETECTABLE_AUTO_REPEAT;
    let none = BoolCtrl::from(0u8);
    let flags = connection
        .xkb_per_client_flags(KEYBOARD, once, once, none, none, none)?
        .reply()?;
    let changes = EventType::NEW_KEYBOARD_NOTIFY | EventType::MAP_NOTIFY;
    let parts = MapPart::MODIFIER_MAP | MapPart::KEY_SYMS;
    connection
        .xkb_select_events(
            KEYBOARD,
            EventType::from(0u8),
            changes,
            parts,
            parts,
            &SelectEventsAux::new(),
        )?
        .check()?;
    Ok(is_there && u32::from(flags.value) & u32::from(once) != 0)
}

fn hear(connection: &RustConnection) -> Result<(), ConnectionError> {
    let mut held = None;
    loop {
        let (event, sequence) = connection.wait_for_event_with_sequence()?;
        match event {
            Event::KeyPress(event) => {
                if held.replace(event.detail) != Some(event.detail) {
                    let state = u16::from(event.state);
                    let press = board().as_ref().and_then(|board| {
                        let number = board.system.meant_by(event.detail, state, sequence)?;
                        board.press(number)
                    });
                    if let Some(press) = press {
                        pressed(press);
                    }
                }
            }
            Event::KeyRelease(event) => {
                held.take_if(|held| *held == event.detail);
            }
            Event::MappingNotify(_) | Event::XkbMapNotify(_) | Event::XkbNewKeyboardNotify(_) => {
                if let Some(board) = board().as_mut()
                    && let Ok(roles) = Roles::read(connection)
                    && std::mem::replace(&mut board.system.roles, roles) != roles
                {
                    board.settle();
                }
            }
            _ => {}
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
struct Roles {
    alt: u16,
    meta: u16,
    num_lock: u16,
}

impl Roles {
    fn read(connection: &RustConnection) -> Result<Self, ReplyError> {
        let setup = connection.setup();
        let (first, last) = (setup.min_keycode, setup.max_keycode);
        let symbols = connection
            .get_keyboard_mapping(first, last - first + 1)?
            .reply()?;
        let modifiers = connection.get_modifier_mapping()?.reply()?;
        let each = usize::from(modifiers.keycodes_per_modifier());
        Ok(Self::of(&modifiers.keycodes, each, |keycode| {
            let at = usize::from(keycode.saturating_sub(first));
            let symbols = symbols
                .keysyms
                .chunks_exact(symbols.keysyms_per_keycode.max(1).into());
            symbols.into_iter().nth(at).unwrap_or_default()
        }))
    }

    /// `keycodes` has the ones of Shift first, then Lock, Control, and the five without
    /// a name of their own, `each` at a time.
    fn of<'a>(keycodes: &[u8], each: usize, symbols: impl Fn(u8) -> &'a [u32]) -> Self {
        let mut roles = Self::default();
        for (nth, keycodes) in keycodes.chunks_exact(each.max(1)).enumerate().skip(3) {
            let has = |wanted: &[u32]| {
                keycodes
                    .iter()
                    .filter(|&&keycode| keycode != 0)
                    .flat_map(|&keycode| symbols(keycode))
                    .any(|symbol| wanted.contains(symbol))
            };
            for (role, wanted) in [
                (&mut roles.alt, ALT),
                (&mut roles.meta, SUPER),
                (&mut roles.num_lock, NUM_LOCK),
            ] {
                if *role == 0 && has(wanted) {
                    *role = 1 << nth;
                }
            }
        }
        roles
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct Code {
    keycode: u8,
    modifiers: u16,
    /// Num Lock, where that is a modifier. It and Caps Lock make no difference.
    num_lock: u16,
}

impl Code {
    fn with_locks(self) -> impl Iterator<Item = ModMask> {
        let lock = u16::from(ModMask::LOCK);
        let num_lock = [0, self.num_lock];
        let count = if self.num_lock == 0 { 1 } else { 2 };
        num_lock
            .into_iter()
            .take(count)
            .flat_map(move |num_lock| [0, lock].map(|lock| num_lock | lock))
            .map(move |locks| ModMask::from(self.modifiers | locks))
    }

    fn matches(self, keycode: u8, state: u16) -> bool {
        let locks = self.num_lock | u16::from(ModMask::LOCK);
        keycode == self.keycode && state & 0xff & !locks == self.modifiers
    }
}

struct Grabs {
    connection: Arc<RustConnection>,
    root: Window,
    roles: Roles,
    /// With the request that made it ours: what the server sent before that was
    /// pressed for another one.
    taken: HashMap<u32, (Code, SequenceNumber)>,
}

impl Grabs {
    fn meant_by(&self, keycode: u8, state: u16, sequence: SequenceNumber) -> Option<u32> {
        self.taken
            .iter()
            .find(|(_, (code, since))| code.matches(keycode, state) && sequence >= *since)
            .map(|(&number, _)| number)
    }

    fn is_of_the_server(&self, code: Code) -> Result<bool, ReplyError> {
        let both = u16::from(ModMask::CONTROL) | self.roles.alt;
        if code.modifiers & (both | u16::from(ModMask::SHIFT)) != both {
            return Ok(false);
        }
        let asked = self.connection.get_keyboard_mapping(code.keycode, 1)?;
        let symbols = asked.reply()?.keysyms;
        let is_kept = |symbol| OF_THE_SERVER.iter().any(|kept| kept.contains(symbol));
        Ok(symbols.iter().any(is_kept))
    }

    fn grab(&self, code: Code) -> Result<SequenceNumber, ReplyError> {
        let connection = &*self.connection;
        let asked = code
            .with_locks()
            .map(|modifiers| {
                connection.grab_key(
                    false,
                    self.root,
                    modifiers,
                    code.keycode,
                    GrabMode::ASYNC,
                    GrabMode::ASYNC,
                )
            })
            .collect::<Result<Vec<_>, _>>()?;
        let since = asked.first().map_or(0, |first| first.sequence_number());
        let answers: Vec<_> = asked.into_iter().map(|asked| asked.check()).collect();
        if let Some(error) = answers.into_iter().find_map(Result::err) {
            self.let_go(code)?;
            return Err(error);
        }
        Ok(since)
    }

    /// Of one that is not ours the server takes no notice.
    fn let_go(&self, code: Code) -> Result<(), ReplyError> {
        for modifiers in code.with_locks() {
            self.connection
                .ungrab_key(code.keycode, self.root, modifiers)?
                .check()?;
        }
        Ok(())
    }
}

impl System for Grabs {
    type Code = Code;

    fn code(&self, key: &Key, modifiers: Modifiers) -> Option<Code> {
        let all = [
            (modifiers.control, u16::from(ModMask::CONTROL)),
            (modifiers.shift, u16::from(ModMask::SHIFT)),
            (modifiers.alt, self.roles.alt),
            (modifiers.meta, self.roles.meta),
        ];
        let mut mask = 0;
        for (_, modifier) in all.into_iter().filter(|(is_held, _)| *is_held) {
            if modifier == 0 {
                return None;
            }
            mask |= modifier;
        }
        Some(Code {
            keycode: key.linux.checked_add(OFFSET)?,
            modifiers: mask,
            num_lock: self.roles.num_lock,
        })
    }

    fn register(&mut self, number: u32, code: Code) -> Result<(), Refusal> {
        let grabbed = self
            .is_of_the_server(code)
            .and_then(|is_kept| (!is_kept).then(|| self.grab(code)).transpose());
        match grabbed {
            Ok(Some(since)) => {
                self.taken.insert(number, (code, since));
                Ok(())
            }
            Ok(None) => Err(ShortcutProblem::TakenBySystem.into()),
            Err(ReplyError::X11Error(error)) => Err(Refusal {
                problem: match error.error_kind {
                    ErrorKind::Access => ShortcutProblem::TakenByApp,
                    ErrorKind::Value => ShortcutProblem::KeyNotUsable,
                    _ => ShortcutProblem::Other,
                },
                os_code: Some(error.error_code.into()),
            }),
            Err(ReplyError::ConnectionError(_)) => Err(ShortcutProblem::DesktopUnsupported.into()),
        }
    }

    fn unregister(&mut self, number: u32) -> Result<(), Failure> {
        let Some(&(code, _)) = self.taken.get(&number) else {
            return Ok(());
        };
        self.let_go(code)
            .map_err(|error| Failure::closed("shortcuts.unregister").with_detail(error))?;
        self.taken.remove(&number);
        Ok(())
    }

    fn objection(&self, _: &Key, _: Modifiers) -> Option<ShortcutProblem> {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SHIFT: u16 = 1;
    const LOCK: u16 = 2;
    const CONTROL: u16 = 4;

    #[test]
    fn the_layout_says_which_modifier_is_which() {
        let symbols = |keycode: u8| -> &[u32] {
            match keycode {
                64 => &[0xffe9, 0xffe7],
                133 => &[0xffeb],
                77 => &[0xff7f],
                _ => &[],
            }
        };
        let usual = [50, 0, 66, 0, 37, 0, 64, 0, 77, 0, 0, 0, 133, 0, 92, 0];
        let roles = Roles::of(&usual, 2, symbols);
        assert_eq!(
            (roles.alt, roles.num_lock, roles.meta),
            (1 << 3, 1 << 4, 1 << 6)
        );
        let other = [50, 66, 37, 133, 64, 0, 0, 0];
        let roles = Roles::of(&other, 1, symbols);
        assert_eq!((roles.alt, roles.num_lock, roles.meta), (1 << 4, 0, 1 << 3));
        assert_eq!(Roles::of(&[], 0, symbols), Roles::default());
    }

    #[test]
    fn the_locks_make_no_difference() {
        let code = Code {
            keycode: 55,
            modifiers: CONTROL | 1 << 3,
            num_lock: 1 << 4,
        };
        let asked: Vec<_> = code.with_locks().map(u16::from).collect();
        let bare = CONTROL | 1 << 3;
        assert_eq!(
            asked,
            [bare, bare | LOCK, bare | 1 << 4, bare | LOCK | 1 << 4]
        );
        for state in asked {
            assert!(code.matches(55, state));
            // The mouse buttons and the layout in use are in the same number.
            assert!(code.matches(55, state | 1 << 8 | 1 << 13));
            assert!(!code.matches(55, state | SHIFT));
            assert!(!code.matches(54, state));
        }
        let without = Code {
            num_lock: 0,
            ..code
        };
        assert_eq!(without.with_locks().count(), 2);
    }
}
