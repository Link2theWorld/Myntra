//! A window of its own without any interface in it: what only the program itself can
//! see of it. What others see is in `probe/src/window.rs`.

#![allow(clippy::unwrap_used)]

mod support;

use std::sync::{Mutex, MutexGuard};
use std::time::{Duration, Instant};

use myntra_native::api::common::FailureKind;
use myntra_native::api::window::{Placement, WindowEvent, WindowLook, WindowSetup, WindowState};
use myntra_native::base::main_thread::{When, call};
use myntra_native::window;

fn main() {
    support::live(&[("a window of its own", || Box::pin(own_window()))]);
}

/// One after the other on the one window a program has.
async fn own_window() {
    assert_eq!(
        window::show().await.unwrap_err().kind,
        FailureKind::NotReady
    );
    call(When::Settled, || {
        system::make();
        Ok(())
    })
    .await
    .unwrap();
    assert_eq!(
        window::show().await.unwrap_err().code,
        "window.not-open",
        "it is there and has nothing in it yet"
    );
    window::listen(|event| {
        heard().push(event);
        true
    });

    opens_hidden().await;
    // On its way out it hides even where no tray would bring it back.
    window::set_leaving(true, false);
    shows_and_hides().await;
    changes_its_look().await;
    stays_large_enough().await;
    knows_the_displays().await;
    system::more().await;
    sleeps_while_nothing_happens().await;
}

static HEARD: Mutex<Vec<WindowEvent>> = Mutex::new(Vec::new());

fn heard() -> MutexGuard<'static, Vec<WindowEvent>> {
    HEARD.lock().unwrap()
}

/// The last one that came.
fn state() -> WindowState {
    heard().iter().rev().find_map(|event| event.state).unwrap()
}

