use std::collections::HashMap;
use std::hash::Hash;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, SystemTime};

use tokio::sync::{OnceCell, Semaphore};

use super::shelf::{GROWTH, Name, Shelf};
use super::system::{Asked, Drawn, Source};
use crate::api::icons::{AppIcon, AppIconKind};
use crate::base::{Failure, background};

/// The threads for what blocks are eight for all of Myntra, and a page full of icons
/// leaves the others theirs.
const LOCATING: usize = 2;
const DRAWING: usize = 4;

/// Programs without an icon of their own that are remembered, far more than there are.
const MOST_PLAIN: usize = 4096;

type Flight = Arc<OnceCell<Result<Seen, Failure>>>;

pub struct Finder<S: Source> {
    source: S,
    shelf: Shelf,
    tidy_after: Duration,
    locating: Semaphore,
    drawing: Semaphore,
    flights: Mutex<HashMap<Name, Flight>>,
    /// Without an icon of their own, until something about them changes.
    plain: Mutex<HashMap<Name, Seen>>,
    has_started: AtomicBool,
    grown: AtomicU64,
}

#[derive(Clone, Debug)]
enum Seen {
    Icon(PathBuf),
    /// To be shown with the icon for programs in general.
    General,
    Nothing,
}

enum Look<O> {
    Seen(Seen),
    New(Job<O>),
}

struct Job<O> {
    origin: O,
    name: Name,
    pixels: u32,
}

impl<S: Source> Finder<S> {
    pub fn new(source: S, folder: PathBuf, tidy_after: Duration) -> Arc<Self> {
        Arc::new(Self {
            source,
            shelf: Shelf::new(folder),
            tidy_after,
            locating: Semaphore::new(LOCATING),
            drawing: Semaphore::new(DRAWING),
            flights: Mutex::default(),
            plain: Mutex::default(),
            has_started: AtomicBool::new(false),
            grown: AtomicU64::new(0),
        })
    }

    pub async fn find(self: &Arc<Self>, asked: Asked) -> Result<AppIcon, Failure> {
        self.tidy_later();
        let is_general = asked.program.is_empty();
        let pixels = asked.pixels;
        let look = self
            .work(&self.locating, move |finder| finder.look(&asked))
            .await?;
        let seen = match look {
            Look::Seen(seen) => seen,
            Look::New(job) => self.read(job).await?,
        };
        let (kind, file) = match seen {
            Seen::Icon(file) if is_general => (AppIconKind::Generic, Some(file)),
            Seen::Icon(file) => (AppIconKind::Own, Some(file)),
            Seen::General if !is_general => {
                let general = Asked {
                    program: String::new(),
                    pid: None,
                    pixels,
                };
                return Box::pin(self.find(general)).await;
            }
            Seen::General | Seen::Nothing => (AppIconKind::None, None),
        };
        Ok(AppIcon {
            kind,
            file: file.map(|file| file.to_string_lossy().into_owned()),
        })
    }

    fn look(&self, asked: &Asked) -> Result<Look<S::Origin>, Failure> {
        let Some(subject) = self.source.locate(asked)? else {
            return Ok(Look::Seen(Seen::Nothing));
        };
        let name = Name::new(&subject.id, &subject.state, asked.pixels);
        let known = self.shelf.find(&name).map(Seen::Icon);
        if let Some(seen) = known.or_else(|| locked(&self.plain).get(&name).cloned()) {
            return Ok(Look::Seen(seen));
        }
        Ok(Look::New(Job {
            origin: subject.origin,
            name,
            pixels: asked.pixels,
        }))
    }

    /// Whoever asks for the same icon in the meantime waits for this answer.
    async fn read(self: &Arc<Self>, job: Job<S::Origin>) -> Result<Seen, Failure> {
        let name = job.name.clone();
        let flight = locked(&self.flights)
            .entry(name.clone())
            .or_default()
            .clone();
        let seen = flight
            .get_or_init(|| self.work(&self.drawing, move |finder| finder.draw(&job)))
            .await
            .clone();
        let mut flights = locked(&self.flights);
        if flights
            .get(&name)
            .is_some_and(|last| Arc::ptr_eq(last, &flight))
        {
            flights.remove(&name);
        }
        seen
    }

