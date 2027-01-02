use flutter_rust_bridge::frb;

use super::common::Failure;
use crate::helper;

/// `ticket` names the request for [`helper_cancel`]; the interface picks it.
#[derive(Clone, PartialEq, Eq)]
pub struct HelperRequest {
    pub ticket: u32,
    pub method: String,
    pub path: String,
    pub body: Option<String>,
    pub connect_ms: u32,
    pub reply_ms: u32,
}

#[derive(Clone, PartialEq, Eq)]
pub struct HelperReply {
    pub status: u16,
    pub protocol: Option<String>,
    pub body: String,
}

pub async fn helper_send(request: HelperRequest) -> Result<HelperReply, Failure> {
    helper::send(request).await
}

#[frb(sync)]
pub fn helper_cancel(ticket: u32) {
    helper::cancel(ticket);
}

pub async fn helper_is_running(pid: u32) -> bool {
    helper::is_running(pid)
}
