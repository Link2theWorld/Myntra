//! One thread with one hidden window for everything Windows only tells a window:
//! hotkeys, a second start, the end of the session, sleep. It is a window on the
//! desktop, because one that only takes messages hears no broadcast.
//!
//! The first use starts it. A block registers the messages it wants and never
//! makes a window of its own.

use std::collections::VecDeque;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, OnceLock, PoisonError, mpsc};
use std::thread;

use windows_sys::Win32::Foundation::{HWND, LPARAM, LRESULT, WPARAM};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    DefWindowProcW, DispatchMessageW, GetMessageW, MSG, PostMessageW, SetWindowTextW,
    TranslateMessage, WM_APP,
};

use super::{Failure, FailureKind, win};

pub const CLASS: &str = "MyntraNativeMessages";

/// The blocks number their own messages from `WM_APP` up to here.
const RUN: u32 = WM_APP + 0x3fff;

type Work = Box<dyn FnOnce(HWND) + Send>;
type Handler = Arc<dyn Fn(&Message) -> Option<isize> + Send + Sync>;

#[derive(Clone, Copy, Debug)]
pub struct Message {
    pub id: u32,
    pub wparam: usize,
    pub lparam: isize,
}

struct Registration {
    number: u64,
    ids: Vec<u32>,
    handler: Handler,
}

static WINDOW: OnceLock<Result<usize, Failure>> = OnceLock::new();
static REGISTERED: Mutex<Vec<Registration>> = Mutex::new(Vec::new());
static WORK: Mutex<VecDeque<Work>> = Mutex::new(VecDeque::new());

/// Dropping it stops the messages.
#[must_use]
pub struct Subscription(u64);

impl Drop for Subscription {
    fn drop(&mut self) {
        locked(&REGISTERED).retain(|registration| registration.number != self.0);
    }
}

/// `handler` runs on the thread of the window and has to be quick about it. All the
/// handlers of a message run; the first answer is the one the system gets, and
/// without any it gets the usual one.
pub fn listen(
    ids: &[u32],
    handler: impl Fn(&Message) -> Option<isize> + Send + Sync + 'static,
) -> Result<Subscription, Failure> {
    static NUMBERS: AtomicU64 = AtomicU64::new(0);
    window()?;
    let number = NUMBERS.fetch_add(1, Ordering::Relaxed);
    locked(&REGISTERED).push(Registration {
        number,
        ids: ids.to_vec(),
        handler: Arc::new(handler),
    });
    Ok(Subscription(number))
}

/// For what belongs to the thread or to the window, `RegisterHotKey` for one.
pub fn post(work: impl FnOnce(HWND) + Send + 'static) -> Result<(), Failure> {
    let window = window()?;
    locked(&WORK).push_back(Box::new(work));
    // SAFETY: a window that is gone makes the call fail, nothing worse.
    if unsafe { PostMessageW(window as HWND, RUN, 0, 0) } == 0 {
        return Err(Failure::last_os("messages.gone"));
    }
    Ok(())
}

pub async fn call<T: Send + 'static>(
    work: impl FnOnce(HWND) -> Result<T, Failure> + Send + 'static,
) -> Result<T, Failure> {
    let (done, result) = tokio::sync::oneshot::channel();
    post(move |window| {
        let _ = done.send(work(window));
    })?;
    result
        .await
        .unwrap_or_else(|_| Err(Failure::closed("messages.gone")))
}

/// A second start finds the window by [`CLASS`] and this.
pub fn set_title(title: &str) -> Result<(), Failure> {
    let window = window()?;
    let title = win::wide(title);
    // SAFETY: the title is nul-terminated and outlives the call.
    if unsafe { SetWindowTextW(window as HWND, title.as_ptr()) } == 0 {
        return Err(Failure::last_os("messages.title"));
    }
    Ok(())
}

/// The window's address; a handle is a pointer, and a pointer cannot change threads.
pub fn window() -> Result<usize, Failure> {
    WINDOW.get_or_init(start).clone()
}

