//! A system that is stuck may not take Myntra along.

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender, channel};
use std::thread;
use std::time::{Duration, Instant};

use super::system::{Change, Place, Settings, System};
use crate::base::{Failure, FailureKind};

const PATIENCE: Duration = Duration::from_secs(2);

type Work<S> = Box<dyn FnOnce(&mut S) + Send>;

/// Gives up on a call that takes too long. All of them run on one thread and in order,
/// so a take-over that got stuck cannot come through after what put it back.
pub struct Patient<S> {
    work: Sender<Work<S>>,
    until: Option<Instant>,
    patience: Duration,
}

impl<S: System + Send + 'static> Patient<S> {
    pub fn new(system: S) -> Result<Self, Failure> {
        Self::with_patience(system, PATIENCE)
    }

    fn with_patience(system: S, patience: Duration) -> Result<Self, Failure> {
        let (work, arriving) = channel();
        thread::Builder::new()
            .name("myntra-proxy".to_owned())
            .spawn(move || run(system, &arriving))
            .map_err(|error| Failure::from_io("proxy.thread", &error))?;
        Ok(Self {
            work,
            until: None,
            patience,
        })
    }

    fn call<T: Send + 'static>(
        &self,
        work: impl FnOnce(&mut S) -> Result<T, Failure> + Send + 'static,
    ) -> Result<T, Failure> {
        let (answer, answered) = channel();
        let is_given_up = Arc::new(AtomicBool::new(false));
        let given_up = is_given_up.clone();
        let lost = || Failure::closed("proxy.lost");
        self.work
            .send(Box::new(move |system| {
                if !given_up.load(Ordering::SeqCst) {
                    let _ = answer.send(work(system));
                }
            }))
            .map_err(|_| lost())?;
        let left = self.until.map_or(self.patience, |until| {
            until
                .saturating_duration_since(Instant::now())
                .min(self.patience)
        });
        answered.recv_timeout(left).unwrap_or_else(|error| {
            is_given_up.store(true, Ordering::SeqCst);
            Err(match error {
                RecvTimeoutError::Timeout => Failure::new(FailureKind::TimedOut, "proxy.timed-out"),
                RecvTimeoutError::Disconnected => lost(),
            })
        })
    }
}

fn run<S>(mut system: S, arriving: &Receiver<Work<S>>) {
    while let Ok(work) = arriving.recv() {
        let _ = catch_unwind(AssertUnwindSafe(|| work(&mut system)));
    }
}

impl<S: System + Send + 'static> System for Patient<S> {
    fn places(&mut self) -> Result<Vec<Place>, Failure> {
        self.call(S::places)
    }

    fn read(&mut self, place: &Place) -> Result<Option<Settings>, Failure> {
        let place = place.clone();
        self.call(move |system| system.read(&place))
    }

    fn write(&mut self, place: &Place, now: &Settings, then: &Settings) -> Result<(), Failure> {
        let (place, now, then) = (place.clone(), now.clone(), then.clone());
        self.call(move |system| system.write(&place, &now, &then))
    }

    fn write_all(&mut self, changes: &[Change]) -> Vec<Result<(), Failure>> {
        let all = changes.to_vec();
        self.call(move |system| Ok(system.write_all(&all)))
            .unwrap_or_else(|failure| vec![Err(failure); changes.len()])
    }

    fn finish(&mut self) -> Result<(), Failure> {
        self.call(S::finish)
    }

    fn hurry(&mut self, until: Option<Instant>) {
        self.until = until;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::proxy::layout::Layout;
    use std::sync::Mutex;

    /// Notes what was written, and is stuck with each of them until somebody lets it go.
    struct Stuck {
        done: Arc<Mutex<Vec<u64>>>,
        go: Receiver<()>,
    }

    impl System for Stuck {
        fn places(&mut self) -> Result<Vec<Place>, Failure> {
            panic!("no luck")
        }

        fn read(&mut self, _: &Place) -> Result<Option<Settings>, Failure> {
            Ok(None)
        }

        fn write(&mut self, _: &Place, _: &Settings, then: &Settings) -> Result<(), Failure> {
            self.go.recv().unwrap();
            self.done
                .lock()
                .unwrap()
                .push(then["number"].as_u64().unwrap());
            Ok(())
        }

        fn finish(&mut self) -> Result<(), Failure> {
            Ok(())
        }
    }

    #[test]
    fn what_is_stuck_is_given_up_and_nothing_overtakes_it() {
        let done = Arc::new(Mutex::new(Vec::new()));
        let (let_go, go) = channel();
        let stuck = Stuck {
            done: done.clone(),
            go,
        };
        let mut system = Patient::with_patience(stuck, Duration::from_millis(500)).unwrap();
        let place = Place {
            id: "a".to_owned(),
            name: "a".to_owned(),
            layout: Layout::Mac,
            is_unsure: false,
            is_copy: false,
        };
        let number = |number: u64| Settings::from([("number".to_owned(), number.into())]);
        let first = system.write(&place, &number(0), &number(1)).unwrap_err();
        assert_eq!(first.kind, FailureKind::TimedOut);
        // This one never got its turn, so it must not come through later either.
        let second = system.write(&place, &number(1), &number(2)).unwrap_err();
        assert_eq!(second.kind, FailureKind::TimedOut);
        assert!(done.lock().unwrap().is_empty());
        let_go.send(()).unwrap();
        let_go.send(()).unwrap();
        system.write(&place, &number(1), &number(3)).unwrap();
        assert_eq!(*done.lock().unwrap(), [1, 3]);

        system.hurry(Some(Instant::now()));
        assert!(system.write(&place, &number(3), &number(4)).is_err());
        let_go.send(()).unwrap();
        system.hurry(None);
        assert_eq!(system.places().unwrap_err().code, "proxy.lost");
        assert_eq!(system.read(&place), Ok(None));
    }
}
