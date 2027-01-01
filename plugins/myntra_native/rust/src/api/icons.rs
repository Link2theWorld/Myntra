use super::common::Failure;
use crate::icons;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AppIconKind {
    Own,
    Generic,
    None,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AppIcon {
    pub kind: AppIconKind,
    pub file: Option<String>,
}

pub async fn app_icon(program: String, pid: Option<u32>, pixels: u32) -> Result<AppIcon, Failure> {
    icons::find(program, pid, pixels).await
}