async fn until(what: &str, is_so: impl Fn(&WindowState) -> bool) {
    let end = Instant::now() + Duration::from_secs(5);
    while !is_so(&state()) {
        assert!(Instant::now() < end, "never {what}: {:?}", state());
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
}

fn look(dark: bool) -> WindowLook {
    let background = if dark { 0xff10_1418 } else { 0xfff2_f5f8 };
    WindowLook { background, dark }
}

async fn opens_hidden() {
    let opening = window::open(WindowSetup {
        title: "Myntra Stage".into(),
        placement: Some(Placement {
            left: Some(120.0),
            top: Some(80.0),
            width: 500.0,
            height: 450.0,
            scale: Some(1.0),
            maximized: false,
        }),
        look: look(false),
        failure_page: false,
    })
    .await
    .unwrap();
    println!("  {opening:?}");
    assert!(!opening.state.visible && !opening.state.focused);
    assert_eq!(opening.state.bounds.height, 450.0);
}

async fn shows_and_hides() {
    for _ in 0..3 {
        let start = Instant::now();
        window::show().await.unwrap();
        until("visible", |now| now.visible).await;
        println!("  there after {} us", start.elapsed().as_micros());
        window::hide().await.unwrap();
        until("hidden", |now| !now.visible).await;
    }
}

async fn changes_its_look() {
    window::show().await.unwrap();
    for turn in 0..20 {
        window::set_look(look(turn % 2 == 0));
        let is_dark = call(When::Settled, || Ok(system::is_dark_and_opaque()));
        let (is_dark, is_opaque) = is_dark.await.unwrap();
        assert_eq!(is_dark, turn % 2 == 0, "the frame does not follow");
        assert!(is_opaque);
    }
}

async fn stays_large_enough() {
    // A window that just came up is still being put where it belongs on Linux.
    tokio::time::sleep(Duration::from_millis(600)).await;
    call(When::Settled, || {
        system::shrink();
        Ok(())
    })
    .await
    .unwrap();
    tokio::time::sleep(Duration::from_millis(600)).await;
    let now = window::placement_now().await.unwrap().unwrap();
    println!("  as small as it gets: {now:?}");
    assert!(now.width >= 379.0 && now.height >= 399.0);
}

async fn knows_the_displays() {
    let start = Instant::now();
    let displays = window::displays().await.unwrap();
    println!("  {displays:?} in {} us", start.elapsed().as_micros());
    assert!(!displays.is_empty());
    assert!(displays[0].work_area.height <= displays[0].area.height);
}

/// Nothing is told, and nothing wakes up, while nobody touches the window. The time
/// this waits is one turn by itself.
async fn sleeps_while_nothing_happens() {
    tokio::time::sleep(Duration::from_secs(1)).await;
    heard().clear();
    let before = turns();
    tokio::time::sleep(Duration::from_secs(3)).await;
    assert!(heard().is_empty());
    let (Some(before), Some(after)) = (before, turns()) else {
        println!("  this system does not count how often a program wakes up");
        return;
    };
    println!("  woke up {} times in 3 s", after - before);
    assert!(after - before <= 6, "something counts the time");
}

/// How often a thread of this program was woken up, where the system counts that.
#[cfg(target_os = "linux")]
fn turns() -> Option<u64> {
    let threads = std::fs::read_dir("/proc/self/task").unwrap();
    let turns = threads
        .filter_map(|thread| std::fs::read_to_string(thread.ok()?.path().join("status")).ok())
        .filter_map(|status| {
            let line = status
                .lines()
                .find_map(|line| line.strip_prefix("voluntary_ctxt_switches:"))?;
            line.trim().parse::<u64>().ok()
        })
        .sum();
    Some(turns)
}

#[cfg(target_os = "macos")]
fn turns() -> Option<u64> {
    let mut usage = std::mem::MaybeUninit::<libc::rusage>::zeroed();
    // SAFETY: the structure outlives the call, and zero is a value it can have.
    let usage = unsafe {
        libc::getrusage(libc::RUSAGE_SELF, usage.as_mut_ptr());
        usage.assume_init()
    };
    u64::try_from(usage.ru_nvcsw).ok()
}

#[cfg(windows)]
fn turns() -> Option<u64> {
    None
}

#[cfg(target_os = "macos")]
mod system {
    use std::cell::OnceCell;

    use myntra_native::base::main_thread::{When, call};
    use myntra_native::window;
    use objc2::rc::Retained;
    use objc2::{MainThreadMarker, MainThreadOnly};
    use objc2_app_kit::{
        NSAppearanceCustomization, NSApplication, NSBackingStoreType, NSWindow, NSWindowStyleMask,
        NSWorkspace,
    };
    use objc2_foundation::{NSPoint, NSRect, NSSize, NSString};

    use super::until;

    thread_local! {
        static WINDOW: OnceCell<Retained<NSWindow>> = const { OnceCell::new() };
    }

    fn with<T>(work: impl FnOnce(&NSWindow) -> T) -> T {
        WINDOW.with(|window| work(window.get().unwrap()))
    }

    pub fn make() {
        let main_thread = MainThreadMarker::new().unwrap();
        NSApplication::sharedApplication(main_thread).finishLaunching();
        // SAFETY: an ordinary window, which is kept until the end.
        let window = unsafe {
            NSWindow::initWithContentRect_styleMask_backing_defer(
                NSWindow::alloc(main_thread),
                NSRect::new(NSPoint::new(0.0, 0.0), NSSize::new(700.0, 500.0)),
                NSWindowStyleMask::Titled
                    | NSWindowStyleMask::Closable
                    | NSWindowStyleMask::Miniaturizable
                    | NSWindowStyleMask::Resizable,
                NSBackingStoreType::Buffered,
                false,
            )
        };
        // SAFETY: it is kept here as well.
        unsafe { window.setReleasedWhenClosed(false) };
        let view = window.contentView().unwrap();
        let pointers = (
            Retained::as_ptr(&window).cast_mut().cast(),
            Retained::as_ptr(&view).cast_mut().cast(),
        );
        WINDOW.with(|kept| kept.set(window)).unwrap();
        window::attach(pointers.0, pointers.1).unwrap();
        assert!(window::attach(pointers.0, pointers.1).is_err());
    }

    pub fn is_dark_and_opaque() -> (bool, bool) {
        with(|window| {
            let name = window.effectiveAppearance().name().to_string();
            (name.contains("Dark"), window.isOpaque())
        })
    }

    pub fn shrink() {
        with(|window| {
            let min = window.contentMinSize();
            assert_eq!((min.width, min.height), (380.0, 400.0));
            assert!(!window.isRestorable());
            window.performZoom(None);
        });
    }

    /// What macOS says when it turns the displays off and when somebody else logs in.
    pub async fn more() {
        let say = |name: &'static str| {
            call(When::Settled, move || {
                let center = NSWorkspace::sharedWorkspace().notificationCenter();
                // SAFETY: a name alone, with nothing that goes along with it.
                unsafe {
                    center.postNotificationName_object(&NSString::from_str(name), None);
                }
                Ok(())
            })
        };
        for (dark, light) in [
            (
                "NSWorkspaceScreensDidSleepNotification",
                "NSWorkspaceScreensDidWakeNotification",
            ),
            (
                "NSWorkspaceSessionDidResignActiveNotification",
                "NSWorkspaceSessionDidBecomeActiveNotification",
            ),
        ] {
            say(dark).await.unwrap();
            until(dark, |now| now.screen_dark).await;
            say(light).await.unwrap();
            until(light, |now| !now.screen_dark).await;
        }
    }
}

