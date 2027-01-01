use std::collections::VecDeque;
use std::ptr::null_mut;
use std::sync::{Mutex, OnceLock, PoisonError};

use windows_sys::Win32::Foundation::{HWND, LPARAM, LRESULT, WPARAM};
use windows_sys::Win32::System::Threading::GetCurrentThreadId;
use windows_sys::Win32::UI::WindowsAndMessaging::{
    DefWindowProcW, GUI_INMENUMODE, GUI_INMOVESIZE, GUI_POPUPMENUMODE, GUI_SYSTEMMENUMODE,
    GUITHREADINFO, GetGUIThreadInfo, HWND_MESSAGE, KillTimer, PostMessageW, SetTimer, WM_APP,
    WM_TIMER,
};

use super::{When, Work};
use crate::base::{Failure, FailureKind, win};

const RUN_ONE: u32 = WM_APP;
const NESTED_TIMER: usize = 1;
const NESTED_RETRY_MS: u32 = 15;

/// The address of the window every task is posted to. A window of ours rather than a
/// thread message: a nested loop of the system throws thread messages away.
static WINDOW: OnceLock<usize> = OnceLock::new();
static TASKS: Mutex<VecDeque<(When, Work)>> = Mutex::new(VecDeque::new());

pub(super) fn prepare() -> Result<(), Failure> {
    if WINDOW.get().is_none() {
        let window = win::create_window("MyntraNativeMain", HWND_MESSAGE, Some(receive))?;
        WINDOW.get_or_init(|| window as usize);
    }
    Ok(())
}

pub(super) fn post(when: When, work: Work) -> Result<(), Failure> {
    let window = *WINDOW
        .get()
        .ok_or_else(|| Failure::new(FailureKind::NotReady, "main.not-claimed"))?;
    tasks().push_back((when, work));
    // SAFETY: a window that is gone makes the call fail, nothing worse.
    if unsafe { PostMessageW(window as HWND, RUN_ONE, 0, 0) } == 0 {
        return Err(Failure::last_os("main.gone"));
    }
    Ok(())
}

fn tasks() -> std::sync::MutexGuard<'static, VecDeque<(When, Work)>> {
    TASKS.lock().unwrap_or_else(PoisonError::into_inner)
}

/// The next task whose time it is, and whether one has to wait for a nested loop.
fn next(nested: bool) -> (Option<Work>, bool) {
    let mut tasks = tasks();
    let ready = tasks
        .iter()
        .position(|(when, _)| !nested || *when == When::Promptly);
    let work = ready
        .and_then(|index| tasks.remove(index))
        .map(|(_, work)| work);
    (work, nested && !tasks.is_empty())
}

unsafe extern "system" fn receive(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match message {
        RUN_ONE => {
            let (work, must_wait) = next(is_nested());
            if must_wait {
                // SAFETY: the window is the one this message came to, so it is alive.
                unsafe { SetTimer(window, NESTED_TIMER, NESTED_RETRY_MS, None) };
            }
            if let Some(work) = work {
                super::guarded(work);
            }
            0
        }
        WM_TIMER if wparam == NESTED_TIMER => {
            if !is_nested() {
                let waited = tasks().len();
                // SAFETY: as above.
                unsafe { KillTimer(window, NESTED_TIMER) };
                for _ in 0..waited {
                    // SAFETY: as above.
                    unsafe { PostMessageW(window, RUN_ONE, 0, 0) };
                }
            }
            0
        }
        // SAFETY: the arguments are passed on as they came.
        _ => unsafe { DefWindowProcW(window, message, wparam, lparam) },
    }
}

fn is_nested() -> bool {
    let mut info = GUITHREADINFO {
        cbSize: size_of::<GUITHREADINFO>() as u32,
        hwndActive: null_mut(),
        ..Default::default()
    };
    // SAFETY: the structure says its own size, and outlives the call.
    let known = unsafe { GetGUIThreadInfo(GetCurrentThreadId(), &mut info) } != 0;
    let nested = GUI_INMOVESIZE | GUI_INMENUMODE | GUI_POPUPMENUMODE | GUI_SYSTEMMENUMODE;
    known && info.flags & nested != 0
}
