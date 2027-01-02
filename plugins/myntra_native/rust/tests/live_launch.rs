//! What the system keeps of the start at login and of the links, and who may change it.
//! How a start reaches the one that runs is in `probe/src/launch.rs`.

#![allow(clippy::unwrap_used)]

mod support;

use myntra_native::api::launch::{AutostartStatus, AutostartWish};
use myntra_native::launch;

fn main() {
    support::live(&[
        #[cfg(not(target_os = "macos"))]
        ("the entry of an older version", || Box::pin(older_entry())),
        #[cfg(not(target_os = "macos"))]
        ("what is off in the system stays off", || {
            Box::pin(off_in_the_system())
        }),
        #[cfg(not(target_os = "macos"))]
        ("the last wish counts", || Box::pin(last_wish())),
        #[cfg(windows)]
        ("a scheme is taken from nobody", || {
            Box::pin(system::schemes())
        }),
        #[cfg(windows)]
        ("an uninstaller takes its own along", || {
            Box::pin(system::uninstaller())
        }),
        #[cfg(windows)]
        (
            "a number out of the registry",
            || Box::pin(system::number()),
        ),
        #[cfg(target_os = "macos")]
        ("outside an app there is no entry", || Box::pin(no_entry())),
    ]);
}

async fn start(wanted: bool, last_written: Option<&str>) -> AutostartStatus {
    launch::reconcile_autostart(AutostartWish {
        enabled: wanted,
        version: "6.0.0".to_owned(),
        last_written_version: last_written.map(str::to_owned),
    })
    .await
    .unwrap()
}

#[cfg(target_os = "macos")]
async fn no_entry() {
    assert_eq!(
        launch::read_autostart().await.unwrap(),
        AutostartStatus::Disabled
    );
    assert_eq!(start(false, None).await, AutostartStatus::Disabled);
}

#[cfg(not(target_os = "macos"))]
async fn older_entry() {
    use AutostartStatus::{Disabled, Enabled};
    system::clear();
    assert_eq!(launch::read_autostart().await.unwrap(), Disabled);

    system::write_as_before();
    assert_eq!(launch::read_autostart().await.unwrap(), Enabled);
    assert_eq!(start(true, None).await, Enabled);
    println!("  {}", system::entry());
    system::assert_current();

    assert_eq!(launch::write_autostart(false).await.unwrap(), Disabled);
    system::assert_nothing_left();
    assert_eq!(launch::write_autostart(false).await.unwrap(), Disabled);

    system::write_as_before();
    assert_eq!(launch::write_autostart(true).await.unwrap(), Enabled);
    system::assert_current();
    system::clear();

    assert_eq!(start(true, Some("6.0.0")).await, Disabled);
    system::assert_nothing_left();
    assert_eq!(start(true, Some("5.2.0")).await, Enabled);
    assert_eq!(start(false, Some("6.0.0")).await, Disabled);
    system::assert_nothing_left();
}

#[cfg(not(target_os = "macos"))]
async fn off_in_the_system() {
    use AutostartStatus::{Enabled, TurnedOffBySystem};
    for is_older in [true, false] {
        system::clear();
        if is_older {
            system::write_as_before();
        } else {
            launch::write_autostart(true).await.unwrap();
        }
        system::turn_off();
        let before = system::entry();
        assert_eq!(launch::read_autostart().await.unwrap(), TurnedOffBySystem);
        for last_written in [None, Some("5.2.0"), Some("6.0.0")] {
            assert_eq!(start(true, last_written).await, TurnedOffBySystem);
        }
        assert_eq!(system::entry(), before);
        assert_eq!(launch::write_autostart(true).await.unwrap(), Enabled);
        system::assert_current();
    }
    launch::write_autostart(false).await.unwrap();
    system::assert_nothing_left();
}

#[cfg(not(target_os = "macos"))]
async fn last_wish() {
    system::clear();
    let wish = launch::write_autostart;
    for _ in 0..10 {
        let (_, _, last) = tokio::join!(biased; wish(true), wish(false), wish(true));
        assert_eq!(last.unwrap(), AutostartStatus::Enabled);
        system::assert_current();
        let (_, _, last) = tokio::join!(biased; wish(false), wish(true), wish(false));
        assert_eq!(last.unwrap(), AutostartStatus::Disabled);
        system::assert_nothing_left();
    }
}

#[cfg(windows)]
mod system {
    use super::launch;
    use myntra_native::base::win::RegKey;
    use windows_sys::Win32::System::Registry::{HKEY_CURRENT_USER, KEY_ALL_ACCESS};

    const NAME: &str = "Myntra Stage";
    const SCHEME: &str = "myntra-stage";
    const RUN: &str = r"Software\Microsoft\Windows\CurrentVersion\Run";
    const APPROVED: &str =
        r"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";

    fn key(path: &str) -> RegKey {
        RegKey::create(HKEY_CURRENT_USER, path, KEY_ALL_ACCESS).unwrap()
    }

    fn program() -> String {
        std::env::current_exe().unwrap().display().to_string()
    }

    pub fn clear() {
        key(RUN).delete_value(NAME).unwrap();
        key(APPROVED).delete_value(NAME).unwrap();
    }

    pub fn write_as_before() {
        key(RUN).write_string(NAME, &program()).unwrap();
    }

    /// As the task manager leaves it, with the time behind.
    pub fn turn_off() {
        let state = [3, 0, 0, 0, 0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0xdb, 1];
        key(APPROVED).write_binary(NAME, &state).unwrap();
    }

