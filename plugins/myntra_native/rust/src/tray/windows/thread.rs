use std::cell::RefCell;
use std::collections::VecDeque;
use std::ptr::null_mut;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use tokio::sync::oneshot;
use tokio::time::Instant;
use windows_sys::Win32::Foundation::{ERROR_TIMEOUT, HWND, LPARAM, LRESULT, WPARAM};
use windows_sys::Win32::UI::Input::KeyboardAndMouse::GetDoubleClickTime;
use windows_sys::Win32::UI::Shell::{
    NIF_ICON, NIF_MESSAGE, NIF_SHOWTIP, NIF_TIP, NIM_ADD, NIM_DELETE, NIM_MODIFY, NIM_SETVERSION,
    NIN_SELECT, NINF_KEY, NOTIFY_ICON_MESSAGE, NOTIFYICON_VERSION_4, NOTIFYICONDATAW,
    Shell_NotifyIconW,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    ChangeWindowMessageFilterEx, DefWindowProcW, DestroyWindow, DispatchMessageW, EndMenu,
    GetMessageW, KillTimer, MSG, MSGFLT_ALLOW, PBT_APMRESUMEAUTOMATIC, PostMessageW,
    PostQuitMessage, RegisterWindowMessageW, SetTimer, TranslateMessage, WM_APP, WM_CLOSE,
    WM_CONTEXTMENU, WM_DESTROY, WM_DISPLAYCHANGE, WM_DPICHANGED, WM_POWERBROADCAST,
    WM_SETTINGCHANGE, WM_TIMER,
};

use super::super::engine::Desk;
use super::super::rules::{Clicks, cut};
use super::icon::Icon;
use super::{dark, menu};
use crate::api::common::Failure;
use crate::base::win;

const CLASS: &str = "MyntraNativeTray";
const RUN: u32 = WM_APP;
const FROM_ICON: u32 = WM_APP + 1;
/// Windows keeps whether the user wants to see it under this and the program's path.
const ICON: u32 = 1;
const SCALE_TIMER: usize = 1;
/// The taskbar moves only after everybody has heard that the screens have changed.
const SCALE_DELAY: Duration = Duration::from_millis(500);

type Work = Box<dyn FnOnce(&mut Tray) + Send>;
type Queue = Arc<Mutex<VecDeque<Work>>>;

pub struct Thread {
    window: usize,
    queue: Queue,
}

pub struct Tray {
    desk: Arc<Desk>,
    queue: Queue,
    window: HWND,
    icon: Option<Arc<Icon>>,
    knows_version: bool,
    clicks: Clicks,
    taskbar_created: u32,
}

thread_local! {
    static TRAY: RefCell<Option<Tray>> = const { RefCell::new(None) };
}

impl Thread {
    pub async fn start(desk: Arc<Desk>) -> Result<Self, Failure> {
        let (ready, started) = oneshot::channel();
        std::thread::Builder::new()
            .name("myntra-tray".to_owned())
            .spawn(move || match Tray::new(desk) {
                Ok(tray) => {
                    let thread = Self {
                        window: tray.window as usize,
                        queue: tray.queue.clone(),
                    };
                    TRAY.set(Some(tray));
                    let _ = ready.send(Ok(thread));
                    pump();
                }
                Err(failure) => {
                    let _ = ready.send(Err(failure));
                }
            })
            .map_err(|error| Failure::from_io("tray.thread", &error))?;
        started
            .await
            .unwrap_or_else(|_| Err(Failure::closed("tray.thread")))
    }

    pub async fn call<T: Send + 'static>(
        &self,
        work: impl FnOnce(&mut Tray) -> Result<T, Failure> + Send + 'static,
    ) -> Result<T, Failure> {
        let (done, result) = oneshot::channel();
        lock(&self.queue).push_back(Box::new(move |tray| {
            let _ = done.send(work(tray));
        }));
        // SAFETY: a window that is gone makes the call fail, nothing worse.
        if unsafe { PostMessageW(self.window as HWND, RUN, 0, 0) } == 0 {
            return Err(Failure::last_os("tray.thread"));
        }
        result
            .await
            .unwrap_or_else(|_| Err(Failure::closed("tray.thread")))
    }
}

impl Tray {
    fn new(desk: Arc<Desk>) -> Result<Self, Failure> {
        let window = win::create_window(CLASS, null_mut(), Some(receive))?;
        let name = win::wide("TaskbarCreated");
        // SAFETY: the name is nul-terminated, and the window is the one just made. The
        // filter would keep the message from a program that runs as administrator.
        let taskbar_created = unsafe {
            let message = RegisterWindowMessageW(name.as_ptr());
            ChangeWindowMessageFilterEx(window, message, MSGFLT_ALLOW, null_mut());
            message
        };
        dark::follow_the_system();
        Ok(Self {
            desk,
            queue: Queue::default(),
            window,
            icon: None,
            knows_version: false,
            clicks: Clicks::default(),
            taskbar_created,
        })
    }

    pub fn show(&mut self, icon: Arc<Icon>, label: &str) -> Result<(), Failure> {
        let mut data = self.data();
        data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
        data.uCallbackMessage = FROM_ICON;
        data.hIcon = icon.handle();
        let room = data.szTip.len() - 1;
        for (unit, letter) in data.szTip.iter_mut().zip(cut(label, room).encode_utf16()) {
            *unit = letter;
        }
        // An attempt that ran out of time may have got there all the same, and adding
        // it again would make two.
        if let Err(failure) = tell(NIM_MODIFY, &data) {
            if failure.os_code == Some(ERROR_TIMEOUT as i32) {
                return Err(failure);
            }
            self.knows_version = false;
            tell(NIM_ADD, &data)?;
        }
        if !self.knows_version {
            data.Anonymous.uVersion = NOTIFYICON_VERSION_4;
            tell(NIM_SETVERSION, &data)?;
            self.knows_version = true;
        }
        self.icon = Some(icon);
        Ok(())
    }

