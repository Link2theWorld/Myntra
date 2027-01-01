//! The event loop that the window and the interface have in the real program.

pub use system::{run, stop};

#[cfg(target_os = "macos")]
mod system {
    use objc2_core_foundation::CFRunLoop;

    pub fn run() {
        CFRunLoop::run();
    }

    pub fn stop() {
        CFRunLoop::main().expect("the main run loop").stop();
    }
}

#[cfg(target_os = "linux")]
mod system {
    use std::sync::atomic::{AtomicBool, Ordering};

    static STOPPED: AtomicBool = AtomicBool::new(false);

    pub fn run() {
        while !STOPPED.load(Ordering::SeqCst) {
            // SAFETY: null is the default context, and this is its only thread.
            unsafe { glib_sys::g_main_context_iteration(std::ptr::null_mut(), glib_sys::GTRUE) };
        }
    }

    pub fn stop() {
        STOPPED.store(true, Ordering::SeqCst);
    }
}

#[cfg(windows)]
mod system {
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        DispatchMessageW, GetMessageW, MSG, PostQuitMessage,
    };

    pub fn run() {
        let mut message = MSG::default();
        // SAFETY: the structure outlives the calls.
        unsafe {
            while GetMessageW(&mut message, std::ptr::null_mut(), 0, 0) > 0 {
                DispatchMessageW(&message);
            }
        }
    }

    pub fn stop() {
        // SAFETY: has no preconditions.
        unsafe { PostQuitMessage(0) };
    }
}
