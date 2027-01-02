//! The record of what the Core's adapter is told by, which stays the same from
//! one run and one update to the next.

use crate::service::hub::log_message;
use crate::service::image_access::ensure_only_trusted_access;
use crate::service::updater::{
    ensure_protected_directory, is_reparse_point, remove_entry, store_root, SecurityDescriptor,
    STORE_SDDL,
};
use crate::service::windows::read_security;
use crate::tun::{draw_adapter, Adapter};

use anyhow::{bail, Context, Result};
use std::fs::{self, OpenOptions};
use std::io::{ErrorKind, Read, Write};
use std::path::{Path, PathBuf};

const RECORD_FILE: &str = "adapter";
const MAX_RECORD_BYTES: u64 = 256;

pub(crate) fn kept() -> Result<Adapter> {
    kept_in(&folders()?, &SecurityDescriptor::parse(STORE_SDDL)?)
}

/// Puts the adapter in place of the record.
pub(crate) fn keep(adapter: Adapter) -> Result<()> {
    keep_in(
        &folders()?,
        &SecurityDescriptor::parse(STORE_SDDL)?,
        adapter,
    )
}

/// Drops the record with the Helper it was for.
pub(super) fn forget() -> Result<()> {
    forget_in(&folders()?)
}

/// The store of the updates and the folder above it. The uninstallers, that of
/// 5.2.0 as well, delete both.
fn folders() -> Result<[PathBuf; 2]> {
    let root = store_root()?;
    let parent = root.parent().context("the update store has no parent")?;
    Ok([parent.to_path_buf(), root.clone()])
}

fn kept_in(folders: &[PathBuf; 2], descriptor: &SecurityDescriptor) -> Result<Adapter> {
    let untouched = folders.iter().try_for_each(|folder| ensure_secret(folder));
    for folder in folders {
        ensure_protected_directory(folder, descriptor)?;
    }
    let path = folders[1].join(RECORD_FILE);
    if fs::symlink_metadata(&path).is_ok() {
        match untouched.and_then(|()| read(&path)) {
            Ok(adapter) => return Ok(adapter),
            Err(error) => log_message(format!("Helper replaces the record of the TUN: {error:#}")),
        }
    }
    let adapter = draw_adapter()?;
    write(&path, adapter)?;
    Ok(adapter)
}

fn keep_in(
    folders: &[PathBuf; 2],
    descriptor: &SecurityDescriptor,
    adapter: Adapter,
) -> Result<()> {
    for folder in folders {
        ensure_protected_directory(folder, descriptor)?;
    }
    write(&folders[1].join(RECORD_FILE), adapter)
}

fn write(path: &Path, adapter: Adapter) -> Result<()> {
    if let Ok(metadata) = fs::symlink_metadata(path) {
        remove_entry(path, &metadata).context("remove the old record")?;
    }
    OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(path)
        .and_then(|mut file| file.write_all(adapter.record().as_bytes()))
        .context("write the record")?;
    if read(path)? != adapter {
        bail!("the record is not what was written");
    }
    Ok(())
}

fn forget_in(folders: &[PathBuf; 2]) -> Result<()> {
    if folders.iter().any(|folder| is_link(folder)) {
        return Ok(());
    }
    let path = folders[1].join(RECORD_FILE);
    match fs::symlink_metadata(&path) {
        Ok(metadata) => remove_entry(&path, &metadata).context("remove the record of the TUN"),
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(()),
        Err(error) => Err(error).context("find the record of the TUN"),
    }
}

fn is_link(path: &Path) -> bool {
    fs::symlink_metadata(path).is_ok_and(|metadata| is_reparse_point(&metadata))
}

fn ensure_secret(path: &Path) -> Result<()> {
    if is_link(path) {
        bail!("{} is a link", path.display());
    }
    ensure_only_trusted_access(&read_security(path)?).with_context(|| path.display().to_string())
}