    fn draw(self: &Arc<Self>, job: &Job<S::Origin>) -> Result<Seen, Failure> {
        if let Some(file) = self.shelf.find(&job.name) {
            return Ok(Seen::Icon(file));
        }
        let seen = match self.source.draw(&job.origin, job.pixels)? {
            Some(Drawn::Own(png)) => {
                let file = self
                    .shelf
                    .put(&job.name, &png)
                    .map_err(|error| Failure::from_io("icons.unwritable", &error))?;
                self.has_grown(png.len() as u64);
                return Ok(Seen::Icon(file));
            }
            Some(Drawn::General) => Seen::General,
            None => Seen::Nothing,
        };
        let mut plain = locked(&self.plain);
        if plain.len() >= MOST_PLAIN {
            plain.clear();
        }
        plain.insert(job.name.clone(), seen.clone());
        Ok(seen)
    }

    async fn work<T: Send + 'static>(
        self: &Arc<Self>,
        turns: &Semaphore,
        work: impl FnOnce(&Arc<Self>) -> Result<T, Failure> + Send + 'static,
    ) -> Result<T, Failure> {
        let _turn = turns.acquire().await;
        let finder = self.clone();
        background::blocking(move || work(&finder)).await
    }

    /// Not while Myntra starts, and not at all when nobody looks at icons.
    fn tidy_later(self: &Arc<Self>) {
        if !self.has_started.swap(true, Ordering::SeqCst) {
            let finder = self.clone();
            background::spawn(async move {
                tokio::time::sleep(finder.tidy_after).await;
                finder.tidy().await;
            });
        }
    }

    fn has_grown(self: &Arc<Self>, bytes: u64) {
        let before = self.grown.fetch_add(bytes, Ordering::SeqCst);
        if before < GROWTH && before + bytes >= GROWTH {
            let finder = self.clone();
            background::spawn(async move { finder.tidy().await });
        }
    }

    async fn tidy(self: &Arc<Self>) {
        self.grown.store(0, Ordering::SeqCst);
        let tidied = self
            .work(&self.locating, |finder| {
                finder
                    .shelf
                    .tidy(SystemTime::now())
                    .map_err(|error| Failure::from_io("icons.untidied", &error))
            })
            .await;
        if let Err(failure) = tidied {
            log::info!("the icons were not tidied: {failure}");
        }
    }
}

fn locked<K: Eq + Hash, V>(map: &Mutex<HashMap<K, V>>) -> MutexGuard<'_, HashMap<K, V>> {
    map.lock().unwrap_or_else(PoisonError::into_inner)
}

#[cfg(test)]
mod tests {
    use super::super::system::{Subject, state_of};
    use super::*;
    use crate::base::FailureKind;
    use std::fs;
    use std::sync::atomic::AtomicU32;
    use std::thread;

    const SOON: Duration = Duration::from_millis(50);
    const LATER: Duration = Duration::from_secs(600);

    /// A program is a file, whose first word says what there is to draw, and two
    /// programs in one folder are one app.
    struct Folder {
        drawn: AtomicU32,
        at_once: AtomicU32,
        most_at_once: AtomicU32,
    }

    impl Source for Folder {
        type Origin = PathBuf;

        fn locate(&self, asked: &Asked) -> Result<Option<Subject<PathBuf>>, Failure> {
            let path = PathBuf::from(&asked.program);
            if asked.program.is_empty() {
                return Ok(Some(Subject {
                    id: "general".to_owned(),
                    state: String::new(),
                    origin: path,
                }));
            }
            let origin = path.with_extension("app");
            Ok(state_of(&origin)?.map(|state| Subject {
                id: origin.to_string_lossy().into_owned(),
                state,
                origin,
            }))
        }

        fn draw(&self, origin: &PathBuf, pixels: u32) -> Result<Option<Drawn>, Failure> {
            self.drawn.fetch_add(1, Ordering::SeqCst);
            let at_once = self.at_once.fetch_add(1, Ordering::SeqCst) + 1;
            self.most_at_once.fetch_max(at_once, Ordering::SeqCst);
            thread::sleep(Duration::from_millis(20));
            self.at_once.fetch_sub(1, Ordering::SeqCst);
            let content = if origin.as_os_str().is_empty() {
                "own general".to_owned()
            } else {
                fs::read_to_string(origin).unwrap()
            };
            match content.split(' ').next().unwrap() {
                "own" => Ok(Some(Drawn::Own(png(&content, pixels)))),
                "general" => Ok(Some(Drawn::General)),
                "none" => Ok(None),
                "broken" => Err(Failure::new(FailureKind::TimedOut, "icons.unreadable")),
                _ => panic!("no such thing"),
            }
        }
    }

