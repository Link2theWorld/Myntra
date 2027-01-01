//! One connection to each bus for all the blocks. The tray has its own, because it
//! takes a name there.

use tokio::sync::Mutex;
use zbus::Connection;

use super::{Failure, FailureKind};

static SESSION: Mutex<Option<Connection>> = Mutex::const_new(None);
static SYSTEM: Mutex<Option<Connection>> = Mutex::const_new(None);

/// A new connection when the last one was lost, so ask again rather than keep one.
pub async fn session() -> Result<Connection, Failure> {
    shared(&SESSION, "bus.no-session", Connection::session()).await
}

pub async fn system() -> Result<Connection, Failure> {
    shared(&SYSTEM, "bus.no-system", Connection::system()).await
}

async fn shared(
    kept: &Mutex<Option<Connection>>,
    code: &'static str,
    connect: impl Future<Output = zbus::Result<Connection>>,
) -> Result<Connection, Failure> {
    let mut kept = kept.lock().await;
    if let Some(connection) = kept.as_ref().filter(|connection| !connection.is_closed()) {
        return Ok(connection.clone());
    }
    let connection = connect
        .await
        .map_err(|error| Failure::new(FailureKind::NotReady, code).with_detail(error))?;
    *kept = Some(connection.clone());
    Ok(connection)
}
