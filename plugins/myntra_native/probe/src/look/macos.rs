use objc2_core_foundation::{
    CFArray, CFDictionary, CFNumber, CFRetained, CFString, CFType, CGRect,
};
use objc2_core_graphics::{
    CGRectMakeWithDictionaryRepresentation, CGWindowListCopyWindowInfo, CGWindowListOption,
    kCGNullWindowID, kCGWindowBounds, kCGWindowName, kCGWindowOwnerPID,
};

use super::Seen;

pub fn windows_of(pid: u32) -> Vec<Seen> {
    let option =
        CGWindowListOption::OptionOnScreenOnly | CGWindowListOption::ExcludeDesktopElements;
    let Some(list) = CGWindowListCopyWindowInfo(option, kCGNullWindowID) else {
        return Vec::new();
    };
    // SAFETY: the system documents a list of dictionaries with strings for keys.
    let list: CFRetained<CFArray<CFDictionary<CFString, CFType>>> =
        unsafe { CFRetained::cast_unchecked(list) };
    list.iter()
        .filter(|window| {
            // SAFETY: a constant of the system.
            let key = unsafe { kCGWindowOwnerPID };
            let owner = window
                .get(key)
                .and_then(|value| value.downcast::<CFNumber>().ok());
            owner.and_then(|owner| owner.as_i64()) == Some(pid.into())
        })
        .filter_map(|window| seen(&window))
        .collect()
}

fn seen(window: &CFDictionary<CFString, CFType>) -> Option<Seen> {
    // SAFETY: constants of the system.
    let (bounds, name) = unsafe { (kCGWindowBounds, kCGWindowName) };
    let bounds = window.get(bounds)?.downcast::<CFDictionary>().ok()?;
    let mut area = CGRect::default();
    // SAFETY: `area` outlives the call.
    unsafe { CGRectMakeWithDictionaryRepresentation(Some(&bounds), &mut area) }.then_some(())?;
    Some(Seen {
        title: window
            .get(name)
            .and_then(|name| name.downcast::<CFString>().ok())
            .map(|name| name.to_string())
            .unwrap_or_default(),
        left: area.origin.x,
        top: area.origin.y,
        width: area.size.width,
        height: area.size.height,
    })
}