    fn png(content: &str, pixels: u32) -> Vec<u8> {
        let mut rgba = vec![9; (pixels * pixels * 4) as usize];
        rgba[..content.len()].copy_from_slice(content.as_bytes());
        super::super::picture::Picture { side: pixels, rgba }
            .png()
            .unwrap()
    }

    struct Rig {
        dir: tempfile::TempDir,
        finder: Arc<Finder<Folder>>,
    }

    impl Rig {
        fn new() -> Self {
            let dir = tempfile::tempdir().unwrap();
            let finder = Self::finder(&dir, LATER);
            Self { dir, finder }
        }

        fn finder(dir: &tempfile::TempDir, tidy_after: Duration) -> Arc<Finder<Folder>> {
            let source = Folder {
                drawn: AtomicU32::new(0),
                at_once: AtomicU32::new(0),
                most_at_once: AtomicU32::new(0),
            };
            Finder::new(source, dir.path().join("cache"), tidy_after)
        }

        fn write(&self, app: &str, content: &str) {
            fs::write(self.dir.path().join(app).with_extension("app"), content).unwrap();
        }

        fn ask(
            &self,
            program: &str,
            pixels: u32,
        ) -> impl Future<Output = Result<AppIcon, Failure>> + Send + 'static {
            let finder = self.finder.clone();
            let program = if program.is_empty() {
                String::new()
            } else {
                let path = self.dir.path().join(program);
                path.to_string_lossy().into_owned()
            };
            async move {
                finder
                    .find(Asked {
                        program,
                        pid: None,
                        pixels,
                    })
                    .await
            }
        }

        fn find(&self, program: &str) -> Result<AppIcon, Failure> {
            background::block_on(self.ask(program, 52))
        }

