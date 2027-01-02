//! What goes on around: others that change the settings, the end of the session, and
//! the user.

use std::ffi::{CStr, CString};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::net::UnixStream;
use std::ptr::null_mut;
use std::sync::Arc;

use futures_util::StreamExt;
use tokio::io::Interest;
use tokio::io::unix::AsyncFd;
use tokio::task::JoinHandle;
use zbus::{MatchRule, MessageStream};

use super::{Desktop, kde};
use crate::base::{Failure, FailureKind, background, bus, edition};
use crate::proxy::Farewell;
use crate::proxy::words::{Answer, Words};

type Notify = Arc<dyn Fn() + Send + Sync>;

/// Says when somebody writes proxy settings, until it is dropped.
pub struct Changes(Vec<JoinHandle<()>>);

impl Changes {
    pub fn listen(notify: impl Fn() + Send + Sync + 'static) -> Result<Self, Failure> {
        let notify: Notify = Arc::new(notify);
        let mut tasks = Vec::new();
        if Desktop::running() == Desktop::Kde {
            let (file, notify) = (Watched::open()?, notify.clone());
            tasks.push(background::spawn(
                async move { file.follow(&*notify).await },
            ));
        }
        tasks.push(background::spawn(async move {
            if let Err(failure) = follow_dconf(&*notify).await {
                log::error!("the settings of the desktop are not watched: {failure}");
            }
        }));
        Ok(Self(tasks))
    }
}

impl Drop for Changes {
    fn drop(&mut self) {
        for task in &self.0 {
            task.abort();
        }
    }
}

fn of_the_bus(error: zbus::Error) -> Failure {
    Failure::new(FailureKind::Other, "proxy.bus").with_detail(error)
}

/// GSettings keeps its settings in dconf, which tells everybody what was written.
async fn follow_dconf(notify: &(dyn Fn() + Send + Sync)) -> Result<(), Failure> {
    let rule = MatchRule::builder()
        .msg_type(zbus::message::Type::Signal)
        .interface("ca.desrt.dconf.Writer")
        .member("Notify")
        .build()
        .map_err(of_the_bus)?;
    let connection = bus::session().await?;
    let mut messages = MessageStream::for_match_rule(rule, &connection, None)
        .await
        .map_err(of_the_bus)?;
    while let Some(Ok(message)) = messages.next().await {
        let body = message.body();
        let about: Result<(&str, Vec<&str>, &str), _> = body.deserialize();
        if about.is_ok_and(|(path, _, _)| concerns_the_proxy(path)) {
            notify();
        }
    }
    Ok(())
}

/// The path of one key, or of the folder that several keys changed in.
fn concerns_the_proxy(path: &str) -> bool {
    const FOLDER: &str = "/system/proxy/";
    path.contains(FOLDER) || FOLDER.starts_with(path)
}

struct Watched(OwnedFd);

impl Watched {
    fn open() -> Result<Self, Failure> {
        let failed = || Failure::last_os("proxy.listen");
        let folder = CString::new(kde::folder()?.as_os_str().as_bytes())
            .map_err(|_| Failure::new(FailureKind::Invalid, "proxy.listen"))?;
        // SAFETY: gives a new descriptor, or a negative number.
        let inotify = unsafe { libc::inotify_init1(libc::IN_NONBLOCK | libc::IN_CLOEXEC) };
        if inotify < 0 {
            return Err(failed());
        }
        // SAFETY: a new descriptor that nobody else owns.
        let inotify = unsafe { OwnedFd::from_raw_fd(inotify) };
        // The tool writes another file and gives it the name.
        let wanted = libc::IN_CLOSE_WRITE | libc::IN_MOVED_TO | libc::IN_DELETE;
        // SAFETY: the path ends in a nul. Without the folder there is nothing to watch.
        unsafe { libc::inotify_add_watch(inotify.as_raw_fd(), folder.as_ptr(), wanted) };
        Ok(Self(inotify))
    }

