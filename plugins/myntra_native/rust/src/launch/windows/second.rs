//! Only one Myntra for one data folder. A start that finds another one running hands
//! over what it was started with and waits for the word that it arrived.

use std::ptr::null_mut;
use std::sync::{Mutex, PoisonError};
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use windows_sys::Win32::Foundation::{
    CloseHandle, ERROR_ACCESS_DENIED, GetLastError, HANDLE, HLOCAL, HWND, LocalFree,
    WAIT_ABANDONED, WAIT_OBJECT_0,
};
use windows_sys::Win32::Security::Authorization::{
    ConvertSidToStringSidW, ConvertStringSecurityDescriptorToSecurityDescriptorW, SDDL_REVISION_1,
};
use windows_sys::Win32::Security::{
    GetTokenInformation, PSECURITY_DESCRIPTOR, SECURITY_ATTRIBUTES, TOKEN_QUERY, TOKEN_USER,
    TokenUser,
};
use windows_sys::Win32::System::DataExchange::COPYDATASTRUCT;
use windows_sys::Win32::System::Threading::{
    CreateMutexW, GetCurrentProcess, OpenProcessToken, WaitForSingleObject,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    AllowSetForegroundWindow, ChangeWindowMessageFilterEx, FindWindowW, GetWindowThreadProcessId,
    MSGFLT_ALLOW, SMTO_ABORTIFHUNG, SendMessageTimeoutW, WM_COPYDATA,
};

use super::super::links::Audience;
use super::super::start::Start;
use crate::base::message_thread::{self, Message, Subscription};
use crate::base::win::{text_at, wide};
use crate::base::{Failure, edition, files};

const PATIENCE: Duration = Duration::from_secs(10);
const ANSWER_MS: u32 = 1000;
const FIRST_PAUSE_MS: u32 = 10;
const LONGEST_PAUSE_MS: u32 = 80;

/// Any other answer comes from a window that did not understand.
const HANDOVER: usize = 0x4d59_4e01;
const TAKEN: usize = 0x4d59_4e02;
const LEAVING: usize = 0x4d59_4e03;

const LARGEST: u32 = 1 << 20;
const REMEMBERED: usize = 64;

#[derive(Serialize, Deserialize)]
struct Handover {
    /// An answer that came too late makes the other side send it again.
    id: String,
    start: Start,
}

/// False when this is the one that stays, or when nobody answers: then the lock on the
/// data folder still keeps the two apart, and the interface says why it cannot start.
pub fn hands_over(start: &Start) -> bool {
    match try_to(start) {
        Ok(is_taken) => is_taken,
        Err(failure) => {
            log::error!("whether Myntra is running already is not known: {failure}");
            false
        }
    }
}

fn try_to(start: &Start) -> Result<bool, Failure> {
    let name = name_for(&edition::chosen()?.data_dir()?.to_string_lossy());
    let turn = Turn::ask(&name)?;
    if turn.is_ours(0) {
        stay(turn, &name);
        return Ok(false);
    }
    let handover = Handover {
        id: files::random_hex::<8>().map_err(|error| Failure::from_io("launch.random", &error))?,
        start: start.clone(),
    };
    let content = serde_json::to_vec(&handover)
        .map_err(|error| Failure::closed("launch.handover").with_detail(error))?;
    let end = Instant::now() + PATIENCE;
    let mut pause = FIRST_PAUSE_MS;
    while Instant::now() < end {
        if hand_to(&name, &content) == Some(TAKEN) {
            return Ok(true);
        }
        if turn.is_ours(pause) {
            stay(turn, &name);
            return Ok(false);
        }
        pause = (pause * 2).min(LONGEST_PAUSE_MS);
    }
    log::error!("the Myntra that is running does not answer");
    Ok(false)
}

