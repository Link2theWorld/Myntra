use crate::api::common::{Failure, unfinished};
use crate::api::tray::{TrayEvent, TrayOutcome, TrayPicture, TraySpeed};

pub fn listen(_sink: impl Fn(TrayEvent) -> bool + Send + 'static) {}

pub async fn present(_picture: TrayPicture) -> Result<TrayOutcome, Failure> {
    unfinished("tray.unfinished")
}

pub fn set_speed(_speed: Option<TraySpeed>) {}

pub async fn dismiss() -> bool {
    true
}
