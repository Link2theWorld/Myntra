//! Who asked Myntra to leave, and what came of it.

use crate::api::window::QuitReason;
use crate::wiring::Farewell;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Quit {
    pub ticket: u32,
    pub reason: QuitReason,
}

/// What is settled by the question alone. Until the user agrees, Myntra goes on as if
/// nobody had asked.
pub fn once_asked(reason: QuitReason) -> Option<Farewell> {
    match reason {
        QuitReason::User => None,
        _ => once_agreed(reason),
    }
}

/// Nothing at the end of a session on Windows, which somebody may still call off without
/// a word.
pub fn once_agreed(reason: QuitReason) -> Option<Farewell> {
    match reason {
        QuitReason::Session if cfg!(windows) => None,
        QuitReason::Installer => Some(Farewell::Update),
        QuitReason::User | QuitReason::Session | QuitReason::Signal => Some(Farewell::Quit),
    }
}

/// Every request that the interface has not answered yet.
#[derive(Debug, Default)]
pub struct Quits {
    last: u32,
    open: Vec<Quit>,
}

impl Quits {
    pub const fn new() -> Self {
        Self {
            last: 0,
            open: Vec::new(),
        }
    }

    /// `None` while the same request still waits for its answer.
    pub fn ask(&mut self, reason: QuitReason) -> Option<Quit> {
        if self.open.iter().any(|quit| quit.reason == reason) {
            return None;
        }
        self.last += 1;
        let quit = Quit {
            ticket: self.last,
            reason,
        };
        self.open.push(quit);
        Some(quit)
    }

    /// Only the first answer finds its request.
    pub fn answer(&mut self, ticket: u32) -> Option<QuitReason> {
        let at = self.open.iter().position(|quit| quit.ticket == ticket)?;
        Some(self.open.remove(at).reason)
    }

    pub fn is_open(&self, ticket: u32) -> bool {
        self.open.iter().any(|quit| quit.ticket == ticket)
    }

    pub fn open(&self) -> &[Quit] {
        &self.open
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_same_request_waits_for_one_answer() {
        let mut quits = Quits::new();
        let first = quits.ask(QuitReason::User).unwrap();
        assert_eq!(quits.ask(QuitReason::User), None);
        assert_eq!(quits.answer(first.ticket), Some(QuitReason::User));
        assert_eq!(quits.answer(first.ticket), None);
        assert!(quits.ask(QuitReason::User).unwrap().ticket > first.ticket);
    }

    #[test]
    fn a_question_to_the_user_settles_nothing_and_an_installer_keeps_the_proxy() {
        assert_eq!(once_asked(QuitReason::User), None);
        assert_eq!(once_agreed(QuitReason::User), Some(Farewell::Quit));
        for settled in [once_asked, once_agreed] {
            assert_eq!(settled(QuitReason::Signal), Some(Farewell::Quit));
            assert_eq!(settled(QuitReason::Installer), Some(Farewell::Update));
            let quits = (!cfg!(windows)).then_some(Farewell::Quit);
            assert_eq!(settled(QuitReason::Session), quits);
        }
    }

    #[test]
    fn a_shutdown_is_asked_while_the_user_still_thinks() {
        let mut quits = Quits::new();
        let user = quits.ask(QuitReason::User).unwrap();
        let session = quits.ask(QuitReason::Session).unwrap();
        assert_eq!(quits.open(), [user, session]);
        assert_eq!(quits.answer(session.ticket), Some(QuitReason::Session));
        assert!(quits.is_open(user.ticket));
        assert!(!quits.is_open(session.ticket));
    }
}