    /// The icon would stay behind without its program until the mouse comes by.
    pub fn remove(&mut self) -> bool {
        // SAFETY: a menu that is open belongs to this thread.
        unsafe { EndMenu() };
        let gone = match tell(NIM_DELETE, &self.data()) {
            Ok(()) => true,
            Err(failure) => failure.os_code != Some(ERROR_TIMEOUT as i32),
        };
        // SAFETY: the window is ours.
        unsafe { PostMessageW(self.window, WM_CLOSE, 0, 0) };
        gone
    }

    fn data(&self) -> NOTIFYICONDATAW {
        NOTIFYICONDATAW {
            cbSize: size_of::<NOTIFYICONDATAW>() as u32,
            hWnd: self.window,
            uID: ICON,
            ..Default::default()
        }
    }
}

fn tell(message: NOTIFY_ICON_MESSAGE, data: &NOTIFYICONDATAW) -> Result<(), Failure> {
    // SAFETY: the structure says its own size, and outlives the call.
    if unsafe { Shell_NotifyIconW(message, data) } == 0 {
        return Err(Failure::last_os("tray.explorer"));
    }
    Ok(())
}

fn pump() {
    let mut message = MSG::default();
    // SAFETY: the structure outlives the calls, and the window belongs to this thread.
    unsafe {
        while GetMessageW(&mut message, null_mut(), 0, 0) > 0 {
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
}

fn lock(queue: &Queue) -> std::sync::MutexGuard<'_, VecDeque<Work>> {
    queue.lock().unwrap_or_else(PoisonError::into_inner)
}

/// Not for anything that runs a loop of messages, which would need it again.
fn with_tray<T>(act: impl FnOnce(&mut Tray) -> T) -> Option<T> {
    TRAY.with(|tray| tray.try_borrow_mut().ok()?.as_mut().map(act))
}

unsafe extern "system" fn receive(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    let handle = std::panic::AssertUnwindSafe(|| handle(window, message, wparam, lparam));
    match std::panic::catch_unwind(handle) {
        Ok(Some(answer)) => answer,
        // SAFETY: the arguments are passed on as they came.
        Ok(None) => unsafe { DefWindowProcW(window, message, wparam, lparam) },
        Err(_) => {
            log::error!("the tray panicked over message {message:#x}");
            0
        }
    }
}

fn handle(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> Option<LRESULT> {
    match message {
        RUN => {
            with_tray(|tray| {
                let work = lock(&tray.queue).pop_front();
                if let Some(work) = work {
                    work(tray);
                }
            });
            Some(0)
        }
        FROM_ICON => {
            const KEY_SELECT: u32 = NIN_SELECT | NINF_KEY;
            match u32::from(low(lparam as usize)) {
                NIN_SELECT | KEY_SELECT => click(),
                WM_CONTEXTMENU => open_menu(window, signed(low(wparam)), signed(high(wparam))),
                _ => {}
            }
            Some(0)
        }
        WM_POWERBROADCAST if wparam == PBT_APMRESUMEAUTOMATIC as usize => {
            with_tray(|tray| tray.desk.lost());
            Some(1)
        }
        WM_SETTINGCHANGE | WM_DISPLAYCHANGE | WM_DPICHANGED => {
            if message == WM_SETTINGCHANGE {
                // SAFETY: null or a nul-terminated string, which the system has copied
                // over from whoever sent it.
                let what = unsafe { win::text_at(lparam as *const u16) };
                if what == "ImmersiveColorSet" {
                    dark::follow_the_system();
                }
            }
            // SAFETY: the window is alive, as it has just had a message.
            unsafe { SetTimer(window, SCALE_TIMER, SCALE_DELAY.as_millis() as u32, None) };
            None
        }
        WM_TIMER if wparam == SCALE_TIMER => {
            // SAFETY: as above.
            unsafe { KillTimer(window, SCALE_TIMER) };
            with_tray(|tray| {
                if tray
                    .icon
                    .as_ref()
                    .is_some_and(|icon| icon.is_out_of_scale())
                {
                    tray.desk.lost();
                }
            });
            Some(0)
        }
        WM_CLOSE => {
            // SAFETY: the window belongs to this thread.
            unsafe { DestroyWindow(window) };
            Some(0)
        }
        WM_DESTROY => {
            // SAFETY: has no preconditions.
            unsafe { PostQuitMessage(0) };
            Some(0)
        }
        _ => with_tray(|tray| {
            (message == tray.taskbar_created).then(|| {
                tray.desk.lost();
                0
            })
        })
        .flatten(),
    }
}

fn click() {
    // SAFETY: has no preconditions.
    let double = Duration::from_millis(unsafe { GetDoubleClickTime() }.into());
    let desk = with_tray(|tray| {
        let is_new = tray.clicks.is_new(Instant::now(), double);
        is_new.then(|| tray.desk.clone())
    });
    if let Some(desk) = desk.flatten() {
        desk.click();
    }
}

fn open_menu(window: HWND, x: i32, y: i32) {
    if let Some(desk) = with_tray(|tray| tray.desk.clone())
        && let Some(number) = menu::track(window, x, y, &desk.rows())
    {
        desk.choose(number);
    }
}

fn low(value: usize) -> u16 {
    value as u16
}

fn high(value: usize) -> u16 {
    (value >> 16) as u16
}

/// A screen to the left of the main one, or above it, has places below zero.
fn signed(value: u16) -> i32 {
    i32::from(value as i16)
}
