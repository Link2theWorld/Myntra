use std::time::Duration;

use tokio::io::AsyncWriteExt;
use tokio::net::windows::named_pipe::{ClientOptions, NamedPipeClient};
use windows_sys::Win32::Foundation::ERROR_PIPE_BUSY;

use super::http;
use crate::api::helper_pipe::HelperPipeResponse;

const INITIAL_BUSY_BACKOFF_MS: u64 = 5;
const MAX_BUSY_BACKOFF_MS: u64 = 50;

pub async fn request(
    pipe_name: String,
    method: String,
    path: String,
    headers: Vec<(String, String)>,
    body: Option<Vec<u8>>,
    timeout_ms: u64,
) -> Result<HelperPipeResponse, String> {
    if pipe_name.trim().is_empty() {
        return Err("helper pipe name cannot be empty".to_string());
    }
    let encoded = http::encode_request(&method, &path, &headers, body.as_deref())?;
    let is_head = method.eq_ignore_ascii_case("HEAD");
    let timeout = Duration::from_millis(timeout_ms.max(1));

    tokio::time::timeout(timeout, async move {
        let mut pipe = connect_with_retry(&pipe_name).await?;
        pipe.write_all(&encoded)
            .await
            .map_err(|error| format!("failed to write helper pipe request: {error}"))?;
        pipe.flush()
            .await
            .map_err(|error| format!("failed to flush helper pipe request: {error}"))?;
        http::read_response(&mut pipe, is_head).await
    })
    .await
    .map_err(|_| format!("helper pipe request timed out after {timeout_ms}ms"))?
}

async fn connect_with_retry(pipe_name: &str) -> Result<NamedPipeClient, String> {
    let mut backoff_ms = INITIAL_BUSY_BACKOFF_MS;
    loop {
        match ClientOptions::new().open(pipe_name) {
            Ok(client) => return Ok(client),
            Err(error) if error.raw_os_error() == Some(ERROR_PIPE_BUSY as i32) => {
                tokio::time::sleep(Duration::from_millis(backoff_ms)).await;
                backoff_ms = (backoff_ms * 2).min(MAX_BUSY_BACKOFF_MS);
            }
            Err(error) => {
                return Err(format!("failed to connect to helper pipe: {error}"));
            }
        }
    }
}