/// By the folder and not by the program, so that a copy somewhere else finds the one
/// that runs, and another edition or another user does not.
fn name_for(data_dir: &str) -> String {
    let folder = data_dir.replace('/', r"\").to_lowercase();
    let digest = Sha256::digest(folder.as_bytes());
    let short: String = digest
        .iter()
        .take(8)
        .map(|byte| format!("{byte:02x}"))
        .collect();
    format!("Myntra-{short}")
}

/// Who has it is the Myntra that runs. Windows passes it on when that one ends, in
/// whatever way.
struct Turn(HANDLE);

impl Turn {
    fn ask(name: &str) -> Result<Self, Failure> {
        let name = wide(format!(r"Local\{name}"));
        let access = Access::for_this_user();
        let attributes = SECURITY_ATTRIBUTES {
            nLength: size_of::<SECURITY_ATTRIBUTES>() as u32,
            lpSecurityDescriptor: access.0,
            bInheritHandle: 0,
        };
        // SAFETY: the name is nul-terminated, and everything outlives the call.
        let mutex = unsafe { CreateMutexW(&attributes, 0, name.as_ptr()) };
        if !mutex.is_null() {
            return Ok(Self(mutex));
        }
        // SAFETY: has no preconditions.
        match unsafe { GetLastError() } {
            // Somebody with more rights has it, and there is nothing to wait for.
            ERROR_ACCESS_DENIED => Ok(Self(null_mut())),
            _ => Err(Failure::last_os("launch.mutex")),
        }
    }

    fn is_ours(&self, wait_ms: u32) -> bool {
        if self.0.is_null() {
            std::thread::sleep(Duration::from_millis(u64::from(wait_ms)));
            return false;
        }
        // SAFETY: the handle is open for as long as this lives.
        let result = unsafe { WaitForSingleObject(self.0, wait_ms) };
        matches!(result, WAIT_OBJECT_0 | WAIT_ABANDONED)
    }
}

impl Drop for Turn {
    fn drop(&mut self) {
        if !self.0.is_null() {
            // SAFETY: opened by this, and closed nowhere else.
            unsafe { CloseHandle(self.0) };
        }
    }
}

/// Lets in the same user without the rights of an administrator when this Myntra has
/// them. Without it the system decides, and then such a start is denied.
struct Access(PSECURITY_DESCRIPTOR);

impl Access {
    fn for_this_user() -> Self {
        let mut descriptor = null_mut();
        if let Some(user) = this_user() {
            let text = wide(format!("D:(A;;GA;;;SY)(A;;GA;;;{user})S:(ML;;NW;;;ME)"));
            // SAFETY: the text is nul-terminated, and the last pointer may be null. When it
            // fails the descriptor stays null, which is allowed too.
            unsafe {
                ConvertStringSecurityDescriptorToSecurityDescriptorW(
                    text.as_ptr(),
                    SDDL_REVISION_1,
                    &mut descriptor,
                    null_mut(),
                );
            }
        }
        Self(descriptor)
    }
}

impl Drop for Access {
    fn drop(&mut self) {
        // SAFETY: from the function above, which leaves freeing it to the caller. Null is
        // allowed.
        unsafe { LocalFree(self.0 as HLOCAL) };
    }
}

fn this_user() -> Option<String> {
    let mut token = null_mut();
    // SAFETY: the handle of the process itself needs no closing.
    if unsafe { OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) } == 0 {
        return None;
    }
    let mut content = [0_u64; 32];
    let mut length = 0;
    let mut text = null_mut();
    // SAFETY: the size is that of the buffer, which is aligned for the structure and has
    // room for the longest identifier behind it. The token is closed once.
    unsafe {
        let is_read = GetTokenInformation(
            token,
            TokenUser,
            content.as_mut_ptr().cast(),
            size_of_val(&content) as u32,
            &mut length,
        );
        CloseHandle(token);
        if is_read == 0 {
            return None;
        }
        let user = &*content.as_ptr().cast::<TOKEN_USER>();
        if ConvertSidToStringSidW(user.User.Sid, &mut text) == 0 {
            return None;
        }
        let user = text_at(text);
        LocalFree(text as HLOCAL);
        Some(user)
    }
}

/// The name goes up last: whoever finds the window is heard.
fn stay(turn: Turn, name: &str) {
    // Held until the process ends, and with it the subscription.
    static KEPT: Mutex<Option<Subscription>> = Mutex::new(None);
    std::mem::forget(turn);
    let heard = message_thread::listen(&[WM_COPYDATA], receive).and_then(|subscription| {
        *KEPT.lock().unwrap_or_else(PoisonError::into_inner) = Some(subscription);
        let window = message_thread::window()? as HWND;
        // SAFETY: a window of this process, and the last pointer may be null.
        if unsafe { ChangeWindowMessageFilterEx(window, WM_COPYDATA, MSGFLT_ALLOW, null_mut()) }
            == 0
        {
            log::warn!("{}", Failure::last_os("launch.filter"));
        }
        message_thread::set_title(name)
    });
    if let Err(failure) = heard {
        log::error!("a second start will not reach this one: {failure}");
    }
}

