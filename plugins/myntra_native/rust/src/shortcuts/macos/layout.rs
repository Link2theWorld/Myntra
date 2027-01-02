use std::ffi::c_void;
use std::ptr::NonNull;

use objc2_core_foundation::{CFData, CFRetained, CFType};

use super::super::keys::{KEYS, Key};
use super::super::rules::label;
use super::carbon;
use crate::api::shortcuts::KeyLabel;

pub fn labels() -> Vec<KeyLabel> {
    let Some(layout) = current() else {
        return Vec::new();
    };
    KEYS.iter()
        .filter(|key| key.is_lettered())
        .filter_map(|key| {
            Some(KeyLabel {
                usb_key: key.usb,
                label: label(&typed(&layout, key)?)?,
            })
        })
        .collect()
}

/// An input method types through a layout too, and a few old layouts have no data that
/// could be read.
fn current() -> Option<CFRetained<CFData>> {
    // SAFETY: both give a source that is ours to release.
    unsafe {
        data_of(carbon::TISCopyCurrentKeyboardLayoutInputSource())
            .or_else(|| data_of(carbon::TISCopyCurrentASCIICapableKeyboardLayoutInputSource()))
    }
}

/// # Safety
/// The source is null or ours to release.
unsafe fn data_of(source: *const c_void) -> Option<CFRetained<CFData>> {
    // SAFETY: as the caller promises, and an input source is an object like any other.
    // Its data belongs to it, so we keep a hold of our own.
    unsafe {
        let source: CFRetained<CFType> =
            CFRetained::from_raw(NonNull::new(source.cast_mut())?.cast());
        let data = carbon::TISGetInputSourceProperty(
            CFRetained::as_ptr(&source).as_ptr().cast(),
            carbon::kTISPropertyUnicodeKeyLayoutData,
        );
        Some(CFRetained::retain(NonNull::new(data.cast_mut())?.cast()))
    }
}

fn typed(layout: &CFData, key: &Key) -> Option<String> {
    let mut text = [0u16; 8];
    let mut length = 0;
    let mut dead_keys = 0;
    // SAFETY: the layout is the data the system gave for this, and the other places are
    // ours and as large as we say.
    let status = unsafe {
        carbon::UCKeyTranslate(
            layout.byte_ptr().cast(),
            key.mac?.into(),
            carbon::ACTION_DISPLAY,
            0,
            carbon::LMGetKbdType().into(),
            carbon::NO_DEAD_KEYS,
            &mut dead_keys,
            text.len(),
            &mut length,
            text.as_mut_ptr(),
        )
    };
    (status == 0).then(|| String::from_utf16_lossy(text.get(..length).unwrap_or_default()))
}
