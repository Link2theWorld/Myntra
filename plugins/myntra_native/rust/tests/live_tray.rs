//! The real tray without an interface: how long it takes, and what it leaves behind.
//! What a hand and an eye find there is in `probe/src/tray`.

mod support;

use std::path::{MAIN_SEPARATOR_STR, Path};
use std::sync::mpsc::{Receiver, channel};
use std::time::{Duration, Instant};

use myntra_native::api::common::{FailureKind, Runs};
use myntra_native::api::tray::{
    TrayEvent, TrayEventKind, TrayOutcome, TrayPicture, TrayPlace, TrayRow, TrayRowKind, TraySpeed,
};
use myntra_native::tray::{dismiss, listen, present, set_speed};

fn main() {
    // The menu bar belongs to a program that AppKit knows.
    #[cfg(target_os = "macos")]
    objc2_app_kit::NSApplication::sharedApplication(
        objc2::MainThreadMarker::new().expect("the main thread"),
    );
    support::live(&[
        ("a picture is there in time", || Box::pin(in_time())),
        ("an icon that cannot be read", || Box::pin(broken_icon())),
        ("many pictures leave nothing", || Box::pin(many_pictures())),
        ("the end is the end", || Box::pin(the_end())),
    ]);
}

fn picture(number: usize, label: &str) -> TrayPicture {
    let (folder, kind) = if cfg!(windows) {
        ("windows", "ico")
    } else {
        ("unix", "png")
    };
    let file = format!("assets/images/tray/{folder}/status_{number}.{kind}");
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../..");
    let icon = root.join(file.replace('/', MAIN_SEPARATOR_STR));
    TrayPicture {
        icon_file: icon.to_string_lossy().into_owned(),
        template: false,
        label: label.to_owned(),
        speed: None,
        rows: ["show", "exit"]
            .map(|id| TrayRow {
                id: id.to_owned(),
                label: format!("{label} {id}"),
                kind: TrayRowKind::Plain,
                ticked: false,
                enabled: true,
                shortcut: None,
                runs: Runs::NotifyOnly,
                children: Vec::new(),
            })
            .into(),
    }
}

/// On the X11 screen of a runner there is no tray.
const SHOWN: TrayOutcome = if cfg!(target_os = "linux") {
    TrayOutcome::Retrying
} else {
    TrayOutcome::Shown
};

fn events() -> Receiver<TrayEvent> {
    let (sender, events) = channel();
    listen(move |event| sender.send(event).is_ok());
    events
}

async fn in_time() {
    let events = events();
    let first = Instant::now();
    assert_eq!(present(picture(2, "one")).await, Ok(SHOWN));
    println!("  the first picture took {:?}", first.elapsed());
    for number in [3, 4, 5] {
        tokio::time::sleep(Duration::from_millis(200)).await;
        let change = Instant::now();
        assert_eq!(present(picture(number, "two")).await, Ok(SHOWN));
        println!("  another took {:?}", change.elapsed());
        assert!(change.elapsed() < Duration::from_millis(100));
    }
    let same = Instant::now();
    assert_eq!(present(picture(5, "two")).await, Ok(SHOWN));
    println!("  the same again took {:?}", same.elapsed());
    assert!(same.elapsed() < Duration::from_millis(10));
    let place = if cfg!(target_os = "linux") {
        TrayPlace::Absent
    } else {
        TrayPlace::Present
    };
    let told: Vec<_> = events.try_iter().collect();
    assert!(
        told.iter()
            .all(|event| event.kind == TrayEventKind::PlaceChanged)
    );
    assert_eq!(told.last().and_then(|event| event.place), Some(place));
}

async fn broken_icon() {
    let broken = std::env::temp_dir().join("myntra-broken.ico");
    std::fs::write(&broken, b"not a picture").expect("a file");
    for file in [broken, "nowhere.png".into()] {
        let mut picture = picture(2, "broken");
        picture.icon_file = file.to_string_lossy().into_owned();
        let failure = present(picture).await.expect_err("no picture");
        println!("  {failure:?}");
        assert_eq!(
            (failure.kind, failure.code.as_str()),
            (FailureKind::Invalid, "tray.icon")
        );
        assert!(failure.detail.contains(&*file.to_string_lossy()));
    }
    assert_eq!(present(picture(2, "fine")).await, Ok(SHOWN));
}

async fn many_pictures() {
    async fn show(rounds: usize) {
        for nth in 0..rounds {
            let picture = picture(nth % 6 + 1, &format!("{nth}"));
            assert_eq!(present(picture).await, Ok(SHOWN));
            set_speed(Some(TraySpeed {
                up: format!("{nth} B/s"),
                down: "0 B/s".to_owned(),
            }));
        }
        set_speed(None);
        tokio::time::sleep(Duration::from_millis(1200)).await;
    }
    show(12).await;
    let before = objects();
    show(120).await;
    println!("  {before:?} objects before, {:?} after", objects());
    assert_eq!(objects(), before);
}

/// What the program holds of the two kinds that Windows gives 10000 of.
#[cfg(windows)]
fn objects() -> [u32; 2] {
    use windows_sys::Win32::System::Threading::GetCurrentProcess;
    #[link(name = "user32")]
    unsafe extern "system" {
        fn GetGuiResources(process: *mut core::ffi::c_void, kind: u32) -> u32;
    }
    // SAFETY: the handle of this process is always good.
    [0, 1].map(|kind| unsafe { GetGuiResources(GetCurrentProcess(), kind) })
}

/// Files, of which each picture opens some.
#[cfg(unix)]
fn objects() -> usize {
    std::fs::read_dir("/dev/fd").map_or(0, Iterator::count)
}

async fn the_end() {
    let leaving = Instant::now();
    assert!(dismiss().await);
    println!("  leaving took {:?}", leaving.elapsed());
    assert!(leaving.elapsed() < Duration::from_secs(1));
    let failure = present(picture(2, "late")).await.expect_err("it is over");
    assert_eq!(failure.code, "tray.dismissed");
    assert!(dismiss().await);
}