fn start() -> Result<usize, Failure> {
    let (ready, started) = mpsc::channel();
    thread::Builder::new()
        .name("myntra-messages".to_owned())
        .spawn(move || {
            let window = win::create_window(CLASS, std::ptr::null_mut(), Some(receive));
            let _ = ready.send(window.map(|window| window as usize));
            pump();
        })
        .map_err(|error| Failure::from_io("messages.thread", &error))?;
    started
        .recv()
        .unwrap_or_else(|_| Err(Failure::new(FailureKind::Other, "messages.thread")))
}

fn pump() {
    let mut message = MSG::default();
    // SAFETY: the structure outlives the calls, and the window belongs to this thread.
    unsafe {
        while GetMessageW(&mut message, std::ptr::null_mut(), 0, 0) > 0 {
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
}

unsafe extern "system" fn receive(
    window: HWND,
    id: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    if id == RUN {
        let work = locked(&WORK).pop_front();
        if let Some(work) = work {
            let work = std::panic::AssertUnwindSafe(|| work(window));
            if std::panic::catch_unwind(work).is_err() {
                log::error!("work on the message thread panicked");
            }
        }
        return 0;
    }
    let message = Message { id, wparam, lparam };
    let handlers: Vec<Handler> = locked(&REGISTERED)
        .iter()
        .filter(|registration| registration.ids.contains(&id))
        .map(|registration| registration.handler.clone())
        .collect();
    let mut answer = None;
    for handler in handlers {
        let given = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| handler(&message)));
        match given {
            Ok(given) => answer = answer.or(given),
            Err(_) => log::error!("a handler of message {id:#x} panicked"),
        }
    }
    match answer {
        Some(answer) => answer,
        // SAFETY: the arguments are passed on as they came.
        None => unsafe { DefWindowProcW(window, id, wparam, lparam) },
    }
}

fn locked<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::base::background::block_on;
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        FindWindowW, SendMessageW, WM_POWERBROADCAST,
    };

    fn send(id: u32, lparam: isize) -> isize {
        // SAFETY: a plain message to a window of this process.
        unsafe { SendMessageW(window().unwrap() as HWND, id, 0, lparam) }
    }

    #[test]
    fn a_block_hears_its_own_messages_until_it_lets_go() {
        let heard = Arc::new(Mutex::new(Vec::new()));
        let into = heard.clone();
        let subscription = listen(&[WM_APP + 1], move |message| {
            into.lock().unwrap().push(message.lparam);
            Some(7)
        })
        .unwrap();
        assert_eq!(send(WM_APP + 1, 5), 7);
        assert_eq!(send(WM_APP + 2, 6), 0);
        drop(subscription);
        assert_eq!(send(WM_APP + 1, 8), 0);
        assert_eq!(*heard.lock().unwrap(), [5]);
    }

    #[test]
    fn every_block_hears_a_message_and_the_first_answer_counts() {
        let count = Arc::new(AtomicU64::new(0));
        let hear = |answer: Option<isize>| {
            let count = count.clone();
            listen(&[WM_POWERBROADCAST], move |_| {
                count.fetch_add(1, Ordering::SeqCst);
                answer
            })
            .unwrap()
        };
        let _subscriptions = [hear(None), hear(Some(3)), hear(Some(4))];
        assert_eq!(send(WM_POWERBROADCAST, 0), 3);
        assert_eq!(count.load(Ordering::SeqCst), 3);
    }

    #[test]
    fn work_runs_in_order_on_the_thread_of_the_window() {
        let first = block_on(call(|_| Ok(thread::current().id()))).unwrap();
        let second = block_on(call(|_| Ok(thread::current().id()))).unwrap();
        assert_eq!(first, second);
        assert_ne!(first, thread::current().id());
        let panicked = block_on(call::<()>(|_| panic!("no luck"))).unwrap_err();
        assert_eq!(panicked.code, "messages.gone");
        assert!(block_on(call(|_| Ok(()))).is_ok());
    }

    #[test]
    fn a_second_start_can_find_the_window() {
        let title = format!("MyntraNativeTest-{}", std::process::id());
        set_title(&title).unwrap();
        let (class, title) = (win::wide(CLASS), win::wide(&title));
        // SAFETY: both strings are nul-terminated and outlive the call.
        let found = unsafe { FindWindowW(class.as_ptr(), title.as_ptr()) };
        assert_eq!(found as usize, window().unwrap());
    }
}
