#[cfg(any(windows, test))]
mod http;
#[cfg(windows)]
mod windows;

use std::collections::HashMap;
use std::sync::{Mutex, MutexGuard, PoisonError};

use tokio::sync::oneshot;

use crate::api::helper::{HelperReply, HelperRequest};
use crate::base::{Failure, FailureKind};

/// The way out of each request on its way, by its ticket.
static WAITING: Mutex<Option<HashMap<u32, oneshot::Sender<()>>>> = Mutex::new(None);

pub async fn send(request: HelperRequest) -> Result<HelperReply, Failure> {
    let ticket = request.ticket;
    let (cancel, cancelled) = oneshot::channel();
    waiting()
        .get_or_insert_default()
        .insert(request.ticket, cancel);
    let reply = tokio::select! {
        reply = exchange(request) => reply,
        // Dropping the exchange closes the connection, and the Helper sees it go.
        _ = cancelled => Err(Failure::closed("helper.cancelled")),
    };
    if let Some(waiting) = waiting().as_mut() {
        waiting.remove(&ticket);
    }
    reply
}

pub fn cancel(ticket: u32) {
    let cancel = waiting()
        .as_mut()
        .and_then(|waiting| waiting.remove(&ticket));
    if let Some(cancel) = cancel {
        let _ = cancel.send(());
    }
}

fn waiting() -> MutexGuard<'static, Option<HashMap<u32, oneshot::Sender<()>>>> {
    WAITING.lock().unwrap_or_else(PoisonError::into_inner)
}

#[cfg(windows)]
async fn exchange(request: HelperRequest) -> Result<HelperReply, Failure> {
    const PROTOCOL: &str = "x-flclash-helper-protocol";

    let service = crate::base::edition::chosen()?.windows_helper;
    let headers = match request.body {
        Some(_) => vec![("Content-Type".to_owned(), "application/json".to_owned())],
        None => Vec::new(),
    };
    let response = windows::request(
        format!(r"\\.\pipe\{service}"),
        request.method,
        request.path,
        headers,
        request.body.map(String::into_bytes),
        u64::from(request.connect_ms) + u64::from(request.reply_ms),
    )
    .await
    .map_err(|error| Failure::new(FailureKind::Other, "helper.failed").with_detail(error))?;
    Ok(HelperReply {
        status: response.status,
        protocol: response
            .headers
            .into_iter()
            .find(|(name, _)| name.eq_ignore_ascii_case(PROTOCOL))
            .map(|(_, value)| value),
        body: String::from_utf8(response.body)
            .map_err(|_| Failure::new(FailureKind::Invalid, "helper.not-text"))?,
    })
}

#[cfg(not(windows))]
async fn exchange(_request: HelperRequest) -> Result<HelperReply, Failure> {
    Err(Failure::new(FailureKind::Unsupported, "helper.unfinished"))
}
