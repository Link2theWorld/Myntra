//! The system says that something has moved, and where traffic goes.

mod news;
mod tables;

use windows_sys::Win32::System::Power::RegisterSuspendResumeNotification;
use windows_sys::Win32::UI::WindowsAndMessaging::{
    DEVICE_NOTIFY_WINDOW_HANDLE, PBT_APMRESUMEAUTOMATIC, WM_POWERBROADCAST,
};

use super::scene::Scene;
use super::watch::{Bell, System};
use crate::base::{Failure, background, message_thread};

pub struct Here;

pub fn here() -> Here {
    Here
}

impl System for Here {
    type Ears = news::Ears;

    async fn listen(&self, bell: &Bell) -> Result<news::Ears, Failure> {
        news::Ears::open(bell)
    }

    async fn look(&self) -> Result<Scene, Failure> {
        background::blocking(tables::read).await
    }
}

pub fn hear_waking(woke: fn()) {
    background::spawn(async move {
        let listening = background::blocking(move || {
            let subscription = message_thread::listen(&[WM_POWERBROADCAST], move |message| {
                if message.wparam == PBT_APMRESUMEAUTOMATIC as usize {
                    woke();
                }
                None
            })?;
            std::mem::forget(subscription);
            // A computer that never sleeps deeply only tells those who ask.
            message_thread::post(|window| {
                // SAFETY: the window belongs to this thread and stays for good.
                unsafe { RegisterSuspendResumeNotification(window, DEVICE_NOTIFY_WINDOW_HANDLE) };
            })
        });
        if let Err(failure) = listening.await {
            log::warn!("nobody will say that the computer woke up: {failure}");
        }
    });
}