    async fn follow(self, notify: &(dyn Fn() + Send + Sync)) {
        let mut buffer = [0_u8; 4096];
        // SAFETY: it owns the descriptor, which stays open for as long as it lives.
        let registered = unsafe { AsyncFd::register_with_interest(self.0, Interest::READABLE) };
        let Ok(file) = registered else {
            log::error!("the settings of KDE are not watched");
            return;
        };
        while let Ok(mut ready) = file.readable().await {
            let read = ready.try_io(|file| {
                // SAFETY: the length is that of the buffer.
                let length = unsafe {
                    libc::read(file.as_raw_fd(), buffer.as_mut_ptr().cast(), buffer.len())
                };
                usize::try_from(length).map_err(|_| std::io::Error::last_os_error())
            });
            match read {
                Ok(Ok(length)) if names_our_file(&buffer[..length]) => notify(),
                Ok(Err(error)) => {
                    log::error!("the settings of KDE are not watched any more: {error}");
                    return;
                }
                _ => {}
            }
        }
    }
}

/// Each event is four numbers, the last of them the length of the name that follows.
fn names_our_file(mut events: &[u8]) -> bool {
    while let Some((head, rest)) = events.split_at_checked(size_of::<libc::inotify_event>()) {
        let length = head
            .last_chunk()
            .map_or(0, |length| u32::from_ne_bytes(*length));
        let Some((name, next)) = rest.split_at_checked(length as usize) else {
            return false;
        };
        if CStr::from_bytes_until_nul(name)
            .is_ok_and(|name| name.to_bytes() == kde::FILE.as_bytes())
        {
            return true;
        }
        events = next;
    }
    false
}

/// Holds the computer back from shutting down until `leave` is done, but no longer than
/// it lets itself be held. Logging out takes the desktop away and Myntra with it, which
/// the watcher sees to.
pub struct Ending(JoinHandle<()>);

impl Ending {
    pub fn listen(leave: impl Fn(Farewell) + Send + Sync + 'static) -> Result<Self, Failure> {
        Ok(Self(background::spawn(async move {
            if let Err(failure) = follow_logind(leave).await {
                log::warn!("a shutdown comes unannounced: {failure}");
            }
        })))
    }
}

impl Drop for Ending {
    fn drop(&mut self) {
        self.0.abort();
    }
}

async fn follow_logind(leave: impl Fn(Farewell) + Send + Sync + 'static) -> Result<(), Failure> {
    const NAME: &str = "org.freedesktop.login1";
    const PATH: &str = "/org/freedesktop/login1";
    const MANAGER: &str = "org.freedesktop.login1.Manager";
    let connection = bus::system().await?;
    let rule = MatchRule::builder()
        .msg_type(zbus::message::Type::Signal)
        .sender(NAME)
        .interface(MANAGER)
        .member("PrepareForShutdown")
        .build()
        .map_err(of_the_bus)?;
    let mut messages = MessageStream::for_match_rule(rule, &connection, None)
        .await
        .map_err(of_the_bus)?;
    let who = edition::chosen()?.display_name;
    let why = "Putting the proxy settings back";
    let asked = connection
        .call_method(
            Some(NAME),
            PATH,
            Some(MANAGER),
            "Inhibit",
            &("shutdown", who, why, "delay"),
        )
        .await
        .map_err(of_the_bus)?;
    let body = asked.body();
    // Closing it lets the computer go on.
    let _delay: zbus::OwnedFd = body.deserialize().map_err(of_the_bus)?;
    while let Some(Ok(message)) = messages.next().await {
        if message.body().deserialize::<bool>().unwrap_or(false) {
            return background::blocking(move || {
                leave(Farewell::Session);
                Ok(())
            })
            .await;
        }
    }
    Ok(())
}