        fn drawn(&self) -> u32 {
            self.finder.source.drawn.load(Ordering::SeqCst)
        }
    }

    fn content(icon: &AppIcon) -> Vec<u8> {
        fs::read(icon.file.as_ref().unwrap()).unwrap()
    }

    #[test]
    fn an_icon_is_read_once_and_then_taken_from_the_folder() {
        let rig = Rig::new();
        rig.write("a", "own 1");
        let first = rig.find("a").unwrap();
        assert_eq!(first.kind, AppIconKind::Own);
        assert_eq!(content(&first), png("own 1", 52));
        assert_eq!(rig.find("a").unwrap(), first);
        assert_eq!(rig.drawn(), 1);

        let after_a_restart = Rig::finder(&rig.dir, LATER);
        let restarted = Rig {
            finder: after_a_restart,
            ..rig
        };
        assert_eq!(restarted.find("a").unwrap(), first);
        assert_eq!(restarted.drawn(), 0);
    }

    #[test]
    fn an_updated_program_gets_its_new_icon_in_a_file_of_its_own() {
        let rig = Rig::new();
        rig.write("a", "own 1");
        let before = rig.find("a").unwrap();
        rig.write("a", "own 1.0.1");
        let after = rig.find("a").unwrap();
        assert_eq!(content(&after), png("own 1.0.1", 52));
        assert_ne!(
            after.file, before.file,
            "the interface keeps pictures by name"
        );
    }

    #[test]
    fn many_who_ask_at_once_have_it_read_once() {
        let rig = Rig::new();
        rig.write("a", "own 1");
        let icons = background::block_on(async {
            let asked: Vec<_> = (0..50)
                .map(|index| {
                    // Parts of one app.
                    background::spawn(rig.ask(&format!("a.{index}"), 52))
                })
                .collect();
            let mut icons = Vec::new();
            for asked in asked {
                icons.push(asked.await.unwrap().unwrap());
            }
            icons
        });
        assert!(icons.iter().all(|icon| *icon == icons[0]));
        assert_eq!(rig.drawn(), 1);
        assert!(locked(&rig.finder.flights).is_empty());
    }

    #[test]
    fn a_page_full_of_icons_leaves_threads_to_the_others() {
        let rig = Rig::new();
        for index in 0..30 {
            rig.write(&index.to_string(), &format!("own {index}"));
        }
        background::block_on(async {
            let asked: Vec<_> = (0..30)
                .map(|index| background::spawn(rig.ask(&index.to_string(), 52)))
                .collect();
            for asked in asked {
                assert_eq!(asked.await.unwrap().unwrap().kind, AppIconKind::Own);
            }
        });
        let most = rig.finder.source.most_at_once.load(Ordering::SeqCst);
        assert!((2..=DRAWING as u32).contains(&most), "{most} at once");
    }

    #[test]
    fn a_failure_is_not_remembered() {
        let rig = Rig::new();
        rig.write("a", "broken");
        assert_eq!(rig.find("a").unwrap_err().code, "icons.unreadable");
        assert_eq!(rig.find("a").unwrap_err().kind, FailureKind::TimedOut);
        assert_eq!(rig.drawn(), 2);
        rig.write("a", "own 1");
        assert_eq!(rig.find("a").unwrap().kind, AppIconKind::Own);
    }

    #[test]
    fn a_panic_while_reading_is_a_failure_like_any_other() {
        let rig = Rig::new();
        rig.write("a", "nonsense");
        assert_eq!(rig.find("a").unwrap_err().code, "background.failed");
        rig.write("a", "own 1");
        assert_eq!(rig.find("a").unwrap().kind, AppIconKind::Own);
    }

    #[test]
    fn a_program_without_an_icon_is_asked_about_once_until_it_changes() {
        let rig = Rig::new();
        rig.write("a", "none");
        for _ in 0..3 {
            let icon = rig.find("a").unwrap();
            assert_eq!((icon.kind, icon.file), (AppIconKind::None, None));
        }
        assert_eq!(rig.drawn(), 1);
        rig.write("a", "own 1");
        assert_eq!(rig.find("a").unwrap().kind, AppIconKind::Own);
        assert_eq!(rig.find("missing").unwrap().kind, AppIconKind::None);
    }

    #[test]
    fn a_program_that_the_system_gives_the_general_icon_says_so() {
        let rig = Rig::new();
        rig.write("a", "general");
        let general = rig.find("").unwrap();
        assert_eq!(general.kind, AppIconKind::Generic);
        assert_eq!(rig.find("a").unwrap(), general);
        assert_eq!(rig.find("a").unwrap(), general);
        assert_eq!(rig.drawn(), 2, "each of them once");
    }

    #[test]
    fn each_size_is_a_file_of_its_own() {
        let rig = Rig::new();
        rig.write("a", "own 1");
        let small = background::block_on(rig.ask("a", 52)).unwrap();
        let large = background::block_on(rig.ask("a", 104)).unwrap();
        assert_ne!(small.file, large.file);
        assert_eq!(content(&large), png("own 1", 104));
    }

    #[test]
    fn a_folder_that_was_emptied_meanwhile_is_filled_again() {
        let rig = Rig::new();
        rig.write("a", "own 1");
        let icon = rig.find("a").unwrap();
        fs::remove_dir_all(rig.dir.path().join("cache")).unwrap();
        assert_eq!(rig.find("a").unwrap(), icon);
        assert_eq!(content(&icon), png("own 1", 52));
    }

    fn until(what: &str, is_so: impl Fn() -> bool) {
        let end = std::time::Instant::now() + Duration::from_secs(10);
        while !is_so() {
            assert!(std::time::Instant::now() < end, "{what}");
            thread::sleep(Duration::from_millis(5));
        }
    }

    #[test]
    fn the_folder_is_tidied_some_time_after_the_first_icon() {
        let rig = Rig::new();
        rig.write("a", "own 1");
        let finder = Rig::finder(&rig.dir, SOON);
        let rig = Rig { finder, ..rig };
        let old = rig.dir.path().join("cache/default_0_52.png");
        fs::create_dir_all(old.parent().unwrap()).unwrap();
        fs::write(&old, b"old").unwrap();
        thread::sleep(SOON * 3);
        assert!(old.exists(), "nobody asked for an icon yet");
        let icon = rig.find("a").unwrap();
        until("the old file goes", || !old.exists());
        assert!(PathBuf::from(icon.file.unwrap()).exists());
    }

    #[test]
    fn the_folder_is_tidied_again_once_it_has_grown() {
        let rig = Rig::new();
        rig.write("a", "own 1");
        let bytes = content(&rig.find("a").unwrap()).len() as u64;
        let old = rig.dir.path().join("cache/default_0_52.png");
        fs::write(&old, b"old").unwrap();
        rig.finder.grown.store(GROWTH - bytes, Ordering::SeqCst);
        rig.write("a", "own 2");
        rig.find("a").unwrap();
        until("the old file goes", || !old.exists());
        until("it counts anew", || {
            rig.finder.grown.load(Ordering::SeqCst) == 0
        });
    }
}