fn hand_to(name: &str, content: &[u8]) -> Option<usize> {
    let (class, title) = (wide(message_thread::CLASS), wide(name));
    // SAFETY: both strings are nul-terminated and outlive the call.
    let window = unsafe { FindWindowW(class.as_ptr(), title.as_ptr()) };
    if window.is_null() {
        return None;
    }
    let data = COPYDATASTRUCT {
        dwData: HANDOVER,
        cbData: u32::try_from(content.len()).ok()?,
        lpData: content.as_ptr().cast_mut().cast(),
    };
    let mut process = 0;
    let mut answer = 0;
    // SAFETY: the window may be gone, and then the calls fail. Windows copies the data
    // before the call returns, and the answer goes to a place that outlives it.
    let is_sent = unsafe {
        GetWindowThreadProcessId(window, &mut process);
        // Only whoever the user has just started may bring a window to the front, and
        // may leave that to another.
        AllowSetForegroundWindow(process);
        SendMessageTimeoutW(
            window,
            WM_COPYDATA,
            0,
            (&raw const data) as isize,
            SMTO_ABORTIFHUNG,
            ANSWER_MS,
            &mut answer,
        )
    };
    (is_sent != 0).then_some(answer)
}

/// On the message thread, which answers while the window is still being made and while
/// the interface is busy.
fn receive(message: &Message) -> Option<isize> {
    static SEEN: Mutex<Vec<String>> = Mutex::new(Vec::new());
    // SAFETY: with this message Windows passes the structure, for as long as it lasts.
    let data = unsafe { (message.lparam as *const COPYDATASTRUCT).as_ref() }?;
    if data.dwData != HANDOVER || data.cbData > LARGEST || data.lpData.is_null() {
        return None;
    }
    // SAFETY: the structure says how much there is, and Windows has copied that much.
    let content = unsafe {
        std::slice::from_raw_parts(data.lpData.cast::<u8>().cast_const(), data.cbData as usize)
    };
    let handover: Handover = serde_json::from_slice(content)
        .inspect_err(|_| log::warn!("a second start said something else"))
        .ok()?;
    if super::super::links().audience() == Audience::Gone {
        return Some(LEAVING.cast_signed());
    }
    let mut seen = SEEN.lock().unwrap_or_else(PoisonError::into_inner);
    if !seen.contains(&handover.id) {
        if seen.len() >= REMEMBERED {
            seen.remove(0);
        }
        seen.push(handover.id);
        super::super::started_again(&handover.start);
    }
    Some(TAKEN.cast_signed())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_same_folder_has_the_same_name_however_it_is_written() {
        let one = name_for(r"C:\Users\Somebody\AppData\Roaming\myntra");
        assert_eq!(one, name_for("c:/users/SOMEBODY/AppData/Roaming/Myntra"));
        assert_ne!(one, name_for(r"C:\Users\Another\AppData\Roaming\myntra"));
        assert_eq!(one.len(), "Myntra-".len() + 16);
    }

    #[test]
    fn a_turn_passes_to_the_next_when_the_first_lets_go() {
        let name = format!("MyntraTurnTest-{}", std::process::id());
        let (held, is_held) = std::sync::mpsc::channel();
        let (let_go, may_go) = std::sync::mpsc::channel::<()>();
        let holder = {
            let name = name.clone();
            std::thread::spawn(move || {
                let turn = Turn::ask(&name).unwrap();
                held.send(turn.is_ours(0)).unwrap();
                let _ = may_go.recv();
                // The thread ends without giving it back, as a program does.
                std::mem::forget(turn);
            })
        };
        assert!(is_held.recv().unwrap());
        let next = Turn::ask(&name).unwrap();
        assert!(!next.is_ours(20));
        drop(let_go);
        holder.join().unwrap();
        assert!(next.is_ours(1000));
    }

    #[test]
    fn a_message_that_is_something_else_is_not_answered() {
        let hear = |kind: usize, content: &[u8]| {
            let data = COPYDATASTRUCT {
                dwData: kind,
                cbData: content.len() as u32,
                lpData: content.as_ptr().cast_mut().cast(),
            };
            receive(&Message {
                id: WM_COPYDATA,
                wparam: 0,
                lparam: (&raw const data) as isize,
            })
        };
        assert_eq!(hear(1, b"{}"), None);
        assert_eq!(hear(HANDOVER, b"not json"), None);
        assert_eq!(hear(HANDOVER, b"{}"), None);
        let nothing = br#"{"id":"1","start":{"links":[],"at_login":true}}"#;
        assert_eq!(hear(HANDOVER, nothing), Some(TAKEN as isize));
    }
}
