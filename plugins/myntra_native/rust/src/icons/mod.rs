use crate::api::common::{Failure, unfinished};
use crate::api::icons::AppIcon;

pub async fn find(_program: String, _pid: Option<u32>, _pixels: u32) -> Result<AppIcon, Failure> {
    unfinished("icons.unfinished")
}