/// The desktop has gone, and Myntra went because of that.
pub fn is_session_over() -> bool {
    let wayland = std::env::var_os("WAYLAND_DISPLAY").filter(|name| !name.is_empty());
    let x11 = std::env::var_os("DISPLAY").filter(|name| !name.is_empty());
    let is_wayland_there = || {
        let Some(name) = &wayland else { return false };
        let folder = std::env::var_os("XDG_RUNTIME_DIR").unwrap_or_default();
        // An absolute name replaces the folder.
        UnixStream::connect(std::path::Path::new(&folder).join(name)).is_ok()
    };
    let is_x11_there = || x11.is_some() && x11rb::connect(None).is_ok();
    (wayland.is_some() || x11.is_some()) && !is_wayland_there() && !is_x11_there()
}

/// A window of its own, for which no Myntra has to run.
pub fn ask(title: &str, words: &Words) -> Option<Answer> {
    const AGAIN: i32 = 1;
    const ONLINE: i32 = 2;
    let text = |text: &str| CString::new(text).unwrap_or_default();
    let [title, body, again, online] = [title, words.text, words.again, words.online].map(text);
    // SAFETY: nothing else in this process uses GTK, the strings outlive the calls, and
    // the format takes exactly the one string.
    let answer = unsafe {
        if gtk_sys::gtk_init_check(null_mut(), null_mut()) == 0 {
            log::error!("the dialog cannot be shown without a display");
            return None;
        }
        let dialog = gtk_sys::gtk_message_dialog_new(
            null_mut(),
            0,
            gtk_sys::GTK_MESSAGE_WARNING,
            gtk_sys::GTK_BUTTONS_NONE,
            c"%s".as_ptr(),
            body.as_ptr(),
        );
        gtk_sys::gtk_window_set_title(dialog.cast(), title.as_ptr());
        gtk_sys::gtk_window_set_keep_above(dialog.cast(), 1);
        gtk_sys::gtk_window_set_position(dialog.cast(), gtk_sys::GTK_WIN_POS_CENTER);
        gtk_sys::gtk_window_set_skip_taskbar_hint(dialog.cast(), 0);
        gtk_sys::gtk_dialog_add_button(dialog.cast(), online.as_ptr(), ONLINE);
        gtk_sys::gtk_dialog_add_button(dialog.cast(), again.as_ptr(), AGAIN);
        gtk_sys::gtk_dialog_set_default_response(dialog.cast(), AGAIN);
        let answer = gtk_sys::gtk_dialog_run(dialog.cast());
        gtk_sys::gtk_widget_destroy(dialog);
        while gtk_sys::gtk_events_pending() != 0 {
            gtk_sys::gtk_main_iteration();
        }
        answer
    };
    match answer {
        AGAIN => Some(Answer::OpenAgain),
        ONLINE => Some(Answer::GoOnline),
        _ => None,
    }
}

pub fn language() -> String {
    ["LANGUAGE", "LC_ALL", "LC_MESSAGES", "LANG"]
        .iter()
        .filter_map(|name| std::env::var(name).ok())
        .find(|value| !value.is_empty())
        .unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_proxy_settings_are_listened_to() {
        for path in [
            "/system/proxy/mode",
            "/system/proxy/",
            "/system/",
            "/",
            "/org/mate/system/proxy/http/port",
        ] {
            assert!(concerns_the_proxy(path), "{path}");
        }
        assert!(!concerns_the_proxy("/org/gnome/desktop/interface/clock"));
    }

    #[test]
    fn only_our_file_counts_among_all_the_others() {
        let event = |name: &[u8]| {
            let mut event = vec![0_u8; 12];
            event.extend((name.len() as u32).to_ne_bytes());
            event.extend(name);
            event
        };
        let other = event(b"kwinrc\0\0\0\0\0\0\0\0\0\0");
        let ours = event(b"kioslaverc\0\0\0\0\0\0");
        assert!(!names_our_file(&other));
        assert!(names_our_file(&[other.clone(), ours].concat()));
        assert!(!names_our_file(&other[..20]));
        assert!(!names_our_file(&[]));
    }
}
