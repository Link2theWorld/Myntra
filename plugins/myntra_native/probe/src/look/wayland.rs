//! Windows on Wayland, which only the desktop itself can count: GNOME evaluates a
//! question while it runs with `--unsafe-mode`, and KWin runs a script that calls back.

use std::time::Duration;

use serde_json::Value;
use tokio::sync::mpsc::{UnboundedSender, unbounded_channel};
use zbus::Connection;

use super::Seen;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Desktop {
    Gnome,
    Kde,
}

impl Desktop {
    /// `None` on X11 and on any other desktop, which nobody can ask.
    pub fn of_wayland() -> Option<Self> {
        std::env::var_os("WAYLAND_DISPLAY")?;
        match std::env::var("XDG_CURRENT_DESKTOP").ok()?.as_str() {
            "GNOME" => Some(Self::Gnome),
            "KDE" => Some(Self::Kde),
            _ => None,
        }
    }
}

pub fn windows_of(pid: u32) -> Option<Vec<Seen>> {
    let desktop = Desktop::of_wayland()?;
    let found = match desktop {
        Desktop::Gnome => evaluate_in_gnome(&gnome_question(pid)),
        Desktop::Kde => wait_for(ask_kwin(pid)),
    };
    let found = found.unwrap_or_else(|error| panic!("{desktop:?} did not say: {error}"));
    Some(read(&found))
}

/// The value of a script in GNOME Shell, as JSON.
pub fn evaluate_in_gnome(script: &str) -> zbus::Result<String> {
    wait_for(ask_shell(script))
}

fn wait_for<T>(answer: impl Future<Output = T>) -> T {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .expect("a runtime")
        .block_on(answer)
}

fn read(found: &str) -> Vec<Seen> {
    let found: Value = serde_json::from_str(found).expect("JSON");
    let windows = found.as_array().expect("a list");
    let number = |window: &Value, name: &str| window[name].as_f64().expect("a number");
    windows
        .iter()
        .map(|window| Seen {
            title: window["title"].as_str().unwrap_or_default().to_owned(),
            left: number(window, "left"),
            top: number(window, "top"),
            width: number(window, "width"),
            height: number(window, "height"),
        })
        .collect()
}

fn gnome_question(pid: u32) -> String {
    format!(
        "global.get_window_actors().map(actor => actor.meta_window)
            .filter(window => window.get_pid() === {pid} && !window.minimized)
            .map(window => {{
                const at = window.get_frame_rect();
                return {{title: window.get_title(), left: at.x, top: at.y,
                    width: at.width, height: at.height}};
            }})"
    )
}

async fn ask_shell(script: &str) -> zbus::Result<String> {
    let shell = "org.gnome.Shell";
    let connection = Connection::session().await?;
    let answer = connection
        .call_method(
            Some(shell),
            "/org/gnome/Shell",
            Some(shell),
            "Eval",
            &(script,),
        )
        .await?;
    let (is_done, found): (bool, String) = answer.body().deserialize()?;
    if is_done {
        Ok(found)
    } else {
        Err(zbus::Error::Failure(found))
    }
}

struct Listener(UnboundedSender<String>);

#[zbus::interface(name = "myntra.Probe")]
impl Listener {
    fn windows(&self, found: String) {
        let _ = self.0.send(found);
    }
}

async fn ask_kwin(pid: u32) -> zbus::Result<String> {
    let (sender, mut answers) = unbounded_channel();
    let connection = zbus::connection::Builder::session()
        .serve_at("/", Listener(sender))
        .build()
        .await?;
    let us = connection
        .unique_name()
        .map(ToString::to_string)
        .unwrap_or_default();
    let script = format!(
        "callDBus('{us}', '/', 'myntra.Probe', 'Windows', JSON.stringify(
            workspace.windowList()
                .filter(window => window.pid === {pid} && !window.minimized)
                .map(window => ({{title: window.caption,
                    left: window.frameGeometry.x, top: window.frameGeometry.y,
                    width: window.frameGeometry.width,
                    height: window.frameGeometry.height}}))));"
    );
    let name = format!("myntra-probe-{}", us.replace([':', '.'], "-"));
    let file = std::env::temp_dir().join(format!("{name}.js"));
    std::fs::write(&file, script).map_err(|error| zbus::Error::InputOutput(error.into()))?;
    let to = Some("org.kde.KWin");
    let scripting = Some("org.kde.kwin.Scripting");
    let path = file.to_string_lossy().into_owned();
    let loaded: i32 = connection
        .call_method(to, "/Scripting", scripting, "loadScript", &(path, &name))
        .await?
        .body()
        .deserialize()?;
    let running = format!("/Scripting/Script{loaded}");
    let started = connection
        .call_method(to, running, Some("org.kde.kwin.Script"), "run", &())
        .await;
    let found = tokio::time::timeout(Duration::from_secs(5), answers.recv()).await;
    connection
        .call_method(to, "/Scripting", scripting, "unloadScript", &(&name,))
        .await?;
    let _ = std::fs::remove_file(&file);
    started?;
    found
        .ok()
        .flatten()
        .ok_or_else(|| zbus::Error::Failure("the script never called".into()))
}