    pub fn entry() -> String {
        format!(
            "{:?} {:?}",
            key(RUN).string(NAME),
            key(APPROVED).binary(NAME)
        )
    }

    pub fn assert_current() {
        let program = program();
        let wanted = format!(r#""{program}" --started-at-login"#);
        let own = key(RUN)
            .enum_string_values()
            .into_iter()
            .filter(|(_, command)| command.contains(&program))
            .collect::<Vec<_>>();
        assert_eq!(own, [(NAME.to_owned(), wanted)]);
        let approved = key(APPROVED).binary(NAME).unwrap();
        assert_eq!(approved, [2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
    }

    pub fn assert_nothing_left() {
        assert!(!key(RUN).has_value(NAME) && !key(APPROVED).has_value(NAME));
    }

    pub async fn schemes() {
        let class = format!(r"Software\Classes\{SCHEME}");
        let command = format!(r"{class}\shell\open\command");
        let claim = |by: &str| {
            key(&class).write_string("URL Protocol", "").unwrap();
            key(&command).write_string("", by).unwrap();
        };
        let now = || key(&command).string("").unwrap();
        let ours = format!(r#""{}" "%1""#, program());
        let root = RegKey::create(HKEY_CURRENT_USER, "", KEY_ALL_ACCESS).unwrap();
        root.delete_tree(&class).unwrap();

        assert_eq!(launch::register_schemes().await.unwrap(), [SCHEME]);
        assert_eq!(now(), ours);
        assert_eq!(key(&class).string("URL Protocol").unwrap(), "");

        let other = r#""C:\Windows\notepad.exe" "%1""#;
        claim(other);
        assert!(launch::register_schemes().await.unwrap().is_empty());
        assert_eq!(now(), other);

        claim(r#""C:\gone\other.exe" "%1""#);
        assert_eq!(launch::register_schemes().await.unwrap(), [SCHEME]);
        assert_eq!(now(), ours);

        // Without quotes and in other letters, as an older version may have had it.
        claim(&format!("{} %1", program().to_uppercase()));
        assert_eq!(launch::register_schemes().await.unwrap(), [SCHEME]);
        assert_eq!(now(), ours);
        root.delete_tree(&class).unwrap();
    }

    pub async fn uninstaller() {
        let class = format!(r"Software\Classes\{SCHEME}");
        let command = format!(r"{class}\shell\open\command");
        launch::write_autostart(true).await.unwrap();
        launch::register_schemes().await.unwrap();
        assert_eq!(launch::forget(), 0);
        assert_nothing_left();
        assert!(RegKey::open(HKEY_CURRENT_USER, &class).is_none());

        let other = r#""C:\Windows\notepad.exe" "%1""#;
        key(RUN).write_string(NAME, other).unwrap();
        key(&command).write_string("", other).unwrap();
        assert_eq!(launch::forget(), 0);
        assert_eq!(key(RUN).string(NAME).unwrap(), other);
        assert_eq!(key(&command).string("").unwrap(), other);
        clear();
        let root = RegKey::create(HKEY_CURRENT_USER, "", KEY_ALL_ACCESS).unwrap();
        root.delete_tree(&class).unwrap();
    }

    pub async fn number() {
        let key = r"SOFTWARE\Microsoft\Windows NT\CurrentVersion";
        let read = |key: &str, value: &str| launch::machine_dword(key.into(), value.into());
        assert_eq!(read(key, "CurrentMajorVersionNumber").await, Some(10));
        assert_eq!(read(key, "ProductName").await, None);
        assert_eq!(read(key, "NoSuchValue").await, None);
        assert_eq!(read(r"SOFTWARE\NoSuchKey", "x").await, None);
        let policy = r"SYSTEM\CurrentControlSet\Control\CI\Policy";
        let state = read(policy, "VerifiedAndReputablePolicyState").await;
        println!("  Smart App Control: {state:?}");
    }
}

#[cfg(target_os = "linux")]
mod system {
    use std::path::PathBuf;

    fn path() -> PathBuf {
        PathBuf::from(std::env::var_os("HOME").unwrap())
            .join(".config/autostart/Myntra Stage.desktop")
    }

    fn program() -> String {
        std::env::current_exe().unwrap().display().to_string()
    }

    pub fn clear() {
        let _ = std::fs::remove_file(path());
    }

    pub fn write_as_before() {
        let file = format!(
            "[Desktop Entry]\nType=Application\nName=Myntra Stage\nComment=Myntra Stage\n\
             Exec={}\nStartupNotify=false\nTerminal=false\n",
            program()
        );
        std::fs::create_dir_all(path().parent().unwrap()).unwrap();
        std::fs::write(path(), file).unwrap();
    }

    pub fn turn_off() {
        let file = entry() + "X-GNOME-Autostart-enabled=false\n";
        std::fs::write(path(), file).unwrap();
    }

    pub fn entry() -> String {
        std::fs::read_to_string(path()).unwrap()
    }

    pub fn assert_current() {
        let file = entry();
        assert!(file.contains(&format!("\nExec=\"{}\" --started-at-login\n", program())));
        assert!(!file.contains("enabled=false"));
        let folder = path();
        let files = std::fs::read_dir(folder.parent().unwrap()).unwrap();
        assert_eq!(files.count(), 1);
    }

    pub fn assert_nothing_left() {
        let folder = path();
        assert!(!folder.exists());
        let files = std::fs::read_dir(folder.parent().unwrap()).unwrap();
        assert_eq!(files.count(), 0);
    }
}
