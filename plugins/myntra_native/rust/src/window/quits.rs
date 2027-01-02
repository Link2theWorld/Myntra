//! Who asked Myntra to leave, and what came of it.

use crate::api::window::QuitReason;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Quit {
    pub ticket: u32,
    pub reason: QuitReason,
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
