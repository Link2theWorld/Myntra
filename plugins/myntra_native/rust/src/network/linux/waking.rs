use std::time::Duration;

use futures_util::StreamExt;
use zbus::{MatchRule, MessageStream, message};

use crate::base::{background, bus};

const PAUSE: Duration = Duration::from_secs(30);

pub fn hear_waking(woke: fn()) {
    background::spawn(async move {
        loop {
            // A computer without the bus or without systemd has nobody to say so.
            if let Err(error) = follow(woke).await {
                log::warn!("nobody will say that the computer woke up: {error}");
                return;
            }
            tokio::time::sleep(PAUSE).await;
        }
    });
}

async fn follow(woke: fn()) -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
    let bus = bus::system().await?;
    let sleep = MatchRule::builder()
        .msg_type(message::Type::Signal)
        .sender("org.freedesktop.login1")
        .path("/org/freedesktop/login1")
        .interface("org.freedesktop.login1.Manager")
        .member("PrepareForSleep")
        .build()?;
    let mut signals = MessageStream::for_match_rule(sleep, &bus, None).await?;
    while let Some(Ok(signal)) = signals.next().await {
        let is_going_to_sleep = signal.body().deserialize::<bool>().unwrap_or(true);
        if !is_going_to_sleep {
            woke();
        }
    }
    Ok(())
}
