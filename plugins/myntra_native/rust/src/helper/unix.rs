use std::io::ErrorKind;

use tokio::net::UnixStream;

use super::http::broken;
use crate::base::{Failure, FailureKind, edition};

const ROOT: u32 = 0;

pub async fn reach() -> Result<UnixStream, Failure> {
    let edition = edition::chosen()?;
    let address = if cfg!(target_os = "macos") {
        edition.mac_helper
    } else {
        edition.linux_helper
    };
    if address.is_empty() {
        return Err(Failure::unsupported("helper.not-there"));
    }
    reach_at(address, ROOT).await
}

/// The folder keeps others from taking the address, and this finds out if they did.
async fn reach_at(address: &str, account: u32) -> Result<UnixStream, Failure> {
    let line = UnixStream::connect(address)
        .await
        .map_err(|error| match error.kind() {
            ErrorKind::NotFound | ErrorKind::ConnectionRefused => {
                let mut failure = Failure::from_io("helper.not-there", &error);
                failure.kind = FailureKind::NotReady;
                failure
            }
            ErrorKind::PermissionDenied => Failure::from_io("helper.denied", &error),
            _ => broken(&error),
        })?;
    let served_by = line.peer_cred().map_err(|error| broken(&error))?.uid();
    if served_by == account {
        Ok(line)
    } else {
        Err(Failure::new(FailureKind::Denied, "helper.impostor")
            .with_detail(format!("account {served_by} answers there")))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Duration;
    use tokio::io::AsyncReadExt;
    use tokio::net::UnixListener;

    fn account() -> u32 {
        // SAFETY: has no preconditions.
        unsafe { libc::geteuid() }
    }

    fn served() -> (tempfile::TempDir, String, UnixListener) {
        let folder = tempfile::tempdir_in("/tmp").unwrap();
        let address = folder.path().join("helper").to_str().unwrap().to_owned();
        let listener = UnixListener::bind(&address).unwrap();
        (folder, address, listener)
    }

    #[tokio::test]
    async fn somebody_else_at_the_address_hears_nothing() {
        let (_folder, address, listener) = served();
        let refused = reach_at(&address, account() + 1).await.unwrap_err();
        assert_eq!(refused.code, "helper.impostor");
        let (mut line, _) = listener.accept().await.unwrap();
        let mut heard = Vec::new();
        line.read_to_end(&mut heard).await.unwrap();
        assert!(heard.is_empty());

        assert!(reach_at(&address, account()).await.is_ok());
    }

    #[tokio::test]
    async fn no_helper_is_told_apart_from_one_that_may_not_be_reached() {
        let missing = reach_at("/no/such/helper", ROOT).await.unwrap_err();
        assert_eq!(missing.code, "helper.not-there");
        assert_eq!(missing.kind, FailureKind::NotReady);

        let (_folder, address, listener) = served();
        drop(listener);
        let left = reach_at(&address, ROOT).await.unwrap_err();
        assert_eq!(left.code, "helper.not-there");
    }

    #[tokio::test]
    async fn looking_takes_no_time_when_nobody_is_there() {
        let begin = tokio::time::Instant::now();
        let _ = reach_at("/no/such/helper", ROOT).await;
        assert!(begin.elapsed() < Duration::from_millis(100));
    }
}