fn read(path: &Path) -> Result<Adapter> {
    ensure_secret(path)?;
    let mut record = String::new();
    fs::File::open(path)?
        .take(MAX_RECORD_BYTES)
        .read_to_string(&mut record)?;
    Adapter::parse(&record).context("the record is not whole")
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tun::{held, with_free_lock};

    /// What an administrator may make itself, unlike a folder SYSTEM owns.
    const SECRET: &str = "O:BAG:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)";
    const OPENED: &str = "D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;0x1200a9;;;BU)";

    struct Scratch([PathBuf; 2]);

    impl Scratch {
        fn new(name: &str) -> Self {
            let parent =
                std::env::temp_dir().join(format!("helper-adapter-{name}-{}", std::process::id()));
            let _ = fs::remove_dir_all(&parent);
            Self([parent.clone(), parent.join("Update")])
        }

        fn kept(&self) -> Adapter {
            let adapter = kept_in(&self.0, &SecurityDescriptor::parse(SECRET).unwrap()).unwrap();
            self.expect(adapter);
            adapter
        }

        fn keep(&self, adapter: Adapter) {
            keep_in(
                &self.0,
                &SecurityDescriptor::parse(SECRET).unwrap(),
                adapter,
            )
            .unwrap();
            self.expect(adapter);
        }

        fn expect(&self, adapter: Adapter) {
            for path in [&self.0[0], &self.0[1], &self.record()] {
                ensure_secret(path).unwrap();
            }
            assert!(Adapter::parse(&fs::read_to_string(self.record()).unwrap()) == Some(adapter));
        }

        fn record(&self) -> PathBuf {
            self.0[1].join(RECORD_FILE)
        }
    }

    impl Drop for Scratch {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0[0]);
        }
    }

    fn open_to_users(path: &Path) {
        SecurityDescriptor::parse(OPENED)
            .unwrap()
            .apply_dacl(path)
            .unwrap();
        assert!(ensure_secret(path).is_err());
    }

    #[test]
    fn the_first_record_stays() {
        let scratch = Scratch::new("stays");
        let first = scratch.kept();
        assert!(scratch.kept() == first);
        assert!(Scratch::new("elsewhere").kept() != first);
    }

    #[test]
    fn only_the_lock_changes_where_another_program_took_it() {
        let scratch = Scratch::new("taken");
        let first = scratch.kept();
        let launch = |own| with_free_lock(own, |own| scratch.keep(own)).unwrap();
        assert!(launch(first) == first);
        let next = held(first, || launch(first));
        assert!(next != first && scratch.kept() == next);
        let number = |adapter: Adapter| adapter.record().lines().next().unwrap().to_string();
        assert!(number(next) == number(first));

        open_to_users(&scratch.record());
        scratch.keep(first);
        fs::remove_dir_all(&scratch.0[0]).unwrap();
        scratch.keep(next);
    }

    #[test]
    fn a_record_that_is_not_whole_is_drawn_again() {
        let scratch = Scratch::new("broken");
        let first = scratch.kept();
        let record = first.record();
        for broken in [
            "",
            &record[..record.len() - 2],
            &record.to_lowercase(),
            &record.repeat(100),
        ] {
            fs::write(scratch.record(), broken).unwrap();
            let drawn = scratch.kept();
            assert!(drawn != first);
            assert!(scratch.kept() == drawn);
        }
        fs::write(scratch.record(), [0xff; 80]).unwrap();
        assert!(scratch.kept() != first);
    }

    #[test]
    fn a_record_others_could_open_is_drawn_again() {
        let scratch = Scratch::new("opened");
        for path in [&scratch.record(), &scratch.0[1], &scratch.0[0]] {
            let first = scratch.kept();
            open_to_users(path);
            let drawn = scratch.kept();
            assert!(drawn != first, "{}", path.display());
            assert!(scratch.kept() == drawn);
        }
    }

    #[test]
    fn a_link_or_a_folder_in_its_place_is_replaced() {
        let scratch = Scratch::new("link");
        let first = scratch.kept();
        let elsewhere = scratch.0[0].join("elsewhere");
        fs::rename(scratch.record(), &elsewhere).unwrap();
        std::os::windows::fs::symlink_file(&elsewhere, scratch.record()).unwrap();
        assert!(scratch.kept() != first);
        assert!(Adapter::parse(&fs::read_to_string(&elsewhere).unwrap()) == Some(first));

        fs::remove_file(scratch.record()).unwrap();
        fs::create_dir_all(scratch.record().join("inside")).unwrap();
        scratch.kept();

        let target = scratch.0[0].join("target");
        fs::rename(&scratch.0[1], &target).unwrap();
        std::os::windows::fs::symlink_dir(&target, &scratch.0[1]).unwrap();
        scratch.kept();
        assert!(target.join(RECORD_FILE).exists());
    }

    #[test]
    fn the_record_goes_with_the_helper() {
        let scratch = Scratch::new("forget");
        forget_in(&scratch.0).unwrap();
        let first = scratch.kept();
        fs::write(scratch.0[1].join("install.log"), "kept").unwrap();
        forget_in(&scratch.0).unwrap();
        assert!(!scratch.record().exists());
        assert!(scratch.0[1].join("install.log").exists());
        assert!(scratch.kept() != first);

        let target = scratch.0[0].join("target");
        fs::rename(&scratch.0[1], &target).unwrap();
        std::os::windows::fs::symlink_dir(&target, &scratch.0[1]).unwrap();
        forget_in(&scratch.0).unwrap();
        assert!(target.join(RECORD_FILE).exists());
    }
}