#[cfg(windows)]
mod system {
    use std::ptr::{null, null_mut};
    use std::sync::atomic::{AtomicPtr, Ordering};

    use myntra_native::base::main_thread::{When, call};
    use myntra_native::window;
    use windows_sys::Win32::Foundation::HWND;
    use windows_sys::Win32::Graphics::Dwm::DwmGetWindowAttribute;
    use windows_sys::Win32::System::Power::POWERBROADCAST_SETTING;
    use windows_sys::Win32::System::SystemServices::GUID_SESSION_DISPLAY_STATUS;
    use windows_sys::Win32::UI::WindowsAndMessaging::*;
    use windows_sys::core::{BOOL, w};

    use super::{state, until};

    static WINDOW: AtomicPtr<core::ffi::c_void> = AtomicPtr::new(null_mut());

    fn window() -> HWND {
        WINDOW.load(Ordering::SeqCst)
    }

    pub fn make() {
        // SAFETY: a class of our own with the usual answers, and a child of a class
        // that Windows brings along. Both are kept until the end.
        let view = unsafe {
            let class = WNDCLASSW {
                lpfnWndProc: Some(DefWindowProcW),
                lpszClassName: w!("MYNTRA_LIVE_WINDOW"),
                ..Default::default()
            };
            assert_ne!(RegisterClassW(&class), 0);
            let window = CreateWindowExW(
                0,
                class.lpszClassName,
                w!("live"),
                WS_OVERLAPPEDWINDOW,
                10,
                10,
                700,
                500,
                null_mut(),
                null_mut(),
                null_mut(),
                null(),
            );
            WINDOW.store(window, Ordering::SeqCst);
            CreateWindowExW(
                0,
                w!("STATIC"),
                null(),
                WS_CHILD | WS_VISIBLE,
                0,
                0,
                700,
                500,
                window,
                null_mut(),
                null_mut(),
                null(),
            )
        };
        window::attach(window(), view).unwrap();
        assert!(window::attach(window(), view).is_err());
    }

    pub fn is_dark_and_opaque() -> (bool, bool) {
        let mut is_dark: BOOL = 0;
        // SAFETY: a flag and its size.
        let (code, style) = unsafe {
            let code = DwmGetWindowAttribute(
                window(),
                20,
                (&raw mut is_dark).cast(),
                size_of::<BOOL>() as u32,
            );
            (code, GetWindowLongW(window(), GWL_EXSTYLE) as u32)
        };
        assert_eq!(code, 0);
        (is_dark != 0, style & WS_EX_LAYERED == 0)
    }

