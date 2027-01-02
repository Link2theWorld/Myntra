//! The watcher: the same program, started without an interface, that sleeps until the
//! Myntra it was started by is gone.

use std::time::{Duration, SystemTime, UNIX_EPOCH};

use super::keeper::{Around, Keeper, Next};
use super::process::Process;
use super::record::Shelf;
use super::system::System;
use super::words::Answer;
use crate::base::Failure;

/// What the watcher needs besides the settings.
pub trait Stage {
    /// Sleeps until the process is gone.
    fn wait(&mut self, process: &Process) -> Result<(), Failure>;
    /// The user is logging out or the computer is shutting down.
    fn is_session_over(&mut self) -> bool;
    fn open_again(&mut self) -> Result<Process, Failure>;
    fn ask(&mut self) -> Option<Answer>;
    /// In seconds since 1970.
    fn now(&self) -> u64;
    fn pause(&mut self, time: Duration);
}

/// Gives the exit code.
pub fn watch<S: System, K: Shelf, A: Around>(
    keeper: &mut Keeper<S, K, A>,
    stage: &mut impl Stage,
    mut process: Process,
) -> i32 {
    loop {
        if let Err(failure) = stage.wait(&process) {
            log::error!("the watcher cannot wait: {failure}");
            return 1;
        }
        if stage.is_session_over() {
            return code(persist(stage, |_| keeper.let_go()));
        }
        let mut next = persist(stage, |now| keeper.take_stock(now));
        process = loop {
            let opened = match next {
                Some(Next::Nothing | Next::Finish) => return 0,
                None => return 1,
                Some(Next::Reopen) => stage.open_again(),
                Some(Next::Ask) => match stage.ask() {
                    Some(Answer::OpenAgain) => match persist(stage, |now| keeper.try_again(now)) {
                        Some(true) => stage.open_again(),
                        gone => return code(gone),
                    },
                    Some(Answer::GoOnline) => {
                        return code(persist(stage, |_| keeper.let_go()));
                    }
                    // Without an answer it stays blocked.
                    None => return 1,
                },
            };
            match opened {
                Ok(process) => break process,
                Err(failure) => {
                    log::error!("Myntra cannot be opened again: {failure}");
                    next = Some(Next::Ask);
                }
            }
        };
    }
}

fn code<T>(outcome: Option<T>) -> i32 {
    i32::from(outcome.is_none())
}

/// Nobody comes after the watcher, so it does not give up at the first failure.
fn persist<T>(
    stage: &mut impl Stage,
    mut work: impl FnMut(u64) -> Result<T, Failure>,
) -> Option<T> {
    for pause in [0, 200, 1000, 4000] {
        if pause > 0 {
            stage.pause(Duration::from_millis(pause));
        }
        match work(stage.now()) {
            Ok(result) => return Some(result),
            Err(failure) => log::error!("the watcher has to try again: {failure}"),
        }
    }
    None
}

pub struct Here {
    pub title: &'static str,
}

impl Stage for Here {
    fn wait(&mut self, process: &Process) -> Result<(), Failure> {
        process.wait()
    }

    fn is_session_over(&mut self) -> bool {
        super::here::is_session_over()
    }

    fn open_again(&mut self) -> Result<Process, Failure> {
        super::here::open_again(&[super::AFTER_CRASH])
    }

    fn ask(&mut self) -> Option<Answer> {
        let words = super::words::Words::in_language(&super::here::language());
        super::here::ask(self.title, words)
    }

    fn now(&self) -> u64 {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_or(0, |time| time.as_secs())
    }

    fn pause(&mut self, time: Duration) {
        std::thread::sleep(time);
    }
}
