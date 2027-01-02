use std::cell::RefCell;
use std::sync::Arc;

use objc2::rc::Retained;
use objc2::runtime::ProtocolObject;
use objc2::{DefinedClass, MainThreadMarker, MainThreadOnly, define_class, msg_send, sel};
use objc2_app_kit::{
    NSControlStateValueOff, NSControlStateValueOn, NSEventModifierFlags, NSMenu, NSMenuDelegate,
    NSMenuItem,
};
use objc2_foundation::{NSObject, NSObjectProtocol, NSString};

use super::super::engine::Desk;
use super::super::rules::{Modifier, Row, keys_of};
use crate::api::tray::TrayRowKind;

pub struct Filling {
    desk: Arc<Desk>,
    rows: RefCell<Option<Arc<Vec<Row>>>>,
}

define_class!(
    /// Fills the menu when it is about to open, and not before.
    // SAFETY: NSObject asks nothing of what is made from it, and there is no `Drop`.
    #[unsafe(super(NSObject))]
    #[thread_kind = MainThreadOnly]
    #[ivars = Filling]
    pub struct Filler;

    // SAFETY: nothing beyond the methods.
    unsafe impl NSObjectProtocol for Filler {}

    // SAFETY: the signatures are those of the protocol.
    unsafe impl NSMenuDelegate for Filler {
        #[unsafe(method(menuNeedsUpdate:))]
        fn menu_needs_update(&self, menu: &NSMenu) {
            let rows = self.ivars().desk.rows();
            if self.ivars().rows.borrow().as_ref() != Some(&rows) {
                menu.removeAllItems();
                self.fill(menu, &rows);
                self.ivars().rows.replace(Some(rows));
            }
        }
    }

    impl Filler {
        #[unsafe(method(choose:))]
        fn choose(&self, item: &NSMenuItem) {
            if let Ok(number) = i32::try_from(item.tag()) {
                self.ivars().desk.choose(number);
            }
        }
    }
);

impl Filler {
    pub fn new(main: MainThreadMarker, desk: Arc<Desk>) -> Retained<Self> {
        let this = Self::alloc(main).set_ivars(Filling {
            desk,
            rows: RefCell::new(None),
        });
        // SAFETY: the plain initializer of NSObject.
        unsafe { msg_send![super(this), init] }
    }

    /// The menu keeps no hold on this object.
    pub fn menu(&self, main: MainThreadMarker) -> Retained<NSMenu> {
        let menu = NSMenu::new(main);
        menu.setAutoenablesItems(false);
        menu.setDelegate(Some(ProtocolObject::from_ref(self)));
        menu
    }

    fn fill(&self, menu: &NSMenu, rows: &[Row]) {
        let main = self.mtm();
        for row in rows {
            if row.kind == TrayRowKind::Line {
                menu.addItem(&NSMenuItem::separatorItem(main));
                continue;
            }
            let item = NSMenuItem::new(main);
            item.setTitle(&NSString::from_str(&row.label));
            item.setEnabled(row.enabled);
            if row.kind == TrayRowKind::Group {
                let below = NSMenu::new(main);
                below.setAutoenablesItems(false);
                self.fill(&below, &row.children);
                item.setSubmenu(Some(&below));
            } else {
                item.setTag(row.number as isize);
                // SAFETY: the method takes the item, which is what AppKit sends, and the
                // object outlives the menu.
                unsafe {
                    item.setTarget(Some(self));
                    item.setAction(Some(sel!(choose:)));
                }
                item.setState(if row.ticked {
                    NSControlStateValueOn
                } else {
                    NSControlStateValueOff
                });
                if let Some(shortcut) = &row.shortcut {
                    show_keys(&item, shortcut);
                }
            }
            menu.addItem(&item);
        }
    }
}

/// AppKit looks at them while the menu is open. A global shortcut gets the keys before
/// that, and runs once the menu is closed, so nothing is done twice.
fn show_keys(item: &NSMenuItem, shortcut: &str) {
    let (modifiers, key) = keys_of(shortcut);
    let Some(key) = key_for_appkit(key) else {
        return;
    };
    let flags = modifiers
        .iter()
        .fold(NSEventModifierFlags::empty(), |flags, modifier| {
            flags
                | match modifier {
                    Modifier::Control => NSEventModifierFlags::Control,
                    Modifier::Alt => NSEventModifierFlags::Option,
                    Modifier::Shift => NSEventModifierFlags::Shift,
                    Modifier::Meta => NSEventModifierFlags::Command,
                }
        });
    item.setAllowsAutomaticKeyEquivalentLocalization(false);
    item.setKeyEquivalentModifierMask(flags);
    item.setKeyEquivalent(&NSString::from_str(&key));
}

/// AppKit draws one character by itself, and the keys that write nothing have one in a
/// range of their own.
fn key_for_appkit(key: &str) -> Option<String> {
    let named = match key {
        "↩" | "Return" => '\r',
        "⇥" | "Tab" => '\t',
        "⎋" | "Esc" => '\u{1b}',
        "⌫" => '\u{8}',
        "␣" | "Space" => ' ',
        "↑" => '\u{f700}',
        "↓" => '\u{f701}',
        "←" => '\u{f702}',
        "→" => '\u{f703}',
        "⌦" => '\u{f728}',
        "↖" => '\u{f729}',
        "↘" => '\u{f72b}',
        "⇞" => '\u{f72c}',
        "⇟" => '\u{f72d}',
        _ => {
            let number = key.strip_prefix('F').and_then(|number| number.parse().ok());
            if let Some(number @ 1..=35) = number {
                return char::from_u32(0xf703 + number).map(String::from);
            }
            let mut letters = key.chars();
            return match (letters.next(), letters.next()) {
                // A capital would add a Shift of its own.
                (Some(letter), None) => Some(letter.to_lowercase().collect()),
                _ => None,
            };
        }
    };
    Some(named.into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_key_is_the_one_character_that_appkit_draws() {
        assert_eq!(key_for_appkit("S").unwrap(), "s");
        assert_eq!(key_for_appkit("É").unwrap(), "é");
        assert_eq!(key_for_appkit("1").unwrap(), "1");
        assert_eq!(key_for_appkit("F1").unwrap(), "\u{f704}");
        assert_eq!(key_for_appkit("F12").unwrap(), "\u{f70f}");
        assert_eq!(key_for_appkit("F").unwrap(), "f");
        assert_eq!(key_for_appkit("↑").unwrap(), "\u{f700}");
        assert_eq!(key_for_appkit("Num 5"), None);
        assert_eq!(key_for_appkit(""), None);
    }
}