    pub fn shrink() {
        let flags = SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE;
        // SAFETY: plain numbers.
        unsafe { SetWindowPos(window(), null_mut(), 0, 0, 100, 100, flags) };
    }

    /// As Windows says it when it turns the displays off and on.
    fn display_is(on: bool) {
        #[repr(C)]
        struct Setting {
            head: POWERBROADCAST_SETTING,
            rest: [u8; 3],
        }
        let setting = Setting {
            head: POWERBROADCAST_SETTING {
                PowerSetting: GUID_SESSION_DISPLAY_STATUS,
                DataLength: 4,
                Data: [u8::from(on)],
            },
            rest: [0; 3],
        };
        // SAFETY: the structure this message comes with, until it is answered.
        unsafe {
            SendMessageW(
                window(),
                WM_POWERBROADCAST,
                PBT_POWERSETTINGCHANGE as usize,
                (&raw const setting) as isize,
            )
        };
    }

    pub async fn more() {
        for on in [false, true] {
            call(When::Settled, move || {
                display_is(on);
                Ok(())
            })
            .await
            .unwrap();
            until("as the display", |now| now.screen_dark != on).await;
        }
        assert_eq!(window::set_pinned(true).await, Ok(true));
        assert_eq!(window::set_pinned(false).await, Ok(false));
        window::hide().await.unwrap();
        // SAFETY: see `window`.
        let can_be_used = unsafe {
            windows_sys::Win32::UI::Input::KeyboardAndMouse::IsWindowEnabled(window()) != 0
        };
        assert!(!can_be_used, "a hidden window could take the keyboard");
        assert!(!state().visible);
    }
}

#[cfg(target_os = "linux")]
mod system {
    use std::ptr::null_mut;
    use std::sync::atomic::{AtomicPtr, Ordering};

    use gtk_sys::{GTK_WINDOW_TOPLEVEL, GtkWidget, GtkWindow};
    use myntra_native::window;

    static WINDOW: AtomicPtr<GtkWidget> = AtomicPtr::new(null_mut());

    fn window() -> *mut GtkWidget {
        WINDOW.load(Ordering::SeqCst)
    }

    pub fn make() {
        // SAFETY: on the main thread, and everything made here is kept until the end.
        unsafe {
            assert_ne!(gtk_sys::gtk_init_check(null_mut(), null_mut()), 0);
            let window = gtk_sys::gtk_window_new(GTK_WINDOW_TOPLEVEL);
            let view = gtk_sys::gtk_drawing_area_new();
            gtk_sys::gtk_widget_show(view);
            gtk_sys::gtk_container_add(window.cast(), view);
            let bare = window::attach(window.cast(), view.cast());
            assert!(bare.is_err(), "the runner forgot the title bar");
            let bar = gtk_sys::gtk_fixed_new();
            gtk_sys::gtk_window_set_titlebar(window.cast::<GtkWindow>(), bar);
            gtk_sys::gtk_widget_realize(view);
            WINDOW.store(window, Ordering::SeqCst);
            window::attach(window.cast(), view.cast()).unwrap();
        }
    }

    pub fn is_dark_and_opaque() -> (bool, bool) {
        let mut is_dark = 0;
        // SAFETY: the setting is a boolean, and the number outlives the call.
        unsafe {
            gobject_sys::g_object_get(
                gtk_sys::gtk_settings_get_default().cast(),
                c"gtk-application-prefer-dark-theme".as_ptr(),
                &raw mut is_dark,
                null_mut::<core::ffi::c_void>(),
            );
        }
        (is_dark != 0, true)
    }

    pub fn shrink() {
        // SAFETY: see `make`.
        unsafe { gtk_sys::gtk_window_resize(window().cast(), 100, 100) };
    }

    pub async fn more() {
        if std::env::var_os("WAYLAND_DISPLAY").is_none() {
            assert_eq!(window::set_pinned(true).await, Ok(true));
            assert_eq!(window::set_pinned(false).await, Ok(false));
        }
    }
}
