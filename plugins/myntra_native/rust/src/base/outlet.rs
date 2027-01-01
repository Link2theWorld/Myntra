use std::collections::VecDeque;
use std::sync::{Mutex, MutexGuard, PoisonError};

/// What becomes of an event that nobody is listening for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Unheard {
    Dropped,
    /// Kept in order for whoever listens next, the oldest going first past the limit.
    Kept(usize),
}

/// False once nobody is there to hear it.
type Sink<T> = Box<dyn Fn(T) -> bool + Send>;

/// Where a block's events leave for the interface, in the order they happened.
/// Whoever listens last is the one who hears; a hot restart listens again.
pub struct Outlet<T> {
    unheard: Unheard,
    inner: Mutex<Inner<T>>,
}

struct Inner<T> {
    sink: Option<Sink<T>>,
    waiting: VecDeque<T>,
}

impl<T: Clone> Outlet<T> {
    pub const fn new(unheard: Unheard) -> Self {
        Self {
            unheard,
            inner: Mutex::new(Inner {
                sink: None,
                waiting: VecDeque::new(),
            }),
        }
    }

    /// `first` is how things stand now, and goes out ahead of everything else.
    pub fn listen(
        &self,
        first: impl IntoIterator<Item = T>,
        sink: impl Fn(T) -> bool + Send + 'static,
    ) {
        let mut inner = self.lock();
        for event in first {
            sink(event);
        }
        while let Some(event) = inner.waiting.front().cloned() {
            if !sink(event) {
                return;
            }
            inner.waiting.pop_front();
        }
        inner.sink = Some(Box::new(sink));
    }

    /// The sink runs under the lock, so it may only hand the event on.
    pub fn emit(&self, event: T) {
        let mut inner = self.lock();
        let spare = matches!(self.unheard, Unheard::Kept(_)).then(|| event.clone());
        if inner.sink.as_ref().is_some_and(|sink| sink(event)) {
            return;
        }
        inner.sink = None;
        if let (Unheard::Kept(limit), Some(event)) = (self.unheard, spare) {
            if inner.waiting.len() >= limit {
                inner.waiting.pop_front();
            }
            inner.waiting.push_back(event);
        }
    }

    fn lock(&self) -> MutexGuard<'_, Inner<T>> {
        self.inner.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;
    use std::sync::atomic::{AtomicBool, Ordering};

    fn recorder() -> (Arc<Mutex<Vec<u32>>>, Arc<AtomicBool>) {
        (Arc::default(), Arc::new(AtomicBool::new(true)))
    }

    fn listen(outlet: &Outlet<u32>, first: &[u32]) -> (Arc<Mutex<Vec<u32>>>, Arc<AtomicBool>) {
        let (heard, open) = recorder();
        let (into, still) = (heard.clone(), open.clone());
        outlet.listen(first.to_vec(), move |event| {
            let open = still.load(Ordering::SeqCst);
            if open {
                into.lock().unwrap().push(event);
            }
            open
        });
        (heard, open)
    }

    #[test]
    fn the_present_state_goes_first_then_what_waited_then_what_follows() {
        let outlet = Outlet::new(Unheard::Kept(8));
        outlet.emit(1);
        outlet.emit(2);
        let (heard, _) = listen(&outlet, &[9]);
        outlet.emit(3);
        assert_eq!(*heard.lock().unwrap(), [9, 1, 2, 3]);
    }

    #[test]
    fn dropped_events_do_not_wait() {
        let outlet = Outlet::new(Unheard::Dropped);
        outlet.emit(1);
        let (heard, _) = listen(&outlet, &[]);
        outlet.emit(2);
        assert_eq!(*heard.lock().unwrap(), [2]);
    }

    #[test]
    fn the_last_listener_takes_over() {
        let outlet = Outlet::new(Unheard::Kept(8));
        let (before, _) = listen(&outlet, &[]);
        outlet.emit(1);
        let (after, _) = listen(&outlet, &[7]);
        outlet.emit(2);
        assert_eq!(*before.lock().unwrap(), [1]);
        assert_eq!(*after.lock().unwrap(), [7, 2]);
    }

    #[test]
    fn an_event_a_closed_listener_missed_waits_for_the_next() {
        let outlet = Outlet::new(Unheard::Kept(2));
        let (_, open) = listen(&outlet, &[]);
        open.store(false, Ordering::SeqCst);
        for event in 1..=3 {
            outlet.emit(event);
        }
        let (heard, _) = listen(&outlet, &[]);
        assert_eq!(*heard.lock().unwrap(), [2, 3]);
    }
}
